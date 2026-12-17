/**
 * Pure bridge between the schedule context and the CP-SAT worker (SRS 6.6). The worker only proposes; every plan is re-checked
 * by the independent validator in validator.ts before it can be stored as a usable candidate.
 */
import { createHash } from 'node:crypto';
import type { Assignment, ScheduleContext } from './validator';
import { localWeek } from './validator';

const MINUTE = 60_000;
const DONE = ['POSTPONED', 'FINISHED', 'SUBMITTED', 'CONFIRMED', 'ABANDONED', 'LIVE'];

export interface SolverParams {
  fromMs: number; days: number; dayStartMinute: number; dayEndMinute: number; stepMinutes: number; tzOffsetMinutes: number;
  pitchIds: string[]; refereeTeamIds: string[];
  preferredStartMinute?: number; preferredEndMinute?: number; restTargetMinutes?: number;
}
export interface SolverSnapshot {
  originMs: number; window: { start: number; end: number }; config: { restMinutes: number; bufferMinutes: number; durationMinutes: number };
  stepMinutes: number; days: number; dayStartMinute: number; dayEndMinute: number; firstDayMinute: number; fromMinute: number;
  preferredStartMinute?: number; preferredEndMinute?: number; restTargetMinutes: number;
  pitches: { id: string }[]; refereeTeams: { id: string; members: string[] }[]; affiliations: Record<string, string[]>;
  blocks: { kind: string; id: string; start: number; end: number; hard: boolean }[];
  matches: { id: string; round: number; candidates: string[]; after: string[]; previous: { start: number; pitchId: string; refereeTeamId: string } | null; fixed: { start: number; pitchId: string; refereeTeamId: string } | null }[];
  hint?: { matchId: string; start: number; pitchId: string; refereeTeamId: string }[];
  /** P21.S1 season calendar (optional; absent = uniform grid every day). Day indices count from firstDayMinute. */
  slotMinutes?: number[]; allowedDays?: number[]; maxPerDay?: number | null; fixedPerDay?: Record<string, number>; weeklyRounds?: boolean; dayWeek?: number[];
}
export interface SolverAssignment { matchId: string; start: number; end: number; pitchId: string; refereeTeamId: string }
export interface SolverResult {
  status: 'OPTIMAL' | 'FEASIBLE' | 'INFEASIBLE' | 'UNKNOWN' | 'MODEL_INVALID'; objective: number | null; bestBound: number | null; runtimeMs: number;
  assignments: SolverAssignment[]; terms: Record<string, number>; modelVersion: string; seed: number; inputHash: string; reason?: string;
}

export function buildSnapshot(ctx: ScheduleContext, previous: Assignment[], p: SolverParams, hint: Assignment[] = []): SolverSnapshot {
  const origin = ctx.window.start; const min = (ms: number) => Math.round((ms - origin) / MINUTE); const day = 1440 * MINUTE;
  const midnight = Math.floor((p.fromMs + p.tzOffsetMinutes * MINUTE) / day) * day - p.tzOffsetMinutes * MINUTE;
  const prev = new Map(previous.map(a => [a.matchId, a]));
  const matches = [...ctx.matches.values()].filter(m => ctx.locked.has(m.id) || !DONE.includes(m.status)).sort((a, b) => a.round - b.round || a.id.localeCompare(b.id)).map(m => {
    const lk = ctx.locked.get(m.id); const pv = prev.get(m.id);
    return { id: m.id, round: m.round, candidates: m.candidates, after: m.after,
      previous: pv && !lk ? { start: min(pv.startsAt), pitchId: pv.pitchId, refereeTeamId: pv.refereeTeamId } : null,
      fixed: lk ? { start: min(lk.startsAt), pitchId: lk.pitchId, refereeTeamId: lk.refereeTeamId } : null };
  });
  const ids = new Set(matches.map(m => m.id)); for (const m of matches) m.after = m.after.filter(x => ids.has(x));
  const refereeTeams = p.refereeTeamIds.map(id => ({ id, members: (ctx.refereeTeams.get(id) ?? []).filter(m => m.startsAt <= p.fromMs && (m.endsAt === null || m.endsAt >= ctx.window.end)).map(m => m.refereeId).sort() }));
  const affiliations: Record<string, string[]> = {};
  for (const c of refereeTeams) for (const r of c.members) { const t = ctx.affiliations.get(r); if (t) affiliations[r] = [...t].sort(); }
  return {
    originMs: origin, window: { start: 0, end: min(ctx.window.end) }, config: ctx.config, stepMinutes: p.stepMinutes, days: p.days, dayStartMinute: p.dayStartMinute, dayEndMinute: p.dayEndMinute,
    firstDayMinute: min(midnight), fromMinute: min(p.fromMs), preferredStartMinute: p.preferredStartMinute, preferredEndMinute: p.preferredEndMinute, restTargetMinutes: p.restTargetMinutes ?? 72 * 60,
    pitches: p.pitchIds.map(id => ({ id })), refereeTeams, affiliations,
    blocks: ctx.blocks.map(b => ({ kind: b.kind, id: b.id, start: min(b.startsAt), end: min(b.endsAt), hard: b.hardness === 'HARD' })),
    matches, hint: hint.map(a => ({ matchId: a.matchId, start: min(a.startsAt), pitchId: a.pitchId, refereeTeamId: a.refereeTeamId })),
    ...calendarSnapshot(ctx, p, midnight),
  };
}

function calendarSnapshot(ctx: ScheduleContext, p: SolverParams, midnight: number) {
  const cal = ctx.calendar; if (!cal) return {};
  const day = 1440 * MINUTE; const dayIndex = (at: number) => Math.floor((at - midnight) / day);
  const allowedDays: number[] = []; const dayWeek: number[] = [];
  for (let d = 0; d < p.days; d++) {
    const at = midnight + d * day; dayWeek.push(localWeek(cal, at));
    if (cal.weekdays.includes(new Date(at + cal.tzOffsetMinutes * MINUTE).getUTCDay())) allowedDays.push(d);
  }
  const fixedPerDay: Record<string, number> = {};
  for (const a of ctx.locked.values()) { const d = dayIndex(a.startsAt); if (d >= 0 && d < p.days) fixedPerDay[d] = (fixedPerDay[d] ?? 0) + 1; }
  return { slotMinutes: cal.slots.length ? cal.slots.filter(x => x + ctx.config.durationMinutes <= 1440) : undefined, allowedDays, maxPerDay: cal.maxPerDay, fixedPerDay, weeklyRounds: cal.weeklyRounds, dayWeek };
}

export const toAssignments = (snap: SolverSnapshot, r: SolverResult): Assignment[] =>
  r.assignments.map(a => ({ matchId: a.matchId, startsAt: snap.originMs + a.start * MINUTE, endsAt: snap.originMs + a.end * MINUTE, pitchId: a.pitchId, refereeTeamId: a.refereeTeamId }));

export const snapshotHash = (snap: SolverSnapshot, seed: number, limit: number, weights: unknown) =>
  createHash('sha256').update(JSON.stringify({ snap, seed, limit, weights })).digest('hex');

/** Soft score computed identically for baseline and solver plans (same metric, SRS 6.6 experiment rule). */
export function softScore(ctx: ScheduleContext, plan: Assignment[], p: SolverParams, w = { rest: 10, hours: 3, homeAway: 2, referee: 1, change: 20 }, previous: Assignment[] = []) {
  const dur = ctx.config.durationMinutes * MINUTE; const day = 1440 * MINUTE;
  const midnight = Math.floor((p.fromMs + p.tzOffsetMinutes * MINUTE) / day) * day - p.tzOffsetMinutes * MINUTE;
  let hours = 0;
  if (p.preferredStartMinute !== undefined && p.preferredEndMinute !== undefined) for (const a of plan) { const local = Math.round((((a.startsAt - midnight) % day) + day) % day / MINUTE); if (!(p.preferredStartMinute <= local && local + ctx.config.durationMinutes <= p.preferredEndMinute)) hours++; }
  const byTeam = new Map<string, Assignment[]>();
  for (const a of plan) for (const t of ctx.matches.get(a.matchId)?.candidates ?? []) byTeam.set(t, [...(byTeam.get(t) ?? []), a]);
  const target = (p.restTargetMinutes ?? 72 * 60) * MINUTE; let rest = 0;
  for (const list of byTeam.values()) {
    const ordered = [...list].sort((x, y) => (ctx.matches.get(x.matchId)?.round ?? 0) - (ctx.matches.get(y.matchId)?.round ?? 0));
    for (let i = 1; i < ordered.length; i++) {
      if (ctx.matches.get(ordered[i - 1].matchId)?.round === ctx.matches.get(ordered[i].matchId)?.round) continue;
      const gap = ordered[i].startsAt - ordered[i - 1].startsAt - dur; rest += Math.max(0, Math.ceil((target - gap) / (12 * 60 * MINUTE)));
    }
  }
  const load = new Map<string, number>(); for (const a of plan) load.set(a.refereeTeamId, (load.get(a.refereeTeamId) ?? 0) + 1);
  const mean = Math.round(plan.length / Math.max(1, p.refereeTeamIds.length)); let referee = 0; for (const id of p.refereeTeamIds) referee += Math.abs((load.get(id) ?? 0) - mean);
  const prev = new Map(previous.map(a => [a.matchId, a])); let change = 0;
  for (const a of plan) { const o = prev.get(a.matchId); if (o && (o.startsAt !== a.startsAt || o.pitchId !== a.pitchId || o.refereeTeamId !== a.refereeTeamId)) change++; }
  return { rest, hours, referee, change, total: w.rest * rest + w.hours * hours + w.referee * referee + w.change * change };
}
