const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { createApp } = require('../dist/app');
const { loadConfig } = require('../dist/config');
const { AuthStore } = require('../dist/auth/store');
const { digest, token } = require('../dist/auth/crypto');
const { id } = require('../database/seed.cjs');
process.loadEnvFile('../../.env');

test('scoped API rejects horizontal/vertical ID changes; audited grants revoke on next request; own profile and sessions only', async () => {
  const { app } = await createApp(loadConfig()); await app.listen(0, '127.0.0.1');
  const base = await app.getUrl(); const db = app.get(AuthStore).pool;
  const created = [];
  async function actor(admin = false) {
    const user = (await db.query("INSERT INTO users(email_normalized,display_name,status,email_verified_at) VALUES($1,'Synthetic Permission Test','ACTIVE',now()) RETURNING id", [`rbac-${randomUUID()}@example.invalid`])).rows[0].id;
    created.push(user);
    const session = (await db.query("INSERT INTO auth_sessions(user_id,refresh_hash,device_label,expires_at) VALUES($1,$2,'TEST',now()+interval '1 day') RETURNING id", [user, digest(token())])).rows[0].id;
    const access = token(); await db.query("INSERT INTO auth_access_tokens(token_hash,session_id,expires_at) VALUES($1,$2,now()+interval '15 minutes')", [digest(access), session]);
    if (admin) await db.query("INSERT INTO role_bindings(user_id,role,scope_type) VALUES($1,'ADMIN','SYSTEM')", [user]);
    return { user, session, access };
  }
  async function request(actor, method, path, body) {
    const r = await fetch(base + '/api/v1/' + path, { method, headers: { 'content-type': 'application/json', authorization: 'Bearer ' + actor.access }, body: body === undefined ? undefined : JSON.stringify(body) });
    return { status: r.status, body: await r.json() };
  }
  try {
    const admin = await actor(true); const manager = await actor(); const spectator = await actor();
    const teams = (await db.query('SELECT team_id FROM season_teams WHERE season_id=$1 ORDER BY team_id LIMIT 2', [id('league8')])).rows;
    const grant = { userId: manager.user, role: 'TEAM_MANAGER', scopeType: 'TEAM', scopeId: teams[0].team_id, reason: 'Synthetic scope verification' };
    assert.equal((await request(spectator, 'POST', 'admin/roles', grant)).status, 403);
    assert.equal((await request(admin, 'POST', 'admin/roles', { ...grant, userId: admin.user })).status, 403);
    const binding = await request(admin, 'POST', 'admin/roles', grant);
    assert.equal(binding.status, 201);
    assert.equal((await request(manager, 'GET', `me/scopes/TEAM/${teams[0].team_id}`)).status, 200);
    assert.equal((await request(manager, 'GET', `me/scopes/TEAM/${teams[1].team_id}`)).status, 403);
    assert.equal((await request(admin, 'GET', `me/scopes/TEAM/${teams[0].team_id}`)).status, 403); // Admin is not an implicit business bypass.
    assert.equal((await request(manager, 'POST', 'admin/roles', { ...grant, role: 'ADMIN', scopeType: 'SYSTEM', scopeId: undefined })).status, 403);
    assert.equal((await request(admin, 'DELETE', `admin/roles/${binding.body.id}`, { reason: 'Synthetic permission revoked' })).status, 200);
    assert.equal((await request(manager, 'GET', `me/scopes/TEAM/${teams[0].team_id}`)).status, 403);
    assert.equal((await db.query('SELECT count(*) FROM audit_logs WHERE object_id=$1', [binding.body.id])).rows[0].count, '2');
    const match = (await db.query('SELECT id FROM matches WHERE season_id=$1 LIMIT 1', [id('league8')])).rows[0].id;
    const ref = await request(admin, 'POST', 'admin/roles', { userId: manager.user, role: 'REFEREE', scopeType: 'MATCH', scopeId: match, reason: 'Synthetic referee assignment' });
    assert.equal(ref.status, 201);
    assert.equal((await request(manager, 'GET', `me/scopes/MATCH/${match}`)).status, 200);
    assert.equal((await request(manager, 'GET', `me/scopes/MATCH/${randomUUID()}`)).status, 403);
    const profile = await request(manager, 'GET', 'me');
    assert.deepEqual(Object.keys(profile.body).sort(), ['avatarVersion','displayName','email','id','roles','teamName','version']);
    assert.equal((await request(manager, 'PATCH', 'me', { userId: spectator.user, displayName: 'Changed', expectedVersion: profile.body.version })).status, 400);
    assert.equal((await request(manager, 'PATCH', 'me', { displayName: 'Changed', expectedVersion: profile.body.version })).status, 200);
    assert.equal((await request(manager, 'PATCH', 'me', { displayName: 'Changed twice', expectedVersion: profile.body.version })).status, 409);
    assert.equal((await request(manager, 'DELETE', `me/sessions/${spectator.session}`)).status, 404);
    assert.equal((await request(manager, 'DELETE', `me/sessions/${manager.session}`)).status, 200);
    assert.equal((await request(manager, 'GET', 'me')).status, 401);
  } finally {
    await db.query("UPDATE users SET status='LOCKED' WHERE id=ANY($1::uuid[])", [created]);
    await app.close();
  }
});
