import { Injectable } from '@nestjs/common';
import { AuthStore } from '../auth/store';
import { Permissions } from '../auth/permissions';
import { Identity } from '../auth/sessions';
import { AuthError, object, uuid } from '../auth/input';
import { conflict, invalid, ms, SchedulesService } from './schedules.service';
import { Assignment, autoAssign, hasErrors, validateSchedule } from './validator';
import { buildSnapshot, SolverParams, SolverResult, SolverSnapshot, snapshotHash, softScore, toAssignments } from './optimization';

type Row = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any -- pg rows are untyped
const MODEL_VERSION = 'cpsat-v1';
const DEFAULT_WEIGHTS = { rest: 10, hours: 3, homeAway: 2, referee: 1, change: 20 };
const WEIGHT_KEYS = Object.keys(DEFAULT_WEIGHTS);
const iso = (n: number) => new Date(n).toISOString();

/**
 * FR-15/16: CP-SAT optimisation jobs. The worker only proposes a plan; the API re-validates it with the independent validator, refuses stale
 * input, and only a BTC acceptance writes it into the draft (publication stays the existing validate/publish path). Failed or empty runs keep the old schedule.
 */
@Injectable()
export class OptimizationService {
  constructor(private readonly store: AuthStore, private readonly permissions: Permissions, private readonly schedules: SchedulesService) {}

  private url() { return process.env.SCHEDULER_URL ?? 'http://127.0.0.1:8001'; }
  private async authorize(identity: Identity, seasonId: string, view = false) { uuid(seasonId); await this.permissions[view ? 'authorizeView' : 'authorize'](identity, 'SEASON', seasonId, 'ORGANIZER'); }

  async start(identity: Identity, seasonId: string, versionId: string, input: unknown, requestId: string) {
    await this.authorize(identity, seasonId); uuid(versionId);
    const b = object(input ?? {}, ['seed', 'timeLimitSeconds', 'weights', 'from', 'days', 'dayStart', 'dayEnd', 'stepMinutes', 'pitchIds', 'refereeTeamIds', 'preferredStart', 'preferredEnd']);
    const int = (v: unknown, def: number, lo: number, hi: number, f: string) => { if (v === undefined) return def; if (typeof v !== 'number' || !Number.isInteger(v) || v < lo || v > hi) throw invalid(f, `${lo}–${hi}`); return v; };
    const time = (v: unknown, def: number | undefined, f: string) => { if (v === undefined) return def; const m = /^(\d{2}):(\d{2})$/.exec(String(v)); if (!m || +m[1] > 23 || +m[2] > 59) throw invalid(f, 'HH:MM'); return +m[1] * 60 + +m[2]; };
    const seed = int(b.seed, 1, 0, 2_147_483_647, 'seed'); const limit = int(b.timeLimitSeconds, 60, 1, 120, 'timeLimitSeconds'); const days = int(b.days, 120, 1, 366, 'days'); const step = int(b.stepMinutes, 30, 15, 240, 'stepMinutes');
    const dayStart = time(b.dayStart, 480, 'dayStart')!; const dayEnd = time(b.dayEnd, 1260, 'dayEnd')!; if (dayStart >= dayEnd) throw invalid('dayEnd', 'Must be after dayStart');
    if (dayStart % step !== 0) throw invalid('dayStart', 'Must be a multiple of stepMinutes');
    const weights: Record<string, number> = { ...DEFAULT_WEIGHTS };
    if (b.weights !== undefined) { const w = object(b.weights, WEIGHT_KEYS); for (const k of WEIGHT_KEYS) if (w[k] !== undefined) { if (typeof w[k] !== 'number' || (w[k] as number) < 0 || (w[k] as number) > 1000) throw invalid('weights', `${k}: 0–1000`); weights[k] = w[k] as number; } }
    const prefS = time(b.preferredStart, 540, 'preferredStart'); const prefE = time(b.preferredEnd, 1200, 'preferredEnd');
    const job = await this.store.transaction(async c => {
      await c.query("SELECT pg_advisory_xact_lock(hashtextextended('season-schedule:'||$1,0))", [seasonId]);
      const season = await this.schedules.season(c, seasonId, true); const v = await this.schedules.version(c, seasonId, versionId, true); this.schedules.editable(v);
      const running = (await c.query("SELECT 1 FROM optimization_jobs WHERE season_id=$1 AND status IN ('QUEUED','RUNNING') AND created_at>now()-interval '10 minutes'", [seasonId])).rowCount;
      if (running) throw conflict('OPTIMIZATION_RUNNING', 'Wait for the running optimisation to finish');
      const { ctx, hash } = await this.schedules.context(c, season, versionId);
      const only = (x: unknown, f: string, known: Map<string, unknown>) => { if (x === undefined) return null; if (!Array.isArray(x) || x.length > 50) throw invalid(f, 'List of ids required'); const ids = x.map(y => uuid(y)); if (ids.some(y => !known.has(y))) throw invalid(f, 'Unknown resource'); return ids; };
      const wantP = only(b.pitchIds, 'pitchIds', ctx.pitches); const wantC = only(b.refereeTeamIds, 'refereeTeamIds', ctx.refereeTeams);
      const pitchIds = [...ctx.pitches].filter(([id, p]) => p.active && (!wantP || wantP.includes(id))).map(([id]) => id).sort();
      const refereeTeamIds = [...ctx.refereeTeams].filter(([id, m]) => m.length && (!wantC || wantC.includes(id))).map(([id]) => id).sort();
      if (!pitchIds.length || !refereeTeamIds.length) throw conflict('NO_RESOURCES', 'Register at least one active pitch and one referee crew first');
      const fromMs = b.from === undefined ? Math.max(Date.now(), ctx.window.start) : Date.parse(String(b.from));
      if (!Number.isFinite(fromMs)) throw invalid('from', 'ISO-8601 time required');
      const params: SolverParams = { fromMs, days, dayStartMinute: dayStart, dayEndMinute: dayEnd, stepMinutes: step, tzOffsetMinutes: 420, pitchIds, refereeTeamIds, preferredStartMinute: ctx.calendar ? undefined : prefS, preferredEndMinute: ctx.calendar ? undefined : prefE }; // BTC-chosen slots are all preferred
      const previous = season.published_schedule_id ? await this.schedules.assignments(c, season.published_schedule_id) : [];
      const fixed = [...ctx.locked.values()];
      const base = autoAssign(ctx, fixed, params); // the same greedy baseline the experiment compares against; it also seeds the solver as a hint
      const snapshot = buildSnapshot(ctx, previous, params, base.added);
      const baselinePlan: Assignment[] = [...fixed, ...base.added];
      const baseline = { soft: softScore(ctx, baselinePlan, params, weights as never, previous), assigned: base.added.length, unassigned: base.unassigned.length };
      const row = (await c.query(`INSERT INTO optimization_jobs(season_id,created_by,input_snapshot,input_hash,model_version,seed,time_limit_seconds,weights,status) VALUES($1,$2,$3,$4,$5,$6,$7,$8,'QUEUED') RETURNING id`,
        [seasonId, identity.userId, JSON.stringify({ snapshot, versionId, ctxHash: hash, params, baseline }), snapshotHash(snapshot, seed, limit, weights), MODEL_VERSION, seed, limit, JSON.stringify(weights)])).rows[0];
      await this.permissions.audit(c, identity.userId, 'OPTIMIZATION_REQUESTED', 'season', seasonId, null, { jobId: row.id, versionId, seed, limit, matches: snapshot.matches.length }, 'CP-SAT optimisation requested', requestId);
      return { id: row.id as string };
    });
    void this.run(job.id); // fire and forget: HTTP stays short; progress is read from the job row
    return { jobId: job.id, status: 'QUEUED' };
  }

  private async finish(jobId: string, status: string, candidate?: { schedule: unknown; objective: number | null; bound: number | null; runtimeMs: number; hard: number; valid: boolean }) {
    await this.store.transaction(async c => {
      if (candidate) await c.query('INSERT INTO optimization_candidates(job_id,candidate_no,schedule,objective,best_bound,runtime_ms,hard_violations,validated_at) VALUES($1,1,$2,$3,$4,$5,$6,$7) ON CONFLICT DO NOTHING',
        [jobId, JSON.stringify(candidate.schedule), candidate.objective, candidate.bound, candidate.runtimeMs, candidate.hard, candidate.valid ? new Date() : null]);
      await c.query('UPDATE optimization_jobs SET status=$2,finished_at=now() WHERE id=$1', [jobId, status]);
    });
  }

  /** Runs one job against the worker. Never throws: every outcome becomes a job status. */
  private async run(jobId: string) {
    try {
      const job = (await this.store.pool.query("UPDATE optimization_jobs SET status='RUNNING' WHERE id=$1 AND status='QUEUED' RETURNING *", [jobId])).rows[0];
      if (!job) return;
      const meta = job.input_snapshot as { snapshot: SolverSnapshot; versionId: string; ctxHash: string; params: SolverParams; baseline: Row };
      let result: SolverResult;
      try {
        const res = await fetch(this.url() + '/solve', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ snapshot: meta.snapshot, seed: job.seed, timeLimitSeconds: job.time_limit_seconds, weights: job.weights }), signal: AbortSignal.timeout((job.time_limit_seconds + 40) * 1000) });
        if (!res.ok) return await this.finish(jobId, 'FAILED');
        result = await res.json() as SolverResult;
      } catch { return await this.finish(jobId, 'FAILED'); }
      if (result.status !== 'OPTIMAL' && result.status !== 'FEASIBLE') return await this.finish(jobId, result.status === 'INFEASIBLE' || result.status === 'MODEL_INVALID' ? result.status : 'UNKNOWN');
      // Re-read the inputs: if anything changed while solving the plan is STALE and is never offered.
      const probe = await this.store.transaction(async c => { const season = await this.schedules.season(c, job.season_id); return this.schedules.context(c, season, meta.versionId); });
      if (probe.hash !== meta.ctxHash) return await this.finish(jobId, 'STALE');
      const plan = toAssignments(meta.snapshot, result);
      const full = [...probe.ctx.locked.values(), ...plan];
      const violations = validateSchedule(probe.ctx, full, { complete: false }).filter(v => v.severity === 'ERROR');
      const placed = new Set(full.map(a => a.matchId));
      const missing = [...probe.ctx.matches.values()].filter(m => !placed.has(m.id) && !['POSTPONED', 'FINISHED', 'SUBMITTED', 'CONFIRMED', 'ABANDONED', 'LIVE'].includes(m.status)).length;
      const hard = violations.length + missing;
      const previous = (await this.store.pool.query('SELECT s.published_schedule_id AS p FROM seasons s WHERE s.id=$1', [job.season_id])).rows[0].p as string | null;
      const prevPlan = previous ? await this.store.transaction(c => this.schedules.assignments(c, previous)) : [];
      const soft = softScore(probe.ctx, full, meta.params, job.weights, prevPlan);
      const schedule = { assignments: plan.map(a => ({ matchId: a.matchId, startsAt: iso(a.startsAt), endsAt: iso(a.endsAt), pitchId: a.pitchId, refereeTeamId: a.refereeTeamId })), soft, baseline: meta.baseline, terms: result.terms, modelVersion: result.modelVersion, inputHash: result.inputHash, seed: result.seed, violations: violations.slice(0, 20).map(v => `${v.code}:${v.matchId}`) };
      await this.finish(jobId, hard === 0 ? result.status : 'MODEL_INVALID', { schedule, objective: result.objective, bound: result.bestBound, runtimeMs: result.runtimeMs, hard, valid: hard === 0 });
    } catch { await this.finish(jobId, 'FAILED').catch(() => undefined); }
  }

  async get(identity: Identity, seasonId: string, jobId: string) {
    await this.authorize(identity, seasonId, true); uuid(jobId);
    const job = (await this.store.pool.query('SELECT id,status,seed,time_limit_seconds,weights,model_version,input_hash,created_at,finished_at,input_snapshot->>\'versionId\' AS version_id,input_snapshot->\'baseline\' AS baseline FROM optimization_jobs WHERE id=$1 AND season_id=$2', [jobId, seasonId])).rows[0];
    if (!job) throw new AuthError('NOT_FOUND', 'Optimisation job not found', 404);
    let status = job.status as string;
    if ((status === 'RUNNING' || status === 'QUEUED') && Date.now() - ms(job.created_at) > (job.time_limit_seconds + 90) * 1000) { status = 'FAILED'; await this.finish(jobId, 'FAILED'); }
    const cand = (await this.store.pool.query('SELECT schedule,objective,best_bound,runtime_ms,hard_violations,validated_at FROM optimization_candidates WHERE job_id=$1 AND candidate_no=1', [jobId])).rows[0];
    return { jobId, status, seed: job.seed, timeLimitSeconds: job.time_limit_seconds, weights: job.weights, modelVersion: job.model_version, inputHash: job.input_hash, versionId: job.version_id, createdAt: job.created_at, finishedAt: job.finished_at,
      baseline: job.baseline, candidate: cand ? { objective: cand.objective, bestBound: cand.best_bound, runtimeMs: Number(cand.runtime_ms), hardViolations: cand.hard_violations, validated: !!cand.validated_at, soft: cand.schedule.soft, terms: cand.schedule.terms, matches: cand.schedule.assignments.length, violations: cand.schedule.violations } : null,
      usable: !!cand && !!cand.validated_at && (status === 'OPTIMAL' || status === 'FEASIBLE'),
      note: status === 'OPTIMAL' || status === 'FEASIBLE' ? 'Proposal only: the current schedule is unchanged until the organizer accepts it' : 'No usable plan; the current schedule is unchanged' };
  }

  async accept(identity: Identity, seasonId: string, jobId: string, input: unknown, requestId: string) {
    await this.authorize(identity, seasonId); uuid(jobId);
    const reason = String(object(input, ['reason']).reason ?? '').trim(); if (reason.length < 3 || reason.length > 300) throw invalid('reason', '3–300 characters');
    const accepted = await this.store.transaction(async c => {
      await c.query("SELECT pg_advisory_xact_lock(hashtextextended('season-schedule:'||$1,0))", [seasonId]);
      const season = await this.schedules.season(c, seasonId, true);
      const job = (await c.query('SELECT * FROM optimization_jobs WHERE id=$1 AND season_id=$2 FOR UPDATE', [jobId, seasonId])).rows[0];
      if (!job) throw new AuthError('NOT_FOUND', 'Optimisation job not found', 404);
      const meta = job.input_snapshot as { versionId: string; ctxHash: string };
      const cand = (await c.query('SELECT schedule,validated_at,hard_violations FROM optimization_candidates WHERE job_id=$1 AND candidate_no=1', [jobId])).rows[0];
      if (!['OPTIMAL', 'FEASIBLE'].includes(job.status) || !cand || !cand.validated_at || cand.hard_violations > 0) throw conflict('NO_USABLE_CANDIDATE', 'This job has no validated plan to accept');
      const v = await this.schedules.version(c, seasonId, meta.versionId, true); this.schedules.editable(v);
      const { ctx, hash } = await this.schedules.context(c, season, meta.versionId);
      if (hash !== meta.ctxHash) { await c.query("UPDATE optimization_jobs SET status='STALE' WHERE id=$1", [jobId]); return null; }
      const plan: Assignment[] = (cand.schedule.assignments as Row[]).map(a => ({ matchId: a.matchId, startsAt: ms(a.startsAt), endsAt: ms(a.endsAt), pitchId: a.pitchId, refereeTeamId: a.refereeTeamId }));
      const final = [...ctx.locked.values(), ...plan];
      const violations = validateSchedule(ctx, final, { complete: true });
      if (hasErrors(violations)) this.schedules.fail(violations); // final check before anything is written
      await c.query('DELETE FROM schedule_assignments WHERE schedule_version_id=$1 AND match_id<>ALL($2::uuid[])', [meta.versionId, [...ctx.locked.keys()]]);
      for (const a of plan) await c.query('INSERT INTO schedule_assignments(schedule_version_id,season_id,match_id,starts_at,ends_at,pitch_id,referee_team_id) VALUES($1,$2,$3,$4,$5,$6,$7) ON CONFLICT(schedule_version_id,match_id) DO UPDATE SET starts_at=EXCLUDED.starts_at,ends_at=EXCLUDED.ends_at,pitch_id=EXCLUDED.pitch_id,referee_team_id=EXCLUDED.referee_team_id', [meta.versionId, seasonId, a.matchId, iso(a.startsAt), iso(a.endsAt), a.pitchId, a.refereeTeamId]);
      await c.query("UPDATE schedule_versions SET status='DRAFT',validated_hash=NULL,validated_at=NULL WHERE id=$1", [meta.versionId]);
      await this.permissions.audit(c, identity.userId, 'OPTIMIZATION_ACCEPTED', 'season', seasonId, null, { jobId, versionId: meta.versionId, assigned: plan.length, modelVersion: job.model_version, seed: job.seed, inputHash: job.input_hash }, reason, requestId);
      return { versionId: meta.versionId, assigned: plan.length, next: 'Validate and publish the draft to make it official' };
    });
    if (!accepted) throw conflict('STALE_OPTIMIZATION', 'Inputs changed after this plan was computed; run the optimisation again');
    return accepted;
  }
}
