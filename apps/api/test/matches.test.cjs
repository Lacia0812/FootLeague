const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { start } = require('./fixture.cjs');

test('P10 match centre: phases, idempotent events, replay-validated corrections, pause, extra time and shootout (real PostgreSQL)', async () => {
  const f = await start(); const { db, call, ok, org } = f;
  try {
    const stranger = await f.actor(false);
    const s = await f.season(4); const m = await f.matchOf(s); const H = s.byId.get(m.home).players; const A = s.byId.get(m.away).players;
    const cmd = (a, command, v, extra = {}) => call(a, 'POST', `matches/${m.id}/commands`, { command, expectedLiveVersion: v, ...extra });
    const live = async () => ok(call(org, 'GET', `matches/${m.id}/live`));
    const ev = (body) => call(org, 'POST', `matches/${m.id}/events`, { clientEventId: randomUUID(), ...body });

    // Kick-off needs both lineups; strangers and stale versions are refused.
    assert.equal((await cmd(stranger, 'KICK_OFF', 0)).status, 403);
    assert.equal((await cmd(org, 'KICK_OFF', 0)).body.code, 'LINEUP_NOT_READY');
    await f.submitBoth(s, m);
    assert.equal((await cmd(org, 'KICK_OFF', 5)).body.code, 'STALE_MATCH_VERSION');
    assert.equal((await cmd(org, 'END_FIRST_HALF', 0)).body.code, 'INVALID_TRANSITION');
    const kick = await ok(cmd(org, 'KICK_OFF', 0, { clientCommandId: randomUUID() })); assert.equal(kick.phase, 'FIRST_HALF'); assert.equal(kick.liveVersion, 1);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM lineup_revisions WHERE match_id=$1 AND locked_at IS NOT NULL', [m.id])).rows[0].n, 2);
    assert.ok((await db.query('SELECT actual_started_at FROM matches WHERE id=$1', [m.id])).rows[0].actual_started_at);
    // A referee bound to the match may operate; the same user without the binding may not.
    const ref = await f.actor(false); assert.equal((await call(ref, 'GET', `matches/${m.id}/live`)).status, 403);
    await db.query("INSERT INTO role_bindings(user_id,role,scope_type,match_id) VALUES($1,'REFEREE','MATCH',$2)", [ref.user, m.id]); assert.equal((await call(ref, 'GET', `matches/${m.id}/live`)).status, 200);
    assert.ok((await ok(call(ref, 'GET', 'me/matches'))).matches.some(x => x.id === m.id && x.task === 'REFEREE')); assert.equal((await ok(call(stranger, 'GET', 'me/matches'))).matches.length, 0);
    await db.query("UPDATE seasons SET is_public=true WHERE id=$1", [s.id]); const pub0 = await ok(call(null, "GET", `public/matches/${m.id}/live`)); assert.ok(pub0.homeName && pub0.awayName); await db.query("UPDATE seasons SET is_public=false WHERE id=$1", [s.id]);

    // TC-14: ten identical submissions create one event and one version bump.
    const cid = randomUUID(); const before = (await live()).liveVersion;
    const rs = await Promise.all(Array.from({ length: 10 }, () => call(ref, 'POST', `matches/${m.id}/events`, { clientEventId: cid, type: 'GOAL', seasonPlayerId: H[8], relatedPlayerId: H[9], minute: 10 })));
    assert.deepEqual(rs.map(r => r.status).sort(), [200, 200, 200, 200, 200, 200, 200, 200, 200, 201]);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM match_events WHERE match_id=$1 AND client_event_id=$2', [m.id, cid])).rows[0].n, 1);
    let st = await live(); assert.equal(st.liveVersion, before + 1); assert.deepEqual(st.score.regular, { home: 1, away: 0 }); assert.equal(st.official, false);
    const goalId = st.events[0].id;

    // Illegal events are rejected and leave no trace.
    assert.equal((await ev({ type: 'GOAL', seasonPlayerId: H[12], minute: 12 })).body.code, 'PLAYER_NOT_ON_PITCH'); // unused substitute
    assert.equal((await ev({ type: 'GOAL', seasonPlayerId: randomUUID(), minute: 12 })).body.code, 'PLAYER_NOT_IN_LINEUP');
    assert.equal((await ev({ type: 'SUBSTITUTION', seasonPlayerId: H[7], relatedPlayerId: H[8], minute: 20 })).body.code, 'SUBSTITUTE_UNAVAILABLE');
    assert.equal((await ev({ type: 'ASSIST', seasonPlayerId: H[7], minute: 20 })).body.code, 'USE_RELATED_PLAYER');
    assert.equal((await db.query('SELECT count(*)::int AS n FROM match_events WHERE match_id=$1', [m.id])).rows[0].n, 1);

    // TC-17: two yellows = one dismissal, fair play 3, no extra red; further cards are refused.
    await ok(ev({ type: 'YELLOW_CARD', seasonPlayerId: A[4], minute: 15 }), 201); await ok(ev({ type: 'YELLOW_CARD', seasonPlayerId: A[4], minute: 30 }), 201);
    st = await live(); assert.equal(st.fairPlay.away, 3); assert.equal(st.onPitch.away.length, 10);
    assert.equal((await ev({ type: 'RED_CARD', seasonPlayerId: A[4], minute: 31 })).body.code, 'PLAYER_SENT_OFF');
    // Substitution then a goal by the player who left is illegal (TC-15); correction of the substitution is validated atomically.
    await ok(ev({ type: 'GOAL', seasonPlayerId: H[6], minute: 20 }), 201);
    const sub = await ok(ev({ type: 'SUBSTITUTION', seasonPlayerId: H[6], relatedPlayerId: H[11], minute: 30 }), 201);
    assert.equal((await ev({ type: 'GOAL', seasonPlayerId: H[6], minute: 35 })).body.code, 'PLAYER_NOT_ON_PITCH');
    const revBefore = (await db.query('SELECT count(*)::int AS n FROM event_revisions')).rows[0].n; const v0 = (await live()).liveVersion;
    const bad = await call(org, 'PATCH', `matches/${m.id}/events/${sub.eventId}`, { action: 'CORRECT', changes: { minute: 15 }, reason: 'Sai phút', expectedLiveVersion: v0 });
    assert.equal(bad.status, 422); assert.equal(bad.body.code, 'PLAYER_NOT_ON_PITCH');
    assert.equal((await db.query('SELECT count(*)::int AS n FROM event_revisions')).rows[0].n, revBefore); assert.equal((await live()).liveVersion, v0);
    assert.equal((await call(org, 'PATCH', `matches/${m.id}/events/${sub.eventId}`, { action: 'VOID', reason: 'x' })).status, 422); // expectedLiveVersion required
    // Cancelling a goal rebuilds the score from the effective timeline; the original row and its audit remain.
    const voided = await ok(call(org, 'PATCH', `matches/${m.id}/events/${goalId}`, { action: 'VOID', reason: 'Bàn không hợp lệ', expectedLiveVersion: v0 }));
    assert.deepEqual(voided.score.regular, { home: 1, away: 0 }); // only H[6]'s goal remains
    assert.equal((await db.query('SELECT count(*)::int AS n FROM match_events WHERE id=$1', [goalId])).rows[0].n, 1);
    assert.equal((await db.query("SELECT count(*)::int AS n FROM audit_logs WHERE object_id=$1 AND action='MATCH_EVENT_VOIDED'", [m.id])).rows[0].n, 1);
    assert.equal((await call(org, 'PATCH', `matches/${m.id}/events/${goalId}`, { action: 'VOID', reason: 'again', expectedLiveVersion: voided.liveVersion })).body.code, 'EVENT_VOIDED');
    await assert.rejects(db.query("UPDATE match_events SET minute=1 WHERE id=$1", [goalId]), /IMMUTABLE_RECORD/);

    // Pause blocks events; resume continues; the phase machine is enforced.
    let v = (await live()).liveVersion;
    await ok(cmd(org, 'PAUSE', v)); assert.equal((await ev({ type: 'YELLOW_CARD', seasonPlayerId: H[2], minute: 40 })).body.code, 'MATCH_PAUSED'); v = (await live()).liveVersion;
    assert.equal((await cmd(org, 'END_FIRST_HALF', v)).body.code, 'MATCH_PAUSED'); await ok(cmd(org, 'RESUME', v));
    v = (await live()).liveVersion; await ok(cmd(org, 'END_FIRST_HALF', v)); v++;
    const ht = await ok(ev({ type: 'SUBSTITUTION', seasonPlayerId: H[5], relatedPlayerId: H[12], minute: 99 }), 201); assert.ok(ht.eventId); // half-time change, minute normalised
    assert.equal((await ev({ type: 'GOAL', seasonPlayerId: H[1], minute: 45 })).body.code, 'MATCH_NOT_LIVE'); // no goals at the interval
    v = (await live()).liveVersion; await ok(cmd(org, 'START_SECOND_HALF', v)); v++;
    await ok(cmd(org, 'END_REGULAR_TIME', v)); st = await live(); assert.equal(st.status, 'FINISHED'); assert.equal(st.phase, 'ENDED');
    assert.equal((await ev({ type: 'GOAL', seasonPlayerId: H[1], minute: 90 })).body.code, 'MATCH_NOT_LIVE');
    // Public view is provisional and only for public seasons.
    assert.equal((await call(null, 'GET', `public/matches/${m.id}/live`)).status, 404);
    await db.query('UPDATE seasons SET is_public=true WHERE id=$1', [s.id]);
    const pub = await ok(call(null, 'GET', `public/matches/${m.id}/live`)); assert.equal(pub.provisional, true); assert.equal(pub.official, false);

    // FR-21/BR-12: knockout 0-0 needs extra time, then a shootout 5-4 that is kept apart from the score.
    const k = await f.season(4, 'KNOCKOUT'); const km = await f.matchOf(k); await f.submitBoth(k, km);
    const KH = k.byId.get(km.home).players; const KA = k.byId.get(km.away).players;
    const kc = (command, v, extra = {}) => ok(call(org, 'POST', `matches/${km.id}/commands`, { command, expectedLiveVersion: v, ...extra }));
    const kv = async () => (await ok(call(org, 'GET', `matches/${km.id}/live`))).liveVersion;
    await kc('KICK_OFF', 0); await kc('END_FIRST_HALF', await kv()); await kc('START_SECOND_HALF', await kv());
    const stop = await call(org, 'POST', `matches/${km.id}/commands`, { command: 'END_REGULAR_TIME', expectedLiveVersion: await kv() }); assert.equal(stop.body.code, 'INVALID_TRANSITION');
    await kc('START_EXTRA_TIME', await kv()); await kc('END_EXTRA_FIRST', await kv()); await kc('START_EXTRA_SECOND', await kv());
    assert.equal((await call(org, 'POST', `matches/${km.id}/commands`, { command: 'END_EXTRA_TIME', expectedLiveVersion: await kv() })).body.code, 'INVALID_TRANSITION');
    assert.equal((await call(org, 'POST', `matches/${km.id}/commands`, { command: 'START_SHOOTOUT', expectedLiveVersion: await kv() })).status, 422); // first kicker required
    await kc('START_SHOOTOUT', await kv(), { firstTeamId: km.home });
    const plan = [['H', 'SCORED'], ['A', 'SCORED'], ['H', 'SCORED'], ['A', 'SCORED'], ['H', 'SCORED'], ['A', 'MISSED'], ['H', 'SCORED'], ['A', 'SCORED'], ['H', 'SCORED'], ['A', 'MISSED']];
    let out; const dupId = randomUUID(); let ai = 0, hi = 0;
    for (const [side, outcome] of plan) {
      const player = side === 'H' ? KH[hi++] : KA[ai++];
      assert.equal((await call(org, 'POST', `matches/${km.id}/shootout`, { clientKickId: randomUUID(), seasonPlayerId: side === 'H' ? KA[0] : KH[0], outcome })).status, 422); // wrong team's player
      const body = { clientKickId: side === 'H' && hi === 1 ? dupId : randomUUID(), seasonPlayerId: player, outcome };
      out = await ok(call(org, 'POST', `matches/${km.id}/shootout`, body), 201);
      if (body.clientKickId === dupId) assert.equal((await ok(call(org, 'POST', `matches/${km.id}/shootout`, body), 200)).duplicate, true);
      if (out.shootout.decided) break;
    }
    assert.equal(out.shootout.decided, true);
    const sp = await ok(call(org, 'GET', `matches/${km.id}/live`)); assert.deepEqual(sp.score.regular, { home: 0, away: 0 }); assert.deepEqual(sp.score.extra, { home: 0, away: 0 }); assert.ok(sp.score.shootout.home > sp.score.shootout.away);
    assert.equal((await call(org, 'POST', `matches/${km.id}/shootout`, { clientKickId: randomUUID(), seasonPlayerId: KH[9], outcome: 'SCORED' })).body.code, 'SHOOTOUT_DECIDED');
    await kc('END_SHOOTOUT', await kv()); assert.equal((await ok(call(org, 'GET', `matches/${km.id}/live`))).status, 'FINISHED');
    await assert.rejects(db.query('DELETE FROM shootout_kicks WHERE match_id=$1', [km.id]), /IMMUTABLE_RECORD/);
  } finally { await f.stop(); }
});
