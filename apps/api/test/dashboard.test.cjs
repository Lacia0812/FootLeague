const { test } = require('node:test');
const assert = require('node:assert/strict');
const { start } = require('./fixture.cjs');

// FR-34: role dashboard. Items to review, assigned teams and follows are computed by the server from the bindings that are active now,
// scoped like every other organizer query (another season's organizer sees none of these numbers), and disappear when the role is revoked.
test('FR-34 dashboard numbers follow current scoped permissions', async () => {
  const f = await start(); const { db, call, ok } = f;
  try {
    const s = await f.season(4); const other = await f.season(4);
    const T = s.teams[0];
    // One submitted registration and one submitted match report in season s; nothing pending in season other.
    const mgr = await f.actor(false);
    await db.query("INSERT INTO role_bindings(user_id,role,scope_type,team_id) VALUES($1,'TEAM_MANAGER','TEAM',$2)", [mgr.user, T.teamId]);
    const extraTeam = (await db.query("INSERT INTO teams(name,search_name) VALUES($1,$1) RETURNING id", [`Đội đăng ký ${f.tag}`])).rows[0].id;
    await db.query("INSERT INTO registrations(season_id,team_id,submitted_by,status) VALUES($1,$2,$3,'SUBMITTED')", [s.id, extraTeam, mgr.user]);
    const m = await f.matchOf(s); await db.query("UPDATE matches SET status='SUBMITTED' WHERE id=$1", [m.id]);

    const seasonOrg = await f.actor(false);
    const binding = (await db.query("INSERT INTO role_bindings(user_id,role,scope_type,season_id) VALUES($1,'ORGANIZER','SEASON',$2) RETURNING id", [seasonOrg.user, s.id])).rows[0].id;
    const otherOrg = await f.actor(false);
    await db.query("INSERT INTO role_bindings(user_id,role,scope_type,season_id) VALUES($1,'ORGANIZER','SEASON',$2)", [otherOrg.user, other.id]);
    const fan = await f.actor(false);

    const d1 = await ok(call(seasonOrg, 'GET', 'me/dashboard'));
    assert.deepEqual(d1.review, { seasons: 1, registrations: 1, reports: 1 });
    assert.deepEqual(d1.teams, []);
    const d2 = await ok(call(otherOrg, 'GET', 'me/dashboard'));
    assert.deepEqual(d2.review, { seasons: 1, registrations: 0, reports: 0 }, 'scope isolation: another season organizer sees no pending items of s');

    const dm = await ok(call(mgr, 'GET', 'me/dashboard'));
    assert.equal(dm.review, null, 'no organizer role: no review block');
    assert.deepEqual(dm.teams.map(t => t.id), [T.teamId]);

    const df = await ok(call(fan, 'GET', 'me/dashboard'));
    assert.equal(df.review, null); assert.deepEqual(df.teams, []); assert.deepEqual(df.followed, []);
    await db.query('UPDATE seasons SET is_public=true WHERE id=$1', [s.id]); // only public competitions can be followed
    await ok(call(fan, 'PUT', 'me/follows', { competitionId: f.competition.id }), 201);
    const df2 = await ok(call(fan, 'GET', 'me/dashboard'));
    assert.equal(df2.followed.length, 1); assert.equal(df2.followed[0].competition, f.competition.name);

    // Revoking the role takes effect on the next load; the organizer endpoint is refused as well.
    await db.query('UPDATE role_bindings SET revoked_at=now() WHERE id=$1', [binding]);
    const d3 = await ok(call(seasonOrg, 'GET', 'me/dashboard'));
    assert.equal(d3.review, null);
    assert.equal(d3.roles.some(r => r.role === 'ORGANIZER'), false);
    assert.equal((await call(seasonOrg, 'GET', `seasons/${s.id}/registrations`)).status, 403);
    assert.equal((await call(null, 'GET', 'me/dashboard')).status, 401);
  } finally { await f.stop(); }
});
