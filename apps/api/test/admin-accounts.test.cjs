const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { start } = require('./fixture.cjs');

test('ADMIN creates a verified account and resets credentials atomically', async () => {
  const f = await start();
  const { db, call, ok } = f;
  try {
    const admin = await f.actor(false);
    const other = await f.actor(false);
    for (const a of [admin, other]) {
      await db.query("INSERT INTO role_bindings(user_id,role,scope_type) VALUES($1,'ADMIN','SYSTEM')", [a.user]);
    }
    const email = `created-${f.tag}@example.invalid`;
    const displayName = 'Created Player';
    const create = { email: email.toUpperCase(), displayName, password: randomUUID() };
    const reset = { password: randomUUID(), reason: 'Requested by player' };
    const post = (a, data) => call(a, 'POST', 'admin/users', data);
    const change = (a, id, data = reset) => call(a, 'POST', `admin/users/${id}/password`, data);
    const login = password => call(null, 'POST', 'auth/login', { email, password });
    assert.equal((await post(f.org, create)).status, 403);
    assert.equal((await post(admin, { ...create, password: 'short' })).status, 422);
    const created = await post(admin, create);
    assert.equal(created.status, 201);
    const { id } = created.body;
    f.users.push(id);
    assert.equal(Object.keys(created.body).sort().join(), 'displayName,email,id,status');
    assert.equal(created.body.status, 'ACTIVE');
    assert.equal(created.body.email, email);
    assert.equal(created.body.displayName, displayName);
    const duplicate = await post(admin, { ...create, email, password: randomUUID() });
    assert.equal(duplicate.status, 409);
    assert.equal(duplicate.body.code, 'EMAIL_TAKEN');
    assert.equal((await change(f.org, id)).status, 403);
    assert.equal((await change(admin, id, { ...reset, password: 'short' })).status, 422);
    assert.equal((await change(admin, id, { ...reset, reason: '    a' })).status, 422);
    const self = await change(admin, admin.user.toUpperCase());
    assert.equal(self.status, 409);
    assert.equal(self.body.code, 'SELF_RESET');
    const protectedUser = await change(admin, other.user);
    assert.equal(protectedUser.status, 403);
    assert.equal(protectedUser.body.code, 'ADMIN_TARGET');
    const first = await ok(login(create.password));
    const second = await ok(login(create.password));
    await db.query("INSERT INTO auth_action_tokens(token_hash,user_id,purpose,expires_at) VALUES($1,$2,'RESET',now()+interval '5 minutes')", [randomUUID(), id]);
    const changed = await change(admin, id);
    assert.equal(changed.status, 200);
    assert.equal(Object.keys(changed.body).sort().join(), 'id,sessionsRevoked');
    assert.equal(changed.body.id, id);
    assert.equal(changed.body.sessionsRevoked, 2);
    for (const session of [first, second]) {
      assert.equal((await call({ access: session.accessToken }, 'GET', 'me')).status, 401);
      assert.equal((await call(null, 'POST', 'auth/refresh', { refreshToken: session.refreshToken })).status, 401);
    }
    assert.equal((await db.query("SELECT 1 FROM auth_action_tokens WHERE user_id=$1 AND purpose='RESET' AND used_at IS NULL", [id])).rowCount, 0);
    assert.equal((await login(create.password)).status, 401);
    assert.equal((await login(reset.password)).status, 200);
    const { rows } = await db.query('SELECT action,before_data,after_data,reason FROM audit_logs WHERE actor_id=$1 AND object_id=$2 ORDER BY action', [admin.user, id]);
    assert.equal(rows.length, 2);
    assert.ok(rows.every(row => row.before_data === null && ![create.password, reset.password, '$argon2', 'password_hash'].some(value => JSON.stringify(row).includes(value))));
    assert.equal(rows[0].action, 'ACCOUNT_CREATED_BY_ADMIN');
    assert.equal(rows[1].action, 'PASSWORD_RESET_BY_ADMIN');
    assert.equal(rows[1].reason, reset.reason);
    assert.deepEqual(rows[0].after_data, { userId: id, email, displayName });
    assert.deepEqual(rows[1].after_data, { userId: id, sessionsRevoked: 2 });
    await ok(call(admin, 'POST', `admin/users/${id}/lock`, { reason: 'Temporary suspension' }));
    await ok(change(admin, id, { ...reset, password: randomUUID() }));
    assert.equal((await db.query('SELECT status FROM users WHERE id=$1', [id])).rows[0].status, 'LOCKED');
  } finally { await f.stop(); }
});
