import { Inject, Injectable } from '@nestjs/common';
import { createPublicKey, KeyObject, verify } from 'node:crypto';
import { AppConfig } from '../config';
import { AuthStore } from './store';
import { digest } from './crypto';
import { AuthError, object, string } from './input';
import { expireLocks } from './locks';
import { Sessions } from './sessions';

export interface GoogleProfile { subject: string; email: string; name: string }
const KEYS_URL = 'https://www.googleapis.com/oauth2/v3/certs';
const SKEW = 60;
const invalid = () => new AuthError('GOOGLE_TOKEN_INVALID', 'Google sign-in could not be verified; try again', 401);
const unavailable = () => new AuthError('GOOGLE_UNAVAILABLE', 'Google sign-in is not available right now', 503);

/**
 * Checks a Google ID token offline against Google's published keys: RS256 only, signature, issuer, audience (our own client id), lifetime.
 * Nothing from the token is trusted before the signature has been checked. Never log the token.
 */
export function googleVerifier(clientId: string, http: typeof fetch = fetch, now: () => number = Date.now) {
  let keys = new Map<string, KeyObject>(); let freshUntil = 0; let lastFetch = -Infinity; let loading: Promise<void> | undefined;
  async function load() {
    lastFetch = now();
    let response: Response; let body: { keys?: Record<string, unknown>[] };
    try {
      response = await http(KEYS_URL, { redirect: 'error', signal: AbortSignal.timeout(5000) });
      if (!response.ok) throw new Error();
      body = await response.json() as typeof body;
    } catch { throw unavailable(); }
    const next = new Map<string, KeyObject>();
    for (const jwk of body.keys ?? []) {
      if (jwk.kty !== 'RSA' || typeof jwk.kid !== 'string' || (jwk.alg && jwk.alg !== 'RS256') || (jwk.use && jwk.use !== 'sig')) continue;
      try { next.set(jwk.kid, createPublicKey({ key: jwk, format: 'jwk' })); } catch { /* skip a key we cannot read */ }
    }
    if (!next.size) throw unavailable();
    const maxAge = Number(/max-age=(\d+)/.exec(response.headers.get('cache-control') ?? '')?.[1] ?? 3600);
    keys = next; freshUntil = now() + Math.min(Math.max(maxAge, 300), 86400) * 1000;
  }
  const reload = () => loading ??= load().finally(() => { loading = undefined; });
  return async (raw: string): Promise<GoogleProfile> => {
    const parts = raw.split('.');
    if (parts.length !== 3 || parts.some(p => !/^[A-Za-z0-9_-]+$/.test(p))) throw invalid();
    const decode = (p: string): Record<string, unknown> => {
      try { const v = JSON.parse(Buffer.from(p, 'base64url').toString('utf8')); if (v && typeof v === 'object' && !Array.isArray(v)) return v; } catch { /* below */ }
      throw invalid();
    };
    const header = decode(parts[0]);
    if (header.alg !== 'RS256' || typeof header.kid !== 'string') throw invalid();
    if (now() >= freshUntil) await reload();
    // Google rotates keys: an unknown id may be a new key, but made-up ids must not make us call Google on every request.
    else if (!keys.has(header.kid) && now() - lastFetch > 60_000) await reload();
    const key = keys.get(header.kid);
    if (!key || !verify('RSA-SHA256', Buffer.from(`${parts[0]}.${parts[1]}`), key, Buffer.from(parts[2], 'base64url'))) throw invalid();
    const c = decode(parts[1]); const time = now() / 1000;
    if (c.iss !== 'https://accounts.google.com' && c.iss !== 'accounts.google.com') throw invalid();
    if (c.aud !== clientId) throw invalid();
    if (typeof c.exp !== 'number' || typeof c.iat !== 'number' || c.exp <= time - SKEW || c.iat > time + SKEW) throw invalid();
    if (typeof c.sub !== 'string' || !/^[0-9A-Za-z_-]{1,255}$/.test(c.sub) || typeof c.email !== 'string') throw invalid();
    const email = c.email.trim().toLowerCase();
    if (email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) throw invalid();
    // Google only vouches for addresses it hosts (Gmail, or Workspace = "hd"). Any other address may have changed hands since it was verified.
    if (c.email_verified !== true || !(email.endsWith('@gmail.com') || typeof c.hd === 'string' && c.hd)) throw new AuthError('GOOGLE_EMAIL_UNSUPPORTED', 'Use a Gmail address, or sign up with email and password', 422);
    const name = [...(typeof c.name === 'string' ? c.name : '').replace(/[\p{Cc}\p{Cf}]/gu, '').replace(/\s+/g, ' ').trim()].slice(0, 100).join('');
    return { subject: c.sub, email, name: [...name].length >= 2 ? name : email.split('@')[0].padEnd(2, '_') };
  };
}

@Injectable()
export class GoogleSignIn {
  /** Replaced by tests; production always talks to Google. */
  verify?: (raw: string) => Promise<GoogleProfile>;
  constructor(private readonly store: AuthStore, private readonly sessions: Sessions, @Inject('CONFIG') readonly config: AppConfig) {
    if (config.googleClientId) this.verify = googleVerifier(config.googleClientId);
  }
  async login(input: unknown, web: boolean) {
    const body = object(input, ['credential', 'deviceLabel']);
    if (!this.verify) throw new AuthError('NOT_FOUND', 'Google sign-in is not enabled', 404);
    const credential = string(body.credential, 'credential', 20, 4096);
    const label = string(body.deviceLabel ?? (web ? 'Web' : 'Android'), 'deviceLabel', 1, 100);
    const who = await this.verify(credential);
    // Google's web button issues a new token per click, so a second use is a replay. Android may hand out the same token again within its hour.
    if (web) { try { await this.store.limit(`google-token:${digest(credential)}`, 1, 7200); } catch { throw invalid(); } }
    return this.store.transaction(async c => {
      // One sign-in per Google account at a time, so two first sign-ins cannot both create or link.
      await c.query("SELECT pg_advisory_xact_lock(hashtextextended('google:'||$1,0))", [who.subject]);
      const refused = () => new AuthError('GOOGLE_ACCOUNT_REFUSED', 'This account cannot be used with Google sign-in', 403);
      let userId = (await c.query("SELECT user_id FROM user_identities WHERE provider='GOOGLE' AND subject=$1", [who.subject])).rows[0]?.user_id as string | undefined;
      if (!userId) {
        const created = (await c.query("INSERT INTO users(email_normalized,display_name,status,email_verified_at) VALUES($1,$2,'ACTIVE',now()) ON CONFLICT(email_normalized) DO NOTHING RETURNING id", [who.email, who.name])).rows[0];
        if (created) await c.query("INSERT INTO role_bindings(user_id,role,scope_type) VALUES($1,'SPECTATOR','SYSTEM')", [created.id]);
        else {
          const found = (await c.query('SELECT id,status,synthetic,email_verified_at FROM users WHERE email_normalized=$1 FOR UPDATE', [who.email])).rows[0];
          // Demo accounts use made-up addresses that a stranger may really own: never hand them over.
          if (!found || found.synthetic) throw refused();
          if (found.status === 'PENDING') {
            // Whoever typed this address never proved it is theirs: their password, name and links must not survive the real owner's arrival.
            await c.query("UPDATE users SET status='ACTIVE',email_verified_at=now(),password_hash=NULL,display_name=$2 WHERE id=$1", [found.id, who.name]);
            await c.query('UPDATE auth_action_tokens SET used_at=now() WHERE user_id=$1 AND used_at IS NULL', [found.id]);
            await c.query('UPDATE auth_sessions SET revoked_at=now() WHERE user_id=$1 AND revoked_at IS NULL', [found.id]);
          } else if (!found.email_verified_at || found.status === 'ANONYMIZED') throw refused();
        }
        userId = (created?.id ?? (await c.query('SELECT id FROM users WHERE email_normalized=$1', [who.email])).rows[0].id) as string;
        const linked = await c.query("INSERT INTO user_identities(provider,subject,user_id) VALUES('GOOGLE',$1,$2) ON CONFLICT DO NOTHING", [who.subject, userId]);
        if (!linked.rowCount) throw refused(); // already tied to another Google account
      }
      await expireLocks(c, userId);
      const user = (await c.query("SELECT id FROM users WHERE id=$1 AND status='ACTIVE' AND NOT synthetic FOR UPDATE", [userId])).rows[0];
      if (!user) throw refused();
      return this.sessions.open(c, userId, label, web);
    });
  }
}
