process.env.COMMUNITY_ENABLED = 'true'; // Explicit opt-in for extension tests.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { start } = require('./fixture.cjs');

const PHONE_A = '0901234501'; const PHONE_B = '0901234502'; const PHONE_C = '0901234503';
const rejectedInput = r => assert.ok(r.status === 400 || r.status === 422, `expected 400/422, got ${r.status}`);

test('EX-06 friendly matchmaking: ownership, one winner under race, consent-based contacts, expiry, and zero effect on official data (real PostgreSQL)', async () => {
  const f = await start(); const { db, call, ok } = f;
  try {
    const day = async n => (await db.query("SELECT ((now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date + $1::int)::text AS d", [n])).rows[0].d;
    const team = async name => (await db.query('INSERT INTO teams(name,search_name) VALUES($1,$2) RETURNING id', [`${name} ${f.tag}`, `${name} ${f.tag}`.toLowerCase()])).rows[0].id;
    const manager = async teamId => { const a = await f.actor(false); await db.query("INSERT INTO role_bindings(user_id,role,scope_type,team_id) VALUES($1,'TEAM_MANAGER','TEAM',$2)", [a.user, teamId]); return a; };
    const [tA, tB, tC, tD] = [await team('Sao Đỏ'), await team('Thiên Long'), await team('Bình Minh'), await team('Hải Âu')];
    const [mA, mB, mC, mD] = [await manager(tA), await manager(tB), await manager(tC), await manager(tD)];
    const stranger = await f.actor(false);
    const invBody = async (teamId, extra = {}) => ({ teamId, area: 'Quận 7', level: 'INTERMEDIATE', windowStart: await day(3), windowEnd: await day(10), notes: 'Đá 7 người, sân cỏ nhân tạo', contactName: 'Anh Chủ Đội', contactPhone: PHONE_A, ...extra });
    const reqBody = async (teamId, extra = {}) => ({ teamId, proposedDate: await day(5), message: 'Đội mình muốn giao lưu', contactName: 'Anh Khách', contactPhone: PHONE_B, shareContact: true, ...extra });
    const accept = (who, inv, req, share = true) => call(who, 'POST', `friendly/invitations/${inv}/requests/${req}/accept`, { shareContact: share });

    // ---- Official data snapshot (a real season with published standings and stats) ----
    const s = await f.season(4); const m1 = await f.matchOf(s);
    const stage = (await db.query('SELECT stage_id FROM matches WHERE id=$1', [m1.id])).rows[0].stage_id;
    await db.query('INSERT INTO season_revisions(season_id,revision_no) VALUES($1,1)', [s.id]);
    await db.query(`INSERT INTO standings_snapshots(season_id,stage_id,published_revision,season_team_id,played,won,drawn,lost,goals_for,goals_against,points,ranking,criteria) VALUES
      ($1,$2,1,$3,1,1,0,0,2,0,3,1,'{}'),($1,$2,1,$4,1,0,0,1,0,2,0,2,'{}')`, [s.id, stage, m1.home, m1.away]);
    await db.query('INSERT INTO player_stats_snapshots(season_id,published_revision,season_player_id,played,goals,assists,yellow_cards,red_cards) VALUES($1,1,$2,1,2,0,0,0)', [s.id, s.byId.get(m1.home).players[9]]);
    await db.query('UPDATE seasons SET published_revision=1,is_public=true WHERE id=$1', [s.id]);
    const official = async () => ({
      standings: await ok(call(null, 'GET', `public/seasons/${s.slug}/standings`)), stats: await ok(call(null, 'GET', `public/seasons/${s.slug}/stats`)),
      rows: (await db.query(`SELECT
        (SELECT count(*)::int FROM matches WHERE season_id=$1) AS matches,
        (SELECT count(*)::int FROM match_events e JOIN matches m ON m.id=e.match_id WHERE m.season_id=$1) AS events,
        (SELECT count(*)::int FROM result_revisions r JOIN matches m ON m.id=r.match_id WHERE m.season_id=$1) AS results,
        (SELECT md5(coalesce(string_agg(x::text,'|' ORDER BY x::text),'')) FROM standings_snapshots x WHERE season_id=$1) AS standings,
        (SELECT md5(coalesce(string_agg(x::text,'|' ORDER BY x::text),'')) FROM player_stats_snapshots x WHERE season_id=$1) AS stats,
        (SELECT md5(coalesce(string_agg(x::text,'|' ORDER BY x::text),'')) FROM matches x WHERE season_id=$1) AS matchrows`, [s.id])).rows[0] });
    const before = await official();
    assert.equal(before.standings.rows.length, 2); assert.equal(before.stats.topScorers.reduce((n, p) => n + p.goals, 0), 2);

    // ---- No path from friendly tables to official tables, even in the schema ----
    const fks = (await db.query("SELECT conrelid::regclass::text AS from_table, confrelid::regclass::text AS to_table FROM pg_constraint WHERE contype='f' AND conrelid::regclass::text LIKE 'friendly_%'")).rows;
    const officialTables = ['matches', 'match_slots', 'match_events', 'result_revisions', 'standings_snapshots', 'player_stats_snapshots', 'season_teams', 'season_players', 'seasons'];
    assert.ok(fks.length >= 6); assert.deepEqual(fks.filter(r => officialTables.includes(r.to_table)), []);

    // ---- Authentication / authorization matrix ----
    assert.equal((await call(null, 'GET', 'friendly/invitations')).status, 401);
    assert.equal((await call(null, 'POST', 'friendly/invitations', await invBody(tA))).status, 401);
    assert.equal((await call(null, 'GET', 'friendly/mine')).status, 401);
    assert.equal((await call(null, 'POST', `friendly/requests/${randomUUID()}/withdraw`)).status, 401);
    assert.equal((await call(stranger, 'POST', 'friendly/invitations', await invBody(tA))).status, 403); // not a manager of the team
    assert.equal((await call(mB, 'POST', 'friendly/invitations', await invBody(tA))).status, 403); // manager of ANOTHER team
    assert.equal((await call(stranger, 'GET', 'friendly/invitations')).status, 403); // browsing is for managers only
    assert.deepEqual(await ok(call(stranger, 'GET', 'friendly/mine')), { invitations: [], requests: [], matches: [] });

    // ---- Validation ----
    const bad = async (extra, code = 422) => assert.equal((await call(mA, 'POST', 'friendly/invitations', await invBody(tA, extra))).status, code, JSON.stringify(extra));
    await bad({ windowStart: await day(-2) }); await bad({ windowEnd: await day(2), windowStart: await day(3) }); await bad({ windowEnd: await day(80), windowStart: await day(3) });
    await bad({ level: 'PRO' }); await bad({ contactPhone: 'abc' }); await bad({ area: 'x' }); await bad({ windowStart: await day(400), windowEnd: await day(401) }); await bad({ price: 5 }, 400);
    await bad({ contactName: '  a' }); await bad({ contactName: '   ' }); await bad({ contactName: ' a ' }); // padded names that are too short once trimmed: 422, never a DB CHECK 500

    // ---- Post, browse (no contact leakage) ----
    const inv = await ok(call(mA, 'POST', 'friendly/invitations', await invBody(tA)), 201); assert.equal(inv.status, 'OPEN');
    const seen = await ok(call(mB, 'GET', 'friendly/invitations')); const listed = seen.invitations.find(i => i.id === inv.id);
    assert.ok(listed); assert.equal(listed.team.id, tA); assert.deepEqual(listed.myRequests, []);
    assert.ok(!JSON.stringify(seen).includes(PHONE_A) && !JSON.stringify(seen).includes('Anh Chủ Đội'), 'browse never shows contacts');
    assert.ok(!(await ok(call(mA, 'GET', 'friendly/invitations'))).invitations.some(i => i.id === inv.id), 'own invitations are not in browse');
    assert.ok((await ok(call(mB, 'GET', 'friendly/invitations?area=qu%E1%BA%ADn'))).invitations.some(i => i.id === inv.id));
    assert.ok(!(await ok(call(mB, 'GET', 'friendly/invitations?area=zzzz'))).invitations.some(i => i.id === inv.id));
    assert.ok(!(await ok(call(mB, 'GET', 'friendly/invitations?level=ADVANCED'))).invitations.some(i => i.id === inv.id));
    assert.equal((await call(mB, 'GET', 'friendly/invitations?level=PRO')).status, 422);
    assert.equal((await ok(call(mB, 'GET', `friendly/invitations?area=${encodeURIComponent('%')}`))).invitations.length, 0, 'LIKE wildcards are escaped');

    // ---- Requests: own invitation, wrong team, outside window, duplicates ----
    assert.equal((await call(mA, 'POST', `friendly/invitations/${inv.id}/requests`, await reqBody(tA))).body.code, 'OWN_INVITATION');
    assert.equal((await call(mA, 'POST', `friendly/invitations/${inv.id}/requests`, await reqBody(tB))).status, 403); // A does not manage B
    assert.equal((await call(stranger, 'POST', `friendly/invitations/${inv.id}/requests`, await reqBody(tB))).status, 403);
    assert.equal((await call(mB, 'POST', `friendly/invitations/${inv.id}/requests`, await reqBody(tB, { proposedDate: await day(20) }))).status, 422);
    assert.equal((await call(mB, 'POST', `friendly/invitations/${inv.id}/requests`, await reqBody(tB, { shareContact: 'yes' }))).status, 422);
    for (const contactName of ['  a', '   ']) assert.equal((await call(mB, 'POST', `friendly/invitations/${inv.id}/requests`, await reqBody(tB, { contactName }))).status, 422, contactName);
    assert.equal((await call(mB, 'POST', `friendly/invitations/${randomUUID()}/requests`, await reqBody(tB))).status, 404);
    const rB = await ok(call(mB, 'POST', `friendly/invitations/${inv.id}/requests`, await reqBody(tB)), 201);
    assert.equal((await call(mB, 'POST', `friendly/invitations/${inv.id}/requests`, await reqBody(tB))).body.code, 'ALREADY_REQUESTED');
    const rC = await ok(call(mC, 'POST', `friendly/invitations/${inv.id}/requests`, await reqBody(tC, { contactPhone: PHONE_C, shareContact: false })), 201);
    assert.deepEqual((await ok(call(mB, 'GET', 'friendly/invitations'))).invitations.find(i => i.id === inv.id).myRequests.map(r => r.id), [rB.id]);
    // before acceptance nobody sees any contact
    const ownerView = await ok(call(mA, 'GET', 'friendly/mine')); const oi = ownerView.invitations.find(i => i.id === inv.id);
    assert.equal(oi.requests.length, 2); assert.ok(oi.requests.every(r => r.contact === null && r.status === 'PENDING')); assert.ok(!JSON.stringify(ownerView).includes(PHONE_B));
    const reqView = await ok(call(mB, 'GET', 'friendly/mine')); assert.equal(reqView.requests[0].ownerContact, null); assert.ok(!JSON.stringify(reqView).includes(PHONE_A));
    // only the owner's managers may decide
    for (const who of [mB, mC, stranger, mD]) assert.equal((await accept(who, inv.id, rB.id)).status, 403);
    assert.equal((await call(mB, 'POST', `friendly/invitations/${inv.id}/requests/${rB.id}/decline`, {})).status, 403);
    assert.equal((await call(mA, 'POST', `friendly/invitations/${inv.id}/requests/${rB.id}/accept`, {})).status, 422); // consent must be explicit
    assert.equal((await accept(mA, inv.id, randomUUID())).status, 404);
    assert.equal((await call(mC, 'POST', `friendly/requests/${rB.id}/withdraw`)).status, 403); // only the requester withdraws

    // ---- Race: simultaneous accepts of two different requests -> exactly one winner ----
    const attempts = await Promise.all([rB.id, rC.id, rB.id, rC.id, rC.id, rB.id].map(r => accept(mA, inv.id, r)));
    const wins = attempts.filter(a => a.status === 200); const losses = attempts.filter(a => a.status === 409);
    assert.equal(wins.length + losses.length, 6, JSON.stringify(attempts.map(a => a.body)));
    assert.ok(losses.every(a => a.body.code === 'INVITATION_NOT_OPEN'));
    const winnerMatches = new Set(wins.map(a => a.body.matchId)); assert.equal(winnerMatches.size, 1); assert.equal(wins.filter(a => !a.body.duplicate).length, 1);
    const winnerReq = wins[0].body.requestId; assert.ok([rB.id, rC.id].includes(winnerReq)); const loserReq = winnerReq === rB.id ? rC.id : rB.id;
    const st = (await db.query('SELECT status,matched_request_id,contact_shared FROM friendly_invitations WHERE id=$1', [inv.id])).rows[0];
    assert.equal(st.status, 'MATCHED'); assert.equal(st.matched_request_id, winnerReq); assert.equal(st.contact_shared, true);
    assert.deepEqual((await db.query('SELECT status FROM friendly_requests WHERE invitation_id=$1 ORDER BY status', [inv.id])).rows.map(r => r.status), ['ACCEPTED', 'DECLINED']);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM friendly_matches WHERE invitation_id=$1', [inv.id])).rows[0].n, 1);
    await assert.rejects(db.query("UPDATE friendly_requests SET status='ACCEPTED' WHERE id=$1", [loserReq]), /friendly_one_accepted/, 'the database itself refuses a second winner');
    const replay = await ok(accept(mA, inv.id, winnerReq)); assert.equal(replay.duplicate, true); assert.equal(replay.matchId, [...winnerMatches][0]);
    assert.equal((await accept(mA, inv.id, loserReq)).body.code, 'INVITATION_NOT_OPEN');
    assert.equal((await call(mD, 'POST', `friendly/invitations/${inv.id}/requests`, await reqBody(tD))).body.code, 'INVITATION_NOT_OPEN');
    assert.equal((await call(mA, 'POST', `friendly/invitations/${inv.id}/cancel`, {})).body.code, 'INVITATION_NOT_OPEN'); // a matched invitation cannot be cancelled
    assert.equal((await call(mA, 'POST', `friendly/invitations/${inv.id}/requests/${winnerReq}/decline`, {})).body.code, 'REQUEST_NOT_PENDING');
    assert.equal((await ok(call(mA, 'POST', `friendly/invitations/${inv.id}/requests/${loserReq}/decline`, {}))).duplicate, true); // auto-declined loser: idempotent

    // ---- Contacts follow consent + role ----
    const winnerMgr = winnerReq === rB.id ? mB : mC; const loserMgr = winnerReq === rB.id ? mC : mB; const winnerPhone = winnerReq === rB.id ? PHONE_B : PHONE_C; const winnerConsented = winnerReq === rB.id;
    const wView = await ok(call(winnerMgr, 'GET', 'friendly/mine')); const wm = wView.matches[0];
    assert.equal(wm.myRole, 'GUEST'); assert.equal(wm.official, false); assert.deepEqual(wm.contact, { name: 'Anh Chủ Đội', phone: PHONE_A }); // the owner consented when accepting
    assert.deepEqual(wView.requests[0].ownerContact, { name: 'Anh Chủ Đội', phone: PHONE_A });
    const oView = await ok(call(mA, 'GET', 'friendly/mine')); const om = oView.matches.find(m => m.id === wm.id); assert.equal(om.myRole, 'HOST');
    if (winnerConsented) assert.deepEqual(om.contact, { name: 'Anh Khách', phone: PHONE_B });
    else { assert.equal(om.contact, null); assert.ok(!JSON.stringify(oView).includes(winnerPhone), 'requester did not consent: owner never sees the number'); }
    const lView = await ok(call(loserMgr, 'GET', 'friendly/mine')); assert.deepEqual(lView.matches, []); assert.ok(!JSON.stringify(lView).includes(PHONE_A), 'a declined team never gets the contact');
    assert.ok(!JSON.stringify(await ok(call(mD, 'GET', 'friendly/mine'))).includes(PHONE_A));
    // Explicit refusal: owner accepts WITHOUT consent -> requester sees nothing; a requester who did not consent stays hidden from the owner
    const inv2 = await ok(call(mA, 'POST', 'friendly/invitations', await invBody(tA, { contactPhone: '0911111111' })), 201);
    const r2 = await ok(call(mD, 'POST', `friendly/invitations/${inv2.id}/requests`, await reqBody(tD, { contactPhone: '0922222222', shareContact: false })), 201);
    await ok(accept(mA, inv2.id, r2.id, false));
    const d2 = await ok(call(mD, 'GET', 'friendly/mine')); const a2 = await ok(call(mA, 'GET', 'friendly/mine'));
    assert.equal(d2.matches[0].contact, null); assert.equal(d2.requests[0].ownerContact, null); assert.ok(!JSON.stringify(d2).includes('0911111111'));
    assert.equal(a2.matches.find(m => m.guest.id === tD).contact, null); assert.ok(!JSON.stringify(a2).includes('0922222222'));

    // ---- Cancel, decline, withdraw, expiry ----
    const inv3 = await ok(call(mA, 'POST', 'friendly/invitations', await invBody(tA)), 201);
    const r3 = await ok(call(mB, 'POST', `friendly/invitations/${inv3.id}/requests`, await reqBody(tB)), 201);
    assert.equal((await call(mB, 'POST', `friendly/invitations/${inv3.id}/cancel`, {})).status, 403);
    assert.equal((await ok(call(mA, 'POST', `friendly/invitations/${inv3.id}/cancel`, { reason: 'Đổi lịch' }))).status, 'CANCELLED');
    assert.equal((await ok(call(mA, 'POST', `friendly/invitations/${inv3.id}/cancel`, {}))).duplicate, true);
    assert.equal((await db.query('SELECT status FROM friendly_requests WHERE id=$1', [r3.id])).rows[0].status, 'EXPIRED');
    assert.equal((await call(mC, 'POST', `friendly/invitations/${inv3.id}/requests`, await reqBody(tC))).body.code, 'INVITATION_NOT_OPEN');
    assert.equal((await accept(mA, inv3.id, r3.id)).body.code, 'INVITATION_NOT_OPEN');
    const inv4 = await ok(call(mA, 'POST', 'friendly/invitations', await invBody(tA)), 201);
    const r4b = await ok(call(mB, 'POST', `friendly/invitations/${inv4.id}/requests`, await reqBody(tB)), 201); const r4c = await ok(call(mC, 'POST', `friendly/invitations/${inv4.id}/requests`, await reqBody(tC)), 201);
    assert.equal((await ok(call(mA, 'POST', `friendly/invitations/${inv4.id}/requests/${r4b.id}/decline`, { reason: 'Lệch trình' }))).status, 'DECLINED');
    assert.equal((await ok(call(mA, 'POST', `friendly/invitations/${inv4.id}/requests/${r4b.id}/decline`, {}))).duplicate, true);
    assert.equal((await ok(call(mC, 'POST', `friendly/requests/${r4c.id}/withdraw`))).status, 'WITHDRAWN');
    assert.equal((await accept(mA, inv4.id, r4c.id)).body.code, 'REQUEST_NOT_PENDING');
    assert.equal((await call(mB, 'POST', `friendly/invitations/${inv4.id}/requests`, await reqBody(tB))).body.code, 'ALREADY_REQUESTED'); // a declined team cannot spam again
    assert.equal((await db.query('SELECT status FROM friendly_invitations WHERE id=$1', [inv4.id])).rows[0].status, 'OPEN');
    // expiry: the window ends -> invitation and pending requests expire, nothing can be accepted any more
    const past = "UPDATE friendly_invitations SET window_start=window_start-30, window_end=(now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date-1 WHERE id=$1";
    await db.query(past, [inv4.id]); await ok(call(mA, 'GET', 'friendly/mine'));
    assert.equal((await db.query('SELECT status,close_reason FROM friendly_invitations WHERE id=$1', [inv4.id])).rows[0].status, 'EXPIRED');
    assert.ok(!(await ok(call(mB, 'GET', 'friendly/invitations'))).invitations.some(i => i.id === inv4.id));
    const inv5 = await ok(call(mA, 'POST', 'friendly/invitations', await invBody(tA)), 201); const r5 = await ok(call(mB, 'POST', `friendly/invitations/${inv5.id}/requests`, await reqBody(tB)), 201);
    await db.query(past, [inv5.id]);
    assert.equal((await accept(mA, inv5.id, r5.id)).body.code, 'INVITATION_NOT_OPEN');
    assert.equal((await db.query('SELECT status FROM friendly_requests WHERE id=$1', [r5.id])).rows[0].status, 'EXPIRED');
    // per-team cap on open invitations
    for (let i = 0; i < 5; i++) await ok(call(mD, 'POST', 'friendly/invitations', await invBody(tD)), 201);
    assert.equal((await call(mD, 'POST', 'friendly/invitations', await invBody(tD))).body.code, 'TOO_MANY_OPEN_INVITATIONS');
    // garbage never causes a 5xx
    for (const body of [null, [], 'x', { teamId: 5 }, { teamId: tA, windowStart: {} }]) assert.ok((await call(mA, 'POST', 'friendly/invitations', body)).status < 500);
    rejectedInput(await call(mA, 'POST', 'friendly/invitations/not-a-uuid/requests', {}));

    // ---- Friendly matches never touch official data ----
    assert.equal((await db.query('SELECT count(*)::int AS n FROM friendly_matches WHERE invitation_id=ANY($1::uuid[])', [[inv.id, inv2.id]])).rows[0].n, 2);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM friendly_matches WHERE official')).rows[0].n, 0);
    await assert.rejects(db.query('UPDATE friendly_matches SET official=true WHERE id=$1', [wm.id]), /check/i);
    assert.deepEqual(await official(), before, 'standings, stats, matches, events and results are unchanged');
  } finally { await f.stop(); }
});

test('EX-07 award voting: eligibility, one ballot per account under parallel submits, deadline, privacy, advisory results (real PostgreSQL)', async () => {
  const f = await start(); const { db, call, ok, org } = f;
  try {
    const voter = async () => f.actor(false);
    const inFuture = ms => new Date(Date.now() + ms).toISOString();
    const s = await f.season(4); const m1 = await f.matchOf(s);
    await f.submitBoth(s, m1); await db.query("UPDATE matches SET status='FINISHED' WHERE id=$1", [m1.id]); await db.query('UPDATE seasons SET is_public=true WHERE id=$1', [s.id]);
    const H = s.byId.get(m1.home).players; const A = s.byId.get(m1.away).players;
    const idle = s.teams.find(t => t.id !== m1.home && t.id !== m1.away); // never played: its players are not eligible
    const body = (extra = {}) => ({ seasonId: s.id, title: 'Cầu thủ xuất sắc mùa', category: 'Cầu thủ xuất sắc', candidateType: 'PLAYER', candidateIds: [H[8], H[9], A[8]], closesAt: inFuture(3_600_000), ...extra });
    const detail = async (who, id) => ok(call(who, 'GET', `award-polls/${id}`));
    const vote = (who, id, candidateId) => call(who, 'POST', `award-polls/${id}/vote`, { candidateId });

    // ---- Authorization + validation ----
    const stranger = await voter(); const manager = await voter();
    await db.query("INSERT INTO role_bindings(user_id,role,scope_type,team_id) VALUES($1,'TEAM_MANAGER','TEAM',$2)", [manager.user, idle.teamId]);
    assert.equal((await call(null, 'POST', 'award-polls', body())).status, 401);
    assert.equal((await call(stranger, 'POST', 'award-polls', body())).status, 403);
    assert.equal((await call(manager, 'POST', 'award-polls', body())).status, 403);
    assert.equal((await call(null, 'GET', 'award-polls')).status, 401);
    assert.equal((await call(stranger, 'GET', `award-polls/candidates?seasonId=${s.id}`)).status, 403);
    const elig = await ok(call(org, 'GET', `award-polls/candidates?seasonId=${s.id}&type=PLAYER`)); const eligIds = elig.candidates.map(c => c.id);
    assert.equal(eligIds.length, 28); assert.ok(eligIds.includes(H[0]) && !eligIds.includes(idle.players[0]));
    assert.equal((await ok(call(org, 'GET', `award-polls/candidates?seasonId=${s.id}&type=TEAM`))).candidates.length, 4);
    const refused = async (extra, status, code) => { const r = await call(org, 'POST', 'award-polls', body(extra)); assert.equal(r.status, status, JSON.stringify(extra) + JSON.stringify(r.body)); if (code) assert.equal(r.body.code, code); };
    await refused({ candidateIds: [H[8], idle.players[0]] }, 422, 'INELIGIBLE_CANDIDATE'); // roster player without an appearance
    await refused({ candidateIds: [H[8], randomUUID()] }, 422, 'INELIGIBLE_CANDIDATE');
    await refused({ candidateIds: [H[8]] }, 422); await refused({ candidateIds: [H[8], H[8]] }, 422);
    await refused({ closesAt: inFuture(-1000) }, 422); await refused({ closesAt: inFuture(5_000) }, 422); await refused({ closesAt: inFuture(100 * 86_400_000) }, 422); await refused({ closesAt: '2030-01-01' }, 422);
    await refused({ candidateType: 'REFEREE' }, 422); await refused({ resultsVisibility: 'ALWAYS' }, 422); await refused({ prize: 'x' }, 400);
    const other = await f.season(4); await refused({ candidateType: 'TEAM', candidateIds: [other.teams[0].id, m1.home] }, 422, 'INELIGIBLE_CANDIDATE'); // a team of ANOTHER season
    const teamPoll = await ok(call(org, 'POST', 'award-polls', body({ candidateType: 'TEAM', category: 'Đội đẹp nhất', candidateIds: [idle.id, m1.home] })), 201); // every team of the season is eligible

    // ---- Create + read ----
    const poll = await ok(call(org, 'POST', 'award-polls', body()), 201); assert.match(poll.advisoryNotice, /không thay thế quyết định giải thưởng chuyên môn/);
    const d0 = await detail(stranger, poll.id); assert.equal(d0.status, 'OPEN'); assert.equal(d0.canVote, true); assert.equal(d0.candidates.length, 3); assert.equal(d0.results.visible, false); assert.equal(d0.myBallot, null); assert.equal(d0.organizer, false);
    assert.equal((await detail(org, poll.id)).organizer, true);
    assert.ok((await ok(call(stranger, 'GET', `award-polls?seasonId=${s.id}`))).polls.some(p => p.id === poll.id));
    const cand = d0.candidates.map(c => c.id);
    assert.equal((await call(stranger, 'GET', `award-polls/${randomUUID()}`)).status, 404); rejectedInput(await call(stranger, 'GET', 'award-polls/nope'));
    const tpd = await detail(stranger, teamPoll.id); assert.equal(tpd.candidateType, 'TEAM'); assert.equal(tpd.candidates.length, 2);

    // ---- Voting: eligibility of voter and candidate ----
    assert.equal((await vote(null, poll.id, cand[0])).status, 401);
    const unverified = await voter(); await db.query('UPDATE users SET email_verified_at=NULL WHERE id=$1', [unverified.user]);
    const uv = await vote(unverified, poll.id, cand[0]); assert.equal(uv.status, 403); assert.equal(uv.body.code, 'EMAIL_NOT_VERIFIED');
    const other2 = await ok(call(org, 'POST', 'award-polls', body({ candidateIds: [H[1], H[2]] })), 201); const foreignCand = (await detail(org, other2.id)).candidates[0].id;
    assert.equal((await vote(stranger, poll.id, foreignCand)).body.code, 'INELIGIBLE_CANDIDATE'); // a candidate of ANOTHER poll
    assert.equal((await vote(stranger, poll.id, randomUUID())).status, 422); rejectedInput(await vote(stranger, poll.id, 'x'));
    assert.equal((await call(stranger, 'POST', `award-polls/${poll.id}/vote`, { candidateId: cand[0], extra: 1 })).status, 400);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM award_ballots WHERE poll_id=$1', [poll.id])).rows[0].n, 0);
    // a player may not vote for himself
    const playerUser = await voter(); const pl = (await db.query('SELECT player_id FROM season_players WHERE id=$1', [H[8]])).rows[0].player_id; await db.query('UPDATE players SET user_id=$1 WHERE id=$2', [playerUser.user, pl]);
    const selfCand = (await db.query('SELECT id FROM award_poll_candidates WHERE poll_id=$1 AND season_player_id=$2', [poll.id, H[8]])).rows[0].id;
    assert.equal((await vote(playerUser, poll.id, selfCand)).body.code, 'SELF_VOTE');

    // ---- One ballot per account: idempotent replay, change rejected, parallel submits ----
    const v1 = await voter(); const first = await ok(vote(v1, poll.id, cand[0]), 201); assert.equal(first.duplicate, false);
    const again = await ok(vote(v1, poll.id, cand[0])); assert.equal(again.ballotId, first.ballotId); assert.equal(again.duplicate, true);
    const change = await vote(v1, poll.id, cand[1]); assert.equal(change.status, 409); assert.equal(change.body.code, 'ALREADY_VOTED');
    const v2 = await voter(); const same = await Promise.all(Array.from({ length: 12 }, () => vote(v2, poll.id, cand[1])));
    assert.ok(same.every(r => r.status === 200 || r.status === 201), JSON.stringify(same.map(r => r.body))); assert.equal(same.filter(r => r.status === 201).length, 1);
    assert.equal(new Set(same.map(r => r.body.ballotId)).size, 1);
    const v3 = await voter(); const mixed = await Promise.all(Array.from({ length: 9 }, (_, i) => vote(v3, poll.id, cand[i % 3])));
    const accepted = mixed.filter(r => r.status === 200 || r.status === 201); assert.ok(mixed.every(r => [200, 201, 409].includes(r.status)), JSON.stringify(mixed.map(r => r.body)));
    assert.equal(new Set(accepted.map(r => r.body.candidateId)).size, 1, 'only one choice can ever win'); assert.equal(accepted.filter(r => r.status === 201).length, 1);
    assert.ok(mixed.filter(r => r.status === 409).every(r => r.body.code === 'ALREADY_VOTED'));
    for (const u of [v1, v2, v3]) assert.equal((await db.query('SELECT count(*)::int AS n FROM award_ballots WHERE poll_id=$1 AND voter_id=$2', [poll.id, u.user])).rows[0].n, 1);
    // the database constraint itself (independent of the service) and ballot immutability
    await assert.rejects(db.query('INSERT INTO award_ballots(poll_id,voter_id,candidate_id) VALUES($1,$2,$3)', [poll.id, v1.user, cand[2]]), /award_ballots_poll_id_voter_id_key/);
    await assert.rejects(db.query('UPDATE award_ballots SET candidate_id=$2 WHERE poll_id=$1', [poll.id, cand[2]]), /IMMUTABLE_RECORD/);
    await assert.rejects(db.query('DELETE FROM award_ballots WHERE poll_id=$1', [poll.id]), /IMMUTABLE_RECORD/);
    const v4 = await voter(); const v5 = await voter(); const v6 = await voter();
    await ok(vote(v4, poll.id, cand[0]), 201); await ok(vote(v5, poll.id, cand[0]), 201); await ok(vote(v6, poll.id, cand[2]), 201);
    // 6 ballots: v1,v4,v5 -> cand0; v2 -> cand1; v6 -> cand2; v3 -> its single accepted choice
    const expected = { [cand[0]]: 3, [cand[1]]: 1, [cand[2]]: 1 }; expected[accepted[0].body.candidateId] += 1;

    // ---- Hidden results must not leak the live ranking through the candidate order ----
    const orderPoll = await ok(call(org, 'POST', 'award-polls', body({ candidateIds: [H[3], H[4], H[5]] })), 201);
    const order0 = (await detail(stranger, orderPoll.id)).candidates.map(c => c.id);
    const last = order0[order0.length - 1];
    await ok(vote(await voter(), orderPoll.id, last), 201); await ok(vote(await voter(), orderPoll.id, last), 201);
    const orderAfter = await detail(stranger, orderPoll.id);
    assert.equal(orderAfter.results.visible, false); assert.deepEqual(orderAfter.candidates.map(c => c.id), order0, 'candidate order must not follow the hidden vote counts');
    // ---- Privacy: no endpoint reveals who voted what; aggregates only after close ----
    const own = await detail(v1, poll.id); assert.deepEqual(own.myBallot, { id: first.ballotId, candidateId: cand[0] }); assert.equal(own.canVote, false);
    assert.equal(own.results.visible, false); assert.deepEqual(own.results.tally, []); assert.equal(own.results.ballots, null);
    const orgOpen = await detail(org, poll.id); assert.equal(orgOpen.results.visible, false); assert.equal(orgOpen.results.ballots, 6); assert.deepEqual(orgOpen.results.tally, []); assert.equal(orgOpen.myBallot, null);
    const voters = [v1, v2, v3, v4, v5, v6, playerUser, unverified].map(v => v.user);
    const seenByOthers = [await detail(stranger, poll.id), orgOpen, await ok(call(org, 'GET', `award-polls/${poll.id}/log`)), await ok(call(stranger, 'GET', 'award-polls'))];
    for (const view of seenByOthers) for (const u of voters) assert.ok(!JSON.stringify(view).includes(u), 'a voter id never appears in a response seen by someone else');
    assert.ok(!JSON.stringify(seenByOthers[0]).includes(first.ballotId));
    for (const p of ['ballots', 'votes']) assert.equal((await call(org, 'GET', `award-polls/${poll.id}/${p}`)).status, 404);
    assert.equal((await call(stranger, 'GET', `award-polls/${poll.id}/log`)).status, 403);
    // LIVE-configured poll: aggregated counts while open, still no individual choices
    const live = await ok(call(org, 'POST', 'award-polls', body({ resultsVisibility: 'LIVE', candidateIds: [H[8], H[9]] })), 201); const liveC = (await detail(org, live.id)).candidates;
    await ok(vote(v1, live.id, liveC[0].id), 201); await ok(vote(v2, live.id, liveC[0].id), 201); await ok(vote(v3, live.id, liveC[1].id), 201);
    const lv = await detail(stranger, live.id); assert.equal(lv.results.visible, true); assert.equal(lv.results.final, false); assert.equal(lv.results.ballots, 3); assert.deepEqual(lv.results.tally.map(t => t.votes), [2, 1]); assert.equal(lv.myBallot, null);

    // ---- Close: results aggregated, advisory, voting stops, idempotent ----
    assert.equal((await call(stranger, 'POST', `award-polls/${poll.id}/close`, {})).status, 403);
    assert.equal((await call(v1, 'POST', `award-polls/${poll.id}/cancel`, {})).status, 403);
    const closed = await ok(call(org, 'POST', `award-polls/${poll.id}/close`, { reason: 'Hết hạn bình chọn' })); assert.equal(closed.status, 'CLOSED'); assert.equal(closed.duplicate, false);
    assert.equal((await ok(call(org, 'POST', `award-polls/${poll.id}/close`, {}))).duplicate, true);
    const fin = await detail(stranger, poll.id); assert.equal(fin.status, 'CLOSED'); assert.equal(fin.canVote, false); assert.equal(fin.results.visible, true); assert.equal(fin.results.final, true); assert.equal(fin.results.ballots, 6);
    for (const c of cand) assert.equal(fin.results.tally.find(t => t.candidateId === c).votes, expected[c]);
    assert.equal(fin.results.tally.reduce((n, t) => n + t.votes, 0), fin.results.ballots); assert.match(fin.advisoryNotice, /không thay thế quyết định giải thưởng chuyên môn/);
    assert.ok(fin.results.tally.every((t, i, a) => i === 0 || a[i - 1].votes >= t.votes));
    const late = await vote(await voter(), poll.id, cand[0]); assert.equal(late.status, 409); assert.equal(late.body.code, 'POLL_CLOSED');
    assert.equal((await call(org, 'POST', `award-polls/${poll.id}/cancel`, {})).body.code, 'POLL_CLOSED');
    const log = (await ok(call(org, 'GET', `award-polls/${poll.id}/log`))).entries; assert.deepEqual(log.map(e => e.event), ['CREATED', 'CLOSED']);
    assert.equal(log[1].aggregate.ballots, 6); assert.ok(log[1].aggregate.tally.every(t => Object.keys(t).sort().join() === 'candidateId,votes'));
    assert.equal((await db.query("SELECT count(*)::int AS n FROM audit_logs WHERE object_id=$1 AND action IN ('AWARD_POLL_CREATED','AWARD_POLL_CLOSED')", [poll.id])).rows[0].n, 2);
    // advisory: results are never turned into a prize record; the only award tables are the poll's own
    const awardTables = (await db.query("SELECT table_name FROM information_schema.tables WHERE table_schema='public' AND (table_name ILIKE '%prize%' OR table_name ILIKE '%award%') ORDER BY 1")).rows.map(r => r.table_name);
    assert.deepEqual(awardTables, ['award_ballots', 'award_poll_candidates', 'award_poll_log', 'award_polls']);

    // ---- Deadline enforced server-side inside the voting transaction ----
    const timed = await ok(call(org, 'POST', 'award-polls', body({ candidateIds: [H[8], H[9]] })), 201); const tc = (await detail(org, timed.id)).candidates;
    const early = await voter(); await ok(vote(early, timed.id, tc[0].id), 201);
    await db.query("UPDATE award_polls SET closes_at=created_at+interval '1 millisecond' WHERE id=$1", [timed.id]); // the deadline has passed; the status column still says OPEN
    const missed = await vote(await voter(), timed.id, tc[0].id); assert.equal(missed.status, 409); assert.equal(missed.body.code, 'POLL_CLOSED');
    assert.equal((await vote(early, timed.id, tc[0].id)).status, 409); // even a replay after the deadline is refused
    const after = await detail(stranger, timed.id); assert.equal(after.status, 'CLOSED'); assert.equal(after.closeReason, 'DEADLINE'); assert.equal(after.results.visible, true); assert.equal(after.results.ballots, 1);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM award_ballots WHERE poll_id=$1', [timed.id])).rows[0].n, 1);
    assert.deepEqual((await ok(call(org, 'GET', `award-polls/${timed.id}/log`))).entries.map(e => e.event), ['CREATED', 'DEADLINE_REACHED']);
    assert.equal((await ok(call(org, 'POST', `award-polls/${timed.id}/close`, {}))).duplicate, true);
    // race: votes racing an organizer close never leave a ballot the final tally does not count
    const racing = await ok(call(org, 'POST', 'award-polls', body({ candidateIds: [H[8], H[9]] })), 201); const rc = (await detail(org, racing.id)).candidates; const racers = await Promise.all(Array.from({ length: 6 }, () => voter()));
    const calls = racers.map(r => vote(r, racing.id, rc[0].id)); const closer = call(org, 'POST', `award-polls/${racing.id}/close`, {});
    const raced = await Promise.all(calls); await closer;
    const stored = (await db.query('SELECT count(*)::int AS n FROM award_ballots WHERE poll_id=$1', [racing.id])).rows[0].n;
    assert.ok(raced.every(r => [201, 409].includes(r.status))); assert.equal(stored, raced.filter(r => r.status === 201).length); assert.equal((await detail(org, racing.id)).results.ballots, stored);

    // ---- Cancel + private seasons ----
    const cancelled = await ok(call(org, 'POST', 'award-polls', body({ candidateIds: [H[8], H[9]] })), 201); const cc = (await detail(org, cancelled.id)).candidates;
    await ok(vote(v1, cancelled.id, cc[0].id), 201);
    assert.equal((await ok(call(org, 'POST', `award-polls/${cancelled.id}/cancel`, { reason: 'Nhầm danh sách' }))).status, 'CANCELLED');
    assert.equal((await vote(v2, cancelled.id, cc[0].id)).body.code, 'POLL_CANCELLED');
    const cd = await detail(stranger, cancelled.id); assert.equal(cd.status, 'CANCELLED'); assert.equal(cd.results.visible, false); assert.equal((await detail(org, cancelled.id)).results.ballots, null);
    await db.query('UPDATE seasons SET is_public=false WHERE id=$1', [s.id]);
    assert.equal((await call(stranger, 'GET', `award-polls/${poll.id}`)).status, 404); assert.equal((await vote(stranger, racing.id, rc[0].id)).status, 404);
    assert.ok(!(await ok(call(stranger, 'GET', 'award-polls'))).polls.some(p => p.season.id === s.id)); assert.ok((await ok(call(org, 'GET', 'award-polls'))).polls.some(p => p.id === poll.id));
  } finally { await f.stop(); }
});
