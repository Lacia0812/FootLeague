const { test } = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { loadConfig } = require('../dist/config');
const { createApp } = require('../dist/app');
process.loadEnvFile('../../.env');

async function server(config, run) {
  const { app, document } = await createApp(config);
  await app.listen(0, '127.0.0.1');
  try { await run(await app.getUrl(), document); }
  finally { await app.close(); }
}

test('configuration rejects invalid inputs without echoing credentials', () => {
  assert.throws(() => loadConfig({ DATABASE_URL: 'secret-invalid' }), /^Error: Invalid DATABASE_URL$/);
  assert.throws(() => loadConfig({ ...process.env, NODE_ENV: 'production', CORS_ORIGINS: 'http://localhost:8080' }), /HTTPS/);
  assert.throws(() => loadConfig({ ...process.env, PORT: 'NaN' }), /PORT/);
});

test('real PostgreSQL/Redis readiness, liveness, request ID, CORS and Swagger contract', async () => {
  const config = loadConfig();
  const origin = config.origins[0];
  await server(config, async (url, document) => {
    const requestId = '420b4be2-1a4b-4c6f-8c49-0f57cecc64b5';
    const live = await fetch(url + '/api/v1/health', { headers: { 'x-request-id': requestId, origin } });
    assert.equal(live.status, 200);
    assert.equal(live.headers.get('x-request-id'), requestId);
    assert.equal(live.headers.get('access-control-allow-origin'), origin);
    assert.deepEqual(await live.json(), { status: 'ok', service: 'footleague-api' });
    const ready = await fetch(url + '/api/v1/ready');
    assert.equal(ready.status, 200);
    assert.deepEqual(await ready.json(), { status: 'ready', dependencies: { postgres: 'up', redis: 'up' } });
    const blocked = await fetch(url + '/api/v1/health', { headers: { origin: 'https://untrusted.invalid', 'x-request-id': 'not-a-uuid' } });
    assert.equal(blocked.headers.get('access-control-allow-origin'), null);
    assert.notEqual(blocked.headers.get('x-request-id'), 'not-a-uuid');
    assert.equal((await fetch(url + '/api/docs')).status, 200);
    assert.deepEqual(await (await fetch(url + '/api/openapi.json')).json(), document);
    assert.deepEqual(document, JSON.parse(readFileSync('../../packages/contracts/openapi.json', 'utf8')));
    const missing = await fetch(url + '/api/v1/missing?token=do-not-log');
    assert.equal(missing.status, 404);
    const error = await missing.json();
    assert.equal(error.code, 'NOT_FOUND');
    assert.equal(error.requestId, missing.headers.get('x-request-id'));
    assert.ok(!JSON.stringify(error).includes('do-not-log'));
  });
});

test('unreachable Redis returns 503 while PostgreSQL and liveness stay healthy', async () => {
  await server({ ...loadConfig(), redisUrl: 'redis://127.0.0.1:1' }, async url => {
    const response = await fetch(url + '/api/v1/ready');
    assert.equal(response.status, 503);
    assert.deepEqual(await response.json(), { status: 'not_ready', dependencies: { postgres: 'up', redis: 'down' } });
    assert.equal((await fetch(url + '/api/v1/health')).status, 200);
  });
});
