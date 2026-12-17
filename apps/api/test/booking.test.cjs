process.env.BOOKING_ENABLED = 'true'; // Explicit opt-in for extension tests.
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { start } = require('./fixture.cjs');
const { kit, day, at, isoDow, POLICY } = require('./booking-kit.cjs');

let f; let k;
before(async () => { f = await start(); k = kit(f); });
after(async () => { await f.stop(); });

test('EX-01/02 roles, settings, published-policy gate, public search and live slots', async () => {
  const { call, ok, body, bind, customer, rules, ORG } = k;
  const v = await ok(call(f.org, 'POST', `organizations/${ORG}/venues`, { name: `Sân Mới ${f.tag}`, pitches: ['Sân 1', 'Sân 2'] }), 201);
  const owner = await customer(); const staff = await customer(); const stranger = await customer(); await bind(owner, 'VENUE_OWNER', v.id); await bind(staff, 'VENUE_STAFF', v.id);
  const area = `Phường ${f.tag}`;
  // not open for booking: neutral 404 and no hold possible
  assert.equal((await call(null, 'GET', `public/venues/${v.id}`)).status, 404);
  assert.equal((await call(stranger, 'POST', 'bookings', body(v, v.pitches[0].id, 4, 8, 9))).status, 404);
  // roles
  assert.equal((await call(stranger, 'PUT', `venue-ops/venues/${v.id}/settings`, { area })).status, 403);
  assert.equal((await call(staff, 'PUT', `venue-ops/venues/${v.id}/settings`, { area })).status, 403, 'staff cannot change settings');
  assert.equal((await call(staff, 'POST', `venue-ops/venues/${v.id}/price-rules`, { name: 'x1', daysOfWeek: [1], startMinute: 0, endMinute: 60, pricePerHour: 1 })).status, 403);
  assert.equal((await ok(call(staff, 'GET', 'venue-ops/venues'))).venues[0].role, 'STAFF'); assert.equal((await ok(call(owner, 'GET', 'venue-ops/venues'))).venues[0].role, 'OWNER');
  assert.deepEqual((await ok(call(stranger, 'GET', 'venue-ops/venues'))).venues, []);
  assert.equal((await ok(call(staff, 'GET', `venue-ops/venues/${v.id}/price-rules`))).rules.length, 0);
  // gates before opening: published policy first, then at least one price rule
  assert.equal((await call(owner, 'PUT', `venue-ops/venues/${v.id}/settings`, { bookingEnabled: true })).body.code, 'POLICY_NOT_PUBLISHED');
  for (const bad of [{ tiers: [{ minHoursBefore: 24, chargePercent: 0 }], rescheduleMinHoursBefore: 1, maxReschedules: 1 }, // no zero tier
    { tiers: [{ minHoursBefore: 24, chargePercent: 80 }, { minHoursBefore: 0, chargePercent: 20 }], rescheduleMinHoursBefore: 1, maxReschedules: 1 }, // charge falls as start approaches
    { tiers: [{ minHoursBefore: 0, chargePercent: 101 }], rescheduleMinHoursBefore: 1, maxReschedules: 1 }, { tiers: [], rescheduleMinHoursBefore: 1, maxReschedules: 1 }, 'x'])
    assert.equal((await call(owner, 'PUT', `venue-ops/venues/${v.id}/settings`, { cancellationPolicy: bad })).status, 422);
  const pub = await ok(call(owner, 'PUT', `venue-ops/venues/${v.id}/settings`, { area, cancellationPolicy: POLICY, amenities: ['WiFi', 'wifi', 'Nước uống'] }));
  assert.equal(pub.policyVersion, 1); assert.deepEqual(pub.amenities, ['wifi', 'nước uống']);
  assert.equal((await call(owner, 'PUT', `venue-ops/venues/${v.id}/settings`, { bookingEnabled: true })).body.code, 'NO_PRICE_RULES');
  assert.equal((await call(owner, 'POST', `venue-ops/venues/${v.id}/price-rules`, { name: 'Sai', daysOfWeek: [8], startMinute: 0, endMinute: 60, pricePerHour: 5 })).status, 422);
  assert.equal((await call(owner, 'POST', `venue-ops/venues/${v.id}/price-rules`, { name: 'Sai', daysOfWeek: [1], startMinute: 600, endMinute: 60, pricePerHour: 5 })).status, 422);
  await rules(owner, v.id);
  const open = await ok(call(owner, 'PUT', `venue-ops/venues/${v.id}/settings`, { bookingEnabled: true }));
  assert.equal(open.bookingEnabled, true); assert.equal(open.policyVersion, 1, 'saving other settings does not republish the policy');
  assert.equal((await ok(call(owner, 'PUT', `venue-ops/venues/${v.id}/settings`, { cancellationPolicy: { ...POLICY, maxReschedules: 2 } }))).policyVersion, 2);
  assert.equal((await call(owner, 'PUT', `venue-ops/venues/${v.id}/settings`, { openMinute: 360, closeMinute: 1385, slotMinutes: 60 })).status, 422);
  assert.ok((await f.db.query("SELECT 1 FROM audit_logs WHERE object_id=$1 AND action='VENUE_BOOKING_SETTINGS_UPDATED'", [v.id])).rowCount >= 2);

  // staff management by the owner only
  const hire = await f.actor(false); const email = (await f.db.query('SELECT email_normalized FROM users WHERE id=$1', [hire.user])).rows[0].email_normalized;
  assert.equal((await call(staff, 'POST', `venue-ops/venues/${v.id}/staff`, { email })).status, 403);
  const added = await ok(call(owner, 'POST', `venue-ops/venues/${v.id}/staff`, { email }), 201);
  assert.equal((await call(owner, 'POST', `venue-ops/venues/${v.id}/staff`, { email })).body.code, 'ROLE_EXISTS');
  assert.equal((await call(owner, 'POST', `venue-ops/venues/${v.id}/staff`, { email: `nobody-${f.tag}@example.invalid` })).body.code, 'USER_NOT_FOUND');
  assert.equal((await ok(call(hire, 'GET', 'venue-ops/venues'))).venues.length, 1);
  await ok(call(owner, 'DELETE', `venue-ops/venues/${v.id}/staff/${added.id}`));
  assert.equal((await ok(call(hire, 'GET', 'venue-ops/venues'))).venues.length, 0);
  // admin-granted venue owner role (the scoped role system is extended, not bypassed)
  const admin = await f.actor(false); await f.db.query("INSERT INTO role_bindings(user_id,role,scope_type) VALUES($1,'ADMIN','SYSTEM')", [admin.user]);
  const heir = await f.actor(false);
  const grant = await ok(call(admin, 'POST', 'admin/roles', { userId: heir.user, role: 'VENUE_OWNER', scopeType: 'VENUE', scopeId: v.id, reason: 'Chủ sân thử nghiệm' }), 201);
  assert.equal((await ok(call(heir, 'GET', 'venue-ops/venues'))).venues[0].role, 'OWNER');
  assert.equal((await call(admin, 'POST', 'admin/roles', { userId: heir.user, role: 'VENUE_OWNER', scopeType: 'ORGANIZATION', scopeId: ORG, reason: 'Sai phạm vi' })).status, 403);
  await ok(call(admin, 'DELETE', `admin/roles/${grant.id}`, { reason: 'Thu hồi vai trò thử' }));
  assert.equal((await ok(call(heir, 'GET', 'venue-ops/venues'))).venues.length, 0);

  // public search: area / amenity / price range / date availability, never cached
  const raw = await fetch(`${f.base}/api/v1/public/venues?area=${encodeURIComponent(area)}`); assert.equal(raw.headers.get('cache-control'), 'no-store');
  const found = (await raw.json()).venues; assert.equal(found.length, 1); assert.equal(found[0].id, v.id); assert.equal(found[0].fromPricePerHour, 150000); assert.equal(found[0].toPricePerHour, 400000); assert.equal(found[0].pitchCount, 2);
  const q = async s => (await ok(call(null, 'GET', `public/venues?${s}`))).venues.map(x => x.id);
  assert.deepEqual(await q(`area=${encodeURIComponent(area)}&amenity=${encodeURIComponent('wifi,nước uống')}`), [v.id]);
  assert.deepEqual(await q(`area=${encodeURIComponent(area)}&amenity=pool`), []);
  assert.deepEqual(await q(`area=${encodeURIComponent(area)}&minPrice=350000&maxPrice=500000`), [v.id]);
  assert.deepEqual(await q(`area=${encodeURIComponent(area)}&minPrice=500001`), []);
  assert.equal((await call(null, 'GET', 'public/venues?minPrice=9&maxPrice=1')).status, 422);
  assert.deepEqual(await q('area=%25'), []); // LIKE wildcards are escaped
  const dated = (await ok(call(null, 'GET', `public/venues?area=${encodeURIComponent(area)}&date=${day(6)}&available=1`))).venues[0]; assert.equal(dated.availableSlots, 2 * 17);
  const detail = await ok(call(null, 'GET', `public/venues/${v.id}`)); assert.equal(detail.pitches.length, 2); assert.equal(detail.cancellationPolicy.version, 2); assert.equal(detail.holdMinutes, 10);
  const slots = await ok(call(null, 'GET', `public/venues/${v.id}/slots?date=${day(6)}`)); assert.equal(slots.pitches.length, 2); assert.equal(slots.pitches[0].slots.length, 17);
  assert.ok(slots.pitches[0].slots.every(s => s.status === 'AVAILABLE' && s.price > 0));
  assert.equal((await call(null, 'GET', `public/venues/${v.id}/slots?date=2027-13-45`)).status, 422);
  assert.equal((await call(null, 'POST', 'bookings', body(v, v.pitches[0].id, 4, 8, 9))).status, 401);
});

test('EX-02 server-side pricing, validation, idempotency and hold limit', async () => {
  const { call, ok, body, customer, mkVenue, callWithKey } = k; const v = await mkVenue(); const c = await customer(); const D = 5; const peak = [6, 7].includes(isoDow(day(D))) ? 400000 : 300000;
  // the client "price" is ignored: 16:00–19:00 (3h, so the long-booking rule applies to the day band) = 1h at 150k + 2h peak, computed from the rules
  const b1 = await ok(call(c, 'POST', 'bookings', body(v, v.pitches[0], D, 16, 19, { totalAmount: 1, price: 1, amount: 1 })), 201);
  assert.equal(b1.status, 'HELD'); assert.equal(b1.totalAmount, 150000 + 2 * peak); assert.equal(b1.lines.length, 2); assert.equal(b1.currency, 'VND');
  assert.match(b1.code, /^FL-[A-HJKMNP-Z2-9]{4}-[A-HJKMNP-Z2-9]{4}$/); assert.equal(b1.policy.version, 1); assert.equal(b1.policy.tiers.length, 3);
  const left = (Date.parse(b1.expiresAt) - Date.now()) / 60000; assert.ok(left > 9 && left <= 10.01, `hold lasts 10 minutes, got ${left}`);
  assert.equal(b1.history[0].to, 'HELD'); assert.equal(b1.contactPhone, '0901234567'); assert.equal(b1.contactMasked, false);
  assert.deepEqual((await f.db.query('SELECT unit_price_per_hour::int AS u,amount::int AS a FROM booking_lines WHERE booking_id=$1 ORDER BY starts_at', [b1.id])).rows, [{ u: 150000, a: 150000 }, { u: peak, a: 2 * peak }]);
  // duration rule: 2h in the day band is cheaper per hour
  const b2 = await ok(call(c, 'POST', 'bookings', body(v, v.pitches[0], D, 8, 10)), 201); assert.equal(b2.totalAmount, 300000); assert.equal(b2.lines[0].ruleName, 'Đặt dài từ 2 giờ');
  assert.notEqual(b1.code, b2.code);
  // invalid windows
  const bad = async (h1, h2, code, n = D) => { const r = await call(c, 'POST', 'bookings', body(v, v.pitches[1], n, h1, h2)); assert.equal(r.status, 422, JSON.stringify(r.body)); assert.equal(r.body.code, code); };
  await bad(5, 7, 'OUTSIDE_OPENING_HOURS'); await bad(22, 24, 'OUTSIDE_OPENING_HOURS'); await bad(8, 8, 'INVALID_BOOKING_TIME'); await bad(9, 8, 'INVALID_BOOKING_TIME');
  await bad(6, 12, 'INVALID_BOOKING_TIME'); await bad(8, 9, 'INVALID_BOOKING_TIME', -1); await bad(8, 9, 'INVALID_BOOKING_TIME', 400);
  assert.equal((await call(c, 'POST', 'bookings', { ...body(v, v.pitches[1], D, 8, 9), startsAt: at(D, 8, 30), endsAt: at(D, 9, 30) })).body.code, 'INVALID_BOOKING_TIME');
  assert.equal((await call(c, 'POST', 'bookings', { ...body(v, v.pitches[1], D, 8, 9), startsAt: '2027-01-01T08:00:00' })).status, 422);
  assert.equal((await call(c, 'POST', 'bookings', body(v, v.pitches[1], D, 8, 9, { contactPhone: 'abc' }))).status, 422);
  assert.equal((await call(c, 'POST', 'bookings', body(v, v.pitches[1], D, 8, 9, { contactName: ' ' }))).status, 422);
  assert.equal((await call(c, 'POST', 'bookings', body(v, v.pitches[1], D, 8, 9, { status: 'CONFIRMED' }))).status, 400, 'unknown field rejected');
  assert.equal((await call(c, 'POST', 'bookings', body(v, randomUUID(), D, 8, 9))).status, 422);
  const other = await mkVenue(['Sân Khác']); assert.equal((await call(c, 'POST', 'bookings', body(v, other.pitches[0], D, 8, 9))).status, 422, 'pitch of another venue');
  assert.equal((await call(c, 'POST', 'bookings', body(v, v.pitches[1], D, 8, 9, { venueId: randomUUID() }))).status, 404);
  await f.db.query("UPDATE pitches SET status='INACTIVE' WHERE id=$1", [v.pitches[1]]); assert.equal((await call(c, 'POST', 'bookings', body(v, v.pitches[1], D, 8, 9))).status, 422);
  await f.db.query("UPDATE pitches SET status='ACTIVE' WHERE id=$1", [v.pitches[1]]);
  // idempotency: same key + same request = the same booking; same key + another request is refused
  const key = randomUUID(); const first = await callWithKey(c, 'POST', 'bookings', body(v, v.pitches[1], D, 14, 15), key); const again = await callWithKey(c, 'POST', 'bookings', body(v, v.pitches[1], D, 14, 15), key);
  assert.equal(first.status, 201); assert.equal(again.status, 201); assert.equal(again.body.id, first.body.id); assert.equal(again.body.duplicate, true);
  assert.equal((await f.db.query('SELECT count(*)::int AS n FROM bookings WHERE pitch_id=$1 AND starts_at=$2', [v.pitches[1], new Date(at(D, 14)).toISOString()])).rows[0].n, 1);
  assert.equal((await callWithKey(c, 'POST', 'bookings', body(v, v.pitches[1], D, 15, 16), key)).body.code, 'IDEMPOTENCY_KEY_REUSED');
  assert.equal((await callWithKey(c, 'POST', 'bookings', body(v, v.pitches[1], D, 15, 16), 'not-a-uuid')).status, 422);
  // too many unconfirmed holds by one account
  const hoarder = await customer(); for (let h = 6; h < 11; h++) await ok(call(hoarder, 'POST', 'bookings', body(v, v.pitches[0], 8, h, h + 1)), 201);
  const limited = await call(hoarder, 'POST', 'bookings', body(v, v.pitches[0], 8, 12, 13)); assert.equal(limited.status, 429); assert.equal(limited.body.code, 'HOLD_LIMIT');
});

test('EX-03 eight customers hold one slot concurrently: exactly one wins and the ledger has no overlap', async () => {
  const { call, ok, body, customer, mkVenue } = k; const v = await mkVenue(['Sân Đua']); const buyers = []; for (let i = 0; i < 8; i++) buyers.push(await customer());
  const results = await Promise.all(buyers.map(b => call(b, 'POST', 'bookings', body(v, v.pitches[0], 7, 18, 19))));
  const wins = results.filter(r => r.status === 201); const losses = results.filter(r => r.status === 409);
  assert.equal(wins.length, 1, JSON.stringify(results.map(r => r.status))); assert.equal(losses.length, 7); assert.ok(losses.every(r => r.body.code === 'SLOT_TAKEN' && r.body.conflict === 'HELD'));
  assert.equal((await f.db.query("SELECT count(*)::int AS n FROM bookings WHERE pitch_id=$1 AND status='HELD'", [v.pitches[0]])).rows[0].n, 1);
  assert.equal((await f.db.query('SELECT count(*)::int AS n FROM resource_reservations r JOIN resources x ON x.id=r.resource_id WHERE x.pitch_id=$1 AND r.active', [v.pitches[0]])).rows[0].n, 1);
  // overlapping (not identical) intervals exclude each other; adjacent ones do not
  assert.equal((await call(buyers[1], 'POST', 'bookings', body(v, v.pitches[0], 7, 17, 19))).body.code, 'SLOT_TAKEN');
  await ok(call(buyers[2], 'POST', 'bookings', body(v, v.pitches[0], 7, 19, 20)), 201); await ok(call(buyers[3], 'POST', 'bookings', body(v, v.pitches[0], 7, 17, 18)), 201);
  // availability is read straight from the ledger: the held slot is visible immediately and reveals no booking details
  const s18 = await k.slotAt(v, v.pitches[0], 7, 18); assert.equal(s18.status, 'HELD'); assert.equal(s18.price, undefined);
  assert.ok(!JSON.stringify(s18).includes(wins[0].body.code));
  // concurrent reschedules into one free slot: one wins
  const a = await k.confirmed(v, buyers[2], v.pitches[0], 7, 8, 9); const b = await k.confirmed(v, buyers[3], v.pitches[0], 7, 9, 10);
  const moves = await Promise.all([[buyers[2], a], [buyers[3], b]].map(([who, bk]) => call(who, 'POST', `bookings/${bk.id}/reschedule`, { startsAt: at(7, 12), endsAt: at(7, 13), reason: 'Cùng muốn giờ này' })));
  assert.deepEqual(moves.map(m => m.status).sort(), [200, 409]);
});

test('EX-03 hold expiry without a cron: stale holds free the slot, confirm after expiry is refused', async () => {
  const { call, ok, body, customer, mkVenue, expire, state, liveRes } = k; const v = await mkVenue(['Sân Hết Hạn']); const c1 = await customer(); const c2 = await customer(); const P = v.pitches[0];
  const b1 = await ok(call(c1, 'POST', 'bookings', body(v, P, 9, 10, 11)), 201);
  await expire(b1.id); // the 10 minutes elapsed; no sweeper ran
  assert.equal((await state(b1.id)).status, 'HELD', 'not swept yet');
  assert.equal((await k.slotAt(v, P, 9, 10)).status, 'AVAILABLE', 'availability ignores stale holds without any sweep');
  assert.equal((await ok(call(c1, 'GET', `bookings/${b1.id}`))).status, 'EXPIRED', 'reads report the effective status');
  assert.equal((await ok(call(c1, 'GET', 'bookings/mine?status=EXPIRED'))).bookings.length, 1);
  // confirm after expires_at: refused with a clear code, and the slot is released for good
  const late = await call(v.staff, 'POST', `bookings/${b1.id}/confirm`, {}); assert.equal(late.status, 409); assert.equal(late.body.code, 'HOLD_EXPIRED');
  assert.equal((await state(b1.id)).status, 'EXPIRED'); assert.equal(await liveRes(b1.id), 0);
  assert.equal((await call(v.staff, 'POST', `bookings/${b1.id}/confirm`, {})).body.code, 'BOOKING_STATE_INVALID');
  assert.deepEqual((await ok(call(c1, 'GET', `bookings/${b1.id}`))).history.map(h => [h.from, h.to, h.actorRole]), [[null, 'HELD', 'CUSTOMER'], ['HELD', 'EXPIRED', 'SYSTEM']]);
  // re-book: the stale hold is expired INSIDE the new hold's transaction
  const b2 = await ok(call(c1, 'POST', 'bookings', body(v, P, 9, 12, 13)), 201); await expire(b2.id);
  const b3 = await ok(call(c2, 'POST', 'bookings', body(v, P, 9, 12, 13)), 201); assert.equal(b3.status, 'HELD');
  assert.equal((await state(b2.id)).status, 'EXPIRED'); assert.equal(await liveRes(b2.id), 0); assert.equal(await liveRes(b3.id), 1);
  assert.equal((await f.db.query("SELECT count(*)::int AS n FROM booking_status_history WHERE booking_id=$1 AND actor_role='SYSTEM' AND to_status='EXPIRED'", [b2.id])).rows[0].n, 1);
  // a confirmed booking never expires
  const conf = await ok(call(v.staff, 'POST', `bookings/${b3.id}/confirm`, {})); assert.equal(conf.status, 'CONFIRMED'); assert.equal(conf.expiresAt, null);
  assert.equal((await ok(call(c2, 'GET', `bookings/${b3.id}`))).status, 'CONFIRMED');
  // an expired hold does not block maintenance on the same pitch
  const b4 = await ok(call(c1, 'POST', 'bookings', body(v, P, 9, 15, 16)), 201); await expire(b4.id);
  await ok(call(f.org, 'POST', `organizations/${k.ORG}/blocks`, { kind: 'PITCH', targetId: P, startsAt: at(9, 15), endsAt: at(9, 16), reason: 'Bảo trì đèn', hardness: 'HARD' }), 201);
  assert.equal((await state(b4.id)).status, 'EXPIRED');
  // the history table is append-only
  await assert.rejects(f.db.query("UPDATE booking_status_history SET reason='x' WHERE booking_id=$1", [b1.id]), /IMMUTABLE_RECORD/);
  await assert.rejects(f.db.query('DELETE FROM booking_status_history WHERE booking_id=$1', [b1.id]), /IMMUTABLE_RECORD/);
});

test('EX-02 confirm/reject, ownership and contact privacy by role', async () => {
  const { call, ok, body, customer, mkVenue, liveRes } = k; const v = await mkVenue(); const w = await mkVenue(['Sân Của Người Khác']); const c = await customer(); const c2 = await customer(); const stranger = await customer();
  const b = await ok(call(c, 'POST', 'bookings', body(v, v.pitches[0], 4, 8, 9, { note: 'Mang theo bóng' })), 201);
  assert.equal((await call(stranger, 'GET', `bookings/${b.id}`)).status, 404); assert.equal((await call(c2, 'GET', `bookings/${b.id}`)).status, 404);
  assert.equal((await call(w.owner, 'GET', `bookings/${b.id}`)).status, 404, 'owner of another venue'); assert.equal((await call(null, 'GET', `bookings/${b.id}`)).status, 401);
  const asStaff = await ok(call(v.staff, 'GET', `bookings/${b.id}`)); assert.equal(asStaff.contactPhone, '0901234567'); assert.equal(asStaff.note, 'Mang theo bóng'); assert.equal(asStaff.contactMasked, false);
  const asOrganizer = await ok(call(f.org, 'GET', `bookings/${b.id}`)); assert.equal(asOrganizer.contactMasked, false, 'P22.11: owning organizer = venue owner'); assert.equal(asOrganizer.contactPhone, '0901234567'); assert.equal(asOrganizer.note, 'Mang theo bóng');
  const asOther = await call(w.owner, 'GET', `bookings/${b.id}`); assert.equal(asOther.status, 404);
  assert.ok((await ok(call(c, 'GET', 'bookings/mine'))).bookings.some(x => x.id === b.id)); assert.equal((await ok(call(c2, 'GET', 'bookings/mine'))).bookings.length, 0);
  assert.equal((await call(c, 'POST', `bookings/${b.id}/confirm`, {})).status, 403, 'a customer cannot confirm their own booking');
  assert.equal((await call(stranger, 'POST', `bookings/${b.id}/confirm`, {})).status, 404); assert.equal((await call(w.owner, 'POST', `bookings/${b.id}/confirm`, {})).status, 404);
  assert.equal((await call(v.staff, 'POST', `bookings/${b.id}/confirm`, { expectedVersion: 99 })).body.code, 'VERSION_CONFLICT');
  const conf = await ok(call(v.staff, 'POST', `bookings/${b.id}/confirm`, { expectedVersion: 1 })); assert.equal(conf.status, 'CONFIRMED'); assert.equal(conf.version, 2);
  assert.equal((await call(v.owner, 'POST', `bookings/${b.id}/confirm`, {})).body.code, 'BOOKING_STATE_INVALID');
  assert.equal((await call(v.owner, 'POST', `bookings/${b.id}/reject`, { reason: 'Muộn rồi' })).body.code, 'BOOKING_STATE_INVALID');
  // reject frees the slot
  const r = await ok(call(c2, 'POST', 'bookings', body(v, v.pitches[1], 4, 8, 9)), 201);
  assert.equal((await call(v.staff, 'POST', `bookings/${r.id}/reject`, {})).status, 422, 'reason required'); assert.equal((await call(c2, 'POST', `bookings/${r.id}/reject`, { reason: 'Tôi từ chối' })).status, 403);
  const rejected = await ok(call(v.staff, 'POST', `bookings/${r.id}/reject`, { reason: 'Sân đang sửa chữa' })); assert.equal(rejected.status, 'REJECTED'); assert.equal(await liveRes(r.id), 0);
  assert.equal((await k.slotAt(v, v.pitches[1], 4, 8)).status, 'AVAILABLE');
  // operating calendar is venue scoped
  const cal = await ok(call(v.staff, 'GET', `venue-ops/venues/${v.id}/calendar?date=${day(4)}&days=2`)); assert.equal(cal.bookings.length, 2); assert.ok(cal.bookings.every(x => x.contactPhone === '0901234567'));
  assert.ok((await ok(call(f.org, 'GET', `venue-ops/venues/${v.id}/calendar?date=${day(4)}`))).bookings.every(x => !x.contactMasked));
  for (const who of [c, stranger, w.owner]) assert.equal((await call(who, 'GET', `venue-ops/venues/${v.id}/calendar?date=${day(4)}`)).status, 403);
  assert.equal((await call(v.owner, 'GET', `venue-ops/venues/${v.id}/calendar?date=${day(4)}&days=99`)).status, 422);
  // a revoked venue role stops working immediately
  await f.db.query("UPDATE role_bindings SET revoked_at=now() WHERE user_id=$1 AND role='VENUE_STAFF'", [v.staff.user]);
  assert.equal((await call(v.staff, 'GET', `venue-ops/venues/${v.id}/calendar?date=${day(4)}`)).status, 403);
  assert.equal((await call(v.staff, 'POST', `bookings/${b.id}/complete`, {})).status, 404);
});

test('EX-03 maintenance and league matches share one ledger: collisions refused both ways, publishing respects bookings', async () => {
  const { call, ok, body, customer, mkVenue, ORG } = k; const v = await mkVenue(['Sân Giải 1', 'Sân Giải 2']); const [P1, P2] = v.pitches; const c = await customer(); const c2 = await customer();
  // --- maintenance block <-> booking ---
  await ok(call(f.org, 'POST', `organizations/${ORG}/blocks`, { kind: 'PITCH', targetId: P1, startsAt: at(12, 9), endsAt: at(12, 11), reason: 'Bảo trì mặt cỏ', hardness: 'HARD' }), 201);
  const blocked = await call(c, 'POST', 'bookings', body(v, P1, 12, 10, 11)); assert.equal(blocked.status, 409); assert.equal(blocked.body.code, 'SLOT_TAKEN'); assert.equal(blocked.body.conflict, 'MAINTENANCE');
  assert.equal((await k.slotAt(v, P1, 12, 9)).status, 'MAINTENANCE');
  await ok(call(c, 'POST', 'bookings', body(v, P1, 12, 11, 12)), 201); // adjacent is fine
  const live = await ok(call(c, 'POST', 'bookings', body(v, P1, 12, 14, 15)), 201); await ok(call(v.owner, 'POST', `bookings/${live.id}/confirm`, {}));
  const later = await call(f.org, 'POST', `organizations/${ORG}/blocks`, { kind: 'PITCH', targetId: P1, startsAt: at(12, 14), endsAt: at(12, 16), reason: 'Bảo trì muộn', hardness: 'HARD' }); assert.equal(later.status, 409); assert.equal(later.body.code, 'RESOURCE_CONFLICT');
  await ok(call(f.org, 'POST', `organizations/${ORG}/blocks`, { kind: 'PITCH', targetId: P1, startsAt: at(12, 14), endsAt: at(12, 16), reason: 'Ưu tiên mềm', hardness: 'SOFT' }), 201); // SOFT does not reserve
  // --- league: a draft that plans a match on the pitch ---
  const s = await f.season(4);
  const refs = []; for (let i = 0; i < 2; i++) { const email = `ref-${randomUUID()}@example.invalid`; f.users.push((await f.db.query("INSERT INTO users(email_normalized,display_name,status,email_verified_at) VALUES($1,'Synthetic Referee','ACTIVE',now()) RETURNING id", [email])).rows[0].id); refs.push(email); }
  const crew = await ok(call(f.org, 'POST', `organizations/${ORG}/referee-teams`, { name: `Tổ ${f.tag} ${Date.now()}`, refereeEmails: refs }), 201);
  const v1 = await ok(call(f.org, 'POST', `seasons/${s.id}/schedules`, { reason: 'Lịch cùng sân khách đặt' }), 201);
  assert.equal((await ok(call(f.org, 'POST', `seasons/${s.id}/schedules/${v1.id}/auto`, { days: 60, pitchIds: [P1, P2], refereeTeamIds: [crew.id] }))).assigned, 12);
  const detail = await ok(call(f.org, 'GET', `seasons/${s.id}/schedules/${v1.id}`));
  const firstMatch = detail.matches.filter(m => m.assignment).sort((a, b) => a.assignment.startsAt.localeCompare(b.assignment.startsAt))[0]; const first = firstMatch.assignment;
  const local = new Date(Date.parse(first.startsAt) + 7 * 3600e3); const hour = local.getUTCHours(); const mDay = local.toISOString().slice(0, 10);
  const sameSlot = (h1, h2) => ({ venueId: v.id, pitchId: first.pitchId, startsAt: `${mDay}T${String(h1).padStart(2, '0')}:00:00+07:00`, endsAt: `${mDay}T${String(h2).padStart(2, '0')}:00:00+07:00`, contactName: 'Khách Cùng Giờ', contactPhone: '0907654321' });
  // (a) an EXPIRED hold is ignored by validation; (b) a live hold is a hard block for validation and publication
  const stale = await ok(call(c, 'POST', 'bookings', sameSlot(hour, hour + 1)), 201); await k.expire(stale.id);
  assert.equal((await ok(call(f.org, 'POST', `seasons/${s.id}/schedules/${v1.id}/validate`, {}))).valid, true, 'an expired hold must not block the planner');
  assert.equal((await call(c, 'POST', `bookings/${stale.id}/cancel`, { reason: 'Dọn giữ chỗ cũ' })).body.code, 'HOLD_EXPIRED');
  const mine = await ok(call(c, 'POST', 'bookings', sameSlot(hour, hour + 1)), 201);
  const bad = await ok(call(f.org, 'POST', `seasons/${s.id}/schedules/${v1.id}/validate`, {})); assert.equal(bad.valid, false); assert.ok(bad.violations.some(x => x.code === 'RESOURCE_BLOCKED'));
  const clash = await call(f.org, 'POST', `seasons/${s.id}/schedules/${v1.id}/publish`, { reason: 'Khách đang giữ sân' }); assert.equal(clash.status, 409);
  // P22.08: the organizer is told which occupant blocks the publication (no customer contact)
  assert.ok(bad.violations.some(x => x.code === 'RESOURCE_BLOCKED' && x.message.includes(mine.code)), 'the violation names the booking code');
  assert.ok(!JSON.stringify(bad).includes('0901234567'), 'never the customer contact');
  // a request waiting for the venue (REQUESTED) blocks the planner too
  await ok(call(c, 'POST', `bookings/${mine.id}/submit`, { expectedVersion: mine.version }));
  assert.ok((await ok(call(f.org, 'POST', `seasons/${s.id}/schedules/${v1.id}/validate`, {}))).violations.some(x => x.code === 'RESOURCE_BLOCKED' && x.message.includes('chờ xác nhận')));
  assert.equal((await ok(call(c, 'POST', `bookings/${mine.id}/cancel`, { reason: 'Đổi ý, nhả sân' }))).status, 'CANCELLED');
  assert.equal((await ok(call(f.org, 'POST', `seasons/${s.id}/schedules/${v1.id}/validate`, {}))).valid, true);
  // --- the race: BTC publishes while a customer holds the very same slot: exactly one wins, never two occupants ---
  const [pub, held] = await Promise.all([call(f.org, 'POST', `seasons/${s.id}/schedules/${v1.id}/publish`, { reason: 'Công bố đồng thời' }), call(c2, 'POST', 'bookings', sameSlot(hour, hour + 1))]);
  const publishWon = pub.status === 200; const holdWon = held.status === 201;
  assert.equal(Number(publishWon) + Number(holdWon), 1, `exactly one side wins: publish ${pub.status} ${JSON.stringify(pub.body).slice(0, 160)}, hold ${held.status} ${JSON.stringify(held.body).slice(0, 160)}`);
  if (publishWon) { assert.equal(held.body.code, 'SLOT_TAKEN'); assert.equal(held.body.conflict, 'MATCH'); } else {
    assert.equal(pub.status, 409);
    if (pub.body.code === 'RESOURCE_CONFLICT') { assert.equal(pub.body.fieldErrors.conflict[0], 'BOOKING'); assert.equal(pub.body.fieldErrors.conflict[2], held.body.code); } // P22.08: names the booking
  }
  const overlaps = (await f.db.query(`SELECT count(*)::int AS n FROM resource_reservations a JOIN resource_reservations b ON a.resource_id=b.resource_id AND a.id<b.id AND a.active AND b.active AND tstzrange(a.starts_at,a.ends_at)&&tstzrange(b.starts_at,b.ends_at)
    JOIN resources r ON r.id=a.resource_id WHERE r.pitch_id=ANY($1)`, [[P1, P2]])).rows[0].n; assert.equal(overlaps, 0, 'no double occupancy');
  if (!publishWon) { // the customer won this time: release the slot so the schedule can be published and the reverse direction checked
    await ok(call(c2, 'POST', `bookings/${held.body.id}/cancel`, { reason: 'Nhường sân cho giải' }));
    await ok(call(f.org, 'POST', `seasons/${s.id}/schedules/${v1.id}/validate`, {})); await ok(call(f.org, 'POST', `seasons/${s.id}/schedules/${v1.id}/publish`, { reason: 'Công bố sau khi khách nhả' }));
  }
  // --- reverse direction: the published match blocks customers on that pitch/time ---
  const afterMatch = await call(c, 'POST', 'bookings', sameSlot(hour, hour + 1)); assert.equal(afterMatch.status, 409); assert.equal(afterMatch.body.code, 'SLOT_TAKEN'); assert.equal(afterMatch.body.conflict, 'MATCH');
  const grid = (await ok(call(null, 'GET', `public/venues/${v.id}/slots?date=${mDay}&pitchId=${first.pitchId}`))).pitches[0].slots.find(x => x.startsAt === new Date(Date.parse(sameSlot(hour, hour + 1).startsAt)).toISOString());
  assert.equal(grid.status, 'MATCH');
  // postponing the match frees the pitch (a reservation has exactly one source, so nothing is double-booked)
  await ok(call(f.org, 'POST', `seasons/${s.id}/matches/${firstMatch.id}/postpone`, { reason: 'Hoãn do mưa' }));
  assert.equal((await call(c, 'POST', 'bookings', sameSlot(hour, hour + 1))).status, 201);
  assert.equal((await f.db.query('SELECT count(*)::int AS n FROM resource_reservations WHERE num_nonnulls(assignment_id,block_id,booking_id)<>1')).rows[0].n, 0);
  await assert.rejects(f.db.query('INSERT INTO resource_reservations(resource_id,starts_at,ends_at) SELECT id,now()+interval \'400 days\',now()+interval \'401 days\' FROM resources LIMIT 1'), /one_source/);
});

test('EX-02 review fixes: organizer cannot self-grant venue role, hold cap holds under parallel load, sub-minute times and NUL are refused', async () => {
  const { call, ok, body, customer, mkVenue } = k; const v = await mkVenue(['Sân R1', 'Sân R2', 'Sân R3', 'Sân R4']); const c = await customer();
  // 1. P22.11: the owning organizer cannot add themselves as staff (already the owner) and sees full contacts
  const orgEmail = (await f.db.query('SELECT email_normalized FROM users WHERE id=$1', [f.org.user])).rows[0].email_normalized;
  const held = await ok(call(c, 'POST', 'bookings', body(v, v.pitches[0], 6, 8, 9)), 201);
  assert.equal((await call(f.org, 'POST', `venue-ops/venues/${v.id}/staff`, { email: orgEmail })).body.code, 'ALREADY_OWNER');
  assert.equal((await f.db.query("SELECT count(*)::int AS n FROM role_bindings WHERE user_id=$1 AND venue_id=$2", [f.org.user, v.id])).rows[0].n, 0);
  assert.equal((await ok(call(f.org, 'GET', `bookings/${held.id}`))).contactMasked, false);
  assert.equal((await call(v.owner, 'POST', `venue-ops/venues/${v.id}/staff`, { email: `a\u0000b-${f.tag}@example.com` })).status, 422);
  // 2. parallel holds by one account never exceed the cap of 5
  const racer = await customer(); const slots = [];
  for (const p of v.pitches) for (const h of [9, 10]) slots.push([p, h]);
  const results = await Promise.all(slots.map(([p, h]) => call(racer, 'POST', 'bookings', body(v, p, 6, h, h + 1))));
  assert.equal(results.filter(r => r.status === 201).length, 5, JSON.stringify(results.map(r => r.status)));
  assert.ok(results.filter(r => r.status !== 201).every(r => r.status === 429 && r.body.code === 'HOLD_LIMIT'));
  assert.equal((await f.db.query("SELECT count(*)::int AS n FROM bookings WHERE customer_id=$1 AND status='HELD'", [racer.user])).rows[0].n, 5);
  // 3. seconds in the window would shift the reservation into the next slot
  const P = v.pitches[1]; const sub = await call(c, 'POST', 'bookings', { ...body(v, P, 7, 10, 11), startsAt: at(7, 10).replace(':00+', ':30+'), endsAt: at(7, 11).replace(':00+', ':30+') });
  assert.equal(sub.status, 422, JSON.stringify(sub.body)); assert.equal(sub.body.code, 'INVALID_BOOKING_TIME');
  assert.equal((await call(c, 'POST', 'bookings', { ...body(v, P, 7, 10, 11), startsAt: at(7, 10).replace('+07:00', '.500+07:00') })).status, 422);
  await ok(call(c, 'POST', 'bookings', body(v, P, 7, 11, 12)), 201);
  const mv = await ok(call(c, 'POST', 'bookings', body(v, P, 7, 14, 15)), 201);
  assert.equal((await call(c, 'POST', `bookings/${mv.id}/reschedule`, { startsAt: at(7, 15).replace(':00+', ':30+'), endsAt: at(7, 16).replace(':00+', ':30+'), reason: 'Dời giờ' })).status, 422);
  // 4. NUL / control characters in free text are a 422, never a 500
  const bad = `Ab\u0000cd`;
  for (const extra of [{ contactName: bad }, { note: bad }, { note: 'x\u0001y' }]) { const r = await call(c, 'POST', 'bookings', body(v, v.pitches[2], 8, 8, 9, extra)); assert.equal(r.status, 422, JSON.stringify(r.body)); }
  assert.equal((await call(c, 'POST', `bookings/${mv.id}/cancel`, { reason: bad })).status, 422);
  assert.equal((await call(v.staff, 'POST', `bookings/${held.id}/reject`, { reason: bad })).status, 422);
  assert.equal((await call(v.owner, 'PUT', `venue-ops/venues/${v.id}/settings`, { description: bad })).status, 422);
  assert.equal((await call(v.owner, 'POST', `venue-ops/venues/${v.id}/price-rules`, { name: bad, daysOfWeek: [1], startMinute: 0, endMinute: 60, pricePerHour: 1 })).status, 422);
  assert.equal((await call(null, 'GET', 'public/venues?area=a%00b')).status, 422);
  assert.equal((await call(v.owner, 'PUT', `venue-ops/venues/${v.id}/settings`, { description: 'Dòng 1\nDòng 2\tTab' })).status, 200);
});
