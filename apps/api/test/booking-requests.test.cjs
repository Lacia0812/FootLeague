process.env.BOOKING_ENABLED = 'true'; // Explicit opt-in for extension tests.
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { start } = require('./fixture.cjs');
const { kit } = require('./booking-kit.cjs');

let f; let k;
before(async () => { f = await start(); k = kit(f); });
after(async () => { await f.stop(); });

// P22.02: a hold (10 min) only covers filling the form; "Gửi" turns it into REQUESTED, which keeps the slot until the venue answers or the
// decision deadline passes. Auto-confirm venues confirm on send. Only the customer sends; only the venue confirms/rejects.
test('P22.02 request flow: HELD → REQUESTED keeps the slot past the 10-minute hold, venue decides, deadline expiry frees the slot', async () => {
  const { call, ok, body, customer, mkVenue, expire, state, liveRes, slotAt } = k;
  const v = await mkVenue(); const alice = await customer(); const bob = await customer();
  const held = await ok(call(alice, 'POST', 'bookings', body(v, v.pitches[0], 5, 9, 11)), 201);
  assert.equal(held.status, 'HELD');
  // only the customer sends; the venue and strangers cannot
  assert.equal((await call(v.staff, 'POST', `bookings/${held.id}/submit`, {})).status, 404);
  assert.equal((await call(bob, 'POST', `bookings/${held.id}/submit`, {})).status, 404);
  assert.equal((await call(alice, 'POST', `bookings/${held.id}/submit`, { expectedVersion: 99 })).body.code, 'VERSION_CONFLICT');
  const req = await ok(call(alice, 'POST', `bookings/${held.id}/submit`, { expectedVersion: held.version }));
  assert.equal(req.status, 'REQUESTED'); assert.ok(req.submittedAt);
  const deadline = new Date(req.expiresAt).getTime();
  assert.ok(deadline - Date.now() > 23 * 3600e3 && deadline - Date.now() <= 24 * 3600e3 + 5000, 'decision deadline ≈ 24 h (match is 5 days away)');
  assert.deepEqual(req.history.map(h => h.to), ['HELD', 'REQUESTED']);
  assert.equal((await call(alice, 'POST', `bookings/${held.id}/submit`, {})).body.code, 'BOOKING_STATE_INVALID', 'cannot send twice');
  // the slot stays taken for others while the venue decides
  assert.equal((await slotAt(v, v.pitches[0], 5, 9)).status, 'HELD');
  assert.equal((await call(bob, 'POST', 'bookings', body(v, v.pitches[0], 5, 10, 11))).body.code, 'SLOT_TAKEN');
  // the venue sees and confirms it; the customer cannot confirm their own
  assert.equal((await call(alice, 'POST', `bookings/${held.id}/confirm`, {})).status, 403);
  const confirmed = await ok(call(v.staff, 'POST', `bookings/${held.id}/confirm`, { expectedVersion: req.version }));
  assert.equal(confirmed.status, 'CONFIRMED'); assert.equal(confirmed.expiresAt, null);
  assert.equal((await slotAt(v, v.pitches[0], 5, 9)).status, 'BOOKED');

  // A request the venue never answers: past the deadline it expires (no cron needed) and the slot is free again.
  const h2 = await ok(call(alice, 'POST', 'bookings', body(v, v.pitches[1], 5, 9, 10)), 201);
  await ok(call(alice, 'POST', `bookings/${h2.id}/submit`, {}));
  await expire(h2.id);
  assert.equal((await slotAt(v, v.pitches[1], 5, 9)).status, 'AVAILABLE', 'stale request no longer occupies the grid');
  assert.equal((await call(v.staff, 'POST', `bookings/${h2.id}/confirm`, {})).body.code, 'HOLD_EXPIRED');
  assert.equal((await state(h2.id)).status, 'EXPIRED'); assert.equal(await liveRes(h2.id), 0);
  const hist = (await f.db.query('SELECT from_status,to_status,actor_role,reason FROM booking_status_history WHERE booking_id=$1 ORDER BY created_at,id', [h2.id])).rows.at(-1);
  assert.deepEqual([hist.from_status, hist.to_status, hist.actor_role], ['REQUESTED', 'EXPIRED', 'SYSTEM']);
  assert.match(hist.reason, /did not confirm/);
  const b2 = await ok(call(bob, 'POST', 'bookings', body(v, v.pitches[1], 5, 9, 10)), 201);
  assert.equal(b2.status, 'HELD', 'slot reusable after the deadline');

  // A hold that is never sent still expires after 10 minutes.
  const h3 = await ok(call(alice, 'POST', 'bookings', body(v, v.pitches[0], 6, 9, 10)), 201);
  await expire(h3.id);
  assert.equal((await call(alice, 'POST', `bookings/${h3.id}/submit`, {})).body.code, 'HOLD_EXPIRED');

  // Rejecting a request releases the slot; cancelling a request is free.
  const h4 = await ok(call(alice, 'POST', 'bookings', body(v, v.pitches[0], 7, 9, 10)), 201); await ok(call(alice, 'POST', `bookings/${h4.id}/submit`, {}));
  const rej = await ok(call(v.staff, 'POST', `bookings/${h4.id}/reject`, { reason: 'Sân bận việc riêng' }));
  assert.equal(rej.status, 'REJECTED'); assert.equal(await liveRes(h4.id), 0);
  const h5 = await ok(call(alice, 'POST', 'bookings', body(v, v.pitches[0], 7, 11, 12)), 201); await ok(call(alice, 'POST', `bookings/${h5.id}/submit`, {}));
  const can = await ok(call(alice, 'POST', `bookings/${h5.id}/cancel`, { reason: 'Đổi kế hoạch' }));
  assert.equal(can.status, 'CANCELLED'); assert.equal(can.settlement.chargeAmount, 0);
});

test('P22.02 deadline rules and auto-confirm venues', async () => {
  const { call, ok, body, customer, mkVenue } = k;
  const v = await mkVenue(); const alice = await customer();
  // match in ~3 hours: deadline = 1 h before kick-off (not 24 h)
  const now = new Date(Date.now() + 7 * 3600e3); const h = now.getUTCHours() + 3;
  if (h <= 21) { // inside opening hours (06–23) only
    const soon = await ok(call(alice, 'POST', 'bookings', body(v, v.pitches[0], 0, h, h + 1)), 201);
    const r = await ok(call(alice, 'POST', `bookings/${soon.id}/submit`, {}));
    const left = new Date(r.expiresAt).getTime() - new Date(r.startsAt).getTime();
    assert.ok(Math.abs(left + 3600e3) < 60e3, 'deadline is 1 h before the start');
  }
  // auto-confirm: send → CONFIRMED at once, history shows SYSTEM; the setting is owner-only and visible publicly
  assert.equal((await call(v.staff, 'PUT', `venue-ops/venues/${v.id}/settings`, { autoConfirm: true })).status, 403);
  assert.equal((await call(v.owner, 'PUT', `venue-ops/venues/${v.id}/settings`, { autoConfirm: 'yes' })).status, 422);
  assert.equal((await ok(call(v.owner, 'PUT', `venue-ops/venues/${v.id}/settings`, { autoConfirm: true }))).autoConfirm, true);
  assert.equal((await ok(call(null, 'GET', `public/venues/${v.id}`))).autoConfirm, true);
  const held = await ok(call(alice, 'POST', 'bookings', body(v, v.pitches[1], 4, 9, 10)), 201);
  const done = await ok(call(alice, 'POST', `bookings/${held.id}/submit`, {}));
  assert.equal(done.status, 'CONFIRMED');
  assert.deepEqual(done.history.map(x => [x.to, x.actorRole]), [['HELD', 'CUSTOMER'], ['REQUESTED', 'CUSTOMER'], ['CONFIRMED', 'SYSTEM']]);
  // filter by status works for REQUESTED
  await ok(call(v.owner, 'PUT', `venue-ops/venues/${v.id}/settings`, { autoConfirm: false }));
  const h2 = await ok(call(alice, 'POST', 'bookings', body(v, v.pitches[1], 4, 11, 12)), 201); await ok(call(alice, 'POST', `bookings/${h2.id}/submit`, {}));
  const pending = (await ok(call(alice, 'GET', 'bookings/mine?status=REQUESTED'))).bookings;
  assert.ok(pending.some(b => b.id === h2.id)); assert.ok(pending.every(b => b.status === 'REQUESTED')); assert.ok(!pending.some(b => b.id === held.id));
});

test('P22.03 cancel / reschedule quotes follow the policy snapshot and the clock', async () => {
  const { call, ok, body, customer, mkVenue, shift, confirmed } = k;
  const v = await mkVenue(); const alice = await customer(); const bob = await customer();
  const b = await confirmed(v, alice, v.pitches[0], 6, 9, 10);
  let view = await ok(call(alice, 'GET', `bookings/${b.id}`));
  assert.deepEqual(view.cancelQuote, { chargePercent: 0, chargeAmount: 0 }, '≥ 48 h before: free');
  assert.deepEqual([view.rescheduleQuote.allowed, view.rescheduleQuote.remaining], [true, 1]);
  await shift(b.id, Date.now() + 30 * 3600e3);
  view = await ok(call(alice, 'GET', `bookings/${b.id}`));
  assert.equal(view.cancelQuote.chargePercent, 50); assert.equal(view.cancelQuote.chargeAmount, Math.round(view.totalAmount / 2));
  await shift(b.id, Date.now() + 5 * 3600e3);
  view = await ok(call(alice, 'GET', `bookings/${b.id}`));
  assert.equal(view.cancelQuote.chargePercent, 100); assert.deepEqual([view.rescheduleQuote.allowed, view.rescheduleQuote.reason], [false, 'RESCHEDULE_TOO_LATE']);
  const cancelled = await ok(call(alice, 'POST', `bookings/${b.id}/cancel`, { reason: 'Kiểm tra báo phí' }));
  assert.equal(cancelled.settlement.chargePercent, view.cancelQuote.chargePercent, 'the quote matches what cancel records');
  // the venue view carries no customer quote; strangers get 404
  const b2 = await confirmed(v, alice, v.pitches[1], 6, 9, 10);
  assert.equal((await ok(call(v.staff, 'GET', `bookings/${b2.id}`))).cancelQuote, undefined);
  assert.equal((await call(bob, 'GET', `bookings/${b2.id}`)).status, 404);
});

// P22.04/05: the venue's waiting queue and the server-side price preview (nothing held).
test('P22.04 request queue is venue scoped; P22.05 quote previews the server price', async () => {
  const { call, ok, body, customer, mkVenue } = k;
  const v = await mkVenue(); const w = await mkVenue(['Sân Q Khác']); const alice = await customer();
  const held = await ok(call(alice, 'POST', 'bookings', body(v, v.pitches[0], 3, 9, 10)), 201);
  await ok(call(alice, 'POST', 'bookings', body(v, v.pitches[1], 3, 9, 10)), 201); // stays HELD: not in the queue
  await ok(call(alice, 'POST', `bookings/${held.id}/submit`, { expectedVersion: held.version }));
  const q = await ok(call(v.staff, 'GET', 'venue-ops/requests'));
  assert.deepEqual(q.bookings.map(b => b.id), [held.id]); assert.equal(q.bookings[0].contactMasked, false);
  assert.equal((await ok(call(w.owner, 'GET', 'venue-ops/requests'))).bookings.length, 0, 'other venue owner sees nothing');
  assert.equal((await ok(call(alice, 'GET', 'venue-ops/requests'))).bookings.length, 0);
  const sample = body(v, v.pitches[0], 3, 9, 11);
  const quote = await ok(call(v.owner, 'GET', `venue-ops/venues/${v.id}/quote?pitchId=${v.pitches[0]}&startsAt=${encodeURIComponent(sample.startsAt)}&endsAt=${encodeURIComponent(sample.endsAt)}`));
  assert.ok(quote.total > 0 && quote.lines.length >= 1); assert.equal(quote.lines.reduce((s, l) => s + l.amount, 0), quote.total);
  assert.equal((await call(w.owner, 'GET', `venue-ops/venues/${v.id}/quote?pitchId=${v.pitches[0]}&startsAt=${encodeURIComponent(sample.startsAt)}&endsAt=${encodeURIComponent(sample.endsAt)}`)).status, 403);
  assert.equal((await call(v.owner, 'GET', `venue-ops/venues/${v.id}/quote?pitchId=${w.pitches[0]}&startsAt=${encodeURIComponent(sample.startsAt)}&endsAt=${encodeURIComponent(sample.endsAt)}`)).status, 422);
  const vo = (await ok(call(v.owner, 'GET', 'venue-ops/venues'))).venues.find(x => x.id === v.id);
  assert.ok(vo.organizationId); assert.equal(vo.role, 'OWNER');
  assert.equal((await ok(call(v.staff, 'GET', 'venue-ops/venues'))).venues.find(x => x.id === v.id).organizationId, null);
});

// P22.10: weekly series — each week is its own booking; clashes are skipped per date; venue confirms all; cancel all applies the policy per session.
test('P22.10 weekly series: per-week bookings, clashes skipped by date, confirm-all and cancel-all, scoped access', async () => {
  const { call, ok, body, customer, mkVenue, state } = k;
  const v = await mkVenue(); const w = await mkVenue(['Sân S Khác']); const alice = await customer(); const bob = await customer();
  // bob already holds week 2 of alice's series
  const blocker = await ok(call(bob, 'POST', 'bookings', body(v, v.pitches[0], 10, 9, 10)), 201);
  const first = body(v, v.pitches[0], 3, 9, 10, { weeks: 4 });
  assert.equal((await call(alice, 'POST', 'bookings/series', { ...first, weeks: 13 })).status, 422, 'at most 12 weeks');
  const s = await ok(call(alice, 'POST', 'bookings/series', first), 201);
  assert.equal(s.bookings.length, 3); assert.ok(s.bookings.every(b => b.status === 'REQUESTED' && b.seriesId === s.id));
  assert.deepEqual(s.skipped.map(x => [x.code, x.conflict]), [['SLOT_TAKEN', 'HELD']]);
  assert.equal(new Set(s.bookings.map(b => b.code)).size, 3);
  assert.equal((await call(bob, 'GET', `bookings/series/${s.id}`)).status, 404); assert.equal((await call(w.owner, 'GET', `bookings/series/${s.id}`)).status, 404);
  assert.equal((await call(alice, 'POST', `bookings/series/${s.id}/confirm`, {})).status, 403, 'customers cannot confirm');
  // venue heard about the series; confirm all
  const n = (await f.db.query("SELECT count(*)::int AS n FROM notifications WHERE user_id=$1 AND event_type='BOOKING_SERIES_REQUESTED'", [v.staff.user])).rows[0].n; assert.equal(n, 1);
  const conf = await ok(call(v.staff, 'POST', `bookings/series/${s.id}/confirm`, {}));
  assert.equal(conf.results.length, 3); assert.ok(conf.results.every(r => r.ok && r.status === 'CONFIRMED'));
  assert.equal((await f.db.query("SELECT count(*)::int AS n FROM notifications WHERE user_id=$1 AND event_type='BOOKING_CONFIRMED'", [alice.user])).rows[0].n, 3);
  // cancel all: 3 sessions ≥ 48 h away → 0% charge each, slots freed
  const cancel = await ok(call(alice, 'POST', `bookings/series/${s.id}/cancel`, { reason: 'Đội nghỉ cả tháng' }));
  assert.ok(cancel.results.every(r => r.ok && r.status === 'CANCELLED' && r.chargeAmount === 0));
  assert.equal((await f.db.query("SELECT count(*)::int AS n FROM notifications WHERE user_id=$1 AND event_type='BOOKING_CANCELLED_BY_CUSTOMER'", [v.staff.user])).rows[0].n, 3);
  assert.equal((await state(blocker.id)).status, 'HELD', 'other bookings untouched');
  // a series where every week clashes creates nothing
  await ok(call(bob, 'POST', 'bookings', body(v, v.pitches[0], 17, 9, 10)), 201);
  const none = await call(alice, 'POST', 'bookings/series', body(v, v.pitches[0], 10, 9, 10, { weeks: 2 }));
  assert.equal(none.status, 409); assert.equal(none.body.code, 'SERIES_EMPTY');
  assert.equal((await f.db.query('SELECT count(*)::int AS n FROM booking_series WHERE customer_id=$1', [alice.user])).rows[0].n, 1, 'empty series rolled back');
});

// P22.07: venue hears about new requests; customer hears about decisions and expiry; nobody is told about their own action.
test('P22.07 booking notifications', async () => {
  const { call, ok, body, customer, mkVenue, expire } = k;
  const v = await mkVenue(); const alice = await customer();
  const ev = async (u, type) => (await f.db.query('SELECT count(*)::int AS n FROM notifications WHERE user_id=$1 AND event_type=$2', [u.user, type])).rows[0].n;
  const h = await ok(call(alice, 'POST', 'bookings', body(v, v.pitches[0], 4, 9, 10)), 201);
  const r = await ok(call(alice, 'POST', `bookings/${h.id}/submit`, { expectedVersion: h.version }));
  assert.equal(await ev(v.staff, 'BOOKING_REQUESTED'), 1); assert.equal(await ev(v.owner, 'BOOKING_REQUESTED'), 1); assert.equal(await ev(alice, 'BOOKING_REQUESTED'), 0);
  assert.equal(await ev(f.org, 'BOOKING_REQUESTED') >= 1, true, 'owning organizer is the venue owner');
  await ok(call(v.staff, 'POST', `bookings/${r.id}/reject`, { reason: 'Sân bảo trì', expectedVersion: r.version }));
  assert.equal(await ev(alice, 'BOOKING_REJECTED'), 1); assert.equal(await ev(v.staff, 'BOOKING_REJECTED'), 0);
  const n = (await f.db.query("SELECT payload FROM notifications WHERE user_id=$1 AND event_type='BOOKING_REJECTED'", [alice.user])).rows[0].payload;
  assert.equal(n.reason, 'Sân bảo trì'); assert.ok(n.code && n.venueName); assert.equal(n.contactPhone, undefined);
  // expiry of a sent request notifies the customer
  const h2 = await ok(call(alice, 'POST', 'bookings', body(v, v.pitches[1], 4, 9, 10)), 201);
  await ok(call(alice, 'POST', `bookings/${h2.id}/submit`, { expectedVersion: h2.version }));
  await expire(h2.id); await f.db.query('SELECT expire_stale_booking_holds()');
  assert.equal(await ev(alice, 'BOOKING_EXPIRED'), 1);
});

// P22.12: opening hours per weekday set by the owner; closed days have no slots and refuse holds; capacity follows the hours.
test('P22.12 weekly opening hours: per-day grid, closed days, validation, capacity', async () => {
  const { call, ok, body, customer, mkVenue } = k; const { day, isoDow } = require('./booking-kit.cjs');
  const v = await mkVenue(['Sân H1']); const alice = await customer();
  const n = dow => { for (let i = 2; i < 9; i++) if (isoDow(day(i)) === dow) return i; };
  const wk = { openMinute: 1020, closeMinute: 1380 }; // 17:00–23:00 on weekdays
  const weeklyHours = [wk, wk, wk, wk, wk, { openMinute: 360, closeMinute: 1380 }, null];
  // validation: misaligned with the 60-minute slot, all closed, wrong shape; staff cannot change settings
  assert.equal((await call(v.owner, 'PUT', `venue-ops/venues/${v.id}/settings`, { weeklyHours: [{ openMinute: 1050, closeMinute: 1380 }, ...weeklyHours.slice(1)] })).status, 422);
  assert.equal((await call(v.owner, 'PUT', `venue-ops/venues/${v.id}/settings`, { weeklyHours: Array(7).fill(null) })).status, 422);
  assert.equal((await call(v.owner, 'PUT', `venue-ops/venues/${v.id}/settings`, { weeklyHours: weeklyHours.slice(0, 6) })).status, 422);
  assert.equal((await call(v.staff, 'PUT', `venue-ops/venues/${v.id}/settings`, { weeklyHours })).status, 403);
  const saved = await ok(call(v.owner, 'PUT', `venue-ops/venues/${v.id}/settings`, { weeklyHours }));
  assert.equal(saved.customHours, true); assert.equal(saved.openMinute, 360); assert.equal(saved.closeMinute, 1380); assert.deepEqual(saved.weeklyHours, weeklyHours);
  const detail = await ok(call(null, 'GET', `public/venues/${v.id}`)); assert.deepEqual(detail.weeklyHours, weeklyHours);
  // weekday: grid starts at 17:00; morning refused, evening fine
  const mon = n(1); const g = await ok(call(null, 'GET', `public/venues/${v.id}/slots?date=${day(mon)}`));
  assert.equal(g.open, true); assert.equal(g.openMinute, 1020); assert.equal(g.pitches[0].slots.length, 6);
  assert.equal((await call(alice, 'POST', 'bookings', body(v, v.pitches[0], mon, 9, 10))).body.code, 'OUTSIDE_OPENING_HOURS');
  await ok(call(alice, 'POST', 'bookings', body(v, v.pitches[0], mon, 18, 19)), 201);
  // Saturday opens early; Sunday closed: no slots, holds refused
  assert.equal((await ok(call(null, 'GET', `public/venues/${v.id}/slots?date=${day(n(6))}`))).pitches[0].slots.length, 17);
  const sun = await ok(call(null, 'GET', `public/venues/${v.id}/slots?date=${day(n(7))}`)); assert.equal(sun.open, false); assert.equal(sun.pitches[0].slots.length, 0);
  assert.equal((await call(alice, 'POST', 'bookings', body(v, v.pitches[0], n(7), 18, 19))).body.code, 'OUTSIDE_OPENING_HOURS');
  // report capacity: one week = 5×6 + 17 + 0 = 47 h for one pitch
  const from = day(2); const to = day(8);
  const rep = await ok(call(v.owner, 'GET', `venue-ops/report?from=${from}&to=${to}`)); assert.equal(rep.venues.find(x => x.venueId === v.id).capacityHours, 47);
  // a single openMinute/closeMinute goes back to the same hours every day
  const back = await ok(call(v.owner, 'PUT', `venue-ops/venues/${v.id}/settings`, { openMinute: 360, closeMinute: 1380 }));
  assert.equal(back.customHours, false); assert.ok(back.weeklyHours.every(d => d.openMinute === 360 && d.closeMinute === 1380));
  assert.equal((await ok(call(null, 'GET', `public/venues/${v.id}/slots?date=${day(n(7))}`))).pitches[0].slots.length, 17);
});
