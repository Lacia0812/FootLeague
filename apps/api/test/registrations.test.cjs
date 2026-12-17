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

test('P05 teams/players/registrations: scope, Unicode, TC-04 deadline+shirt, TC-05 duplicate identity and concurrent approval on real PostgreSQL', async () => {
  const { app } = await createApp(loadConfig()); await app.listen(0, '127.0.0.1');
  const base = await app.getUrl(); const db = app.get(AuthStore).pool;
  const users = []; const seasonIds = []; const tag = randomUUID().slice(0, 8);
  async function actor(organizer) {
    const user = (await db.query("INSERT INTO users(email_normalized,display_name,status,email_verified_at) VALUES($1,'Synthetic Roster Test','ACTIVE',now()) RETURNING id", [`roster-${randomUUID()}@example.invalid`])).rows[0].id;
    users.push(user);
    const session = (await db.query("INSERT INTO auth_sessions(user_id,refresh_hash,device_label,expires_at) VALUES($1,$2,'TEST',now()+interval '1 day') RETURNING id", [user, digest(token())])).rows[0].id;
    const access = token(); await db.query("INSERT INTO auth_access_tokens(token_hash,session_id,expires_at) VALUES($1,$2,now()+interval '15 minutes')", [digest(access), session]);
    if (organizer) await db.query("INSERT INTO role_bindings(user_id,role,scope_type,organization_id) VALUES($1,'ORGANIZER','ORGANIZATION',$2)", [user, id('org')]);
    return { user, access };
  }
  const call = async (a, method, path, body) => {
    const r = await fetch(base + '/api/v1/' + path, { method, headers: { 'content-type': 'application/json', authorization: 'Bearer ' + a.access }, body: body === undefined ? undefined : JSON.stringify(body) });
    return { status: r.status, body: await r.json() };
  };
  const ok = async (promise, status = 200) => { const r = await promise; assert.equal(r.status, status, JSON.stringify(r.body)); return r.body; };
  try {
    const org = await actor(true); const m = { A: await actor(), B: await actor(), C: await actor(), D: await actor(), E: await actor() }; const stranger = await actor();

    // Season: organizer creates, configures a small roster, publishes, opens registration.
    const competition = await ok(call(org, 'POST', 'competitions', { organizationId: id('org'), name: `Giải Roster ${tag}` }), 201);
    const startAt = '2027-03-01T08:00:00+07:00';
    let season = await ok(call(org, 'POST', 'seasons', { competitionId: competition.id, name: `Mùa Roster ${tag}`, format: 'LEAGUE', startAt, endAt: '2027-05-01T08:00:00+07:00', registrationDeadline: '2027-02-15T00:00:00+07:00' }), 201);
    seasonIds.push(season.id);
    const rules = { ...season.rules.rules, roster: { min: 2, max: 5 }, teamCount: { min: 4, max: 12 } };
    await ok(call(org, 'PUT', `seasons/${season.id}/rules`, { rules, expectedVersionNo: 1, reason: 'Roster limits' }));
    const refresh = async () => (await ok(call(org, 'GET', `seasons/${season.id}`)));
    const transition = async (to, reason = 'Roster test step') => ok(call(org, 'POST', `seasons/${season.id}/transitions`, { to, expectedVersion: (await refresh()).version, reason }));
    const teamOf = async (a, name) => ok(call(a, 'POST', 'teams', { name, locality: 'Hà Nội', staff: [{ name: 'Trần Thị Lệ', role: 'Huấn luyện viên' }], contactEmail: 'private@example.invalid' }), 201);
    const player = (a, team, body) => ok(call(a, 'POST', `teams/${team.id}/players`, body), 201);

    const teamA = await teamOf(m.A, `Đội A ${tag}`); const teamB = await teamOf(m.B, `Đội B ${tag}`);
    const teamC = await teamOf(m.C, `Đội C ${tag}`); const teamD = await teamOf(m.D, `Đội D ${tag}`); const teamE = await teamOf(m.E, `Đội E ${tag}`);

    // Unicode is preserved; two people may share a name; permissions are scoped per team.
    const nameVi = 'Nguyễn Văn Ánh';
    const X = await player(m.A, teamA, { displayName: nameVi, birthDate: '2000-05-05', position: 'FWD' });
    assert.equal(X.displayName, nameVi);
    const X2 = await player(m.A, teamA, { displayName: 'Lê Đức Thịnh', birthDate: '1999-01-02', position: 'MID' });
    const a3 = await player(m.A, teamA, { displayName: nameVi, birthDate: '2001-07-07' }); // same name, different person: allowed
    const Y = await player(m.B, teamB, { displayName: nameVi, birthDate: '2000-05-05' });     // same name + birth date as X: suspected duplicate
    const Y2 = await player(m.B, teamB, { displayName: 'Le Duc Thinh', birthDate: '1999-01-02' }); // accent-free spelling of X2 => folds equal
    const b3 = await player(m.B, teamB, { displayName: 'Phạm Quang Hải', birthDate: '1998-03-03' });
    const P = await player(m.C, teamC, { displayName: 'Võ Thành Đạt', birthDate: '1997-09-09' });
    const c2 = await player(m.C, teamC, { displayName: 'Đỗ Hùng Dũng', birthDate: '1996-04-04' });
    const d2 = await player(m.D, teamD, { displayName: 'Bùi Tiến Dũng', birthDate: '1995-06-06' });
    await db.query('INSERT INTO team_memberships(team_id,player_id,starts_at) VALUES($1,$2,now())', [teamD.id, P.id]); // same player_id on two teams (e.g. transfer record)
    const e1 = await player(m.E, teamE, { displayName: 'Đặng Văn Lâm', birthDate: '1994-04-04' }); const e2 = await player(m.E, teamE, { displayName: 'Hồ Tấn Tài', birthDate: '1993-03-03' });
    assert.equal((await call(m.A, 'POST', `teams/${teamA.id}/players`, { displayName: 'X', birthDate: '2000-01-01' })).status, 422); // too short name
    assert.equal((await call(m.A, 'POST', `teams/${teamA.id}/players`, { displayName: 'Bad<script>', birthDate: '2000-01-01' })).status, 422);
    assert.equal((await call(m.A, 'POST', `teams/${teamA.id}/players`, { displayName: 'Someone Else', birthDate: '2999-01-01' })).status, 422);
    assert.equal((await call(m.B, 'GET', `teams/${teamA.id}`)).status, 403);
    assert.equal((await call(m.B, 'GET', `teams/${teamA.id}/players`)).status, 403);
    assert.equal((await call(m.B, 'POST', `teams/${teamA.id}/players`, { displayName: 'Intruder One' })).status, 403);
    { // P21.U8: link by email, unlink clears the private email (no silent relink), other managers cannot unlink, double unlink is 409
      const email = (await db.query('SELECT email_normalized FROM users WHERE id=$1', [m.B.user])).rows[0].email_normalized;
      const P = await player(m.A, teamA, { displayName: 'Linked Player', email });
      assert.equal(P.linkedAccount, true);
      assert.equal((await call(m.B, 'DELETE', `teams/${teamA.id}/players/${P.id}/account`)).status, 403);
      const u = await ok(call(m.A, 'DELETE', `teams/${teamA.id}/players/${P.id}/account`));
      assert.equal(u.linkedAccount, false); assert.equal(u.email, null);
      const again = await ok(call(m.A, 'PATCH', `teams/${teamA.id}/players/${P.id}`, { expectedVersion: u.version, displayName: 'Linked Player Two' }));
      assert.equal(again.linkedAccount, false);
      assert.equal((await call(m.A, 'DELETE', `teams/${teamA.id}/players/${P.id}/account`)).status, 409);
      assert.equal((await db.query("SELECT count(*)::int AS n FROM audit_logs WHERE action='PLAYER_UNLINKED' AND object_id=$1", [P.id])).rows[0].n, 1);
      await ok(call(m.A, 'DELETE', `teams/${teamA.id}/players/${P.id}`));
    }
    assert.equal((await call(org, 'PATCH', `teams/${teamA.id}`, { expectedVersion: 1, name: 'Hijack' })).status, 403); // organizers do not edit team master data
    assert.equal((await call(m.B, 'PATCH', `teams/${teamB.id}/players/${X.id}`, { expectedVersion: 1, displayName: 'Swapped Id' })).status, 404); // ID swap inside own team URL
    assert.equal((await call(stranger, 'GET', 'me/teams')).body.length, 0);

    // Registration cannot start before the season is published and open.
    assert.equal((await call(m.A, 'POST', `seasons/${season.id}/registrations`, { teamId: teamA.id })).status, 404);
    await ok(call(org, 'POST', `seasons/${season.id}/publication`, { public: true, expectedVersion: (await refresh()).version, reason: 'Open for roster test' }));
    assert.equal((await call(m.A, 'POST', `seasons/${season.id}/registrations`, { teamId: teamA.id })).body.code, 'REGISTRATION_CLOSED');
    await transition('REGISTRATION_OPEN');
    const reg = {};
    for (const [k, team] of Object.entries({ A: teamA, B: teamB, C: teamC, D: teamD, E: teamE })) reg[k] = await ok(call(m[k], 'POST', `seasons/${season.id}/registrations`, { teamId: team.id }), 201);
    assert.equal((await call(m.A, 'POST', `seasons/${season.id}/registrations`, { teamId: teamA.id })).status, 409);
    assert.equal((await call(stranger, 'POST', `seasons/${season.id}/registrations`, { teamId: teamA.id })).status, 403);
    assert.equal((await call(m.B, 'GET', `registrations/${reg.A.id}`)).status, 403);
    assert.equal((await call(stranger, 'GET', `registrations/${randomUUID()}`)).status, 403);

    // TC-04: duplicate shirt, foreign player, undersized roster.
    const roster = (items) => items.map(([p, n]) => ({ playerId: p.id, shirtNo: n }));
    const put = (k, items, v) => call(m[k], 'PUT', `registrations/${reg[k].id}/roster`, { items: roster(items), expectedVersion: v });
    assert.equal((await put('A', [[X, 9], [X2, 9]], 1)).body.code, 'DUPLICATE_SHIRT');
    assert.equal((await put('A', [[X, 9], [Y, 10]], 1)).body.code, 'INVALID_ROSTER');
    assert.equal((await put('A', [[X, 0]], 1)).status, 422);
    let r = await ok(put('A', [[X, 9], [X2, 10], [a3, 11]], 1));
    assert.equal(r.items.length, 3);
    assert.equal((await put('A', [[X, 9]], 1)).status, 409); // stale version
    // Undersized roster fails at submit; fix then submit.
    r = await ok(call(m.E, 'PUT', `registrations/${reg.E.id}/roster`, { items: roster([[e1, 1]]), expectedVersion: 1 }));
    assert.equal((await call(m.E, 'POST', `registrations/${reg.E.id}/submit`, { expectedVersion: r.version })).body.code, 'INVALID_ROSTER');
    r = await ok(call(m.E, 'PUT', `registrations/${reg.E.id}/roster`, { items: roster([[e1, 1], [e2, 2]]), expectedVersion: r.version }));

    // TC-04: deadline passed => rejected, organizer exception (with reason, audited) => accepted.
    const pastDeadline = async (iso) => ok(call(org, 'PATCH', `seasons/${season.id}`, { expectedVersion: (await refresh()).version, registrationDeadline: iso, reason: 'Deadline test' }));
    await pastDeadline('2026-12-01T00:00:00+07:00');
    assert.equal((await call(m.E, 'POST', `registrations/${reg.E.id}/submit`, { expectedVersion: r.version })).body.code, 'DEADLINE_PASSED');
    assert.equal((await call(m.E, 'POST', `registrations/${reg.E.id}/exception`, { reason: 'Self-granted exception' })).status, 403);
    assert.equal((await call(org, 'POST', `registrations/${reg.E.id}/exception`, { reason: 'x' })).status, 422);
    const exc = await ok(call(org, 'POST', `registrations/${reg.E.id}/exception`, { reason: 'Late due to venue change' }));
    const submittedE = await ok(call(m.E, 'POST', `registrations/${reg.E.id}/submit`, { expectedVersion: exc.version }));
    assert.equal(submittedE.status, 'SUBMITTED');
    await pastDeadline('2027-02-15T00:00:00+07:00');
    assert.equal((await call(m.E, 'POST', `registrations/${reg.E.id}/submit`, { expectedVersion: submittedE.version })).status, 409); // already submitted: replay is rejected

    // Submit A, B, C, D (B is flagged against A: same name+birth date, and accent-free spelling).
    const submit = async (k) => ok(call(m[k], 'POST', `registrations/${reg[k].id}/submit`, { expectedVersion: (await call(m[k], 'GET', `registrations/${reg[k].id}`)).body.version }));
    await ok(put('B', [[Y, 7], [Y2, 8], [b3, 9]], 1));
    const sa = await submit('A'); assert.equal(sa.identityReviews, 0);
    const sb = await submit('B'); assert.equal(sb.identityReviews, 2);
    await ok(put('C', [[P, 5], [c2, 6]], 1)); await ok(put('D', [[P, 5], [d2, 6]], 1));
    await submit('C'); await submit('D');

    // Organizer view carries private birth dates; the team manager view of a submitted roster does not leak them to others.
    const detailA = await ok(call(org, 'GET', `registrations/${reg.A.id}`));
    assert.equal(detailA.viewer, 'organizer'); assert.match(JSON.stringify(detailA.roster), /"birthDate":"(2000-05-05|1999-01-02|2001-07-07)"/); assert.equal(X.birthDate, '2000-05-05'); assert.equal(detailA.roster[0].snapshot.birthDate !== undefined, true);
    assert.equal((await call(m.B, 'GET', `registrations/${reg.A.id}`)).status, 403);
    const list = await ok(call(org, 'GET', `seasons/${season.id}/registrations?status=SUBMITTED`));
    assert.equal(list.length, 5); assert.equal(list.find(x => x.teamId === teamB.id).pendingIdentityReviews, 2);
    assert.equal((await call(m.A, 'GET', `seasons/${season.id}/registrations`)).status, 403);
    assert.equal((await call(m.A, 'POST', `registrations/${reg.A.id}/decision`, { decision: 'APPROVE', expectedVersion: sa.version })).status, 403); // manager cannot self-approve

    // TC-05 part 1: suspected duplicates block approval until an organizer decides.
    assert.equal((await call(org, 'POST', `registrations/${reg.A.id}/decision`, { decision: 'APPROVE', expectedVersion: sa.version })).body.code, 'IDENTITY_REVIEW_PENDING');
    assert.equal((await call(org, 'POST', `registrations/${reg.A.id}/decision`, { decision: 'REJECT', expectedVersion: sa.version })).status, 422); // reason required
    const reviews = await ok(call(org, 'GET', `seasons/${season.id}/identity-reviews`));
    assert.equal(reviews.length, 2);
    const pair = (name) => reviews.find(v => [v.a.displayName, v.b.displayName].includes(name));
    assert.equal((await call(m.A, 'POST', `identity-reviews/${pair(nameVi).id}/decision`, { decision: 'SAME', reason: 'Manager decision attempt' })).status, 403);
    await ok(call(org, 'POST', `identity-reviews/${pair(nameVi).id}/decision`, { decision: 'SAME', reason: 'Same national ID document checked' }));
    await ok(call(org, 'POST', `identity-reviews/${pair('Le Duc Thinh').id}/decision`, { decision: 'DIFFERENT', reason: 'Different birth place verified' }));
    assert.equal((await call(org, 'POST', `identity-reviews/${pair(nameVi).id}/decision`, { decision: 'DIFFERENT', reason: 'Trying to flip decision' })).body.code, 'ALREADY_DECIDED');
    const approvedA = await ok(call(org, 'POST', `registrations/${reg.A.id}/decision`, { decision: 'APPROVE', expectedVersion: sa.version }));
    assert.equal(approvedA.status, 'APPROVED');
    assert.equal((await call(org, 'POST', `registrations/${reg.B.id}/decision`, { decision: 'APPROVE', expectedVersion: sb.version })).body.code, 'DUPLICATE_PERSON');
    const returned = await ok(call(org, 'POST', `registrations/${reg.B.id}/decision`, { decision: 'NEEDS_UPDATE', reason: 'Remove the player already approved for team A', expectedVersion: sb.version }));
    r = await ok(put('B', [[Y2, 8], [b3, 9]], returned.version));
    const sb2 = await ok(call(m.B, 'POST', `registrations/${reg.B.id}/submit`, { expectedVersion: r.version }));
    assert.equal(sb2.submissionVersion, 2);
    assert.equal((await ok(call(org, 'POST', `registrations/${reg.B.id}/decision`, { decision: 'APPROVE', expectedVersion: sb2.version }))).status, 'APPROVED');
    // FR-30: each decision notifies only that team's managers (a rolled-back decision notifies nobody); the deep link stays permission-checked.
    await app.get(RealtimeService).dispatch();
    const decided = async a => (await ok(call(a, 'GET', 'me/notifications'))).notifications.filter(n => n.eventType === 'REGISTRATION_DECIDED');
    const nA = await decided(m.A); assert.equal(nA.length, 1);
    assert.equal(nA[0].targetType, 'REGISTRATION'); assert.equal(nA[0].targetId, reg.A.id); assert.equal(nA[0].payload.status, 'APPROVED'); assert.equal(nA[0].payload.reason, undefined);
    assert.deepEqual((await decided(m.B)).map(n => n.payload.status).sort(), ['APPROVED', 'NEEDS_UPDATE']);
    assert.equal((await decided(stranger)).length, 0); assert.equal((await decided(org)).length, 0);
    assert.equal((await db.query("SELECT count(*)::int AS n FROM outbox_events WHERE aggregate_type='REGISTRATION' AND aggregate_id=$1", [reg.B.id])).rows[0].n, 2);
    assert.equal((await call(m.B, 'GET', `registrations/${nA[0].targetId}`)).status, 403);

    // TC-05 part 2: two organizers approve registrations holding the same player_id at the same time => exactly one effective.
    const org2 = await actor(true);
    const vC = (await call(m.C, 'GET', `registrations/${reg.C.id}`)).body.version; const vD = (await call(m.D, 'GET', `registrations/${reg.D.id}`)).body.version;
    const [rc, rd] = await Promise.all([
      call(org, 'POST', `registrations/${reg.C.id}/decision`, { decision: 'APPROVE', expectedVersion: vC }),
      call(org2, 'POST', `registrations/${reg.D.id}/decision`, { decision: 'APPROVE', expectedVersion: vD }),
    ]);
    assert.deepEqual([rc.status, rd.status].sort(), [200, 409], JSON.stringify([rc.body, rd.body]));
    const loser = rc.status === 409 ? rc : rd; assert.equal(loser.body.code, 'PLAYER_ALREADY_APPROVED');
    assert.equal((await db.query('SELECT count(*)::int AS n FROM season_players WHERE season_id=$1 AND player_id=$2', [season.id, P.id])).rows[0].n, 1);
    const loserReg = rc.status === 409 ? reg.C : reg.D;
    assert.equal((await db.query('SELECT status FROM registrations WHERE id=$1', [loserReg.id])).rows[0].status, 'SUBMITTED'); // rolled back, not half-approved
    assert.equal((await db.query('SELECT count(*)::int AS n FROM season_teams WHERE season_id=$1', [season.id])).rows[0].n, 3);

    // Locking the roster needs every submission decided; then rosters are immutable.
    assert.equal((await call(org, 'POST', `seasons/${season.id}/transitions`, { to: 'REGISTRATION_LOCKED', expectedVersion: (await refresh()).version, reason: 'Lock with pending' })).body.code, 'PENDING_REGISTRATIONS');
    const loserVersion = (await call(org, 'GET', `registrations/${loserReg.id}`)).body.version;
    await ok(call(org, 'POST', `registrations/${loserReg.id}/decision`, { decision: 'REJECT', reason: 'Player already approved elsewhere', expectedVersion: loserVersion }));
    const eVersion = (await call(org, 'GET', `registrations/${reg.E.id}`)).body.version;
    await ok(call(org, 'POST', `registrations/${reg.E.id}/decision`, { decision: 'REJECT', reason: 'Not eligible this season', expectedVersion: eVersion }));
    await transition('REGISTRATION_LOCKED', 'Registration closed');
    assert.equal((await db.query('SELECT count(*)::int AS n FROM season_teams WHERE season_id=$1 AND locked_at IS NULL', [season.id])).rows[0].n, 0);
    await assert.rejects(db.query("UPDATE registrations SET reason='tamper' WHERE id=$1", [reg.A.id]), /REGISTRATION_LOCKED/);
    await assert.rejects(db.query('UPDATE season_players SET shirt_no=99 WHERE season_id=$1', [season.id]), /ROSTER_LOCKED/);
    await assert.rejects(db.query('DELETE FROM season_teams WHERE season_id=$1', [season.id]), /ROSTER_LOCKED/);
    await assert.rejects(db.query("UPDATE registration_items SET shirt_no=50 WHERE registration_id=$1", [reg.A.id]), /IMMUTABLE_RECORD/);
    assert.equal((await call(m.A, 'PUT', `registrations/${reg.A.id}/roster`, { items: roster([[X, 9], [X2, 10]]), expectedVersion: 99 })).status, 409);

    // Root edits are not retroactive: the season snapshot keeps the original team name/player data.
    const tv = (await call(m.A, 'GET', `teams/${teamA.id}`)).body.version;
    await ok(call(m.A, 'PATCH', `teams/${teamA.id}`, { expectedVersion: tv, name: `Đội A đổi tên ${tag}` }));
    assert.equal((await db.query("SELECT snapshot->>'name' AS n FROM season_teams WHERE season_id=$1 AND team_id=$2", [season.id, teamA.id])).rows[0].n, `Đội A ${tag}`);
    await ok(call(m.A, 'PATCH', `teams/${teamA.id}/players/${X.id}`, { expectedVersion: 1, displayName: 'Nguyễn Văn Ánh (đổi)' }));
    assert.equal((await db.query("SELECT snapshot->>'displayName' AS n FROM season_players WHERE season_id=$1 AND player_id=$2", [season.id, X.id])).rows[0].n, nameVi);

    // Public search shows only approved season players/teams, never private fields.
    const found = await fetch(`${base}/api/v1/public/seasons/${(await refresh()).slug}/search?type=player&q=${encodeURIComponent('Pham Quang Hai')}`);
    assert.equal(found.status, 200); const body = await found.json(); assert.equal(body.total, 1);
    assert.equal(JSON.stringify(body).includes('1998-03-03'), false); assert.equal(JSON.stringify(body).includes('private@example.invalid'), false);

    const audit = (await db.query('SELECT DISTINCT action FROM audit_logs WHERE object_id=ANY($1::uuid[])', [[reg.A.id, reg.B.id, reg.E.id]])).rows.map(x => x.action);
    for (const action of ['REGISTRATION_CREATED', 'REGISTRATION_SUBMITTED', 'REGISTRATION_APPROVE', 'REGISTRATION_NEEDS_UPDATE', 'REGISTRATION_EXCEPTION', 'REGISTRATION_REJECT']) assert.ok(audit.includes(action), action);
  } finally {
    if (seasonIds.length) await db.query('UPDATE seasons SET is_public=false WHERE id=ANY($1::uuid[])', [seasonIds]);
    await db.query('UPDATE role_bindings SET revoked_at=now() WHERE user_id=ANY($1::uuid[]) AND revoked_at IS NULL', [users]);
    await db.query("UPDATE users SET status='LOCKED' WHERE id=ANY($1::uuid[])", [users]);
    await app.close();
  }
});
