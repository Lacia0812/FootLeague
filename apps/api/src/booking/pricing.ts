/** EX-02: server-side price computation and venue-local time helpers. Pure functions: no I/O, no client-supplied money. */
export type PriceRule = { id: string; name: string; pitchId: string | null; days: number[]; startMinute: number; endMinute: number; minDurationMinutes: number; pricePerHour: number; priority: number };
export type PriceLine = { startMs: number; endMs: number; ruleId: string; ruleName: string; unitPricePerHour: number; amount: number };
export class NoPriceError extends Error { constructor(readonly atMs: number) { super('NO_PRICE_RULE'); } }

const formatters = new Map<string, Intl.DateTimeFormat>();
function formatter(tz: string): Intl.DateTimeFormat {
  let f = formatters.get(tz);
  if (!f) { f = new Intl.DateTimeFormat('en-GB', { timeZone: tz, hourCycle: 'h23', weekday: 'short', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit' }); formatters.set(tz, f); }
  return f;
}
const WEEKDAY: Record<string, number> = { Mon: 1, Tue: 2, Wed: 3, Thu: 4, Fri: 5, Sat: 6, Sun: 7 };

/** Venue-local calendar parts of an instant: ISO weekday (1=Mon..7=Sun), minute of day and yyyy-mm-dd. */
export function localParts(ms: number, tz: string): { dow: number; minute: number; ymd: string } {
  const p: Record<string, string> = {};
  for (const x of formatter(tz).formatToParts(new Date(ms))) p[x.type] = x.value;
  return { dow: WEEKDAY[p.weekday], minute: Number(p.hour) * 60 + Number(p.minute), ymd: `${p.year}-${p.month}-${p.day}` };
}

/** Instant of `minute` minutes after local midnight of `ymd` in `tz` (converges in two passes, correct for fixed-offset and DST zones away from the gap). */
export function zonedMs(ymd: string, minute: number, tz: string): number {
  const [y, m, d] = ymd.split('-').map(Number);
  const naive = Date.UTC(y, m - 1, d, 0, minute);
  let guess = naive;
  for (let i = 0; i < 2; i++) {
    const lp = localParts(guess, tz); const [ly, lm, ld] = lp.ymd.split('-').map(Number);
    const shown = Date.UTC(ly, lm - 1, ld, 0, lp.minute);
    guess += naive - shown;
  }
  return guess;
}

/** Best rule for one slot: highest priority, then a pitch-specific rule over a venue-wide one, then a stable tie-break by id. */
export function pickRule(rules: PriceRule[], pitchId: string, dow: number, minute: number, durationMinutes: number): PriceRule | null {
  const rank = (r: PriceRule) => r.priority * 2 + (r.pitchId !== null ? 1 : 0);
  let best: PriceRule | null = null;
  for (const r of rules) {
    if (r.pitchId !== null && r.pitchId !== pitchId) continue;
    if (!r.days.includes(dow) || minute < r.startMinute || minute >= r.endMinute || durationMinutes < r.minDurationMinutes) continue;
    if (!best || rank(r) > rank(best) || (rank(r) === rank(best) && r.id < best.id)) best = r;
  }
  return best;
}

/** Prices [startMs,endMs) in steps of `stepMinutes`; consecutive steps with the same rule merge into one snapshot line. Throws NoPriceError for any unpriced step. */
export function quote(rules: PriceRule[], pitchId: string, tz: string, startMs: number, endMs: number, stepMinutes: number): { lines: PriceLine[]; total: number } {
  const step = stepMinutes * 60_000; const totalMinutes = Math.round((endMs - startMs) / 60_000);
  const lines: PriceLine[] = []; let total = 0;
  for (let t = startMs; t < endMs; t += step) {
    const lp = localParts(t, tz); const rule = pickRule(rules, pitchId, lp.dow, lp.minute, totalMinutes);
    if (!rule) throw new NoPriceError(t);
    const to = Math.min(t + step, endMs); const amount = Math.round(rule.pricePerHour * ((to - t) / 60_000) / 60);
    const last = lines[lines.length - 1];
    if (last && last.ruleId === rule.id && last.endMs === t) { last.endMs = to; last.amount += amount; } else lines.push({ startMs: t, endMs: to, ruleId: rule.id, ruleName: rule.name, unitPricePerHour: rule.pricePerHour, amount });
    total += amount;
  }
  return { lines, total };
}

export type PolicyTier = { minHoursBefore: number; chargePercent: number };
export type CancellationPolicy = { tiers: PolicyTier[]; rescheduleMinHoursBefore: number; maxReschedules: number };

/** Charge for a customer-initiated cancellation: the first tier (largest threshold first) whose lead time is still met. */
export function cancellationCharge(policy: CancellationPolicy, total: number, startMs: number, nowMs: number): { percent: number; amount: number } {
  const hours = (startMs - nowMs) / 3_600_000;
  const tiers = [...policy.tiers].sort((a, b) => b.minHoursBefore - a.minHoursBefore);
  const tier = tiers.find(t => hours >= t.minHoursBefore) ?? tiers[tiers.length - 1];
  return { percent: tier.chargePercent, amount: Math.round(total * tier.chargePercent / 100) };
}
