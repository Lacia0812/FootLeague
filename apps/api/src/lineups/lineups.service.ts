import { Injectable } from '@nestjs/common';
import { PoolClient } from 'pg';
import { AuthStore } from '../auth/store';
import { Permissions } from '../auth/permissions';
import { Identity } from '../auth/sessions';
import { AuthError, object, string, uuid } from '../auth/input';
import { blocking, defaultLimits, LineupInput, LineupIssue, LineupLimits, RosterPlayer, validateLineup } from './eligibility';

type Row = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any -- pg rows are untyped
type Q = { query: PoolClient['query'] };
const conflict = (code: string, message: string) => new AuthError(code, message, 409);
const invalid = (field: string, message: string) => new AuthError('INVALID_INPUT', 'Check the highlighted fields', 422, { [field]: [message] });
const DEFAULT_DEADLINE_MINUTES = 60;

/** FR-17 / FR-26 (pre-match part): lineup revisions, eligibility checks, late-submission exception and lock before kick-off. */
@Injectable()
export class LineupsService {
  constructor(private readonly store: AuthStore, private readonly permissions: Permissions) {}

  private async match(c: Q, matchId: string, lock = false) {
    const m = (await c.query(`SELECT m.id,m.season_id,m.status,m.phase,m.round_no,m.label FROM matches m WHERE m.id=$1${lock ? ' FOR UPDATE OF m' : ''}`, [matchId])).rows[0];
    if (!m) throw new AuthError('FORBIDDEN', 'Permission denied', 403);
    return m as Row;
  }

  /** Team managers act for their own team; organizers of the season may act for any team (and alone may grant late exceptions). */
  private async access(identity: Identity, m: Row, seasonTeamId: string, view = false): Promise<{ organizer: boolean }> {
    const st = (await this.store.pool.query('SELECT st.team_id FROM season_teams st JOIN match_slots s ON s.resolved_team_id=st.id AND s.match_id=$2 WHERE st.id=$1', [seasonTeamId, m.id])).rows[0];
    if (!st) throw new AuthError('FORBIDDEN', 'Permission denied', 403);
    try { await this.permissions[view ? 'authorizeView' : 'authorize'](identity, 'SEASON', m.season_id, 'ORGANIZER'); return { organizer: true }; } catch { /* fall through to team manager */ }
    await this.permissions.authorize(identity, 'TEAM', st.team_id, 'TEAM_MANAGER');
    await this.permissions.assertSeasonOpen(m.season_id, view); // P21.U6: giải bị treo/xóa
    return { organizer: false };
  }

  private async setup(c: Q, m: Row) {
    const rule = (await c.query('SELECT rules_json FROM rule_versions WHERE season_id=$1 AND locked_at IS NOT NULL ORDER BY version_no DESC LIMIT 1', [m.season_id])).rows[0];
    const cfg = rule?.rules_json?.lineup ?? {};
    const limits: LineupLimits = { startersMax: cfg.startersMax ?? defaultLimits.startersMax, startersMin: cfg.startersMin ?? defaultLimits.startersMin, substitutesMax: cfg.substitutesMax ?? defaultLimits.substitutesMax };
    const kick = (await c.query(`SELECT a.starts_at FROM schedule_assignments a JOIN seasons s ON s.published_schedule_id=a.schedule_version_id WHERE a.match_id=$1 AND s.id=$2`, [m.id, m.season_id])).rows[0]?.starts_at ?? null;
    return { limits, kickoff: kick ? new Date(kick) : null, deadlineMinutes: (cfg.submitDeadlineMinutes ?? DEFAULT_DEADLINE_MINUTES) as number };
  }

  /** Roster with the live facts the rules need: approval, suspension to serve, unresolved discipline (BR-05). */
  private async roster(c: Q, m: Row, seasonTeamId: string, kickoff: Date | null) {
    const at = (kickoff ?? new Date()).toISOString();
    const rows = (await c.query(`SELECT sp.id,sp.shirt_no,sp.position,sp.eligibility_status,COALESCE(sp.snapshot->>'name',p.display_name) AS name,
      EXISTS(SELECT 1 FROM discipline_decisions d WHERE d.season_player_id=sp.id AND d.status='APPROVED' AND (
        (d.games IS NOT NULL AND d.games > (SELECT count(*) FROM suspension_services s WHERE s.decision_id=d.id)) OR (d.starts_at IS NOT NULL AND d.starts_at<=$3 AND d.ends_at>$3))) AS suspended,
      (EXISTS(SELECT 1 FROM discipline_decisions d WHERE d.season_player_id=sp.id AND d.status IN ('PROPOSED','REVIEW_REQUIRED'))
        OR EXISTS(SELECT 1 FROM match_events e JOIN matches pm ON pm.id=e.match_id WHERE e.season_player_id=sp.id AND e.type IN ('YELLOW_CARD','RED_CARD') AND pm.id<>$2 AND pm.status IN ('FINISHED','SUBMITTED'))) AS pending
      ,av.status AS availability,av.note AS availability_note,av.self_reported
      FROM season_players sp JOIN players p ON p.id=sp.player_id LEFT JOIN match_availability av ON av.match_id=$2 AND av.season_player_id=sp.id
      WHERE sp.season_team_id=$1 ORDER BY sp.shirt_no`, [seasonTeamId, m.id, at])).rows;
    const map = new Map<string, RosterPlayer>(rows.map(r => [r.id as string, { id: r.id, eligibility: r.eligibility_status, suspended: r.suspended, pendingDiscipline: r.pending }]));
    return { rows, map };
  }

  private async latest(c: Q, matchId: string, seasonTeamId: string, onlySubmitted = false) {
    const rev = (await c.query(`SELECT * FROM lineup_revisions WHERE match_id=$1 AND season_team_id=$2${onlySubmitted ? ' AND submitted_at IS NOT NULL' : ''} ORDER BY version_no DESC LIMIT 1`, [matchId, seasonTeamId])).rows[0];
    if (!rev) return null;
    const entries = (await c.query('SELECT season_player_id,starter,captain,goalkeeper,formation_position FROM lineup_entries WHERE lineup_revision_id=$1', [rev.id])).rows;
    return { rev: rev as Row, entries: entries as Row[] };
  }
  private toInput(l: { rev: Row; entries: Row[] }): LineupInput {
    return { starters: l.entries.filter(e => e.starter).map(e => ({ id: e.season_player_id, position: e.formation_position ?? undefined })), substitutes: l.entries.filter(e => !e.starter).map(e => e.season_player_id),
      captainId: l.entries.find(e => e.captain)?.season_player_id ?? null, goalkeeperId: l.entries.find(e => e.goalkeeper)?.season_player_id ?? null, formation: l.rev.formation };
  }
  private editableMatch(m: Row) { if (!['DRAFT', 'SCHEDULED'].includes(m.status) || m.phase !== 'NOT_STARTED') throw conflict('LINEUP_LOCKED', 'The match has started or is closed; lineups can no longer change'); }

  async get(identity: Identity, matchId: string, seasonTeamId: string) {
    uuid(matchId); uuid(seasonTeamId);
    const c = this.store.pool; const m = await this.match(c, matchId); const who = await this.access(identity, m, seasonTeamId, true);
    const { limits, kickoff, deadlineMinutes } = await this.setup(c, m); const roster = await this.roster(c, m, seasonTeamId, kickoff);
    const l = await this.latest(c, matchId, seasonTeamId);
    const issues = l ? validateLineup(this.toInput(l), roster.map, limits, { strict: false }) : [];
    return {
      matchId, seasonTeamId, limits, kickoff: kickoff?.toISOString() ?? null, deadline: kickoff ? new Date(kickoff.getTime() - deadlineMinutes * 60_000).toISOString() : null,
      roster: roster.rows.map(r => ({ id: r.id, name: r.name, shirtNo: r.shirt_no, position: r.position, eligibility: r.eligibility_status, suspended: r.suspended, pendingDiscipline: r.pending, availability: r.availability ?? null, availabilityNote: r.availability_note ?? null, selfReported: r.self_reported ?? null })),
      lineup: l && { versionNo: l.rev.version_no, submitted: !!l.rev.submitted_at, locked: !!l.rev.locked_at, late: l.rev.late, formation: l.rev.formation, captainId: l.entries.find(e => e.captain)?.season_player_id ?? null,
        goalkeeperId: l.entries.find(e => e.goalkeeper)?.season_player_id ?? null, starters: l.entries.filter(e => e.starter).map(e => ({ seasonPlayerId: e.season_player_id, position: e.formation_position })), substitutes: l.entries.filter(e => !e.starter).map(e => e.season_player_id) },
      version: l?.rev.version_no ?? 0, issues, viewer: who.organizer ? 'organizer' : 'manager',
    };
  }

  /**
   * P21.U5: a player's availability for one match. The player (linked account) answers for themself; the team manager or organizer can record it for them.
   * Only before kick-off. Advisory only: eligibility and lineup rules are unchanged.
   */
  async setAvailability(identity: Identity, matchId: string, seasonTeamId: string, input: unknown, requestId: string) {
    uuid(matchId); uuid(seasonTeamId);
    const b = object(input, ['seasonPlayerId', 'status', 'note']);
    const playerId = uuid(b.seasonPlayerId);
    if (!['AVAILABLE', 'UNAVAILABLE', 'MAYBE'].includes(b.status as string)) throw invalid('status', 'AVAILABLE, UNAVAILABLE or MAYBE');
    const note = b.note === undefined || b.note === null || b.note === '' ? null : string(b.note, 'note', 1, 200).trim();
    const m = await this.match(this.store.pool, matchId);
    const sp = (await this.store.pool.query('SELECT sp.id,p.user_id FROM season_players sp JOIN players p ON p.id=sp.player_id WHERE sp.id=$1 AND sp.season_team_id=$2', [playerId, seasonTeamId])).rows[0];
    if (!sp) throw new AuthError('NOT_FOUND', 'Player not in this team', 404);
    const self = sp.user_id === identity.userId;
    if (!self) await this.access(identity, m, seasonTeamId); else {
      const inMatch = (await this.store.pool.query('SELECT 1 FROM match_slots WHERE match_id=$1 AND resolved_team_id=$2', [matchId, seasonTeamId])).rowCount;
      if (!inMatch) throw new AuthError('FORBIDDEN', 'Permission denied', 403);
      await this.permissions.assertSeasonOpen(m.season_id);
    }
    if (!['SCHEDULED', 'POSTPONED'].includes(m.status)) throw new AuthError('MATCH_STARTED', 'Availability can only change before kick-off', 409);
    return this.store.transaction(async c => {
      const before = (await c.query('SELECT status,note FROM match_availability WHERE match_id=$1 AND season_player_id=$2', [matchId, playerId])).rows[0] ?? null;
      await c.query(`INSERT INTO match_availability(match_id,season_player_id,status,note,set_by,self_reported) VALUES($1,$2,$3,$4,$5,$6)
        ON CONFLICT(match_id,season_player_id) DO UPDATE SET status=EXCLUDED.status,note=EXCLUDED.note,set_by=EXCLUDED.set_by,self_reported=EXCLUDED.self_reported,updated_at=now()`, [matchId, playerId, b.status, note, identity.userId, self]);
      await this.permissions.audit(c, identity.userId, 'AVAILABILITY_SET', 'match', matchId, before, { seasonPlayerId: playerId, status: b.status, note, self }, self ? 'Player availability' : 'Availability recorded by team staff', requestId);
      return { matchId, seasonPlayerId: playerId, status: b.status, note, selfReported: self };
    });
  }

  async save(identity: Identity, matchId: string, seasonTeamId: string, input: unknown, requestId: string) {
    uuid(matchId); uuid(seasonTeamId);
    const b = object(input, ['starters', 'substitutes', 'captainId', 'goalkeeperId', 'formation', 'submit', 'expectedVersion', 'exceptionReason']);
    if (!Array.isArray(b.starters) || b.starters.length > 30) throw invalid('starters', 'List of starters required');
    const starters = b.starters.map(s => { const o = object(s, ['seasonPlayerId', 'position']); return { id: uuid(o.seasonPlayerId), position: o.position === undefined ? undefined : string(o.position, 'position', 1, 20).trim() }; });
    const subs = b.substitutes === undefined ? [] : Array.isArray(b.substitutes) && b.substitutes.length <= 40 ? b.substitutes.map(s => uuid(s)) : (() => { throw invalid('substitutes', 'List of player ids required'); })();
    const captainId = b.captainId === undefined || b.captainId === null ? null : uuid(b.captainId); const goalkeeperId = b.goalkeeperId === undefined || b.goalkeeperId === null ? null : uuid(b.goalkeeperId);
    const formation = b.formation === undefined || b.formation === null || b.formation === '' ? null : string(b.formation, 'formation', 3, 12).trim();
    const submit = b.submit === true; if (b.submit !== undefined && typeof b.submit !== 'boolean') throw invalid('submit', 'Boolean required');
    if (typeof b.expectedVersion !== 'number' || !Number.isInteger(b.expectedVersion) || b.expectedVersion < 0) throw invalid('expectedVersion', 'Integer ≥ 0 required');
    const exception = b.exceptionReason === undefined ? null : string(b.exceptionReason, 'exceptionReason', 3, 300).trim();
    const match0 = await this.match(this.store.pool, matchId); const who = await this.access(identity, match0, seasonTeamId);
    return this.store.transaction(async c => {
      await c.query("SELECT pg_advisory_xact_lock(hashtextextended('lineup:'||$1||$2,0))", [matchId, seasonTeamId]);
      const m = await this.match(c, matchId, true); this.editableMatch(m);
      const current = await this.latest(c, matchId, seasonTeamId);
      if ((current?.rev.version_no ?? 0) !== b.expectedVersion) throw conflict('STALE_LINEUP', 'The lineup was changed by someone else; reload before saving');
      if (current?.rev.locked_at) throw conflict('LINEUP_LOCKED', 'The lineup is locked');
      const { limits, kickoff, deadlineMinutes } = await this.setup(c, m); const roster = await this.roster(c, m, seasonTeamId, kickoff);
      const lineup: LineupInput = { starters, substitutes: subs, captainId, goalkeeperId, formation };
      const issues = validateLineup(lineup, roster.map, limits, { strict: false });
      // A saved draft only has to be structurally sound; a submission must pass every rule.
      const structural: LineupIssue[] = issues.filter(i => ['DUPLICATE_PLAYER', 'PLAYER_NOT_IN_TEAM', 'STARTERS_TOO_MANY', 'SUBSTITUTES_TOO_MANY'].includes(i.code));
      const errors = submit ? blocking(issues) : structural;
      if (errors.length) throw new AuthError('LINEUP_INVALID', 'The lineup breaks eligibility rules', 422, { issues: errors.map(i => `${i.code}:${i.playerId ?? ''}:${i.message}`) });
      let late = false;
      if (submit && kickoff && Date.now() > kickoff.getTime() - deadlineMinutes * 60_000) {
        if (!who.organizer) throw conflict('LINEUP_DEADLINE_PASSED', 'The lineup deadline has passed; ask the organizer for an exception');
        if (!exception) throw invalid('exceptionReason', 'A reason is required for a late submission');
        late = true;
      }
      const no = (current?.rev.version_no ?? 0) + 1;
      const rev = (await c.query('INSERT INTO lineup_revisions(match_id,season_team_id,version_no,created_by,formation,late,exception_reason) VALUES($1,$2,$3,$4,$5,$6,$7) RETURNING id', [matchId, seasonTeamId, no, identity.userId, formation, late, late ? exception : null])).rows[0];
      for (const s of starters) await c.query('INSERT INTO lineup_entries(lineup_revision_id,season_team_id,season_player_id,starter,captain,goalkeeper,formation_position) VALUES($1,$2,$3,true,$4,$5,$6)', [rev.id, seasonTeamId, s.id, s.id === captainId, s.id === goalkeeperId, s.position ?? null]);
      for (const s of subs) await c.query('INSERT INTO lineup_entries(lineup_revision_id,season_team_id,season_player_id,starter,captain) VALUES($1,$2,$3,false,$4)', [rev.id, seasonTeamId, s, s === captainId]);
      if (submit) await c.query('UPDATE lineup_revisions SET submitted_at=now(),submitted_by=$2 WHERE id=$1', [rev.id, identity.userId]);
      await this.permissions.audit(c, identity.userId, late ? 'LINEUP_SUBMITTED_LATE' : submit ? 'LINEUP_SUBMITTED' : 'LINEUP_DRAFT_SAVED', 'match', matchId, current && { versionNo: current.rev.version_no }, { seasonTeamId, versionNo: no, starters: starters.length, substitutes: subs.length }, late ? exception! : submit ? 'Lineup submitted' : 'Lineup draft saved', requestId);
      return { versionNo: no, submitted: submit, late, issues: issues.filter(i => i.severity === 'WARNING' || !submit) };
    });
  }

  /** Re-runs the full rules with current discipline facts, e.g. when a ban appeared after submission. */
  async recheck(identity: Identity, matchId: string, seasonTeamId: string) {
    uuid(matchId); uuid(seasonTeamId);
    const c = this.store.pool; const m = await this.match(c, matchId); await this.access(identity, m, seasonTeamId);
    const { limits, kickoff } = await this.setup(c, m); const l = await this.latest(c, matchId, seasonTeamId, true);
    if (!l) return { ready: false, issues: [{ code: 'MISSING_LINEUP', severity: 'ERROR', message: 'No submitted lineup' }] };
    const issues = validateLineup(this.toInput(l), (await this.roster(c, m, seasonTeamId, kickoff)).map, limits, { strict: true });
    return { ready: blocking(issues).length === 0, versionNo: l.rev.version_no, issues };
  }

  /** Pre-kick-off lock for both teams. All-or-nothing: any blocking issue refuses the lock and names the players. */
  async lock(identity: Identity, matchId: string, requestId: string) {
    uuid(matchId);
    const m0 = await this.match(this.store.pool, matchId); await this.permissions.authorize(identity, 'SEASON', m0.season_id, 'ORGANIZER');
    return this.store.transaction(c => this.lockWithin(c, matchId, identity.userId, requestId));
  }

  /** Lock inside the caller's transaction (kick-off calls this). Already-locked revisions stay as they are. */
  async lockWithin(c: PoolClient, matchId: string, userId: string, requestId: string) {
    {
      const m = await this.match(c, matchId, true); this.editableMatch(m);
      const teams = (await c.query('SELECT resolved_team_id FROM match_slots WHERE match_id=$1 ORDER BY side', [matchId])).rows.map(r => r.resolved_team_id as string | null);
      if (teams.some(t => !t)) throw conflict('TEAMS_NOT_DECIDED', 'Both teams must be known before lineups can be locked');
      const { limits, kickoff } = await this.setup(c, m); const problems: Record<string, string[]> = {}; const revs: string[] = [];
      for (const t of teams as string[]) {
        await c.query("SELECT pg_advisory_xact_lock(hashtextextended('lineup:'||$1||$2,0))", [matchId, t]);
        const l = await this.latest(c, matchId, t, true);
        if (!l) { problems[t] = ['MISSING_LINEUP']; continue; }
        const issues = blocking(validateLineup(this.toInput(l), (await this.roster(c, m, t, kickoff)).map, limits, { strict: true }));
        if (issues.length) problems[t] = issues.map(i => `${i.code}:${i.playerId ?? ''}`); else revs.push(l.rev.id);
      }
      if (Object.keys(problems).length) throw new AuthError('LINEUP_NOT_READY', 'Lineups cannot be locked: fix the listed players first', 422, Object.fromEntries(Object.entries(problems).map(([k, v]) => [k, v])));
      await c.query('UPDATE lineup_revisions SET locked_at=now() WHERE id=ANY($1::uuid[]) AND locked_at IS NULL', [revs]);
      await this.permissions.audit(c, userId, 'LINEUPS_LOCKED', 'match', matchId, null, { revisions: revs }, 'Lineups verified and locked before kick-off', requestId);
      return { locked: true, revisions: revs };
    }
  }
}
