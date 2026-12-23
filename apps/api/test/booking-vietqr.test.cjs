process.env.BOOKING_ENABLED = 'true'; // Explicit opt-in for extension tests.
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { start } = require('./fixture.cjs');
const { kit } = require('./booking-kit.cjs');
const { crc16, vietQrPayload } = require('../dist/booking/vietqr');

let f; let k;
before(async () => { f = await start(); k = kit(f); });
after(async () => { await f.stop(); });

const BANK = { bin: '970436', accountNumber: '0123 456-789', accountName: 'Nguyễn Văn Đạt' }; // synthetic
const noti = async (user, id) => (await f.db.query('SELECT event_type FROM notifications WHERE user_id=$1 AND target_id=$2 ORDER BY created_at', [user, id])).rows.map(r => r.event_type).filter(e => e.startsWith('BOOKING_TRANSFER'));

test('P23.05 VietQR payload: EMVCo fields, amount, content and checksum', () => {
  assert.equal(crc16('123456789'), '29B1', 'CRC-16/CCITT-FALSE check value');
  // Independent sample published by github.com/subiz/vietqr (README): the whole string must match, checksum included.
  assert.equal(vietQrPayload({ bin: '970415', accountNumber: '0011001932418', amount: 120000, content: 'ung ho lu lut' }),
    '00020101021238570010A00000072701270006970415011300110019324180208QRIBFTTA530370454061200005802VN62170813ung ho lu lut6304C15C');
  const p = vietQrPayload({ bin: '970403', accountNumber: '0011012345678', amount: 180000, content: 'FLABCD2345' });
  assert.ok(p.startsWith('00020101021238570010A00000072701270006970403011300110123456780208QRIBFTTA530370454061800005802VN62140810FLABCD23456304'), p);
  assert.equal(p.slice(-4), crc16(p.slice(0, -4)));
  for (const amount of [0, -1, 1.5]) assert.throws(() => vietQrPayload({ bin: '970403', accountNumber: '1234', amount, content: 'X' }));
});

test('P23.05 bank account: owner only, validated, normalised, hidden from staff/public and masked in the audit log', async () => {
  const { call, ok, mkVenue } = k; const v = await mkVenue(); const path = `venue-ops/venues/${v.id}/settings`;
  assert.equal((await call(v.staff, 'PUT', path, { bankAccount: BANK })).status, 403);
  for (const bad of [{ ...BANK, bin: '000000' }, { ...BANK, accountNumber: '12' }, { ...BANK, accountNumber: '123456<b>' }, { ...BANK, accountName: '' }, { bin: BANK.bin }]) assert.equal((await call(v.owner, 'PUT', path, { bankAccount: bad })).status, 422);
  assert.equal((await ok(call(null, 'GET', `public/venues/${v.id}`))).acceptsVietQr, false);
  const s = await ok(call(v.owner, 'PUT', path, { bankAccount: BANK }));
  assert.deepEqual(s.bankAccount, { bin: '970436', bankName: 'Vietcombank', accountNumber: '0123456789', accountName: 'NGUYEN VAN DAT' });
  await ok(call(v.owner, 'PUT', path, { autoConfirm: false })); // an unrelated save keeps the account
  assert.equal((await ok(call(v.owner, 'GET', 'venue-ops/venues'))).venues[0].bankAccount.accountNumber, '0123456789');
  const staff = (await ok(call(v.staff, 'GET', 'venue-ops/venues'))).venues[0]; assert.equal(staff.bankAccount, null); assert.equal(staff.acceptsVietQr, true);
  const pub = await ok(call(null, 'GET', `public/venues/${v.id}`)); assert.equal(pub.acceptsVietQr, true); assert.ok(!JSON.stringify(pub).includes('0123456789'));
  const audit = JSON.stringify((await f.db.query("SELECT * FROM audit_logs WHERE object_id=$1", [v.id])).rows); assert.ok(audit.includes('Vietcombank …6789')); assert.ok(!audit.includes('0123456789'));
  await ok(call(v.owner, 'PUT', path, { bankAccount: null })); assert.equal((await ok(call(null, 'GET', `public/venues/${v.id}`))).acceptsVietQr, false);
});

test('P23.05 flow: QR after confirmation → customer claims → venue declines or records; a claim is never a payment', async () => {
  const { call, ok, body, customer, mkVenue, confirmed, callWithKey, randomUUID } = k;
  const v = await mkVenue(); const alice = await customer(); const bob = await customer(); const P = v.pitches[0];
  const plain = await confirmed(v, alice, P, 5, 7, 8);
  assert.equal((await ok(call(alice, 'GET', `bookings/${plain.id}`))).vietQr, null, 'no account: counter only');
  assert.equal((await call(alice, 'POST', `bookings/${plain.id}/transfer-report`, {})).body.code, 'VIETQR_UNAVAILABLE');
  await ok(call(v.owner, 'PUT', `venue-ops/venues/${v.id}/settings`, { bankAccount: BANK }));

  const held = await ok(call(alice, 'POST', 'bookings', body(v, P, 5, 9, 10)), 201); assert.equal(held.vietQr ?? null, null, 'no QR before the venue accepts');
  assert.equal((await call(alice, 'POST', `bookings/${held.id}/transfer-report`, {})).body.code, 'BOOKING_STATE_INVALID');
  await ok(call(v.staff, 'POST', `bookings/${held.id}/confirm`, {}));
  const b = await ok(call(alice, 'GET', `bookings/${held.id}`));
  assert.equal(b.vietQr.amount, b.totalAmount); assert.equal(b.vietQr.content, b.code.replace(/-/g, '')); assert.ok(b.vietQr.payload.includes(b.vietQr.content)); assert.ok(b.vietQr.payload.includes('0123456789'));

  // only the customer claims; only the venue answers; strangers learn nothing
  const url = `bookings/${b.id}/transfer-report`;
  assert.equal((await call(bob, 'POST', url, {})).status, 404); assert.equal((await call(v.staff, 'POST', url, {})).status, 403);
  assert.equal((await call(v.staff, 'POST', `${url}/decline`, { reason: 'Chưa có' })).body.code, 'TRANSFER_NOT_REPORTED');
  const c1 = await ok(call(alice, 'POST', url, {})); assert.equal(c1.transferReport.amount, b.totalAmount); assert.equal(c1.paymentSummary.netPaid, 0); assert.equal(c1.payments.length, 0);
  const c2 = await ok(call(alice, 'POST', url, {})); assert.equal(c2.transferReport.at, c1.transferReport.at, 'repeating changes nothing');
  assert.deepEqual(await noti(v.staff.user, b.id), ['BOOKING_TRANSFER_REPORTED']);
  assert.deepEqual((await ok(call(v.staff, 'GET', 'venue-ops/requests'))).transfers.map(t => t.id), [b.id]);
  assert.equal((await call(alice, 'POST', `${url}/decline`, { reason: 'Không được' })).status, 403); assert.equal((await call(v.staff, 'POST', `${url}/decline`, {})).status, 422);
  assert.equal((await ok(call(v.staff, 'POST', `${url}/decline`, { reason: 'Chưa thấy tiền về' }))).transferReport, null);
  assert.deepEqual(await noti(alice.user, b.id), ['BOOKING_TRANSFER_DECLINED']);

  await ok(call(alice, 'POST', url, {}));
  const key = randomUUID(); const pay = { kind: 'PAYMENT', amount: b.totalAmount, method: 'VIETQR' };
  const [r1, r2] = await Promise.all([callWithKey(v.staff, 'POST', `bookings/${b.id}/payments`, pay, key), callWithKey(v.staff, 'POST', `bookings/${b.id}/payments`, pay, key)]);
  assert.deepEqual([r1.status, r2.status], [201, 201]);
  const done = await ok(call(alice, 'GET', `bookings/${b.id}`));
  assert.equal(done.payments.length, 1); assert.equal(done.payments[0].method, 'VIETQR'); assert.equal(done.paymentSummary.outstanding, 0); assert.equal(done.transferReport, null); assert.equal(done.vietQr, null);
  assert.deepEqual(await noti(alice.user, b.id), ['BOOKING_TRANSFER_DECLINED', 'BOOKING_TRANSFER_CONFIRMED']);
  assert.equal((await call(v.staff, 'POST', `bookings/${b.id}/payments`, { ...pay, amount: 1 })).body.code, 'PAYMENT_EXCEEDS_DUE', 'without a claim the normal cap applies');
});

test('P23.05 partial counter payment lowers the QR; a claim followed by a cancellation can be recorded in full and refunded', async () => {
  const { call, ok, customer, mkVenue, confirmed } = k; const v = await mkVenue(); const alice = await customer();
  await ok(call(v.owner, 'PUT', `venue-ops/venues/${v.id}/settings`, { bankAccount: BANK }));
  const b = await confirmed(v, alice, v.pitches[0], 6, 9, 10); const total = b.totalAmount; const pay = (kind, amount, method) => call(v.staff, 'POST', `bookings/${b.id}/payments`, { kind, amount, method });
  await ok(pay('PAYMENT', 50000, 'CASH'), 201);
  assert.equal((await ok(call(alice, 'GET', `bookings/${b.id}`))).vietQr.amount, total - 50000);
  await ok(call(alice, 'POST', `bookings/${b.id}/transfer-report`, {}));
  await ok(call(alice, 'POST', `bookings/${b.id}/cancel`, { reason: 'Đội bận' })); // 6 days ahead: free of charge
  assert.equal((await pay('PAYMENT', total - 50000, 'CASH')).body.code, 'PAYMENT_EXCEEDS_DUE');
  assert.equal((await pay('PAYMENT', total, 'VIETQR')).body.code, 'PAYMENT_EXCEEDS_DUE', 'never more than was claimed');
  const got = await ok(pay('PAYMENT', total - 50000, 'VIETQR'), 201); assert.equal(got.paymentSummary.netPaid, total); assert.equal(got.paymentSummary.outstanding, 0); assert.equal(got.paymentSummary.refundDue, total);
  const back = await ok(pay('REFUND', total, 'BANK_TRANSFER_MANUAL'), 201); assert.equal(back.paymentSummary.netPaid, 0); assert.equal(back.paymentSummary.refundDue, 0);
});
