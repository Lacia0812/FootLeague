process.env.BOOKING_ENABLED = 'true'; // Explicit opt-in for extension tests.
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { start } = require('./fixture.cjs');
const { kit, day, at, isoDow } = require('./booking-kit.cjs');

let f; let k;
before(async () => { f = await start(); k = kit(f); });
after(async () => { await f.stop(); });

test('EX-04 cancellation policy snapshot, charges recorded not collected, reschedule with reason and history', async () => {
  const { call, ok, body, customer, mkVenue, shift, liveRes, confirmed, slotAt } = k; const v = await mkVenue(); const [P, P2] = v.pitches; const c = await customer(); const D = 6;
  // >= 48h before the start: free
  const far = await confirmed(v, c, P, D, 8, 9); const freeCancel = await ok(call(c, 'POST', `bookings/${far.id}/cancel`, { reason: 'Bận việc đột xuất' }));
  assert.equal(freeCancel.status, 'CANCELLED'); assert.equal(freeCancel.cancellationCharge, 0); assert.equal(freeCancel.settlement.chargePercent, 0); assert.equal(await liveRes(far.id), 0);
  assert.equal((await call(c, 'POST', `bookings/${far.id}/cancel`, { reason: 'Lần hai' })).body.code, 'BOOKING_STATE_INVALID'); assert.equal((await call(c, 'POST', `bookings/${far.id}/cancel`, {})).status, 422);
  await ok(call(await customer(), 'POST', 'bookings', body(v, P, D, 8, 9)), 201); // slot is bookable again at once
  // 24–48h: 50% by the snapshot; the owner later publishes a harsher policy but the old booking keeps its terms
  const mid = await confirmed(v, c, P, D, 10, 11); await shift(mid.id, Date.now() + 30 * 3600e3);
  const late = await confirmed(v, c, P, D, 11, 12); await shift(late.id, Date.now() + 6 * 3600e3);
  const lateTwo = await confirmed(v, c, P, D + 2, 11, 12); await shift(lateTwo.id, Date.now() + 8 * 3600e3);
  const byVenue = await confirmed(v, c, P, D + 3, 8, 9); await shift(byVenue.id, Date.now() + 10 * 3600e3);
  await ok(call(v.owner, 'PUT', `venue-ops/venues/${v.id}/settings`, { cancellationPolicy: { tiers: [{ minHoursBefore: 0, chargePercent: 100 }], rescheduleMinHoursBefore: 0, maxReschedules: 0 } }));
  const half = await ok(call(c, 'POST', `bookings/${mid.id}/cancel`, { reason: 'Đội thiếu người' }));
  assert.equal(half.policy.version, 1); assert.equal(half.cancellationCharge, 100000); assert.equal(half.settlement.chargePercent, 50); assert.equal(half.history.at(-1).metadata.chargeAmount, 100000); assert.match(half.settlement.note, /thủ công/);
  assert.equal((await ok(call(c, 'POST', 'bookings', body(v, P2, D, 8, 9)), 201)).policy.version, 2, 'new bookings snapshot the new policy');
  // < 24h: 100% charge; reschedule too late under policy v1 (customer) but allowed for the venue
  const tooLate = await call(c, 'POST', `bookings/${late.id}/reschedule`, { startsAt: at(D + 1, 9), endsAt: at(D + 1, 10), reason: 'Muốn đổi' }); assert.equal(tooLate.status, 409); assert.equal(tooLate.body.code, 'RESCHEDULE_TOO_LATE');
  assert.equal((await ok(call(v.staff, 'POST', `bookings/${late.id}/reschedule`, { startsAt: at(D + 1, 9), endsAt: at(D + 1, 10), reason: 'Sân bảo trì, dời lịch' }))).history.at(-1).actorRole, 'VENUE');
  const full = await ok(call(c, 'POST', `bookings/${lateTwo.id}/cancel`, { reason: 'Hủy sát giờ' })); assert.equal(full.cancellationCharge, 200000); assert.equal(full.settlement.chargePercent, 100);
  // venue-initiated cancellation never charges the customer; cancelling a HELD booking is free
  const vc = await ok(call(v.owner, 'POST', `bookings/${byVenue.id}/cancel`, { reason: 'Sân hỏng đột xuất' })); assert.equal(vc.cancellationCharge, 0); assert.equal(vc.history.at(-1).actorRole, 'VENUE');
  const held = await ok(call(c, 'POST', 'bookings', body(v, P2, D + 3, 8, 9)), 201); assert.equal((await ok(call(c, 'POST', `bookings/${held.id}/cancel`, { reason: 'Không cần nữa' }))).cancellationCharge, 0);
  // started bookings cannot be cancelled; strangers cannot cancel
  const started = await confirmed(v, c, P, D + 4, 8, 9); await shift(started.id, Date.now() - 600e3);
  assert.equal((await call(c, 'POST', `bookings/${started.id}/cancel`, { reason: 'Đã muộn' })).body.code, 'BOOKING_STARTED');
  assert.equal((await call(await customer(), 'POST', `bookings/${started.id}/cancel`, { reason: 'Phá đám' })).status, 404);

  // reschedule: reprice, reason, history, limit
  const w = await mkVenue(); const rb = await confirmed(w, c, w.pitches[0], D, 14, 15); const peak = [6, 7].includes(isoDow(day(D))) ? 400000 : 300000;
  const moved = await ok(call(c, 'POST', `bookings/${rb.id}/reschedule`, { startsAt: at(D, 18), endsAt: at(D, 19), reason: 'Đổi sang giờ tối' }));
  assert.equal(moved.status, 'CONFIRMED'); assert.equal(moved.totalAmount, peak); assert.equal(moved.rescheduleCount, 1); assert.equal(moved.lines.length, 1);
  const rec = moved.history.at(-1); assert.equal(rec.reason, 'Đổi sang giờ tối'); assert.equal(rec.metadata.kind, 'RESCHEDULE'); assert.equal(rec.metadata.from.totalAmount, 200000); assert.equal(rec.metadata.to.totalAmount, peak);
  assert.equal((await f.db.query('SELECT count(*)::int AS n FROM booking_lines WHERE booking_id=$1', [rb.id])).rows[0].n, 2, 'the old price snapshot is kept as an inactive line'); assert.equal(await liveRes(rb.id), 1);
  assert.equal((await slotAt(w, w.pitches[0], D, 14)).status, 'AVAILABLE'); assert.equal((await slotAt(w, w.pitches[0], D, 18)).status, 'BOOKED');
  assert.equal((await call(c, 'POST', `bookings/${rb.id}/reschedule`, { startsAt: at(D, 19), endsAt: at(D, 20), reason: 'Đổi lần nữa' })).body.code, 'RESCHEDULE_LIMIT');
  // collision keeps the old time
  const x1 = await confirmed(w, c, w.pitches[1], D + 1, 10, 11); const x2 = await ok(call(await customer(), 'POST', 'bookings', body(w, w.pitches[1], D + 1, 11, 12)), 201);
  const clash = await call(c, 'POST', `bookings/${x1.id}/reschedule`, { startsAt: at(D + 1, 11), endsAt: at(D + 1, 12), reason: 'Thử trùng' }); assert.equal(clash.status, 409); assert.equal(clash.body.code, 'SLOT_TAKEN'); assert.equal(clash.body.conflict, 'HELD');
  const keep = await ok(call(c, 'GET', `bookings/${x1.id}`)); assert.equal(keep.startsAt, new Date(at(D + 1, 10)).toISOString()); assert.equal(keep.rescheduleCount, 0); assert.equal(await liveRes(x1.id), 1);
  for (const bad of [{ startsAt: at(D + 1, 5), endsAt: at(D + 1, 6), reason: 'Ngoài giờ' }, { startsAt: at(D + 1, 10), endsAt: at(D + 1, 11), reason: 'Không đổi' }, { startsAt: at(-1, 10), endsAt: at(-1, 11), reason: 'Quá khứ' }, { startsAt: at(D + 1, 14), endsAt: at(D + 1, 15) }])
    assert.equal((await call(c, 'POST', `bookings/${x1.id}/reschedule`, bad)).status, 422);
  assert.equal((await call(await customer(), 'POST', `bookings/${x1.id}/reschedule`, { startsAt: at(D + 1, 14), endsAt: at(D + 1, 15), reason: 'Phá' })).status, 404);
  // a HELD booking can move too and keeps its own expiry
  const before = x2.expiresAt;
  const heldMove = await ok(call(w.staff, 'POST', `bookings/${x2.id}/reschedule`, { startsAt: at(D + 1, 13), endsAt: at(D + 1, 14), reason: 'Khách nhờ dời giờ' })); assert.equal(heldMove.status, 'HELD'); assert.equal(heldMove.expiresAt, before);
});

test('EX-05 operations: complete / no-show, manual demo payments, calendar and cluster report', async () => {
  const { call, ok, body, customer, mkVenue, shift, expire, confirmed, callWithKey } = k;
  const v = await mkVenue(['Sân Duy Nhất']); const [P] = v.pitches; const c = await customer(); const D = 7;
  // B1: completed. complete/no-show only after the start time.
  const b1 = await confirmed(v, c, P, D, 8, 9);
  assert.equal((await call(v.staff, 'POST', `bookings/${b1.id}/complete`, {})).body.code, 'BOOKING_NOT_STARTED'); assert.equal((await call(v.staff, 'POST', `bookings/${b1.id}/no-show`, {})).body.code, 'BOOKING_NOT_STARTED');
  await shift(b1.id, Date.now() - 3 * 3600e3);
  assert.equal((await call(c, 'POST', `bookings/${b1.id}/complete`, {})).status, 403, 'a customer cannot mark their booking completed');
  assert.equal((await ok(call(v.staff, 'POST', `bookings/${b1.id}/complete`, {}))).status, 'COMPLETED'); assert.equal((await call(v.staff, 'POST', `bookings/${b1.id}/no-show`, {})).body.code, 'BOOKING_STATE_INVALID');
  // B2: confirmed 2h in the future (300k). B3: confirmed then cancelled with a 50% charge (100k). B4: no-show. B5: expired. B6: rejected.
  const b2 = await confirmed(v, c, P, D, 10, 12); assert.equal(b2.totalAmount, 300000);
  const b3 = await confirmed(v, c, P, D, 13, 14); await shift(b3.id, Date.now() + 30 * 3600e3); const cancelled = await ok(call(c, 'POST', `bookings/${b3.id}/cancel`, { reason: 'Đổi kế hoạch' })); assert.equal(cancelled.cancellationCharge, 100000);
  const b4 = await confirmed(v, c, P, D, 14, 15); await shift(b4.id, Date.now() - 2 * 3600e3); const ns = await ok(call(v.staff, 'POST', `bookings/${b4.id}/no-show`, { reason: 'Khách không đến' })); assert.equal(ns.status, 'NO_SHOW');
  const b5 = await ok(call(c, 'POST', 'bookings', body(v, P, D, 15, 16)), 201); await expire(b5.id);
  const b6 = await ok(call(c, 'POST', 'bookings', body(v, P, D, 16, 17)), 201); await ok(call(v.staff, 'POST', `bookings/${b6.id}/reject`, { reason: 'Trùng lịch nội bộ' }));

  // manual payments: demo-labelled records, bounded by what the server knows, idempotent, never by the customer
  const pay = (id, b, key, who = v.staff) => (key ? callWithKey(who, 'POST', `bookings/${id}/payments`, b, key) : call(who, 'POST', `bookings/${id}/payments`, b));
  assert.equal((await pay(b1.id, { kind: 'PAYMENT', amount: 200000, method: 'CASH' }, null, c)).status, 403); assert.equal((await pay(b1.id, { kind: 'PAYMENT', amount: 200000, method: 'CASH' }, null, await customer())).status, 404);
  assert.equal((await pay(b5.id, { kind: 'PAYMENT', amount: 1, method: 'CASH' })).body.code, 'BOOKING_STATE_INVALID', 'no payments on an expired hold');
  for (const bad of [{ kind: 'PAYMENT', amount: 0, method: 'CASH' }, { kind: 'PAYMENT', amount: -5, method: 'CASH' }, { kind: 'PAYMENT', amount: 1.5, method: 'CASH' }, { kind: 'TIP', amount: 5, method: 'CASH' }, { kind: 'PAYMENT', amount: 5, method: 'VISA' }, { kind: 'PAYMENT', amount: 5, method: 'CASH', demo: false }])
    assert.equal((await pay(b1.id, bad)).status === 201, false);
  const key = randomUUID(); const p1 = await pay(b1.id, { kind: 'PAYMENT', amount: 200000, method: 'CASH', note: 'Thu tiền mặt tại sân' }, key); assert.equal(p1.status, 201);
  assert.equal(p1.body.payments[0].demo, true); assert.match(p1.body.paymentSummary.label, /DEMO/); assert.equal(p1.body.paymentSummary.netPaid, 200000); assert.equal(p1.body.paymentSummary.outstanding, 0);
  const dup = await pay(b1.id, { kind: 'PAYMENT', amount: 200000, method: 'CASH', note: 'Thu tiền mặt tại sân' }, key); assert.equal(dup.body.duplicate, true);
  assert.equal((await f.db.query('SELECT count(*)::int AS n FROM manual_payment_records WHERE booking_id=$1', [b1.id])).rows[0].n, 1);
  assert.equal((await pay(b1.id, { kind: 'PAYMENT', amount: 1, method: 'CASH' })).body.code, 'PAYMENT_EXCEEDS_DUE');
  assert.equal((await pay(b1.id, { kind: 'REFUND', amount: 250000, method: 'SIMULATED' })).body.code, 'REFUND_EXCEEDS_PAID');
  const refund = await pay(b1.id, { kind: 'REFUND', amount: 50000, method: 'SIMULATED' }); assert.equal(refund.status, 201); assert.equal(refund.body.paymentSummary.netPaid, 150000); assert.equal(refund.body.paymentSummary.outstanding, 50000);
  assert.equal((await pay(b3.id, { kind: 'DEPOSIT', amount: 100001, method: 'BANK_TRANSFER_MANUAL' })).body.code, 'PAYMENT_EXCEEDS_DUE', 'a cancelled booking only owes its charge');
  assert.equal((await pay(b3.id, { kind: 'DEPOSIT', amount: 100000, method: 'BANK_TRANSFER_MANUAL' })).status, 201);
  assert.equal((await f.db.query("SELECT bool_and(is_demo) AS d FROM manual_payment_records WHERE booking_id=ANY($1)", [[b1.id, b3.id]])).rows[0].d, true);
  await assert.rejects(f.db.query('UPDATE manual_payment_records SET amount=1 WHERE booking_id=$1', [b1.id]), /IMMUTABLE_RECORD/);
  await assert.rejects(f.db.query("INSERT INTO manual_payment_records(booking_id,kind,amount,method,is_demo,recorded_by) VALUES($1,'PAYMENT',5,'CASH',false,$2)", [b1.id, v.staff.user]), /is_demo/);
  // the customer sees their own payment records, another customer cannot
  assert.equal((await ok(call(c, 'GET', `bookings/${b1.id}`))).payments.length, 2);

  // report for the cluster the owner operates (this single venue): exact numbers, all labelled DEMO, no contact details
  const rep = await ok(call(v.owner, 'GET', `venue-ops/report?from=${day(-2)}&to=${day(12)}`));
  assert.equal(rep.dataLabel, 'DEMO'); assert.match(rep.note, /DEMO/); assert.equal(rep.venues.length, 1); assert.equal(rep.range.days, 15);
  const r = rep.venues[0]; assert.deepEqual(r.bookingsByStatus, { COMPLETED: 1, CONFIRMED: 1, CANCELLED: 1, NO_SHOW: 1, EXPIRED: 1, REJECTED: 1 });
  assert.equal(r.bookedHours, 3); assert.equal(r.capacityHours, 255); assert.equal(r.utilisationPercent, 1.18);
  // P22.06: per-pitch and per-hour utilisation add up to the booked hours
  assert.equal(r.pitches.reduce((t, p) => t + p.bookedHours, 0), 3); assert.equal(r.hours.reduce((t, h) => t + h.bookedHours, 0), 3);
  assert.ok(r.hours.every(h => h.hour >= 0 && h.hour < 24));
  assert.equal(r.simulatedRevenue, 200000); assert.equal(r.expectedRevenue, 300000); assert.equal(r.cancellationCharges, 100000); assert.equal(r.netRecordedPayments, 250000);
  assert.deepEqual([rep.cluster.bookings, rep.cluster.completed, rep.cluster.confirmed, rep.cluster.cancelled, rep.cluster.noShow, rep.cluster.simulatedRevenue], [6, 1, 1, 1, 1, 200000]);
  assert.ok(!JSON.stringify(rep).includes('0901234567'), 'the report never exposes contact details');
  assert.equal((await ok(call(v.staff, 'GET', `venue-ops/report?from=${day(-2)}&to=${day(12)}`))).cluster.bookings, 6);
  const empty = await ok(call(v.owner, 'GET', `venue-ops/report?from=${day(60)}&to=${day(61)}`)); assert.equal(empty.cluster.bookings, 0); assert.equal(empty.cluster.utilisationPercent, 0);
  const stranger = await customer(); assert.equal((await call(stranger, 'GET', `venue-ops/report?from=${day(-2)}&to=${day(12)}`)).status, 403);
  for (const q of ['from=2027-02-02&to=2027-01-01', `from=${day(0)}&to=${day(200)}`, 'from=abc&to=2027-01-01', '']) assert.equal((await call(v.owner, 'GET', `venue-ops/report?${q}`)).status, 422);
  // an owner of another venue sees only their own cluster
  const other = await mkVenue(['Sân Khác']); assert.equal((await ok(call(other.owner, 'GET', `venue-ops/report?from=${day(-2)}&to=${day(12)}`))).cluster.bookings, 0);
  // calendar lists every status of the day for operators, including matches/maintenance occupancy
  await ok(call(f.org, 'POST', `organizations/${k.ORG}/blocks`, { kind: 'PITCH', targetId: P, startsAt: at(D, 20), endsAt: at(D, 21), reason: 'Bảo trì', hardness: 'HARD' }), 201);
  const cal = await ok(call(v.owner, 'GET', `venue-ops/venues/${v.id}/calendar?date=${day(D)}`)); assert.ok(cal.occupancy.some(o => o.kind === 'MAINTENANCE')); assert.ok(cal.bookings.some(x => x.status === 'EXPIRED'));
});

test('EX-02..05 security: anonymous requests, strangers, garbage bodies and unknown ids never leak or crash', async () => {
  const { call, ok, customer, mkVenue, body } = k; const v = await mkVenue(); const c = await customer(); const stranger = await customer();
  const b = await ok(call(c, 'POST', 'bookings', body(v, v.pitches[0], 4, 8, 9)), 201);
  const privateRoutes = [['POST', 'bookings', body(v, v.pitches[0], 4, 8, 9)], ['GET', 'bookings/mine'], ['GET', `bookings/${b.id}`], ['POST', `bookings/${b.id}/confirm`, {}], ['POST', `bookings/${b.id}/reject`, { reason: 'abc' }], ['POST', `bookings/${b.id}/cancel`, { reason: 'abc' }],
    ['POST', `bookings/${b.id}/reschedule`, {}], ['POST', `bookings/${b.id}/complete`, {}], ['POST', `bookings/${b.id}/no-show`, {}], ['POST', `bookings/${b.id}/payments`, {}], ['GET', 'venue-ops/venues'], ['GET', 'venue-ops/report?from=2027-01-01&to=2027-01-02'],
    ['PUT', `venue-ops/venues/${v.id}/settings`, {}], ['GET', `venue-ops/venues/${v.id}/price-rules`], ['POST', `venue-ops/venues/${v.id}/price-rules`, {}], ['DELETE', `venue-ops/venues/${v.id}/price-rules/${randomUUID()}`], ['GET', `venue-ops/venues/${v.id}/staff`], ['POST', `venue-ops/venues/${v.id}/staff`, {}], ['DELETE', `venue-ops/venues/${v.id}/staff/${randomUUID()}`], ['GET', `venue-ops/venues/${v.id}/calendar`]];
  for (const [m, p, bd] of privateRoutes) assert.equal((await call(null, m, p, bd)).status, 401, `${m} ${p} anonymous`);
  const readable = new Set(['GET bookings/mine', 'GET venue-ops/venues']);
  for (const [m, p, bd] of privateRoutes) { const r = await call(stranger, m, p, bd); assert.ok(r.status < 500 && (r.status >= 300 || readable.has(`${m} ${p}`)), `${m} ${p} stranger -> ${r.status}`); }
  const garbage = [[], 'text', 12345, null, { a: { b: [1, 2] } }, { reason: 'x'.repeat(5000), kind: "'; DROP TABLE users;--", amount: '1e99', startsAt: '<script>' }];
  for (const [m, p] of privateRoutes.filter(r => r[0] === 'POST' || r[0] === 'PUT')) for (const g of garbage) for (const who of [c, v.owner]) { const r = await call(who, m, p, g); assert.ok(r.status < 500, `${m} ${p} ${JSON.stringify(g).slice(0, 30)} -> ${r.status}`); }
  for (const id of ['not-a-uuid', randomUUID()]) for (const [m, p] of [['GET', `bookings/${id}`], ['POST', `bookings/${id}/confirm`], ['POST', `bookings/${id}/cancel`], ['GET', `venue-ops/venues/${id}/calendar`], ['GET', `public/venues/${id}`], ['GET', `public/venues/${id}/slots?date=2027-01-01`]]) assert.ok((await call(c, m, p, m === 'POST' ? {} : undefined)).status < 500, `${m} ${p}`);
  for (const q of ['area=' + "'; DROP TABLE venues;--", 'limit=0', 'limit=999', 'minPrice=abc', 'date=2027-02-30', 'amenity=' + 'x'.repeat(300)]) assert.ok((await call(null, 'GET', `public/venues?${encodeURIComponent(q).replace(/%3D/, '=')}`)).status < 500, q);
  assert.equal((await f.db.query("SELECT to_regclass('public.venues') AS t")).rows[0].t, 'venues');
  // no personal contact data in public payloads
  const pub = JSON.stringify(await ok(call(null, 'GET', `public/venues?area=${encodeURIComponent(v.area)}&date=${day(4)}`))) + JSON.stringify(await ok(call(null, 'GET', `public/venues/${v.id}/slots?date=${day(4)}`)));
  assert.ok(!pub.includes('0901234567') && !pub.includes(b.code));
});
