const { test } = require('node:test');
const assert = require('node:assert/strict');
const { start } = require('./fixture.cjs');

// FR-02 admin console: only an active system ADMIN reads accounts/roles/scopes/audit; grants and revocations show up in the account's
// roles and in the role audit (actor, target, reason); the search escapes LIKE wildcards.
test('FR-02 admin console: scoped role grant/revoke from the account search, audit trail, admin only', async () => {
  const f = await start(); const { db, call, ok } = f;
  try {
    const s = await f.season(4);
    const admin = await f.actor(false);
    await db.query("INSERT INTO role_bindings(user_id,role,scope_type) VALUES($1,'ADMIN','SYSTEM')", [admin.user]);
    const target = await f.actor(false);
    const email = (await db.query('SELECT email_normalized FROM users WHERE id=$1', [target.user])).rows[0].email_normalized;
    const organizer = f.org; // organization organizer, not an admin

    // Admin only: 401 without a session, 403 for a non-admin (even an organizer).
    assert.equal((await call(null, 'GET', 'admin/users')).status, 401);
    for (const path of ['admin/users', 'admin/scopes?type=SEASON', 'admin/audit']) assert.equal((await call(organizer, 'GET', path)).status, 403, path);

    // Search by email fragment; the season can be picked as a scope by name.
    let found = await ok(call(admin, 'GET', `admin/users?q=${encodeURIComponent(email.slice(0, 20))}`));
    let row = found.find(u => u.id === target.user);
    assert.ok(row, 'target found by email fragment'); assert.equal(row.email, email);
    assert.deepEqual(row.roles.map(r => r.role), []);
    const scopes = await ok(call(admin, 'GET', `admin/scopes?type=SEASON&q=${encodeURIComponent(f.competition.name)}`));
    assert.ok(scopes.some(x => x.id === s.id && x.name.includes(f.competition.name)), 'season listed with its competition name');
    assert.equal((await call(admin, 'GET', 'admin/scopes?type=USERS')).status, 422);
    assert.equal((await ok(call(admin, 'GET', 'admin/users?q=%25'))).length, 0, '% is matched literally, not as a wildcard');

    // Grant ORGANIZER on the season → visible with the season name; the target can manage that season now.
    const reason = 'Demo: giao BTC mùa giải';
    const granted = await ok(call(admin, 'POST', 'admin/roles', { userId: target.user, role: 'ORGANIZER', scopeType: 'SEASON', scopeId: s.id, reason }), 201);
    row = (await ok(call(admin, 'GET', `admin/users?q=${encodeURIComponent(email)}`))).find(u => u.id === target.user);
    assert.deepEqual(row.roles.map(r => [r.id, r.role, r.scopeType, r.scopeId]), [[granted.id, 'ORGANIZER', 'SEASON', s.id]]);
    assert.ok(row.roles[0].scopeName.startsWith(s.name ?? ''), 'scope name readable');
    assert.equal((await call(target, 'GET', `seasons/${s.id}/registrations`)).status, 200);
    assert.equal((await call(admin, 'POST', 'admin/roles', { userId: target.user, role: 'ORGANIZER', scopeType: 'SEASON', scopeId: s.id, reason })).status, 409, 'duplicate grant');

    let audit = await ok(call(admin, 'GET', 'admin/audit'));
    const g = audit.find(a => a.action === 'ROLE_GRANTED' && a.targetEmail === email);
    assert.ok(g); assert.equal(g.reason, reason); assert.equal(g.role, 'ORGANIZER'); assert.equal(g.scopeType, 'SEASON'); assert.equal(g.actor, 'Synthetic Match Test');

    // Revoke → role gone, permission gone at once, audit records it.
    await ok(call(admin, 'DELETE', `admin/roles/${granted.id}`, { reason: 'Demo: hết nhiệm kỳ' }));
    row = (await ok(call(admin, 'GET', `admin/users?q=${encodeURIComponent(email)}`))).find(u => u.id === target.user);
    assert.deepEqual(row.roles, []);
    assert.equal((await call(target, 'GET', `seasons/${s.id}/registrations`)).status, 403);
    audit = await ok(call(admin, 'GET', 'admin/audit'));
    const r = audit.find(a => a.action === 'ROLE_REVOKED' && a.targetEmail === email);
    assert.ok(r); assert.equal(r.reason, 'Demo: hết nhiệm kỳ'); assert.equal(r.role, 'ORGANIZER');

    // TEAM_MANAGER granted by the admin is a real team manager (listed in me/teams) until revoked.
    const T = s.teams[0];
    const tm = await ok(call(admin, 'POST', 'admin/roles', { userId: target.user, role: 'TEAM_MANAGER', scopeType: 'TEAM', scopeId: T.teamId, reason: 'Demo: giao quản lý đội' }), 201);
    assert.deepEqual((await ok(call(target, 'GET', 'me/teams'))).map(t => t.id), [T.teamId]);
    await ok(call(admin, 'DELETE', `admin/roles/${tm.id}`, { reason: 'Demo: thôi quản lý đội' }));
    assert.deepEqual(await ok(call(target, 'GET', 'me/teams')), []);

    // A revoked admin loses the console immediately.
    await db.query("UPDATE role_bindings SET revoked_at=now() WHERE user_id=$1 AND role='ADMIN'", [admin.user]);
    assert.equal((await call(admin, 'GET', 'admin/users')).status, 403);
  } finally { await f.stop(); }
});

// SRS 3.2: a system admin "hỗ trợ" every season read-only (management screens, results, audit), but writes stay with the organizer.
test('Admin read-only view of any season: reads 200, writes 403, me/seasons marks VIEW', async () => {
  const f = await start(); const { db, call, ok } = f;
  try {
    const s = await f.season(4);
    const org = (await db.query('SELECT organization_id FROM seasons WHERE id=$1', [s.id])).rows[0].organization_id;
    const admin = await f.actor(false);
    const stranger = await f.actor(false);
    await db.query("INSERT INTO role_bindings(user_id,role,scope_type) VALUES($1,'ADMIN','SYSTEM')", [admin.user]);
    const reads = [`seasons/${s.id}`, `seasons/${s.id}/preview`, `seasons/${s.id}/registrations`, `seasons/${s.id}/schedules`, `seasons/${s.id}/results`,
      `seasons/${s.id}/discipline`, `seasons/${s.id}/audit`, `seasons/${s.id}/content`, `organizations/${org}/venues`, `organizations/${org}/blocks`, `organizations/${org}/referee-teams`];
    for (const path of reads) {
      assert.equal((await call(admin, 'GET', path)).status, 200, `admin reads ${path}`);
      assert.equal((await call(stranger, 'GET', path)).status, 403, `non-admin denied ${path}`);
    }
    const mine = await ok(call(admin, 'GET', 'me/seasons'));
    const row = mine.find(x => x.id === s.id); assert.ok(row, 'admin lists every season'); assert.equal(row.access, 'VIEW');
    assert.equal((await ok(call(f.org, 'GET', 'me/seasons'))).find(x => x.id === s.id)?.access, 'MANAGE');
    // Writes are refused: admin rights do not bypass the organizer (no silent edits of rules or schedule).
    assert.equal((await call(admin, 'PATCH', `seasons/${s.id}`, { name: 'Đổi tên trái phép', expectedVersion: 1 })).status, 403);
    assert.equal((await call(admin, 'POST', `seasons/${s.id}/schedules`, { reason: 'thử' })).status, 403);
    assert.equal((await call(admin, 'POST', `seasons/${s.id}/content`, { kind: 'NEWS', title: 'x' })).status, 403);
    assert.equal((await call(admin, 'POST', `organizations/${org}/venues`, { name: 'Sân lạ' })).status, 403);
    // Revoked admin loses the view at once.
    await db.query("UPDATE role_bindings SET revoked_at=now() WHERE user_id=$1 AND role='ADMIN'", [admin.user]);
    assert.equal((await call(admin, 'GET', `seasons/${s.id}`)).status, 403);
  } finally { await f.stop(); }
});

// Admin locks an account: every session dies at once, the status is LOCKED, audit keeps actor + reason; unlock restores it. No self-lock.
test('Admin lock/unlock account: sessions revoked, audit, non-admin 403, no self-lock', async () => {
  const f = await start(); const { db, call, ok } = f;
  try {
    const admin = await f.actor(false);
    await db.query("INSERT INTO role_bindings(user_id,role,scope_type) VALUES($1,'ADMIN','SYSTEM')", [admin.user]);
    const target = await f.actor(false);
    assert.equal((await call(target, 'GET', 'me/teams')).status, 200);
    assert.equal((await call(target, 'POST', `admin/users/${admin.user}/lock`, { reason: 'Thử khóa admin' })).status, 403, 'non-admin cannot lock');
    assert.equal((await call(admin, 'POST', `admin/users/${target.user}/lock`, { reason: 'ngắn' })).status, 422, 'reason ≥ 5');
    assert.equal((await call(admin, 'POST', `admin/users/${admin.user}/lock`, { reason: 'Tự khóa mình' })).status, 409, 'no self-lock');
    assert.equal((await call(admin, 'POST', `admin/users/${target.user}/lock`, { reason: 'Vi phạm quy chế', duration: 'constructor' })).status, 422, 'unknown duration');
    assert.equal((await call(admin, 'POST', `admin/users/${target.user}/lock`, { reason: 'Vi phạm quy chế', duration: '2D' })).status, 422);
    assert.deepEqual(await ok(call(admin, 'POST', `admin/users/${target.user}/lock`, { reason: 'Vi phạm quy chế (demo)', duration: 'PERMANENT' })), { id: target.user, status: 'LOCKED', lockedUntil: null });
    assert.equal((await db.query('SELECT status FROM users WHERE id=$1', [target.user])).rows[0].status, 'LOCKED');
    assert.equal((await db.query('SELECT count(*)::int AS n FROM auth_sessions WHERE user_id=$1 AND revoked_at IS NULL', [target.user])).rows[0].n, 0, 'all sessions revoked');
    assert.equal((await call(target, 'GET', 'me/teams')).status, 401, 'old token rejected at once');
    assert.equal((await call(admin, 'POST', `admin/users/${target.user}/unlock`, { reason: 'Hết thời hạn khóa' })).status, 200);
    assert.equal((await db.query('SELECT status FROM users WHERE id=$1', [target.user])).rows[0].status, 'ACTIVE');
    assert.equal((await call(admin, 'POST', `admin/users/${target.user}/unlock`, { reason: 'Mở lần nữa' })).status, 200, 'idempotent');
    const audit = await ok(call(admin, 'GET', 'admin/audit'));
    const email = (await db.query('SELECT email_normalized FROM users WHERE id=$1', [target.user])).rows[0].email_normalized;
    const l = audit.find(a => a.action === 'ACCOUNT_LOCKED' && a.targetEmail === email); assert.ok(l); assert.equal(l.reason, 'Vi phạm quy chế (demo)');
    assert.ok(audit.find(a => a.action === 'ACCOUNT_UNLOCKED' && a.targetEmail === email));
    assert.equal((await db.query("SELECT count(*)::int AS n FROM audit_logs WHERE object_id=$1 AND action LIKE 'ACCOUNT_%'", [target.user])).rows[0].n, 2, 'idempotent unlock writes no extra audit');

    // Timed lock: 7 days → lockedUntil ≈ now+7d, shown in the list and audit; once it has passed the account reopens by itself (audited).
    const t7 = await ok(call(admin, 'POST', `admin/users/${target.user}/lock`, { reason: 'Khóa 7 ngày', duration: '7D' }));
    const days = (new Date(t7.lockedUntil) - Date.now()) / 86400000; assert.ok(days > 6.9 && days < 7.1, `7 days, got ${days}`);
    let listed = (await ok(call(admin, 'GET', `admin/users?q=${encodeURIComponent(email)}`))).find(u => u.id === target.user);
    assert.equal(listed.status, 'LOCKED'); assert.equal(new Date(listed.lockedUntil).getTime(), new Date(t7.lockedUntil).getTime());
    const a7 = (await ok(call(admin, 'GET', 'admin/audit'))).find(a => a.action === 'ACCOUNT_LOCKED' && a.reason === 'Khóa 7 ngày'); assert.equal(a7.duration, '7D');
    await db.query("UPDATE users SET locked_until=now()-interval '1 second' WHERE id=$1", [target.user]);
    listed = (await ok(call(admin, 'GET', `admin/users?q=${encodeURIComponent(email)}`))).find(u => u.id === target.user);
    assert.equal(listed.status, 'ACTIVE'); assert.equal(listed.lockedUntil, null);
    assert.ok((await ok(call(admin, 'GET', 'admin/audit'))).find(a => a.action === 'ACCOUNT_LOCK_EXPIRED' && a.targetEmail === email), 'expiry audited');

    // Expiry is also applied at login: a 1-day lock in the past no longer blocks; an active one does (same 401 as a wrong password).
    const { hashPassword } = require('../dist/auth/crypto'); const password = 'Correct-Horse-9-Battery';
    await db.query('UPDATE users SET password_hash=$2,email_verified_at=now() WHERE id=$1', [target.user, await hashPassword(password)]);
    await ok(call(admin, 'POST', `admin/users/${target.user}/lock`, { reason: 'Khóa 1 ngày', duration: '1D' }));
    { const r = await call(null, 'POST', 'auth/login', { email, password }); assert.equal(r.status, 403, 'locked: login refused'); assert.equal(r.body.code, 'ACCOUNT_LOCKED'); assert.ok(r.body.lockedUntil, 'timed lock reports its end'); }
    await db.query("UPDATE users SET locked_until=now()-interval '1 second' WHERE id=$1", [target.user]);
    assert.equal((await call(null, 'POST', 'auth/login', { email, password })).status, 200, 'expired lock: login works');
    assert.equal((await db.query('SELECT status FROM users WHERE id=$1', [target.user])).rows[0].status, 'ACTIVE');
  } finally { await f.stop(); }
});

// SRS 3.2: with few staff the admin turns on the season's "one-person approval" exception (reason + audit); the organizer may then confirm
// the report they submitted themselves, and that result is marked for good. Off by default; turning it off restores the two-person rule.
test('Single-approver exception (P21.U6: set by the season organizers): off → SELF_APPROVAL, on → confirm + marked result, audit', async () => {
  const { randomUUID } = require('node:crypto');
  const f = await start(); const { db, call, ok, org } = f;
  try {
    const admin = await f.actor(false);
    await db.query("INSERT INTO role_bindings(user_id,role,scope_type) VALUES($1,'ADMIN','SYSTEM')", [admin.user]);
    const s = await f.season(4);
    const play = async m => {
      await f.submitBoth(s, m); const H = s.byId.get(m.home).players;
      await db.query("INSERT INTO role_bindings(user_id,role,scope_type,match_id) VALUES($1,'REFEREE','MATCH',$2) ON CONFLICT DO NOTHING", [org.user, m.id]);
      const v = async () => (await ok(call(org, 'GET', `matches/${m.id}/live`))).liveVersion;
      const c = command => v().then(ver => ok(call(org, 'POST', `matches/${m.id}/commands`, { command, expectedLiveVersion: ver })));
      await c('KICK_OFF');
      await ok(call(org, 'POST', `matches/${m.id}/events`, { clientEventId: randomUUID(), type: 'GOAL', seasonPlayerId: H[8], minute: 12 }), 201);
      await c('END_FIRST_HALF'); await c('START_SECOND_HALF'); await c('END_REGULAR_TIME');
      return (await ok(call(org, 'POST', `matches/${m.id}/report`, { expectedLiveVersion: await v(), notes: 'BTC tự lập biên bản' }), 201)).reportId;
    };
    const m = await f.matchOf(s); const rep = await play(m);
    // Off (default): the organizer who submitted cannot confirm.
    assert.equal((await call(org, 'POST', `matches/${m.id}/confirm`, { reportId: rep })).body.code, 'SELF_APPROVAL');
    assert.equal((await ok(call(org, 'GET', `seasons/${s.id}/results`))).singleApprover.enabled, false);
    // P21.U6 (owner decision): only the season's organizers switch it, with a reason; the system admin (not an organizer here) is refused.
    assert.equal((await call(admin, 'POST', `seasons/${s.id}/single-approver`, { enabled: true, reason: 'BTC chỉ có một người' })).status, 403);
    assert.equal((await call(org, 'POST', `seasons/${s.id}/single-approver`, { enabled: true, reason: 'x' })).status, 422);
    const why = 'Giải phong trào, BTC chỉ có một người';
    assert.deepEqual(await ok(call(org, 'POST', `seasons/${s.id}/single-approver`, { enabled: true, reason: why })), { seasonId: s.id, enabled: true, reason: why });
    const sc = await ok(call(admin, 'GET', `admin/scopes?type=SEASON&q=${encodeURIComponent(f.competition.name)}`));
    assert.equal(sc.find(x => x.id === s.id).singleApprover, why);
    // On: the same organizer confirms; result, audit and the results list carry the marker.
    const done = await ok(call(org, 'POST', `matches/${m.id}/confirm`, { reportId: rep }));
    assert.equal(done.singleApprover, true);
    assert.equal((await db.query('SELECT single_approver FROM result_revisions WHERE id=$1', [done.resultRevisionId])).rows[0].single_approver, true);
    const pending = await ok(call(org, 'GET', `seasons/${s.id}/results`));
    assert.deepEqual(pending.singleApprover, { enabled: true, reason: why });
    assert.equal(pending.matches.find(x => x.id === m.id).singleApprover, true);
    const audit = await ok(call(admin, 'GET', 'admin/audit'));
    const on = audit.find(a => a.action === 'SINGLE_APPROVER_ENABLED' && a.seasonName === s.name); assert.ok(on); assert.equal(on.reason, why);
    assert.equal((await db.query("SELECT (after_data->>'singleApprover')::boolean AS v FROM audit_logs WHERE action='RESULT_CONFIRMED' AND object_id=$1", [m.id])).rows[0].v, true);
    // Off again: two-person rule is back for the next match; the earlier result keeps its marker.
    await ok(call(org, 'POST', `seasons/${s.id}/single-approver`, { enabled: false, reason: 'Đã có thêm người duyệt' }));
    const m2 = (await db.query("SELECT m.id,hs.resolved_team_id AS home,aws.resolved_team_id AS away FROM matches m JOIN match_slots hs ON hs.match_id=m.id AND hs.side='HOME' JOIN match_slots aws ON aws.match_id=m.id AND aws.side='AWAY' WHERE m.season_id=$1 AND m.id<>$2 AND m.status='SCHEDULED' AND hs.resolved_team_id NOT IN ($3,$4) AND aws.resolved_team_id NOT IN ($3,$4) LIMIT 1", [s.id, m.id, m.home, m.away])).rows[0];
    if (m2) { const rep2 = await play(m2); assert.equal((await call(org, 'POST', `matches/${m2.id}/confirm`, { reportId: rep2 })).body.code, 'SELF_APPROVAL'); }
    assert.equal((await db.query('SELECT single_approver FROM result_revisions WHERE id=$1', [done.resultRevisionId])).rows[0].single_approver, true);
    assert.ok(audit.length > 0);
  } finally { await f.stop(); }
});

// P21.U6: admin suspends / reopens / deletes a season; suspended → public hidden + writes 423; deleted → 404 for everyone but the admin console.
test('Admin season moderation: suspend blocks writes and hides it, reopen restores, delete hides everywhere (soft)', async () => {
  const f = await start(); const { db, call, ok, org } = f;
  try {
    const admin = await f.actor(false);
    await db.query("INSERT INTO role_bindings(user_id,role,scope_type) VALUES($1,'ADMIN','SYSTEM')", [admin.user]);
    const s = await f.season(4);
    await db.query('UPDATE seasons SET is_public=true WHERE id=$1', [s.id]);
    const slug = (await db.query('SELECT slug,name FROM seasons WHERE id=$1', [s.id])).rows[0];
    assert.equal((await call(org, 'POST', `admin/seasons/${s.id}/suspend`, { suspended: true, reason: 'Tự treo giải mình' })).status, 403);
    assert.equal((await call(admin, 'POST', `admin/seasons/${s.id}/suspend`, { suspended: true, reason: 'x' })).status, 422);
    await ok(call(admin, 'POST', `admin/seasons/${s.id}/suspend`, { suspended: true, reason: 'Khiếu nại về tổ chức' }));
    assert.equal((await call(null, 'GET', `public/seasons/${slug.slug}`)).status, 404);
    const blocked = await call(org, 'POST', `seasons/${s.id}/single-approver`, { enabled: true, reason: 'Thử khi bị treo' });
    assert.equal(blocked.status, 423); assert.equal(blocked.body.code, 'SEASON_SUSPENDED');
    assert.equal((await call(org, 'GET', `seasons/${s.id}`)).status, 200); // still readable by its organizers
    const mine = await ok(call(org, 'GET', 'me/seasons')); const row = (Array.isArray(mine) ? mine : mine.seasons ?? mine.items).find(x => x.id === s.id);
    assert.equal(row.suspended.reason, 'Khiếu nại về tổ chức');
    await ok(call(admin, 'POST', `admin/seasons/${s.id}/suspend`, { suspended: false, reason: 'Đã xác minh xong' }));
    assert.equal((await call(null, 'GET', `public/seasons/${slug.slug}`)).status, 200);
    assert.equal((await db.query('SELECT is_public FROM seasons WHERE id=$1', [s.id])).rows[0].is_public, true);
    assert.equal((await call(admin, 'POST', `admin/seasons/${s.id}/delete`, { reason: 'Giải vi phạm', confirmName: 'sai tên' })).status, 422);
    await ok(call(admin, 'POST', `admin/seasons/${s.id}/delete`, { reason: 'Giải vi phạm quy chế', confirmName: slug.name }));
    assert.equal((await call(null, 'GET', `public/seasons/${slug.slug}`)).status, 404);
    assert.equal((await call(org, 'GET', `seasons/${s.id}`)).status, 404);
    const after = await ok(call(org, 'GET', 'me/seasons')); assert.ok(!(Array.isArray(after) ? after : after.seasons ?? after.items).some(x => x.id === s.id));
    assert.equal((await db.query('SELECT count(*)::int AS n FROM seasons WHERE id=$1', [s.id])).rows[0].n, 1); // soft delete: row kept
    const audit = (await ok(call(admin, 'GET', 'admin/audit'))).map(a => a.action);
    for (const a of ['SEASON_SUSPENDED', 'SEASON_UNSUSPENDED', 'SEASON_DELETED']) assert.ok(audit.includes(a), a);
  } finally { await f.stop(); }
});

// System-wide audit for the admin: every action, filter by action / actor / time, paged; nobody else can read it.
test('Admin system audit log: filters, paging, admin only', async () => {
  const f = await start(); const { db, call, ok } = f;
  try {
    const admin = await f.actor(false);
    await db.query("INSERT INTO role_bindings(user_id,role,scope_type) VALUES($1,'ADMIN','SYSTEM')", [admin.user]);
    const target = await f.actor(false);
    const t0 = new Date(Date.now() - 1000).toISOString();
    await ok(call(admin, 'POST', `admin/users/${target.user}/lock`, { reason: 'Kiểm tra nhật ký hệ thống' }));
    assert.equal((await call(f.org, 'GET', 'admin/audit-logs')).status, 403);
    assert.equal((await call(null, 'GET', 'admin/audit-logs')).status, 401);
    const all = await ok(call(admin, 'GET', 'admin/audit-logs'));
    assert.equal(all.page, 1); assert.ok(all.items.length <= 50); assert.ok(all.actions.includes('ACCOUNT_LOCKED'));
    const name = (await db.query('SELECT display_name FROM users WHERE id=$1', [admin.user])).rows[0].display_name;
    const mine = await ok(call(admin, 'GET', `admin/audit-logs?action=ACCOUNT_LOCKED&from=${encodeURIComponent(t0)}`));
    const row = mine.items.find(x => x.objectId === target.user);
    assert.ok(row); assert.equal(row.reason, 'Kiểm tra nhật ký hệ thống'); assert.equal(row.actor, name); assert.ok(mine.items.every(x => x.action === 'ACCOUNT_LOCKED'));
    assert.equal((await ok(call(admin, 'GET', `admin/audit-logs?action=ACCOUNT_LOCKED&to=${encodeURIComponent(t0)}`))).items.some(x => x.objectId === target.user), false, 'to is exclusive of later rows');
    assert.equal((await ok(call(admin, 'GET', 'admin/audit-logs?actor=%25%25khong-ai-ten-nay'))).items.length, 0);
    for (const bad of ['action=drop;', 'from=hom-qua', 'page=0', 'page=abc']) assert.equal((await call(admin, 'GET', `admin/audit-logs?${bad}`)).status, 422, bad);
    const p2 = await ok(call(admin, 'GET', 'admin/audit-logs?page=2'));
    if (all.hasMore) assert.ok(p2.items.length > 0 && p2.items[0].id !== all.items[0].id);
  } finally { await f.stop(); }
});

// Admin account list: filter chips by role / spectator-only / locked / player profile, with counts and paging; player teams shown.
test('Admin account filters: roles, spectator-only, locked, player link, counts, paging', async () => {
  const f = await start(); const { db, call, ok } = f;
  try {
    const admin = await f.actor(false);
    await db.query("INSERT INTO role_bindings(user_id,role,scope_type) VALUES($1,'ADMIN','SYSTEM')", [admin.user]);
    const s = await f.season(4); const T = s.teams[0];
    const fan = await f.actor(false); const manager = await f.actor(false); const player = await f.actor(false);
    const tag = `Lọc ${f.tag}`;
    for (const [u, n] of [[fan, 'Fan'], [manager, 'QLĐ'], [player, 'Cầu thủ']]) await db.query('UPDATE users SET display_name=$2 WHERE id=$1', [u.user, `${tag} ${n}`]);
    await db.query("INSERT INTO role_bindings(user_id,role,scope_type,team_id) VALUES($1,'TEAM_MANAGER','TEAM',$2)", [manager.user, T.teamId]);
    const p = (await db.query("INSERT INTO players(user_id,display_name,search_name,synthetic) VALUES($1,$2,lower($2),true) RETURNING id", [player.user, `${tag} Cầu thủ`])).rows[0].id;
    await db.query('INSERT INTO team_memberships(team_id,player_id,starts_at) VALUES($1,$2,now())', [T.teamId, p]);
    const teamName = (await db.query('SELECT name FROM teams WHERE id=$1', [T.teamId])).rows[0].name;
    const list = async role => (await ok(call(admin, 'GET', `admin/users?q=${encodeURIComponent(tag)}&role=${role}`))).map(u => u.displayName).sort();
    assert.deepEqual(await list('ALL'), [`${tag} Cầu thủ`, `${tag} Fan`, `${tag} QLĐ`]);
    assert.deepEqual(await list('TEAM_MANAGER'), [`${tag} QLĐ`]);
    assert.deepEqual(await list('SPECTATOR_ONLY'), [`${tag} Cầu thủ`, `${tag} Fan`]);
    assert.deepEqual(await list('PLAYER'), [`${tag} Cầu thủ`]);
    assert.deepEqual(await list('ORGANIZER'), []);
    const pl = (await ok(call(admin, 'GET', `admin/users?q=${encodeURIComponent(tag)}&role=PLAYER`)))[0];
    assert.equal(pl.players.length, 1); assert.deepEqual(pl.players[0].teams, [teamName]);
    await ok(call(admin, 'POST', `admin/users/${fan.user}/lock`, { reason: 'Kiểm tra bộ lọc', duration: '3D' }));
    assert.deepEqual(await list('LOCKED'), [`${tag} Fan`]);
    assert.equal((await call(admin, 'GET', 'admin/users?role=HACKER')).status, 422);
    assert.equal((await call(admin, 'GET', 'admin/users?page=0')).status, 422);
    const counts = await ok(call(admin, 'GET', 'admin/users/counts'));
    for (const k of ['ALL', 'SPECTATOR_ONLY', 'ORGANIZER', 'TEAM_MANAGER', 'REFEREE', 'VENUE_OWNER', 'VENUE_STAFF', 'ADMIN', 'LOCKED', 'PLAYER']) assert.equal(typeof counts[k], 'number', k);
    assert.ok(counts.ALL >= counts.SPECTATOR_ONLY + counts.ADMIN - 1 && counts.LOCKED >= 1 && counts.PLAYER >= 1 && counts.ADMIN >= 1);
    const all = (await db.query('SELECT count(*)::int AS n FROM users')).rows[0].n; assert.equal(counts.ALL, all);
    const page1 = await ok(call(admin, 'GET', 'admin/users')); const page2 = await ok(call(admin, 'GET', 'admin/users?page=2'));
    assert.equal(page1.length, Math.min(25, all)); if (all > 25) assert.ok(page2.length > 0 && !page2.some(u => page1.some(v => v.id === u.id)));
    assert.equal((await call(f.org, 'GET', 'admin/users/counts')).status, 403);
  } finally { await f.stop(); }
});
