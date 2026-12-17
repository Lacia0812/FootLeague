const { test } = require('node:test');
const assert = require('node:assert/strict');
const { Buffer } = require('node:buffer');
const { generateKeyPairSync, createHmac, sign, randomUUID, randomInt } = require('node:crypto');
const { createApp } = require('../dist/app');
const { loadConfig } = require('../dist/config');
const { AuthStore } = require('../dist/auth/store');
const { hashPassword, digest, token } = require('../dist/auth/crypto');
const { googleVerifier, GoogleSignIn } = require('../dist/auth/google');
process.loadEnvFile('../../.env');

const CLIENT = '1234567890-abc123.apps.googleusercontent.com';
const pair = generateKeyPairSync('rsa', { modulusLength: 2048 }); const other = generateKeyPairSync('rsa', { modulusLength: 2048 });
const b64 = v => Buffer.from(JSON.stringify(v)).toString('base64url');
const jwk = (p, kid) => ({ ...p.publicKey.export({ format: 'jwk' }), kid, alg: 'RS256', use: 'sig' });
const seconds = () => Math.floor(Date.now() / 1000);
function claims(extra = {}) { return { iss: 'https://accounts.google.com', aud: CLIENT, sub: String(randomInt(1e12)), email: `g${randomUUID()}@gmail.com`, email_verified: true, name: 'Synthetic Google', iat: seconds(), exp: seconds() + 3600, jti: randomUUID(), ...extra }; }
function jwt(c, { header = {}, key = pair.privateKey } = {}) {
  const body = `${b64({ alg: 'RS256', kid: 'k1', typ: 'JWT', ...header })}.${b64(c)}`;
  return `${body}.${sign('RSA-SHA256', Buffer.from(body), key).toString('base64url')}`;
}
function keysHttp(state) { return async (url, o) => { assert.equal(url, 'https://www.googleapis.com/oauth2/v3/certs'); assert.equal(o.redirect, 'error'); state.calls++; if (state.down) throw new Error('offline'); return { ok: true, headers: { get: () => 'public, max-age=3600' }, json: async () => ({ keys: state.keys }) }; }; }
const code = c => e => e.code === c;

test('Google token: only a fresh RS256 token signed by Google for our client with a Google-hosted address passes', async () => {
  const state = { calls: 0, keys: [jwk(pair, 'k1')] }; const check = googleVerifier(CLIENT, keysHttp(state));
  const good = claims({ email: 'Someone@Gmail.com', name: ' A‮  B\u0000 ' });
  assert.deepEqual(await check(jwt(good)), { subject: good.sub, email: 'someone@gmail.com', name: 'A B' });
  assert.equal((await check(jwt(claims({ email: 'a@company.example', hd: 'company.example' })))).email, 'a@company.example');
  assert.equal((await check(jwt(claims({ name: undefined, email: 'x@gmail.com' })))).name, 'x_');
  const bad = {
    'other key': jwt(claims(), { key: other.privateKey }), 'other app': jwt(claims({ aud: '999-x.apps.googleusercontent.com' })), 'audience list': jwt(claims({ aud: [CLIENT] })), 'other issuer': jwt(claims({ iss: 'https://evil.invalid' })),
    expired: jwt(claims({ iat: seconds() - 7200, exp: seconds() - 120 })), future: jwt(claims({ iat: seconds() + 600 })), 'no expiry': jwt(claims({ exp: undefined })), 'no subject': jwt(claims({ sub: '' })), garbage: 'a.b.c', empty: '',
  };
  for (const [name, value] of Object.entries(bad)) await assert.rejects(check(value), code('GOOGLE_TOKEN_INVALID'), name);
  // alg=none and "HMAC with the public key" downgrades; a payload swapped under a valid signature.
  const none = `${b64({ alg: 'none', kid: 'k1' })}.${b64(claims())}`; await assert.rejects(check(`${none}.`), code('GOOGLE_TOKEN_INVALID')); await assert.rejects(check(`${none}.AA`), code('GOOGLE_TOKEN_INVALID'));
  const hs = `${b64({ alg: 'HS256', kid: 'k1' })}.${b64(claims())}`; await assert.rejects(check(`${hs}.${createHmac('sha256', pair.publicKey.export({ type: 'spki', format: 'pem' })).update(hs).digest('base64url')}`), code('GOOGLE_TOKEN_INVALID'));
  const p = jwt(claims()).split('.'); await assert.rejects(check(`${p[0]}.${b64(claims({ email: 'victim@gmail.com' }))}.${p[2]}`), code('GOOGLE_TOKEN_INVALID'));
  // Addresses Google does not host, or has not verified, prove nothing about who owns them today.
  for (const c of [{ email: 'a@outlook.example' }, { email_verified: false }, { email_verified: 'true' }, { email: 'a@gmail.com.evil.example' }]) await assert.rejects(check(jwt(claims(c))), code('GOOGLE_EMAIL_UNSUPPORTED'));
});

test('Google keys: cached, rotated once, unknown ids cannot flood Google, an outage is not "wrong token"', async () => {
  let now = Date.now(); const state = { calls: 0, keys: [jwk(pair, 'k1')] }; const check = googleVerifier(CLIENT, keysHttp(state), () => now);
  await Promise.all([check(jwt(claims())), check(jwt(claims()))]); assert.equal(state.calls, 1);
  for (let i = 0; i < 5; i++) await assert.rejects(check(jwt(claims(), { header: { kid: 'x' + i } })), code('GOOGLE_TOKEN_INVALID')); assert.equal(state.calls, 1);
  now += 61_000; state.keys = [jwk(other, 'k2')];
  await check(jwt(claims(), { header: { kid: 'k2' }, key: other.privateKey })); assert.equal(state.calls, 2);
  await assert.rejects(check(jwt(claims())), code('GOOGLE_TOKEN_INVALID')); // retired key
  const down = { calls: 0, down: true }; await assert.rejects(googleVerifier(CLIENT, keysHttp(down))(jwt(claims())), code('GOOGLE_UNAVAILABLE'));
});

test('Google sign-in creates, links and refuses accounts safely', async () => {
  const config = { ...loadConfig(), googleClientId: CLIENT }; const { app } = await createApp(config); await app.listen(0, '127.0.0.1');
  const base = await app.getUrl(); const db = app.get(AuthStore).pool; const google = app.get(GoogleSignIn); const origin = config.origins[0];
  google.verify = googleVerifier(CLIENT, keysHttp({ calls: 0, keys: [jwk(pair, 'k1')] }));
  const post = async (path, data, headers = {}) => { const r = await fetch(`${base}/api/v1/${path}`, { method: 'POST', headers: { 'content-type': 'application/json', ...headers }, body: JSON.stringify(data) }); return { status: r.status, body: await r.json(), cookie: r.headers.get('set-cookie') }; };
  const me = async access => (await fetch(`${base}/api/v1/me`, { headers: { authorization: `Bearer ${access}` } })).json();
  const user = async e => (await db.query('SELECT id,status,password_hash,display_name,email_verified_at FROM users WHERE email_normalized=$1', [e])).rows[0];
  const password = 'Long password 123!'; const hash = await hashPassword(password);
  const add = async (e, status, extra = {}) => (await db.query('INSERT INTO users(email_normalized,display_name,status,password_hash,synthetic,email_verified_at) VALUES($1,$2,$3,$4,$5,$6) RETURNING id', [e, 'Planted Name', status, hash, extra.synthetic ?? false, extra.unverified || status === 'PENDING' ? null : new Date()])).rows[0].id;
  await db.query('DELETE FROM auth_rate_limits');
  try {
    assert.deepEqual(await (await fetch(`${base}/api/v1/auth/providers`)).json(), { google: CLIENT });
    // New person: verified SPECTATOR, no password.
    const c = claims(); const first = await post('auth/google', { credential: jwt(c) }); assert.equal(first.status, 200, JSON.stringify(first.body)); assert.ok(first.body.refreshToken);
    const profile = await me(first.body.accessToken); assert.equal(profile.email, c.email); assert.deepEqual(profile.roles.map(r => r.role), ['SPECTATOR']);
    const row = await user(c.email); assert.equal(row.status, 'ACTIVE'); assert.equal(row.password_hash, null);
    assert.equal((await post('auth/login', { email: c.email, password })).status, 401);
    // Same Google id, changed address: still the same account, whose address does not move.
    const again = await post('auth/google', { credential: jwt({ ...c, jti: randomUUID(), email: `new${randomUUID()}@gmail.com` }) }); assert.equal((await me(again.body.accessToken)).id, row.id);
    // Two first sign-ins at once make one account.
    const twin = claims(); const both = await Promise.all([1, 2, 3].map(() => post('auth/google', { credential: jwt({ ...twin, jti: randomUUID() }) }))); assert.deepEqual(both.map(r => r.status), [200, 200, 200]);
    assert.equal(new Set(await Promise.all(both.map(async r => (await me(r.body.accessToken)).id))).size, 1);
    // Web: HttpOnly cookie, no refresh token in the body, one use per token, foreign origins refused.
    const w = jwt(claims()); const web = await post('auth/google', { credential: w }, { origin }); assert.equal(web.status, 200); assert.equal(web.body.refreshToken, undefined); assert.ok(web.body.csrfToken); assert.match(web.cookie, /HttpOnly/);
    const replay = await post('auth/google', { credential: w }, { origin }); assert.equal(replay.status, 401); assert.equal(replay.body.code, 'GOOGLE_TOKEN_INVALID');
    assert.equal((await post('auth/google', { credential: jwt(claims()) }, { origin: 'https://evil.invalid' })).status, 403);
    assert.equal((await post('auth/google', { credential: jwt(claims()), role: 'ADMIN' })).status, 400);
    // Pre-registered by a stranger and never verified: the real owner gets a clean account.
    const planted = `p${randomUUID()}@gmail.com`; const plantedId = await add(planted, 'PENDING'); const link = token(); await db.query("INSERT INTO auth_action_tokens(token_hash,user_id,purpose,expires_at) VALUES($1,$2,'VERIFY',now()+interval '15 minutes')", [digest(link), plantedId]);
    const owner = await post('auth/google', { credential: jwt(claims({ email: planted })) }); assert.equal((await me(owner.body.accessToken)).displayName, 'Synthetic Google');
    assert.equal((await post('auth/login', { email: planted, password })).status, 401); assert.equal((await post('auth/verify-email', { token: link })).status, 422);
    // Verified account: linked, keeps its password and name. A second Google id for the same address is refused.
    const real = `r${randomUUID()}@gmail.com`; const realId = await add(real, 'ACTIVE'); const linked = await post('auth/google', { credential: jwt(claims({ email: real })) }); const linkedMe = await me(linked.body.accessToken);
    assert.equal(linkedMe.id, realId); assert.equal(linkedMe.displayName, 'Planted Name'); assert.equal((await post('auth/login', { email: real, password })).status, 200);
    assert.equal((await post('auth/google', { credential: jwt(claims({ email: real })) })).body.code, 'GOOGLE_ACCOUNT_REFUSED');
    // Demo, locked and unverified accounts are never opened, and nothing is linked to them.
    for (const [status, extra] of [['ACTIVE', { synthetic: true }], ['PENDING', { synthetic: true }], ['LOCKED', {}], ['ANONYMIZED', {}], ['ACTIVE', { unverified: true }]]) {
      const e = `n${randomUUID()}@gmail.com`; const uid = await add(e, status, extra); const r = await post('auth/google', { credential: jwt(claims({ email: e })) });
      assert.equal(r.status, 403, `${status} ${JSON.stringify(extra)}`); assert.equal(r.body.code, 'GOOGLE_ACCOUNT_REFUSED');
      assert.equal((await db.query('SELECT 1 FROM user_identities WHERE user_id=$1', [uid])).rowCount, 0); assert.equal((await user(e)).status, status); assert.equal((await user(e)).password_hash, hash);
    }
    // Locked after linking: the lock wins.
    await db.query("UPDATE users SET status='LOCKED' WHERE id=$1", [realId]); const sub = (await db.query('SELECT subject FROM user_identities WHERE user_id=$1', [realId])).rows[0].subject;
    assert.equal((await post('auth/google', { credential: jwt(claims({ sub, email: real })) })).status, 403);
    google.verify = undefined; assert.equal((await post('auth/google', { credential: jwt(claims()) })).status, 404);
  } finally { await app.close(); }
});
