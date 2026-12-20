import { Injectable } from '@nestjs/common';
import { PoolClient } from 'pg';
import { AuthStore } from './store';
import { digest, passwordMatches, token } from './crypto';
import { AuthError, loginId, object, string } from './input';
import { expireLocks } from './locks';

export interface Identity { userId: string; sessionId: string; }
export const unauthorized = (): AuthError => new AuthError('UNAUTHENTICATED', 'Sign in again', 401);
@Injectable()
export class Sessions {
  constructor(private readonly store: AuthStore) {}
  private async issue(c: PoolClient, sessionId: string) {
    const accessToken = token();
    await c.query("INSERT INTO auth_access_tokens(token_hash,session_id,expires_at) VALUES($1,$2,now()+interval '15 minutes')", [digest(accessToken), sessionId]);
    return { accessToken, expiresIn: 900 };
  }
  async login(input: unknown, web: boolean) {
    const body = object(input, ['email', 'password', 'deviceLabel']); const address = loginId(body.email);
    const password = string(body.password, 'password', 1, 128);
    const label = string(body.deviceLabel ?? (web ? 'Web' : 'Android'), 'deviceLabel', 1, 100);
    await this.store.limit(`login:${address}`, 10);
    const candidate = (await this.store.pool.query('SELECT id,password_hash FROM users WHERE email_normalized=$1', [address])).rows[0];
    const matches = await passwordMatches(password, candidate?.password_hash ?? null);
    if (!matches) throw unauthorized();
    return this.store.transaction(async c => {
      await expireLocks(c, candidate.id); // a timed lock that has passed no longer blocks the login
      const user = (await c.query("SELECT id FROM users WHERE id=$1 AND password_hash=$2 AND status='ACTIVE' AND email_verified_at IS NOT NULL FOR UPDATE", [candidate.id, candidate.password_hash])).rows[0];
      if (!user) {
        // Correct password on a locked account: say so (the password proved ownership, so this leaks nothing to strangers).
        const locked = (await c.query("SELECT locked_until FROM users WHERE id=$1 AND status='LOCKED'", [candidate.id])).rows[0];
        if (locked) throw new AuthError('ACCOUNT_LOCKED', 'This account is locked', 403, {}, { lockedUntil: locked.locked_until ?? null });
        throw unauthorized();
      }
      return this.open(c, user.id, label, web);
    });
  }
  /** Starts a session for a user the caller has already authenticated and locked (password or Google). */
  async open(c: PoolClient, userId: string, label: string, web: boolean) {
    const refreshToken = token(); const csrfToken = token();
    const { rows } = await c.query("INSERT INTO auth_sessions(user_id,refresh_hash,csrf_hash,device_label,platform,expires_at) VALUES($1,$2,$3,$4,$5,now()+interval '7 days') RETURNING id", [userId, digest(refreshToken), digest(csrfToken), label, web ? 'WEB' : 'MOBILE']);
    return { ...await this.issue(c, rows[0].id), refreshToken, csrfToken };
  }
  async authenticate(raw: string | undefined): Promise<Identity> {
    if (!raw || !/^Bearer [A-Za-z0-9_-]{43}$/.test(raw)) throw unauthorized();
    const { rows } = await this.store.pool.query("SELECT s.id,s.user_id FROM auth_access_tokens a JOIN auth_sessions s ON s.id=a.session_id JOIN users u ON u.id=s.user_id WHERE a.token_hash=$1 AND a.expires_at>now() AND s.expires_at>now() AND s.revoked_at IS NULL AND u.status='ACTIVE'", [digest(raw.slice(7))]);
    if (!rows.length) throw unauthorized();
    return { userId: rows[0].user_id, sessionId: rows[0].id };
  }
  async refresh(raw: string, web: boolean, csrf?: string) {
    const hash = digest(string(raw, 'refreshToken', 43, 43));
    const result = await this.store.transaction(async c => {
      // Lock user first, same order as password reset/logout-all, then session.
      const owner = (await c.query('SELECT user_id FROM auth_sessions WHERE refresh_hash=$1 UNION SELECT s.user_id FROM auth_refresh_history h JOIN auth_sessions s ON s.id=h.session_id WHERE h.token_hash=$1', [hash])).rows[0];
      if (!owner) return null;
      const user = (await c.query('SELECT status FROM users WHERE id=$1 FOR UPDATE', [owner.user_id])).rows[0];
      if (user.status !== 'ACTIVE') return null;
      const session = (await c.query('SELECT s.* FROM auth_sessions s WHERE s.refresh_hash=$1 OR s.id IN (SELECT session_id FROM auth_refresh_history WHERE token_hash=$1) FOR UPDATE', [hash])).rows[0];
      if (!session || session.platform !== (web ? 'WEB' : 'MOBILE')) return null;
      if (web && (!csrf || digest(csrf) !== session.csrf_hash)) throw new AuthError('CSRF_REJECTED', 'Refresh requires CSRF token', 403);
      if (session.refresh_hash !== hash) {
        await c.query('UPDATE auth_sessions SET revoked_at=coalesce(revoked_at,now()) WHERE id=$1', [session.id]);
        return null; // Commit revocation even though the response is 401.
      }
      if (session.revoked_at || new Date(session.expires_at).getTime() <= Date.now()) return null;
      await c.query('INSERT INTO auth_refresh_history(token_hash,session_id) VALUES($1,$2)', [hash, session.id]);
      const refreshToken = token();
      await c.query('UPDATE auth_sessions SET refresh_hash=$2 WHERE id=$1', [session.id, digest(refreshToken)]);
      return { ...await this.issue(c, session.id), refreshToken };
    });
    if (!result) throw unauthorized();
    return result;
  }
  async csrf(raw: string): Promise<string> {
    const csrfToken = token();
    const result = await this.store.pool.query("UPDATE auth_sessions s SET csrf_hash=$2 FROM users u WHERE s.user_id=u.id AND u.status='ACTIVE' AND s.refresh_hash=$1 AND s.platform='WEB' AND s.revoked_at IS NULL AND s.expires_at>now()", [digest(raw), digest(csrfToken)]);
    if (!result.rowCount) throw unauthorized();
    return csrfToken;
  }
  async logout(identity: Identity, all = false): Promise<void> {
    await this.store.transaction(async c => {
      await c.query('SELECT id FROM users WHERE id=$1 FOR UPDATE', [identity.userId]);
      await c.query('UPDATE auth_sessions SET revoked_at=coalesce(revoked_at,now()) WHERE user_id=$1 AND ($2 OR id=$3)', [identity.userId, all, identity.sessionId]);
      await c.query('UPDATE push_devices SET revoked_at=coalesce(revoked_at,now()) WHERE user_id=$1 AND ($2 OR session_id=$3)', [identity.userId, all, identity.sessionId]); // FR-31: no push after logout
    });
  }
}
