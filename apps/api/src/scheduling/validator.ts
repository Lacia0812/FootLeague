/**
 * Independent schedule validator and heuristic baseline (SRS §6.6 H1–H6).
 * Pure: no database, clock or framework. Times are epoch milliseconds, ids are plain strings.
 * The API calls it on every write, so a UI that skipped the check still cannot persist a violating schedule.
 */
const MINUTE = 60_000;

export interface SchedulingConfig { restMinutes: number; bufferMinutes: number; durationMinutes: number }
export interface MatchInfo {
  id: string; round: number; status: string; label?: string;
  /** Every team that may play (global team ids). Unknown slots expand to all teams that can reach them (H4). */
  candidates: string[];
  /** Matches that must finish (plus rest) before this one starts: knockout sources, or all matches of a group for GROUP_RANK sources. */
  after: string[];
}
export interface Assignment { matchId: string; startsAt: number; endsAt: number; pitchId: string; refereeTeamId: string }
export interface Block { kind: 'PITCH' | 'TEAM' | 'REFEREE'; id: string; startsAt: number; endsAt: number; hardness: 'HARD' | 'SOFT'; reason: string }
export interface RefereeMember { refereeId: string; startsAt: number; endsAt: number | null }
export interface ScheduleContext {
  config: SchedulingConfig;
  window: { start: number; end: number };
  matches: Map<string, MatchInfo>;
  pitches: Map<string, { active: boolean }>;
  refereeTeams: Map<string, RefereeMember[]>;
  /** referee id -> team ids they are affiliated with (conflict of interest). */
  affiliations: Map<string, Set<string>>;
  blocks: Block[];
  /** Assignments of matches already started/played: they may not move (H5). */
  locked: Map<string, Assignment>;
  /** P21.S1 per-season calendar set by the organizer; absent = any day, any time inside the auto/optimise day window. */
  calendar?: ScheduleCalendar;
}
/** weekdays: 0=Sunday … 6=Saturday (local); slots: allowed local start minutes; maxPerDay: matches per local day for the whole season. */
export interface ScheduleCalendar { weekdays: number[]; slots: number[]; maxPerDay: number | null; weeklyRounds: boolean; tzOffsetMinutes: number }
const DAY = 1440 * MINUTE;
export const localDay = (cal: ScheduleCalendar, at: number) => Math.floor((at + cal.tzOffsetMinutes * MINUTE) / DAY);
/** ISO week number (Monday start) counted from the epoch; 1970-01-01 was a Thursday. */
export const localWeek = (cal: ScheduleCalendar, at: number) => Math.floor((localDay(cal, at) + 3) / 7);
export type ViolationCode =
  | 'INVALID_INTERVAL' | 'OUT_OF_WINDOW' | 'UNKNOWN_MATCH' | 'PITCH_UNAVAILABLE' | 'PITCH_OVERLAP' | 'TEAM_OVERLAP' | 'TEAM_REST'
  | 'REFEREE_OVERLAP' | 'REFEREE_TEAM_EMPTY' | 'REFEREE_CONFLICT' | 'RESOURCE_BLOCKED' | 'DEPENDENCY_ORDER' | 'LOCKED_MATCH' | 'MISSING_ASSIGNMENT' | 'DUPLICATE_ASSIGNMENT'
  | 'OFF_DAY' | 'OFF_SLOT' | 'DAY_CAPACITY' | 'ROUND_WEEK';
export interface Violation { code: ViolationCode; matchId: string; otherMatchId?: string; severity: 'ERROR' | 'WARNING'; message: string }

const overlap = (aS: number, aE: number, bS: number, bE: number) => aS < bE && bS < aE;
/** True when the two intervals are closer than `gap` (one-sided: the later must start `gap` after the earlier ends). */
const tooClose = (a: Assignment, b: Assignment, gap: number) => overlap(a.startsAt, a.endsAt + gap, b.startsAt, b.endsAt) || overlap(b.startsAt, b.endsAt + gap, a.startsAt, a.endsAt);
const activeMembers = (ctx: ScheduleContext, teamId: string, at: number, end: number) =>
  (ctx.refereeTeams.get(teamId) ?? []).filter(m => m.startsAt <= at && (m.endsAt === null || m.endsAt >= end)).map(m => m.refereeId);

function checkOne(ctx: ScheduleContext, a: Assignment, out: Violation[]) {
  const match = ctx.matches.get(a.matchId); const v = (code: ViolationCode, message: string, other?: string, severity: Violation['severity'] = 'ERROR') => out.push({ code, matchId: a.matchId, otherMatchId: other, severity, message });
  if (!match) return v('UNKNOWN_MATCH', 'Match does not belong to this season');
  if (!Number.isFinite(a.startsAt) || !Number.isFinite(a.endsAt) || a.startsAt >= a.endsAt) return v('INVALID_INTERVAL', 'Start must be before end');
  if (a.startsAt < ctx.window.start || a.endsAt > ctx.window.end) v('OUT_OF_WINDOW', 'Outside the season dates');
  const pitch = ctx.pitches.get(a.pitchId);
  if (!pitch || !pitch.active) v('PITCH_UNAVAILABLE', 'Pitch is unknown or inactive');
  const members = activeMembers(ctx, a.refereeTeamId, a.startsAt, a.endsAt);
  if (!members.length) v('REFEREE_TEAM_EMPTY', 'Referee crew has no active member for this time');
  for (const r of members) {
    const teams = ctx.affiliations.get(r);
    if (teams && match.candidates.some(t => teams.has(t))) v('REFEREE_CONFLICT', 'A crew member belongs to a team that may play this match');
  }
  for (const b of ctx.blocks) {
    if (!overlap(a.startsAt, a.endsAt, b.startsAt, b.endsAt)) continue;
    const hit = (b.kind === 'PITCH' && b.id === a.pitchId) || (b.kind === 'TEAM' && match.candidates.includes(b.id)) || (b.kind === 'REFEREE' && members.includes(b.id));
    if (hit) v('RESOURCE_BLOCKED', `${b.kind.toLowerCase()} unavailable: ${b.reason}`, undefined, b.hardness === 'HARD' ? 'ERROR' : 'WARNING');
  }
  const cal = ctx.calendar;
  if (cal && !ctx.locked.has(a.matchId)) {
    const local = a.startsAt + cal.tzOffsetMinutes * MINUTE;
    if (!cal.weekdays.includes(new Date(local).getUTCDay())) v('OFF_DAY', 'Not a match day of this season');
    if (cal.slots.length && !cal.slots.includes(Math.round((((local % DAY) + DAY) % DAY) / MINUTE))) v('OFF_SLOT', 'Start time is not one of the season time slots');
  }
  const locked = ctx.locked.get(a.matchId);
  if (locked && (locked.startsAt !== a.startsAt || locked.pitchId !== a.pitchId || locked.refereeTeamId !== a.refereeTeamId)) v('LOCKED_MATCH', 'Started or played matches cannot be rescheduled');
}

function checkPair(ctx: ScheduleContext, a: Assignment, b: Assignment, out: Violation[]) {
  const ma = ctx.matches.get(a.matchId); const mb = ctx.matches.get(b.matchId); if (!ma || !mb) return;
  const v = (code: ViolationCode, message: string) => out.push({ code, matchId: a.matchId, otherMatchId: b.matchId, severity: 'ERROR', message });
  const buffer = ctx.config.bufferMinutes * MINUTE; const rest = ctx.config.restMinutes * MINUTE;
  if (a.pitchId === b.pitchId && tooClose(a, b, buffer)) v('PITCH_OVERLAP', 'Same pitch is occupied (including turnaround buffer)');
  const shared = ma.candidates.filter(t => mb.candidates.includes(t));
  if (shared.length && tooClose(a, b, rest)) {
    v(overlap(a.startsAt, a.endsAt, b.startsAt, b.endsAt) ? 'TEAM_OVERLAP' : 'TEAM_REST', overlap(a.startsAt, a.endsAt, b.startsAt, b.endsAt) ? 'A team would play two matches at once' : 'Minimum rest between matches of a team is not met');
  }
  if (overlap(a.startsAt, a.endsAt, b.startsAt, b.endsAt)) {
    const ra = new Set(activeMembers(ctx, a.refereeTeamId, a.startsAt, a.endsAt));
    if (activeMembers(ctx, b.refereeTeamId, b.startsAt, b.endsAt).some(r => ra.has(r))) v('REFEREE_OVERLAP', 'A referee is assigned to two matches at once');
  }
}

/** Season calendar checks involving other matches: matches per day and "one round per week, rounds in order". */
function checkCalendar(ctx: ScheduleContext, a: Assignment, all: Assignment[], out: Violation[]) {
  const cal = ctx.calendar; const ma = ctx.matches.get(a.matchId); if (!cal || !ma || ctx.locked.has(a.matchId)) return;
  if (cal.maxPerDay) {
    const day = localDay(cal, a.startsAt);
    const same = all.filter(b => localDay(cal, b.startsAt) === day);
    if (same.length > cal.maxPerDay) out.push({ code: 'DAY_CAPACITY', matchId: a.matchId, severity: 'ERROR', message: `More than ${cal.maxPerDay} matches on one day` });
  }
  if (cal.weeklyRounds) {
    const week = localWeek(cal, a.startsAt);
    for (const b of all) {
      const mb = ctx.matches.get(b.matchId); if (!mb || b === a) continue;
      const wb = localWeek(cal, b.startsAt);
      const bad = mb.round === ma.round ? wb !== week : mb.round < ma.round ? wb >= week : wb <= week;
      if (bad) { out.push({ code: 'ROUND_WEEK', matchId: a.matchId, otherMatchId: b.matchId, severity: 'ERROR', message: 'Each round must be played in its own week, in round order' }); break; }
    }
  }
}

function checkDependencies(ctx: ScheduleContext, a: Assignment, byMatch: Map<string, Assignment>, out: Violation[]) {
  const rest = ctx.config.restMinutes * MINUTE;
  for (const src of ctx.matches.get(a.matchId)?.after ?? []) {
    const s = byMatch.get(src);
    if (s && a.startsAt < s.endsAt + rest) out.push({ code: 'DEPENDENCY_ORDER', matchId: a.matchId, otherMatchId: src, severity: 'ERROR', message: 'Must start after its source matches finish plus the rest time' });
  }
}

/** Validates the given assignments. `only` restricts the report to pairs/checks involving one match (used for single edits). */
export function validateSchedule(ctx: ScheduleContext, assignments: Assignment[], opts: { only?: string; complete?: boolean } = {}): Violation[] {
  const out: Violation[] = []; const byMatch = new Map<string, Assignment>();
  for (const a of assignments) {
    if (byMatch.has(a.matchId)) out.push({ code: 'DUPLICATE_ASSIGNMENT', matchId: a.matchId, severity: 'ERROR', message: 'A match has exactly one assignment (H1)' });
    byMatch.set(a.matchId, a);
  }
  const scope = (a: Assignment) => !opts.only || a.matchId === opts.only;
  for (const a of assignments) if (scope(a)) checkOne(ctx, a, out);
  if (opts.only) {
    const target = byMatch.get(opts.only);
    if (target) for (const other of assignments) if (other !== target) checkPair(ctx, target, other, out);
  } else {
    for (let i = 0; i < assignments.length; i++) for (let j = i + 1; j < assignments.length; j++) checkPair(ctx, assignments[i], assignments[j], out);
  }
  for (const a of assignments) if (scope(a)) checkCalendar(ctx, a, assignments, out);
  for (const a of assignments) {
    if (opts.only && a.matchId !== opts.only && !(ctx.matches.get(a.matchId)?.after ?? []).includes(opts.only)) continue;
    checkDependencies(ctx, a, byMatch, out);
  }
  if (opts.complete) {
    for (const m of ctx.matches.values()) if (!byMatch.has(m.id) && !['POSTPONED', 'FINISHED', 'SUBMITTED', 'CONFIRMED', 'ABANDONED'].includes(m.status)) out.push({ code: 'MISSING_ASSIGNMENT', matchId: m.id, severity: 'ERROR', message: 'Match has no time, pitch and referee crew' });
  }
  return out;
}
export const hasErrors = (v: Violation[]) => v.some(x => x.severity === 'ERROR');

export interface AutoParams {
  fromMs: number; days: number; dayStartMinute: number; dayEndMinute: number; stepMinutes: number; tzOffsetMinutes: number;
  pitchIds: string[]; refereeTeamIds: string[];
}
/**
 * Deterministic greedy baseline (P15 replaces it with CP-SAT): matches in round order, earliest slot that passes the validator.
 * Never moves existing assignments; matches it cannot place are reported, not forced.
 */
export function autoAssign(ctx: ScheduleContext, existing: Assignment[], params: AutoParams) {
  const current = [...existing]; const placed = new Set(existing.map(a => a.matchId)); const added: Assignment[] = []; const unassigned: { matchId: string; reason: string }[] = [];
  const duration = ctx.config.durationMinutes * MINUTE; const day = 24 * 60 * MINUTE;
  const order = [...ctx.matches.values()].filter(m => !placed.has(m.id) && !['POSTPONED', 'FINISHED', 'SUBMITTED', 'CONFIRMED', 'ABANDONED', 'LIVE'].includes(m.status))
    .sort((x, y) => x.round - y.round || x.id.localeCompare(y.id));
  const localMidnight = Math.floor((params.fromMs + params.tzOffsetMinutes * MINUTE) / day) * day - params.tzOffsetMinutes * MINUTE;
  for (const m of order) {
    let earliest = params.fromMs;
    const byMatch = new Map(current.map(a => [a.matchId, a]));
    for (const src of m.after) { const s = byMatch.get(src); if (s) earliest = Math.max(earliest, s.endsAt + ctx.config.restMinutes * MINUTE); }
    let done = false;
    const cal = ctx.calendar;
    const minutes = cal?.slots.length ? cal.slots.filter(x => x + ctx.config.durationMinutes <= 1440)
      : Array.from({ length: Math.max(0, Math.floor((params.dayEndMinute - ctx.config.durationMinutes - params.dayStartMinute) / params.stepMinutes) + 1) }, (_, i) => params.dayStartMinute + i * params.stepMinutes);
    for (let d = Math.max(0, Math.floor((earliest - localMidnight) / day)); d < params.days && !done; d++) {
      if (cal && !cal.weekdays.includes(new Date(localMidnight + d * day + params.tzOffsetMinutes * MINUTE).getUTCDay())) continue;
      for (const minute of minutes) {
        if (done) break;
        const start = localMidnight + d * day + minute * MINUTE;
        if (start < earliest || start + duration > ctx.window.end) continue;
        // Team/dependency/window failures do not depend on the pitch or crew: probe once per start time instead of per pitch x crew (same result, far faster).
        const probe = validateSchedule(ctx, [...current, { matchId: m.id, startsAt: start, endsAt: start + duration, pitchId: params.pitchIds[0], refereeTeamId: params.refereeTeamIds[0] }], { only: m.id });
        if (probe.some(x => x.severity === 'ERROR' && ['TEAM_OVERLAP', 'TEAM_REST', 'DEPENDENCY_ORDER', 'OUT_OF_WINDOW', 'OFF_DAY', 'OFF_SLOT', 'DAY_CAPACITY', 'ROUND_WEEK'].includes(x.code))) continue;
        for (const pitchId of params.pitchIds) {
          for (const refereeTeamId of params.refereeTeamIds) {
            const candidate: Assignment = { matchId: m.id, startsAt: start, endsAt: start + duration, pitchId, refereeTeamId };
            if (hasErrors(validateSchedule(ctx, [...current, candidate], { only: m.id }))) continue;
            current.push(candidate); added.push(candidate); done = true; break;
          }
          if (done) break;
        }
      }
    }
    if (!done) unassigned.push({ matchId: m.id, reason: 'NO_FEASIBLE_SLOT' });
  }
  return { added, unassigned };
}
