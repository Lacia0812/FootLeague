const { test } = require('node:test');
const assert = require('node:assert/strict');
const { start } = require('./fixture.cjs');

async function manager(f, team) {
  const actor = await f.actor(false);
  await f.db.query("INSERT INTO role_bindings(user_id,role,scope_type,team_id) VALUES($1,'TEAM_MANAGER','TEAM',$2)", [actor.user, team]);
  await f.db.query('INSERT INTO team_managers(user_id,team_id) VALUES($1,$2)', [actor.user, team]);
  return actor;
}

test('P23.03 a season organizer can submit their own team but only another organizer can approve it', async t => {
  const f = await start();
  t.after(() => f.stop());
  const { db, call, ok, org } = f;
  const s = await f.season(4);
  await db.query("UPDATE seasons SET status='REGISTRATION_OPEN',start_at=now()+interval '10 days',end_at=now()+interval '30 days',registration_deadline=now()+interval '1 day' WHERE id=$1", [s.id]);
  const team = (await db.query("INSERT INTO teams(name,search_name) VALUES('Team X','team x') RETURNING id")).rows[0].id;
  const mgr = await manager(f, team);
  await db.query("INSERT INTO role_bindings(user_id,role,scope_type,season_id) VALUES($1,'ORGANIZER','SEASON',$2)", [mgr.user, s.id]);
  const items = [];
  for (let shirtNo = 1; shirtNo <= 7; shirtNo++) {
    const playerId = (await db.query('INSERT INTO players(display_name,search_name) VALUES($1,$1) RETURNING id', [`team x player ${shirtNo}`])).rows[0].id;
    await db.query('INSERT INTO team_memberships(team_id,player_id,starts_at) VALUES($1,$2,now())', [team, playerId]);
    items.push({ playerId, shirtNo });
  }
  const reg = (await db.query('INSERT INTO registrations(season_id,team_id,submitted_by,draft_roster) VALUES($1,$2,$3,$4) RETURNING id', [s.id, team, mgr.user, JSON.stringify(items)])).rows[0];
  const path = `registrations/${reg.id}`;
  const draft = await ok(call(mgr, 'GET', path));
  assert.equal(draft.viewer, 'manager');
  assert.equal(draft.actions.canEdit, true);
  assert.equal(draft.actions.canSubmit, true);
  assert.equal(draft.actions.canReview, false);
  assert.equal(draft.actions.canGrantException, false);
  assert.equal(draft.actions.selfReviewBlocked, true);
  const submitted = await ok(call(mgr, 'POST', path + '/submit', { expectedVersion: draft.version }));
  const decision = { decision: 'APPROVE', expectedVersion: submitted.version };
  for (const [route, body] of [['decision', decision], ['exception', { reason: 'Late entry' }]]) {
    const result = await call(mgr, 'POST', path + '/' + route, body);
    assert.equal(result.status, 403);
    assert.equal(result.body.code, 'SELF_REVIEW_FORBIDDEN');
  }
  const other = await ok(call(org, 'GET', path));
  assert.equal(other.viewer, 'organizer');
  assert.equal(other.actions.canReview, true);
  assert.equal((await ok(call(org, 'POST', path + '/decision', decision))).status, 'APPROVED');
});

test('P22.46 manager sees season status and can reopen a withdrawn registration only before the deadline', async t => {
  const f = await start();
  t.after(() => f.stop());
  const { db, call, ok } = f;
  const s = await f.season(4);
  const team = (await db.query("INSERT INTO teams(name,search_name) VALUES('Đội mới','doi moi') RETURNING id")).rows[0].id;
  const mgr = await manager(f, team);
  await db.query("UPDATE seasons SET status='REGISTRATION_OPEN',start_at=now()+interval '10 days',end_at=now()+interval '30 days',registration_deadline=now()+interval '1 day' WHERE id=$1", [s.id]);
  const reg = (await db.query("INSERT INTO registrations(season_id,team_id,submitted_by,status) VALUES($1,$2,$3,'WITHDRAWN') RETURNING id,version", [s.id, team, mgr.user])).rows[0];
  const mine = async () => (await ok(call(mgr, 'GET', 'me/registrations'))).find(r => r.id === reg.id);
  assert.equal((await mine()).seasonStatus, 'REGISTRATION_OPEN');
  const reopen = (actor, expectedVersion) => call(actor, 'POST', `registrations/${reg.id}/reopen`, { expectedVersion });
  assert.equal((await reopen(f.org, reg.version)).status, 403);
  const draft = await ok(reopen(mgr, reg.version));
  assert.equal(draft.status, 'DRAFT');
  assert.equal((await db.query("SELECT 1 FROM audit_logs WHERE object_id=$1 AND action='REGISTRATION_REOPENED'", [reg.id])).rowCount, 1);
  const withdrawn = await ok(call(mgr, 'POST', `registrations/${reg.id}/withdraw`, { expectedVersion: draft.version, reason: 'Đổi kế hoạch' }));
  await db.query("UPDATE seasons SET registration_deadline=now()-interval '1 day' WHERE id=$1", [s.id]);
  assert.equal((await reopen(mgr, withdrawn.version)).body.code, 'DEADLINE_PASSED');
  await db.query("UPDATE seasons SET status='CANCELLED' WHERE id=$1", [s.id]);
  assert.equal((await mine()).seasonStatus, 'CANCELLED');
  assert.equal((await reopen(mgr, withdrawn.version)).body.code, 'REGISTRATION_CLOSED');
  assert.equal((await mine()).status, 'WITHDRAWN');
});

test('P22.46 scoped discipline, suspended appeals, acceptance and direct revocation', async t => {
  const f = await start();
  t.after(() => f.stop());
  const { db, call, ok, org } = f;
  const s = await f.season(4);
  const mgr = await manager(f, s.teams[0].teamId);
  const base = `seasons/${s.id}`;
  const add = async player => (await db.query("INSERT INTO discipline_decisions(season_id,season_player_id,status,reason,games) VALUES($1,$2,'APPROVED','RED_CARD',2) RETURNING id,version", [s.id, player])).rows[0];
  const d = await add(s.teams[0].players[0]);
  const other = await add(s.teams[1].players[0]);
  const list = () => ok(call(mgr, 'GET', base + '/discipline'));
  const scoped = await list();
  assert.equal(scoped.viewResults, false);
  assert.deepEqual(scoped.decisions.map(x => x.id), [d.id]);
  assert.equal(scoped.decisions[0].canAppeal, true);
  const file = disciplineId => call(mgr, 'POST', base + '/appeals', { disciplineId, body: 'Sai' });
  assert.equal((await file(other.id)).status, 403);
  await db.query('UPDATE seasons SET suspended_at=now() WHERE id=$1', [s.id]);
  assert.equal((await file(d.id)).body.code, 'SEASON_SUSPENDED');
  assert.equal((await list()).appeals.length, 0);
  await db.query('UPDATE seasons SET suspended_at=NULL WHERE id=$1', [s.id]);
  const appeal = await ok(file(d.id), 201);
  const [open] = (await list()).appeals;
  assert.equal(open.id, appeal.id);
  const decision = 'Đã đối chiếu biên bản';
  await ok(call(org, 'POST', `${base}/appeals/${appeal.id}/decide`, { expectedVersion: open.version, outcome: 'ACCEPTED', decision }));
  const closed = await list();
  assert.equal(closed.appeals[0].decision, decision);
  assert.equal(closed.appeals[0].status, 'ACCEPTED');
  assert.equal(closed.decisions[0].status, 'REVOKED');
  const revoked = await ok(call(org, 'POST', `${base}/discipline/${other.id}/decide`, { action: 'REVOKE', expectedVersion: other.version, reason: 'Ghi nhầm thẻ' }));
  assert.equal(revoked.status, 'REVOKED');
});

test('P22.46 stale candidate remains STALE after the API returns a conflict', async t => {
  const f = await start();
  t.after(() => f.stop());
  const { db, call, ok, org } = f;
  const s = await f.season(4);
  const v = await ok(call(org, 'POST', `seasons/${s.id}/schedules`, { reason: 'Kiểm tra lịch' }), 201);
  const job = (await db.query(`INSERT INTO optimization_jobs(season_id,created_by,input_snapshot,input_hash,model_version,seed,weights,status)
    VALUES($1,$2,$3,'old','test',7,'{}','FEASIBLE') RETURNING id`, [s.id, org.user, JSON.stringify({ versionId: v.id, ctxHash: 'old' })])).rows[0];
  await db.query(`INSERT INTO optimization_candidates(job_id,candidate_no,schedule,runtime_ms,hard_violations,validated_at)
    VALUES($1,1,'{"assignments":[]}',1,0,now())`, [job.id]);
  const response = await call(org, 'POST', `seasons/${s.id}/optimization/${job.id}/accept`, { reason: 'Chọn lịch' });
  assert.equal(response.body.code, 'STALE_OPTIMIZATION');
  assert.equal((await db.query('SELECT status FROM optimization_jobs WHERE id=$1', [job.id])).rows[0].status, 'STALE');
});

test('P22.46 reopening an administrative result with an occupied slot keeps the result official', async t => {
  const f = await start();
  t.after(() => f.stop());
  const { db, call, ok, org } = f;
  const s = await f.season(4);
  const m = await f.matchOf(s);
  const v = await ok(call(org, 'POST', `seasons/${s.id}/schedules`, { reason: 'Xếp lịch' }), 201);
  const venue = await ok(call(org, 'POST', `organizations/${f.id('org')}/venues`, { name: 'Sân ' + f.tag, pitches: ['A'] }), 201);
  const pitch = venue.pitches[0].id;
  const crew = (await db.query("INSERT INTO referee_teams(organization_id,name) VALUES($1,'Tổ thử nghiệm') RETURNING id", [f.id('org')])).rows[0];
  const a = (await db.query(`INSERT INTO schedule_assignments(schedule_version_id,season_id,match_id,starts_at,ends_at,pitch_id,referee_team_id)
    VALUES($1,$2,$3,'2027-03-10 08:00+07','2027-03-10 10:00+07',$4,$5) RETURNING *`, [v.id, s.id, m.id, pitch, crew.id])).rows[0];
  await db.query("UPDATE schedule_versions SET status='PUBLISHED',published_at=now() WHERE id=$1", [v.id]);
  await db.query('UPDATE seasons SET published_schedule_id=$1 WHERE id=$2', [v.id, s.id]);
  await db.query("UPDATE matches SET status='SCHEDULED' WHERE id=$1", [m.id]);
  const resource = (await db.query('SELECT id FROM resources WHERE pitch_id=$1', [pitch])).rows[0].id;
  await db.query('INSERT INTO resource_reservations(resource_id,assignment_id,starts_at,ends_at) VALUES($1,$2,$3,$4)', [resource, a.id, a.starts_at, a.ends_at]);
  await ok(call(org, 'POST', `matches/${m.id}/administrative`, { kind: 'FORFEIT', winnerSeasonTeamId: m.home, reason: 'Đội khách vắng mặt' }), 201);
  await db.query(`WITH b AS (INSERT INTO resource_blocks(resource_id,starts_at,ends_at,reason,hardness)
    VALUES($1,$2,$3,'Bảo trì','HARD') RETURNING *)
    INSERT INTO resource_reservations(resource_id,block_id,starts_at,ends_at) SELECT resource_id,id,starts_at,ends_at FROM b`, [resource, a.starts_at, a.ends_at]);
  const response = await call(org, 'POST', `matches/${m.id}/reopen`, { reason: 'Xem lại quyết định' });
  assert.equal(response.body.code, 'MATCH_SLOT_UNAVAILABLE');
  assert.equal((await db.query('SELECT status FROM matches WHERE id=$1', [m.id])).rows[0].status, 'CONFIRMED');
});

test('P22.46 only match operators can read the latest return reason', async t => {
  const f = await start();
  t.after(() => f.stop());
  const { db, call, ok, org } = f;
  const s = await f.season(4);
  const m = await f.matchOf(s);
  const referee = await f.actor(false);
  await db.query("INSERT INTO role_bindings(user_id,role,scope_type,match_id) VALUES($1,'REFEREE','MATCH',$2)", [referee.user, m.id]);
  const base = 'matches/' + m.id;
  const read = actor => call(actor, 'GET', base + '/report-context');
  assert.equal((await read(await f.actor(false))).status, 403);
  for (const [i, reason] of ['Kiểm tra thẻ phạt', 'Sửa phút ghi bàn'].entries()) {
    await db.query("UPDATE matches SET status='SUBMITTED' WHERE id=$1", [m.id]);
    const rep = (await db.query("INSERT INTO match_reports(match_id,version_no,submitted_by,body,event_revision_hash) VALUES($1,$2,$3,'{}','test') RETURNING id", [m.id, i + 1, referee.user])).rows[0];
    assert.equal((await ok(read(referee))).returnReason, null);
    await ok(call(org, 'POST', base + '/report/return', { reportId: rep.id, reason }));
    assert.equal((await ok(read(referee))).returnReason, reason);
  }
});
