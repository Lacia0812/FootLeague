const { test } = require('node:test');
const assert = require('node:assert/strict');
const { quote, pickRule, localParts, zonedMs, cancellationCharge, NoPriceError } = require('../dist/booking/pricing');

const TZ = 'Asia/Ho_Chi_Minh';
const rule = (id, extra) => ({ id, name: id, pitchId: null, days: [1, 2, 3, 4, 5, 6, 7], startMinute: 360, endMinute: 1020, minDurationMinutes: 0, pricePerHour: 200000, priority: 0, ...extra });
const at = (ymd, hhmm) => Date.parse(`${ymd}T${hhmm}:00+07:00`);

test('EX-02 pricing: venue-local time of day / weekday / duration, server side', () => {
  // 2027-03-01 is a Monday (ISO 1); 2027-03-06 is a Saturday (6)
  assert.deepEqual(localParts(at('2027-03-01', '18:30'), TZ), { dow: 1, minute: 1110, ymd: '2027-03-01' });
  assert.equal(localParts(Date.parse('2027-03-01T18:30:00Z'), TZ).ymd, '2027-03-02'); // UTC evening is already the next local day
  assert.equal(zonedMs('2027-03-01', 360, TZ), at('2027-03-01', '06:00'));

  const rules = [rule('day'), rule('peak-wd', { startMinute: 1020, endMinute: 1380, days: [1, 2, 3, 4, 5], pricePerHour: 300000 }), rule('peak-we', { startMinute: 1020, endMinute: 1380, days: [6, 7], pricePerHour: 400000 })];
  const q1 = quote(rules, 'p', TZ, at('2027-03-01', '16:00'), at('2027-03-01', '19:00'), 60); // crosses the 17:00 boundary
  assert.deepEqual(q1.lines.map(l => [l.ruleId, l.amount]), [['day', 200000], ['peak-wd', 600000]]); assert.equal(q1.total, 800000);
  const q2 = quote(rules, 'p', TZ, at('2027-03-06', '18:00'), at('2027-03-06', '20:00'), 60); assert.equal(q2.total, 800000); assert.equal(q2.lines.length, 1); // weekend peak
  const half = quote(rules, 'p', TZ, at('2027-03-01', '08:00'), at('2027-03-01', '09:30'), 30); assert.equal(half.total, 300000); assert.equal(half.lines.length, 1);

  // duration rule: only applies to bookings of at least 2h; higher priority wins; pitch-specific beats venue-wide at equal priority
  const long = [...rules, rule('long', { minDurationMinutes: 120, pricePerHour: 150000, priority: 5 })];
  assert.equal(quote(long, 'p', TZ, at('2027-03-01', '08:00'), at('2027-03-01', '10:00'), 60).total, 300000);
  assert.equal(quote(long, 'p', TZ, at('2027-03-01', '08:00'), at('2027-03-01', '09:00'), 60).total, 200000);
  const specific = [rule('all'), rule('only-p1', { pitchId: 'p1', pricePerHour: 250000 })];
  assert.equal(pickRule(specific, 'p1', 1, 400, 60).id, 'only-p1'); assert.equal(pickRule(specific, 'p2', 1, 400, 60).id, 'all');

  // an unpriced step is refused, never defaulted to zero
  assert.throws(() => quote([rule('day')], 'p', TZ, at('2027-03-01', '20:00'), at('2027-03-01', '21:00'), 60), NoPriceError);
});

test('EX-04 cancellation policy tiers', () => {
  const policy = { tiers: [{ minHoursBefore: 48, chargePercent: 0 }, { minHoursBefore: 24, chargePercent: 50 }, { minHoursBefore: 0, chargePercent: 100 }], rescheduleMinHoursBefore: 12, maxReschedules: 1 };
  const now = Date.now(); const h = n => now + n * 3_600_000;
  assert.deepEqual(cancellationCharge(policy, 800000, h(72), now), { percent: 0, amount: 0 });
  assert.deepEqual(cancellationCharge(policy, 800000, h(30), now), { percent: 50, amount: 400000 });
  assert.deepEqual(cancellationCharge(policy, 800000, h(1), now), { percent: 100, amount: 800000 });
  assert.deepEqual(cancellationCharge(policy, 800001, h(48), now), { percent: 0, amount: 0 }); // threshold is inclusive
});
