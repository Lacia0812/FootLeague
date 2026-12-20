const { test } = require('node:test');
const { setTimeout } = require('node:timers');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { URL, URLSearchParams } = require('node:url');
const { createApp } = require('../dist/app');
const { loadConfig } = require('../dist/config');
const { AuthStore } = require('../dist/auth/store');
const { AuthMail } = require('../dist/auth/mail');
const { digest } = require('../dist/auth/crypto');
process.loadEnvFile('../../.env');

test('real SMTP links, duplicate email, one-use/expired tokens, refresh replay, CSRF and immediate revocation', async () => {
  const { app } = await createApp(loadConfig());
  await app.listen(0, '127.0.0.1');
  const base = await app.getUrl(); const store = app.get(AuthStore); const mail = app.get(AuthMail);
  const address = `auth-${randomUUID()}@example.invalid`; const password = 'Long password 123!';
  const origin = loadConfig().origins[0];
  async function request(path, data, headers = {}) {
    const r = await fetch(base + '/api/v1/' + path, { method: 'POST', headers: { 'content-type': 'application/json', ...headers }, body: JSON.stringify(data) });
    return { status: r.status, body: await r.json(), cookie: r.headers.get('set-cookie')?.split(';')[0], fullCookie: r.headers.get('set-cookie') };
  }
  async function link(subject) {
    for (let attempt = 0; attempt < 8; attempt++) {
      await mail.deliver();
      const list = await (await fetch('http://127.0.0.1:8025/api/v1/messages')).json();
      const match = list.messages.find(m => m.To.some(to => to.Address === address) && m.Subject.includes(subject));
      if (match) {
        const message = await (await fetch('http://127.0.0.1:8025/api/v1/message/' + match.ID)).json();
        const url = new URL(message.Text.match(/https?:\/\/\S+/)[0]);
        assert.equal(url.pathname, '/auth/action');
        return new URLSearchParams(url.hash.slice(1)).get('token');
      }
    }
    assert.fail('SMTP delivery missing');
  }
  try {
    const registration = { email: address.toUpperCase(), password, displayName: 'Synthetic Auth Test' };
    assert.equal((await request('auth/register', { ...registration, role: 'ADMIN' })).status, 400);
    assert.equal((await request('auth/register', registration)).status, 202);
    assert.equal((await request('auth/register', registration)).status, 202);
    const user = (await store.pool.query('SELECT id,password_hash FROM users WHERE email_normalized=$1', [address])).rows;
    assert.equal(user.length, 1); assert.ok(user[0].password_hash.startsWith('scrypt$'));
    assert.equal((await request('auth/login', { email: address, password })).status, 401);
    // Signing up again before verifying: the newest password wins and only the newest link works.
    const old = await link('Xác thực email');
    await fetch('http://127.0.0.1:8025/api/v1/search?query=' + encodeURIComponent(`to:${address}`), { method: 'DELETE' });
    await store.pool.query('DELETE FROM auth_rate_limits');
    assert.equal((await request('auth/register', { ...registration, password: password + 'moi' })).status, 202);
    const verify = await link('Xác thực email'); assert.notEqual(verify, old);
    assert.equal((await request('auth/verify-email', { token: old })).status, 422);
    assert.equal((await request('auth/verify-email', { token: verify })).status, 200);
    assert.equal((await request('auth/verify-email', { token: verify })).status, 422);
    // An address that already has an active account: same answer, nothing changes, but its owner is told by mail.
    const queued = async () => Number((await store.pool.query('SELECT count(*) n FROM auth_mail_queue WHERE user_id=$1', [user[0].id])).rows[0].n);
    const before = await queued();
    assert.deepEqual(await request('auth/register', { ...registration, password: password + 'ke-khac', displayName: 'Another' }), await request('auth/register', { ...registration, email: `moi-${address}` }));
    assert.equal((await request('auth/resend-verification', { email: address })).status, 202);
    assert.equal(await queued(), before + 2);
    let told = [];
    for (let i = 0; i < 20 && told.length < 2; i++) { await mail.deliver(); told = (await (await fetch('http://127.0.0.1:8025/api/v1/search?query=' + encodeURIComponent(`to:${address}`))).json()).messages.filter(m => m.Subject.includes('đã có tài khoản') && m.To.some(to => to.Address === address)); await new Promise(r => setTimeout(r, 250)); }
    assert.equal(told.length, 2);
    const note = (await (await fetch('http://127.0.0.1:8025/api/v1/message/' + told[0].ID)).json()).Text;
    assert.match(note, /\/login/); assert.doesNotMatch(note, /token/);
    assert.equal((await request('auth/login', { email: address, password: password + 'ke-khac' })).status, 401);
    assert.equal((await store.pool.query('SELECT display_name FROM users WHERE id=$1', [user[0].id])).rows[0].display_name, 'Synthetic Auth Test');
    await store.pool.query('UPDATE users SET password_hash=$2 WHERE id=$1', [user[0].id, user[0].password_hash]);
    await store.pool.query('DELETE FROM auth_rate_limits');
    const login = await request('auth/login', { email: address, password });
    assert.equal(login.status, 200); assert.ok(login.body.refreshToken);
    const rotated = await request('auth/refresh', { refreshToken: login.body.refreshToken });
    assert.equal(rotated.status, 200);
    assert.equal((await request('auth/refresh', { refreshToken: login.body.refreshToken })).status, 401);
    assert.equal((await request('auth/logout', {}, { authorization: 'Bearer ' + rotated.body.accessToken })).status, 401);
    const web = await request('auth/login', { email: address, password }, { origin });
    assert.equal(web.status, 200); assert.equal(web.body.refreshToken, undefined);
    assert.match(web.fullCookie, /HttpOnly/); assert.match(web.fullCookie, /SameSite=Strict/);
    assert.equal((await request('auth/refresh', {}, { origin, cookie: web.cookie })).status, 403);
    assert.equal((await request('auth/refresh', {}, { origin: 'https://evil.invalid', cookie: web.cookie, 'x-csrf-token': web.body.csrfToken })).status, 403);
    const refreshed = await request('auth/refresh', {}, { origin, cookie: web.cookie, 'x-csrf-token': web.body.csrfToken });
    assert.equal(refreshed.status, 200);
    const known = await request('auth/forgot-password', { email: address });
    const unknown = await request('auth/forgot-password', { email: `absent-${randomUUID()}@example.invalid` });
    assert.deepEqual(known.body, unknown.body); assert.equal(known.status, unknown.status);
    const reset = await link('Đặt lại mật khẩu');
    const resets = async () => Number((await store.pool.query("SELECT count(*) n FROM auth_action_tokens t JOIN users u ON u.id=t.user_id WHERE u.email_normalized=$1 AND t.purpose='RESET'", [address])).rows[0].n);
    const issued = await resets();
    await store.pool.query('UPDATE users SET synthetic=true WHERE email_normalized=$1', [address]);
    const demo = await request('auth/forgot-password', { email: address });
    assert.deepEqual(demo.body, unknown.body); assert.equal(await resets(), issued, 'demo accounts must never get a reset link');
    await store.pool.query('UPDATE users SET synthetic=false WHERE email_normalized=$1', [address]);
    assert.equal((await request('auth/reset-password', { token: reset, password: password + 'new' })).status, 200);
    assert.equal((await request('auth/reset-password', { token: reset, password: password + 'new' })).status, 422);
    assert.equal((await request('auth/logout', {}, { authorization: 'Bearer ' + refreshed.body.accessToken })).status, 401);
    const fresh = await request('auth/login', { email: address, password: password + 'new' });
    assert.equal(fresh.status, 200);
    await store.pool.query("UPDATE auth_access_tokens SET expires_at=now()-interval '1 second' WHERE token_hash=$1", [digest(fresh.body.accessToken)]);
    assert.equal((await request('auth/logout', {}, { authorization: 'Bearer ' + fresh.body.accessToken })).status, 401);
    // Use a unique expired token without exposing it to output.
    const rawExpired = require('../dist/auth/crypto').token();
    await store.pool.query("INSERT INTO auth_action_tokens(token_hash,user_id,purpose,expires_at) VALUES($1,$2,'RESET',now()-interval '1 second')", [digest(rawExpired), user[0].id]);
    assert.equal((await request('auth/reset-password', { token: rawExpired, password })).status, 422);
    await store.pool.query("UPDATE users SET status='LOCKED' WHERE id=$1", [user[0].id]);
    { const r = await request('auth/login', { email: address, password: password + 'new' }); assert.equal(r.status, 403); assert.equal(r.body.code, 'ACCOUNT_LOCKED'); }
    for (let i = 0; i < 10; i++) await store.limit(`test-${address}`, 10);
    await assert.rejects(store.limit(`test-${address}`, 10), e => e.getStatus() === 429);
  } finally { await app.close(); }
});
