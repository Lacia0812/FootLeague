import { Injectable } from '@nestjs/common';
import { PoolClient } from 'pg';
import { AuthStore } from './store';
import { Identity } from './sessions';
import { Permissions } from './permissions';
import { AuthError, object, string, uuid } from './input';

const STATUSES = ['PENDING', 'APPROVED', 'REJECTED', 'CANCELLED', 'ALL'];
const COLS = `r.id,r.org_name AS "orgName",r.org_slug AS "orgSlug",r.reason,r.status,r.decision_reason AS "decisionReason",r.organization_id AS "organizationId",
  r.created_at AS "createdAt",r.decided_at AS "decidedAt",r.version`;
/** "Giải Phường Bến Nghé" → "giai-phuong-ben-nghe": the comparison key that keeps two organizations from sharing a name. */
export const orgSlug = (name: string) => name.normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/[đĐ]/g, 'd').toLowerCase()
  .replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 80).replace(/-+$/g, '');
const conflict = (code: string, message: string) => new AuthError(code, message, 409);
const expected = (v: unknown) => {
  if (!Number.isSafeInteger(v) || Number(v) < 1) throw new AuthError('INVALID_INPUT', 'expectedVersion is required', 422, { expectedVersion: ['Positive integer'] });
  return Number(v);
};

/**
 * P21.U10: a signed-in user asks to become an organizer (organization name + reason); a system admin approves — creating the organization and
 * an ORGANIZER binding scoped to it in one transaction — or rejects with a reason. Every decision is audited and notified to the requester.
 */
@Injectable()
export class OrganizerRequests {
  constructor(private readonly store: AuthStore, private readonly permissions: Permissions) {}

  /** Organization names compare by slug (accents, case and punctuation ignored). */
  private async nameTaken(c: PoolClient, slug: string): Promise<boolean> {
    const names = (await c.query('SELECT name FROM organizations')).rows as Array<{ name: string }>;
    return names.some(o => orgSlug(o.name) === slug);
  }

  async create(identity: Identity, input: unknown, requestId: string) {
    const body = object(input, ['orgName', 'reason']);
    const name = string(body.orgName, 'orgName', 3, 120).trim().replace(/\s+/g, ' ');
    const reason = string(body.reason, 'reason', 10, 1000).trim();
    if (name.length < 3) throw new AuthError('INVALID_INPUT', 'orgName must have at least 3 characters', 422, { orgName: ['3..120 characters'] });
    if (reason.length < 10) throw new AuthError('INVALID_INPUT', 'reason must have at least 10 characters', 422, { reason: ['10..1000 characters'] });
    const slug = orgSlug(name);
    if (!slug) throw new AuthError('INVALID_INPUT', 'orgName must contain letters or digits', 422, { orgName: ['Letters or digits required'] });
    return this.store.transaction(async c => {
      await c.query('SELECT pg_advisory_xact_lock(42004)');
      if (!(await c.query("SELECT 1 FROM users WHERE id=$1 AND status='ACTIVE'", [identity.userId])).rowCount) throw new AuthError('FORBIDDEN', 'Permission denied', 403);
      if (await this.permissions.isAdmin(identity, c)) throw conflict('ALREADY_ADMIN', 'Administrators already have full access');
      if ((await c.query("SELECT 1 FROM organizer_requests WHERE user_id=$1 AND status='PENDING'", [identity.userId])).rowCount) throw conflict('REQUEST_PENDING', 'You already have a pending request');
      if (await this.nameTaken(c, slug)) throw conflict('ORG_NAME_TAKEN', 'An organization with this name already exists');
      const row = (await c.query(`INSERT INTO organizer_requests AS r(user_id,org_name,org_slug,reason) VALUES($1,$2,$3,$4) RETURNING ${COLS}`, [identity.userId, name, slug, reason])).rows[0];
      await this.permissions.audit(c, identity.userId, 'ORGANIZER_REQUESTED', 'organizer_request', row.id, null, { userId: identity.userId, orgName: name }, reason, requestId);
      return row;
    });
  }

  async mine(identity: Identity) {
    return (await this.store.pool.query(`SELECT ${COLS} FROM organizer_requests r WHERE r.user_id=$1 ORDER BY r.created_at DESC,r.id LIMIT 20`, [identity.userId])).rows;
  }

  async cancel(identity: Identity, id: string, requestId: string) {
    uuid(id);
    return this.store.transaction(async c => {
      const r = (await c.query('SELECT * FROM organizer_requests WHERE id=$1 AND user_id=$2 FOR UPDATE', [id, identity.userId])).rows[0];
      if (!r) throw new AuthError('NOT_FOUND', 'Request not found', 404);
      if (r.status === 'CANCELLED') return (await c.query(`SELECT ${COLS} FROM organizer_requests r WHERE id=$1`, [id])).rows[0];
      if (r.status !== 'PENDING') throw conflict('INVALID_STATE', 'Only a pending request can be cancelled');
      const row = (await c.query(`UPDATE organizer_requests r SET status='CANCELLED',decided_at=now(),version=version+1 WHERE id=$1 RETURNING ${COLS}`, [id])).rows[0];
      await this.permissions.audit(c, identity.userId, 'ORGANIZER_REQUEST_CANCELLED', 'organizer_request', id, { status: 'PENDING' }, { userId: identity.userId, status: 'CANCELLED' }, 'Cancelled by requester', requestId);
      return row;
    });
  }

  async list(identity: Identity, statusInput: unknown) {
    const status = statusInput === undefined || statusInput === '' ? 'PENDING' : statusInput;
    if (typeof status !== 'string' || !STATUSES.includes(status)) throw new AuthError('INVALID_INPUT', `status must be one of ${STATUSES.join(', ')}`, 422, { status: STATUSES });
    return this.store.transaction(async c => {
      await this.permissions.admin(c, identity);
      return (await c.query(`SELECT ${COLS},u.id AS "userId",u.display_name AS "displayName",u.email_normalized AS email,u.status AS "userStatus",d.display_name AS "decidedBy"
        FROM organizer_requests r JOIN users u ON u.id=r.user_id LEFT JOIN users d ON d.id=r.decided_by
        WHERE ($1='ALL' OR r.status=$1) ORDER BY (r.status='PENDING') DESC,CASE WHEN r.status='PENDING' THEN r.created_at END ASC,r.decided_at DESC NULLS LAST,r.id LIMIT 100`, [status])).rows;
    });
  }

  /** Approve or reject: one transaction, admin re-checked inside it, optimistic version on the request (a second decision or a stale screen → 409). */
  async decide(identity: Identity, id: string, approve: boolean, input: unknown, requestId: string) {
    uuid(id);
    const body = object(input, ['expectedVersion', 'reason']);
    const version = expected(body.expectedVersion);
    const reason = approve ? (body.reason === undefined || body.reason === '' ? 'Approved organizer request' : string(body.reason, 'reason', 5, 500).trim()) : string(body.reason, 'reason', 5, 500).trim();
    if (reason.length < 5) throw new AuthError('INVALID_INPUT', 'reason must have at least 5 characters', 422, { reason: ['5..500 characters'] });
    return this.store.transaction(async c => {
      await c.query('SELECT pg_advisory_xact_lock(42004)'); await this.permissions.admin(c, identity);
      const r = (await c.query('SELECT r.*,u.status AS user_status FROM organizer_requests r JOIN users u ON u.id=r.user_id WHERE r.id=$1 FOR UPDATE OF r', [id])).rows[0];
      if (!r) throw new AuthError('NOT_FOUND', 'Request not found', 404);
      if (r.version !== version) throw conflict('VERSION_CONFLICT', 'The request changed; reload before deciding');
      if (r.status !== 'PENDING') throw conflict('INVALID_STATE', 'Only a pending request can be decided');
      if (r.user_id === identity.userId) throw new AuthError('FORBIDDEN', 'You cannot decide your own request', 403);
      let organizationId: string | null = null; let bindingId: string | null = null;
      if (approve) {
        if (r.user_status !== 'ACTIVE') throw conflict('USER_NOT_ACTIVE', 'The requester account is not active');
        if (await this.nameTaken(c, r.org_slug)) throw conflict('ORG_NAME_TAKEN', 'An organization with this name already exists');
        organizationId = (await c.query('INSERT INTO organizations(name) VALUES($1) RETURNING id', [r.org_name])).rows[0].id;
        bindingId = (await c.query("INSERT INTO role_bindings(user_id,role,scope_type,organization_id) VALUES($1,'ORGANIZER','ORGANIZATION',$2) RETURNING id", [r.user_id, organizationId])).rows[0].id;
        await this.permissions.audit(c, identity.userId, 'ROLE_GRANTED', 'role_binding', bindingId as string, null, { userId: r.user_id, role: 'ORGANIZER', type: 'ORGANIZATION', scopeId: organizationId }, reason, requestId);
      }
      const row = (await c.query(`UPDATE organizer_requests r SET status=$2,decided_by=$3,decided_at=now(),decision_reason=$4,organization_id=$5,version=version+1 WHERE id=$1 RETURNING ${COLS}`,
        [id, approve ? 'APPROVED' : 'REJECTED', identity.userId, reason, organizationId])).rows[0];
      await this.permissions.audit(c, identity.userId, approve ? 'ORGANIZER_REQUEST_APPROVED' : 'ORGANIZER_REQUEST_REJECTED', 'organizer_request', id,
        { status: 'PENDING' }, { userId: r.user_id, status: row.status, orgName: r.org_name, organizationId }, reason, requestId);
      await c.query(`INSERT INTO notifications(user_id,dedupe_key,event_type,target_type,target_id,payload) VALUES($1,$2,$3,'ORGANIZER_REQUEST',$4,$5) ON CONFLICT(user_id,dedupe_key) DO NOTHING`,
        [r.user_id, 'organizer-request:' + id, approve ? 'ORGANIZER_REQUEST_APPROVED' : 'ORGANIZER_REQUEST_REJECTED', id, JSON.stringify({ orgName: r.org_name, reason: approve ? '' : reason })]);
      return row;
    });
  }
}
