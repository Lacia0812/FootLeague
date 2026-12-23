import { Injectable } from '@nestjs/common';
import { AuthStore } from '../auth/store';
import { Permissions } from '../auth/permissions';
import { Identity } from '../auth/sessions';
import { AuthError, email, object, uuid } from '../auth/input';
import { ResourcesService } from '../scheduling/resources.service';
import { BANKS, bankName } from './vietqr';
import { NoPriceError, localParts, quote, zonedMs } from './pricing';
import { BookingSupport, DEMO_LABEL, DayHours, Row, hoursOn, parseWeeklyHours, weekHours, conflict, denied, instant, int, invalid, notFound, parsePolicy, string, ymd } from './booking.support';

type Bank = { bin: string; bankName: string; accountNumber: string; accountName: string };
const bankOf = (v: Row): Bank | null => v.bank_bin ? { bin: v.bank_bin, bankName: bankName(v.bank_bin), accountNumber: v.bank_account_number, accountName: v.bank_account_name } : null;
const bankTail = (b: Bank | null) => b && `${b.bankName} …${b.accountNumber.slice(-4)}`; // the audit log never holds the full number
function parseBank(input: unknown): Bank {
  const b = object(input, ['bin', 'accountNumber', 'accountName']);
  const bin = string(b.bin, 'bin', 6, 6); if (!BANKS.some(x => x.bin === bin)) throw invalid('bin', 'Unknown bank');
  const accountNumber = string(b.accountNumber, 'accountNumber', 4, 30).replace(/[\s.-]/g, '').toUpperCase();
  if (!/^[0-9A-Z]{4,19}$/.test(accountNumber)) throw invalid('accountNumber', '4–19 letters or digits');
  // Banks show the holder in unaccented capitals; same form here so the customer can compare.
  const accountName = string(b.accountName, 'accountName', 2, 60).normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[đĐ]/g, 'D').toUpperCase().replace(/\s+/g, ' ').trim();
  if (accountName.length < 2) throw invalid('accountName', 'Account holder is required');
  return { bin, bankName: bankName(bin), accountNumber, accountName };
}

/** EX-02/04/05 venue side: public profile + published cancellation policy, price rules, staff, operating calendar and the (demo) cluster report. */
@Injectable()
export class VenueOpsService {
  constructor(private readonly store: AuthStore, private readonly permissions: Permissions, private readonly resources: ResourcesService, private readonly support: BookingSupport) {}

  async venues(identity: Identity) {
    const managed = await this.support.managed(identity, null);
    if (!managed.size) return { venues: [], banks: BANKS };
    const rows = (await this.store.pool.query(`SELECT v.id,v.name,v.area,v.address,v.description,v.contact_phone,v.amenities,v.booking_enabled,v.auto_confirm,v.open_minute,v.close_minute,v.weekly_hours,v.slot_minutes,v.timezone,v.cancellation_policy,v.policy_version,v.policy_published_at,v.organization_id,v.bank_bin,v.bank_account_number,v.bank_account_name,
      (SELECT json_agg(json_build_object('id',p.id,'name',p.name,'status',p.status) ORDER BY p.name) FROM pitches p WHERE p.venue_id=v.id) AS pitches FROM venues v WHERE v.id=ANY($1::uuid[]) ORDER BY v.name,v.id`, [[...managed.keys()]])).rows;
    return { banks: BANKS, venues: rows.map(v => ({ id: v.id, name: v.name, area: v.area, address: v.address, description: v.description, contactPhone: v.contact_phone, amenities: v.amenities, bookingEnabled: v.booking_enabled, autoConfirm: v.auto_confirm,
      openMinute: v.open_minute, closeMinute: v.close_minute, weeklyHours: weekHours(v), customHours: v.weekly_hours !== null, slotMinutes: v.slot_minutes, timezone: v.timezone, cancellationPolicy: v.cancellation_policy ? { version: v.policy_version, publishedAt: v.policy_published_at, ...v.cancellation_policy } : null,
      pitches: v.pitches ?? [], organizationId: managed.get(v.id)!.owner ? v.organization_id : null, role: managed.get(v.id)!.owner ? 'OWNER' : 'STAFF',
      acceptsVietQr: v.bank_bin !== null, bankAccount: managed.get(v.id)!.owner ? bankOf(v) : null })) };
  }

  /** Owner/organizer only. Saving a cancellationPolicy PUBLISHES a new policy version (bookings keep the snapshot they were made under). */
  async updateSettings(identity: Identity, venueId: string, input: unknown, requestId: string) {
    await this.support.require(identity, venueId, true);
    const b = object(input, ['area', 'description', 'contactPhone', 'amenities', 'openMinute', 'closeMinute', 'slotMinutes', 'bookingEnabled', 'cancellationPolicy', 'autoConfirm', 'weeklyHours', 'bankAccount']);
    return this.store.transaction(async c => {
      const v = (await c.query('SELECT * FROM venues WHERE id=$1 FOR UPDATE', [venueId])).rows[0]; if (!v) throw denied();
      const area = b.area === undefined ? v.area : string(b.area, 'area', 2, 80).trim();
      const description = b.description === undefined ? v.description : string(b.description, 'description', 0, 1000).trim();
      const contactPhone = b.contactPhone === undefined ? v.contact_phone : string(b.contactPhone, 'contactPhone', 8, 20).trim();
      let amenities: string[] = v.amenities;
      if (b.amenities !== undefined) {
        if (!Array.isArray(b.amenities) || b.amenities.length > 15) throw invalid('amenities', 'Up to 15 amenities');
        amenities = [...new Set(b.amenities.map(a => string(a, 'amenities', 2, 40).trim().toLowerCase()))];
      }
      let open = b.openMinute === undefined ? v.open_minute : int(b.openMinute, 'openMinute', 0, 1439);
      let close = b.closeMinute === undefined ? v.close_minute : int(b.closeMinute, 'closeMinute', 1, 1440);
      const slot = b.slotMinutes === undefined ? v.slot_minutes : int(b.slotMinutes, 'slotMinutes', 30, 120);
      if (![30, 60, 90, 120].includes(slot)) throw invalid('slotMinutes', '30, 60, 90 or 120');
      // P22.12: weeklyHours (7 days, null = closed) wins; weeklyHours:null or new single openMinute/closeMinute = same hours every day.
      let weekly: DayHours[] | null = v.weekly_hours;
      if (b.weeklyHours !== undefined) weekly = b.weeklyHours === null ? null : parseWeeklyHours(b.weeklyHours, slot);
      else if (b.openMinute !== undefined || b.closeMinute !== undefined) weekly = null;
      else if (weekly && b.slotMinutes !== undefined) weekly = parseWeeklyHours(weekly, slot); // a new slot length must still fit every day
      if (weekly) { const days = weekly.filter((d): d is NonNullable<DayHours> => d !== null); open = Math.min(...days.map(d => d.openMinute)); close = Math.max(...days.map(d => d.closeMinute)); }
      else {
        if (open >= close) throw invalid('closeMinute', 'Closing must be after opening');
        if ((close - open) % slot !== 0) throw invalid('slotMinutes', 'Opening hours must be a whole number of slots');
      }
      let policy = v.cancellation_policy; let policyVersion = v.policy_version; let publishedAt = v.policy_published_at;
      if (b.cancellationPolicy !== undefined) { policy = parsePolicy(b.cancellationPolicy); policyVersion += 1; publishedAt = new Date().toISOString(); }
      const enabled = b.bookingEnabled === undefined ? v.booking_enabled : b.bookingEnabled;
      if (typeof enabled !== 'boolean') throw invalid('bookingEnabled', 'Boolean required');
      const autoConfirm = b.autoConfirm === undefined ? v.auto_confirm : b.autoConfirm;
      if (typeof autoConfirm !== 'boolean') throw invalid('autoConfirm', 'Boolean required');
      // P23.05: null removes the account (counter only). QR codes always use the current account.
      let bank = bankOf(v);
      if (b.bankAccount !== undefined) bank = b.bankAccount === null ? null : parseBank(b.bankAccount);
      if (enabled) {
        if (!publishedAt) throw conflict('POLICY_NOT_PUBLISHED', 'Publish a cancellation policy before opening the venue for booking');
        if (!(await c.query('SELECT 1 FROM price_rules WHERE venue_id=$1 AND active LIMIT 1', [venueId])).rowCount) throw conflict('NO_PRICE_RULES', 'Add at least one price rule before opening the venue for booking');
        if (!(await c.query("SELECT 1 FROM pitches WHERE venue_id=$1 AND status='ACTIVE' LIMIT 1", [venueId])).rowCount) throw conflict('NO_PITCHES', 'The venue has no active pitch');
        const pitches = (await c.query("SELECT id FROM pitches WHERE venue_id=$1 AND status='ACTIVE'", [venueId])).rows;
        for (const p of pitches) await this.resources.resourceId(c, 'PITCH', p.id); // ledger rows exist up front: no first-booking upsert contention
      }
      await c.query(`UPDATE venues SET area=$2,description=$3,contact_phone=$4,amenities=$5,open_minute=$6,close_minute=$7,slot_minutes=$8,booking_enabled=$9,cancellation_policy=$10,policy_version=$11,policy_published_at=$12,auto_confirm=$13,weekly_hours=$14,bank_bin=$15,bank_account_number=$16,bank_account_name=$17 WHERE id=$1`,
        [venueId, area, description, contactPhone, amenities, open, close, slot, enabled, policy === null ? null : JSON.stringify(policy), policyVersion, publishedAt, autoConfirm, weekly === null ? null : JSON.stringify(weekly), bank?.bin ?? null, bank?.accountNumber ?? null, bank?.accountName ?? null]);
      await this.permissions.audit(c, identity.userId, 'VENUE_BOOKING_SETTINGS_UPDATED', 'venue', venueId, { bookingEnabled: v.booking_enabled, policyVersion: v.policy_version, bank: bankTail(bankOf(v)) },
        { bookingEnabled: enabled, autoConfirm, policyVersion, open, close, slot, amenities, weeklyHours: weekly, bank: bankTail(bank) }, b.cancellationPolicy !== undefined ? 'Cancellation policy published' : 'Booking settings updated', requestId);
      return { id: venueId, bookingEnabled: enabled, autoConfirm, policyVersion, policyPublishedAt: publishedAt, cancellationPolicy: policy, openMinute: open, closeMinute: close, weeklyHours: weekHours({ weekly_hours: weekly, open_minute: open, close_minute: close }), customHours: weekly !== null, slotMinutes: slot, area, amenities, bankAccount: bank };
    });
  }

  /** P22.04: requests waiting for a decision across every venue the caller operates, most urgent first. */
  async requests(identity: Identity) {
    const managed = await this.support.managed(identity, null);
    if (!managed.size) return { bookings: [], transfers: [] };
    const rows = (await this.store.pool.query(`SELECT b.*,false AS stale,v.name AS venue_name,v.timezone,v.organization_id,p.name AS pitch_name FROM bookings b JOIN venues v ON v.id=b.venue_id JOIN pitches p ON p.id=b.pitch_id
      WHERE b.venue_id=ANY($1::uuid[]) AND b.status='REQUESTED' AND b.expires_at>clock_timestamp() ORDER BY b.expires_at,b.id LIMIT 200`, [[...managed.keys()]])).rows;
    const bookings = []; for (const r of rows) bookings.push(await this.support.present(this.store.pool, r, 'VENUE', managed.get(r.venue_id)!, false));
    // P23.05: claimed transfers to check against the bank app, oldest first, whatever the booking date.
    const claimed = (await this.store.pool.query(`SELECT b.*,false AS stale,v.name AS venue_name,v.timezone,v.organization_id,p.name AS pitch_name FROM bookings b JOIN venues v ON v.id=b.venue_id JOIN pitches p ON p.id=b.pitch_id
      WHERE b.venue_id=ANY($1::uuid[]) AND b.transfer_reported_at IS NOT NULL ORDER BY b.transfer_reported_at,b.id LIMIT 200`, [[...managed.keys()]])).rows;
    const transfers = []; for (const r of claimed) transfers.push(await this.support.present(this.store.pool, r, 'VENUE', managed.get(r.venue_id)!, false));
    return { bookings, transfers };
  }

  /** P22.05: what the server would charge for a sample slot under the active price rules (nothing is held). */
  async quote(identity: Identity, venueId: string, q: Row) {
    await this.support.require(identity, venueId);
    const pitchId = uuid(q.pitchId); const startMs = instant(q.startsAt, 'startsAt'); const endMs = instant(q.endsAt, 'endsAt');
    if (endMs <= startMs) throw invalid('endsAt', 'End must be after start');
    const v = (await this.store.pool.query('SELECT p.id,v.timezone,v.slot_minutes FROM pitches p JOIN venues v ON v.id=p.venue_id WHERE p.id=$1 AND v.id=$2', [pitchId, venueId])).rows[0];
    if (!v) throw invalid('pitchId', 'Pitch does not belong to this venue');
    try {
      const priced = quote(await this.support.rules(venueId), pitchId, v.timezone, startMs, endMs, v.slot_minutes);
      return { total: priced.total, lines: priced.lines.map(l => ({ startsAt: new Date(l.startMs).toISOString(), endsAt: new Date(l.endMs).toISOString(), ruleName: l.ruleName, unitPricePerHour: l.unitPricePerHour, amount: l.amount })) };
    } catch (e) { if (e instanceof NoPriceError) throw invalid('startsAt', 'No price rule covers this time', 'NO_PRICE_RULE'); throw e; }
  }

  // ---------- price rules ----------

  async priceRules(identity: Identity, venueId: string) {
    await this.support.require(identity, venueId);
    const rows = (await this.store.pool.query('SELECT id,name,pitch_id,days_of_week,start_minute,end_minute,min_duration_minutes,price_per_hour,priority,active FROM price_rules WHERE venue_id=$1 ORDER BY active DESC,priority DESC,start_minute,id', [venueId])).rows;
    return { rules: rows.map(r => ({ id: r.id, name: r.name, pitchId: r.pitch_id, daysOfWeek: r.days_of_week, startMinute: r.start_minute, endMinute: r.end_minute, minDurationMinutes: r.min_duration_minutes, pricePerHour: Number(r.price_per_hour), priority: r.priority, active: r.active })) };
  }

  async createPriceRule(identity: Identity, venueId: string, input: unknown, requestId: string) {
    await this.support.require(identity, venueId, true);
    const b = object(input, ['name', 'pitchId', 'daysOfWeek', 'startMinute', 'endMinute', 'minDurationMinutes', 'pricePerHour', 'priority']);
    const name = string(b.name, 'name', 2, 80).trim();
    if (!Array.isArray(b.daysOfWeek) || b.daysOfWeek.length < 1 || b.daysOfWeek.length > 7) throw invalid('daysOfWeek', '1–7 ISO weekdays (1=Mon..7=Sun)');
    const days = [...new Set(b.daysOfWeek.map(d => int(d, 'daysOfWeek', 1, 7)))].sort();
    const start = int(b.startMinute, 'startMinute', 0, 1439); const end = int(b.endMinute, 'endMinute', 1, 1440);
    if (start >= end) throw invalid('endMinute', 'End must be after start');
    const minDuration = b.minDurationMinutes === undefined ? 0 : int(b.minDurationMinutes, 'minDurationMinutes', 0, 600);
    const price = int(b.pricePerHour, 'pricePerHour', 0, 100_000_000); const priority = b.priority === undefined ? 0 : int(b.priority, 'priority', 0, 1000);
    return this.store.transaction(async c => {
      let pitchId: string | null = null;
      if (b.pitchId !== undefined && b.pitchId !== null) {
        pitchId = uuid(b.pitchId);
        if (!(await c.query('SELECT 1 FROM pitches WHERE id=$1 AND venue_id=$2', [pitchId, venueId])).rowCount) throw invalid('pitchId', 'Pitch does not belong to this venue');
      }
      const r = (await c.query('INSERT INTO price_rules(venue_id,pitch_id,name,days_of_week,start_minute,end_minute,min_duration_minutes,price_per_hour,priority,created_by) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10) RETURNING id',
        [venueId, pitchId, name, days, start, end, minDuration, price, priority, identity.userId])).rows[0];
      await this.permissions.audit(c, identity.userId, 'PRICE_RULE_CREATED', 'price_rule', r.id, null, { venueId, name, days, start, end, price, priority, minDuration }, 'Price rule created', requestId);
      return { id: r.id, name, pitchId, daysOfWeek: days, startMinute: start, endMinute: end, minDurationMinutes: minDuration, pricePerHour: price, priority, active: true };
    });
  }

  /** Rules are never edited or deleted: an old booking keeps its snapshot anyway. Deactivate and add a new rule instead. */
  async deactivatePriceRule(identity: Identity, venueId: string, ruleId: string, requestId: string) {
    await this.support.require(identity, venueId, true); uuid(ruleId);
    return this.store.transaction(async c => {
      const r = (await c.query('UPDATE price_rules SET active=false WHERE id=$1 AND venue_id=$2 RETURNING id', [ruleId, venueId])).rows[0]; if (!r) throw notFound();
      if ((await c.query('SELECT booking_enabled FROM venues WHERE id=$1', [venueId])).rows[0].booking_enabled && !(await c.query('SELECT 1 FROM price_rules WHERE venue_id=$1 AND active LIMIT 1', [venueId])).rowCount)
        throw conflict('NO_PRICE_RULES', 'A venue open for booking needs at least one active price rule');
      await this.permissions.audit(c, identity.userId, 'PRICE_RULE_DEACTIVATED', 'price_rule', ruleId, { active: true }, { active: false }, 'Price rule deactivated', requestId);
      return { id: ruleId, active: false };
    });
  }

  // ---------- staff ----------

  async staff(identity: Identity, venueId: string) {
    await this.support.require(identity, venueId, true);
    const rows = (await this.store.pool.query(`SELECT r.id,r.role,u.display_name,u.email_normalized FROM role_bindings r JOIN users u ON u.id=r.user_id WHERE r.venue_id=$1 AND r.scope_type='VENUE' AND r.revoked_at IS NULL ORDER BY r.role,u.display_name`, [venueId])).rows;
    return { staff: rows.map(r => ({ id: r.id, role: r.role, name: r.display_name, email: r.email_normalized })) };
  }
  async addStaff(identity: Identity, venueId: string, input: unknown, requestId: string) {
    // P22.11: the organizer owning the venue is the venue owner (one actor) and already sees full contacts, so owners of either kind may add staff; adding yourself is refused.
    await this.support.require(identity, venueId, true);
    const e = email(string(object(input, ['email']).email, 'email', 3, 254));
    return this.store.transaction(async c => {
      const u = (await c.query("SELECT id FROM users WHERE email_normalized=$1 AND status='ACTIVE'", [e])).rows[0];
      if (!u) throw new AuthError('USER_NOT_FOUND', `No active account for ${e}`, 422, { email: [`No active account for ${e}`] });
      if (u.id === identity.userId) throw new AuthError('ALREADY_OWNER', 'You already manage this venue', 409);
      const r = (await c.query("INSERT INTO role_bindings(user_id,role,scope_type,venue_id) VALUES($1,'VENUE_STAFF','VENUE',$2) ON CONFLICT DO NOTHING RETURNING id", [u.id, venueId])).rows[0];
      if (!r) throw new AuthError('ROLE_EXISTS', 'Already staff of this venue', 409);
      await this.permissions.audit(c, identity.userId, 'VENUE_STAFF_ADDED', 'role_binding', r.id, null, { userId: u.id, venueId }, 'Venue staff added', requestId);
      return { id: r.id, role: 'VENUE_STAFF' };
    });
  }
  async removeStaff(identity: Identity, venueId: string, bindingId: string, requestId: string) {
    await this.support.require(identity, venueId, true); uuid(bindingId);
    return this.store.transaction(async c => {
      const r = (await c.query("UPDATE role_bindings SET revoked_at=now() WHERE id=$1 AND venue_id=$2 AND role='VENUE_STAFF' AND revoked_at IS NULL RETURNING id", [bindingId, venueId])).rows[0]; if (!r) throw notFound();
      await this.permissions.audit(c, identity.userId, 'VENUE_STAFF_REMOVED', 'role_binding', bindingId, null, { venueId }, 'Venue staff removed', requestId);
      return { id: bindingId, revoked: true };
    });
  }

  // ---------- EX-05: operating calendar ----------

  async calendar(identity: Identity, venueId: string, q: Row) {
    const access = await this.support.require(identity, venueId);
    const v = (await this.store.pool.query('SELECT * FROM venues WHERE id=$1', [venueId])).rows[0];
    const date = q.date === undefined ? localParts(Date.now(), v.timezone).ymd : ymd(q.date, 'date');
    const days = q.days === undefined ? 1 : int(Number(q.days), 'days', 1, 14);
    const from = zonedMs(date, 0, v.timezone); const toMs = zonedMs(new Date(Date.parse(date + 'T00:00:00Z') + days * 86_400_000).toISOString().slice(0, 10), 0, v.timezone);
    const rows = (await this.store.pool.query(`SELECT b.*,(b.status IN ('HELD','REQUESTED') AND b.expires_at<=clock_timestamp()) AS stale,v.name AS venue_name,v.timezone,v.organization_id,p.name AS pitch_name FROM bookings b JOIN venues v ON v.id=b.venue_id JOIN pitches p ON p.id=b.pitch_id
      WHERE b.venue_id=$1 AND b.starts_at>=$2 AND b.starts_at<$3 ORDER BY b.starts_at,b.id`, [venueId, new Date(from).toISOString(), new Date(toMs).toISOString()])).rows;
    const bookings = []; for (const r of rows) bookings.push(await this.support.present(this.store.pool, r, 'VENUE', access, false));
    const pitchIds = (await this.store.pool.query('SELECT id FROM pitches WHERE venue_id=$1', [venueId])).rows.map(r => r.id as string);
    const occupancy = (pitchIds.length ? await this.support.occupancy(pitchIds, from, toMs) : []).filter(o => o.kind === 'MATCH' || o.kind === 'MAINTENANCE')
      .map(o => ({ pitchId: o.pitchId, kind: o.kind, startsAt: new Date(o.startMs).toISOString(), endsAt: new Date(o.endMs).toISOString() }));
    return { date, days, bookings, occupancy };
  }

  /** Aggregate for the venue cluster the caller operates. All money is simulated/manual and labelled DEMO. Contacts never appear here. */
  async report(identity: Identity, q: Row) {
    const managed = await this.support.managed(identity, null);
    if (!managed.size) throw denied();
    const from = ymd(q.from, 'from'); const to = ymd(q.to, 'to');
    const days = Math.round((Date.parse(to + 'T00:00:00Z') - Date.parse(from + 'T00:00:00Z')) / 86_400_000) + 1;
    if (days < 1 || days > 92) throw invalid('to', 'Range of 1–92 days required');
    const venues = (await this.store.pool.query('SELECT id,name,timezone,open_minute,close_minute,weekly_hours FROM venues WHERE id=ANY($1::uuid[]) ORDER BY name,id', [[...managed.keys()]])).rows;
    const out = []; const cluster = { bookings: 0, confirmed: 0, completed: 0, cancelled: 0, noShow: 0, bookedHours: 0, capacityHours: 0, simulatedRevenue: 0, expectedRevenue: 0, cancellationCharges: 0, netRecordedPayments: 0 };
    for (const v of venues) {
      const a = new Date(zonedMs(from, 0, v.timezone)).toISOString(); const b = new Date(zonedMs(new Date(Date.parse(to + 'T00:00:00Z') + 86_400_000).toISOString().slice(0, 10), 0, v.timezone)).toISOString();
      const rows = (await this.store.pool.query(`SELECT CASE WHEN status IN ('HELD','REQUESTED') AND expires_at<=clock_timestamp() THEN 'EXPIRED' ELSE status END AS s,count(*)::int AS n,COALESCE(sum(total_amount),0) AS amount,
        COALESCE(sum(extract(epoch FROM ends_at-starts_at))/3600,0) AS hours,COALESCE(sum(cancellation_charge),0) AS charge FROM bookings WHERE venue_id=$1 AND starts_at>=$2 AND starts_at<$3 GROUP BY 1`, [v.id, a, b])).rows;
      const by = new Map(rows.map(r => [r.s as string, r]));
      const num = (s: string, k: string) => Number(by.get(s)?.[k] ?? 0);
      const pays = (await this.store.pool.query(`SELECT COALESCE(sum(CASE WHEN p.kind='REFUND' THEN -p.amount ELSE p.amount END),0) AS net FROM manual_payment_records p JOIN bookings k ON k.id=p.booking_id WHERE k.venue_id=$1 AND k.starts_at>=$2 AND k.starts_at<$3`, [v.id, a, b])).rows[0];
      const pitchCount = (await this.store.pool.query("SELECT count(*)::int AS n FROM pitches WHERE venue_id=$1 AND status='ACTIVE'", [v.id])).rows[0].n;
      // P22.12: capacity follows each day's own opening hours (closed days count 0).
      let openHours = 0; for (let i = 0; i < days; i++) { const h = hoursOn(v, new Date(Date.parse(from + 'T00:00:00Z') + i * 86_400_000).toISOString().slice(0, 10)); if (h) openHours += (h.closeMinute - h.openMinute) / 60; }
      const capacityHours = pitchCount * openHours;
      const bookedHours = num('CONFIRMED', 'hours') + num('COMPLETED', 'hours');
      const status: Record<string, number> = {}; for (const r of rows) status[r.s] = r.n;
      // P22.06: utilisation by pitch and by local hour (confirmed + completed only; no contacts).
      const perPitch = (await this.store.pool.query(`SELECT p.id,p.name,COALESCE(sum(extract(epoch FROM b.ends_at-b.starts_at))/3600,0) AS hours FROM pitches p
        LEFT JOIN bookings b ON b.pitch_id=p.id AND b.status IN ('CONFIRMED','COMPLETED') AND b.starts_at>=$2 AND b.starts_at<$3 WHERE p.venue_id=$1 AND p.status='ACTIVE' GROUP BY p.id,p.name ORDER BY p.name`, [v.id, a, b])).rows;
      const perHour = (await this.store.pool.query(`SELECT extract(hour FROM (g AT TIME ZONE $4))::int AS h,count(*)::int AS n FROM bookings b,generate_series(b.starts_at,b.ends_at-interval '1 second',interval '1 hour') g
        WHERE b.venue_id=$1 AND b.status IN ('CONFIRMED','COMPLETED') AND b.starts_at>=$2 AND b.starts_at<$3 GROUP BY 1 ORDER BY 1`, [v.id, a, b, v.timezone])).rows;
      const pitchCapacity = openHours;
      const pitches = perPitch.map(p => ({ pitchId: p.id, name: p.name, bookedHours: round(Number(p.hours)), utilisationPercent: pitchCapacity ? round(Number(p.hours) / pitchCapacity * 100) : 0 }));
      const hours = perHour.map(h => ({ hour: h.h, bookedHours: h.n, utilisationPercent: pitchCount * days ? round(h.n / (pitchCount * days) * 100) : 0 }));
      const totals = { bookedHours: round(bookedHours), capacityHours: round(capacityHours), utilisationPercent: capacityHours ? round(bookedHours / capacityHours * 100) : 0,
        simulatedRevenue: num('COMPLETED', 'amount'), expectedRevenue: num('CONFIRMED', 'amount'), cancellationCharges: num('CANCELLED', 'charge'), netRecordedPayments: Number(pays.net) };
      out.push({ venueId: v.id, name: v.name, bookingsByStatus: status, ...totals, pitches, hours });
      cluster.bookings += rows.reduce((s, r) => s + r.n, 0); cluster.confirmed += status.CONFIRMED ?? 0; cluster.completed += status.COMPLETED ?? 0; cluster.cancelled += status.CANCELLED ?? 0; cluster.noShow += status.NO_SHOW ?? 0;
      cluster.bookedHours += bookedHours; cluster.capacityHours += capacityHours; cluster.simulatedRevenue += totals.simulatedRevenue; cluster.expectedRevenue += totals.expectedRevenue; cluster.cancellationCharges += totals.cancellationCharges; cluster.netRecordedPayments += totals.netRecordedPayments;
    }
    return { dataLabel: 'DEMO', note: DEMO_LABEL, range: { from, to, days }, venues: out,
      cluster: { ...cluster, bookedHours: round(cluster.bookedHours), capacityHours: round(cluster.capacityHours), utilisationPercent: cluster.capacityHours ? round(cluster.bookedHours / cluster.capacityHours * 100) : 0 } };
  }
}
const round = (n: number) => Math.round(n * 100) / 100;
