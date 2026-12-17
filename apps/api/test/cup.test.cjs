const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { createApp } = require('../dist/app');
const { loadConfig } = require('../dist/config');
const { AuthStore } = require('../dist/auth/store');
const { digest, token } = require('../dist/auth/crypto');
const { id } = require('../database/seed.cjs');
process.loadEnvFile('../../.env');

test('P07 cup draws: groups, cross-pairing, byes, third place and clean regeneration (real PostgreSQL)', async () => {
  const { app } = await createApp(loadConfig()); await app.listen(0, '127.0.0.1');
  const base = await app.getUrl(); const db = app.get(AuthStore).pool;
  const users = []; const tag = randomUUID().slice(0, 8);
  async function actor(organizer) {
    const user = (await db.query("INSERT INTO users(email_normalized,display_name,status,email_verified_at) VALUES($1,'Synthetic Draw Test','ACTIVE',now()) RETURNING id", [`draw-${randomUUID()}@example.invalid`])).rows[0].id;
    users.push(user);
    const session = (await db.query("INSERT INTO auth_sessions(user_id,refresh_hash,device_label,expires_at) VALUES($1,$2,'TEST',now()+interval '1 day') RETURNING id", [user, digest(token())])).rows[0].id;
    const access = token(); await db.query("INSERT INTO auth_access_tokens(token_hash,session_id,expires_at) VALUES($1,$2,now()+interval '15 minutes')", [digest(access), session]);
    if (organizer) await db.query("INSERT INTO role_bindings(user_id,role,scope_type,organization_id) VALUES($1,'ORGANIZER','ORGANIZATION',$2)", [user, id('org')]);
    return { access };
  }
  const call = async (a, method, path, body) => {
    const r = await fetch(base + '/api/v1/' + path, { method, headers: { 'content-type': 'application/json', authorization: 'Bearer ' + a.access }, body: body === undefined ? undefined : JSON.stringify(body) });
    return { status: r.status, body: await r.json() };
  };
  const ok = async (p, status = 200) => { const r = await p; assert.equal(r.status, status, JSON.stringify(r.body)); return r.body; };
  try {
    const org = await actor(true);
    const competition = await ok(call(org, 'POST', 'competitions', { organizationId: id('org'), name: `Giải Bốc Thăm ${tag}` }), 201);
    // Builds a season with n approved, locked teams and a locked rule version, as the registration stage would leave it.
    async function season(n, format = 'LEAGUE', extra = {}) {
      const s = await ok(call(org, 'POST', 'seasons', { competitionId: competition.id, name: `Mùa ${format} ${n} ${tag}`, format, startAt: '2027-03-01T08:00:00+07:00', endAt: '2027-05-01T08:00:00+07:00', registrationDeadline: '2027-02-15T00:00:00+07:00', ...extra }), 201);
      await ok(call(org, 'POST', `seasons/${s.id}/rules/lock`, { reason: 'Lock for draw test' }));
      for (let i = 1; i <= n; i++) {
        const team = (await db.query('INSERT INTO teams(name,search_name) VALUES($1,$2) RETURNING id', [`Đội ${i} ${tag}`, `doi ${i} ${tag}`])).rows[0].id;
        await db.query('INSERT INTO season_teams(season_id,team_id,snapshot,locked_at) VALUES($1,$2,$3,now())', [s.id, team, JSON.stringify({ name: `Đội ${i} ${tag}` })]);
      }
      return s;
    }
    const lock = (s) => db.query("UPDATE seasons SET status='REGISTRATION_LOCKED' WHERE id=$1", [s.id]);
    const matchCount = async (s) => (await db.query('SELECT count(*)::int AS n FROM matches WHERE season_id=$1', [s.id])).rows[0].n;

    // TC-08: 8 teams, 2 groups, top 2 advance => 12 group + 3 knockout (+1 third place) matches, A1-B2 / B1-A2.
    const g = await season(8, 'GROUP_KNOCKOUT', { rules: undefined }); await lock(g);
    const pv = await ok(call(org, 'POST', `seasons/${g.id}/draws/preview`, { seed: 11 }));
    assert.equal(pv.matches, 15); assert.equal(pv.groups.length, 2); assert.ok(pv.groups.every(x => x.teams.length === 4));
    assert.deepEqual(pv.mapping.sort(), ['A1-B2', 'B1-A2']); assert.equal(await matchCount(g), 0);
    await ok(call(org, 'POST', `seasons/${g.id}/draws`, { seed: 11 }), 201);
    assert.equal(await matchCount(g), 15);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM group_members WHERE season_id=$1', [g.id])).rows[0].n, 8);
    assert.equal((await db.query("SELECT count(*)::int AS n FROM matches WHERE season_id=$1 AND group_id IS NOT NULL", [g.id])).rows[0].n, 12);
    assert.equal((await db.query("SELECT count(*)::int AS n FROM bracket_edges WHERE season_id=$1", [g.id])).rows[0].n, 6);
    assert.equal((await db.query("SELECT count(*)::int AS n FROM match_slots WHERE season_id=$1 AND source_kind='GROUP_RANK'", [g.id])).rows[0].n, 4);
    const act = await ok(call(org, 'GET', `seasons/${g.id}/draws/active`));
    assert.equal(act.groups.length, 2); assert.ok(act.fixtures.some(f => f.label === 'Final' && f.home.source));
    assert.equal((await ok(call(org, 'POST', `seasons/${g.id}/draws`, { seed: 11 }))).unchanged, true);
    await ok(call(org, 'POST', `seasons/${g.id}/draws`, { seed: 12 }), 201);
    assert.equal(await matchCount(g), 15); // no leftovers after regeneration
    assert.equal((await db.query('SELECT count(*)::int AS n FROM group_members WHERE season_id=$1', [g.id])).rows[0].n, 8);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM groups WHERE season_id=$1', [g.id])).rows[0].n, 2);

    // TC-09: 12-team knockout => 4 byes, 11 real matches (a bye is not a match).
    const k = await season(12, 'KNOCKOUT'); await lock(k);
    const kp = await ok(call(org, 'POST', `seasons/${k.id}/draws`, { seed: 3 }), 201);
    assert.equal(kp.matches, 11); assert.equal(kp.byes.length, 4); assert.equal(await matchCount(k), 11);
    assert.equal((await db.query("SELECT count(*)::int AS n FROM match_slots WHERE season_id=$1 AND source_kind='BYE'", [k.id])).rows[0].n, 0);
    const final = (await db.query("SELECT id FROM matches WHERE season_id=$1 AND label='Final'", [k.id])).rows;
    assert.equal(final.length, 1);
    // P21.K1 via API: options lists teams + bye count; excluded teams lose their bye; audit keeps the list; non-knockout refuses it.
    const opts = await ok(call(org, 'GET', `seasons/${k.id}/draws/options`));
    assert.equal(opts.format, 'KNOCKOUT'); assert.equal(opts.teams.length, 12); assert.equal(opts.byes, 4);
    const lucky = kp.byes.map(b => b.id);
    const kp2 = await ok(call(org, 'POST', `seasons/${k.id}/draws`, { seed: 3, noBye: lucky, reason: 'BTC: các đội này phải đá vòng 1' }), 201);
    assert.equal(kp2.byes.length, 4); assert.ok(kp2.byes.every(b => !lucky.includes(b.id)));
    const kAct = await ok(call(org, 'GET', `seasons/${k.id}/draws/active`));
    assert.deepEqual([...kAct.noBye].sort(), [...lucky].sort()); assert.ok(kAct.byes.every(b => b.name), 'bye teams are named');
    assert.equal((await call(org, 'POST', `seasons/${k.id}/draws/preview`, { seed: 3, noBye: opts.teams.slice(0, 9).map(t => t.id) })).body.code, 'NO_BYE_IMPOSSIBLE');
    assert.equal((await call(org, 'POST', `seasons/${g.id}/draws/preview`, { seed: 3, noBye: [lucky[0]] })).status, 422);
    // Misconfigured group counts are rejected without writing anything.
    const bad = await season(9, 'GROUP_KNOCKOUT'); await lock(bad);
    assert.equal((await call(org, 'POST', `seasons/${bad.id}/draws`, { seed: 1 })).status, 422); assert.equal(await matchCount(bad), 0);
  } finally {
    await db.query('UPDATE role_bindings SET revoked_at=now() WHERE user_id=ANY($1::uuid[]) AND revoked_at IS NULL', [users]);
    await db.query("UPDATE users SET status='LOCKED' WHERE id=ANY($1::uuid[])", [users]);
    await app.close();
  }
});

test('P21.K1 knockout: organizer-excluded teams never get a first-round bye; draw stays random and reproducible', () => {
  const { generateCup, byeCount } = require('../dist/competition/engine');
  const teams = ['t1', 't2', 't3', 't4', 't5', 't6', 't7'];
  assert.equal(byeCount(7), 1); assert.equal(byeCount(5), 3); assert.equal(byeCount(8), 0); assert.equal(byeCount(9), 7);
  const base = generateCup({ format: 'KNOCKOUT', teams, seed: 42 });
  assert.equal(base.byes.length, 1);
  const lucky = base.byes[0].team;
  const plan = generateCup({ format: 'KNOCKOUT', teams, seed: 42, noBye: [lucky] });
  assert.equal(plan.byes.length, 1); assert.notEqual(plan.byes[0].team, lucky);
  assert.deepEqual(generateCup({ format: 'KNOCKOUT', teams, seed: 42, noBye: [lucky] }).checksum, plan.checksum, 'same seed + list → same draw');
  const r1 = plan.matches.filter(m => m.round === 1);
  assert.ok(r1.some(m => m.home.team === lucky || m.away.team === lucky), 'excluded team plays round 1');
  // Every team except the bye team appears exactly once in round 1.
  const inR1 = r1.flatMap(m => [m.home.team, m.away.team]).sort();
  assert.deepEqual(inR1, teams.filter(t => t !== plan.byes[0].team).sort());
  // 5 teams → 3 byes; excluding 3 teams leaves only 2 eligible → refused, never "fixed" silently.
  assert.throws(() => generateCup({ format: 'KNOCKOUT', teams: teams.slice(0, 5), seed: 1, noBye: ['t1', 't2', 't3'] }), e => e.code === 'NO_BYE_IMPOSSIBLE');
  const ok3 = generateCup({ format: 'KNOCKOUT', teams: teams.slice(0, 5), seed: 1, noBye: ['t1', 't2'] });
  assert.deepEqual(ok3.byes.map(b => b.team).sort(), ['t3', 't4', 't5']);
});
