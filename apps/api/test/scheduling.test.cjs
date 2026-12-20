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

test('P08 scheduling: resources, manual/baseline assignment, validation, publication, races, postponement (real PostgreSQL)', async () => {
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
    const draw = await ok(call(org, 'POST', `seasons/${s.id}/draws`, { seed: 9 }), 201); assert.equal(draw.matches, 12);
    const ORG = id('org');
    // FR-13: venue + pitches, crews of real accounts, blocks. Everything is organizer-scoped.
    const venue = await ok(call(org, 'POST', `organizations/${ORG}/venues`, { name: `Sân ${tag}`, pitches: ['Sân 1', 'Sân 2'] }), 201);
    assert.equal((await call(stranger, 'POST', `organizations/${ORG}/venues`, { name: 'x1', pitches: [] })).status, 403);
    const [p1, p2] = venue.pitches.map(p => p.id);
    const mkRef = async () => { const email = `ref-${randomUUID()}@example.invalid`; const u = (await db.query("INSERT INTO users(email_normalized,display_name,status,email_verified_at) VALUES($1,'Synthetic Referee','ACTIVE',now()) RETURNING id", [email])).rows[0].id; users.push(u); return email; };
    const e1 = await mkRef(), e2 = await mkRef(), e3 = await mkRef();
    assert.equal((await call(org, 'POST', `organizations/${ORG}/referee-teams`, { name: 'Tổ lỗi', refereeEmails: [`nobody-${tag}@example.invalid`] })).body.code, 'REFEREE_NOT_FOUND');
    const crewA = await ok(call(org, 'POST', `organizations/${ORG}/referee-teams`, { name: `Tổ A ${tag}`, refereeEmails: [e1, e2] }), 201);
    const crewB = await ok(call(org, 'POST', `organizations/${ORG}/referee-teams`, { name: `Tổ B ${tag}`, refereeEmails: [e2, e3] }), 201); // shares e2 with crew A
    assert.equal((await call(org, 'POST', `organizations/${ORG}/blocks`, { kind: 'PITCH', targetId: p1, startsAt: '2027-03-02T00:00:00Z', endsAt: '2027-03-01T00:00:00Z', reason: 'bad' })).status, 422);

    // Draft: needs a locked season; baseline fills every match; validation is independent of the baseline.
    assert.equal((await call(stranger, 'POST', `seasons/${s.id}/schedules`, {})).status, 403);
    const v1 = await ok(call(org, 'POST', `seasons/${s.id}/schedules`, { reason: 'First schedule' }), 201);
    assert.equal((await call(org, 'POST', `seasons/${s.id}/schedules`, {})).body.code, 'DRAFT_EXISTS');
    const auto = await ok(call(org, 'POST', `seasons/${s.id}/schedules/${v1.id}/auto`, { days: 60, pitchIds: [p1, p2], refereeTeamIds: [crewA.id, crewB.id] }));
    assert.equal(auto.assigned, 12); assert.equal(auto.unassigned.length, 0);
    let detail = await ok(call(org, 'GET', `seasons/${s.id}/schedules/${v1.id}`));
    assert.equal(detail.valid, true); assert.equal(detail.matches.filter(m => m.assignment).length, 12);
    assert.equal((await call(org, 'POST', `seasons/${s.id}/schedules/${v1.id}/publish`, { reason: 'too early' })).body.code, 'NOT_VALIDATED');

    // TC-10: overlapping pitch / rest / shared referee are rejected by the API and the old assignment is kept.
    const [first, second] = detail.matches.filter(m => m.assignment).sort((a, b) => a.assignment.startsAt.localeCompare(b.assignment.startsAt));
    const keep = JSON.stringify((await db.query('SELECT starts_at,pitch_id,referee_team_id FROM schedule_assignments WHERE schedule_version_id=$1 AND match_id=$2', [v1.id, second.id])).rows);
    const clash = await call(org, 'PUT', `seasons/${s.id}/schedules/${v1.id}/assignments/${second.id}`, { startsAt: first.assignment.startsAt, pitchId: first.assignment.pitchId, refereeTeamId: first.assignment.refereeTeamId });
    assert.equal(clash.status, 422); assert.equal(clash.body.code, 'SCHEDULE_VIOLATION'); assert.ok(clash.body.fieldErrors.violations.length > 0);
    assert.equal(JSON.stringify((await db.query('SELECT starts_at,pitch_id,referee_team_id FROM schedule_assignments WHERE schedule_version_id=$1 AND match_id=$2', [v1.id, second.id])).rows), keep);
    // Same crew member on two simultaneous matches on different pitches.
    const other = detail.matches.find(m => m.assignment && m.id !== first.id && ![first.home, first.away].some(t => [m.home, m.away].includes(t)));
    const refClash = await call(org, 'PUT', `seasons/${s.id}/schedules/${v1.id}/assignments/${other.id}`, { startsAt: first.assignment.startsAt, pitchId: first.assignment.pitchId === p1 ? p2 : p1, refereeTeamId: first.assignment.refereeTeamId === crewA.id ? crewB.id : crewA.id });
    assert.equal(refClash.status, 422); assert.ok(refClash.body.fieldErrors.violations.some(x => x.startsWith('REFEREE_OVERLAP')), JSON.stringify(refClash.body));
    // Minimum rest: same team again 1 day after its previous match.
    const rest = detail.matches.find(m => m.id !== first.id && m.assignment && [m.home, m.away].some(t => [first.home, first.away].includes(t)));
    const restClash = await call(org, 'PUT', `seasons/${s.id}/schedules/${v1.id}/assignments/${rest.id}`, { startsAt: new Date(Date.parse(first.assignment.startsAt) + 24 * 3600e3).toISOString(), pitchId: p2, refereeTeamId: crewB.id });
    assert.equal(restClash.status, 422); assert.ok(restClash.body.fieldErrors.violations.some(x => x.startsWith('TEAM_REST')));

    // Maintenance block over an assigned pitch is caught on validation and stops publication until fixed.
    const target = first.assignment;
    const block = await ok(call(org, 'POST', `organizations/${ORG}/blocks`, { kind: 'PITCH', targetId: target.pitchId, startsAt: target.startsAt, endsAt: target.endsAt, reason: 'Bảo trì cỏ', hardness: 'HARD' }), 201);
    const bad = await ok(call(org, 'POST', `seasons/${s.id}/schedules/${v1.id}/validate`, {})); assert.equal(bad.valid, false); assert.ok(bad.violations.some(x => x.code === 'RESOURCE_BLOCKED'));
    assert.equal((await call(org, 'POST', `seasons/${s.id}/schedules/${v1.id}/publish`, { reason: 'blocked' })).status, 409);
    await ok(call(org, 'POST', `organizations/${ORG}/blocks/${block.id}/cancel`, { reason: 'Đã xong' }));
    const good = await ok(call(org, 'POST', `seasons/${s.id}/schedules/${v1.id}/validate`, {})); assert.equal(good.valid, true);

    // Publish: version, season pointer, match status, reservations, outbox and audit.
    // FR-30: a follower of the competition is told about the publication (season public at publish time); a stranger is not.
    const fan = await actor(false); await db.query('INSERT INTO follows(user_id,competition_id) VALUES($1,$2)', [fan.user, competition.id]);
    await db.query('UPDATE seasons SET is_public=true WHERE id=$1', [s.id]);
    const rt = app.get(RealtimeService);
    const inbox = async (a, type) => { await rt.dispatch(); return (await ok(call(a, 'GET', 'me/notifications'))).notifications.filter(n => n.eventType === type); };
    await ok(call(org, 'POST', `seasons/${s.id}/schedules/${v1.id}/publish`, { reason: 'Công bố lịch' }));
    const firstPub = await inbox(fan, 'SCHEDULE_PUBLISHED');
    assert.equal(firstPub.length, 1); assert.equal(firstPub[0].targetType, 'SEASON'); assert.equal(firstPub[0].targetId, s.id); assert.equal(firstPub[0].payload.slug, s.slug);
    assert.equal((await inbox(stranger, 'SCHEDULE_PUBLISHED')).length, 0);
    assert.equal((await db.query('SELECT published_schedule_id FROM seasons WHERE id=$1', [s.id])).rows[0].published_schedule_id, v1.id);
    assert.equal((await db.query("SELECT count(*)::int AS n FROM matches WHERE season_id=$1 AND status='SCHEDULED'", [s.id])).rows[0].n, 12);
    assert.ok((await db.query('SELECT count(*)::int AS n FROM resource_reservations rr JOIN schedule_assignments a ON a.id=rr.assignment_id WHERE a.schedule_version_id=$1 AND rr.active', [v1.id])).rows[0].n >= 12 * 4);
    assert.equal((await db.query("SELECT count(*)::int AS n FROM outbox_events WHERE aggregate_id=$1 AND event_type='SCHEDULE_PUBLISHED'", [s.id])).rows[0].n, 1);
    assert.equal((await call(org, 'PUT', `seasons/${s.id}/schedules/${v1.id}/assignments/${first.id}`, { startsAt: '2027-04-01T01:00:00Z', pitchId: p1, refereeTeamId: crewA.id })).body.code, 'SCHEDULE_NOT_EDITABLE');
    assert.equal((await call(org, 'POST', `organizations/${ORG}/blocks`, { kind: 'PITCH', targetId: target.pitchId, startsAt: target.startsAt, endsAt: target.endsAt, reason: 'Muộn', hardness: 'HARD' })).body.code, 'RESOURCE_CONFLICT');
        await db.query('UPDATE seasons SET is_public=true WHERE id=$1', [s.id]);
    const pub = await (await fetch(`${base}/api/v1/public/seasons/${s.slug}/schedule`)); const pubBody = await pub.json();
    assert.equal(pub.status, 200); assert.equal(pubBody.matches.length, 12); assert.equal(pubBody.versionNo, 1);

    // Reschedule through a new draft; a failed change keeps the published schedule; two concurrent publishes -> exactly one wins.
    const v2 = await ok(call(org, 'POST', `seasons/${s.id}/schedules`, { reason: 'Đổi lịch' }), 201);
    assert.equal(v2.baseVersionId, v1.id);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM schedule_assignments WHERE schedule_version_id=$1', [v2.id])).rows[0].n, 12);
    const d2 = await ok(call(org, 'GET', `seasons/${s.id}/schedules/${v2.id}`));
    const moved = d2.matches.find(m => m.id === second.id);
    const newStart = new Date(Date.parse(moved.assignment.startsAt) + 7 * 86400e3).toISOString();
    const mv = await call(org, 'PUT', `seasons/${s.id}/schedules/${v2.id}/assignments/${second.id}`, { startsAt: newStart, pitchId: moved.assignment.pitchId, refereeTeamId: moved.assignment.refereeTeamId, reason: 'Sân bận' });
    if (mv.status !== 200) { assert.equal(mv.status, 422); } // a one-week shift may collide with another match; either outcome must be consistent
    await ok(call(org, 'POST', `seasons/${s.id}/schedules/${v2.id}/validate`, {}));
    const racers = await Promise.all([1, 2].map(() => call(org, 'POST', `seasons/${s.id}/schedules/${v2.id}/publish`, { reason: 'Race' })));
    assert.deepEqual(racers.map(r => r.status).sort(), [200, 409]);
    assert.equal((await db.query('SELECT published_schedule_id FROM seasons WHERE id=$1', [s.id])).rows[0].published_schedule_id, v2.id);
    assert.equal((await db.query("SELECT status FROM schedule_versions WHERE id=$1", [v1.id])).rows[0].status, 'PUBLISHED'); // history kept
    // FR-16/FR-30: the republication notifies only when a match really moved, and says how many.
    const changedNotes = await inbox(fan, 'SCHEDULE_CHANGED');
    if (mv.status === 200) { assert.equal(changedNotes.length, 1); assert.equal(changedNotes[0].payload.changedMatches, 1); assert.equal(changedNotes[0].payload.versionNo, 2); } else assert.equal(changedNotes.length, 0);
    assert.equal((await inbox(fan, 'SCHEDULE_PUBLISHED')).length, 1);
    assert.equal((await db.query("SELECT count(*)::int AS n FROM resource_reservations rr JOIN schedule_assignments a ON a.id=rr.assignment_id WHERE a.schedule_version_id=$1 AND rr.active", [v1.id])).rows[0].n, 0);

    // TC-22: postponement frees the slot, writes no result and does not turn into a forfeit.
    const resultsBefore = (await db.query('SELECT count(*)::int AS n FROM matches WHERE season_id=$1 AND confirmed_revision_id IS NOT NULL', [s.id])).rows[0].n;
    const post = await ok(call(org, 'POST', `seasons/${s.id}/matches/${second.id}/postpone`, { reason: 'Mưa lớn' })); assert.equal(post.status, 'POSTPONED');
    assert.equal((await call(org, 'POST', `seasons/${s.id}/matches/${second.id}/postpone`, { reason: 'again' })).body.code, 'MATCH_NOT_POSTPONABLE');
    assert.equal((await db.query('SELECT count(*)::int AS n FROM matches WHERE season_id=$1 AND confirmed_revision_id IS NOT NULL', [s.id])).rows[0].n, resultsBefore);
    assert.equal((await db.query("SELECT count(*)::int AS n FROM outbox_events WHERE aggregate_id=$1 AND event_type='MATCH_POSTPONED'", [second.id])).rows[0].n, 1);
    const postponed = await inbox(fan, 'MATCH_POSTPONED');
    assert.equal(postponed.length, 1); assert.equal(postponed[0].targetType, 'MATCH'); assert.equal(postponed[0].targetId, second.id);
    assert.equal((await inbox(stranger, 'MATCH_POSTPONED')).length, 0);
    const v3 = await ok(call(org, 'POST', `seasons/${s.id}/schedules`, { reason: 'Xếp lại trận hoãn' }), 201);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM schedule_assignments WHERE schedule_version_id=$1', [v3.id])).rows[0].n, 11);
    assert.equal((await call(org, 'POST', `seasons/${s.id}/schedules/${v3.id}/publish`, { reason: 'no validation' })).body.code, 'NOT_VALIDATED');
    await ok(call(org, 'DELETE', `seasons/${s.id}/schedules/${v3.id}`));
    // Review 12/12/2026: reopening an administrative result puts the match back in its published slot (shared reservation ledger).
    const pick = (await db.query(`SELECT m.id,a.id AS aid,hs.resolved_team_id AS home FROM matches m JOIN schedule_assignments a ON a.match_id=m.id AND a.schedule_version_id=$2
      JOIN match_slots hs ON hs.match_id=m.id AND hs.side='HOME' JOIN match_slots aws ON aws.match_id=m.id AND aws.side='AWAY'
      WHERE m.season_id=$1 AND m.status='SCHEDULED' AND hs.resolved_team_id IS NOT NULL AND aws.resolved_team_id IS NOT NULL ORDER BY m.id LIMIT 1`, [s.id, v2.id])).rows[0];
    const activeOf = async aid => (await db.query('SELECT count(*)::int AS n FROM resource_reservations WHERE assignment_id=$1 AND active', [aid])).rows[0].n;
    const held = await activeOf(pick.aid); assert.ok(held >= 2, 'pitch + teams reserved');
    await ok(call(org, 'POST', `matches/${pick.id}/administrative`, { kind: 'FORFEIT', winnerSeasonTeamId: pick.home, reason: 'Đội khách bỏ cuộc' }), 201);
    assert.equal(await activeOf(pick.aid), 0);
    // Someone else takes the pitch meanwhile (here: a row of an old, superseded assignment) -> reopening must not double-book.
    const v1Assignment = (await db.query('SELECT id FROM schedule_assignments WHERE schedule_version_id=$1 LIMIT 1', [v1.id])).rows[0].id;
    const squatter = (await db.query(`INSERT INTO resource_reservations(resource_id,assignment_id,starts_at,ends_at) SELECT r.resource_id,$2,r.starts_at,r.ends_at FROM resource_reservations r
      JOIN resources x ON x.id=r.resource_id WHERE r.assignment_id=$1 AND x.pitch_id IS NOT NULL LIMIT 1 RETURNING id`, [pick.aid, v1Assignment])).rows[0].id;
    const pv = await ok(call(org, 'POST', `matches/${pick.id}/reopen`, { reason: 'Kiểm tra', preview: true }));
    assert.equal(pv.canReopen, false); assert.equal(pv.slotTaken, true);
    assert.equal((await call(org, 'POST', `matches/${pick.id}/reopen`, { reason: 'Sai quyết định' })).body.code, 'MATCH_SLOT_UNAVAILABLE');
    assert.equal((await db.query('SELECT status FROM matches WHERE id=$1', [pick.id])).rows[0].status, 'CONFIRMED');
    await db.query('DELETE FROM resource_reservations WHERE id=$1', [squatter]);
    const ro = await ok(call(org, 'POST', `matches/${pick.id}/reopen`, { reason: 'Sai quyết định' }));
    assert.equal(ro.reopened, true);
    assert.equal((await db.query('SELECT status FROM matches WHERE id=$1', [pick.id])).rows[0].status, 'SCHEDULED');
    assert.equal(await activeOf(pick.aid), held);
    const audit = (await db.query('SELECT action FROM audit_logs WHERE object_id=$1', [s.id])).rows.map(r => r.action);
    for (const a of ['SCHEDULE_DRAFT_CREATED', 'SCHEDULE_AUTO_ASSIGNED', 'SCHEDULE_VALIDATED', 'SCHEDULE_PUBLISHED', 'SCHEDULE_REPUBLISHED']) assert.ok(audit.includes(a), a);
  } finally {
    await db.query('UPDATE role_bindings SET revoked_at=now() WHERE user_id=ANY($1::uuid[]) AND revoked_at IS NULL', [users]);
    await db.query("UPDATE users SET status='LOCKED' WHERE id=ANY($1::uuid[])", [users]);
    await app.close();
  }
});
