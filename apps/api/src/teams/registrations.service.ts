import { Injectable } from '@nestjs/common';
import { PoolClient } from 'pg';
import { AuthStore } from '../auth/store';
import { Permissions } from '../auth/permissions';
import { Identity } from '../auth/sessions';
import { AuthError, object, string, uuid } from '../auth/input';
import { conflict, invalid, notFound } from './teams.service';

type Row = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any -- pg rows are untyped
const NIL = '00000000-0000-4000-8000-000000000000';
const DECISIONS: Record<string, string> = { APPROVE: 'APPROVED', REJECT: 'REJECTED', NEEDS_UPDATE: 'NEEDS_UPDATE' };
const denied = () => new AuthError('FORBIDDEN', 'Permission denied', 403);

@Injectable()
export class RegistrationsService {
  constructor(private readonly store: AuthStore, private readonly permissions: Permissions) {}

  /** Same season serialises roster approvals and the roster lock; DB UNIQUE(season_id,player_id) remains the final guard. */
  private seasonLock(c: PoolClient, seasonId: string) {
    return c.query("SELECT pg_advisory_xact_lock(hashtextextended('season-roster:'||$1,0))", [seasonId]);
  }
  private async rules(c: { query: PoolClient['query'] }, seasonId: string): Promise<Row> {
    return (await c.query('SELECT rules_json FROM rule_versions WHERE season_id=$1 ORDER BY version_no DESC LIMIT 1', [seasonId])).rows[0]?.rules_json ?? {};
  }
  private async load(c: { query: PoolClient['query'] }, id: string, lock = false): Promise<Row> {
    const r = (await c.query(`SELECT r.*,t.name AS team_name,s.status AS season_status,s.registration_deadline,s.name AS season_name,s.organization_id FROM registrations r
      JOIN teams t ON t.id=r.team_id JOIN seasons s ON s.id=r.season_id WHERE r.id=$1${lock ? ' FOR UPDATE OF r' : ''}`, [id])).rows[0];
    if (!r) throw denied(); // unknown id is indistinguishable from forbidden
    return r;
  }
  private async asManager(identity: Identity, reg: Row, c?: PoolClient) { await this.permissions.authorize(identity, 'TEAM', reg.team_id, 'TEAM_MANAGER', c); await this.permissions.assertSeasonOpen(reg.season_id, false, c); }
  private async hasAccess(check: Promise<void>): Promise<boolean> {
    try { await check; return true; } catch (error) {
      if (error instanceof AuthError && error.code === 'FORBIDDEN') return false;
      throw error;
    }
  }
  private async managesTeam(identity: Identity, reg: Row, c?: PoolClient) {
    return !!(await (c ?? this.store.pool).query(`SELECT 1 FROM team_managers
      WHERE user_id=$1 AND team_id=$2 AND ends_at IS NULL
      UNION ALL SELECT 1 FROM role_bindings WHERE user_id=$1 AND team_id=$2
      AND role='TEAM_MANAGER' AND scope_type='TEAM' AND revoked_at IS NULL LIMIT 1`, [identity.userId, reg.team_id])).rowCount;
  }
  private async asReviewer(identity: Identity, reg: Row, c?: PoolClient) {
    if (await this.managesTeam(identity, reg, c)) {
      throw new AuthError('SELF_REVIEW_FORBIDDEN', 'You cannot review your own team registration', 403);
    }
    await this.permissions.authorize(identity, 'SEASON', reg.season_id, 'ORGANIZER', c);
  }

  async create(identity: Identity, seasonId: string, input: unknown, requestId: string) {
    uuid(seasonId); const b = object(input, ['teamId']); const teamId = uuid(b.teamId);
    await this.permissions.authorize(identity, 'TEAM', teamId, 'TEAM_MANAGER');
    await this.permissions.assertSeasonOpen(seasonId);
    return this.store.transaction(async c => {
      const season = (await c.query('SELECT status FROM seasons WHERE id=$1 AND is_public', [seasonId])).rows[0];
      if (!season) throw notFound(); // only published seasons accept registrations
      if (season.status !== 'REGISTRATION_OPEN') throw conflict('REGISTRATION_CLOSED', 'Registration is not open for this season');
      const row = (await c.query('INSERT INTO registrations(season_id,team_id,submitted_by) VALUES($1,$2,$3) ON CONFLICT(season_id,team_id) DO NOTHING RETURNING id,status,version', [seasonId, teamId, identity.userId])).rows[0];
      if (!row) throw conflict('ALREADY_REGISTERED', 'This team already has a registration for the season');
      await this.permissions.audit(c, identity.userId, 'REGISTRATION_CREATED', 'registration', row.id, null, { seasonId, teamId }, 'Registration draft created', requestId);
      return row;
    });
  }

  async createBySlug(identity: Identity, input: unknown, requestId: string) {
    const b = object(input, ['seasonSlug', 'teamId']); const slug = string(b.seasonSlug, 'seasonSlug', 3, 80);
    const season = (await this.store.pool.query('SELECT id FROM seasons WHERE slug=$1 AND is_public', [slug])).rows[0];
    if (!season) throw notFound();
    return this.create(identity, season.id, { teamId: b.teamId }, requestId);
  }

  private parseRoster(value: unknown) {
    if (!Array.isArray(value) || value.length > 60) throw invalid('items', 'At most 60 players');
    const players = new Set<string>(); const shirts = new Set<number>();
    return value.map((raw, i) => {
      const o = object(raw, ['playerId', 'shirtNo', 'position']);
      const playerId = uuid(o.playerId);
      if (!Number.isInteger(o.shirtNo) || (o.shirtNo as number) < 1 || (o.shirtNo as number) > 99) throw invalid(`items.${i}.shirtNo`, 'Shirt number 1–99');
      if (shirts.has(o.shirtNo as number)) throw new AuthError('DUPLICATE_SHIRT', 'Two players share a shirt number', 422, { [`items.${i}.shirtNo`]: ['Shirt number already used in this roster'] });
      if (players.has(playerId)) throw invalid(`items.${i}.playerId`, 'Player listed twice');
      players.add(playerId); shirts.add(o.shirtNo as number);
      return { playerId, shirtNo: o.shirtNo as number, position: typeof o.position === 'string' ? string(o.position, 'position', 1, 10) : null };
    });
  }

  async saveRoster(identity: Identity, id: string, input: unknown, requestId: string) {
    uuid(id); const b = object(input, ['items', 'expectedVersion']);
    const reg0 = await this.load(this.store.pool, id); await this.asManager(identity, reg0);
    if (!Number.isSafeInteger(b.expectedVersion)) throw invalid('expectedVersion', 'Required');
    const items = this.parseRoster(b.items);
    return this.store.transaction(async c => {
      const reg = await this.load(c, id, true);
      if (reg.version !== b.expectedVersion) throw conflict('VERSION_CONFLICT', 'Registration changed; reload before saving');
      if (!['DRAFT', 'NEEDS_UPDATE'].includes(reg.status)) throw conflict('REGISTRATION_LOCKED', 'Only a draft or returned registration can be edited');
      if (reg.season_status !== 'REGISTRATION_OPEN') throw conflict('REGISTRATION_CLOSED', 'Registration is not open for this season');
      await this.requireMembers(c, reg.team_id, items.map(i => i.playerId));
      const row = (await c.query('UPDATE registrations SET draft_roster=$2 WHERE id=$1 RETURNING id,status,version', [id, JSON.stringify(items)])).rows[0];
      await this.permissions.audit(c, identity.userId, 'ROSTER_DRAFT_SAVED', 'registration', id, null, { players: items.length }, 'Roster draft saved', requestId);
      return { ...row, items };
    });
  }

  private async requireMembers(c: PoolClient, teamId: string, playerIds: string[]) {
    if (!playerIds.length) return;
    const found = (await c.query('SELECT player_id FROM team_memberships WHERE team_id=$1 AND ends_at IS NULL AND player_id=ANY($2::uuid[])', [teamId, playerIds])).rowCount;
    if (found !== playerIds.length) throw new AuthError('INVALID_ROSTER', 'Roster contains a player outside this team', 422, { items: ['Every player must belong to the team'] });
  }

  async submit(identity: Identity, id: string, input: unknown, requestId: string) {
    uuid(id); const b = object(input, ['expectedVersion']);
    const reg0 = await this.load(this.store.pool, id); await this.asManager(identity, reg0);
    if (!Number.isSafeInteger(b.expectedVersion)) throw invalid('expectedVersion', 'Required');
    return this.store.transaction(async c => {
      await this.seasonLock(c, reg0.season_id);
      const reg = await this.load(c, id, true);
      if (reg.version !== b.expectedVersion) throw conflict('VERSION_CONFLICT', 'Registration changed; reload before saving');
      if (!['DRAFT', 'NEEDS_UPDATE'].includes(reg.status)) throw conflict('INVALID_STATE', 'Registration cannot be submitted in its current state');
      if (reg.season_status !== 'REGISTRATION_OPEN') throw conflict('REGISTRATION_CLOSED', 'Registration is not open for this season');
      if (new Date(reg.registration_deadline) < new Date() && !reg.exception_reason) throw conflict('DEADLINE_PASSED', 'The registration deadline has passed');
      const rules = await this.rules(c, reg.season_id);
      const items = this.parseRoster(reg.draft_roster);
      const min = rules.roster?.min ?? 1; const max = rules.roster?.max ?? 60;
      if (items.length < min || items.length > max) throw new AuthError('INVALID_ROSTER', `Roster needs ${min}–${max} players`, 422, { items: [`Roster needs ${min}–${max} players`] });
      await this.requireMembers(c, reg.team_id, items.map(i => i.playerId));
      if (!reg.exception_reason && rules.teamCount?.max) {
        const taken = (await c.query("SELECT count(*)::int AS n FROM registrations WHERE season_id=$1 AND id<>$2 AND status IN ('SUBMITTED','APPROVED')", [reg.season_id, id])).rows[0].n;
        if (taken >= rules.teamCount.max) throw conflict('SEASON_FULL', 'The season has reached its team limit');
      }
      const ids = items.map(i => i.playerId);
      if ((await c.query('SELECT 1 FROM season_players WHERE season_id=$1 AND player_id=ANY($2::uuid[]) LIMIT 1', [reg.season_id, ids])).rowCount) {
        throw conflict('PLAYER_ALREADY_APPROVED', 'A player in this roster is already approved for another team this season');
      }
      const version = reg.submission_version + 1;
      const players = (await c.query("SELECT p.id,p.display_name,p.position,to_char(v.birth_date,'YYYY-MM-DD') AS birth_date FROM players p LEFT JOIN player_private_profiles v ON v.player_id=p.id WHERE p.id=ANY($1::uuid[])", [ids])).rows;
      const byId = new Map(players.map(p => [p.id as string, p]));
      for (const item of items) {
        const p = byId.get(item.playerId)!;
        await c.query('INSERT INTO registration_items(registration_id,player_id,submission_version,shirt_no,snapshot) VALUES($1,$2,$3,$4,$5)', [id, item.playerId, version, item.shirtNo,
          JSON.stringify({ displayName: p.display_name, position: item.position ?? p.position, birthDate: p.birth_date ?? null })]);
      }
      const flagged = await this.flagIdentities(c, reg.season_id, id, ids);
      const row = (await c.query("UPDATE registrations SET status='SUBMITTED',submitted_at=now(),submission_version=$2,reason=NULL,submitted_by=$3 WHERE id=$1 RETURNING id,status,version,submission_version AS \"submissionVersion\"", [id, version, identity.userId])).rows[0];
      await this.permissions.audit(c, identity.userId, 'REGISTRATION_SUBMITTED', 'registration', id, { status: reg.status }, { status: 'SUBMITTED', submissionVersion: version, players: items.length, identityReviews: flagged }, 'Registration submitted', requestId);
      return { ...row, identityReviews: flagged };
    });
  }

  /** Same normalised name + birth date, or the same linked account, across different player ids in the same season => organizer must decide. */
  private async flagIdentities(c: PoolClient, seasonId: string, registrationId: string, playerIds: string[]): Promise<number> {
    const result = await c.query(`WITH mine AS (SELECT p.id,p.search_name,p.user_id,v.birth_date FROM players p LEFT JOIN player_private_profiles v ON v.player_id=p.id WHERE p.id=ANY($3::uuid[])),
      others AS (SELECT DISTINCT p.id,p.search_name,p.user_id,v.birth_date FROM players p LEFT JOIN player_private_profiles v ON v.player_id=p.id
        WHERE p.id IN (SELECT player_id FROM season_players WHERE season_id=$1)
           OR p.id IN (SELECT i.player_id FROM registration_items i JOIN registrations r ON r.id=i.registration_id AND i.submission_version=r.submission_version
                       WHERE r.season_id=$1 AND r.id<>$2 AND r.status IN ('SUBMITTED','APPROVED')))
      INSERT INTO identity_reviews(season_id,player_a,player_b,evidence)
      SELECT DISTINCT $1,LEAST(m.id,o.id),GREATEST(m.id,o.id),CASE WHEN m.user_id IS NOT NULL AND m.user_id=o.user_id THEN 'SAME_ACCOUNT' ELSE 'SAME_NAME_AND_BIRTH_DATE' END
      FROM mine m JOIN others o ON o.id<>m.id AND ((m.user_id IS NOT NULL AND m.user_id=o.user_id) OR (m.birth_date IS NOT NULL AND m.birth_date=o.birth_date AND m.search_name=o.search_name))
      ON CONFLICT DO NOTHING`, [seasonId, registrationId, playerIds]);
    return result.rowCount ?? 0;
  }

  async reopen(identity: Identity, id: string, input: unknown, requestId: string) {
    uuid(id);
    const { expectedVersion } = object(input, ['expectedVersion']);
    if (!Number.isSafeInteger(expectedVersion)) throw invalid('expectedVersion', 'Required');
    const initial = await this.load(this.store.pool, id);
    await this.asManager(identity, initial);
    return this.store.transaction(async c => {
      await this.seasonLock(c, initial.season_id);
      await c.query('SELECT id FROM seasons WHERE id=$1 FOR SHARE', [initial.season_id]);
      const reg = await this.load(c, id, true);
      await this.asManager(identity, reg, c);
      if (reg.version !== expectedVersion) throw conflict('VERSION_CONFLICT', 'Registration changed; reload before saving');
      if (reg.status !== 'WITHDRAWN') throw conflict('INVALID_STATE', 'Only withdrawn registrations can be reopened');
      if (reg.season_status !== 'REGISTRATION_OPEN') throw conflict('REGISTRATION_CLOSED', 'Registration is not open');
      if (!(new Date(reg.registration_deadline).getTime() > Date.now())) throw conflict('DEADLINE_PASSED', 'Registration deadline has passed');
      const row = (await c.query("UPDATE registrations SET status='DRAFT',reason=NULL,submitted_at=NULL,decided_by=NULL,exception_reason=NULL,exception_by=NULL WHERE id=$1 RETURNING id,status,version", [id])).rows[0];
      await this.permissions.audit(c, identity.userId, 'REGISTRATION_REOPENED', 'registration', id, { status: reg.status }, { status: row.status }, 'Team reopened withdrawn registration', requestId);
      return row;
    });
  }

  async withdraw(identity: Identity, id: string, input: unknown, requestId: string) {
    uuid(id); const b = object(input, ['expectedVersion', 'reason']); const reason = string(b.reason, 'reason', 5, 500).trim();
    const reg0 = await this.load(this.store.pool, id); await this.asManager(identity, reg0);
    return this.store.transaction(async c => {
      await this.seasonLock(c, reg0.season_id);
      const reg = await this.load(c, id, true);
      if (reg.version !== b.expectedVersion) throw conflict('VERSION_CONFLICT', 'Registration changed; reload before saving');
      if (!['DRAFT', 'SUBMITTED', 'NEEDS_UPDATE'].includes(reg.status)) throw conflict('INVALID_STATE', 'Only an unapproved registration can be withdrawn by the team');
      const row = (await c.query("UPDATE registrations SET status='WITHDRAWN',reason=$2 WHERE id=$1 RETURNING id,status,version", [id, reason])).rows[0];
      await this.permissions.audit(c, identity.userId, 'REGISTRATION_WITHDRAWN', 'registration', id, { status: reg.status }, { status: 'WITHDRAWN' }, reason, requestId);
      return row;
    });
  }

  async exception(identity: Identity, id: string, input: unknown, requestId: string) {
    uuid(id); const b = object(input, ['reason']); const reason = string(b.reason, 'reason', 5, 500).trim();
    const reg0 = await this.load(this.store.pool, id); await this.asReviewer(identity, reg0);
    return this.store.transaction(async c => {
      await this.seasonLock(c, reg0.season_id);
      const reg = await this.load(c, id, true);
      await this.asReviewer(identity, reg, c);
      if (reg.season_status !== 'REGISTRATION_OPEN' || reg.locked_at) throw conflict('REGISTRATION_LOCKED', 'Exceptions are only possible before registration locks');
      if (['APPROVED', 'REJECTED', 'WITHDRAWN'].includes(reg.status)) throw conflict('INVALID_STATE', 'This registration is already decided');
      const row = (await c.query('UPDATE registrations SET exception_reason=$2,exception_by=$3 WHERE id=$1 RETURNING id,status,version', [id, reason, identity.userId])).rows[0];
      await this.permissions.audit(c, identity.userId, 'REGISTRATION_EXCEPTION', 'registration', id, null, { exception: true }, reason, requestId);
      return row;
    });
  }

  async decide(identity: Identity, id: string, input: unknown, requestId: string) {
    uuid(id); const b = object(input, ['decision', 'reason', 'expectedVersion']);
    const decision = string(b.decision, 'decision', 1, 20);
    if (!DECISIONS[decision]) throw invalid('decision', 'APPROVE, REJECT or NEEDS_UPDATE');
    const reason = b.reason === undefined ? '' : string(b.reason, 'reason', 0, 500).trim();
    if (decision !== 'APPROVE' && reason.length < 5) throw invalid('reason', 'A reason of at least 5 characters is required');
    const reg0 = await this.load(this.store.pool, id); await this.asReviewer(identity, reg0);
    if (!Number.isSafeInteger(b.expectedVersion)) throw invalid('expectedVersion', 'Required');
    try {
      return await this.store.transaction(async c => {
        await this.seasonLock(c, reg0.season_id);
        const reg = await this.load(c, id, true);
        await this.asReviewer(identity, reg, c);
        if (reg.version !== b.expectedVersion) throw conflict('VERSION_CONFLICT', 'Registration changed; reload before deciding');
        if (reg.status !== 'SUBMITTED') throw conflict('INVALID_STATE', 'Only a submitted registration can be decided');
        if (reg.season_status !== 'REGISTRATION_OPEN') throw conflict('REGISTRATION_CLOSED', 'Decisions are only possible while registration is open');
        if (decision === 'APPROVE') await this.approve(c, reg);
        const row = (await c.query('UPDATE registrations SET status=$2,decided_by=$3,reason=$4 WHERE id=$1 RETURNING id,status,version', [id, DECISIONS[decision], identity.userId, reason || null])).rows[0];
        await this.permissions.audit(c, identity.userId, `REGISTRATION_${decision}`, 'registration', id, { status: reg.status }, { status: row.status }, reason || 'Approved after review', requestId);
        // FR-30: the team's managers are told after commit (private event; the dispatcher only writes their in-app notification).
        const seq = Number((await c.query("SELECT COALESCE(max(sequence),0)+1 AS n FROM outbox_events WHERE aggregate_type='REGISTRATION' AND aggregate_id=$1", [id])).rows[0].n);
        await c.query("INSERT INTO outbox_events(aggregate_type,aggregate_id,aggregate_version,sequence,event_type,payload,visibility) VALUES('REGISTRATION',$1,$2,$3,'REGISTRATION_DECIDED',$4,'PRIVATE')",
          [id, row.version, seq, JSON.stringify({ registrationId: id, status: row.status })]);
        return row;
      });
    } catch (e) {
      const err = e as { code?: string; constraint?: string };
      if (err.code === '23505' && err.constraint === 'season_players_season_id_player_id_key') throw conflict('PLAYER_ALREADY_APPROVED', 'A player in this roster was approved for another team first');
      if (err.code === '23505' && err.constraint === 'season_teams_season_id_team_id_key') throw conflict('ALREADY_APPROVED', 'This team is already approved');
      throw e;
    }
  }

  private async approve(c: PoolClient, reg: Row) {
    const items = (await c.query('SELECT player_id,shirt_no,snapshot FROM registration_items WHERE registration_id=$1 AND submission_version=$2 ORDER BY shirt_no', [reg.id, reg.submission_version])).rows;
    const ids = items.map(i => i.player_id as string);
    const rules = await this.rules(c, reg.season_id);
    const min = rules.roster?.min ?? 1; const max = rules.roster?.max ?? 60;
    if (items.length < min || items.length > max) throw new AuthError('INVALID_ROSTER', `Roster needs ${min}–${max} players`, 422);
    const reviews = (await c.query(`SELECT id,status,player_a,player_b FROM identity_reviews WHERE season_id=$1 AND (player_a=ANY($2::uuid[]) OR player_b=ANY($2::uuid[]))`, [reg.season_id, ids])).rows;
    if (reviews.some(r => r.status === 'PENDING')) throw conflict('IDENTITY_REVIEW_PENDING', 'Resolve the suspected duplicate identities before approving');
    for (const r of reviews.filter(r => r.status === 'SAME')) {
      const other = ids.includes(r.player_a) ? r.player_b : r.player_a;
      if ((await c.query('SELECT 1 FROM season_players WHERE season_id=$1 AND player_id=$2', [reg.season_id, other])).rowCount) throw conflict('DUPLICATE_PERSON', 'The same person is already approved for another team this season');
    }
    if (!reg.exception_reason && rules.teamCount?.max) {
      const approved = (await c.query('SELECT count(*)::int AS n FROM season_teams WHERE season_id=$1', [reg.season_id])).rows[0].n;
      if (approved >= rules.teamCount.max) throw conflict('SEASON_FULL', 'The season has reached its team limit');
    }
    const team = (await c.query('SELECT name,locality,kit_description,staff FROM teams WHERE id=$1', [reg.team_id])).rows[0];
    const seasonTeam = (await c.query('INSERT INTO season_teams(season_id,team_id,registration_id,snapshot) VALUES($1,$2,$3,$4) RETURNING id', [reg.season_id, reg.team_id, reg.id,
      JSON.stringify({ name: team.name, locality: team.locality, kitDescription: team.kit_description, staff: team.staff, submissionVersion: reg.submission_version })])).rows[0];
    for (const i of items) {
      await c.query('INSERT INTO season_players(season_id,season_team_id,player_id,shirt_no,position,snapshot) VALUES($1,$2,$3,$4,$5,$6)', [reg.season_id, seasonTeam.id, i.player_id, i.shirt_no, i.snapshot.position ?? null, JSON.stringify(i.snapshot)]);
    }
  }

  async get(identity: Identity, id: string) {
    uuid(id); const reg = await this.load(this.store.pool, id);
    const manager = await this.hasAccess(this.permissions.authorize(identity, 'TEAM', reg.team_id, 'TEAM_MANAGER'));
    const organizer = await this.hasAccess(this.permissions.authorize(identity, 'SEASON', reg.season_id, 'ORGANIZER', undefined, true));
    if (!manager && !organizer) await this.permissions.authorizeView(identity, 'SEASON', reg.season_id, 'ORGANIZER');
    if (manager && !organizer) await this.permissions.assertSeasonOpen(reg.season_id);
    const selfReviewBlocked = organizer && (manager || await this.managesTeam(identity, reg));
    const canReview = organizer && !selfReviewBlocked;
    // Read-only season viewers (e.g. admins via authorizeView) keep the organizer's view of the roster but get no actions.
    const role = canReview || (!manager && !organizer) ? 'organizer' : 'manager';
    const canEdit = manager && ['DRAFT', 'NEEDS_UPDATE'].includes(reg.status);
    const actions = {
      canEdit, canSubmit: canEdit,
      canWithdraw: manager && ['DRAFT', 'SUBMITTED', 'NEEDS_UPDATE'].includes(reg.status),
      canReopen: manager && reg.status === 'WITHDRAWN' && reg.season_status === 'REGISTRATION_OPEN' && new Date(reg.registration_deadline) >= new Date(),
      canReview, canGrantException: canReview, selfReviewBlocked,
    };
    const items = reg.status === 'DRAFT' || reg.status === 'NEEDS_UPDATE' ? reg.draft_roster : (await this.store.pool.query('SELECT player_id AS "playerId",shirt_no AS "shirtNo",snapshot FROM registration_items WHERE registration_id=$1 AND submission_version=$2 ORDER BY shirt_no', [id, reg.submission_version])).rows;
    const reviews = (await this.store.pool.query(`SELECT id,status,evidence FROM identity_reviews WHERE season_id=$1 AND (player_a IN (SELECT player_id FROM registration_items WHERE registration_id=$2 AND submission_version=$3) OR player_b IN (SELECT player_id FROM registration_items WHERE registration_id=$2 AND submission_version=$3))`, [reg.season_id, id, reg.submission_version])).rows;
    return {
      id, seasonId: reg.season_id, seasonName: reg.season_name, teamId: reg.team_id, teamName: reg.team_name, status: reg.status, reason: reg.reason, version: reg.version, submissionVersion: reg.submission_version,
      submittedAt: reg.submitted_at, lockedAt: reg.locked_at, exceptionGranted: !!reg.exception_reason, deadline: reg.registration_deadline, seasonStatus: reg.season_status,
      roster: role === 'organizer' || reg.status === 'DRAFT' || reg.status === 'NEEDS_UPDATE' ? items : items.map((i: Row) => ({ ...i, snapshot: { ...i.snapshot, birthDate: undefined } })),
      identityReviews: role === 'organizer' ? reviews : reviews.filter(r => r.status === 'PENDING').length, viewer: role, actions,
    };
  }

  async mine(identity: Identity) {
    return (await this.store.pool.query(`SELECT r.id,r.status,r.version,r.season_id AS "seasonId",s.name AS "seasonName",s.slug AS "seasonSlug",s.status AS "seasonStatus",t.id AS "teamId",t.name AS "teamName"
      FROM registrations r JOIN seasons s ON s.id=r.season_id JOIN teams t ON t.id=r.team_id
      JOIN team_managers m ON m.team_id=t.id AND m.user_id=$1 AND m.ends_at IS NULL
      JOIN role_bindings b ON b.user_id=$1 AND b.role='TEAM_MANAGER' AND b.scope_type='TEAM' AND b.team_id=t.id AND b.revoked_at IS NULL
      JOIN auth_sessions a ON a.id=$2 AND a.revoked_at IS NULL AND a.expires_at>now() ORDER BY r.created_at DESC LIMIT 200`, [identity.userId, identity.sessionId])).rows;
  }

  async listForSeason(identity: Identity, seasonId: string, status?: string) {
    uuid(seasonId); await this.permissions.authorizeView(identity, 'SEASON', seasonId, 'ORGANIZER');
    return (await this.store.pool.query(`SELECT r.id,r.status,r.version,r.submitted_at AS "submittedAt",t.name AS "teamName",t.id AS "teamId",r.submission_version AS "submissionVersion",(r.exception_reason IS NOT NULL) AS "exceptionGranted",
      (SELECT count(*)::int FROM registration_items i WHERE i.registration_id=r.id AND i.submission_version=r.submission_version) AS "players",
      (SELECT count(*)::int FROM identity_reviews v WHERE v.season_id=r.season_id AND v.status='PENDING' AND (v.player_a IN (SELECT player_id FROM registration_items i WHERE i.registration_id=r.id AND i.submission_version=r.submission_version)
        OR v.player_b IN (SELECT player_id FROM registration_items i WHERE i.registration_id=r.id AND i.submission_version=r.submission_version))) AS "pendingIdentityReviews"
      FROM registrations r JOIN teams t ON t.id=r.team_id WHERE r.season_id=$1 AND ($2::text IS NULL OR r.status=$2) ORDER BY r.submitted_at NULLS LAST,r.created_at LIMIT 200`, [seasonId, status ?? null])).rows;
  }

  async listReviews(identity: Identity, seasonId: string, status = 'PENDING') {
    uuid(seasonId); await this.permissions.authorizeView(identity, 'SEASON', seasonId, 'ORGANIZER');
    if (!['PENDING', 'SAME', 'DIFFERENT'].includes(status)) throw invalid('status', 'PENDING, SAME or DIFFERENT');
    const rows = (await this.store.pool.query(`SELECT v.id,v.status,v.evidence,v.reason,
      a.id AS a_id,a.display_name AS a_name,to_char(pa.birth_date,'YYYY-MM-DD') AS a_birth,(SELECT t.name FROM team_memberships m JOIN teams t ON t.id=m.team_id WHERE m.player_id=a.id AND m.ends_at IS NULL LIMIT 1) AS a_team,
      b.id AS b_id,b.display_name AS b_name,to_char(pb.birth_date,'YYYY-MM-DD') AS b_birth,(SELECT t.name FROM team_memberships m JOIN teams t ON t.id=m.team_id WHERE m.player_id=b.id AND m.ends_at IS NULL LIMIT 1) AS b_team
      FROM identity_reviews v JOIN players a ON a.id=v.player_a JOIN players b ON b.id=v.player_b LEFT JOIN player_private_profiles pa ON pa.player_id=a.id LEFT JOIN player_private_profiles pb ON pb.player_id=b.id
      WHERE v.season_id=$1 AND v.status=$2 ORDER BY v.created_at LIMIT 200`, [seasonId, status])).rows;
    const shape = (r: Row, k: string) => ({ id: r[`${k}_id`], displayName: r[`${k}_name`], birthDate: r[`${k}_birth`] ?? null, team: r[`${k}_team`] });
    return rows.map(r => ({ id: r.id, status: r.status, evidence: r.evidence, reason: r.reason, a: shape(r, 'a'), b: shape(r, 'b') }));
  }

  async decideReview(identity: Identity, id: string, input: unknown, requestId: string) {
    uuid(id); const b = object(input, ['decision', 'reason']);
    if (b.decision !== 'SAME' && b.decision !== 'DIFFERENT') throw invalid('decision', 'SAME or DIFFERENT');
    const reason = string(b.reason, 'reason', 5, 500).trim();
    const review0 = (await this.store.pool.query('SELECT season_id FROM identity_reviews WHERE id=$1', [id])).rows[0];
    await this.permissions.authorize(identity, 'SEASON', review0?.season_id ?? NIL, 'ORGANIZER');
    return this.store.transaction(async c => {
      await this.seasonLock(c, review0.season_id);
      const review = (await c.query('SELECT * FROM identity_reviews WHERE id=$1 FOR UPDATE', [id])).rows[0];
      if (review.status !== 'PENDING') throw conflict('ALREADY_DECIDED', 'This review was already decided');
      const row = (await c.query('UPDATE identity_reviews SET status=$2,reason=$3,decided_by=$4,decided_at=now() WHERE id=$1 RETURNING id,status', [id, b.decision, reason, identity.userId])).rows[0];
      await this.permissions.audit(c, identity.userId, 'IDENTITY_REVIEW_DECIDED', 'identity_review', id, { status: 'PENDING' }, { status: row.status }, reason, requestId);
      return row;
    });
  }
}
