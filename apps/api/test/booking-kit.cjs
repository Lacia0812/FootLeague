// Shared helpers for the EX-01..EX-05 booking tests (real API + PostgreSQL through fixture.cjs).
const { randomUUID } = require('node:crypto');

const DAY = 86_400_000;
/** Venue-local (UTC+7) date n days from now. */
const day = n => new Date(Date.now() + n * DAY + 7 * 3600e3).toISOString().slice(0, 10);
const at = (n, hh, mm = 0) => `${day(n)}T${String(hh).padStart(2, '0')}:${String(mm).padStart(2, '0')}:00+07:00`;
const isoDow = ymd => { const d = new Date(ymd + 'T00:00:00Z').getUTCDay(); return d === 0 ? 7 : d; };
const POLICY = { tiers: [{ minHoursBefore: 48, chargePercent: 0 }, { minHoursBefore: 24, chargePercent: 50 }, { minHoursBefore: 0, chargePercent: 100 }], rescheduleMinHoursBefore: 12, maxReschedules: 1 };

function kit(f) {
  const ORG = f.id('org'); let seq = 0;
  const call = (...a) => f.call(...a); const ok = (...a) => f.ok(...a);
  const body = (v, pitch, n, h1, h2, extra = {}) => ({ venueId: v.id, pitchId: pitch, startsAt: at(n, h1), endsAt: at(n, h2), contactName: 'Khách Thử Nghiệm', contactPhone: '0901234567', ...extra });
  const bind = (a, role, venueId) => f.db.query("INSERT INTO role_bindings(user_id,role,scope_type,venue_id) VALUES($1,$2,'VENUE',$3)", [a.user, role, venueId]);
  const customer = () => f.actor(false);
  async function rules(owner, venueId) {
    const base = { daysOfWeek: [1, 2, 3, 4, 5, 6, 7], startMinute: 360, endMinute: 1020, pricePerHour: 200000 };
    await ok(call(owner, 'POST', `venue-ops/venues/${venueId}/price-rules`, { name: 'Giờ thường', ...base }), 201);
    await ok(call(owner, 'POST', `venue-ops/venues/${venueId}/price-rules`, { name: 'Giờ vàng', ...base, startMinute: 1020, endMinute: 1380, pricePerHour: 300000 }), 201);
    await ok(call(owner, 'POST', `venue-ops/venues/${venueId}/price-rules`, { name: 'Cuối tuần giờ vàng', ...base, daysOfWeek: [6, 7], startMinute: 1020, endMinute: 1380, pricePerHour: 400000, priority: 1 }), 201);
    await ok(call(owner, 'POST', `venue-ops/venues/${venueId}/price-rules`, { name: 'Đặt dài từ 2 giờ', ...base, minDurationMinutes: 120, pricePerHour: 150000, priority: 5 }), 201);
  }
  /** A bookable venue: pitches through the organizer API, a venue owner and a staff member with venue-scoped roles, price rules, a published policy. */
  async function mkVenue(pitches = ['Sân A', 'Sân B'], extra = {}) {
    const n = ++seq;
    const v = await ok(call(f.org, 'POST', `organizations/${ORG}/venues`, { name: `Sân Đặt ${f.tag} ${n}`, pitches }), 201);
    const owner = await f.actor(false); const staff = await f.actor(false); await bind(owner, 'VENUE_OWNER', v.id); await bind(staff, 'VENUE_STAFF', v.id);
    await rules(owner, v.id);
    await ok(call(owner, 'PUT', `venue-ops/venues/${v.id}/settings`, { area: `Khu ${f.tag}-${n}`, amenities: ['wifi', 'đèn chiếu sáng', 'bãi đỗ xe'], contactPhone: '0281234567', description: 'Sân cỏ nhân tạo (dữ liệu thử)', cancellationPolicy: POLICY, bookingEnabled: true, ...extra }));
    return { id: v.id, pitches: v.pitches.map(p => p.id), owner, staff, area: `Khu ${f.tag}-${n}` };
  }
  /** Test-only clock control: move a booking (and its live reservation) to an arbitrary time. */
  async function shift(id, startMs, hours = 1) {
    const a = new Date(startMs).toISOString(); const b = new Date(startMs + hours * 3600e3).toISOString();
    await f.db.query('UPDATE resource_reservations SET starts_at=$2,ends_at=$3 WHERE booking_id=$1 AND active', [id, a, b]);
    await f.db.query('UPDATE bookings SET starts_at=$2,ends_at=$3 WHERE id=$1', [id, a, b]);
  }
  const expire = id => f.db.query("UPDATE bookings SET expires_at=now()-interval '1 second' WHERE id=$1", [id]);
  const state = async id => (await f.db.query('SELECT status,version FROM bookings WHERE id=$1', [id])).rows[0];
  const liveRes = async id => (await f.db.query('SELECT count(*)::int AS n FROM resource_reservations WHERE booking_id=$1 AND active', [id])).rows[0].n;
  const slotAt = async (v, pitch, n, hh) => (await ok(call(null, 'GET', `public/venues/${v.id}/slots?date=${day(n)}&pitchId=${pitch}`))).pitches[0].slots.find(s => s.startsAt === new Date(at(n, hh)).toISOString());
  const confirmed = async (v, who, pitch, n, h1, h2) => { const b = await ok(call(who, 'POST', 'bookings', body(v, pitch, n, h1, h2)), 201); return ok(call(v.staff, 'POST', `bookings/${b.id}/confirm`, {})); };
  async function callWithKey(a, method, path, b, key) {
    const r = await fetch(f.base + '/api/v1/' + path, { method, headers: { 'content-type': 'application/json', authorization: 'Bearer ' + a.access, 'idempotency-key': key }, body: JSON.stringify(b) });
    return { status: r.status, body: await r.json() };
  }
  return { ORG, call, ok, body, bind, customer, rules, mkVenue, shift, expire, state, liveRes, slotAt, confirmed, callWithKey, randomUUID };
}
module.exports = { kit, day, at, isoDow, POLICY, DAY };
