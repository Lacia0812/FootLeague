const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { createApp } = require('../dist/app');
const { loadConfig } = require('../dist/config');
const { AuthStore } = require('../dist/auth/store');
const { digest, token } = require('../dist/auth/crypto');
const { id } = require('../database/seed.cjs');
process.loadEnvFile('../../.env');

test('P09 lineups: eligibility, suspension recheck, versions, late exception and lock (real PostgreSQL)', async () => {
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
    const org = await actor(true); const stranger = await actor(false); const manager = await actor(false); const rival = await actor(false);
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
    await ok(call(org, 'POST', `seasons/${s.id}/draws`, { seed: 4 }), 201);
    const stIds = (await db.query('SELECT id,team_id FROM season_teams WHERE season_id=$1 ORDER BY id', [s.id])).rows;
    const match = (await db.query(`SELECT m.id,h.resolved_team_id AS home,a.resolved_team_id AS away FROM matches m JOIN match_slots h ON h.match_id=m.id AND h.side='HOME' JOIN match_slots a ON a.match_id=m.id AND a.side='AWAY' WHERE m.season_id=$1 ORDER BY m.round_no,m.id LIMIT 1`, [s.id])).rows[0];
    const match2 = (await db.query(`SELECT m.id FROM matches m JOIN match_slots h ON h.match_id=m.id AND h.side='HOME' WHERE m.season_id=$1 AND m.id<>$2 AND h.resolved_team_id=$3 LIMIT 1`, [s.id, match.id, match.home])).rows[0];
    const teamOf = id => stIds.find(x => x.id === id).team_id;
    const squad = async (stId, n) => { const out = []; for (let i = 1; i <= n; i++) {
      const p = (await db.query("INSERT INTO players(display_name,search_name) VALUES($1,$2) RETURNING id", [`Cầu thủ ${i} ${tag}`, `cau thu ${i} ${tag}`])).rows[0].id;
      out.push((await db.query('INSERT INTO season_players(season_id,season_team_id,player_id,shirt_no,snapshot) VALUES($1,$2,$3,$4,$5) RETURNING id', [s.id, stId, p, i, JSON.stringify({ name: `Cầu thủ ${i} ${tag}` })])).rows[0].id); } return out; };
    const home = await squad(match.home, 14); const away = await squad(match.away, 14);
    await db.query("INSERT INTO role_bindings(user_id,role,scope_type,team_id) VALUES($1,'TEAM_MANAGER','TEAM',$2)", [(await db.query('SELECT user_id FROM auth_sessions WHERE id=(SELECT session_id FROM auth_access_tokens WHERE token_hash=$1)', [require('../dist/auth/crypto').digest(manager.access)])).rows[0].user_id, teamOf(match.home)]);
    const L = (ids, extra = {}) => ({ starters: ids.slice(0, 11).map((p, i) => ({ seasonPlayerId: p, position: i === 0 ? 'GK' : 'P' + i })), substitutes: ids.slice(11), captainId: ids[1], goalkeeperId: ids[0], formation: '4-4-2', ...extra });
    const url = (m, t, tail = '') => `matches/${m}/lineups/${t}${tail}`;

    // Access: strangers and rival managers cannot read or write; the team manager sees the roster with facts.
    assert.equal((await call(stranger, 'GET', url(match.id, match.home))).status, 403);
    assert.equal((await call(rival, 'PUT', url(match.id, match.home), L(home, { expectedVersion: 0, submit: true }))).status, 403);
    const view = await ok(call(manager, 'GET', url(match.id, match.home)));
    assert.equal(view.roster.length, 14); assert.equal(view.lineup, null); assert.equal(view.version, 0);
    assert.equal((await call(manager, 'GET', url(match.id, match.away))).status, 403); // not their team

    // Submission rules: too few starters, unknown player, then a draft, stale version and a valid submission.
    const few = await call(manager, 'PUT', url(match.id, match.home), { starters: home.slice(0, 6).map(p => ({ seasonPlayerId: p })), substitutes: [], captainId: home[1], goalkeeperId: home[0], expectedVersion: 0, submit: true });
    assert.equal(few.status, 422); assert.ok(few.body.fieldErrors.issues.some(x => x.startsWith('STARTERS_TOO_FEW')));
    assert.ok((await call(manager, 'PUT', url(match.id, match.home), L(away, { expectedVersion: 0, submit: true }))).body.fieldErrors.issues.some(x => x.startsWith('PLAYER_NOT_IN_TEAM')));
    const draft = await ok(call(manager, 'PUT', url(match.id, match.home), { starters: home.slice(0, 5).map(p => ({ seasonPlayerId: p })), expectedVersion: 0 })); assert.equal(draft.versionNo, 1); assert.equal(draft.submitted, false);
    assert.equal((await call(manager, 'PUT', url(match.id, match.home), L(home, { expectedVersion: 0, submit: true }))).body.code, 'STALE_LINEUP');
    const sub1 = await ok(call(manager, 'PUT', url(match.id, match.home), L(home, { expectedVersion: 1, submit: true }))); assert.equal(sub1.versionNo, 2); assert.equal(sub1.submitted, true);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM lineup_revisions WHERE match_id=$1 AND season_team_id=$2', [match.id, match.home])).rows[0].n, 2); // history kept

    // TC-13: withdrawn player and suspension are rejected; a ban issued AFTER submission is caught by recheck and by the lock.
    await db.query("UPDATE season_players SET eligibility_status='WITHDRAWN' WHERE id=$1", [home[5]]);
    assert.ok((await call(manager, 'PUT', url(match.id, match.home), L(home, { expectedVersion: 2, submit: true }))).body.fieldErrors.issues.some(x => x.startsWith('PLAYER_NOT_APPROVED')));
    await db.query("UPDATE season_players SET eligibility_status='APPROVED' WHERE id=$1", [home[5]]);
    const ban = (await db.query("INSERT INTO discipline_decisions(season_id,season_player_id,reason,status,games) VALUES($1,$2,'Thẻ đỏ trận trước','APPROVED',1) RETURNING id", [s.id, home[3]])).rows[0].id;
    const re = await ok(call(manager, 'POST', url(match.id, match.home, '/recheck'), {})); assert.equal(re.ready, false); assert.ok(re.issues.some(x => x.code === 'PLAYER_SUSPENDED' && x.playerId === home[3]));
    assert.ok((await call(manager, 'PUT', url(match.id, match.home), L(home, { expectedVersion: 2, submit: true }))).body.fieldErrors.issues.some(x => x.startsWith('PLAYER_SUSPENDED')));
    // BR-05: a pending (proposed) decision only warns on submission but blocks at the strict recheck.
    await db.query("UPDATE discipline_decisions SET status='PROPOSED' WHERE id=$1", [ban]);
    const swapped = [...home.slice(0, 3), home[11], ...home.slice(4, 11), home[3], home[12], home[13]];
    assert.equal((await ok(call(manager, 'PUT', url(match.id, match.home), L(swapped, { expectedVersion: 2, submit: true })))).issues.some(x => x.code === 'DISCIPLINE_PENDING'), true); // saved with a warning, not blocked
    await db.query("UPDATE discipline_decisions SET status='REVOKED' WHERE id=$1", [ban]);

    // Lock needs both lineups; missing one refuses everything.
    assert.equal((await call(stranger, 'POST', `matches/${match.id}/lineups/lock`, {})).status, 403);
    const notReady = await call(org, 'POST', `matches/${match.id}/lineups/lock`, {});
    assert.equal(notReady.status, 422); assert.equal(notReady.body.code, 'LINEUP_NOT_READY'); assert.ok(notReady.body.fieldErrors[match.away].includes('MISSING_LINEUP'));
    await ok(call(org, 'PUT', url(match.id, match.away), L(away, { expectedVersion: 0, submit: true })));
    await db.query("UPDATE season_players SET eligibility_status='SUSPENDED' WHERE id=$1", [home[7]]); // new problem after submission
    assert.equal((await call(org, 'POST', `matches/${match.id}/lineups/lock`, {})).status, 422);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM lineup_revisions WHERE match_id=$1 AND locked_at IS NOT NULL', [match.id])).rows[0].n, 0); // all-or-nothing
    await db.query("UPDATE season_players SET eligibility_status='APPROVED' WHERE id=$1", [home[7]]);
    const latest = await ok(call(manager, 'GET', url(match.id, match.home)));
    await ok(call(org, 'POST', `matches/${match.id}/lineups/lock`, {}));
    assert.equal((await db.query('SELECT count(*)::int AS n FROM lineup_revisions WHERE match_id=$1 AND locked_at IS NOT NULL', [match.id])).rows[0].n, 2);
    assert.equal((await call(manager, 'PUT', url(match.id, match.home), L(home, { expectedVersion: latest.version, submit: true }))).body.code, 'LINEUP_LOCKED');
    await assert.rejects(db.query('UPDATE lineup_entries SET captain=false WHERE lineup_revision_id=(SELECT id FROM lineup_revisions WHERE match_id=$1 AND season_team_id=$2 AND locked_at IS NOT NULL)', [match.id, match.home]), /LINEUP_LOCKED/);

    // Deadline: with a published kick-off in 30 minutes only the organizer may submit, and only with a reason (audited).
    const venue = (await db.query("INSERT INTO venues(organization_id,name) VALUES($1,'Sân thử') RETURNING id", [id('org')])).rows[0].id;
    const pitch = (await db.query("INSERT INTO pitches(venue_id,name) VALUES($1,'P') RETURNING id", [venue])).rows[0].id;
    const crew = (await db.query("INSERT INTO referee_teams(organization_id,name) VALUES($1,'T') RETURNING id", [id('org')])).rows[0].id;
    const ver = (await db.query("INSERT INTO schedule_versions(season_id,version_no,input_hash) VALUES($1,1,'x') RETURNING id", [s.id])).rows[0].id;
    await db.query("INSERT INTO schedule_assignments(schedule_version_id,season_id,match_id,starts_at,ends_at,pitch_id,referee_team_id) VALUES($1,$2,$3,now()+interval '30 minutes',now()+interval '135 minutes',$4,$5)", [ver, s.id, match2.id, pitch, crew]);
    await db.query("UPDATE schedule_versions SET status='PUBLISHED',published_at=now() WHERE id=$1", [ver]);
    await db.query('UPDATE seasons SET published_schedule_id=$2 WHERE id=$1', [s.id, ver]);
    assert.equal((await call(manager, 'PUT', url(match2.id, match.home), L(home, { expectedVersion: 0, submit: true }))).body.code, 'LINEUP_DEADLINE_PASSED');
    assert.equal((await call(org, 'PUT', url(match2.id, match.home), L(home, { expectedVersion: 0, submit: true }))).status, 422);
    const late = await ok(call(org, 'PUT', url(match2.id, match.home), L(home, { expectedVersion: 0, submit: true, exceptionReason: 'Đội báo muộn do kẹt xe' }))); assert.equal(late.late, true);
    assert.equal((await db.query("SELECT count(*)::int AS n FROM audit_logs WHERE object_id=$1 AND action='LINEUP_SUBMITTED_LATE'", [match2.id])).rows[0].n, 1);
  } finally {
    await db.query('UPDATE role_bindings SET revoked_at=now() WHERE user_id=ANY($1::uuid[]) AND revoked_at IS NULL', [users]);
    await db.query("UPDATE users SET status='LOCKED' WHERE id=ANY($1::uuid[])", [users]);
    await app.close();
  }
});
