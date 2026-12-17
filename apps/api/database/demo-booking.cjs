// Opens the synthetic DEMO venue (seed) for booking so the Flutter booking screens can be shown. Idempotent, synthetic data only, no real payment.
// Usage (from apps/api):  node database/demo-booking.cjs <owner-email>   -> grants VENUE_OWNER on the demo venue to that existing account.
const { Client } = require('pg');
const { resolve } = require('node:path');
const { id } = require('./seed.cjs');

async function demoBooking(connectionString = process.env.DATABASE_URL, ownerEmail = null) {
  const c = new Client({ connectionString }); await c.connect();
  try {
    await c.query('BEGIN'); await c.query('SELECT pg_advisory_xact_lock(42003)');
    const venue = id('venue');
    if (!(await c.query('SELECT 1 FROM venues WHERE id=$1', [venue])).rowCount) throw new Error('Seed first: node database/seed.cjs');
    await c.query("INSERT INTO pitches(venue_id,name) VALUES($1,'DEMO sân 2') ON CONFLICT(venue_id,name) DO NOTHING", [venue]);
    for (const p of (await c.query("SELECT id FROM pitches WHERE venue_id=$1 AND status='ACTIVE'", [venue])).rows) await c.query("INSERT INTO resources(kind,pitch_id) VALUES('PITCH',$1) ON CONFLICT(pitch_id) DO NOTHING", [p.id]);
    const policy = { tiers: [{ minHoursBefore: 48, chargePercent: 0 }, { minHoursBefore: 24, chargePercent: 50 }, { minHoursBefore: 0, chargePercent: 100 }], rescheduleMinHoursBefore: 12, maxReschedules: 1 };
    await c.query(`UPDATE venues SET area='Hải Châu, Đà Nẵng (DEMO)',description='Sân DEMO tổng hợp, không phải dữ liệu thật',contact_phone='0280000000',amenities=ARRAY['wifi','đèn chiếu sáng','bãi đỗ xe'],
      cancellation_policy=COALESCE(cancellation_policy,$2::jsonb),policy_version=GREATEST(policy_version,1),policy_published_at=COALESCE(policy_published_at,now()),booking_enabled=true WHERE id=$1`, [venue, JSON.stringify(policy)]);
    if (!(await c.query('SELECT 1 FROM price_rules WHERE venue_id=$1', [venue])).rowCount) {
      await c.query("INSERT INTO price_rules(venue_id,name,days_of_week,start_minute,end_minute,price_per_hour) VALUES($1,'DEMO giờ thường','{1,2,3,4,5,6,7}',360,1020,200000),($1,'DEMO giờ vàng','{1,2,3,4,5,6,7}',1020,1380,300000)", [venue]);
    }
    let granted = null;
    if (ownerEmail) {
      const user = (await c.query("SELECT id FROM users WHERE email_normalized=$1 AND status='ACTIVE'", [ownerEmail.toLowerCase()])).rows[0];
      if (!user) throw new Error('No active account with that email');
      granted = (await c.query("INSERT INTO role_bindings(user_id,role,scope_type,venue_id) VALUES($1,'VENUE_OWNER','VENUE',$2) ON CONFLICT DO NOTHING RETURNING id", [user.id, venue])).rowCount;
    }
    await c.query('COMMIT'); return { venue, ownerGranted: granted };
  } catch (e) { await c.query('ROLLBACK'); throw e; } finally { await c.end(); }
}
module.exports = { demoBooking };
if (require.main === module) {
  process.loadEnvFile(resolve(__dirname, '../../../.env'));
  demoBooking(process.env.DATABASE_URL, process.argv[2] ?? null).then(r => console.log(`DEMO venue open for booking (${r.venue}); owner role newly granted: ${r.ownerGranted ?? 'n/a'}`)).catch(e => { console.error(`demo-booking failed: ${e.message}`); process.exitCode = 1; });
}
