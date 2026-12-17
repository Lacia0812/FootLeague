const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { start } = require('./fixture.cjs');

test('P11 results: report -> confirm, official-only aggregates, discipline, administrative, reopen, 20 concurrent confirms, rollback (real PostgreSQL)', async () => {
  const f = await start(); const { db, call, ok, org } = f;
  try {
    const ref = await f.actor(false);
    const play = async (s, m, o = {}) => {
      await f.submitBoth(s, m); const H = s.byId.get(m.home).players; const A = s.byId.get(m.away).players;
      await db.query("INSERT INTO role_bindings(user_id,role,scope_type,match_id) VALUES($1,'REFEREE','MATCH',$2) ON CONFLICT DO NOTHING", [ref.user, m.id]);
      const v = async () => (await ok(call(ref, 'GET', `matches/${m.id}/live`))).liveVersion;
      const c = (command, extra = {}) => v().then(ver => ok(call(ref, 'POST', `matches/${m.id}/commands`, { command, expectedLiveVersion: ver, ...extra })));
      const ev = body => ok(call(ref, 'POST', `matches/${m.id}/events`, { clientEventId: randomUUID(), ...body }), 201);
      await c('KICK_OFF');
      for (let i = 0; i < (o.home ?? 0); i++) await ev({ type: 'GOAL', seasonPlayerId: H[8 + (i % 3)], relatedPlayerId: H[1], minute: 10 + i });
      for (let i = 0; i < (o.away ?? 0); i++) await ev({ type: 'GOAL', seasonPlayerId: A[8 + (i % 3)], minute: 20 + i });
      if (o.dismissAway) { await ev({ type: 'YELLOW_CARD', seasonPlayerId: A[4], minute: 30 }); await ev({ type: 'YELLOW_CARD', seasonPlayerId: A[4], minute: 40 }); }
      await c('END_FIRST_HALF'); await c('START_SECOND_HALF');
      if (o.shootout) { /* handled by caller */ }
      await c('END_REGULAR_TIME');
      return (await ok(call(o.reporter ?? ref, 'POST', `matches/${m.id}/report`, { expectedLiveVersion: await v(), notes: 'Biên bản' }), 201)).reportId;
    };
    const standings = async s => (await ok(call(null, 'GET', `public/seasons/${s.slug}/standings`)));

    // ---- League: provisional score never moves the table; confirmation does, once ----
    const s = await f.season(4); await db.query('UPDATE seasons SET is_public=true WHERE id=$1', [s.id]);
    const m1 = await f.matchOf(s); const report1 = await play(s, m1, { home: 2, away: 1, dismissAway: true });
    assert.equal((await standings(s)).rows.length, 0); // trước duyệt BXH không đổi
    assert.equal((await call(ref, 'POST', `matches/${m1.id}/confirm`, { reportId: report1 })).status, 403); // referee cannot confirm
    const org2 = await f.actor(true);
    const waiting = (await call(org, 'GET', `seasons/${s.id}/results`)).body.matches.find(x => x.id === m1.id); assert.equal(waiting.status, 'SUBMITTED'); assert.equal(waiting.official, null);
    const c1 = await ok(call(org2, 'POST', `matches/${m1.id}/confirm`, { reportId: report1, reason: 'Duyệt biên bản' }));
    assert.equal(c1.unchanged, false); assert.equal(c1.publishedRevision, 1); assert.equal(c1.winnerTeamId, m1.home);
    assert.deepEqual((await call(org, 'GET', `seasons/${s.id}/results`)).body.matches.find(x => x.id === m1.id).official, { administrative: false, home: 2, away: 1, shootout: null });
    let st = await standings(s); const row = id => st.rows.find(r => r.teamId === id);
    assert.equal(st.rows.length, 4); assert.equal(row(m1.home).points, 3); assert.equal(row(m1.home).goalsFor, 2); assert.equal(row(m1.away).points, 0); assert.equal(row(m1.away).goalsAgainst, 2); assert.equal(st.official, true);
    const fx = await ok(call(null, 'GET', `public/seasons/${s.slug}/matches`)); const fm = fx.matches.find(x => x.id === m1.id);
    assert.deepEqual(fm.official.regular, { home: 2, away: 1 }); assert.equal(fm.official.winnerSide, 'HOME'); assert.ok(fx.matches.filter(x => x.id !== m1.id).every(x => x.official === null));
    assert.ok(JSON.stringify(fx).indexOf('email') < 0);
    const au = await ok(call(org, 'GET', `seasons/${s.id}/audit`)); assert.ok(au.entries.some(e => e.action === 'RESULT_CONFIRMED' || /CONFIRM/.test(e.action)));
    assert.equal((await call(ref, 'GET', `seasons/${s.id}/audit`)).status, 403);
    const stats = await ok(call(null, 'GET', `public/seasons/${s.slug}/stats`)); assert.equal(stats.topScorers.reduce((n, p) => n + p.goals, 0), 3);
    assert.ok(stats.topAssists[0].assists >= 1);
    // repeat confirm: nothing is added a second time
    const again = await ok(call(org2, 'POST', `matches/${m1.id}/confirm`, { reportId: report1 })); assert.equal(again.unchanged, true);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM result_revisions WHERE match_id=$1', [m1.id])).rows[0].n, 1);
    assert.equal((await standings(s)).rows.find(r => r.teamId === m1.home).played, 1);
    assert.equal((await db.query("SELECT count(*)::int AS n FROM outbox_events WHERE aggregate_id=$1 AND event_type='RESULT_CONFIRMED'", [m1.id])).rows[0].n, 1);
    // returning / re-confirming a closed report is refused
    assert.equal((await call(org2, 'POST', `matches/${m1.id}/report/return`, { reportId: report1, reason: 'late' })).body.code, 'INVALID_STATE');

    // ---- Discipline: second yellow proposes a one-match ban; approval blocks lineups; serving happens at the next confirmed match of the team ----
    const dis = (await ok(call(org2, 'GET', `seasons/${s.id}/discipline`))).decisions; assert.equal(dis.length, 1); assert.equal(dis[0].status, 'PROPOSED'); assert.equal(dis[0].reason, 'SECOND_YELLOW');
    assert.equal((await call(org2, 'POST', `seasons/${s.id}/discipline/${dis[0].id}/decide`, { action: 'APPROVE', games: 1, reason: 'Treo giò', expectedVersion: 9 })).body.code, 'STALE_DECISION');
    await ok(call(org2, 'POST', `seasons/${s.id}/discipline/${dis[0].id}/decide`, { action: 'APPROVE', games: 1, reason: 'Hai thẻ vàng', expectedVersion: dis[0].version }));
    // appeal flow (FR-26): only the offending team's manager may appeal; the organizer decides once, with versioning
    const mgr = await f.actor(false); const awayTeam = (await db.query('SELECT team_id FROM season_teams WHERE id=$1', [m1.away])).rows[0].team_id;
    await db.query("INSERT INTO role_bindings(user_id,role,scope_type,team_id) VALUES($1,'TEAM_MANAGER','TEAM',$2)", [mgr.user, awayTeam]);
    assert.equal((await call(ref, 'POST', `seasons/${s.id}/appeals`, { disciplineId: dis[0].id, body: 'Khiếu nại không có quyền' })).status, 403);
    assert.equal((await call(mgr, 'POST', `seasons/${s.id}/appeals`, { disciplineId: dis[0].id, body: 'ngắn' })).status, 422);
    const appeal = await ok(call(mgr, 'POST', `seasons/${s.id}/appeals`, { disciplineId: dis[0].id, body: 'Thẻ vàng thứ hai được ghi nhầm cầu thủ' }), 201);
    const listed = (await ok(call(org2, 'GET', `seasons/${s.id}/discipline`))).appeals.find(a => a.id === appeal.id); assert.equal(listed.status, 'OPEN');
    assert.equal((await call(mgr, 'POST', `seasons/${s.id}/appeals/${appeal.id}/decide`, { outcome: 'REJECTED', decision: 'tự duyệt', expectedVersion: listed.version })).status, 403);
    assert.equal((await call(org2, 'POST', `seasons/${s.id}/appeals/${appeal.id}/decide`, { outcome: 'REJECTED', decision: 'Quyết định không hợp lệ phiên bản', expectedVersion: 99 })).body.code, 'STALE_APPEAL');
    await ok(call(org2, 'POST', `seasons/${s.id}/appeals/${appeal.id}/decide`, { outcome: 'REJECTED', decision: 'Giữ nguyên án theo biên bản', expectedVersion: listed.version }));
    assert.equal((await call(org2, 'POST', `seasons/${s.id}/appeals/${appeal.id}/decide`, { outcome: 'ACCEPTED', decision: 'đổi ý', expectedVersion: listed.version + 1 })).body.code, 'INVALID_STATE');
    const banned = dis[0].playerId; const m2 = await f.matchOf(s, `AND (h.resolved_team_id=${'\''}${m1.away}${'\''} OR a.resolved_team_id=${'\''}${m1.away}${'\''}) AND m.id<>${'\''}${m1.id}${'\''}`);
    const mine = (m2.home === m1.away ? 'home' : 'away'); const squad = s.byId.get(m1.away).players;
    assert.ok(squad.includes(banned));
    const withBanned = await call(org, 'PUT', `matches/${m2.id}/lineups/${m1.away}`, f.lineup(squad)); // squad[0..10] includes index 4
    assert.equal(withBanned.status, 422); assert.ok(withBanned.body.fieldErrors.issues.some(x => x.startsWith('PLAYER_SUSPENDED')));
    // play m2 with a lineup that leaves the banned player out
    const other = m2.home === m1.away ? m2.away : m2.home; const noBan = [...squad.filter(p => p !== banned)];
    await ok(call(org, 'PUT', `matches/${m2.id}/lineups/${m1.away}`, f.lineup(noBan))); await ok(call(org, 'PUT', `matches/${m2.id}/lineups/${other}`, f.lineup(s.byId.get(other).players)));
    await db.query("INSERT INTO role_bindings(user_id,role,scope_type,match_id) VALUES($1,'REFEREE','MATCH',$2) ON CONFLICT DO NOTHING", [ref.user, m2.id]);
    const v2 = async () => (await ok(call(ref, 'GET', `matches/${m2.id}/live`))).liveVersion; const c2 = command => v2().then(ver => ok(call(ref, 'POST', `matches/${m2.id}/commands`, { command, expectedLiveVersion: ver })));
    for (const cmd of ['KICK_OFF', 'END_FIRST_HALF', 'START_SECOND_HALF', 'END_REGULAR_TIME']) await c2(cmd);
    const rep2 = (await ok(call(ref, 'POST', `matches/${m2.id}/report`, { expectedLiveVersion: await v2() }), 201)).reportId;
    const conf2 = await ok(call(org2, 'POST', `matches/${m2.id}/confirm`, { reportId: rep2 })); assert.equal(conf2.discipline.served, 1);
    assert.equal((await db.query('SELECT count(*)::int AS n FROW suspension_services'.replace('FROW', 'FROM') + ' WHERE decision_id=$1', [dis[0].id])).rows[0].n, 1);
    assert.equal((await ok(call(org2, 'GET', `seasons/${s.id}/discipline`))).decisions.find(d => d.id === dis[0].id).remaining, 0);
    void mine;

    // ---- Administrative result (TC-22): 3-0 on the table, nothing for players, postponement alone never makes a loss ----
    const m3 = await f.matchOf(s, `AND m.status='DRAFT'`);
    await db.query("UPDATE matches SET status='SCHEDULED' WHERE id=$1", [m3.id]);
    const goalsBefore = (await ok(call(null, 'GET', `public/seasons/${s.slug}/stats`))).players.reduce((n, p) => n + p.goals, 0);
    const adm = await ok(call(org2, 'POST', `matches/${m3.id}/administrative`, { kind: 'FORFEIT', winnerSeasonTeamId: m3.home, reason: 'Đối phương bỏ cuộc' }), 201);
    assert.deepEqual(adm.decision, { home: 3, away: 0 });
    assert.equal((await ok(call(null, 'GET', `public/seasons/${s.slug}/stats`))).players.reduce((n, p) => n + p.goals, 0), goalsBefore);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM match_events WHERE match_id=$1', [m3.id])).rows[0].n, 0);
    assert.equal((await call(org2, 'POST', `matches/${m3.id}/administrative`, { kind: 'FORFEIT', winnerSeasonTeamId: m3.home, reason: 'again' })).status, 409);

    // ---- Reopen: preview, the table drops the match, discipline from it needs review ----
    const prev = await ok(call(org2, 'POST', `matches/${m1.id}/reopen`, { reason: 'Kiểm tra', preview: true })); assert.equal(prev.canReopen, true);
    const before = (await standings(s)).rows.find(r => r.teamId === m1.home).played;
    const reopened = await ok(call(org2, 'POST', `matches/${m1.id}/reopen`, { reason: 'Sai biên bản' }));
    assert.equal((await standings(s)).rows.find(r => r.teamId === m1.home).played, before - 1);
    assert.equal((await db.query("SELECT status FROM discipline_decisions WHERE id=$1", [dis[0].id])).rows[0].status, 'REVIEW_REQUIRED');
    assert.equal((await db.query('SELECT status FROM matches WHERE id=$1', [m1.id])).rows[0].status, 'FINISHED');
    assert.ok(reopened.publishedRevision > c1.publishedRevision);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM result_revisions WHERE match_id=$1', [m1.id])).rows[0].n, 1); // history kept
    // Review 12/12/2026: a new report is confirmed after the reopen; a stale retry with the old report is refused, not "unchanged".
    const liveV = (await ok(call(ref, 'GET', `matches/${m1.id}/live`))).liveVersion;
    const report1b = (await ok(call(ref, 'POST', `matches/${m1.id}/report`, { expectedLiveVersion: liveV, notes: 'Biên bản sửa' }), 201)).reportId;
    await ok(call(org2, 'POST', `matches/${m1.id}/confirm`, { reportId: report1b, reason: 'Duyệt lại' }));
    assert.equal((await call(org2, 'POST', `matches/${m1.id}/confirm`, { reportId: report1 })).body.code, 'REPORT_SUPERSEDED');
    assert.equal((await ok(call(org2, 'POST', `matches/${m1.id}/confirm`, { reportId: report1b }))).unchanged, true);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM result_revisions WHERE match_id=$1', [m1.id])).rows[0].n, 2);

    // ---- TC-19: 20 concurrent confirmations -> one effect ----
    const s2 = await f.season(4); const n1 = await f.matchOf(s2); const rep = await play(s2, n1, { home: 1 });
    const res = await Promise.all(Array.from({ length: 20 }, () => call(org2, 'POST', `matches/${n1.id}/confirm`, { reportId: rep })));
    assert.ok(res.every(r => r.status === 200), JSON.stringify(res.map(r => r.status)));
    assert.equal(res.filter(r => r.body.unchanged === false).length, 1);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM result_revisions WHERE match_id=$1', [n1.id])).rows[0].n, 1);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM standings_snapshots WHERE season_id=$1 AND published_revision=1', [s2.id])).rows[0].n, 4);
    assert.equal((await db.query("SELECT count(*)::int AS n FROM outbox_events WHERE aggregate_id=$1 AND event_type='RESULT_CONFIRMED'", [n1.id])).rows[0].n, 1);

    // ---- Fault injection: a failure before commit leaves nothing behind ----
    const s3 = await f.season(4); const p1 = await f.matchOf(s3); const rep3 = await play(s3, p1, { home: 1 });
    await db.query('INSERT INTO season_revisions(season_id,revision_no) VALUES($1,1)', [s3.id]); // makes the next revision insert collide
    assert.equal((await call(org2, 'POST', `matches/${p1.id}/confirm`, { reportId: rep3 })).status, 500);
    assert.equal((await db.query('SELECT status,confirmed_revision_id FROM matches WHERE id=$1', [p1.id])).rows[0].status, 'SUBMITTED');
    assert.equal((await db.query('SELECT count(*)::int AS n FROM result_revisions WHERE match_id=$1', [p1.id])).rows[0].n, 0);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM standings_snapshots WHERE season_id=$1', [s3.id])).rows[0].n, 0);
    assert.equal((await db.query("SELECT count(*)::int AS n FROM outbox_events WHERE aggregate_id=$1 AND event_type='RESULT_CONFIRMED'", [p1.id])).rows[0].n, 0);
    assert.equal((await db.query("SELECT status FROM match_reports WHERE id=$1", [rep3])).rows[0].status, 'SUBMITTED');

    // ---- Knockout: winner advances, reopen is blocked once the next match has started ----
    const k = await f.season(4, 'KNOCKOUT'); const sf = await f.matchOf(k); const repK = await play(k, sf, { home: 1, reporter: org });
    assert.equal((await call(org, 'POST', `matches/${sf.id}/confirm`, { reportId: repK })).body.code, 'SELF_APPROVAL');
    const confK = await ok(call(org2, 'POST', `matches/${sf.id}/confirm`, { reportId: repK })); assert.equal(confK.slotsAdvanced, 1);
    const fin = (await db.query(`SELECT m.id,s.side,s.resolved_team_id FROM matches m JOIN match_slots s ON s.match_id=m.id WHERE s.source_match_id=$1`, [sf.id])).rows[0];
    assert.equal(fin.resolved_team_id, sf.home);
    const impact = await ok(call(org2, 'POST', `matches/${sf.id}/reopen`, { reason: 'check', preview: true })); assert.equal(impact.canReopen, true); assert.equal(impact.dependents.length, 1);
    await db.query('UPDATE matches SET actual_started_at=now() WHERE id=$1', [fin.id]);
    assert.equal((await call(org2, 'POST', `matches/${sf.id}/reopen`, { reason: 'Thử mở lại' })).body.code, 'BRANCH_STARTED');
    await db.query('UPDATE matches SET actual_started_at=NULL WHERE id=$1', [fin.id]);
    await ok(call(org2, 'POST', `matches/${sf.id}/reopen`, { reason: 'Sửa kết quả' }));
    assert.equal((await db.query('SELECT resolved_team_id FROM match_slots WHERE match_id=$1 AND side=$2', [fin.id, fin.side])).rows[0].resolved_team_id, null);

    // ---- Group + knockout: administrative group results resolve A1/A2/B1/B2 into the bracket (FR-25) ----
    const g = await f.season(8, 'GROUP_KNOCKOUT');
    const groupMatches = (await db.query(`SELECT m.id,h.resolved_team_id AS home,a.resolved_team_id AS away FROM matches m JOIN match_slots h ON h.match_id=m.id AND h.side='HOME' JOIN match_slots a ON a.match_id=m.id AND a.side='AWAY' WHERE m.season_id=$1 AND m.group_id IS NOT NULL ORDER BY m.round_no,m.id`, [g.id])).rows;
    assert.equal(groupMatches.length, 12);
    const rank = new Map(g.teams.map((t, i) => [t.id, i])); let last;
    for (const gm of groupMatches) {
      const winner = rank.get(gm.home) > rank.get(gm.away) ? gm.home : gm.away; // higher index always wins -> distinct points
      last = await ok(call(org2, 'POST', `matches/${gm.id}/administrative`, { kind: 'FORFEIT', winnerSeasonTeamId: winner, reason: 'Kết quả thử nghiệm' }), 201);
    }
    assert.equal(last.advancementBlocked.length, 0);
    const semis = (await db.query("SELECT m.label,h.resolved_team_id AS h,a.resolved_team_id AS a FROM matches m JOIN match_slots h ON h.match_id=m.id AND h.side='HOME' JOIN match_slots a ON a.match_id=m.id AND a.side='AWAY' WHERE m.season_id=$1 AND m.label LIKE 'SF%' ORDER BY m.label", [g.id])).rows;
    assert.ok(semis.every(x => x.h && x.a)); assert.equal(new Set(semis.flatMap(x => [x.h, x.a])).size, 4);
  } finally { await f.stop(); }
});
