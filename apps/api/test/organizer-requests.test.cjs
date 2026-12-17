const { test } = require('node:test');
const assert = require('node:assert/strict');
const { start } = require('./fixture.cjs');

// P21.U10: a user asks to become an organizer; only a system admin decides. Approval creates the organization + an ORGANIZER binding on it in one
// transaction (the new organizer can then create a competition); rejection grants nothing; a second decision or a stale version is a 409.
test('P21.U10 organizer requests: RBAC, one pending per user, approve/reject transaction, version conflict', async () => {
  const f = await start(); const { db, call, ok, tag } = f;
  try {
    const admin = await f.actor(false);
    await db.query("INSERT INTO role_bindings(user_id,role,scope_type) VALUES($1,'ADMIN','SYSTEM')", [admin.user]);
    const alice = await f.actor(false); const bob = await f.actor(false);
    const orgName = `Câu lạc bộ Phường Thử ${tag}`;

    assert.equal((await call(null, 'POST', 'me/organizer-requests', { orgName, reason: 'Muốn tổ chức giải phường' })).status, 401);
    assert.equal((await call(alice, 'POST', 'me/organizer-requests', { orgName, reason: 'ngắn' })).status, 422, 'reason too short');
    assert.equal((await call(alice, 'POST', 'me/organizer-requests', { orgName: '!!!', reason: 'Muốn tổ chức giải phường' })).status, 422, 'no letters');
    assert.equal((await call(admin, 'POST', 'me/organizer-requests', { orgName, reason: 'Muốn tổ chức giải phường' })).status, 409, 'admin need not ask');

    const req = await ok(call(alice, 'POST', 'me/organizer-requests', { orgName, reason: 'Muốn tổ chức giải phường hằng năm' }), 201);
    assert.equal(req.status, 'PENDING'); assert.equal(req.version, 1); assert.match(req.orgSlug, /^cau-lac-bo-phuong-thu-/);
    assert.equal((await call(alice, 'POST', 'me/organizer-requests', { orgName: `${orgName} 2`, reason: 'Yêu cầu thứ hai trùng' })).status, 409, 'one pending per user');
    assert.deepEqual((await ok(call(alice, 'GET', 'me/organizer-requests'))).map(r => r.id), [req.id]);
    assert.deepEqual(await ok(call(bob, 'GET', 'me/organizer-requests')), [], 'requests are private to their author');

    // Only an admin lists or decides; organizer of another org and the requester are refused.
    for (const a of [alice, bob, f.org]) {
      assert.equal((await call(a, 'GET', 'admin/organizer-requests')).status, 403);
      assert.equal((await call(a, 'POST', `admin/organizer-requests/${req.id}/approve`, { expectedVersion: 1 })).status, 403);
      assert.equal((await call(a, 'POST', `admin/organizer-requests/${req.id}/reject`, { expectedVersion: 1, reason: 'Không đủ điều kiện' })).status, 403);
    }
    const pending = await ok(call(admin, 'GET', 'admin/organizer-requests'));
    const row = pending.find(r => r.id === req.id); assert.ok(row); assert.equal(row.userId, alice.user); assert.equal(row.status, 'PENDING');
    assert.equal((await call(admin, 'GET', 'admin/organizer-requests?status=NOPE')).status, 422);

    // Stale version → 409, nothing created.
    assert.equal((await call(admin, 'POST', `admin/organizer-requests/${req.id}/approve`, { expectedVersion: 7 })).status, 409);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM role_bindings WHERE user_id=$1 AND revoked_at IS NULL', [alice.user])).rows[0].n, 0);

    // Before approval Alice cannot create a competition anywhere.
    assert.equal((await call(alice, 'POST', 'competitions', { organizationId: f.id('org'), name: `Giải Alice ${tag}` })).status, 403);

    const approved = await ok(call(admin, 'POST', `admin/organizer-requests/${req.id}/approve`, { expectedVersion: 1 }));
    assert.equal(approved.status, 'APPROVED'); assert.equal(approved.version, 2); assert.ok(approved.organizationId);
    const org = (await db.query('SELECT name FROM organizations WHERE id=$1', [approved.organizationId])).rows[0];
    assert.equal(org.name, orgName);
    const roles = (await ok(call(alice, 'GET', 'me'))).roles;
    assert.deepEqual(roles.map(r => [r.role, r.scope_type, r.organization_id]), [['ORGANIZER', 'ORGANIZATION', approved.organizationId]]);
    const comp = await ok(call(alice, 'POST', 'competitions', { organizationId: approved.organizationId, name: `Giải Alice ${tag}` }), 201);
    assert.ok(comp.id, 'the new organizer creates a competition in the new organization');
    assert.equal((await call(alice, 'POST', 'competitions', { organizationId: f.id('org'), name: `Giải Alice khác ${tag}` })).status, 403, 'scope is only the new organization');

    // A second decision on the same request → 409 (both approve again and reject).
    assert.equal((await call(admin, 'POST', `admin/organizer-requests/${req.id}/approve`, { expectedVersion: 2 })).status, 409);
    assert.equal((await call(admin, 'POST', `admin/organizer-requests/${req.id}/reject`, { expectedVersion: 2, reason: 'Đổi ý sau khi duyệt' })).status, 409);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM organizations WHERE name=$1', [orgName])).rows[0].n, 1);

    // Audit + notification for the requester.
    const audit = (await db.query("SELECT action,actor_id FROM audit_logs WHERE object_id=$1 ORDER BY occurred_at", [req.id])).rows.map(a => a.action);
    assert.deepEqual(audit, ['ORGANIZER_REQUESTED', 'ORGANIZER_REQUEST_APPROVED']);
    const note = (await db.query("SELECT event_type FROM notifications WHERE user_id=$1 AND target_id=$2", [alice.user, req.id])).rows;
    assert.deepEqual(note.map(n => n.event_type), ['ORGANIZER_REQUEST_APPROVED']);

    // Same organization name (accents/case ignored) → 409 for another user.
    assert.equal((await call(bob, 'POST', 'me/organizer-requests', { orgName: orgName.toUpperCase().normalize('NFD').replace(/[̀-ͯ]/g, ''), reason: 'Tôi cũng muốn tên này' })).status, 409);

    // Rejection: reason required (≥5), grants nothing, then Bob may ask again; cancel works only while pending.
    const b1 = await ok(call(bob, 'POST', 'me/organizer-requests', { orgName: `Đội Bob ${tag}`, reason: 'Tổ chức giải công ty' }), 201);
    assert.equal((await call(admin, 'POST', `admin/organizer-requests/${b1.id}/reject`, { expectedVersion: 1, reason: 'x' })).status, 422);
    const rejected = await ok(call(admin, 'POST', `admin/organizer-requests/${b1.id}/reject`, { expectedVersion: 1, reason: 'Thiếu thông tin tổ chức' }));
    assert.equal(rejected.status, 'REJECTED'); assert.equal(rejected.decisionReason, 'Thiếu thông tin tổ chức'); assert.equal(rejected.organizationId, null);
    assert.deepEqual((await ok(call(bob, 'GET', 'me'))).roles, []);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM organizations WHERE name=$1', [`Đội Bob ${tag}`])).rows[0].n, 0);
    assert.equal((await call(bob, 'POST', `me/organizer-requests/${b1.id}/cancel`)).status, 409, 'decided request cannot be cancelled');
    const b2 = await ok(call(bob, 'POST', 'me/organizer-requests', { orgName: `Đội Bob ${tag}`, reason: 'Bổ sung thông tin tổ chức' }), 201);
    assert.equal((await call(alice, 'POST', `me/organizer-requests/${b2.id}/cancel`)).status, 404, 'only the author cancels');
    assert.equal((await ok(call(bob, 'POST', `me/organizer-requests/${b2.id}/cancel`))).status, 'CANCELLED');
    assert.equal((await ok(call(bob, 'POST', `me/organizer-requests/${b2.id}/cancel`))).status, 'CANCELLED', 'cancel is idempotent');
    assert.equal((await call(admin, 'POST', `admin/organizer-requests/${b2.id}/approve`, { expectedVersion: 2 })).status, 409, 'cancelled cannot be approved');
  } finally { await f.stop(); }
});
