import { randomUUID } from 'node:crypto';
import type { PoolClient } from 'pg';

/** Lock durations offered to the admin; PERMANENT keeps locked_until NULL. */
export const LOCK_DURATIONS: Record<string, string | null> = { '1D': '1 day', '3D': '3 days', '7D': '7 days', '1M': '1 month', PERMANENT: null };

/** Reopens accounts whose timed lock has passed (one account, or all when userId is omitted) and audits it under the admin who locked them. */
export async function expireLocks(c: PoolClient, userId?: string): Promise<number> {
  const rows = (await c.query(`UPDATE users u SET status='ACTIVE',locked_until=NULL,locked_by=NULL FROM (SELECT id,locked_by,locked_until FROM users
      WHERE status='LOCKED' AND locked_until IS NOT NULL AND locked_until<=now() AND ($1::uuid IS NULL OR id=$1) FOR UPDATE) x
    WHERE u.id=x.id RETURNING x.id,x.locked_by,x.locked_until`, [userId ?? null])).rows;
  for (const r of rows) {
    if (!r.locked_by) continue;
    await c.query("INSERT INTO audit_logs(actor_id,action,object_type,object_id,before_data,after_data,reason,request_id) VALUES($1,'ACCOUNT_LOCK_EXPIRED','user',$2,$3,$4,'Hết thời hạn khóa',$5)",
      [r.locked_by, r.id, JSON.stringify({ userId: r.id, status: 'LOCKED', lockedUntil: r.locked_until }), JSON.stringify({ userId: r.id, status: 'ACTIVE' }), randomUUID()]);
  }
  return rows.length;
}
