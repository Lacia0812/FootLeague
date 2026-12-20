const { setTimeout } = require('node:timers/promises');
const { setInterval, clearInterval } = require('node:timers');
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { io } = require('socket.io-client');
const { start } = require('./fixture.cjs');
const { createApp } = require('../dist/app');
const { loadConfig } = require('../dist/config');
const { RealtimeService } = require('../dist/realtime/realtime.service');

// FR-28 multi-instance: two API instances share PostgreSQL + the Redis adapter. An outbox row dispatched by instance A reaches sockets
// connected to instance B (public match room and private user room), and each event is delivered once even when both dispatchers run.
test('FR-28 realtime across two API instances (Redis adapter): cross-instance push, once per event', async () => {
  const f = await start(); const sockets = []; let b;
  const connect = (base, token) => { const s = io(base, { path: '/socket.io', transports: ['websocket'], auth: token ? { token } : {}, reconnection: false }); sockets.push(s); return new Promise((res, rej) => { s.on('connect', () => res(s)); s.on('connect_error', rej); }); };
  const ack = (s, ev, msg) => new Promise(res => s.emit(ev, msg, res));
  const until = async (fn, ms = 8000) => { const end = Date.now() + ms; while (Date.now() < end) { if (await fn()) return true; await setTimeout(100); } return false; };
  try {
    assert.ok(loadConfig().redisUrl, 'REDIS_URL must be set for the multi-instance test');
    ({ app: b } = await createApp(loadConfig())); await b.listen(0, '127.0.0.1'); const baseB = await b.getUrl();
    const rtA = f.app.get(RealtimeService); const rtB = b.get(RealtimeService);
    clearInterval(rtB.timer); // phase 1: only instance A dispatches

    const s = await f.season(4); const m = await f.matchOf(s); await f.submitBoth(s, m);
    await f.db.query('UPDATE seasons SET is_public=true WHERE id=$1', [s.id]);
    const ref = await f.actor(false); const fan = await f.actor(false);
    await f.db.query("INSERT INTO role_bindings(user_id,role,scope_type,match_id) VALUES($1,'REFEREE','MATCH',$2)", [ref.user, m.id]);
    await f.ok(f.call(fan, 'PUT', 'me/follows', { competitionId: f.competition.id }), 201);

    const viewer = await connect(baseB); const got = []; viewer.on('match', e => got.push(e));
    assert.equal((await ack(viewer, 'subscribe', { matchId: m.id })).ok, true);
    const fanSock = await connect(baseB, fan.access); const notes = []; fanSock.on('notification', n => notes.push(n));
    await setTimeout(300); // both instances see the joins through the adapter

    const live = async () => (await f.ok(f.call(ref, 'GET', `matches/${m.id}/live`))).liveVersion;
    await f.ok(f.call(ref, 'POST', `matches/${m.id}/commands`, { command: 'KICK_OFF', expectedLiveVersion: await live() }));
    await rtA.dispatch();
    assert.ok(await until(() => got.some(e => e.type === 'MATCH_PHASE_CHANGED')), 'viewer on B receives the event dispatched by A');
    assert.ok(await until(() => notes.some(n => n.eventType === 'MATCH_STARTED' && n.targetId === m.id)), 'fan socket on B receives the notification created by A');
    assert.equal(Number((await f.db.query("SELECT count(*) AS n FROM outbox_events WHERE aggregate_id=$1 AND status='SENT'", [m.id])).rows[0].n) >= 1, true);

    // Phase 2: both dispatchers race on new rows; SKIP LOCKED + SENT marking => one delivery per eventId.
    rtB.timer = setInterval(() => void rtB.tick(), 50); rtB.timer.unref?.();
    const H = s.byId.get(m.home).players;
    for (let i = 0; i < 3; i++) await f.ok(f.call(ref, 'POST', `matches/${m.id}/events`, { clientEventId: randomUUID(), type: 'GOAL', seasonPlayerId: H[8], minute: 3 + i }), 201);
    await Promise.all([rtA.dispatch(), rtB.dispatch()]);
    assert.ok(await until(() => got.filter(e => e.type !== 'MATCH_PHASE_CHANGED').length >= 3), 'all goal events arrive');
    await setTimeout(800);
    const ids = got.map(e => e.eventId); assert.equal(new Set(ids).size, ids.length, 'no event delivered twice');
    const seq = got.map(e => e.sequence); assert.deepEqual(seq, [...seq].sort((x, y) => x - y), 'sequence order kept');
    assert.equal(notes.filter(n => n.eventType === 'MATCH_STARTED').length, 1);
  } finally {
    for (const s of sockets) s.close();
    if (b) await b.close();
    await f.stop();
  }
});
