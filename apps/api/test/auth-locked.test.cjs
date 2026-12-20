const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { start } = require('./fixture.cjs');

test('a locked account is told it is locked only after the right password', async () => {
  const f = await start();
  const { db, call } = f;
  try {
    const admin = await f.actor(false);
    await db.query("INSERT INTO role_bindings(user_id,role,scope_type) VALUES($1,'ADMIN','SYSTEM')", [admin.user]);
    const email = `locked-${f.tag}@example.invalid`; const password = randomUUID();
    const created = await call(admin, 'POST', 'admin/users', { email, displayName: 'Locked Player', password });
    assert.equal(created.status, 201); f.users.push(created.body.id);
    const login = p => call(null, 'POST', 'auth/login', { email, password: p });
    assert.equal((await login(password)).status, 200);
    assert.equal((await call(admin, 'POST', `admin/users/${created.body.id}/lock`, { reason: 'Vi phạm quy định', duration: '7D' })).status, 200);
    const timed = await login(password);
    assert.equal(timed.status, 403); assert.equal(timed.body.code, 'ACCOUNT_LOCKED'); assert.ok(timed.body.lockedUntil);
    const wrong = await login('wrong-' + password);
    assert.equal(wrong.status, 401); assert.equal(wrong.body.code, 'UNAUTHENTICATED'); assert.equal(wrong.body.lockedUntil, undefined);
    await call(admin, 'POST', `admin/users/${created.body.id}/unlock`, { reason: 'Mở lại để thử khóa vĩnh viễn' });
    await call(admin, 'POST', `admin/users/${created.body.id}/lock`, { reason: 'Vi phạm nghiêm trọng', duration: 'PERMANENT' });
    const forever = await login(password);
    assert.equal(forever.status, 403); assert.equal(forever.body.lockedUntil, null);
  } finally { await f.stop(); }
});
