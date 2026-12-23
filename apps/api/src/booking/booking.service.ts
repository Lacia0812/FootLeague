import { Injectable } from '@nestjs/common';
import { createHash, randomUUID } from 'node:crypto';
import { AuthStore } from '../auth/store';
import { Permissions } from '../auth/permissions';
import { Identity } from '../auth/sessions';
import { AuthError, object, uuid } from '../auth/input';
import { ResourcesService } from '../scheduling/resources.service';
import { CancellationPolicy, NoPriceError, cancellationCharge, localParts, quote, zonedMs } from './pricing';
import { PoolClient } from 'pg';
import { Access, BookingSupport, QR_STATUSES, amountDue, vietQrOf, HOLD_MINUTES, MAX_ACTIVE_HOLDS, Q, Row, bookingCode, conflict, weekHours, denied, instant, int, invalid, ms, notFound, phone, string, ymd } from './booking.support';

const MONEY_FIELDS_IGNORED = ['price', 'amount', 'totalAmount']; // accepted and deliberately never read: the server prices every booking
/** Pending states occupy the slot until expires_at: HELD (customer filling the form, 10 min) and REQUESTED (waiting for the venue). */
const PENDING = ['HELD', 'REQUESTED'];
export const MAX_OPEN_REQUESTS = 20;
const BOOKING_STATUS = ['HELD', 'REQUESTED', 'CONFIRMED', 'COMPLETED', 'EXPIRED', 'CANCELLED', 'REJECTED', 'NO_SHOW'];
const isExclusion = (e: unknown) => (e as { code?: string })?.code === '23P01';
const isRetryable = (e: unknown) => ['40P01', '40001'].includes((e as { code?: string })?.code ?? '');

/** EX-01..EX-04: public availability, holds, confirmation, cancellation/reschedule under a published policy, operations and manual payment records. */
@Injectable()
export class BookingService {
  constructor(private readonly store: AuthStore, private readonly permissions: Permissions, private readonly resources: ResourcesService, private readonly support: BookingSupport) {}

  private async retrying<T>(run: () => Promise<T>): Promise<T> {
    for (let attempt = 0; ; attempt++) { try { return await run(); } catch (e) { if (attempt >= 3 || !isRetryable(e)) throw e; } }
  }
  private async idempotent(c: Q, userId: string, op: string, key: string | undefined, hash: string, run: () => Promise<Row>): Promise<Row> {
    if (!key) return run();
    const ins = await c.query("INSERT INTO idempotency_records(actor_id,operation,key,request_hash,expires_at) VALUES($1,$2,$3,$4,now()+interval '1 day') ON CONFLICT DO NOTHING", [userId, op, key, hash]);
    if (!ins.rowCount) {
      const rec = (await c.query('SELECT request_hash,response FROM idempotency_records WHERE actor_id=$1 AND operation=$2 AND key=$3', [userId, op, key])).rows[0];
      if (rec.request_hash !== hash) throw conflict('IDEMPOTENCY_KEY_REUSED', 'The key was used for a different request');
      return { ...(rec.response ?? {}), duplicate: true };
    }
    const result = await run();
    await c.query('UPDATE idempotency_records SET response=$4,response_status=200 WHERE actor_id=$1 AND operation=$2 AND key=$3', [userId, op, key, JSON.stringify(result)]);
    return result;
  }
  private key(value: string | undefined): string | undefined { return value === undefined ? undefined : uuid(value); }

  // ---------- EX-01: public search and availability (always live, never cached) ----------

  async search(q: Row) {
    const area = q.area === undefined ? null : string(q.area, 'area', 1, 80).trim();
    const date = q.date === undefined ? null : ymd(q.date, 'date');
    const toInt = (v: unknown, f: string) => v === undefined ? null : int(Number(v), f, 0, 100_000_000);
    const minPrice = toInt(q.minPrice, 'minPrice'); const maxPrice = toInt(q.maxPrice, 'maxPrice');
    if (minPrice !== null && maxPrice !== null && minPrice > maxPrice) throw invalid('maxPrice', 'maxPrice must be ≥ minPrice');
    const amenities = q.amenity === undefined ? null : string(q.amenity, 'amenity', 1, 200).split(',').map(a => a.trim().toLowerCase()).filter(Boolean).slice(0, 10);
    const limit = q.limit === undefined ? 20 : int(Number(q.limit), 'limit', 1, 30);
    const onlyAvailable = q.available === '1' || q.available === 'true';
    if (onlyAvailable && !date) throw invalid('date', 'date is required with available=true');
    const like = area ? '%' + area.toLowerCase().replace(/[\\%_]/g, '\\$&') + '%' : null;
    const venues = (await this.store.pool.query(`SELECT v.*,(SELECT min(price_per_hour) FROM price_rules WHERE venue_id=v.id AND active) AS from_price,(SELECT max(price_per_hour) FROM price_rules WHERE venue_id=v.id AND active) AS to_price,
      (SELECT count(*) FROM pitches WHERE venue_id=v.id AND status='ACTIVE')::int AS pitch_count FROM venues v
      WHERE v.booking_enabled AND v.policy_published_at IS NOT NULL AND ($1::text IS NULL OR lower(coalesce(v.area,'')) LIKE $1 OR lower(v.name) LIKE $1 OR lower(coalesce(v.address,'')) LIKE $1)
      AND ($2::text[] IS NULL OR v.amenities @> $2::text[])
      AND EXISTS(SELECT 1 FROM price_rules pr WHERE pr.venue_id=v.id AND pr.active AND ($3::bigint IS NULL OR pr.price_per_hour>=$3) AND ($4::bigint IS NULL OR pr.price_per_hour<=$4))
      ORDER BY v.name,v.id LIMIT $5`, [like, amenities, minPrice, maxPrice, limit])).rows;
    const out = [];
    for (const v of venues) {
      let availableSlots: number | null = null;
      if (date) { const day = await this.support.daySlots(v, date); availableSlots = day.pitches.reduce((n, p) => n + p.slots.filter(s => s.status === 'AVAILABLE').length, 0); }
      if (onlyAvailable && !availableSlots) continue;
      out.push({ id: v.id, name: v.name, area: v.area, address: v.address, amenities: v.amenities, contactPhone: v.contact_phone, pitchCount: v.pitch_count, fromPricePerHour: Number(v.from_price), toPricePerHour: Number(v.to_price),
        openMinute: v.open_minute, closeMinute: v.close_minute, weeklyHours: weekHours(v), slotMinutes: v.slot_minutes, availableSlots, acceptsVietQr: v.bank_bin !== null });
    }
    return { venues: out, date };
  }

  private async bookableVenue(venueId: string, db: Q = this.store.pool): Promise<Row> {
    const v = (await db.query('SELECT * FROM venues WHERE id=$1 AND booking_enabled AND policy_published_at IS NOT NULL', [uuid(venueId)])).rows[0];
    if (!v) throw notFound();
    return v;
  }

  async venueDetail(venueId: string) {
    const v = await this.bookableVenue(venueId);
    const pitches = (await this.store.pool.query("SELECT id,name FROM pitches WHERE venue_id=$1 AND status='ACTIVE' ORDER BY name", [v.id])).rows;
    const rules = (await this.store.pool.query('SELECT id,name,pitch_id,days_of_week,start_minute,end_minute,min_duration_minutes,price_per_hour FROM price_rules WHERE venue_id=$1 AND active ORDER BY priority DESC,start_minute,id', [v.id])).rows
      .map(r => ({ id: r.id, name: r.name, pitchId: r.pitch_id, daysOfWeek: r.days_of_week, startMinute: r.start_minute, endMinute: r.end_minute, minDurationMinutes: r.min_duration_minutes, pricePerHour: Number(r.price_per_hour) }));
    return { id: v.id, name: v.name, area: v.area, address: v.address, description: v.description, amenities: v.amenities, contactPhone: v.contact_phone, timezone: v.timezone, openMinute: v.open_minute, closeMinute: v.close_minute, weeklyHours: weekHours(v), slotMinutes: v.slot_minutes,
      pitches, priceRules: rules, cancellationPolicy: { version: v.policy_version, publishedAt: v.policy_published_at, ...v.cancellation_policy }, holdMinutes: HOLD_MINUTES, autoConfirm: v.auto_confirm, acceptsVietQr: v.bank_bin !== null };
  }

  async slots(venueId: string, q: Row) {
    const v = await this.bookableVenue(venueId); const date = ymd(q.date, 'date');
    const pitch = q.pitchId === undefined ? null : uuid(q.pitchId);
    return this.support.daySlots(v, date, pitch);
  }

  // ---------- EX-02/03: hold ----------

  async createHold(identity: Identity, input: unknown, idemKey: string | undefined, requestId: string) {
    const b = object(input, ['venueId', 'pitchId', 'startsAt', 'endsAt', 'contactName', 'contactPhone', 'note', ...MONEY_FIELDS_IGNORED]);
    const venueId = uuid(b.venueId); const pitchId = uuid(b.pitchId); const startMs = instant(b.startsAt, 'startsAt'); const endMs = instant(b.endsAt, 'endsAt');
    const contactName = string(b.contactName, 'contactName', 2, 100).trim(); if ([...contactName].length < 2) throw invalid('contactName', 'Name required');
    const contactPhone = phone(b.contactPhone); const note = b.note === undefined || b.note === null ? null : string(b.note, 'note', 0, 300).trim() || null;
    const key = this.key(idemKey);
    await this.store.limit(`booking-hold:${identity.userId}`, 40, 600);
    const hash = createHash('sha256').update(JSON.stringify([venueId, pitchId, startMs, endMs, contactName, contactPhone, note])).digest('hex');
    try {
      return await this.retrying(() => this.store.transaction(c => this.idempotent(c, identity.userId, 'BOOKING_HOLD', key, hash, async () => {
        await c.query('SELECT pg_advisory_xact_lock(hashtextextended($1,0))', [`booking-hold:${identity.userId}`]); // serialises this user's holds so the cap below cannot be raced
        // Serialize first-time resource creation and exclusion insertion for this pitch.
        // Cross-module conflicts still use the shared reservation exclusion constraint.
        await c.query('SELECT pg_advisory_xact_lock(hashtextextended($1,0))', [`booking-pitch:${pitchId}`]);
        const venue = (await c.query('SELECT * FROM venues WHERE id=$1 AND booking_enabled AND policy_published_at IS NOT NULL', [venueId])).rows[0];
        if (!venue) throw notFound();
        const pitch = (await c.query("SELECT id FROM pitches WHERE id=$1 AND venue_id=$2 AND status='ACTIVE'", [pitchId, venueId])).rows[0];
        if (!pitch) throw invalid('pitchId', 'Pitch is not bookable at this venue');
        this.support.checkWindow(venue, startMs, endMs, Date.now());
        const live = (await c.query("SELECT count(*)::int AS n FROM bookings WHERE customer_id=$1 AND status='HELD' AND expires_at>clock_timestamp()", [identity.userId])).rows[0].n;
        if (live >= MAX_ACTIVE_HOLDS) throw new AuthError('HOLD_LIMIT', 'Too many unconfirmed holds; wait for them to be confirmed or expire', 429);
        const rules = await this.support.rules(venueId, c);
        let priced; try { priced = quote(rules, pitchId, venue.timezone, startMs, endMs, venue.slot_minutes); } catch (e) { if (e instanceof NoPriceError) throw invalid('startsAt', 'No price rule covers this time', 'NO_PRICE_RULE'); throw e; }
        // One transaction: expire stale holds of this pitch, then insert; the shared exclusion constraint settles every race (no cron needed).
        const resource = await this.resources.resourceId(c, 'PITCH', pitchId);
        await c.query('SELECT expire_stale_booking_holds($1)', [pitchId]);
        const row = (await c.query(`INSERT INTO bookings(code,venue_id,pitch_id,customer_id,contact_name,contact_phone,note,starts_at,ends_at,status,expires_at,total_amount,policy_version,policy_snapshot)
          VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,'HELD',clock_timestamp()+make_interval(mins=>$10),$11,$12,$13) RETURNING id`,
          [await this.freshCode(c), venueId, pitchId, identity.userId, contactName, contactPhone, note, new Date(startMs).toISOString(), new Date(endMs).toISOString(), HOLD_MINUTES, priced.total, venue.policy_version, JSON.stringify(venue.cancellation_policy)])).rows[0];
        await c.query('INSERT INTO resource_reservations(resource_id,booking_id,starts_at,ends_at) VALUES($1,$2,$3,$4)', [resource, row.id, new Date(startMs).toISOString(), new Date(endMs).toISOString()]);
        for (const l of priced.lines) await c.query('INSERT INTO booking_lines(booking_id,pitch_id,starts_at,ends_at,price_rule_id,rule_name,unit_price_per_hour,amount) VALUES($1,$2,$3,$4,$5,$6,$7,$8)', [row.id, pitchId, new Date(l.startMs).toISOString(), new Date(l.endMs).toISOString(), l.ruleId, l.ruleName, l.unitPricePerHour, l.amount]);
        await c.query("INSERT INTO booking_status_history(booking_id,from_status,to_status,actor_id,actor_role,reason,metadata) VALUES($1,NULL,'HELD',$2,'CUSTOMER','Hold created',$3)", [row.id, identity.userId, JSON.stringify({ totalAmount: priced.total, requestId })]);
        return this.support.present(c, (await this.support.load(c, row.id))!, 'CUSTOMER', null, true);
      })));
    } catch (e) {
      if (isExclusion(e)) throw conflict('SLOT_TAKEN', 'This time slot is no longer available', { conflict: await this.support.conflictKind(pitchId, startMs, endMs) });
      throw e;
    }
  }
  // ---------- P22.10: weekly series ----------

  /**
   * One request books the same pitch and time for N consecutive weeks (2–12). Every session is an ordinary booking created directly as
   * REQUESTED (or CONFIRMED on auto-confirm venues): sessions that clash (booking, match, maintenance), fall outside the window or have no price
   * are skipped and reported per date; nothing is created when every session is skipped.
   */
  async createSeries(identity: Identity, input: unknown, idemKey: string | undefined, requestId: string) {
    const b = object(input, ['venueId', 'pitchId', 'startsAt', 'endsAt', 'weeks', 'contactName', 'contactPhone', 'note', ...MONEY_FIELDS_IGNORED]);
    const venueId = uuid(b.venueId); const pitchId = uuid(b.pitchId); const startMs = instant(b.startsAt, 'startsAt'); const endMs = instant(b.endsAt, 'endsAt');
    const weeks = int(b.weeks, 'weeks', 2, 12);
    const contactName = string(b.contactName, 'contactName', 2, 100).trim(); if ([...contactName].length < 2) throw invalid('contactName', 'Name required');
    const contactPhone = phone(b.contactPhone); const note = b.note === undefined || b.note === null ? null : string(b.note, 'note', 0, 300).trim() || null;
    const key = this.key(idemKey);
    await this.store.limit(`booking-hold:${identity.userId}`, 40, 600);
    const hash = createHash('sha256').update(JSON.stringify(['series', venueId, pitchId, startMs, endMs, weeks, contactName, contactPhone, note])).digest('hex');
    return this.retrying(() => this.store.transaction(c => this.idempotent(c, identity.userId, 'BOOKING_SERIES', key, hash, async () => {
      await c.query('SELECT pg_advisory_xact_lock(hashtextextended($1,0))', [`booking-hold:${identity.userId}`]);
      await c.query('SELECT pg_advisory_xact_lock(hashtextextended($1,0))', [`booking-pitch:${pitchId}`]);
      const venue = (await c.query('SELECT * FROM venues WHERE id=$1 AND booking_enabled AND policy_published_at IS NOT NULL', [venueId])).rows[0];
      if (!venue) throw notFound();
      if (!(await c.query("SELECT 1 FROM pitches WHERE id=$1 AND venue_id=$2 AND status='ACTIVE'", [pitchId, venueId])).rowCount) throw invalid('pitchId', 'Pitch is not bookable at this venue');
      this.support.checkWindow(venue, startMs, endMs, Date.now()); // the first session must itself be valid
      const tz = venue.timezone as string; const first = localParts(startMs, tz); const minutes = (endMs - startMs) / 60_000;
      const rules = await this.support.rules(venueId, c); const resource = await this.resources.resourceId(c, 'PITCH', pitchId);
      await c.query('SELECT expire_stale_booking_holds($1)', [pitchId]);
      let open = (await c.query("SELECT count(*)::int AS n FROM bookings WHERE customer_id=$1 AND status='REQUESTED' AND expires_at>clock_timestamp()", [identity.userId])).rows[0].n;
      const series = (await c.query('INSERT INTO booking_series(venue_id,pitch_id,customer_id,weeks,first_starts_at,first_ends_at) VALUES($1,$2,$3,$4,$5,$6) RETURNING id',
        [venueId, pitchId, identity.userId, weeks, new Date(startMs).toISOString(), new Date(endMs).toISOString()])).rows[0].id as string;
      const created: string[] = []; const skipped: { date: string; startsAt: string; code: string; conflict?: string }[] = [];
      for (let i = 0; i < weeks; i++) {
        const date = new Date(Date.parse(first.ymd + 'T00:00:00Z') + i * 7 * 86_400_000).toISOString().slice(0, 10);
        const s = zonedMs(date, first.minute, tz); const e = s + minutes * 60_000; const at = new Date(s).toISOString();
        try { this.support.checkWindow(venue, s, e, Date.now()); } catch (err) { skipped.push({ date, startsAt: at, code: (err as AuthError).code ?? 'INVALID_BOOKING_TIME' }); continue; }
        if (!venue.auto_confirm && open >= MAX_OPEN_REQUESTS) { skipped.push({ date, startsAt: at, code: 'REQUEST_LIMIT' }); continue; }
        let priced; try { priced = quote(rules, pitchId, tz, s, e, venue.slot_minutes); } catch (err) { if (err instanceof NoPriceError) { skipped.push({ date, startsAt: at, code: 'NO_PRICE_RULE' }); continue; } throw err; }
        await c.query('SAVEPOINT session');
        const deadline = (await c.query(`SELECT GREATEST(LEAST(clock_timestamp()+interval '24 hours',$1::timestamptz-interval '1 hour'),LEAST(clock_timestamp()+interval '30 minutes',$1::timestamptz)) AS d`, [at])).rows[0].d;
        const status = venue.auto_confirm ? 'CONFIRMED' : 'REQUESTED';
        const row = (await c.query(`INSERT INTO bookings(code,venue_id,pitch_id,customer_id,contact_name,contact_phone,note,starts_at,ends_at,status,expires_at,submitted_at,confirmed_at,total_amount,policy_version,policy_snapshot,series_id)
          VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,clock_timestamp(),$12,$13,$14,$15,$16) RETURNING id`,
          [await this.freshCode(c), venueId, pitchId, identity.userId, contactName, contactPhone, note, at, new Date(e).toISOString(), status, venue.auto_confirm ? null : deadline,
            venue.auto_confirm ? new Date().toISOString() : null, priced.total, venue.policy_version, JSON.stringify(venue.cancellation_policy), series])).rows[0];
        try { await c.query('INSERT INTO resource_reservations(resource_id,booking_id,starts_at,ends_at) VALUES($1,$2,$3,$4)', [resource, row.id, at, new Date(e).toISOString()]); }
        catch (err) {
          if (!isExclusion(err)) throw err;
          await c.query('ROLLBACK TO SAVEPOINT session');
          skipped.push({ date, startsAt: at, code: 'SLOT_TAKEN', conflict: (await this.support.occupancy([pitchId], s, e, c))[0]?.kind ?? 'BOOKED' }); continue;
        }
        for (const l of priced.lines) await c.query('INSERT INTO booking_lines(booking_id,pitch_id,starts_at,ends_at,price_rule_id,rule_name,unit_price_per_hour,amount) VALUES($1,$2,$3,$4,$5,$6,$7,$8)', [row.id, pitchId, new Date(l.startMs).toISOString(), new Date(l.endMs).toISOString(), l.ruleId, l.ruleName, l.unitPricePerHour, l.amount]);
        await c.query("INSERT INTO booking_status_history(booking_id,from_status,to_status,actor_id,actor_role,reason,metadata) VALUES($1,NULL,'REQUESTED',$2,'CUSTOMER','Weekly series request',$3)", [row.id, identity.userId, JSON.stringify({ requestId, seriesId: series, week: i + 1, totalAmount: priced.total })]);
        if (venue.auto_confirm) await c.query("INSERT INTO booking_status_history(booking_id,from_status,to_status,actor_role,reason,metadata) VALUES($1,'REQUESTED','CONFIRMED','SYSTEM','Auto-confirmed (venue setting)',$2)", [row.id, JSON.stringify({ requestId })]);
        await c.query('RELEASE SAVEPOINT session');
        created.push(row.id); open++;
      }
      if (!created.length) throw conflict('SERIES_EMPTY', 'Every week of this series is unavailable', { skipped });
      const users = (await c.query(`SELECT DISTINCT r.user_id FROM role_bindings r JOIN users u ON u.id=r.user_id AND u.status='ACTIVE'
        WHERE r.revoked_at IS NULL AND ((r.scope_type='VENUE' AND r.venue_id=$1 AND r.role IN ('VENUE_OWNER','VENUE_STAFF')) OR (r.scope_type='ORGANIZATION' AND r.role='ORGANIZER' AND r.organization_id=$2))`, [venueId, venue.organization_id])).rows;
      for (const u of users) if (u.user_id !== identity.userId)
        await c.query(`INSERT INTO notifications(user_id,dedupe_key,event_type,target_type,target_id,payload) VALUES($1,$2,'BOOKING_SERIES_REQUESTED','BOOKING',$3,$4) ON CONFLICT(user_id,dedupe_key) DO NOTHING`,
          [u.user_id, `booking-series:${series}`, created[0], JSON.stringify({ venueName: venue.name, weeks, sessions: created.length, skipped: skipped.length, startsAt: new Date(startMs).toISOString(), endsAt: new Date(endMs).toISOString(), autoConfirmed: !!venue.auto_confirm })]);
      return { ...(await this.seriesView(c, series, 'CUSTOMER', null)), skipped };
    })));
  }

  private async seriesView(c: Q, id: string, viewer: 'CUSTOMER' | 'VENUE', access: Access | null) {
    const s = (await c.query('SELECT * FROM booking_series WHERE id=$1', [id])).rows[0];
    const rows = (await c.query(`SELECT b.*,(b.status IN ('HELD','REQUESTED') AND b.expires_at<=clock_timestamp()) AS stale,v.name AS venue_name,v.timezone,v.organization_id,p.name AS pitch_name FROM bookings b JOIN venues v ON v.id=b.venue_id JOIN pitches p ON p.id=b.pitch_id
      WHERE b.series_id=$1 ORDER BY b.starts_at,b.id`, [id])).rows;
    const bookings = []; for (const r of rows) bookings.push(await this.support.present(c, r, viewer, access, false));
    return { id, venueId: s.venue_id, pitchId: s.pitch_id, weeks: s.weeks, createdAt: s.created_at, viewerRole: viewer, bookings };
  }

  private async seriesAccess(identity: Identity, id: string) {
    uuid(id); const s = (await this.store.pool.query('SELECT * FROM booking_series WHERE id=$1', [id])).rows[0]; if (!s) throw notFound();
    if (s.customer_id === identity.userId) return { s, viewer: 'CUSTOMER' as const, access: null };
    const access = (await this.support.managed(identity, s.venue_id)).get(s.venue_id); if (!access) throw notFound();
    return { s, viewer: 'VENUE' as const, access };
  }

  async series(identity: Identity, id: string) {
    const { viewer, access } = await this.seriesAccess(identity, id);
    return this.seriesView(this.store.pool, id, viewer, access);
  }

  /** Confirm every waiting session (venue) or cancel every future session (either side). Each session goes through the single-booking
   * transition with its own version, policy charge and history, so the outcome is reported per session. */
  async seriesAction(identity: Identity, id: string, action: 'confirm' | 'cancel', input: unknown, requestId: string) {
    const body = object(input ?? {}, ['reason']); const reason = action === 'cancel' ? string(body.reason, 'reason', 3, 300).trim() : '';
    const { viewer } = await this.seriesAccess(identity, id);
    if (action === 'confirm' && viewer !== 'VENUE') throw denied();
    const states = action === 'confirm' ? ['REQUESTED'] : ['HELD', 'REQUESTED', 'CONFIRMED'];
    const rows = (await this.store.pool.query('SELECT id,version FROM bookings WHERE series_id=$1 AND status=ANY($2::text[]) AND starts_at>clock_timestamp() ORDER BY starts_at', [id, states])).rows;
    const results = [];
    for (const r of rows) {
      try {
        const v = action === 'confirm' ? await this.confirm(identity, r.id, { expectedVersion: r.version }, requestId) : await this.cancel(identity, r.id, { reason, expectedVersion: r.version }, requestId);
        results.push({ id: r.id, ok: true, status: (v as Row).status, chargeAmount: (v as Row).settlement?.chargeAmount ?? 0 });
      } catch (e) { results.push({ id: r.id, ok: false, code: (e as AuthError).code ?? 'ERROR' }); }
    }
    return { seriesId: id, action, results };
  }

  private async freshCode(c: Q): Promise<string> {
    for (let i = 0; i < 5; i++) { const code = bookingCode(); if (!(await c.query('SELECT 1 FROM bookings WHERE code=$1', [code])).rowCount) return code; }
    throw new AuthError('INTERNAL_ERROR', 'Could not allocate a booking code', 500);
  }

  // ---------- reading ----------

  async mine(identity: Identity, q: Row) {
    const status = q.status === undefined ? null : string(q.status, 'status', 3, 20); if (status && !BOOKING_STATUS.includes(status)) throw invalid('status', 'Unknown status');
    const limit = q.limit === undefined ? 50 : int(Number(q.limit), 'limit', 1, 100);
    const rows = (await this.store.pool.query(`SELECT b.*,(b.status IN ('HELD','REQUESTED') AND b.expires_at<=clock_timestamp()) AS stale,v.name AS venue_name,v.timezone,v.organization_id,p.name AS pitch_name FROM bookings b JOIN venues v ON v.id=b.venue_id JOIN pitches p ON p.id=b.pitch_id
      WHERE b.customer_id=$1 AND ($2::text IS NULL OR b.status=$2 OR ($2='EXPIRED' AND b.status IN ('HELD','REQUESTED') AND b.expires_at<=clock_timestamp())) ORDER BY b.created_at DESC,b.id LIMIT $3`, [identity.userId, status, limit])).rows;
    const out = []; for (const r of rows) out.push(await this.support.present(this.store.pool, r, 'CUSTOMER', null, false));
    return { bookings: out };
  }

  /** Customers see their own booking; venue staff/owners see their venue's; anyone else gets a neutral 404. */
  async get(identity: Identity, id: string) {
    uuid(id); const b = await this.support.load(this.store.pool, id); if (!b) throw notFound();
    if (b.customer_id === identity.userId) return this.support.present(this.store.pool, b, 'CUSTOMER', null, true);
    const access = (await this.support.managed(identity, b.venue_id)).get(b.venue_id);
    if (!access) throw notFound();
    return this.support.present(this.store.pool, b, 'VENUE', access, true);
  }

  // ---------- state machine ----------

  private async move(c: Q, b: Row, to: string, actorId: string | null, role: 'CUSTOMER' | 'VENUE' | 'SYSTEM', reason: string, meta: Row, patch: Row = {}) {
    const sets = ['status=$2', 'version=version+1', 'updated_at=clock_timestamp()']; const args: unknown[] = [b.id, to];
    for (const [col, val] of Object.entries(patch)) { args.push(val); sets.push(`${col}=$${args.length}`); }
    await c.query(`UPDATE bookings SET ${sets.join(',')} WHERE id=$1`, args);
    await c.query('INSERT INTO booking_status_history(booking_id,from_status,to_status,actor_id,actor_role,reason,metadata) VALUES($1,$2,$3,$4,$5,$6,$7)', [b.id, b.status, to, actorId, role, reason, JSON.stringify(meta)]);
    await this.notify(c, b, to, role, actorId, reason, Number(b.version) + 1, { ...b, ...patch });
  }

  /** P22.07: in-app notifications in the same transaction as the transition. Customers hear about the venue's decisions and changes; the venue
   * (venue roles + organizers of the owning organization) hears about new requests and customer cancellations/changes. Never the actor. */
  private async notify(c: Q, b: Row, to: string, role: string, actorId: string | null, reason: string, version: number, now: Row) {
    const toVenue = role === 'CUSTOMER' && (to === 'REQUESTED' || (to === 'CANCELLED' && b.status !== 'HELD') || (to === b.status && b.status !== 'HELD'));
    const toCustomer = role !== 'CUSTOMER' && to !== 'HELD' && !(to === 'CONFIRMED' && role === 'SYSTEM'); // auto-confirm is reported on the request itself
    if (!toVenue && !toCustomer) return;
    const event = to === b.status ? 'BOOKING_RESCHEDULED' : role === 'CUSTOMER' && to === 'CANCELLED' ? 'BOOKING_CANCELLED_BY_CUSTOMER' : `BOOKING_${to}`;
    const v = (await c.query('SELECT name FROM venues WHERE id=$1', [b.venue_id])).rows[0];
    const users: string[] = toCustomer ? [b.customer_id] : await this.venueUsers(c, b.venue_id);
    const payload = JSON.stringify({ code: b.code, venueName: v.name, startsAt: new Date(now.starts_at).toISOString(), endsAt: new Date(now.ends_at).toISOString(), reason: role === 'SYSTEM' && to !== 'EXPIRED' ? '' : reason });
    for (const u of users) if (u !== actorId)
      await c.query(`INSERT INTO notifications(user_id,dedupe_key,event_type,target_type,target_id,payload) VALUES($1,$2,$3,'BOOKING',$4,$5) ON CONFLICT(user_id,dedupe_key) DO NOTHING`, [u, `booking:${b.id}:${version}`, event, b.id, payload]);
  }
  /** Venue roles + organizers of the owning organization. */
  private async venueUsers(c: Q, venueId: string): Promise<string[]> {
    return (await c.query(`SELECT DISTINCT r.user_id FROM role_bindings r JOIN users u ON u.id=r.user_id AND u.status='ACTIVE' JOIN venues v ON v.id=$1
      WHERE r.revoked_at IS NULL AND ((r.scope_type='VENUE' AND r.venue_id=v.id AND r.role IN ('VENUE_OWNER','VENUE_STAFF')) OR (r.scope_type='ORGANIZATION' AND r.role='ORGANIZER' AND r.organization_id=v.organization_id))`, [venueId])).rows.map(r => r.user_id as string);
  }
  private release = (c: Q, id: string) => c.query('UPDATE resource_reservations SET active=false WHERE booking_id=$1 AND active', [id]);
  private expected(input: Row, b: Row) {
    if (input.expectedVersion !== undefined && input.expectedVersion !== b.version) throw conflict('VERSION_CONFLICT', 'The booking changed; reload before retrying', { currentVersion: b.version });
  }

  /** Runs a transition on a locked booking. `who` resolves the caller's relationship so a non-party can never learn the booking exists. */
  private async act<T>(identity: Identity, id: string, body: (c: PoolClient, b: Row, who: { customer: boolean; access: Access | null }) => Promise<T | { expired: true }>) {
    uuid(id);
    const result = await this.retrying(() => this.store.transaction(async c => {
      const b = await this.support.load(c, id, true); if (!b) throw notFound();
      const access = (await this.support.managed(identity, b.venue_id, c)).get(b.venue_id) ?? null; const customer = b.customer_id === identity.userId;
      if (!customer && !access) throw notFound();
      return body(c, b, { customer, access });
    }));
    if ((result as { expired?: boolean })?.expired) throw conflict('HOLD_EXPIRED', 'The hold expired; the slot was released. Create a new booking');
    return result as T;
  }
  private async expireNow(c: Q, b: Row) { await c.query('SELECT expire_stale_booking_holds($1)', [b.pitch_id]); return { expired: true as const }; }

  /**
   * P22.02: the customer sends a held booking to the venue. HELD → REQUESTED with a decision deadline (venue must answer before it, else the slot
   * is released), or straight to CONFIRMED when the venue has auto-confirm on. The 10-minute hold only covers filling in the form.
   */
  async submit(identity: Identity, id: string, input: unknown, requestId: string) {
    const body = object(input ?? {}, ['expectedVersion']);
    return this.act(identity, id, async (c, b, who) => {
      if (!who.customer) throw notFound();
      this.expected(body, b);
      if (b.status !== 'HELD') throw conflict('BOOKING_STATE_INVALID', `Only a held booking can be sent (now ${b.status})`);
      if (b.stale) return this.expireNow(c, b);
      const open = (await c.query("SELECT count(*)::int AS n FROM bookings WHERE customer_id=$1 AND status='REQUESTED' AND expires_at>clock_timestamp()", [identity.userId])).rows[0].n;
      if (open >= MAX_OPEN_REQUESTS) throw new AuthError('REQUEST_LIMIT', 'Too many requests waiting for venues; wait for answers first', 429);
      const venue = (await c.query('SELECT auto_confirm FROM venues WHERE id=$1', [b.venue_id])).rows[0];
      // Decision deadline: 24 h, but at the latest 1 h before kick-off; never less than 30 min (or the start itself when closer).
      const deadline = (await c.query(`SELECT GREATEST(LEAST(clock_timestamp()+interval '24 hours',$1::timestamptz-interval '1 hour'),LEAST(clock_timestamp()+interval '30 minutes',$1::timestamptz)) AS d`, [b.starts_at])).rows[0].d;
      await this.move(c, b, 'REQUESTED', identity.userId, 'CUSTOMER', 'Request sent to the venue', { requestId, decisionDeadline: deadline }, { expires_at: deadline, submitted_at: new Date().toISOString() });
      if (venue?.auto_confirm) {
        await this.move(c, { ...b, status: 'REQUESTED', version: Number(b.version) + 1 }, 'CONFIRMED', null, 'SYSTEM', 'Auto-confirmed (venue setting)', { requestId }, { confirmed_at: new Date().toISOString(), expires_at: null });
      }
      return this.support.present(c, (await this.support.load(c, id))!, 'CUSTOMER', null, true);
    });
  }

  async confirm(identity: Identity, id: string, input: unknown, requestId: string) {
    const body = object(input ?? {}, ['expectedVersion']);
    return this.act(identity, id, async (c, b, who) => {
      if (!who.access) throw denied();
      this.expected(body, b);
      if (!PENDING.includes(b.status)) throw conflict('BOOKING_STATE_INVALID', `Only a requested booking can be confirmed (now ${b.status})`);
      if (b.stale) return this.expireNow(c, b);
      await this.move(c, b, 'CONFIRMED', identity.userId, 'VENUE', 'Confirmed by venue', { requestId }, { confirmed_at: new Date().toISOString(), confirmed_by: identity.userId, expires_at: null });
      return this.support.present(c, (await this.support.load(c, id))!, 'VENUE', who.access, true);
    });
  }

  async reject(identity: Identity, id: string, input: unknown, requestId: string) {
    const body = object(input, ['reason', 'expectedVersion']); const reason = string(body.reason, 'reason', 3, 300).trim();
    return this.act(identity, id, async (c, b, who) => {
      if (!who.access) throw denied();
      this.expected(body, b);
      if (!PENDING.includes(b.status)) throw conflict('BOOKING_STATE_INVALID', `Only a requested booking can be rejected (now ${b.status})`);
      if (b.stale) return this.expireNow(c, b);
      await this.move(c, b, 'REJECTED', identity.userId, 'VENUE', reason, { requestId }, { close_reason: reason, expires_at: null });
      await this.release(c, id);
      return this.support.present(c, (await this.support.load(c, id))!, 'VENUE', who.access, true);
    });
  }

  /** EX-04: cancellation by the customer follows the policy snapshot taken at hold time; venue-initiated cancellations never charge the customer. Money is only RECORDED, never moved. */
  async cancel(identity: Identity, id: string, input: unknown, requestId: string) {
    const body = object(input, ['reason', 'expectedVersion']); const reason = string(body.reason, 'reason', 3, 300).trim();
    return this.act(identity, id, async (c, b, who) => {
      this.expected(body, b);
      if (PENDING.includes(b.status) && b.stale) return this.expireNow(c, b);
      if (!['HELD', 'REQUESTED', 'CONFIRMED'].includes(b.status)) throw conflict('BOOKING_STATE_INVALID', `A ${b.status} booking cannot be cancelled`);
      if (ms(b.starts_at) <= Date.now()) throw conflict('BOOKING_STARTED', 'The booking has already started');
      const byVenue = !who.customer && !!who.access; const policy = b.policy_snapshot as CancellationPolicy;
      const charge = b.status === 'CONFIRMED' && !byVenue ? cancellationCharge(policy, Number(b.total_amount), ms(b.starts_at), Date.now()) : { percent: 0, amount: 0 };
      await this.move(c, b, 'CANCELLED', identity.userId, byVenue ? 'VENUE' : 'CUSTOMER', reason, { requestId, chargePercent: charge.percent, chargeAmount: charge.amount, policyVersion: b.policy_version, fromStatus: b.status }, { cancellation_charge: charge.amount, close_reason: reason, expires_at: null });
      await this.release(c, id);
      const view = await this.support.present(c, (await this.support.load(c, id))!, byVenue ? 'VENUE' : 'CUSTOMER', who.access, true);
      const net = view.paymentSummary.netPaid as number;
      return { ...view, settlement: { chargePercent: charge.percent, chargeAmount: charge.amount, netPaid: net, refundDue: Math.max(0, net - charge.amount), note: 'Chỉ ghi nhận thủ công — không có hoàn tiền tự động' } };
    });
  }

  async reschedule(identity: Identity, id: string, input: unknown, requestId: string) {
    const body = object(input, ['startsAt', 'endsAt', 'reason', 'expectedVersion']);
    const startMs = instant(body.startsAt, 'startsAt'); const endMs = instant(body.endsAt, 'endsAt'); const reason = string(body.reason, 'reason', 3, 300).trim();
    let pitchId = ''; let oldStart = 0; let oldEnd = 0;
    try {
      return await this.act(identity, id, async (c, b, who) => {
        this.expected(body, b); pitchId = b.pitch_id; oldStart = ms(b.starts_at); oldEnd = ms(b.ends_at);
        if (!['HELD', 'REQUESTED', 'CONFIRMED'].includes(b.status)) throw conflict('BOOKING_STATE_INVALID', `A ${b.status} booking cannot be rescheduled`);
        if (PENDING.includes(b.status) && b.stale) return this.expireNow(c, b);
        if (oldStart <= Date.now()) throw conflict('BOOKING_STARTED', 'The booking has already started');
        const byVenue = !who.customer && !!who.access; const policy = b.policy_snapshot as CancellationPolicy;
        if (b.status === 'CONFIRMED' && !byVenue) {
          if ((oldStart - Date.now()) / 3_600_000 < policy.rescheduleMinHoursBefore) throw conflict('RESCHEDULE_TOO_LATE', `Policy requires ${policy.rescheduleMinHoursBefore}h notice to change the time`);
          if (b.reschedule_count >= policy.maxReschedules) throw conflict('RESCHEDULE_LIMIT', `Policy allows ${policy.maxReschedules} reschedule(s)`);
        }
        if (startMs === oldStart && endMs === oldEnd) throw invalid('startsAt', 'The new time equals the current time');
        const venue = (await c.query('SELECT * FROM venues WHERE id=$1', [b.venue_id])).rows[0];
        this.support.checkWindow(venue, startMs, endMs, Date.now());
        let priced; try { priced = quote(await this.support.rules(b.venue_id, c), b.pitch_id, venue.timezone, startMs, endMs, venue.slot_minutes); } catch (e) { if (e instanceof NoPriceError) throw invalid('startsAt', 'No price rule covers this time', 'NO_PRICE_RULE'); throw e; }
        await c.query('SELECT expire_stale_booking_holds($1)', [b.pitch_id]);
        await c.query('UPDATE resource_reservations SET starts_at=$2,ends_at=$3 WHERE booking_id=$1 AND active', [id, new Date(startMs).toISOString(), new Date(endMs).toISOString()]); // 23P01 when the new interval is taken
        await c.query('UPDATE booking_lines SET active=false WHERE booking_id=$1 AND active', [id]);
        for (const l of priced.lines) await c.query('INSERT INTO booking_lines(booking_id,pitch_id,starts_at,ends_at,price_rule_id,rule_name,unit_price_per_hour,amount) VALUES($1,$2,$3,$4,$5,$6,$7,$8)', [id, b.pitch_id, new Date(l.startMs).toISOString(), new Date(l.endMs).toISOString(), l.ruleId, l.ruleName, l.unitPricePerHour, l.amount]);
        await this.move(c, b, b.status, identity.userId, byVenue ? 'VENUE' : 'CUSTOMER', reason, { requestId, kind: 'RESCHEDULE', from: { startsAt: new Date(oldStart).toISOString(), endsAt: new Date(oldEnd).toISOString(), totalAmount: Number(b.total_amount) }, to: { startsAt: new Date(startMs).toISOString(), endsAt: new Date(endMs).toISOString(), totalAmount: priced.total } },
          { starts_at: new Date(startMs).toISOString(), ends_at: new Date(endMs).toISOString(), total_amount: priced.total, reschedule_count: b.reschedule_count + 1 });
        return this.support.present(c, (await this.support.load(c, id))!, byVenue ? 'VENUE' : 'CUSTOMER', who.access, true);
      });
    } catch (e) {
      if (isExclusion(e)) throw conflict('SLOT_TAKEN', 'The new time slot is not available; the booking keeps its current time', { conflict: await this.support.conflictKind(pitchId, startMs, endMs) });
      throw e;
    }
  }

  async complete(identity: Identity, id: string, input: unknown, requestId: string) {
    const body = object(input ?? {}, ['expectedVersion']);
    return this.act(identity, id, async (c, b, who) => {
      if (!who.access) throw denied(); this.expected(body, b);
      if (b.status !== 'CONFIRMED') throw conflict('BOOKING_STATE_INVALID', `Only a confirmed booking can be completed (now ${b.status})`);
      if (ms(b.starts_at) > Date.now()) throw conflict('BOOKING_NOT_STARTED', 'The booking has not started yet');
      await this.move(c, b, 'COMPLETED', identity.userId, 'VENUE', 'Marked completed', { requestId });
      return this.support.present(c, (await this.support.load(c, id))!, 'VENUE', who.access, true);
    });
  }

  async noShow(identity: Identity, id: string, input: unknown, requestId: string) {
    const body = object(input ?? {}, ['reason', 'expectedVersion']); const reason = body.reason === undefined ? 'Customer did not show up' : string(body.reason, 'reason', 3, 300).trim();
    return this.act(identity, id, async (c, b, who) => {
      if (!who.access) throw denied(); this.expected(body, b);
      if (b.status !== 'CONFIRMED') throw conflict('BOOKING_STATE_INVALID', `Only a confirmed booking can be marked no-show (now ${b.status})`);
      if (ms(b.starts_at) > Date.now()) throw conflict('BOOKING_NOT_STARTED', 'The booking has not started yet');
      await this.move(c, b, 'NO_SHOW', identity.userId, 'VENUE', reason, { requestId }, { close_reason: reason });
      await this.release(c, id);
      return this.support.present(c, (await this.support.load(c, id))!, 'VENUE', who.access, true);
    });
  }

  /** EX-05: manual / simulated money record. Always labelled demo; bounded by what the server knows about the booking. */
  async recordPayment(identity: Identity, id: string, input: unknown, idemKey: string | undefined, requestId: string) {
    const body = object(input, ['kind', 'amount', 'method', 'note']); const key = this.key(idemKey);
    if (!['DEPOSIT', 'PAYMENT', 'REFUND'].includes(body.kind as string)) throw invalid('kind', 'DEPOSIT, PAYMENT or REFUND');
    if (!['CASH', 'BANK_TRANSFER_MANUAL', 'VIETQR', 'SIMULATED'].includes(body.method as string)) throw invalid('method', 'CASH, BANK_TRANSFER_MANUAL, VIETQR or SIMULATED');
    const kind = body.kind as string; const method = body.method as string; const amount = int(body.amount, 'amount', 1, 100_000_000);
    const note = body.note === undefined || body.note === null ? null : string(body.note, 'note', 0, 300).trim() || null;
    const hash = createHash('sha256').update(JSON.stringify([id, kind, amount, method, note])).digest('hex');
    return this.act(identity, id, async (c, b, who) => {
      if (!who.access) throw denied();
      return this.idempotent(c, identity.userId, 'BOOKING_PAYMENT', key, hash, async () => {
        if (!['CONFIRMED', 'COMPLETED', 'NO_SHOW', 'CANCELLED'].includes(b.status)) throw conflict('BOOKING_STATE_INVALID', `Payments are recorded on confirmed or closed bookings (now ${b.status})`);
        const net = Number((await c.query("SELECT COALESCE(sum(CASE WHEN kind='REFUND' THEN -amount ELSE amount END),0) AS n FROM manual_payment_records WHERE booking_id=$1", [id])).rows[0].n);
        // P23.05: money the customer reported before cancelling / moving to a cheaper slot did arrive: it may be recorded in full, then refunded.
        const reported = method === 'VIETQR' && kind !== 'REFUND' && b.transfer_reported_at ? Number(b.transfer_reported_amount) : null;
        const due = Math.max(amountDue(b), reported === null ? 0 : net + reported);
        if (kind !== 'REFUND' && net + amount > Math.max(due, 0)) throw invalid('amount', `Recorded payments would exceed the amount due (${due})`, 'PAYMENT_EXCEEDS_DUE');
        if (kind === 'REFUND' && amount > net) throw invalid('amount', `Refund exceeds the net recorded payments (${net})`, 'REFUND_EXCEEDS_PAID');
        await c.query('INSERT INTO manual_payment_records(booking_id,kind,amount,method,note,recorded_by) VALUES($1,$2,$3,$4,$5,$6)', [id, kind, amount, method, note, identity.userId]);
        await this.permissions.audit(c, identity.userId, 'BOOKING_PAYMENT_RECORDED', 'booking', id, null, { kind, amount, method, demo: true }, 'Manual demo record', requestId);
        if (method === 'VIETQR' && kind !== 'REFUND') {
          await c.query('UPDATE bookings SET transfer_reported_at=NULL,transfer_reported_amount=NULL WHERE id=$1', [id]);
          await this.notifyTransfer(c, b, 'BOOKING_TRANSFER_CONFIRMED', [b.customer_id], identity.userId, { amount });
        }
        return this.support.present(c, (await this.support.load(c, id))!, 'VENUE', who.access, true);
      });
    });
  }

  // ---------- P23.05: VietQR transfer claims ----------

  private async notifyTransfer(c: Q, b: Row, event: string, users: string[], actorId: string, extra: Row) {
    const payload = JSON.stringify({ code: b.code, venueName: b.venue_name, startsAt: new Date(b.starts_at).toISOString(), endsAt: new Date(b.ends_at).toISOString(), ...extra });
    for (const u of users) if (u !== actorId)
      await c.query("INSERT INTO notifications(user_id,dedupe_key,event_type,target_type,target_id,payload) VALUES($1,$2,$3,'BOOKING',$4,$5) ON CONFLICT(user_id,dedupe_key) DO NOTHING", [u, `booking-transfer:${randomUUID()}`, event, b.id, payload]);
  }

  /** The customer says the transfer was made. Only a claim: nothing counts as paid until the venue records it. Repeating it changes nothing. */
  async reportTransfer(identity: Identity, id: string, requestId: string) {
    return this.act(identity, id, async (c, b, who) => {
      if (!who.customer) throw denied();
      if (!b.transfer_reported_at) {
        if (!QR_STATUSES.includes(b.status)) throw conflict('BOOKING_STATE_INVALID', `Transfers are reported on confirmed bookings (now ${b.status})`);
        const net = Number((await c.query("SELECT COALESCE(sum(CASE WHEN kind='REFUND' THEN -amount ELSE amount END),0) AS n FROM manual_payment_records WHERE booking_id=$1", [id])).rows[0].n);
        const qr = vietQrOf(b, amountDue(b) - net);
        if (!qr) throw conflict('VIETQR_UNAVAILABLE', 'Nothing to transfer, or the venue has no bank account');
        await c.query('UPDATE bookings SET transfer_reported_at=clock_timestamp(),transfer_reported_amount=$2 WHERE id=$1', [id, qr.amount]);
        await this.permissions.audit(c, identity.userId, 'BOOKING_TRANSFER_REPORTED', 'booking', id, null, { amount: qr.amount }, 'Customer reported a transfer', requestId);
        await this.notifyTransfer(c, b, 'BOOKING_TRANSFER_REPORTED', await this.venueUsers(c, b.venue_id), identity.userId, { amount: qr.amount });
      }
      return this.support.present(c, (await this.support.load(c, id))!, 'CUSTOMER', null, true);
    });
  }

  /** The venue looked and the money is not there: clear the claim and tell the customer why, so they can check and report again. */
  async declineTransfer(identity: Identity, id: string, input: unknown, requestId: string) {
    const reason = string(object(input, ['reason']).reason, 'reason', 3, 300).trim();
    return this.act(identity, id, async (c, b, who) => {
      if (!who.access) throw denied();
      if (!b.transfer_reported_at) throw conflict('TRANSFER_NOT_REPORTED', 'No reported transfer is waiting');
      await c.query('UPDATE bookings SET transfer_reported_at=NULL,transfer_reported_amount=NULL WHERE id=$1', [id]);
      await this.permissions.audit(c, identity.userId, 'BOOKING_TRANSFER_DECLINED', 'booking', id, { amount: Number(b.transfer_reported_amount) }, null, reason, requestId);
      await this.notifyTransfer(c, b, 'BOOKING_TRANSFER_DECLINED', [b.customer_id], identity.userId, { reason });
      return this.support.present(c, (await this.support.load(c, id))!, 'VENUE', who.access, true);
    });
  }
}
