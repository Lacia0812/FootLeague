import { createPrivateKey, sign } from 'node:crypto';
import type { FcmRequest, PushResult } from './push.provider';

/** Fixed Google endpoints: service-account JSON cannot redirect credentials. */
export function fcmTransport(accountJson: string, http: typeof fetch = fetch): (request: FcmRequest) => Promise<PushResult> {
  let cached: { token: string; until: number } | undefined;
  let pending: Promise<string> | undefined;
  async function exchange(): Promise<string> {
    const account = JSON.parse(accountJson);
    if (account.type !== 'service_account' || typeof account.client_email !== 'string' || typeof account.private_key !== 'string') throw new Error('Invalid account');
    const key = createPrivateKey(account.private_key);
    if (key.asymmetricKeyType !== 'rsa') throw new Error('RSA required');
    const now = Math.floor(Date.now() / 1000);
    const encode = (v: object) => Buffer.from(JSON.stringify(v)).toString('base64url');
    const data = `${encode({ alg: 'RS256', typ: 'JWT' })}.${encode({ iss: account.client_email, scope: 'https://www.googleapis.com/auth/firebase.messaging', aud: 'https://oauth2.googleapis.com/token', iat: now, exp: now + 3600 })}`;
    const assertion = `${data}.${sign('RSA-SHA256', Buffer.from(data), key).toString('base64url')}`;
    const response = await http('https://oauth2.googleapis.com/token', { method: 'POST', redirect: 'error', signal: AbortSignal.timeout(10000), headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }) });
    if (!response.ok) throw new Error('OAuth rejected');
    const body = await response.json();
    if (typeof body.access_token !== 'string' || !Number.isFinite(body.expires_in) || body.expires_in <= 60) throw new Error('OAuth response invalid');
    cached = { token: body.access_token, until: Date.now() + (Math.min(body.expires_in, 3600) - 60) * 1000 };
    return cached.token;
  }
  async function access(): Promise<string> {
    if (cached && cached.until > Date.now()) return cached.token;
    pending ??= exchange().finally(() => { pending = undefined; });
    return pending;
  }
  return async request => {
    try {
      if (!/^[a-z][a-z0-9-]{4,61}[a-z0-9]$/.test(request.projectId)) return { ok: false, reason: 'FCM_CONFIG_INVALID' };
      const response = await http(`https://fcm.googleapis.com/v1/projects/${request.projectId}/messages:send`, { method: 'POST', redirect: 'error', signal: AbortSignal.timeout(10000), headers: { Authorization: `Bearer ${await access()}`, 'Content-Type': 'application/json' }, body: JSON.stringify(request.body) });
      if (response.status === 401) cached = undefined;
      const body = await response.json();
      if (response.ok && typeof body.name === 'string') return { ok: true };
      const invalid = Array.isArray(body.error?.details) && body.error.details.some((d: { '@type'?: string; errorCode?: string }) => d['@type'] === 'type.googleapis.com/google.firebase.fcm.v1.FcmError' && d.errorCode === 'UNREGISTERED');
      return { ok: false, invalidToken: invalid, reason: invalid ? 'UNREGISTERED' : `FCM_HTTP_${response.status}` };
    } catch { return { ok: false, reason: 'FCM_TRANSPORT_FAILED' }; }
  };
}
