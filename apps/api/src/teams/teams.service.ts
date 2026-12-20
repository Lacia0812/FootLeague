import { Injectable } from '@nestjs/common';
import { PoolClient } from 'pg';
import { AuthStore } from '../auth/store';
import { Permissions } from '../auth/permissions';
import { Identity } from '../auth/sessions';
import { AuthError, object, string, uuid } from '../auth/input';
import { fold } from '../seasons/rules';

type Row = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any -- pg rows are untyped
export const conflict = (code: string, message: string) => new AuthError(code, message, 409);
export const notFound = () => new AuthError('NOT_FOUND', 'Not found', 404);
export const invalid = (field: string, message: string) => new AuthError('INVALID_INPUT', 'Check the highlighted fields', 422, { [field]: [message] });
const POSITIONS = ['GK', 'DEF', 'MID', 'FWD', 'FIELD'];

/** Unicode-preserving text: NFC only, never strip diacritics from stored names. */
export function person(value: unknown, field: string, min = 2, max = 100): string {
  const text = string(value, field, min, max).normalize('NFC').replace(/\s+/g, ' ').trim();
  if ([...text].length < min || /[\p{Cc}<>]/u.test(text)) throw invalid(field, 'Invalid characters or length');
  return text;
}
export function optionalText(value: unknown, field: string, max: number): string | null {
  if (value === undefined || value === null || value === '') return null;
  return person(value, field, 1, max);
}
function birthDate(value: unknown): string | null {
  if (value === undefined || value === null || value === '') return null;
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value) || Number.isNaN(Date.parse(value))) throw invalid('birthDate', 'YYYY-MM-DD required');
  const year = Number(value.slice(0, 4));
  if (year < 1950 || value > new Date().toISOString().slice(0, 10)) throw invalid('birthDate', 'Date out of range');
  return value;
}
function contact(value: unknown, field: string): string | null {
  if (value === undefined || value === null || value === '') return null;
  const text = string(value, field, 3, 120).trim();
  if (/[\p{Cc}<>]/u.test(text)) throw invalid(field, 'Invalid characters');
  return text;
}
function staff(value: unknown): { name: string; role: string }[] | undefined {
  if (value === undefined) return undefined;
  if (!Array.isArray(value) || value.length > 20) throw invalid('staff', 'At most 20 staff members');
  return value.map(item => { const o = object(item, ['name', 'role']); return { name: person(o.name, 'staff.name'), role: person(o.role, 'staff.role', 2, 60) }; });
}
function pgError(error: unknown): never {
  const e = error as { code?: string; constraint?: string };
  if (e.code === '23505' && e.constraint === 'team_memberships_active_unique') throw conflict('PLAYER_ALREADY_IN_TEAM', 'Player is already in this team');
  throw error;
}

@Injectable()
export class TeamsService {
  constructor(private readonly store: AuthStore, private readonly permissions: Permissions) {}

  private teamView(r: Row) {
    return { id: r.id, name: r.name, locality: r.locality, kitDescription: r.kit_description, staff: r.staff, version: r.version, contactEmail: r.email ?? null, contactPhone: r.phone ?? null };
  }
  private playerView(r: Row) {
    return { id: r.id, displayName: r.display_name, position: r.position, birthDate: r.birth_date ?? null, email: r.email ?? null, phone: r.phone ?? null, version: r.version, linkedAccount: Boolean(r.user_id) };
  }

  async createTeam(identity: Identity, input: unknown, requestId: string) {
    const b = object(input, ['name', 'locality', 'kitDescription', 'staff', 'contactEmail', 'contactPhone']);
    const name = person(b.name, 'name', 2, 100);
    // Any authenticated account may found a team; the creator becomes its first manager (a new scope, no privilege over existing data).
    const mine = (await this.store.pool.query('SELECT count(*)::int AS n FROM team_managers WHERE user_id=$1 AND ends_at IS NULL', [identity.userId])).rows[0].n;
    if (mine >= 20) throw conflict('MANAGED_TEAM_LIMIT', 'Too many managed teams');
    return this.store.transaction(async c => {
      const team = (await c.query('INSERT INTO teams(name,search_name,locality,kit_description,staff) VALUES($1,$2,$3,$4,$5) RETURNING *', [name, fold(name), optionalText(b.locality, 'locality', 100), optionalText(b.kitDescription, 'kitDescription', 300), JSON.stringify(staff(b.staff) ?? [])])).rows[0];
      await c.query('INSERT INTO team_private_contacts(team_id,email,phone) VALUES($1,$2,$3)', [team.id, contact(b.contactEmail, 'contactEmail'), contact(b.contactPhone, 'contactPhone')]);
      await c.query('INSERT INTO team_managers(team_id,user_id) VALUES($1,$2)', [team.id, identity.userId]);
      await c.query("INSERT INTO role_bindings(user_id,role,scope_type,team_id) VALUES($1,'TEAM_MANAGER','TEAM',$2)", [identity.userId, team.id]);
      await this.permissions.audit(c, identity.userId, 'TEAM_CREATED', 'team', team.id, null, { name }, 'Team created', requestId);
      return this.teamView(team);
    });
  }

  async myTeams(identity: Identity) {
    return (await this.store.pool.query(`SELECT t.id,t.name,t.locality,t.version FROM teams t JOIN team_managers m ON m.team_id=t.id AND m.user_id=$1 AND m.ends_at IS NULL
      JOIN role_bindings r ON r.user_id=$1 AND r.role='TEAM_MANAGER' AND r.scope_type='TEAM' AND r.team_id=t.id AND r.revoked_at IS NULL
      JOIN auth_sessions a ON a.id=$2 AND a.revoked_at IS NULL AND a.expires_at>now() ORDER BY t.name,t.id`, [identity.userId, identity.sessionId])).rows;
  }

  private async teamRow(db: { query: PoolClient['query'] }, id: string, lock = false): Promise<Row> {
    const row = (await db.query(`SELECT t.*,p.email,p.phone FROM teams t LEFT JOIN team_private_contacts p ON p.team_id=t.id WHERE t.id=$1${lock ? ' FOR UPDATE OF t' : ''}`, [id])).rows[0];
    if (!row) throw notFound();
    return row;
  }

  async getTeam(identity: Identity, id: string) {
    uuid(id); await this.permissions.authorize(identity, 'TEAM', id, 'TEAM_MANAGER');
    return this.teamView(await this.teamRow(this.store.pool, id));
  }

  async updateTeam(identity: Identity, id: string, input: unknown, requestId: string) {
    uuid(id); const b = object(input, ['expectedVersion', 'name', 'locality', 'kitDescription', 'staff', 'contactEmail', 'contactPhone']);
    await this.permissions.authorize(identity, 'TEAM', id, 'TEAM_MANAGER');
    if (!Number.isSafeInteger(b.expectedVersion)) throw invalid('expectedVersion', 'Required');
    return this.store.transaction(async c => {
      const before = await this.teamRow(c, id, true);
      if (before.version !== b.expectedVersion) throw conflict('VERSION_CONFLICT', 'Team changed; reload before saving');
      const name = b.name === undefined ? before.name : person(b.name, 'name', 2, 100);
      const row = (await c.query('UPDATE teams SET name=$2,search_name=$3,locality=$4,kit_description=$5,staff=$6 WHERE id=$1 RETURNING *', [id, name, fold(name),
        b.locality === undefined ? before.locality : optionalText(b.locality, 'locality', 100), b.kitDescription === undefined ? before.kit_description : optionalText(b.kitDescription, 'kitDescription', 300),
        JSON.stringify(staff(b.staff) ?? before.staff)])).rows[0];
      if (b.contactEmail !== undefined || b.contactPhone !== undefined) {
        await c.query('UPDATE team_private_contacts SET email=$2,phone=$3 WHERE team_id=$1', [id, b.contactEmail === undefined ? before.email : contact(b.contactEmail, 'contactEmail'), b.contactPhone === undefined ? before.phone : contact(b.contactPhone, 'contactPhone')]);
      }
      // Season snapshots (season_teams.snapshot) are deliberately not touched: root edits are never retroactive.
      await this.permissions.audit(c, identity.userId, 'TEAM_UPDATED', 'team', id, { name: before.name, locality: before.locality }, { name, locality: row.locality }, 'Team updated', requestId);
      return this.teamView({ ...row, email: before.email, phone: before.phone });
    });
  }

  async listPlayers(identity: Identity, teamId: string) {
    uuid(teamId); await this.permissions.authorize(identity, 'TEAM', teamId, 'TEAM_MANAGER');
    return (await this.store.pool.query(`SELECT p.id,p.display_name,p.position,p.version,p.user_id,to_char(v.birth_date,'YYYY-MM-DD') AS birth_date,v.email,v.phone FROM team_memberships m JOIN players p ON p.id=m.player_id
      LEFT JOIN player_private_profiles v ON v.player_id=p.id WHERE m.team_id=$1 AND m.ends_at IS NULL ORDER BY p.search_name,p.id LIMIT 200`, [teamId])).rows.map(r => this.playerView(r));
  }

  async addPlayer(identity: Identity, teamId: string, input: unknown, requestId: string) {
    uuid(teamId); const b = object(input, ['displayName', 'position', 'birthDate', 'email', 'phone']);
    await this.permissions.authorize(identity, 'TEAM', teamId, 'TEAM_MANAGER');
    const name = person(b.displayName, 'displayName', 2, 100);
    if (b.position !== undefined && b.position !== null && !POSITIONS.includes(b.position as string)) throw invalid('position', POSITIONS.join(', '));
    const birth = birthDate(b.birthDate);
    try {
      return await this.store.transaction(async c => {
        await this.teamRow(c, teamId, true);
        if ((await c.query('SELECT count(*)::int AS n FROM team_memberships WHERE team_id=$1 AND ends_at IS NULL', [teamId])).rows[0].n >= 60) throw conflict('TEAM_PLAYER_LIMIT', 'Too many players in team');
        // Names are never identity: two people may share a name, so a new row is always created.
        const player = (await c.query('INSERT INTO players(display_name,search_name,position) VALUES($1,$2,$3) RETURNING *', [name, fold(name), (b.position as string) ?? null])).rows[0];
        await c.query('INSERT INTO player_private_profiles(player_id,birth_date,email,phone) VALUES($1,$2,$3,$4)', [player.id, birth, contact(b.email, 'email'), contact(b.phone, 'phone')]);
        await c.query('INSERT INTO team_memberships(team_id,player_id,starts_at) VALUES($1,$2,now())', [teamId, player.id]);
        player.user_id = await this.linkAccount(c, player.id, contact(b.email, 'email'));
        await this.permissions.audit(c, identity.userId, 'PLAYER_ADDED', 'player', player.id, null, { teamId, name }, 'Player added to team', requestId);
        return this.playerView({ ...player, birth_date: birth, email: b.email ?? null, phone: b.phone ?? null });
      });
    } catch (e) { return pgError(e); }
  }

  async updatePlayer(identity: Identity, teamId: string, playerId: string, input: unknown, requestId: string) {
    uuid(teamId); uuid(playerId); const b = object(input, ['expectedVersion', 'displayName', 'position', 'birthDate', 'email', 'phone']);
    await this.permissions.authorize(identity, 'TEAM', teamId, 'TEAM_MANAGER');
    if (!Number.isSafeInteger(b.expectedVersion)) throw invalid('expectedVersion', 'Required');
    return this.store.transaction(async c => {
      // A manager can only edit players currently in their own team (ID swap in the URL cannot reach another team's player).
      const before = (await c.query(`SELECT p.*,to_char(v.birth_date,'YYYY-MM-DD') AS birth_date,v.email,v.phone FROM players p JOIN team_memberships m ON m.player_id=p.id AND m.team_id=$2 AND m.ends_at IS NULL
        LEFT JOIN player_private_profiles v ON v.player_id=p.id WHERE p.id=$1 FOR UPDATE OF p`, [playerId, teamId])).rows[0];
      if (!before) throw notFound();
      if (before.version !== b.expectedVersion) throw conflict('VERSION_CONFLICT', 'Player changed; reload before saving');
      const name = b.displayName === undefined ? before.display_name : person(b.displayName, 'displayName', 2, 100);
      if (b.position !== undefined && b.position !== null && !POSITIONS.includes(b.position as string)) throw invalid('position', POSITIONS.join(', '));
      const birth = b.birthDate === undefined ? before.birth_date : birthDate(b.birthDate);
      const row = (await c.query('UPDATE players SET display_name=$2,search_name=$3,position=$4 WHERE id=$1 RETURNING *', [playerId, name, fold(name), b.position === undefined ? before.position : b.position])).rows[0];
      await c.query('UPDATE player_private_profiles SET birth_date=$2,email=$3,phone=$4 WHERE player_id=$1', [playerId, birth, b.email === undefined ? before.email : contact(b.email, 'email'), b.phone === undefined ? before.phone : contact(b.phone, 'phone')]);
      row.user_id = await this.linkAccount(c, playerId, b.email === undefined ? before.email : contact(b.email, 'email'));
      // Approved season rosters keep their own snapshot; this edit only changes the master record.
      await this.permissions.audit(c, identity.userId, 'PLAYER_UPDATED', 'player', playerId, { name: before.display_name }, { name }, 'Player updated', requestId);
      return this.playerView({ ...row, birth_date: birth, email: before.email, phone: before.phone });
    });
  }

  /** P21.U5: a player whose (manager-entered) email belongs to an active account is linked to it, so they can answer match availability themselves. Never unlinks. */
  private async linkAccount(c: { query: PoolClient['query'] }, playerId: string, email: string | null | undefined): Promise<string | null> {
    if (email) await c.query(`UPDATE players SET user_id=(SELECT id FROM users WHERE email_normalized=lower(btrim($2)) AND status='ACTIVE') WHERE id=$1 AND user_id IS NULL`, [playerId, email]);
    return (await c.query('SELECT user_id FROM players WHERE id=$1', [playerId])).rows[0]?.user_id ?? null;
  }

  /** P21.U8: unlink a player from their account. The private email is cleared too, otherwise the next edit would link it again.
   *  Past self-reported availability stays as history; the former account can no longer answer for this player. */
  async unlinkPlayer(identity: Identity, teamId: string, playerId: string, requestId: string) {
    uuid(teamId); uuid(playerId); await this.permissions.authorize(identity, 'TEAM', teamId, 'TEAM_MANAGER');
    return this.store.transaction(async c => {
      const before = (await c.query(`SELECT p.* FROM players p JOIN team_memberships m ON m.player_id=p.id AND m.team_id=$2 AND m.ends_at IS NULL WHERE p.id=$1 FOR UPDATE OF p`, [playerId, teamId])).rows[0];
      if (!before) throw notFound();
      if (!before.user_id) throw conflict('NOT_LINKED', 'Player is not linked to an account');
      const row = (await c.query('UPDATE players SET user_id=NULL WHERE id=$1 RETURNING *', [playerId])).rows[0];
      await c.query('UPDATE player_private_profiles SET email=NULL WHERE player_id=$1', [playerId]);
      await this.permissions.audit(c, identity.userId, 'PLAYER_UNLINKED', 'player', playerId, { linked: true }, { linked: false }, 'Player account unlinked', requestId);
      const v = (await c.query(`SELECT to_char(birth_date,'YYYY-MM-DD') AS birth_date,phone FROM player_private_profiles WHERE player_id=$1`, [playerId])).rows[0] ?? {};
      return this.playerView({ ...row, birth_date: v.birth_date, email: null, phone: v.phone });
    });
  }

  async removePlayer(identity: Identity, teamId: string, playerId: string, requestId: string) {
    uuid(teamId); uuid(playerId); await this.permissions.authorize(identity, 'TEAM', teamId, 'TEAM_MANAGER');
    return this.store.transaction(async c => {
      const result = await c.query('UPDATE team_memberships SET ends_at=now() WHERE team_id=$1 AND player_id=$2 AND ends_at IS NULL', [teamId, playerId]);
      if (!result.rowCount) throw notFound();
      await this.permissions.audit(c, identity.userId, 'PLAYER_REMOVED', 'player', playerId, { teamId }, { ended: true }, 'Player left team', requestId);
      return { removed: true };
    });
  }
}
