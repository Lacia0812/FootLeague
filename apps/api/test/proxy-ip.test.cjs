const { test } = require('node:test');
const assert = require('node:assert/strict');
const { createHash, randomInt } = require('node:crypto');
const { createApp } = require('../dist/app');
const { loadConfig } = require('../dist/config');
const { AuthStore } = require('../dist/auth/store');
process.loadEnvFile('../../.env');

// Review 12/12/2026: behind the compose nginx every request used to carry the proxy's address, so all web users shared one
// rate-limit bucket. With TRUST_PROXY the limiter keys on the client address that nginx writes into X-Forwarded-For.
const sha = text => createHash('sha256').update(text).digest('hex');
const key = ip => sha('ip:' + ip); const sessionKey = ip => sha('session-ip:' + ip);
const fakeIp = () => `198.51.100.${randomInt(1, 254)}`; // TEST-NET-2, never a real client
const post = (path, base, ip) => fetch(base + '/api/v1/auth/' + path, { method: 'POST', headers: { 'content-type': 'application/json', 'x-forwarded-for': ip }, body: '{}' }).then(r => r.status);
const hit = (base, ip) => post('verify-email', base, ip); // guessable input: strict bucket
const keepAlive = (base, ip) => post('csrf', base, ip); // existing session: wide bucket

test('rate limits use the forwarded client IP only when TRUST_PROXY is set', async () => {
  assert.throws(() => loadConfig({ ...process.env, TRUST_PROXY: 'bad;value' }), /TRUST_PROXY/);
  const used = [];
  for (const trust of [undefined, 'loopback']) {
    const env = { ...process.env }; if (trust) env.TRUST_PROXY = trust; else delete env.TRUST_PROXY;
    const { app } = await createApp(loadConfig(env)); await app.listen(0, '127.0.0.1');
    const base = await app.getUrl(); const db = app.get(AuthStore).pool;
    const exists = async ip => (await db.query('SELECT 1 FROM auth_rate_limits WHERE key_hash=$1', [key(ip)])).rowCount === 1;
    try {
      const a = fakeIp(); const b = `203.0.113.${randomInt(1, 254)}`; used.push(a, b);
      assert.equal(await hit(base, a), 422); // passes the limiter, then the empty body is refused
      if (!trust) {
        assert.equal(await exists(a), false, 'without TRUST_PROXY a client-supplied X-Forwarded-For is ignored');
        continue;
      }
      assert.equal(await exists(a), true, 'the bucket is the forwarded client address');
      for (let i = 1; i < 60; i++) assert.equal(await hit(base, a), 422);
      assert.equal(await hit(base, a), 429, 'client A exhausted its own bucket');
      assert.equal(await hit(base, b), 422, 'client B behind the same proxy is not affected');
      // P23.11: a classroom behind one address keeps its sessions although the strict bucket is empty, and page loads do not eat sign-ins.
      for (let i = 0; i < 70; i++) assert.equal(await keepAlive(base, a), 403, 'session calls have their own bucket (403 = no cookie, not 429)');
      assert.equal(await keepAlive(base, b), 403); assert.equal((await db.query('SELECT hits FROM auth_rate_limits WHERE key_hash=$1', [key(b)])).rows[0].hits, 1);
      await db.query('UPDATE auth_rate_limits SET hits=1200 WHERE key_hash=$1', [sessionKey(b)]);
      assert.equal(await keepAlive(base, b), 429, 'the wide bucket is still a limit');
    } finally {
      await db.query('DELETE FROM auth_rate_limits WHERE key_hash=ANY($1::text[])', [[...used.map(key), ...used.map(sessionKey)]]);
      await app.close();
    }
  }
});
