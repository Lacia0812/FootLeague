process.env.BOOKING_ENABLED = 'true'; process.env.COMMUNITY_ENABLED = 'true'; process.env.AI_ASSISTANT_ENABLED = 'true'; // security must cover the optional modules' routes; their disabled state (404) is tested in optional-feature.test.cjs / assistant.test.cjs
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { start } = require('./fixture.cjs');

const fill = p => p.replace(/\{[^}]+\}/g, () => randomUUID());

test('P16 security: every private route rejects anonymous callers, strangers cannot write, garbage input never causes a 5xx, injection stays inert (real PostgreSQL)', async () => {
  const f = await start(); const { db, call } = f;
  try {
    const doc = await (await fetch(f.base + '/api/openapi.json')).json();
    const routes = [];
    for (const [path, ops] of Object.entries(doc.paths)) for (const method of Object.keys(ops)) if (['get', 'post', 'put', 'patch', 'delete'].includes(method)) routes.push({ method: method.toUpperCase(), path: fill(path.replace(/^\/api\/v1/, '')).replace(/^\//, '') });
    assert.ok(routes.length > 80, `expected the full API surface in OpenAPI, got ${routes.length}`);
    // P21: assistant status/messages are guest-accessible by design (public data only; signed-in scope re-checked per tool call) — covered by assistant.test.cjs.
    const isPublic = r => /^(public\/|health|ready|assistant\/(status|messages)$|auth\/(register|login|refresh|csrf|forgot-password|resend-verification|verify-email|reset-password|logout))/.test(r.path) || r.path.startsWith('auth/');
    const stranger = await f.actor(false); const org = f.org;
    const raw = (a, r, body) => call(a, r.method, r.path, body);

    // 1) anonymous: every non-public route answers 401 (never data, never a crash)
    const anonFails = []; const strangerFails = []; const garbageFails = [];
    for (const r of routes.filter(r => !isPublic(r))) {
      const res = await raw(null, r, r.method === 'GET' || r.method === 'DELETE' ? undefined : {});
      if (res.status !== 401) anonFails.push(`${r.method} ${r.path.replace(/[0-9a-f-]{36}/g, ':id')} -> ${res.status}`);
    }
    assert.deepEqual(anonFails, []);
    // 2) a signed-in stranger (no role) never succeeds on organization/season/team/match scoped writes and never gets a 5xx on any route
    for (const r of routes.filter(r => !isPublic(r))) {
      const res = await raw(stranger, r, r.method === 'GET' || r.method === 'DELETE' ? undefined : {});
      if (res.status >= 500) strangerFails.push(`${r.method} ${r.path} -> ${res.status}`);
      if (r.method !== 'GET' && /^(organizations|seasons|teams|matches|registrations)\//.test(r.path) && res.status < 300 && !/\/read(-all)?$|\/follows/.test(r.path)) strangerFails.push(`WRITE ${r.method} ${r.path} -> ${res.status}`);
    }
    assert.deepEqual(strangerFails, []);
    // 3) organizer with garbage bodies: validation errors are 4xx, never 5xx
    const garbage = [[], 'text', 12345, null, { a: { b: { c: [1, 2, 3] } } }, { id: "'; DROP TABLE users;--", name: '<script>alert(1)</script>', reason: 'x'.repeat(5000) }];
    for (const r of routes.filter(r => !isPublic(r) && r.method !== 'GET' && r.method !== 'DELETE')) for (const body of garbage) {
      const res = await raw(org, r, body); if (res.status >= 500) garbageFails.push(`${r.method} ${r.path} ${JSON.stringify(body).slice(0, 30)} -> ${res.status}`);
    }
    assert.deepEqual(garbageFails, []);
    // 4) injection and markup stay inert; JSON responses are never sniffed as HTML
    const inj = await fetch(f.base + "/api/v1/public/seasons?q=" + encodeURIComponent("' OR 1=1; DROP TABLE users;--"));
    assert.ok(inj.status < 500); assert.equal(inj.headers.get('x-content-type-options'), 'nosniff'); assert.match(inj.headers.get('content-type'), /application\/json/);
    assert.equal((await db.query("SELECT to_regclass('public.users') AS t")).rows[0].t, 'users');
    // 5) oversized body is rejected, not buffered forever
    const big = await fetch(f.base + '/api/v1/auth/login', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ email: 'a@example.invalid', password: 'x'.repeat(3_000_000) }) });
    assert.ok(big.status >= 400 && big.status < 500, `oversized body status ${big.status}`);
    // 6) login brute force is rate limited
    let limited = false; for (let i = 0; i < 40 && !limited; i++) limited = (await call(null, 'POST', 'auth/login', { email: `nobody-${tag(f)}@example.invalid`, password: 'Wrong-Password-1' })).status === 429;
    assert.equal(limited, true);
    // 7) CORS: an unknown origin is not echoed back
    const cors = await fetch(f.base + '/api/v1/health', { headers: { Origin: 'https://evil.example' } }); assert.notEqual(cors.headers.get('access-control-allow-origin'), 'https://evil.example');
  } finally { await f.stop(); }
});
const tag = f => f.tag;
