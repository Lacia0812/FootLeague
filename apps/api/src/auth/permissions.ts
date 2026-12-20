import { Injectable } from '@nestjs/common';
import { randomUUID } from 'node:crypto';
import { PoolClient } from 'pg';
import { AuthStore } from './store';
import { Identity } from './sessions';
import { AuthError, email, object, passwordInput, string, uuid } from './input';
import { hashPassword } from './crypto';
import { expireLocks, LOCK_DURATIONS } from './locks';

export type Scope = 'ORGANIZATION' | 'SEASON' | 'TEAM' | 'MATCH';
const tables = { ORGANIZATION: 'organizations', SEASON: 'seasons', TEAM: 'teams', MATCH: 'matches' } as const;
const columns = { ORGANIZATION: 'organization_id', SEASON: 'season_id', TEAM: 'team_id', MATCH: 'match_id' } as const;
const denied = () => new AuthError('FORBIDDEN', 'Permission denied', 403);
/** Search fragment for ILIKE: at most 100 chars, LIKE wildcards escaped (backslash is the default escape). */
/** Admin account filters: by active role, spectator-only (no other role), locked, or linked to a player profile. */
const USER_FILTERS = ['ALL', 'SPECTATOR_ONLY', 'ORGANIZER', 'TEAM_MANAGER', 'REFEREE', 'VENUE_OWNER', 'VENUE_STAFF', 'ADMIN', 'LOCKED', 'PLAYER'];
const USER_FILTER_SQL = `($2='ALL'
  OR ($2='SPECTATOR_ONLY' AND NOT EXISTS(SELECT 1 FROM role_bindings b WHERE b.user_id=u.id AND b.revoked_at IS NULL AND b.role<>'SPECTATOR'))
  OR ($2='LOCKED' AND u.status='LOCKED')
  OR ($2='PLAYER' AND EXISTS(SELECT 1 FROM players p WHERE p.user_id=u.id))
  OR EXISTS(SELECT 1 FROM role_bindings b WHERE b.user_id=u.id AND b.revoked_at IS NULL AND b.role=$2))`;
const like = (q: unknown) => (typeof q === 'string' ? q.trim().slice(0, 100) : '').replace(/[\\%_]/g, '\\$&');
/** Readable match name: "Home – Away · Season" (falls back to the label/round when slots are unresolved). */
const matchName = (m: string) => `COALESCE((SELECT string_agg(st.snapshot->>'name',' – ' ORDER BY sl.side DESC) FROM match_slots sl JOIN season_teams st ON st.id=sl.resolved_team_id WHERE sl.match_id=${m}.id),${m}.label,'Vòng '||${m}.round_no)||' · '||(SELECT name FROM seasons WHERE id=${m}.season_id)`;
@Injectable()
export class Permissions {
  constructor(private readonly store: AuthStore) {}
  async bindings(userId: string) {
    return (await this.store.pool.query('SELECT id,role,scope_type,organization_id,season_id,team_id,match_id,venue_id FROM role_bindings WHERE user_id=$1 AND revoked_at IS NULL ORDER BY created_at,id', [userId])).rows;
  }
  /** Bindings plus active referee-crew memberships (REFEREE comes from referee_team_members, not role_bindings), for display only. */
  async displayRoles(userId: string) {
    const crews = (await this.store.pool.query(`SELECT DISTINCT t.id AS referee_team_id,t.name AS scope_name FROM referee_team_members m JOIN referee_profiles rp ON rp.id=m.referee_id JOIN referee_teams t ON t.id=m.referee_team_id
      WHERE rp.user_id=$1 AND m.starts_at<=now() AND (m.ends_at IS NULL OR m.ends_at>now()) ORDER BY t.name`, [userId])).rows;
    return [...await this.bindings(userId), ...crews.map(r => ({ id: null, role: 'REFEREE', scope_type: 'REFEREE_TEAM', referee_team_id: r.referee_team_id, scope_name: r.scope_name }))];
  }
  async admin(c: PoolClient, identity: Identity): Promise<void> {
    const result = await c.query("SELECT r.id FROM role_bindings r JOIN users u ON u.id=r.user_id JOIN auth_sessions s ON s.user_id=u.id WHERE r.user_id=$1 AND r.role='ADMIN' AND r.scope_type='SYSTEM' AND r.revoked_at IS NULL AND u.status='ACTIVE' AND s.id=$2 AND s.revoked_at IS NULL AND s.expires_at>now()", [identity.userId, identity.sessionId]);
    if (!result.rowCount) throw denied();
  }
  async isAdmin(identity: Identity, c?: PoolClient): Promise<boolean> {
    const db = c ?? this.store.pool;
    return !!(await db.query("SELECT 1 FROM role_bindings r JOIN users u ON u.id=r.user_id JOIN auth_sessions s ON s.user_id=u.id WHERE r.user_id=$1 AND r.role='ADMIN' AND r.scope_type='SYSTEM' AND r.revoked_at IS NULL AND u.status='ACTIVE' AND s.id=$2 AND s.revoked_at IS NULL AND s.expires_at>now()", [identity.userId, identity.sessionId])).rowCount;
  }
  /** Read-only access: an active system admin may view any season's management data (SRS 3.2 "Hỗ trợ"); writes keep using authorize(). */
  async authorizeView(identity: Identity, scope: Scope, id: string, role: 'ORGANIZER' | 'TEAM_MANAGER' | 'REFEREE', c?: PoolClient): Promise<void> {
    if (await this.isAdmin(identity, c)) { uuid(id); return; }
    return this.authorize(identity, scope, id, role, c, true);
  }
  /**
   * P21.U6: an admin-suspended season refuses every write (423); a deleted one behaves as not found for everyone but the admin console.
   * Called by authorize() for SEASON/MATCH scopes and by services that act on a season through a TEAM scope (registrations, lineups).
   */
  async assertSeasonOpen(seasonId: string | null | undefined, read = false, c?: PoolClient): Promise<void> {
    if (!seasonId) return;
    const s = (await (c ?? this.store.pool).query('SELECT suspended_at,deleted_at FROM seasons WHERE id=$1', [seasonId])).rows[0];
    if (!s) return;
    if (s.deleted_at) throw new AuthError('NOT_FOUND', 'Season not found', 404);
    if (s.suspended_at && !read) throw new AuthError('SEASON_SUSPENDED', 'This season is suspended by an administrator', 423);
  }
  async audit(c: PoolClient, actor: string, action: string, type: string, id: string, before: unknown, after: unknown, reason: string, requestId: string): Promise<void> {
    await c.query('INSERT INTO audit_logs(actor_id,action,object_type,object_id,before_data,after_data,reason,request_id) VALUES($1,$2,$3,$4,$5,$6,$7,$8)', [actor, action, type, id, JSON.stringify(before), JSON.stringify(after), reason, requestId]);
  }
  async authorize(identity: Identity, scope: Scope, id: string, role: 'ORGANIZER' | 'TEAM_MANAGER' | 'REFEREE', c?: PoolClient, read = false): Promise<void> {
    if (!tables[scope]) throw denied();
    uuid(id);
    const db = c ?? this.store.pool;
    let organizationId: string | null = null; let seasonId: string | null = null;
    if (scope === 'SEASON') {
      const row = (await db.query('SELECT organization_id FROM seasons WHERE id=$1', [id])).rows[0];
      organizationId = row?.organization_id; seasonId = id;
    } else if (scope === 'MATCH') {
      const row = (await db.query('SELECT m.season_id,s.organization_id FROM matches m JOIN seasons s ON s.id=m.season_id WHERE m.id=$1', [id])).rows[0];
      organizationId = row?.organization_id; seasonId = row?.season_id;
    }
    const result = await db.query(`SELECT r.id FROM role_bindings r JOIN users u ON u.id=r.user_id JOIN auth_sessions a ON a.user_id=u.id
      WHERE r.user_id=$1 AND r.role=$2 AND r.revoked_at IS NULL AND u.status='ACTIVE' AND a.id=$7 AND a.revoked_at IS NULL AND a.expires_at>now()
      AND ((r.scope_type=$3 AND r.${columns[scope]}=$4) OR ($2='ORGANIZER' AND ((r.scope_type='ORGANIZATION' AND r.organization_id=$5) OR (r.scope_type='SEASON' AND r.season_id=$6))))`, [identity.userId, role, scope, id, organizationId ?? null, seasonId ?? null, identity.sessionId]);
    if (!result.rowCount) throw denied();
    await this.assertSeasonOpen(seasonId, read, c);
  }
  async scope(identity: Identity, type: string, id: string) {
    if (!(type in tables)) throw denied();
    const scope = type as Scope;
    await this.authorize(identity, scope, id, scope === 'TEAM' ? 'TEAM_MANAGER' : scope === 'MATCH' ? 'REFEREE' : 'ORGANIZER');
    const row = (await this.store.pool.query(`SELECT id${scope === 'MATCH' ? ',status' : ',name'} FROM ${tables[scope]} WHERE id=$1`, [id])).rows[0];
    if (!row) throw denied();
    return row;
  }
  async grant(identity: Identity, input: unknown, requestId: string = randomUUID()) {
    const body = object(input, ['userId','role','scopeType','scopeId','reason']);
    const userId = uuid(body.userId); const role = string(body.role, 'role', 1, 20);
    const type = string(body.scopeType, 'scopeType', 1, 20);
    const reason = string(body.reason, 'reason', 5, 500).trim();
    if (userId === identity.userId || reason.length < 5) throw denied();
    const valid = (role === 'ADMIN' || role === 'SPECTATOR') ? type === 'SYSTEM' : role === 'ORGANIZER' ? ['ORGANIZATION','SEASON'].includes(type) : role === 'TEAM_MANAGER' ? type === 'TEAM' : (role === 'VENUE_OWNER' || role === 'VENUE_STAFF') ? type === 'VENUE' : role === 'REFEREE' && type === 'MATCH';
    if (!valid || (type === 'SYSTEM' && body.scopeId !== undefined)) throw denied();
    const scopeId = type === 'SYSTEM' ? null : uuid(body.scopeId);
    return this.store.transaction(async c => {
      await c.query('SELECT pg_advisory_xact_lock(42004)'); await this.admin(c, identity);
      if (!(await c.query("SELECT id FROM users WHERE id=$1 AND status='ACTIVE'", [userId])).rowCount) throw denied();
      if (scopeId && !(await c.query(`SELECT id FROM ${type === 'VENUE' ? 'venues' : tables[type as Scope]} WHERE id=$1`, [scopeId])).rowCount) throw denied();
      const values = ['ORGANIZATION','SEASON','TEAM','MATCH','VENUE'].map(s => s === type ? scopeId : null);
      const result = await c.query('INSERT INTO role_bindings(user_id,role,scope_type,organization_id,season_id,team_id,match_id,venue_id) VALUES($1,$2,$3,$4,$5,$6,$7,$8) ON CONFLICT DO NOTHING RETURNING id', [userId, role, type, ...values]);
      if (!result.rowCount) throw new AuthError('ROLE_EXISTS', 'Role already assigned', 409);
      // A team manager is also an active team_managers row (me/teams and team pages join both), as when the manager creates the team.
      if (role === 'TEAM_MANAGER') await c.query('INSERT INTO team_managers(team_id,user_id) SELECT $1,$2 WHERE NOT EXISTS (SELECT 1 FROM team_managers WHERE team_id=$1 AND user_id=$2 AND ends_at IS NULL)', [scopeId, userId]);
      await this.audit(c, identity.userId, 'ROLE_GRANTED', 'role_binding', result.rows[0].id, null, { userId, role, type, scopeId }, reason, requestId);
      return { id: result.rows[0].id };
    });
  }
  /** Admin console (read only): accounts matching an email/name fragment with their active roles and readable scope names. */
  async users(identity: Identity, q: unknown, filter: unknown = 'ALL', pageInput: unknown = 1) {
    const term = like(q);
    const role = filter === undefined || filter === '' ? 'ALL' : filter;
    if (typeof role !== 'string' || !USER_FILTERS.includes(role)) throw new AuthError('INVALID_INPUT', `role must be one of ${USER_FILTERS.join(', ')}`, 422, { role: USER_FILTERS });
    const page = pageInput === undefined || pageInput === '' ? 1 : Number(pageInput);
    if (!Number.isInteger(page) || page < 1 || page > 1000) throw new AuthError('INVALID_INPUT', 'page must be 1..1000', 422, { page: ['1..1000'] });
    return this.store.transaction(async c => {
      await this.admin(c, identity); await expireLocks(c);
      const users = (await c.query(`SELECT u.id,u.display_name AS "displayName",u.email_normalized AS email,u.status,u.locked_until AS "lockedUntil" FROM users u
        WHERE ($1='' OR u.email_normalized ILIKE '%'||$1||'%' OR u.display_name ILIKE '%'||$1||'%') AND ${USER_FILTER_SQL}
        ORDER BY u.display_name,u.id LIMIT 25 OFFSET $3`, [term, role, (page - 1) * 25])).rows;
      const players = users.length ? (await c.query(`SELECT p.user_id AS "userId",p.display_name AS name,COALESCE(array_agg(DISTINCT t.name) FILTER (WHERE t.name IS NOT NULL),'{}') AS teams
        FROM players p LEFT JOIN team_memberships tm ON tm.player_id=p.id AND tm.ends_at IS NULL LEFT JOIN teams t ON t.id=tm.team_id
        WHERE p.user_id=ANY($1) GROUP BY p.user_id,p.id,p.display_name`, [users.map(u => u.id)])).rows : [];
      const roles = users.length ? (await c.query(`SELECT r.id,r.user_id AS "userId",r.role,r.scope_type AS "scopeType",COALESCE(r.organization_id,r.season_id,r.team_id,r.match_id,r.venue_id) AS "scopeId",
          COALESCE(o.name,s.name,t.name,${matchName('m')},v.name) AS "scopeName",r.created_at AS "grantedAt"
        FROM role_bindings r LEFT JOIN organizations o ON o.id=r.organization_id LEFT JOIN seasons s ON s.id=r.season_id LEFT JOIN teams t ON t.id=r.team_id
        LEFT JOIN matches m ON m.id=r.match_id LEFT JOIN venues v ON v.id=r.venue_id
        WHERE r.user_id=ANY($1) AND r.revoked_at IS NULL ORDER BY r.created_at,r.id`, [users.map(u => u.id)])).rows : [];
      return users.map(u => ({ ...u, roles: roles.flatMap(({ userId, ...role }) => userId === u.id ? [role] : []),
        players: players.filter(p => p.userId === u.id).map(p => ({ name: p.name, teams: p.teams })) }));
    });
  }
  /** Admin console: number of accounts per filter chip (same rules as users()). */
  async userCounts(identity: Identity) {
    return this.store.transaction(async c => {
      await this.admin(c, identity); await expireLocks(c);
      const out: Record<string, number> = {};
      for (const role of USER_FILTERS) out[role] = (await c.query(`SELECT count(*)::int AS n FROM users u WHERE ${USER_FILTER_SQL.replaceAll('$2', '$1')}`, [role])).rows[0].n;
      return out;
    });
  }
  /** Admin console: pick the scope object for a grant (organization, season, team, match or venue) by name. */
  async scopes(identity: Identity, type: unknown, q: unknown) {
    const term = like(q);
    const sql: Record<string, string> = {
      ORGANIZATION: `SELECT id,name FROM organizations WHERE name ILIKE '%'||$1||'%' ORDER BY name,id LIMIT 25`,
      SEASON: `SELECT s.id,s.name||' · '||c.name AS name,s.single_approver_reason AS single,s.status,s.suspended_reason,s.deleted_at,(SELECT count(*)::int FROM matches m WHERE m.season_id=s.id AND m.status='CONFIRMED') AS confirmed FROM seasons s JOIN competitions c ON c.id=s.competition_id WHERE s.name ILIKE '%'||$1||'%' OR c.name ILIKE '%'||$1||'%' ORDER BY s.created_at DESC,s.id LIMIT 25`,
      TEAM: `SELECT id,name FROM teams WHERE name ILIKE '%'||$1||'%' ORDER BY name,id LIMIT 25`,
      MATCH: `SELECT * FROM (SELECT m.id,${matchName('m')} AS name,m.created_at FROM matches m) x WHERE name ILIKE '%'||$1||'%' ORDER BY created_at DESC,id LIMIT 25`,
      VENUE: `SELECT id,name FROM venues WHERE name ILIKE '%'||$1||'%' ORDER BY name,id LIMIT 25`,
    };
    if (typeof type !== 'string' || !sql[type]) throw new AuthError('INVALID_INPUT', 'scopeType must be ORGANIZATION, SEASON, TEAM, MATCH or VENUE', 422);
    return this.store.transaction(async c => { await this.admin(c, identity); return (await c.query(sql[type], [term])).rows.map(r => type === 'SEASON' ? { id: r.id, name: r.name, singleApprover: r.single ?? null, status: r.status, suspended: r.suspended_reason ?? null, deleted: !!r.deleted_at, confirmedMatches: r.confirmed } : { id: r.id, name: r.name }); });
  }
  /** Admin console: the latest role grants/revocations with actor, target account and reason (audit_logs is append-only). */
  async roleAudit(identity: Identity) {
    return this.store.transaction(async c => {
      await this.admin(c, identity);
      return (await c.query(`SELECT a.id,a.action,a.reason,a.occurred_at AS at,actor.display_name AS actor,target.display_name AS "targetName",target.email_normalized AS "targetEmail",
          COALESCE(a.after_data->>'role',a.before_data->>'role') AS role,COALESCE(a.after_data->>'type',a.before_data->>'scopeType') AS "scopeType",ss.name AS "seasonName",a.after_data->>'duration' AS duration,a.after_data->>'lockedUntil' AS "lockedUntil"
        FROM audit_logs a LEFT JOIN users actor ON actor.id=a.actor_id LEFT JOIN seasons ss ON a.object_type='season' AND ss.id=a.object_id
        LEFT JOIN users target ON target.id::text=COALESCE(a.after_data->>'userId',a.before_data->>'userId')
        WHERE a.action IN ('ACCOUNT_CREATED_BY_ADMIN','PASSWORD_RESET_BY_ADMIN','ROLE_GRANTED','ROLE_REVOKED','ACCOUNT_LOCKED','ACCOUNT_UNLOCKED','ACCOUNT_LOCK_EXPIRED','SINGLE_APPROVER_ENABLED','SINGLE_APPROVER_DISABLED','SEASON_SUSPENDED','SEASON_UNSUSPENDED','SEASON_DELETED','ORGANIZER_REQUEST_APPROVED','ORGANIZER_REQUEST_REJECTED') ORDER BY a.occurred_at DESC,a.id LIMIT 30`)).rows;
    });
  }
  /** Admin console: the whole append-only audit trail, newest first, filtered by action, actor (name/email) and time range; 50 per page. */
  async auditLogs(identity: Identity, q: Record<string, unknown>) {
    const action = typeof q.action === 'string' && /^[A-Z_]{2,60}$/.test(q.action) ? q.action : null;
    if (q.action !== undefined && q.action !== '' && !action) throw new AuthError('INVALID_INPUT', 'Unknown action filter', 422, { action: ['Uppercase action code'] });
    const actor = like(q.actor);
    const time = (v: unknown, f: string) => {
      if (v === undefined || v === '') return null;
      const d = typeof v === 'string' ? new Date(v) : new Date(NaN);
      if (Number.isNaN(d.getTime())) throw new AuthError('INVALID_INPUT', `${f} must be an ISO date`, 422, { [f]: ['ISO date'] });
      return d.toISOString();
    };
    const from = time(q.from, 'from'); const to = time(q.to, 'to');
    const page = q.page === undefined ? 1 : Number(q.page);
    if (!Number.isInteger(page) || page < 1 || page > 1000) throw new AuthError('INVALID_INPUT', 'page must be 1..1000', 422, { page: ['1..1000'] });
    return this.store.transaction(async c => {
      await this.admin(c, identity);
      const rows = (await c.query(`SELECT a.id,a.action,a.object_type AS "objectType",a.object_id AS "objectId",a.reason,a.occurred_at AS at,a.request_id AS "requestId",
          u.display_name AS actor,u.email_normalized AS "actorEmail"
        FROM audit_logs a LEFT JOIN users u ON u.id=a.actor_id
        WHERE ($1::text IS NULL OR a.action=$1) AND ($2='' OR u.display_name ILIKE '%'||$2||'%' OR u.email_normalized ILIKE '%'||$2||'%')
          AND ($3::timestamptz IS NULL OR a.occurred_at>=$3) AND ($4::timestamptz IS NULL OR a.occurred_at<$4)
        ORDER BY a.occurred_at DESC,a.id LIMIT 51 OFFSET $5`, [action, actor, from, to, (page - 1) * 50])).rows;
      const actions = (await c.query('SELECT DISTINCT action FROM audit_logs ORDER BY action')).rows.map(r => r.action);
      return { page, hasMore: rows.length > 50, items: rows.slice(0, 50), actions };
    });
  }
  async createUser(identity: Identity, input: unknown, requestId: string) {
    return this.store.transaction(async c => {
      await this.admin(c, identity);
      const body = object(input, ['email', 'displayName', 'password', 'reason']);
      const address = email(body.email);
      const displayName = string(body.displayName, 'displayName', 2, 100);
      const reason = string(body.reason ?? '', 'reason', 0, 500).trim() || 'Tạo tài khoản theo yêu cầu quản trị';
      const password = passwordInput(body.password);
      if ([reason, displayName, address].some(v => v.toLowerCase().includes(password.toLowerCase()))) throw new AuthError('INVALID_INPUT', 'Keep the password out of account details', 422);
      const result = await c.query(`INSERT INTO users(email_normalized,display_name,password_hash,status,email_verified_at,synthetic)
        VALUES($1,$2,$3,'ACTIVE',now(),false) ON CONFLICT(email_normalized) DO NOTHING RETURNING id,status`,
      [address, displayName, await hashPassword(password)]);
      if (!result.rowCount) throw new AuthError('EMAIL_TAKEN', 'Email already in use', 409);
      const { id, status } = result.rows[0];
      await this.audit(c, identity.userId, 'ACCOUNT_CREATED_BY_ADMIN', 'user', id, null, { userId: id, email: address, displayName }, reason, requestId);
      return { id, email: address, displayName, status };
    });
  }

  async resetPassword(identity: Identity, id: string, input: unknown, requestId: string) {
    const userId = uuid(id).toLowerCase();
    return this.store.transaction(async c => {
      await this.admin(c, identity);
      if (userId === identity.userId) throw new AuthError('SELF_RESET', 'Use change password for your own account', 409);
      const body = object(input, ['password', 'reason']);
      const password = passwordInput(body.password);
      const reason = string(body.reason, 'reason', 5, 500).trim();
      if ([...reason].length < 5) throw new AuthError('INVALID_INPUT', 'Reason must have at least 5 characters', 422);
      if (reason.includes(password)) throw new AuthError('INVALID_INPUT', 'Keep the password out of the reason', 422);
      const user = (await c.query('SELECT synthetic FROM users WHERE id=$1 FOR UPDATE', [userId])).rows[0];
      if (!user) throw new AuthError('NOT_FOUND', 'Account not found', 404);
      const binding = await c.query("SELECT 1 FROM role_bindings WHERE user_id=$1 AND role='ADMIN' AND scope_type='SYSTEM' AND revoked_at IS NULL", [userId]);
      if (binding.rowCount) throw new AuthError('ADMIN_TARGET', 'Cannot reset an administrator password', 403);
      if (user.synthetic) throw new AuthError('SYNTHETIC_TARGET', 'Cannot reset a synthetic account', 409);
      await c.query('UPDATE users SET password_hash=$2 WHERE id=$1', [userId, await hashPassword(password)]);
      const sessionsRevoked = (await c.query('UPDATE auth_sessions SET revoked_at=now() WHERE user_id=$1 AND revoked_at IS NULL', [userId])).rowCount;
      await c.query("UPDATE auth_action_tokens SET used_at=now() WHERE user_id=$1 AND purpose='RESET' AND used_at IS NULL", [userId]);
      await this.audit(c, identity.userId, 'PASSWORD_RESET_BY_ADMIN', 'user', userId, null, { userId, sessionsRevoked }, reason, requestId);
      return { id: userId, sessionsRevoked };
    });
  }

  /** Admin console: lock (ACTIVE→LOCKED, every session revoked at once) or unlock (LOCKED→ACTIVE) another account, with a reason in the audit. */
  async setLocked(identity: Identity, userId: string, lock: boolean, input: unknown, requestId: string) {
    uuid(userId); const body = object(input, lock ? ['reason', 'duration'] : ['reason']); const reason = string(body.reason, 'reason', 5, 500).trim();
    if (reason.length < 5) throw new AuthError('INVALID_INPUT', 'reason must have at least 5 characters', 422);
    const duration = lock ? body.duration ?? 'PERMANENT' : null;
    if (lock && (typeof duration !== 'string' || !Object.hasOwn(LOCK_DURATIONS, duration))) throw new AuthError('INVALID_INPUT', 'duration must be 1D, 3D, 7D, 1M or PERMANENT', 422, { duration: ['1D, 3D, 7D, 1M, PERMANENT'] });
    return this.store.transaction(async c => {
      await this.admin(c, identity); await expireLocks(c, userId);
      if (userId === identity.userId) throw new AuthError('SELF_LOCK', 'You cannot lock or unlock your own account', 409);
      const user = (await c.query('SELECT id,status,locked_until FROM users WHERE id=$1 FOR UPDATE', [userId])).rows[0];
      if (!user) throw new AuthError('NOT_FOUND', 'Account not found', 404);
      const from = lock ? 'ACTIVE' : 'LOCKED'; const to = lock ? 'LOCKED' : 'ACTIVE';
      if (user.status === to) return { id: userId, status: to, lockedUntil: user.locked_until ?? null };
      if (user.status !== from) throw new AuthError('INVALID_STATE', `Only ${from} accounts can be ${lock ? 'locked' : 'unlocked'}`, 409);
      const until = lock && LOCK_DURATIONS[duration as string] ? (await c.query('SELECT now()+$1::interval AS t', [LOCK_DURATIONS[duration as string]])).rows[0].t as Date : null;
      await c.query('UPDATE users SET status=$2,locked_until=$3,locked_by=$4 WHERE id=$1', [userId, to, until, lock ? identity.userId : null]);
      const sessions = lock ? (await c.query('UPDATE auth_sessions SET revoked_at=now() WHERE user_id=$1 AND revoked_at IS NULL', [userId])).rowCount : 0;
      await this.audit(c, identity.userId, lock ? 'ACCOUNT_LOCKED' : 'ACCOUNT_UNLOCKED', 'user', userId, { userId, status: from }, { userId, status: to, sessionsRevoked: sessions, ...(lock ? { duration, lockedUntil: until } : {}) }, reason, requestId);
      return { id: userId, status: to, lockedUntil: until };
    });
  }
  /** SRS 3.2: with few staff the admin may allow one person to submit and confirm a season's results; reason + audit, shown on every such result. */
  async setSingleApprover(identity: Identity, seasonId: string, input: unknown, requestId: string) {
    uuid(seasonId); const body = object(input, ['enabled', 'reason']);
    if (typeof body.enabled !== 'boolean') throw new AuthError('INVALID_INPUT', 'enabled must be true or false', 422, { enabled: ['Boolean required'] });
    const reason = string(body.reason, 'reason', 5, 500).trim();
    if (reason.length < 5) throw new AuthError('INVALID_INPUT', 'reason must have at least 5 characters', 422);
    await this.authorize(identity, 'SEASON', seasonId, 'ORGANIZER'); // P21.U6: quyết định chủ dự án — BTC của mùa tự bật/tắt (lệch SRS §3.3: vốn là Admin)
    return this.store.transaction(async c => {
      const s = (await c.query('SELECT id,single_approver_reason FROM seasons WHERE id=$1 FOR UPDATE', [seasonId])).rows[0];
      if (!s) throw new AuthError('NOT_FOUND', 'Season not found', 404);
      const before = s.single_approver_reason; const after = body.enabled ? reason : null;
      if ((before === null) === !body.enabled) return { seasonId, enabled: body.enabled, reason: before };
      await c.query('UPDATE seasons SET single_approver_reason=$2 WHERE id=$1', [seasonId, after]);
      await this.audit(c, identity.userId, body.enabled ? 'SINGLE_APPROVER_ENABLED' : 'SINGLE_APPROVER_DISABLED', 'season', seasonId, { singleApprover: before }, { singleApprover: after }, reason, requestId);
      return { seasonId, enabled: body.enabled, reason: after };
    });
  }
  /** P21.U6: admin suspends / reopens a season. Suspending hides it from the public and blocks writes; reopening restores the previous public flag. */
  async suspendSeason(identity: Identity, seasonId: string, input: unknown, requestId: string) {
    uuid(seasonId); const body = object(input, ['suspended', 'reason']);
    if (typeof body.suspended !== 'boolean') throw new AuthError('INVALID_INPUT', 'suspended must be true or false', 422, { suspended: ['Boolean required'] });
    const reason = string(body.reason, 'reason', 5, 500).trim();
    return this.store.transaction(async c => {
      await this.admin(c, identity);
      const s = (await c.query('SELECT id,is_public,suspended_at,suspended_was_public,deleted_at FROM seasons WHERE id=$1 FOR UPDATE', [seasonId])).rows[0];
      if (!s || s.deleted_at) throw new AuthError('NOT_FOUND', 'Season not found', 404);
      if (!!s.suspended_at === body.suspended) return { seasonId, suspended: body.suspended };
      if (body.suspended) await c.query('UPDATE seasons SET suspended_at=now(),suspended_reason=$2,suspended_was_public=is_public,is_public=false WHERE id=$1', [seasonId, reason]);
      else await c.query('UPDATE seasons SET suspended_at=NULL,suspended_reason=NULL,is_public=COALESCE(suspended_was_public,is_public),suspended_was_public=NULL WHERE id=$1', [seasonId]);
      await this.audit(c, identity.userId, body.suspended ? 'SEASON_SUSPENDED' : 'SEASON_UNSUSPENDED', 'season', seasonId, { suspended: !!s.suspended_at, isPublic: s.is_public }, { suspended: body.suspended }, reason, requestId);
      return { seasonId, suspended: body.suspended, reason: body.suspended ? reason : null };
    });
  }
  /** P21.U6: admin deletes a season (soft delete: hidden everywhere, data and audit kept). The exact season name must be typed to confirm. */
  async deleteSeason(identity: Identity, seasonId: string, input: unknown, requestId: string) {
    uuid(seasonId); const body = object(input, ['reason', 'confirmName']);
    const reason = string(body.reason, 'reason', 5, 500).trim();
    return this.store.transaction(async c => {
      await this.admin(c, identity);
      const s = (await c.query('SELECT id,name,is_public,status,deleted_at FROM seasons WHERE id=$1 FOR UPDATE', [seasonId])).rows[0];
      if (!s || s.deleted_at) throw new AuthError('NOT_FOUND', 'Season not found', 404);
      if (typeof body.confirmName !== 'string' || body.confirmName.trim() !== s.name) throw new AuthError('INVALID_INPUT', 'Type the season name to confirm', 422, { confirmName: ['Must equal the season name'] });
      await c.query('UPDATE seasons SET deleted_at=now(),deleted_reason=$2,is_public=false WHERE id=$1', [seasonId, reason]);
      await this.audit(c, identity.userId, 'SEASON_DELETED', 'season', seasonId, { name: s.name, status: s.status, isPublic: s.is_public }, { deleted: true }, reason, requestId);
      return { seasonId, deleted: true };
    });
  }
  async revoke(identity: Identity, id: string, input: unknown, requestId: string): Promise<void> {
    uuid(id); const body = object(input, ['reason']); const reason = string(body.reason, 'reason', 5, 500).trim();
    if (reason.length < 5) throw denied();
    await this.store.transaction(async c => {
      await c.query('SELECT pg_advisory_xact_lock(42004)'); await this.admin(c, identity);
      const role = (await c.query('SELECT * FROM role_bindings WHERE id=$1 FOR UPDATE', [id])).rows[0];
      if (!role || role.user_id === identity.userId) throw denied();
      if (role.revoked_at) return;
      await c.query('UPDATE role_bindings SET revoked_at=now() WHERE id=$1', [id]);
      if (role.role === 'TEAM_MANAGER' && role.team_id) await c.query('UPDATE team_managers SET ends_at=now() WHERE team_id=$1 AND user_id=$2 AND ends_at IS NULL', [role.team_id, role.user_id]);
      await this.audit(c, identity.userId, 'ROLE_REVOKED', 'role_binding', id, { role: role.role, userId: role.user_id, scopeType: role.scope_type }, { revoked: true }, reason, requestId);
    });
  }
}
