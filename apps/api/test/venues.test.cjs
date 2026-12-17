const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { createApp } = require('../dist/app');
const { loadConfig } = require('../dist/config');
const { AuthStore } = require('../dist/auth/store');
const { digest, token } = require('../dist/auth/crypto');
const { id } = require('../database/seed.cjs');
process.loadEnvFile('../../.env');

test('P21.V1 venue owner (BTC = chủ sân): edit venue, add/rename/delete pitches, delete only when unused, deactivate otherwise', async () => {
  const { app } = await createApp(loadConfig()); await app.listen(0, '127.0.0.1');
  const base = await app.getUrl(); const db = app.get(AuthStore).pool;
  const users = []; const tag = randomUUID().slice(0, 8);
  async function actor(organizer) {
    const user = (await db.query("INSERT INTO users(email_normalized,display_name,status,email_verified_at) VALUES($1,'Synthetic Venue Test','ACTIVE',now()) RETURNING id", [`venue-${randomUUID()}@example.invalid`])).rows[0].id;
    users.push(user);
    const session = (await db.query("INSERT INTO auth_sessions(user_id,refresh_hash,device_label,expires_at) VALUES($1,$2,'TEST',now()+interval '1 day') RETURNING id", [user, digest(token())])).rows[0].id;
    const access = token(); await db.query("INSERT INTO auth_access_tokens(token_hash,session_id,expires_at) VALUES($1,$2,now()+interval '15 minutes')", [digest(access), session]);
    if (organizer) await db.query("INSERT INTO role_bindings(user_id,role,scope_type,organization_id) VALUES($1,'ORGANIZER','ORGANIZATION',$2)", [user, id('org')]);
    return { access, user };
  }
  const call = async (a, method, path, body) => {
    const r = await fetch(base + '/api/v1/' + path, { method, headers: { 'content-type': 'application/json', authorization: 'Bearer ' + a.access }, body: body === undefined ? undefined : JSON.stringify(body) });
    return { status: r.status, body: await r.json() };
  };
  const ok = async (p, status = 200) => { const r = await p; assert.equal(r.status, status, JSON.stringify(r.body)); return r.body; };
  const O = `organizations/${id('org')}`;
  try {
    const org = await actor(true); const stranger = await actor(false);
    const v = await ok(call(org, 'POST', `${O}/venues`, { name: `Sân Thử ${tag}`, address: '1 Đường Thử', area: 'Phú Lợi', contactPhone: '0900000000', pitches: ['Sân 1', 'Sân 2'] }), 201);
    assert.equal(v.area, 'Phú Lợi'); assert.equal(v.pitches.length, 2);
    assert.equal((await call(org, 'POST', `${O}/venues`, { name: `sân thử ${tag}`, pitches: [] })).body.code, 'DUPLICATE_NAME');
    const [p1, p2] = v.pitches.map(p => p.id);

    // Only the owning organizer may change venues.
    assert.equal((await call(stranger, 'PATCH', `${O}/venues/${v.id}`, { name: 'Chiếm sân', reason: 'thử quyền' })).status, 403);
    assert.equal((await call(stranger, 'DELETE', `${O}/venues/${v.id}`, { reason: 'thử quyền' })).status, 403);
    assert.equal((await call(org, 'PATCH', `${O}/venues/${v.id}`, { name: 'Không lý do' })).status, 422);

    const edited = await ok(call(org, 'PATCH', `${O}/venues/${v.id}`, { name: `Sân Thử Mới ${tag}`, address: '2 Đường Mới', reason: 'Đổi tên sân' }));
    assert.equal(edited.name, `Sân Thử Mới ${tag}`);
    const p3 = (await ok(call(org, 'POST', `${O}/venues/${v.id}/pitches`, { name: 'Sân 3', reason: 'Mở thêm sân' }), 201)).id;
    assert.equal((await call(org, 'POST', `${O}/venues/${v.id}/pitches`, { name: 'sân 3', reason: 'Trùng tên' })).body.code, 'DUPLICATE_NAME');
    assert.equal((await ok(call(org, 'PATCH', `${O}/pitches/${p3}`, { name: 'Sân 3 (7 người)', reason: 'Đổi tên' }))).name, 'Sân 3 (7 người)');

    // A block gives p1 history: it can no longer be deleted, only deactivated.
    await ok(call(org, 'POST', `${O}/blocks`, { kind: 'PITCH', targetId: p1, startsAt: '2031-01-01T08:00:00+07:00', endsAt: '2031-01-01T10:00:00+07:00', reason: 'Bảo trì' }), 201);
    const listed = (await ok(call(org, 'GET', `${O}/venues`))).venues.find(x => x.id === v.id);
    assert.equal(listed.contactPhone, '0900000000');
    assert.deepEqual(Object.fromEntries(listed.pitches.map(p => [p.id, p.inUse])), { [p1]: true, [p2]: false, [p3]: false });
    assert.equal((await call(org, 'DELETE', `${O}/pitches/${p1}`, { reason: 'Xóa thử' })).body.code, 'PITCH_IN_USE');
    await ok(call(org, 'DELETE', `${O}/pitches/${p2}`, { reason: 'Sân hỏng' }));
    assert.equal((await call(org, 'DELETE', `${O}/venues/${v.id}`, { reason: 'Xóa thử' })).body.code, 'VENUE_IN_USE');
    assert.equal((await ok(call(org, 'GET', `${O}/venues`))).venues.find(x => x.id === v.id).pitches.length, 2, 'failed venue delete rolled back');
    const off = await ok(call(org, 'POST', `${O}/venues/${v.id}/status`, { status: 'INACTIVE', reason: 'Ngưng cho thuê' }));
    assert.equal(off.pitches, 2);
    assert.deepEqual((await db.query('SELECT DISTINCT status FROM pitches WHERE venue_id=$1', [v.id])).rows.map(r => r.status), ['INACTIVE']);

    // An unused venue is deleted outright.
    const spare = await ok(call(org, 'POST', `${O}/venues`, { name: `Sân Phụ ${tag}`, pitches: ['A'] }), 201);
    await ok(call(org, 'DELETE', `${O}/venues/${spare.id}`, { reason: 'Khai báo nhầm' }));
    assert.equal((await db.query('SELECT 1 FROM venues WHERE id=$1', [spare.id])).rowCount, 0);

    const actions = (await db.query('SELECT action FROM audit_logs WHERE actor_id=$1', [org.user])).rows.map(r => r.action);
    for (const a of ['VENUE_CREATED', 'VENUE_UPDATED', 'PITCH_CREATED', 'PITCH_UPDATED', 'PITCH_DELETED', 'VENUE_STATUS_CHANGED', 'VENUE_DELETED']) assert.ok(actions.includes(a), a);
  } finally {
    await db.query('UPDATE role_bindings SET revoked_at=now() WHERE user_id=ANY($1::uuid[]) AND revoked_at IS NULL', [users]);
    await db.query("UPDATE users SET status='LOCKED' WHERE id=ANY($1::uuid[])", [users]);
    await app.close();
  }
});
