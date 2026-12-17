import { Injectable } from '@nestjs/common';
import { PoolClient } from 'pg';
import { AuthStore } from './store';
import { AuthMail } from './mail';
import { digest, hashPassword, token } from './crypto';
import { AuthError, email, object, string } from './input';

@Injectable()
export class Accounts {
  constructor(private readonly store: AuthStore, private readonly mail: AuthMail) {}
  async register(input: unknown): Promise<void> {
    const body = object(input, ['email', 'password', 'displayName']);
    const address = email(body.email); const name = string(body.displayName, 'displayName', 2, 100);
    const plain = string(body.password, 'password', 12, 128);
    await this.store.limit(`mail:${address}`, 5);
    const hash = await hashPassword(plain);
    await this.store.transaction(async c => {
      const { rows } = await c.query('INSERT INTO users(email_normalized,display_name,password_hash) VALUES($1,$2,$3) ON CONFLICT(email_normalized) DO NOTHING RETURNING id', [address, name, hash]);
      if (!rows.length) {
        // The response never tells that the address is taken; its owner learns it from the mail instead of waiting for nothing.
        const found = (await c.query('SELECT id,status,synthetic,password_hash FROM users WHERE email_normalized=$1 FOR UPDATE', [address])).rows[0];
        if (!found || found.synthetic) return;
        if (found.status === 'ACTIVE') return this.mail.queueExists(c, found.id, address, !!found.password_hash);
        if (found.status !== 'PENDING') return;
        // Never verified: the newest form wins, and only the newest link can confirm it.
        await c.query('UPDATE users SET password_hash=$2,display_name=$3 WHERE id=$1', [found.id, hash, name]);
        return this.issue(c, found.id, address, 'VERIFY');
      }
      await c.query("INSERT INTO role_bindings(user_id,role,scope_type) VALUES($1,'SPECTATOR','SYSTEM')", [rows[0].id]);
      await this.issue(c, rows[0].id, address, 'VERIFY');
    });
  }
  private async issue(c: PoolClient, userId: string, address: string, purpose: 'VERIFY' | 'RESET'): Promise<void> {
    const raw = token();
    await c.query('UPDATE auth_action_tokens SET used_at=now() WHERE user_id=$1 AND purpose=$2 AND used_at IS NULL', [userId, purpose]);
    await c.query("INSERT INTO auth_action_tokens(token_hash,user_id,purpose,expires_at) VALUES($1,$2,$3,now()+interval '15 minutes')", [digest(raw), userId, purpose]);
    await this.mail.queue(c, userId, address, purpose, raw);
  }
  async requestToken(input: unknown, purpose: 'VERIFY' | 'RESET'): Promise<void> {
    const address = email(object(input, ['email']).email);
    await this.store.limit(`mail:${address}`, 5);
    await this.store.transaction(async c => {
      const { rows } = await c.query('SELECT id,status,synthetic,password_hash FROM users WHERE email_normalized=$1 FOR UPDATE', [address]);
      // Demo accounts use made-up addresses that a stranger may own: never mail them a link (it would hand over the account).
      if (!rows.length || rows[0].synthetic) return;
      if (purpose === 'VERIFY' && rows[0].status === 'ACTIVE') return this.mail.queueExists(c, rows[0].id, address, !!rows[0].password_hash);
      if (rows[0].status !== (purpose === 'VERIFY' ? 'PENDING' : 'ACTIVE')) return;
      await this.issue(c, rows[0].id, address, purpose);
    });
  }
  async consume(input: unknown, purpose: 'VERIFY' | 'RESET'): Promise<void> {
    const body = object(input, purpose === 'RESET' ? ['token', 'password'] : ['token']);
    const hash = digest(string(body.token, 'token', 43, 43));
    const password = purpose === 'RESET' ? await hashPassword(string(body.password, 'password', 12, 128)) : undefined;
    const ok = await this.store.transaction(async c => {
      const { rows } = await c.query('SELECT u.id,u.status FROM users u JOIN auth_action_tokens t ON t.user_id=u.id WHERE t.token_hash=$1 AND t.purpose=$2 FOR UPDATE OF u', [hash, purpose]);
      if (!rows.length || rows[0].status !== (purpose === 'RESET' ? 'ACTIVE' : 'PENDING')) return false;
      const consumed = await c.query('UPDATE auth_action_tokens SET used_at=now() WHERE token_hash=$1 AND used_at IS NULL AND expires_at>now() RETURNING user_id', [hash]);
      if (!consumed.rowCount) return false;
      if (purpose === 'VERIFY') await c.query("UPDATE users SET status='ACTIVE',email_verified_at=now() WHERE id=$1", [rows[0].id]);
      else {
        await c.query('UPDATE users SET password_hash=$2 WHERE id=$1', [rows[0].id, password]);
        await c.query('UPDATE auth_sessions SET revoked_at=now() WHERE user_id=$1 AND revoked_at IS NULL', [rows[0].id]);
        await c.query("UPDATE auth_action_tokens SET used_at=now() WHERE user_id=$1 AND purpose='RESET' AND used_at IS NULL", [rows[0].id]);
      }
      return true;
    });
    if (!ok) throw new AuthError('TOKEN_INVALID', 'Link expired or already used; request a new link', 422);
  }
}
