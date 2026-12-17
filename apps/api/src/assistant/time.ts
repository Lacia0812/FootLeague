/** Season-timezone helpers: every relative day ("hôm nay", "tối mai") is resolved against the season's IANA zone. */

function parts(date: Date, timeZone: string) {
  const f = new Intl.DateTimeFormat('en-GB', { timeZone, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23' });
  const p = Object.fromEntries(f.formatToParts(date).filter(x => x.type !== 'literal').map(x => [x.type, Number(x.value)]));
  return p as { year: number; month: number; day: number; hour: number; minute: number; second: number };
}

export function safeZone(zone: unknown): string {
  try { if (typeof zone === 'string' && zone) { new Intl.DateTimeFormat('en-GB', { timeZone: zone }); return zone; } } catch { /* fall through */ }
  return 'Asia/Ho_Chi_Minh';
}

/** Offset (ms) of the zone at the given instant. */
function offset(date: Date, timeZone: string): number {
  const p = parts(date, timeZone);
  return Date.UTC(p.year, p.month - 1, p.day, p.hour, p.minute, p.second) - Math.floor(date.getTime() / 1000) * 1000;
}

/** The instant of local wall-clock time y-m-d h:00 in the zone. */
export function zonedInstant(y: number, m: number, d: number, h: number, timeZone: string): Date {
  const guess = Date.UTC(y, m - 1, d, h);
  const first = guess - offset(new Date(guess), timeZone);
  return new Date(guess - offset(new Date(first), timeZone));
}

/** Local calendar date (YYYY-MM-DD) of an instant in the zone. */
export function localDate(date: Date, timeZone: string): string {
  const p = parts(date, timeZone);
  return `${p.year}-${String(p.month).padStart(2, '0')}-${String(p.day).padStart(2, '0')}`;
}

/** "20:00 thứ Bảy 22/08/2026" in the season zone. */
export function localLabel(value: string | Date | null | undefined, timeZone: string): string | null {
  if (!value) return null;
  const date = value instanceof Date ? value : new Date(value);
  if (Number.isNaN(date.getTime())) return null;
  const p = parts(date, timeZone);
  const weekday = ['Chủ nhật', 'thứ Hai', 'thứ Ba', 'thứ Tư', 'thứ Năm', 'thứ Sáu', 'thứ Bảy'][new Date(Date.UTC(p.year, p.month - 1, p.day)).getUTCDay()];
  return `${String(p.hour).padStart(2, '0')}:${String(p.minute).padStart(2, '0')} ${weekday} ${String(p.day).padStart(2, '0')}/${String(p.month).padStart(2, '0')}/${p.year}`;
}

/** [from, to) instants for a local date range "YYYY-MM-DD".."YYYY-MM-DD" (inclusive days), optionally evening only. */
export function dayRange(from: string, to: string, timeZone: string, eveningOnly = false): { start: Date; end: Date } {
  const [y1, m1, d1] = from.split('-').map(Number); const [y2, m2, d2] = to.split('-').map(Number);
  const start = zonedInstant(y1, m1, d1, eveningOnly ? 17 : 0, timeZone);
  const next = new Date(Date.UTC(y2, m2 - 1, d2 + 1));
  const end = zonedInstant(next.getUTCFullYear(), next.getUTCMonth() + 1, next.getUTCDate(), 0, timeZone);
  return { start, end };
}

/** Adds days to a local date string. */
export function addDays(date: string, days: number): string {
  const [y, m, d] = date.split('-').map(Number); const t = new Date(Date.UTC(y, m - 1, d + days));
  return t.toISOString().slice(0, 10);
}

export const isoDate = /^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$/;
