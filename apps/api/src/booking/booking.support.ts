import { bankName, transferContent, vietQrPayload } from './vietqr';
import { Injectable } from '@nestjs/common';
import { randomInt } from 'node:crypto';
import { PoolClient } from 'pg';
import { AuthStore } from '../auth/store';
import { Identity } from '../auth/sessions';
import { AuthError, string as plainString, uuid } from '../auth/input';
import { CancellationPolicy, PriceRule, cancellationCharge, localParts, pickRule, zonedMs } from './pricing';

export type Row = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any -- pg rows are untyped
export type Q = { query: PoolClient['query'] };
export const HOLD_MINUTES = 10;
export const MAX_ADVANCE_DAYS = 180;
export const MAX_DURATION_MINUTES = 240;
export const MAX_ACTIVE_HOLDS = 5;
export const DEMO_LABEL = 'DỮ LIỆU DEMO: trả tại quầy hoặc VietQR, sân tự kiểm tra và ghi nhận; không có cổng thanh toán tự đối soát';

export const invalid = (field: string, message: string, code = 'INVALID_INPUT') => new AuthError(code, 'Check the highlighted fields', 422, { [field]: [message] });
export const conflict = (code: string, message: string, extra: Record<string, unknown> = {}) => new AuthError(code, message, 409, {}, extra);
export const notFound = () => new AuthError('NOT_FOUND', 'Resource not found', 404);
export const denied = () => new AuthError('FORBIDDEN', 'Permission denied', 403);
export const ms = (d: Date | string) => new Date(d).getTime();

/** Like input.string, but also refuses control characters (PostgreSQL text cannot hold NUL and a 22021 would surface as a 500). Tab/LF/CR stay legal for multi-line notes. */
export function string(value: unknown, field: string, min: number, max: number): string {
  const text = plainString(value, field, min, max);
  // eslint-disable-next-line no-control-regex -- detecting control characters on purpose
  if (/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/.test(text)) throw invalid(field, 'Control characters are not allowed');
  return text;
}
export function instant(value: unknown, field: string): number {
  const text = string(value, field, 10, 40); const t = Date.parse(text);
  if (!Number.isFinite(t) || !/(Z|[+-]\d{2}:?\d{2})$/.test(text)) throw invalid(field, 'ISO-8601 time with offset required');
  return t;
}
export function int(value: unknown, field: string, min: number, max: number): number {
  if (typeof value !== 'number' || !Number.isSafeInteger(value) || value < min || value > max) throw invalid(field, `Integer ${min}–${max} required`);
  return value;
}
export function ymd(value: unknown, field: string): string {
  const text = string(value, field, 10, 10);
  const parsed = Date.parse(text + 'T00:00:00Z');
  if (!/^\d{4}-\d{2}-\d{2}$/.test(text) || !Number.isFinite(parsed) || new Date(parsed).toISOString().slice(0, 10) !== text) throw invalid(field, 'Date yyyy-mm-dd required');
  return text;
}
export function phone(value: unknown): string {
  const text = string(value, 'contactPhone', 8, 20).trim();
  if (!/^[0-9+() .-]{8,20}$/.test(text) || text.replace(/\D/g, '').length < 8) throw invalid('contactPhone', 'Phone number required');
  return text;
}
export const maskPhone = (p: string) => p.length <= 3 ? '***' : '*'.repeat(p.length - 3) + p.slice(-3);

const CODE_ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'; // no 0/O/1/I/L
/** Unguessable (31^8 ≈ 8.5e11, CSPRNG) yet readable: FL-XXXX-XXXX. Uniqueness is enforced by a UNIQUE index, never assumed. */
export function bookingCode(): string {
  const pick = () => Array.from({ length: 4 }, () => CODE_ALPHABET[randomInt(CODE_ALPHABET.length)]).join('');
  return `FL-${pick()}-${pick()}`;
}

/** P22.12: opening hours of each ISO weekday (index 0 = Monday); null = closed that day. */
export type DayHours = { openMinute: number; closeMinute: number } | null;
export function weekHours(venue: Row): DayHours[] {
  const w = venue.weekly_hours as DayHours[] | null;
  return Array.from({ length: 7 }, (_, i) => w ? (w[i] ?? null) : { openMinute: venue.open_minute as number, closeMinute: venue.close_minute as number });
}
export const isoDowOf = (ymd: string) => { const d = new Date(ymd + 'T00:00:00Z').getUTCDay(); return d === 0 ? 7 : d; };
export const hoursOn = (venue: Row, ymd: string): DayHours => weekHours(venue)[isoDowOf(ymd) - 1];
/** Validates 7 entries of {openMinute, closeMinute} | null against the slot length; at least one open day. */
export function parseWeeklyHours(value: unknown, slot: number): DayHours[] {
  if (!Array.isArray(value) || value.length !== 7) throw invalid('weeklyHours', '7 entries (Monday..Sunday), each {openMinute, closeMinute} or null');
  const out = value.map((d: unknown, i) => {
    if (d === null) return null;
    const o = d as Row;
    if (!o || typeof o !== 'object' || Array.isArray(o) || Object.keys(o).some(k => !['openMinute', 'closeMinute'].includes(k))) throw invalid('weeklyHours', `Day ${i + 1}: {openMinute, closeMinute} or null`);
    const open = int(o.openMinute, 'weeklyHours', 0, 1439); const close = int(o.closeMinute, 'weeklyHours', 1, 1440);
    if (open >= close) throw invalid('weeklyHours', `Day ${i + 1}: closing must be after opening`);
    if ((close - open) % slot !== 0) throw invalid('weeklyHours', `Day ${i + 1}: opening hours must be a whole number of ${slot}-minute slots`);
    return { openMinute: open, closeMinute: close };
  });
  if (out.every(d => d === null)) throw invalid('weeklyHours', 'At least one open day');
  return out;
}

export function parsePolicy(value: unknown): CancellationPolicy {
  const o = value as Row;
  if (!o || typeof o !== 'object' || Array.isArray(o) || Object.keys(o).some(k => !['tiers', 'rescheduleMinHoursBefore', 'maxReschedules'].includes(k))) throw invalid('cancellationPolicy', 'tiers, rescheduleMinHoursBefore, maxReschedules required');
  if (!Array.isArray(o.tiers) || o.tiers.length < 1 || o.tiers.length > 6) throw invalid('cancellationPolicy', '1–6 tiers required');
  const tiers = o.tiers.map((t: Row) => {
    if (!t || typeof t !== 'object' || Object.keys(t).some(k => !['minHoursBefore', 'chargePercent'].includes(k))) throw invalid('cancellationPolicy', 'tier needs minHoursBefore and chargePercent');
    return { minHoursBefore: int(t.minHoursBefore, 'cancellationPolicy', 0, 720), chargePercent: int(t.chargePercent, 'cancellationPolicy', 0, 100) };
  }).sort((a: { minHoursBefore: number }, b: { minHoursBefore: number }) => b.minHoursBefore - a.minHoursBefore);
  if (new Set(tiers.map((t: { minHoursBefore: number }) => t.minHoursBefore)).size !== tiers.length) throw invalid('cancellationPolicy', 'Tier thresholds must be distinct');
  if (tiers[tiers.length - 1].minHoursBefore !== 0) throw invalid('cancellationPolicy', 'A tier with minHoursBefore 0 is required');
  for (let i = 1; i < tiers.length; i++) if (tiers[i].chargePercent < tiers[i - 1].chargePercent) throw invalid('cancellationPolicy', 'Charge must not decrease as the start time approaches');
  return { tiers, rescheduleMinHoursBefore: int(o.rescheduleMinHoursBefore, 'cancellationPolicy', 0, 720), maxReschedules: int(o.maxReschedules, 'cancellationPolicy', 0, 5) };
}

export type Access = { owner: boolean; venueRole: boolean };

/** Shared building blocks: venue-scoped access, price rules, slot availability computed from the live ledger (never cached) and booking presentation. */
/** What the booking owes: a cancelled one only its charge; never-confirmed ones nothing. */
export const amountDue = (b: Row) => b.status === 'CANCELLED' ? Number(b.cancellation_charge ?? 0) : ['EXPIRED', 'REJECTED'].includes(b.status) ? 0 : Number(b.total_amount);
const paymentSummary = (b: Row, paid: number) => ({ netPaid: paid, outstanding: Math.max(0, amountDue(b) - paid), refundDue: Math.max(0, paid - amountDue(b)), label: DEMO_LABEL });
/** P23.05: transfer details for what is still owed, once the venue has accepted the booking. Null = pay at the counter only. */
export const QR_STATUSES = ['CONFIRMED', 'COMPLETED', 'NO_SHOW'];
export function vietQrOf(b: Row, outstanding: number) {
  if (!b.bank_bin || !QR_STATUSES.includes(b.status) || outstanding <= 0) return null;
  const content = transferContent(b.code);
  return { bankName: bankName(b.bank_bin), accountNumber: b.bank_account_number, accountName: b.bank_account_name, amount: outstanding, content,
    payload: vietQrPayload({ bin: b.bank_bin, accountNumber: b.bank_account_number, amount: outstanding, content }) };
}

@Injectable()
export class BookingSupport {
  constructor(readonly store: AuthStore) {}

  /** Venues the caller may operate. owner = VENUE_OWNER or ORGANIZER of the owning organization; venueRole = holds a venue-scoped role (full contact details). */
  async managed(identity: Identity, venueId: string | null, db: Q = this.store.pool): Promise<Map<string, Access>> {
    const rows = (await db.query(`SELECT v.id,bool_or(r.role IN ('VENUE_OWNER','ORGANIZER')) AS owner,bool_or(r.role IN ('VENUE_OWNER','VENUE_STAFF')) AS venue_role
      FROM venues v JOIN role_bindings r ON ((r.scope_type='VENUE' AND r.venue_id=v.id) OR (r.scope_type='ORGANIZATION' AND r.role='ORGANIZER' AND r.organization_id=v.organization_id))
      JOIN users u ON u.id=r.user_id AND u.status='ACTIVE' JOIN auth_sessions a ON a.user_id=u.id AND a.id=$2 AND a.revoked_at IS NULL AND a.expires_at>now()
      WHERE r.user_id=$1 AND r.revoked_at IS NULL AND ($3::uuid IS NULL OR v.id=$3) GROUP BY v.id`, [identity.userId, identity.sessionId, venueId])).rows;
    return new Map(rows.map(r => [r.id, { owner: r.owner, venueRole: r.venue_role }]));
  }
  async require(identity: Identity, venueId: string, owner = false, db: Q = this.store.pool): Promise<Access> {
    uuid(venueId);
    const a = (await this.managed(identity, venueId, db)).get(venueId);
    if (!a || (owner && !a.owner)) throw denied();
    return a;
  }

  async rules(venueId: string, db: Q = this.store.pool): Promise<PriceRule[]> {
    return (await db.query('SELECT id,name,pitch_id,days_of_week,start_minute,end_minute,min_duration_minutes,price_per_hour,priority FROM price_rules WHERE venue_id=$1 AND active', [venueId])).rows
      .map(r => ({ id: r.id, name: r.name, pitchId: r.pitch_id, days: r.days_of_week.map(Number), startMinute: r.start_minute, endMinute: r.end_minute, minDurationMinutes: r.min_duration_minutes, pricePerHour: Number(r.price_per_hour), priority: r.priority }));
  }

  /** Reservations that occupy a pitch in a window: confirmed bookings, UNEXPIRED holds, maintenance blocks and published matches. Stale holds are ignored without needing a sweep. */
  async occupancy(pitchIds: string[], fromMs: number, toMs: number, db: Q = this.store.pool) {
    return (await db.query(`SELECT res.pitch_id,r.starts_at,r.ends_at,
      CASE WHEN r.booking_id IS NOT NULL THEN (CASE WHEN b.status IN ('HELD','REQUESTED') THEN 'HELD' ELSE 'BOOKED' END) WHEN r.block_id IS NOT NULL THEN 'MAINTENANCE' ELSE 'MATCH' END AS kind
      FROM resource_reservations r JOIN resources res ON res.id=r.resource_id LEFT JOIN bookings b ON b.id=r.booking_id
      WHERE r.active AND res.pitch_id=ANY($1::uuid[]) AND r.starts_at<$3 AND r.ends_at>$2 AND (r.booking_id IS NULL OR b.status='CONFIRMED' OR (b.status IN ('HELD','REQUESTED') AND b.expires_at>clock_timestamp()))`,
      [pitchIds, new Date(fromMs).toISOString(), new Date(toMs).toISOString()])).rows.map(r => ({ pitchId: r.pitch_id as string, startMs: ms(r.starts_at), endMs: ms(r.ends_at), kind: r.kind as 'HELD' | 'BOOKED' | 'MAINTENANCE' | 'MATCH' }));
  }

  /** EX-01: slot grid of one venue-local day, straight from the database on every call. */
  async daySlots(venue: Row, date: string, pitchFilter: string | null = null, db: Q = this.store.pool) {
    const pitches = (await db.query("SELECT id,name FROM pitches WHERE venue_id=$1 AND status='ACTIVE' AND ($2::uuid IS NULL OR id=$2) ORDER BY name", [venue.id, pitchFilter])).rows;
    const rules = await this.rules(venue.id, db); const tz = venue.timezone as string; const step = venue.slot_minutes * 60_000;
    const hours = hoursOn(venue, date); // P22.12: per-weekday hours; a closed day has no slots
    const dayStart = zonedMs(date, hours?.openMinute ?? 0, tz); const dayEnd = hours ? zonedMs(date, hours.closeMinute, tz) : dayStart; const now = Date.now();
    const occ = pitches.length ? await this.occupancy(pitches.map(p => p.id), dayStart, dayEnd, db) : [];
    return {
      date, venueId: venue.id as string, slotMinutes: venue.slot_minutes as number, timezone: tz, open: hours !== null, openMinute: hours?.openMinute ?? null, closeMinute: hours?.closeMinute ?? null,
      pitches: pitches.map(p => {
        const slots = [];
        for (let t = dayStart; t + step <= dayEnd; t += step) {
          const hit = occ.find(o => o.pitchId === p.id && o.startMs < t + step && o.endMs > t);
          const lp = localParts(t, tz); const rule = pickRule(rules, p.id, lp.dow, lp.minute, venue.slot_minutes);
          const status = t <= now ? 'PAST' : hit ? hit.kind : rule ? 'AVAILABLE' : 'UNPRICED';
          slots.push({ startsAt: new Date(t).toISOString(), endsAt: new Date(t + step).toISOString(), status, ...(status === 'AVAILABLE' && rule ? { pricePerHour: rule.pricePerHour, price: Math.round(rule.pricePerHour * venue.slot_minutes / 60) } : {}) });
        }
        return { id: p.id as string, name: p.name as string, slots };
      }),
    };
  }

  /** Validates a requested interval against venue hours/grid/horizon. Same rules for new holds and reschedules. */
  checkWindow(venue: Row, startMs: number, endMs: number, nowMs: number): void {
    if (startMs % 60_000 !== 0 || endMs % 60_000 !== 0) throw invalid('startsAt', 'Times must fall on a whole minute', 'INVALID_BOOKING_TIME'); // seconds would shift the reservation into the neighbouring slot
    if (startMs >= endMs) throw invalid('endsAt', 'End must be after start', 'INVALID_BOOKING_TIME');
    if (startMs <= nowMs) throw invalid('startsAt', 'Start must be in the future', 'INVALID_BOOKING_TIME');
    if (startMs > nowMs + MAX_ADVANCE_DAYS * 86_400_000) throw invalid('startsAt', `Bookings open at most ${MAX_ADVANCE_DAYS} days ahead`, 'INVALID_BOOKING_TIME');
    const minutes = (endMs - startMs) / 60_000; const slot = venue.slot_minutes as number;
    if (!Number.isInteger(minutes) || minutes % slot !== 0) throw invalid('endsAt', `Duration must be a multiple of ${slot} minutes`, 'INVALID_BOOKING_TIME');
    if (minutes > Math.max(MAX_DURATION_MINUTES, slot)) throw invalid('endsAt', `At most ${MAX_DURATION_MINUTES} minutes per booking`, 'INVALID_BOOKING_TIME');
    const tz = venue.timezone as string; const a = localParts(startMs, tz); const b = localParts(endMs - 60_000, tz);
    if (a.ymd !== b.ymd) throw invalid('endsAt', 'A booking must end on the day it starts', 'INVALID_BOOKING_TIME');
    const hours = hoursOn(venue, a.ymd);
    if (!hours) throw invalid('startsAt', 'The venue is closed that day', 'OUTSIDE_OPENING_HOURS');
    if (a.minute < hours.openMinute || b.minute + 1 > hours.closeMinute) throw invalid('startsAt', 'Outside opening hours', 'OUTSIDE_OPENING_HOURS');
    if ((a.minute - hours.openMinute) % slot !== 0) throw invalid('startsAt', `Start must align to the ${slot}-minute grid`, 'INVALID_BOOKING_TIME');
  }

  async conflictKind(pitchId: string, startMs: number, endMs: number): Promise<string> {
    const hit = (await this.occupancy([pitchId], startMs, endMs))[0];
    return hit ? hit.kind : 'BOOKED';
  }

  /** Booking row + venue/pitch context. `stale` is evaluated by the database clock. */
  async load(c: Q, id: string, lock = false): Promise<Row | null> {
    return (await c.query(`SELECT b.*,(b.status IN ('HELD','REQUESTED') AND b.expires_at<=clock_timestamp()) AS stale,v.name AS venue_name,v.timezone,v.organization_id,v.bank_bin,v.bank_account_number,v.bank_account_name,p.name AS pitch_name
      FROM bookings b JOIN venues v ON v.id=b.venue_id JOIN pitches p ON p.id=b.pitch_id WHERE b.id=$1${lock ? ' FOR UPDATE OF b' : ''}`, [id])).rows[0] ?? null;
  }

  async present(c: Q, b: Row, viewer: 'CUSTOMER' | 'VENUE', access: Access | null, detail: boolean) {
    const lines = (await c.query('SELECT id,starts_at,ends_at,rule_name,unit_price_per_hour,amount FROM booking_lines WHERE booking_id=$1 AND active ORDER BY starts_at', [b.id])).rows
      .map(l => ({ id: l.id, startsAt: l.starts_at, endsAt: l.ends_at, ruleName: l.rule_name, unitPricePerHour: Number(l.unit_price_per_hour), amount: Number(l.amount) }));
    const status = (b.status === 'HELD' || b.status === 'REQUESTED') && b.stale ? 'EXPIRED' : b.status;
    const full = viewer === 'CUSTOMER' || access?.venueRole === true || access?.owner === true; // P22.11: the organizer owning the venue is its owner (one actor)
    const out: Row = {
      id: b.id, code: b.code, status, viewerRole: viewer, venueId: b.venue_id, venueName: b.venue_name, pitchId: b.pitch_id, pitchName: b.pitch_name, startsAt: b.starts_at, endsAt: b.ends_at,
      expiresAt: b.status === 'HELD' || b.status === 'REQUESTED' ? b.expires_at : null, submittedAt: b.submitted_at ?? null, totalAmount: Number(b.total_amount), currency: b.currency, lines, rescheduleCount: b.reschedule_count,
      cancellationCharge: b.cancellation_charge === null ? null : Number(b.cancellation_charge), closeReason: b.close_reason, version: b.version, createdAt: b.created_at,
      seriesId: b.series_id ?? null, contactName: b.contact_name, contactPhone: full ? b.contact_phone : maskPhone(b.contact_phone), contactMasked: !full, note: full ? b.note : null,
      policy: { version: b.policy_version, ...b.policy_snapshot },
      transferReport: b.transfer_reported_at ? { at: b.transfer_reported_at, amount: Number(b.transfer_reported_amount) } : null,
    };
    // P22.03: what cancelling / changing the time would cost the customer right now (same rules the cancel/reschedule calls apply).
    if (detail && viewer === 'CUSTOMER' && ['HELD', 'REQUESTED', 'CONFIRMED'].includes(status) && new Date(b.starts_at).getTime() > Date.now()) {
      const policy = b.policy_snapshot as CancellationPolicy; const start = new Date(b.starts_at).getTime();
      const charge = status === 'CONFIRMED' ? cancellationCharge(policy, Number(b.total_amount), start, Date.now()) : { percent: 0, amount: 0 };
      const hoursLeft = (start - Date.now()) / 3_600_000;
      const blocked = status !== 'CONFIRMED' ? null : hoursLeft < policy.rescheduleMinHoursBefore ? 'RESCHEDULE_TOO_LATE' : b.reschedule_count >= policy.maxReschedules ? 'RESCHEDULE_LIMIT' : null;
      out.cancelQuote = { chargePercent: charge.percent, chargeAmount: charge.amount };
      out.rescheduleQuote = { allowed: blocked === null, reason: blocked, remaining: status === 'CONFIRMED' ? Math.max(0, policy.maxReschedules - b.reschedule_count) : null, minHoursBefore: policy.rescheduleMinHoursBefore };
    }
    if (!detail && viewer === 'VENUE') { // P22.04: the collection tab needs what is still to be collected at the venue
      const paid = Number((await c.query("SELECT COALESCE(sum(CASE WHEN kind='REFUND' THEN -amount ELSE amount END),0) AS n FROM manual_payment_records WHERE booking_id=$1", [b.id])).rows[0].n);
      out.paymentSummary = paymentSummary(b, paid);
    }
    if (detail) {
      out.history = (await c.query('SELECT from_status,to_status,actor_role,reason,metadata,created_at FROM booking_status_history WHERE booking_id=$1 ORDER BY created_at,id', [b.id])).rows
        .map(h => ({ from: h.from_status, to: h.to_status, actorRole: h.actor_role, reason: h.reason, metadata: h.metadata, at: h.created_at }));
      const pay = (await c.query('SELECT id,kind,amount,method,note,is_demo,created_at FROM manual_payment_records WHERE booking_id=$1 ORDER BY created_at,id', [b.id])).rows;
      const paid = pay.reduce((s, p) => s + (p.kind === 'REFUND' ? -Number(p.amount) : Number(p.amount)), 0);
      out.payments = pay.map(p => ({ id: p.id, kind: p.kind, amount: Number(p.amount), method: p.method, note: p.note, demo: p.is_demo, at: p.created_at }));
      out.paymentSummary = paymentSummary(b, paid);
      out.acceptsVietQr = !!b.bank_bin; out.vietQr = vietQrOf(b, out.paymentSummary.outstanding);
    }
    return out;
  }
}
