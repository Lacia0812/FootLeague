const { setInterval, clearInterval, setTimeout } = require('node:timers');
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { io } = require('socket.io-client');
const { start } = require('./fixture.cjs');

const wait = (cond, ms = 6000) => new Promise((res, rej) => { const t0 = Date.now(); const i = setInterval(() => { if (cond()) { clearInterval(i); res(); } else if (Date.now() - t0 > ms) { clearInterval(i); rej(new Error('timeout waiting for condition')); } }, 25); });
const ack = (socket, ev, data) => new Promise(r => socket.emit(ev, data, r));

test('P14 realtime: outbox push, subscribe snapshot/watermark, dedupe, privacy, follow + notifications (real PostgreSQL + Socket.IO)', async () => {
  const f = await start(); const { db, call, ok } = f; const sockets = [];
  const connect = (base, token) => { const s = io(base, { path: '/socket.io', transports: ['websocket'], auth: token ? { token } : {}, reconnection: false }); sockets.push(s); return new Promise((res, rej) => { s.on('connect', () => res(s)); s.on('connect_error', rej); }); };
  try {
    const s = await f.season(4); const m = await f.matchOf(s); await f.submitBoth(s, m);
    const ref = await f.actor(false); const fan = await f.actor(false); const stranger = await f.actor(false);
    await db.query("INSERT INTO role_bindings(user_id,role,scope_type,match_id) VALUES($1,'REFEREE','MATCH',$2)", [ref.user, m.id]);
    const H = s.byId.get(m.home).players;
    const url = f.base;

    // not public: neutral not-found for anonymous, allowed for the operator
    const anon = await connect(url); const priv = await ack(anon, 'subscribe', { matchId: m.id }); assert.equal(priv.ok, false); assert.equal(priv.code, 'NOT_FOUND');
    const opSock = await connect(url, ref.access); const opAck = await ack(opSock, 'subscribe', { matchId: m.id }); assert.equal(opAck.ok, true);
    assert.equal((await ack(anon, 'subscribe', { matchId: 'not-a-uuid' })).ok, false);

    await db.query('UPDATE seasons SET is_public=true WHERE id=$1', [s.id]);
    const competitionId = (await db.query('SELECT competition_id FROM seasons WHERE id=$1', [s.id])).rows[0].competition_id;
    const got = []; anon.on('match', e => got.push(e));
    const sub = await ack(anon, 'subscribe', { matchId: m.id }); assert.equal(sub.ok, true); assert.equal(sub.watermark, sub.snapshot.liveVersion);

    // fan follows the competition (idempotent), stranger cannot follow an unknown target
    const follow1 = await ok(call(fan, 'PUT', 'me/follows', { competitionId }), 201); const follow2 = await ok(call(fan, 'PUT', 'me/follows', { competitionId }), 200); assert.equal(follow1.id, follow2.id);
    assert.equal((await call(fan, 'PUT', 'me/follows', { competitionId: randomUUID() })).status, 404);
    assert.equal((await call(fan, 'PUT', 'me/follows', { competitionId, teamId: randomUUID() })).status, 422);
    assert.equal((await ok(call(fan, 'GET', 'me/follows'))).follows.length, 1);
    const fanSock = await connect(url, fan.access); const pushed = []; fanSock.on('notification', n => pushed.push(n));

    // referee kicks off and scores: pushed events have strictly increasing versions after the watermark, no actor id leaks
    const live = async () => (await ok(call(ref, 'GET', `matches/${m.id}/live`))).liveVersion;
    await ok(call(ref, 'POST', `matches/${m.id}/commands`, { command: 'KICK_OFF', expectedLiveVersion: await live() }));
    const goal = { clientEventId: randomUUID(), type: 'GOAL', seasonPlayerId: H[8], minute: 5 };
    await ok(call(ref, 'POST', `matches/${m.id}/events`, goal), 201);
    assert.equal((await call(ref, 'POST', `matches/${m.id}/events`, goal)).status, 200); // duplicate: no second push
    await wait(() => got.length >= 2 && pushed.length >= 1);
    const versions = got.map(e => e.version); assert.deepEqual(versions, [...versions].sort((a, b) => a - b)); assert.equal(new Set(versions).size, versions.length); assert.ok(versions[0] > sub.watermark);
    assert.ok(got.every(e => !JSON.stringify(e).includes(ref.user)), 'actor id must not leak');
    assert.equal(got.filter(e => e.type === 'MATCH_EVENT_RECORDED').length, 1);
    assert.equal(pushed[0].eventType, 'MATCH_STARTED');

    // late subscriber: snapshot already contains the goal; watermark equals the live version
    const late = await connect(url); const lsub = await ack(late, 'subscribe', { matchId: m.id }); assert.equal(lsub.watermark, await live()); assert.equal(lsub.snapshot.score.regular.home, 1);

    // outbox rows are all marked SENT by the dispatcher
    await wait(async () => true); const pending = async () => (await db.query("SELECT count(*)::int AS n FROM outbox_events WHERE aggregate_id=$1 AND status<>'SENT'", [m.id])).rows[0].n;
    for (let i = 0; i < 40 && (await pending()) > 0; i++) await new Promise(r => setTimeout(r, 100)); assert.equal(await pending(), 0);

    // result confirmation notifies followers once and is idempotent under repeated dispatch
    await ok(call(ref, 'POST', `matches/${m.id}/commands`, { command: 'END_FIRST_HALF', expectedLiveVersion: await live() }));
    await ok(call(ref, 'POST', `matches/${m.id}/commands`, { command: 'START_SECOND_HALF', expectedLiveVersion: await live() }));
    await ok(call(ref, 'POST', `matches/${m.id}/commands`, { command: 'END_REGULAR_TIME', expectedLiveVersion: await live() }));
    const rep = await ok(call(ref, 'POST', `matches/${m.id}/report`, { expectedLiveVersion: await live(), notes: 'Biên bản' }), 201);
    const org2 = await f.actor(true);
    await ok(call(org2, 'POST', `matches/${m.id}/confirm`, { reportId: rep.reportId, reason: 'Duyệt biên bản' }));
    await wait(() => pushed.some(n => n.eventType === 'RESULT_CONFIRMED') && got.some(e => e.type === 'RESULT_CONFIRMED'));
    const inbox = await ok(call(fan, 'GET', 'me/notifications')); assert.equal(inbox.notifications.filter(n => n.eventType === 'RESULT_CONFIRMED').length, 1); assert.ok(inbox.unread >= 2);
    assert.equal((await call(stranger, 'GET', 'me/notifications')).body.notifications.length, 0);
    const one = inbox.notifications[0]; assert.equal((await call(stranger, 'POST', `me/notifications/${one.id}/read`)).status, 404);
    await ok(call(fan, 'POST', `me/notifications/${one.id}/read`)); assert.equal((await ok(call(fan, 'GET', 'me/notifications'))).unread, inbox.unread - 1);
    await ok(call(fan, 'POST', 'me/notifications/read-all')); assert.equal((await ok(call(fan, 'GET', 'me/notifications'))).unread, 0);
    assert.equal((await db.query("SELECT count(*)::int AS n FROM notifications WHERE user_id=$1 AND event_type='RESULT_CONFIRMED'", [fan.user])).rows[0].n, 1);

    // retry path: a failing delivery goes to RETRY with backoff (never lost), then is delivered once it recovers
    const { RealtimeService } = require('../dist/realtime/realtime.service'); const svc = f.app.get(RealtimeService); const real = svc.deliver.bind(svc);
    await db.query("INSERT INTO outbox_events(aggregate_type,aggregate_id,aggregate_version,sequence,event_type,payload,visibility) VALUES('MATCH_RESULT',$1,900,900,'RESULT_CONFIRMED','{}','PUBLIC')", [m.id]);
    svc.deliver = async () => { throw new Error('socket layer down'); }; await svc.dispatch();
    let row = (await db.query('SELECT status,attempts,next_attempt_at>now() AS later FROM outbox_events WHERE aggregate_id=$1 AND sequence=900', [m.id])).rows[0]; assert.deepEqual([row.status, row.attempts, row.later], ['RETRY', 1, true]);
    svc.deliver = real; await db.query('UPDATE outbox_events SET next_attempt_at=now() WHERE aggregate_id=$1 AND sequence=900', [m.id]); await svc.dispatch();
    row = (await db.query('SELECT status,attempts FROM outbox_events WHERE aggregate_id=$1 AND sequence=900', [m.id])).rows[0]; assert.equal(row.status, 'SENT');
    assert.equal((await db.query("SELECT count(*)::int AS n FROM notifications WHERE user_id=$1 AND event_type='RESULT_CONFIRMED'", [fan.user])).rows[0].n, 2); // distinct outbox row, distinct dedupe key

    await ok(call(fan, 'DELETE', `me/follows/${follow1.id}`)); assert.equal((await ok(call(fan, 'GET', 'me/follows'))).follows.length, 0);

    // Review 12/12/2026: a row that keeps failing is parked after MAX_ATTEMPTS instead of retrying forever.
    await db.query("INSERT INTO outbox_events(aggregate_type,aggregate_id,aggregate_version,sequence,event_type,payload,visibility,attempts) VALUES('MATCH_RESULT',$1,901,901,'RESULT_CONFIRMED','{}','PUBLIC',$2)", [m.id, RealtimeService.MAX_ATTEMPTS - 1]);
    svc.deliver = async () => { throw new Error('poison'); }; await svc.dispatch(); svc.deliver = real;
    row = (await db.query("SELECT status,attempts,next_attempt_at='infinity'::timestamptz AS parked FROM outbox_events WHERE aggregate_id=$1 AND sequence=901", [m.id])).rows[0];
    assert.deepEqual([row.status, row.attempts, row.parked], ['RETRY', RealtimeService.MAX_ATTEMPTS, true]);

    // Review 12/12/2026: sockets lose private channels once their session ends (sweep), or at once on sign-out; public use continues.
    const members = async room => (await svc.io.in(room).fetchSockets()).map(x => x.id);
    const until = async (fn, label) => { for (let i = 0; i < 50; i++) { if (await fn()) return; await new Promise(r => setTimeout(r, 100)); } assert.fail(label); };
    const fanSock2 = await connect(url, fan.access); const fanErrors = []; fanSock2.on('auth_error', e => fanErrors.push(e.code));
    await until(async () => (await members('user:' + fan.user)).includes(fanSock2.id), 'fan joins its user room');
    assert.ok((await members('match:' + m.id)).includes(opSock.id), 'operator in match room');
    await db.query('UPDATE auth_sessions SET revoked_at=now() WHERE user_id=ANY($1::uuid[]) AND revoked_at IS NULL', [[fan.user, ref.user]]);
    assert.ok(await svc.sweepSessions() >= 2);
    assert.deepEqual(await members('user:' + fan.user), []);
    assert.ok(!(await members('match:' + m.id)).includes(opSock.id), 'operator-only room left');
    assert.equal(fanSock2.connected, true); await until(async () => fanErrors.includes('AUTH_EXPIRED'), 'auth_error sent');
    const pubAck = await ack(fanSock2, 'subscribe', { matchId: m.id }); assert.equal(pubAck.ok, true); // public match still works anonymously
    const strangerSock = await connect(url, stranger.access);
    await until(async () => (await members('user:' + stranger.user)).includes(strangerSock.id), 'stranger joins its user room');
    assert.equal((await call(stranger, 'POST', 'auth/logout', {})).status, 200);
    assert.deepEqual(await members('user:' + stranger.user), []); // immediate, no sweep needed
  } finally { sockets.forEach(x => x.close()); await f.stop(); }
});
