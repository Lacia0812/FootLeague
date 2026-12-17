import { Injectable } from '@nestjs/common';
import { AuthStore } from '../auth/store';
import { Permissions } from '../auth/permissions';
import { Identity } from '../auth/sessions';
import { PoolClient } from 'pg';
import { object, string, uuid } from '../auth/input';
import { Q, Row, conflict, denied, invalid, notFound, phone, ymd } from '../booking/booking.support';

const LEVELS = ['CASUAL', 'INTERMEDIATE', 'ADVANCED'];
const MAX_OPEN_PER_TEAM = 5;
const MAX_WINDOW_DAYS = 60;
const MAX_AHEAD_DAYS = 180;
const TODAY = "(now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date";
const days = (a: string, b: string) => Math.round((Date.parse(b + 'T00:00:00Z') - Date.parse(a + 'T00:00:00Z')) / 86_400_000);
const isUnique = (e: unknown) => (e as { code?: string })?.code === '23505';
const flag = (value: unknown, field: string): boolean => { if (typeof value !== 'boolean') throw invalid(field, 'true or false required'); return value; };
const optionalText = (value: unknown, field: string, max: number): string | null => {
  if (value === undefined || value === null) return null;
  const text = string(value, field, 0, max).trim();
  return text.length ? text : null;
};
const person = (value: unknown) => {
  const name = string(value, 'contactName', 2, 100).trim();
  if (name.length < 2) throw invalid('contactName', 'Contact name must have at least 2 characters');
  return name;
};

/**
 * EX-06: friendly matchmaking. Friendly matches live only in friendly_* tables (no reference to matches, standings or stats), so they can never reach official results.
 * Contact details are revealed to the counterpart only after the owner accepts a request AND the relevant party consented (owner: when accepting; requester: when requesting).
 */
@Injectable()
export class FriendlyService {
  constructor(private readonly store: AuthStore, private readonly permissions: Permissions) {}

  private async today(c: Q): Promise<string> { return (await c.query(`SELECT ${TODAY}::text AS d`)).rows[0].d; }

  /** Lazy expiry: OPEN invitations whose window has ended become EXPIRED and their pending requests EXPIRED (idempotent, safe under concurrency). */
  private async expire(c: Q): Promise<void> {
    await c.query(`WITH due AS (UPDATE friendly_invitations SET status='EXPIRED',close_reason='WINDOW_ENDED' WHERE status='OPEN' AND window_end<${TODAY} RETURNING id)
      UPDATE friendly_requests SET status='EXPIRED' WHERE status='PENDING' AND invitation_id IN (SELECT id FROM due)`);
  }

  /** Teams the caller currently manages (valid session, active user, unrevoked binding). */
  private async managed(c: Q, identity: Identity): Promise<string[]> {
    return (await c.query(`SELECT DISTINCT r.team_id FROM role_bindings r JOIN users u ON u.id=r.user_id AND u.status='ACTIVE' JOIN auth_sessions a ON a.user_id=u.id AND a.id=$2 AND a.revoked_at IS NULL AND a.expires_at>now()
      WHERE r.user_id=$1 AND r.role='TEAM_MANAGER' AND r.scope_type='TEAM' AND r.revoked_at IS NULL`, [identity.userId, identity.sessionId])).rows.map(r => r.team_id);
  }

  async create(identity: Identity, input: unknown, requestId: string) {
    const b = object(input, ['teamId', 'area', 'level', 'windowStart', 'windowEnd', 'notes', 'contactName', 'contactPhone']);
    const teamId = uuid(b.teamId); const area = string(b.area, 'area', 2, 80).trim();
    if (area.length < 2) throw invalid('area', 'Area required');
    const level = string(b.level, 'level', 1, 20); if (!LEVELS.includes(level)) throw invalid('level', `One of ${LEVELS.join(', ')}`);
    const start = ymd(b.windowStart, 'windowStart'); const end = ymd(b.windowEnd, 'windowEnd');
    const notes = optionalText(b.notes, 'notes', 500); const contactName = person(b.contactName); const contactPhone = phone(b.contactPhone);
    if (end < start) throw invalid('windowEnd', 'windowEnd must not be before windowStart');
    if (days(start, end) > MAX_WINDOW_DAYS) throw invalid('windowEnd', `Window is at most ${MAX_WINDOW_DAYS} days`);
    await this.store.limit(`friendly:post:${identity.userId}`, 20, 3600);
    return this.store.transaction(async c => {
      await this.permissions.authorize(identity, 'TEAM', teamId, 'TEAM_MANAGER', c);
      await c.query('SELECT pg_advisory_xact_lock(hashtext($1))', [`friendly:team:${teamId}`]);
      const today = await this.today(c);
      if (start < today) throw invalid('windowStart', 'Window cannot start in the past');
      if (days(today, start) > MAX_AHEAD_DAYS) throw invalid('windowStart', `Window starts within ${MAX_AHEAD_DAYS} days`);
      await this.expire(c);
      const open = (await c.query("SELECT count(*)::int AS n FROM friendly_invitations WHERE team_id=$1 AND status='OPEN'", [teamId])).rows[0].n;
      if (open >= MAX_OPEN_PER_TEAM) throw conflict('TOO_MANY_OPEN_INVITATIONS', `A team may have at most ${MAX_OPEN_PER_TEAM} open invitations`);
      const row = (await c.query(`INSERT INTO friendly_invitations(team_id,created_by,area,level,window_start,window_end,notes,contact_name,contact_phone) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9) RETURNING id`,
        [teamId, identity.userId, area, level, start, end, notes, contactName, contactPhone])).rows[0];
      await this.permissions.audit(c, identity.userId, 'FRIENDLY_INVITATION_POSTED', 'friendly_invitation', row.id, null, { teamId, area, level, start, end }, 'Đăng lời mời giao hữu', requestId);
      return { id: row.id, status: 'OPEN' };
    });
  }

  /** Browse open invitations of OTHER teams. Never contains contact details. Managers only (they are the only people who can act on them). */
  async browse(identity: Identity, q: Row) {
    const area = q.area === undefined ? null : string(q.area, 'area', 1, 80).trim();
    const level = q.level === undefined ? null : string(q.level, 'level', 1, 20); if (level && !LEVELS.includes(level)) throw invalid('level', `One of ${LEVELS.join(', ')}`);
    const from = q.from === undefined ? null : ymd(q.from, 'from'); const to = q.to === undefined ? null : ymd(q.to, 'to');
    const limit = q.limit === undefined ? 30 : Number(q.limit); if (!Number.isInteger(limit) || limit < 1 || limit > 50) throw invalid('limit', 'Integer 1–50 required');
    const c = this.store.pool; await this.expire(c);
    const mine = await this.managed(c, identity); if (!mine.length) throw denied();
    const rows = (await c.query(`SELECT i.id,i.team_id,t.name AS team_name,i.area,i.level,i.window_start::text AS window_start,i.window_end::text AS window_end,i.notes,i.created_at
      FROM friendly_invitations i JOIN teams t ON t.id=i.team_id
      WHERE i.status='OPEN' AND i.window_end>=${TODAY} AND NOT (i.team_id=ANY($1::uuid[]))
       AND ($2::text IS NULL OR i.area ILIKE '%'||replace(replace(replace($2,'\\','\\\\'),'%','\\%'),'_','\\_')||'%') AND ($3::text IS NULL OR i.level=$3)
       AND ($4::date IS NULL OR i.window_end>=$4) AND ($5::date IS NULL OR i.window_start<=$5)
      ORDER BY i.window_start,i.created_at DESC LIMIT $6`, [mine, area, level, from, to, limit])).rows;
    const mineReq = rows.length ? (await c.query('SELECT id,invitation_id,team_id,status FROM friendly_requests WHERE team_id=ANY($1::uuid[]) AND invitation_id=ANY($2::uuid[])', [mine, rows.map(r => r.id)])).rows : [];
    return { invitations: rows.map(r => ({ id: r.id, team: { id: r.team_id, name: r.team_name }, area: r.area, level: r.level, windowStart: r.window_start, windowEnd: r.window_end, notes: r.notes, createdAt: r.created_at,
      myRequests: mineReq.filter(m => m.invitation_id === r.id).map(m => ({ id: m.id, teamId: m.team_id, status: m.status })) })), managedTeamIds: mine };
  }

  /** Everything the caller's teams are involved in: own invitations (+ requests), requests they made, and confirmed friendly matches. */
  async mine(identity: Identity) {
    const c = this.store.pool; await this.expire(c);
    const teams = await this.managed(c, identity);
    if (!teams.length) return { invitations: [], requests: [], matches: [] };
    const inv = (await c.query(`SELECT i.id,i.team_id,t.name AS team_name,i.area,i.level,i.window_start::text AS window_start,i.window_end::text AS window_end,i.notes,i.status,i.close_reason,i.contact_shared,i.matched_request_id,i.version,i.created_at
      FROM friendly_invitations i JOIN teams t ON t.id=i.team_id WHERE i.team_id=ANY($1::uuid[]) ORDER BY i.created_at DESC LIMIT 50`, [teams])).rows;
    const reqs = inv.length ? (await c.query(`SELECT r.id,r.invitation_id,r.team_id,t.name AS team_name,r.proposed_date::text AS proposed_date,r.message,r.status,r.share_contact,r.contact_name,r.contact_phone,r.decision_note,r.version,r.created_at
      FROM friendly_requests r JOIN teams t ON t.id=r.team_id WHERE r.invitation_id=ANY($1::uuid[]) ORDER BY r.created_at`, [inv.map(i => i.id)])).rows : [];
    const own = (await c.query(`SELECT r.id,r.invitation_id,r.team_id,t.name AS team_name,r.proposed_date::text AS proposed_date,r.message,r.status,r.decision_note,r.version,r.created_at,
        i.team_id AS owner_team_id,ot.name AS owner_team_name,i.area,i.level,i.window_start::text AS window_start,i.window_end::text AS window_end,i.status AS invitation_status,i.contact_shared,i.contact_name AS owner_contact_name,i.contact_phone AS owner_contact_phone
      FROM friendly_requests r JOIN teams t ON t.id=r.team_id JOIN friendly_invitations i ON i.id=r.invitation_id JOIN teams ot ON ot.id=i.team_id WHERE r.team_id=ANY($1::uuid[]) ORDER BY r.created_at DESC LIMIT 50`, [teams])).rows;
    const matches = (await c.query(`SELECT m.id,m.scheduled_on::text AS scheduled_on,m.area,m.level,m.host_team_id,h.name AS host_name,m.guest_team_id,g.name AS guest_name,m.host_contact_shared,m.guest_contact_shared,m.official,
        i.contact_name AS host_contact_name,i.contact_phone AS host_contact_phone,r.contact_name AS guest_contact_name,r.contact_phone AS guest_contact_phone
      FROM friendly_matches m JOIN teams h ON h.id=m.host_team_id JOIN teams g ON g.id=m.guest_team_id JOIN friendly_invitations i ON i.id=m.invitation_id JOIN friendly_requests r ON r.id=m.request_id
      WHERE m.host_team_id=ANY($1::uuid[]) OR m.guest_team_id=ANY($1::uuid[]) ORDER BY m.scheduled_on DESC LIMIT 50`, [teams])).rows;
    return {
      invitations: inv.map(i => ({ id: i.id, team: { id: i.team_id, name: i.team_name }, area: i.area, level: i.level, windowStart: i.window_start, windowEnd: i.window_end, notes: i.notes, status: i.status, closeReason: i.close_reason, contactShared: i.contact_shared, matchedRequestId: i.matched_request_id, version: i.version, createdAt: i.created_at,
        requests: reqs.filter(r => r.invitation_id === i.id).map(r => ({ id: r.id, team: { id: r.team_id, name: r.team_name }, proposedDate: r.proposed_date, message: r.message, status: r.status, decisionNote: r.decision_note, version: r.version, createdAt: r.created_at,
          // The requester's contact is visible to the owner only once accepted AND consented by the requester.
          contact: r.status === 'ACCEPTED' && r.share_contact ? { name: r.contact_name, phone: r.contact_phone } : null })) })),
      requests: own.map(r => ({ id: r.id, invitationId: r.invitation_id, team: { id: r.team_id, name: r.team_name }, ownerTeam: { id: r.owner_team_id, name: r.owner_team_name }, proposedDate: r.proposed_date, message: r.message, status: r.status, decisionNote: r.decision_note, version: r.version, createdAt: r.created_at,
        invitation: { area: r.area, level: r.level, windowStart: r.window_start, windowEnd: r.window_end, status: r.invitation_status },
        ownerContact: r.status === 'ACCEPTED' && r.contact_shared ? { name: r.owner_contact_name, phone: r.owner_contact_phone } : null })),
      matches: matches.map(m => {
        const host = teams.includes(m.host_team_id);
        return { id: m.id, scheduledOn: m.scheduled_on, area: m.area, level: m.level, official: m.official, host: { id: m.host_team_id, name: m.host_name }, guest: { id: m.guest_team_id, name: m.guest_name }, myRole: host ? 'HOST' : 'GUEST',
          contact: host ? (m.guest_contact_shared ? { name: m.guest_contact_name, phone: m.guest_contact_phone } : null) : (m.host_contact_shared ? { name: m.host_contact_name, phone: m.host_contact_phone } : null) };
      }),
    };
  }

  async request(identity: Identity, invitationId: string, input: unknown, requestId: string) {
    uuid(invitationId);
    const b = object(input, ['teamId', 'proposedDate', 'message', 'contactName', 'contactPhone', 'shareContact']);
    const teamId = uuid(b.teamId); const proposed = ymd(b.proposedDate, 'proposedDate'); const message = optionalText(b.message, 'message', 300);
    const contactName = person(b.contactName); const contactPhone = phone(b.contactPhone); const share = flag(b.shareContact, 'shareContact');
    await this.store.limit(`friendly:request:${identity.userId}`, 30, 3600);
    await this.expire(this.store.pool);
    return this.store.transaction(async c => {
      await this.permissions.authorize(identity, 'TEAM', teamId, 'TEAM_MANAGER', c);
      await this.expire(c);
      // FOR SHARE conflicts with the FOR UPDATE taken by accept/cancel: a request can never slip in after the invitation was closed.
      const inv = (await c.query('SELECT id,team_id,status,window_start::text AS ws,window_end::text AS we FROM friendly_invitations WHERE id=$1 FOR SHARE', [invitationId])).rows[0];
      if (!inv) throw notFound();
      if ((await this.managed(c, identity)).includes(inv.team_id)) throw conflict('OWN_INVITATION', 'A team cannot request its own invitation');
      if (inv.status !== 'OPEN') throw conflict('INVITATION_NOT_OPEN', 'The invitation is no longer open', { status: inv.status });
      if (proposed < inv.ws || proposed > inv.we || proposed < await this.today(c)) throw invalid('proposedDate', 'Date must be inside the invitation window and not in the past');
      try {
        const row = (await c.query(`INSERT INTO friendly_requests(invitation_id,invitation_team_id,team_id,requested_by,proposed_date,message,contact_name,contact_phone,share_contact) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9) RETURNING id`,
          [invitationId, inv.team_id, teamId, identity.userId, proposed, message, contactName, contactPhone, share])).rows[0];
        await this.permissions.audit(c, identity.userId, 'FRIENDLY_REQUEST_SENT', 'friendly_request', row.id, null, { invitationId, teamId, proposed }, 'Gửi yêu cầu giao hữu', requestId);
        return { id: row.id, status: 'PENDING' };
      } catch (e) {
        if (isUnique(e)) throw conflict('ALREADY_REQUESTED', 'This team already sent a request for the invitation');
        throw e;
      }
    });
  }

  /** Lock invitation + request (invitation first, always the same order) and check the caller manages the invitation's team. */
  private async owned(c: PoolClient, identity: Identity, invitationId: string, reqId: string | null) {
    uuid(invitationId); if (reqId) uuid(reqId);
    await this.expire(c);
    const inv = (await c.query('SELECT * FROM friendly_invitations WHERE id=$1 FOR UPDATE', [invitationId])).rows[0];
    if (!inv) throw notFound();
    await this.permissions.authorize(identity, 'TEAM', inv.team_id, 'TEAM_MANAGER', c);
    let req: Row | undefined;
    if (reqId) { req = (await c.query('SELECT *,proposed_date::text AS pd FROM friendly_requests WHERE id=$1 AND invitation_id=$2 FOR UPDATE', [reqId, invitationId])).rows[0]; if (!req) throw notFound(); }
    return { inv, req };
  }

  /** Accept exactly one request: the invitation row lock serialises concurrent accepts, the partial unique index is the database backstop. Re-accepting the same request is an idempotent replay. */
  async accept(identity: Identity, invitationId: string, reqId: string, input: unknown, requestId: string) {
    const b = object(input, ['shareContact']); const share = flag(b.shareContact, 'shareContact');
    await this.expire(this.store.pool); // committed even when the decision below is refused
    return this.store.transaction(async c => {
      const { inv, req } = await this.owned(c, identity, invitationId, reqId); const r = req!;
      if (inv.status === 'MATCHED' && r.status === 'ACCEPTED') {
        const m = (await c.query('SELECT id FROM friendly_matches WHERE request_id=$1', [r.id])).rows[0];
        return { invitationId, requestId: r.id, matchId: m.id, status: 'MATCHED', duplicate: true };
      }
      if (inv.status !== 'OPEN') throw conflict('INVITATION_NOT_OPEN', 'The invitation is no longer open', { status: inv.status });
      if (r.status !== 'PENDING') throw conflict('REQUEST_NOT_PENDING', 'The request is no longer pending', { status: r.status });
      if (r.pd < await this.today(c)) throw conflict('DATE_PASSED', 'The proposed date has already passed');
      await c.query("UPDATE friendly_requests SET status='ACCEPTED',decided_by=$2,decided_at=now() WHERE id=$1", [r.id, identity.userId]);
      await c.query("UPDATE friendly_requests SET status='DECLINED',decided_by=$2,decided_at=now(),decision_note='Chủ đội đã chọn đội khác' WHERE invitation_id=$1 AND status='PENDING'", [invitationId, identity.userId]);
      await c.query("UPDATE friendly_invitations SET status='MATCHED',matched_request_id=$2,contact_shared=$3 WHERE id=$1", [invitationId, r.id, share]);
      const match = (await c.query(`INSERT INTO friendly_matches(invitation_id,request_id,host_team_id,guest_team_id,scheduled_on,area,level,host_contact_shared,guest_contact_shared)
        SELECT i.id,r.id,i.team_id,r.team_id,r.proposed_date,i.area,i.level,$3,r.share_contact FROM friendly_invitations i JOIN friendly_requests r ON r.id=$2 WHERE i.id=$1 RETURNING id`, [invitationId, r.id, share])).rows[0];
      await this.permissions.audit(c, identity.userId, 'FRIENDLY_REQUEST_ACCEPTED', 'friendly_invitation', invitationId, { status: 'OPEN' }, { status: 'MATCHED', requestId: r.id, contactShared: share }, 'Xác nhận cặp đấu giao hữu', requestId);
      return { invitationId, requestId: r.id, matchId: match.id, status: 'MATCHED', duplicate: false };
    });
  }

  async decline(identity: Identity, invitationId: string, reqId: string, input: unknown, requestId: string) {
    const b = object(input, ['reason']); const reason = optionalText(b.reason, 'reason', 300);
    await this.expire(this.store.pool);
    return this.store.transaction(async c => {
      const { req } = await this.owned(c, identity, invitationId, reqId); const r = req!;
      if (r.status === 'DECLINED') return { requestId: r.id, status: 'DECLINED', duplicate: true };
      if (r.status !== 'PENDING') throw conflict('REQUEST_NOT_PENDING', 'The request is no longer pending', { status: r.status });
      await c.query("UPDATE friendly_requests SET status='DECLINED',decided_by=$2,decided_at=now(),decision_note=$3 WHERE id=$1", [r.id, identity.userId, reason]);
      await this.permissions.audit(c, identity.userId, 'FRIENDLY_REQUEST_DECLINED', 'friendly_request', r.id, { status: 'PENDING' }, { status: 'DECLINED' }, reason ?? 'Từ chối yêu cầu giao hữu', requestId);
      return { requestId: r.id, status: 'DECLINED', duplicate: false };
    });
  }

  async cancel(identity: Identity, invitationId: string, input: unknown, requestId: string) {
    const b = object(input, ['reason']); const reason = optionalText(b.reason, 'reason', 300);
    await this.expire(this.store.pool);
    return this.store.transaction(async c => {
      const { inv } = await this.owned(c, identity, invitationId, null);
      if (inv.status === 'CANCELLED') return { id: invitationId, status: 'CANCELLED', duplicate: true };
      if (inv.status !== 'OPEN') throw conflict('INVITATION_NOT_OPEN', 'Only an open invitation can be cancelled', { status: inv.status });
      await c.query("UPDATE friendly_invitations SET status='CANCELLED',close_reason=$2 WHERE id=$1", [invitationId, reason]);
      await c.query("UPDATE friendly_requests SET status='EXPIRED' WHERE invitation_id=$1 AND status='PENDING'", [invitationId]);
      await this.permissions.audit(c, identity.userId, 'FRIENDLY_INVITATION_CANCELLED', 'friendly_invitation', invitationId, { status: 'OPEN' }, { status: 'CANCELLED' }, reason ?? 'Hủy lời mời giao hữu', requestId);
      return { id: invitationId, status: 'CANCELLED', duplicate: false };
    });
  }

  async withdraw(identity: Identity, reqId: string, requestId: string) {
    uuid(reqId);
    return this.store.transaction(async c => {
      const probe = (await c.query('SELECT invitation_id,team_id FROM friendly_requests WHERE id=$1', [reqId])).rows[0];
      if (!probe) throw notFound();
      await this.permissions.authorize(identity, 'TEAM', probe.team_id, 'TEAM_MANAGER', c);
      await c.query('SELECT 1 FROM friendly_invitations WHERE id=$1 FOR UPDATE', [probe.invitation_id]); // same lock order as accept
      const r = (await c.query('SELECT * FROM friendly_requests WHERE id=$1 FOR UPDATE', [reqId])).rows[0];
      if (r.status === 'WITHDRAWN') return { requestId: reqId, status: 'WITHDRAWN', duplicate: true };
      if (r.status !== 'PENDING') throw conflict('REQUEST_NOT_PENDING', 'Only a pending request can be withdrawn', { status: r.status });
      await c.query("UPDATE friendly_requests SET status='WITHDRAWN' WHERE id=$1", [reqId]);
      await this.permissions.audit(c, identity.userId, 'FRIENDLY_REQUEST_WITHDRAWN', 'friendly_request', reqId, { status: 'PENDING' }, { status: 'WITHDRAWN' }, 'Rút yêu cầu giao hữu', requestId);
      return { requestId: reqId, status: 'WITHDRAWN', duplicate: false };
    });
  }
}

