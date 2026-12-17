const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { createApp } = require('../dist/app');
const { loadConfig } = require('../dist/config');
const { AuthStore } = require('../dist/auth/store');
const { digest, token } = require('../dist/auth/crypto');
const { id } = require('../database/seed.cjs');
process.loadEnvFile('../../.env');

test('P06 draws: preview is side-effect free, generation persists seed and drafts once, regeneration never duplicates (real PostgreSQL)', async () => {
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
    const org = await actor(true); const stranger = await actor(false);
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

    const s8 = await season(8);
    assert.equal((await call(stranger, 'POST', `seasons/${s8.id}/draws/preview`, {})).status, 403);
    assert.equal((await call(org, 'POST', `seasons/${s8.id}/draws/preview`, {})).body.code, 'ROSTERS_NOT_LOCKED'); // still DRAFT
    await lock(s8);

    // TC-06 through the API: 56 matches, 14 rounds, 7 home + 7 away each, nothing written by preview.
    const preview = await ok(call(org, 'POST', `seasons/${s8.id}/draws/preview`, { seed: 20270301 }));
    assert.equal(preview.matches, 56); assert.equal(preview.rounds, 14); assert.equal(preview.perTeam.length, 8);
    assert.ok(preview.perTeam.every(t => t.home === 7 && t.away === 7 && t.rests === 0));
    assert.equal(await matchCount(s8), 0);
    assert.equal((await ok(call(org, 'POST', `seasons/${s8.id}/draws/preview`, { seed: 20270301 }))).checksum, preview.checksum);
    assert.equal((await call(org, 'POST', `seasons/${s8.id}/draws/preview`, { seed: -5 })).status, 422);
    assert.equal((await call(org, 'POST', `seasons/${s8.id}/draws/preview`, { seed: 1, seeding: [randomUUID()] })).status, 422);
    assert.equal((await call(org, 'POST', `seasons/${s8.id}/draws/preview`, { seed: 1, extra: 'x' })).status, 400);

    // Generate persists the seed and drafts; the pair/slot structure is intact.
    assert.equal((await call(stranger, 'POST', `seasons/${s8.id}/draws`, { seed: 20270301 })).status, 403);
    const gen = await ok(call(org, 'POST', `seasons/${s8.id}/draws`, { seed: 20270301, reason: 'Initial draw' }), 201);
    assert.equal(gen.unchanged, false); assert.equal(gen.checksum, preview.checksum);
    assert.equal(await matchCount(s8), 56);
    const pairs = (await db.query(`SELECT h.resolved_team_id AS h,a.resolved_team_id AS a,m.status FROM matches m JOIN match_slots h ON h.match_id=m.id AND h.side='HOME' JOIN match_slots a ON a.match_id=m.id AND a.side='AWAY' WHERE m.season_id=$1`, [s8.id])).rows;
    assert.equal(new Set(pairs.map(p => `${p.h}>${p.a}`)).size, 56); assert.ok(pairs.every(p => p.h !== p.a && p.status === 'DRAFT'));
    assert.equal((await db.query('SELECT seed::text FROM competition_draws WHERE id=$1', [gen.drawId])).rows[0].seed, '20270301');
    const active = await ok(call(org, 'GET', `seasons/${s8.id}/draws/active`));
    assert.equal(active.matches, 56); assert.equal(active.fixtures[0].round, 1);

    // Regenerating with the same input is a no-op; a new seed replaces the drafts without leaving duplicates.
    const again = await ok(call(org, 'POST', `seasons/${s8.id}/draws`, { seed: 20270301 }), 200);
    assert.equal(again.unchanged, true); assert.equal(await matchCount(s8), 56);
    const regen = await ok(call(org, 'POST', `seasons/${s8.id}/draws`, { seed: 99, reason: 'Redraw before publication' }), 201);
    assert.notEqual(regen.checksum, gen.checksum); assert.equal(await matchCount(s8), 56);
    assert.deepEqual((await db.query('SELECT status,count(*)::int AS n FROM competition_draws WHERE season_id=$1 GROUP BY status ORDER BY status', [s8.id])).rows, [{ status: 'ACTIVE', n: 1 }, { status: 'SUPERSEDED', n: 1 }]);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM matches WHERE season_id=$1 AND draw_id=$2', [s8.id, gen.drawId])).rows[0].n, 0);

    // A draw with matches already scheduled/played is protected.
    const first = (await db.query('SELECT id FROM matches WHERE season_id=$1 LIMIT 1', [s8.id])).rows[0].id;
    await db.query("UPDATE matches SET status='SCHEDULED' WHERE id=$1", [first]);
    assert.equal((await call(org, 'POST', `seasons/${s8.id}/draws`, { seed: 5 })).body.code, 'FIXTURES_IN_USE');
    assert.equal(await matchCount(s8), 56);
    await db.query("UPDATE matches SET status='DRAFT' WHERE id=$1", [first]);

    // Explicit seeding order is honoured and reproducible.
    const ids = (await db.query('SELECT id FROM season_teams WHERE season_id=$1 ORDER BY id', [s8.id])).rows.map(r => r.id);
    const seeded = await ok(call(org, 'POST', `seasons/${s8.id}/draws/preview`, { seed: 1, seeding: [...ids].reverse() }));
    assert.equal(seeded.perTeam[0].id, ids[ids.length - 1]);

    // TC-07 through the API: 9 teams => 72 matches, 18 rounds, each team rests twice (once per leg), no fake opponent.
    const s9 = await season(9); await lock(s9);
    const p9 = await ok(call(org, 'POST', `seasons/${s9.id}/draws`, { seed: 7 }), 201);
    assert.equal(p9.matches, 72); assert.equal(p9.rounds, 18); assert.ok(p9.perTeam.every(t => t.home === 8 && t.away === 8 && t.rests === 2));
    assert.equal(await matchCount(s9), 72);
    assert.ok(p9.rounds_detail.every(r => r.matches.length === 4 && r.rest.length === 1));

    // Guard rails: team count outside the locked rules, unsupported format.
    const s3 = await season(3); await lock(s3);
    assert.equal((await call(org, 'POST', `seasons/${s3.id}/draws`, { seed: 1 })).body.code, 'TEAM_COUNT_OUT_OF_RANGE');
    assert.equal(await matchCount(s3), 0);

    const audit = (await db.query('SELECT action FROM audit_logs WHERE object_id=$1 ORDER BY occurred_at', [s8.id])).rows.map(r => r.action);
    assert.ok(audit.includes('DRAW_GENERATED') && audit.includes('DRAW_REGENERATED'));
  } finally {
    await db.query('UPDATE role_bindings SET revoked_at=now() WHERE user_id=ANY($1::uuid[]) AND revoked_at IS NULL', [users]);
    await db.query("UPDATE users SET status='LOCKED' WHERE id=ANY($1::uuid[])", [users]);
    await app.close();
  }
});
