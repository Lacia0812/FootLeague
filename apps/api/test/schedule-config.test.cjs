const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { createApp } = require('../dist/app');
const { loadConfig } = require('../dist/config');
const { AuthStore } = require('../dist/auth/store');
const { digest, token } = require('../dist/auth/crypto');
const { id } = require('../database/seed.cjs');
const { RealtimeService } = require('../dist/realtime/realtime.service');
process.loadEnvFile('../../.env');

test('P21.S1 season calendar via API: config validation + audit, baseline/validator honour match days, slots, max per day, weekly rounds (real PostgreSQL)', async () => {
  const { app } = await createApp(loadConfig()); await app.listen(0, '127.0.0.1');
  const base = await app.getUrl(); const db = app.get(AuthStore).pool;
  const users = []; const tag = randomUUID().slice(0, 8);
  async function actor(organizer) {
    const user = (await db.query("INSERT INTO users(email_normalized,display_name,status,email_verified_at) VALUES($1,'Synthetic Draw Test','ACTIVE',now()) RETURNING id", [`draw-${randomUUID()}@example.invalid`])).rows[0].id;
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

    const s = await season(4); await lock(s);
    await ok(call(org, 'POST', `seasons/${s.id}/draws`, { seed: 9 }), 201);
    const ORG = id('org');
    const venue = await ok(call(org, 'POST', `organizations/${ORG}/venues`, { name: `Sân Lịch ${tag}`, pitches: ['Sân 1', 'Sân 2'] }), 201);
    const [p1, p2] = venue.pitches.map(p => p.id);
    const mkRef = async () => { const email = `ref-${randomUUID()}@example.invalid`; const u = (await db.query("INSERT INTO users(email_normalized,display_name,status,email_verified_at) VALUES($1,'Synthetic Referee','ACTIVE',now()) RETURNING id", [email])).rows[0].id; users.push(u); return email; };
    const crew = await ok(call(org, 'POST', `organizations/${ORG}/referee-teams`, { name: `Tổ Lịch ${tag}`, refereeEmails: [await mkRef()] }), 201);
    const crew2 = await ok(call(org, 'POST', `organizations/${ORG}/referee-teams`, { name: `Tổ Lịch 2 ${tag}`, refereeEmails: [await mkRef()] }), 201);

    // Config endpoint: default null; organizer only; validated; audited.
    assert.equal((await ok(call(org, 'GET', `seasons/${s.id}/schedule-config`))).config, null);
    const config = { weekdays: [6, 0], slots: ['19:30', '15:00', '17:15'], maxPerDay: 2, weeklyRounds: true };
    assert.equal((await call(stranger, 'PUT', `seasons/${s.id}/schedule-config`, { config, reason: 'thử quyền' })).status, 403);
    assert.equal((await call(org, 'PUT', `seasons/${s.id}/schedule-config`, { config: { ...config, weekdays: [] }, reason: 'Sai ngày' })).status, 422);
    assert.equal((await call(org, 'PUT', `seasons/${s.id}/schedule-config`, { config: { ...config, slots: ['15:00', '16:00'] }, reason: 'Ca sát nhau' })).status, 422);
    assert.equal((await call(org, 'PUT', `seasons/${s.id}/schedule-config`, { config: { ...config, slots: ['23:00'] }, reason: 'Quá nửa đêm' })).status, 422);
    assert.equal((await call(org, 'PUT', `seasons/${s.id}/schedule-config`, { config })).status, 422, 'reason is required');
    const saved = await ok(call(org, 'PUT', `seasons/${s.id}/schedule-config`, { config, reason: 'Chỉ đá cuối tuần' }));
    assert.deepEqual(saved.config, { weekdays: [0, 6], slots: ['15:00', '17:15', '19:30'], maxPerDay: 2, weeklyRounds: true });
    assert.equal((await db.query("SELECT count(*)::int AS n FROM audit_logs WHERE action='SCHEDULE_CONFIG_UPDATED' AND object_id=$1", [s.id])).rows[0].n, 1);

    // Baseline honours the calendar; the independent validator agrees.
    const v1 = await ok(call(org, 'POST', `seasons/${s.id}/schedules`, { reason: 'Lịch cuối tuần' }), 201);
    const auto = await ok(call(org, 'POST', `seasons/${s.id}/schedules/${v1.id}/auto`, { pitchIds: [p1, p2], refereeTeamIds: [crew.id, crew2.id] }));
    assert.equal(auto.assigned, 12, JSON.stringify(auto.unassigned)); assert.equal(auto.unassigned.length, 0);
    const detail = await ok(call(org, 'GET', `seasons/${s.id}/schedules/${v1.id}`));
    assert.equal(detail.valid, true, JSON.stringify(detail.violations));
    const local = m => new Date(Date.parse(m.assignment.startsAt) + 7 * 3600e3);
    const perDay = {}; const weekOfRound = {};
    for (const m of detail.matches) {
      const t = local(m); assert.ok([0, 6].includes(t.getUTCDay()), 'weekend only');
      assert.ok(['15:00', '17:15', '19:30'].includes(t.toISOString().slice(11, 16)), 'fixed slot');
      const day = t.toISOString().slice(0, 10); perDay[day] = (perDay[day] ?? 0) + 1;
      const week = Math.floor((Math.floor(t.getTime() / 86400e3) + 3) / 7); (weekOfRound[m.round] ??= new Set()).add(week);
    }
    assert.ok(Math.max(...Object.values(perDay)) <= 2, 'max 2 per day');
    const rounds = Object.keys(weekOfRound).map(Number).sort((a, b) => a - b);
    for (const r of rounds) assert.equal(weekOfRound[r].size, 1, `round ${r} in one week`);
    for (let i = 1; i < rounds.length; i++) assert.ok([...weekOfRound[rounds[i]]][0] > [...weekOfRound[rounds[i - 1]]][0], 'rounds in week order');

    // Manual edit outside the calendar is rejected with the calendar code.
    const m0 = detail.matches[0];
    const bad = await call(org, 'PUT', `seasons/${s.id}/schedules/${v1.id}/assignments/${m0.id}`, { startsAt: '2027-03-03T10:00:00+07:00', pitchId: p1, refereeTeamId: crew.id });
    assert.equal(bad.status, 422); assert.ok(JSON.stringify(bad.body).includes('OFF_DAY'));
  } finally {
    await db.query('UPDATE role_bindings SET revoked_at=now() WHERE user_id=ANY($1::uuid[]) AND revoked_at IS NULL', [users]);
    await db.query("UPDATE users SET status='LOCKED' WHERE id=ANY($1::uuid[])", [users]);
    await app.close();
  }
});
