import { Injectable } from '@nestjs/common';
import { createHash } from 'node:crypto';
import { PoolClient } from 'pg';
import { AuthStore } from '../auth/store';
import { Permissions } from '../auth/permissions';
import { Identity } from '../auth/sessions';
import { AuthError, object, string, uuid } from '../auth/input';
import { Assignment, autoAssign, Block, hasErrors, MatchInfo, RefereeMember, ScheduleCalendar, ScheduleContext, validateSchedule, Violation } from './validator';
import { ResourcesService } from './resources.service';

type Row = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any -- pg rows are untyped
export type Q = { query: PoolClient['query'] };
export const conflict = (code: string, message: string, fields?: Record<string, string[]>) => new AuthError(code, message, 409, fields);
export const invalid = (field: string, message: string) => new AuthError('INVALID_INPUT', 'Check the highlighted fields', 422, { [field]: [message] });
const LOCKED_STATUSES = ['LIVE', 'FINISHED', 'SUBMITTED', 'CONFIRMED', 'ABANDONED', 'SUSPENDED'];
export const ms = (d: Date | string) => new Date(d).getTime();
const iso = (n: number) => new Date(n).toISOString();
function instant(value: unknown, field: string): number {
  const text = string(value, field, 10, 40); const t = Date.parse(text);
  if (!Number.isFinite(t) || !/(Z|[+-]\d{2}:?\d{2})$/.test(text)) throw invalid(field, 'ISO-8601 time with offset required');
  return t;
}

/** Stored season calendar (seasons.schedule_config) → validator form. Times are "HH:MM" local (Asia/Ho_Chi_Minh, +07:00). */
export function calendarOf(cfg: Row | null | undefined): ScheduleCalendar | undefined {
  if (!cfg) return undefined;
  const slots = (cfg.slots as string[] ?? []).map(t => +t.slice(0, 2) * 60 + +t.slice(3, 5));
  return { weekdays: cfg.weekdays as number[], slots, maxPerDay: cfg.maxPerDay ?? null, weeklyRounds: cfg.weeklyRounds === true, tzOffsetMinutes: 420 };
}
/** Validates an organizer-submitted calendar. Returns the canonical JSON to store. */
export function parseCalendar(input: unknown, durationMinutes: number): Row {
  const b = object(input, ['weekdays', 'slots', 'maxPerDay', 'weeklyRounds']);
  if (!Array.isArray(b.weekdays) || !b.weekdays.length || b.weekdays.some(d => !Number.isInteger(d) || (d as number) < 0 || (d as number) > 6)) throw invalid('weekdays', 'Choose at least one day (0=Sunday … 6=Saturday)');
  const weekdays = [...new Set(b.weekdays as number[])].sort();
  if (!Array.isArray(b.slots) || !b.slots.length || b.slots.length > 12) throw invalid('slots', '1–12 start times');
  const slots = [...new Set((b.slots as unknown[]).map(x => { const m = /^(\d{2}):(\d{2})$/.exec(String(x)); if (!m || +m[1] > 23 || +m[2] > 59) throw invalid('slots', 'HH:MM'); return `${m[1]}:${m[2]}`; }))].sort();
  for (const t of slots) if (+t.slice(0, 2) * 60 + +t.slice(3, 5) + durationMinutes > 1440) throw invalid('slots', `${t}: match must end before midnight`);
  for (let i = 1; i < slots.length; i++) { const gap = (+slots[i].slice(0, 2) * 60 + +slots[i].slice(3, 5)) - (+slots[i - 1].slice(0, 2) * 60 + +slots[i - 1].slice(3, 5)); if (gap < durationMinutes) throw invalid('slots', `${slots[i - 1]} → ${slots[i]}: shorter than one match (${durationMinutes} min); use another pitch instead`); }
  const maxPerDay = b.maxPerDay === undefined || b.maxPerDay === null ? null : b.maxPerDay;
  if (maxPerDay !== null && (!Number.isInteger(maxPerDay) || (maxPerDay as number) < 1 || (maxPerDay as number) > 50)) throw invalid('maxPerDay', '1–50 or empty');
  if (b.weeklyRounds !== undefined && typeof b.weeklyRounds !== 'boolean') throw invalid('weeklyRounds', 'true/false');
  return { weekdays, slots, maxPerDay, weeklyRounds: b.weeklyRounds === true };
}

/** FR-14/16: schedule versions (DRAFT → VALIDATED → PUBLISHED), manual and baseline assignment, publication and postponement. */
@Injectable()
export class SchedulesService {
  constructor(private readonly store: AuthStore, private readonly permissions: Permissions, private readonly resources: ResourcesService) {}

  async season(c: Q, seasonId: string, lock = false) {
    const s = (await c.query(`SELECT id,organization_id,status,start_at,end_at,published_schedule_id,schedule_config FROM seasons WHERE id=$1${lock ? ' FOR UPDATE' : ''}`, [seasonId])).rows[0];
    if (!s) throw new AuthError('FORBIDDEN', 'Permission denied', 403);
    return s as Row;
  }

  /** Everything the validator needs, read inside the caller's transaction so validation and write see one snapshot. */
  async context(c: Q, season: Row, versionId: string | null) {
    const draw = (await c.query("SELECT checksum FROM competition_draws WHERE season_id=$1 AND status='ACTIVE'", [season.id])).rows[0];
    if (!draw) throw conflict('NO_DRAW', 'Generate fixtures before building a schedule');
    const rule = (await c.query('SELECT rules_json,checksum FROM rule_versions WHERE season_id=$1 AND locked_at IS NOT NULL ORDER BY version_no DESC LIMIT 1', [season.id])).rows[0];
    const rules = rule?.rules_json ?? {}; const sched = rules.scheduling ?? {};
    const halves = rules.match?.halves ?? 2; const half = rules.match?.halfMinutes ?? 45;
    const config = { restMinutes: sched.teamRestMinutes ?? 2880, bufferMinutes: sched.pitchBufferMinutes ?? 30, durationMinutes: sched.matchMinutes ?? halves * half + 15 };

    const mrows = (await c.query(`SELECT m.id,m.round_no,m.status,m.label,m.group_id,hs.source_kind AS hk,hs.source_match_id AS hm,hs.source_group_id AS hg,hst.team_id AS ht,
      aws.source_kind AS ak,aws.source_match_id AS am,aws.source_group_id AS ag,ast.team_id AS at
      FROM matches m JOIN match_slots hs ON hs.match_id=m.id AND hs.side='HOME' JOIN match_slots aws ON aws.match_id=m.id AND aws.side='AWAY'
      LEFT JOIN season_teams hst ON hst.id=hs.resolved_team_id LEFT JOIN season_teams ast ON ast.id=aws.resolved_team_id
      WHERE m.season_id=$1 AND m.draw_id IS NOT NULL ORDER BY m.round_no,m.id`, [season.id])).rows;
    const groupTeams = new Map<string, string[]>(); const groupMatches = new Map<string, string[]>();
    for (const r of (await c.query('SELECT gm.group_id,st.team_id FROM group_members gm JOIN season_teams st ON st.id=gm.season_team_id WHERE gm.season_id=$1', [season.id])).rows) groupTeams.set(r.group_id, [...(groupTeams.get(r.group_id) ?? []), r.team_id]);
    for (const r of mrows) if (r.group_id) groupMatches.set(r.group_id, [...(groupMatches.get(r.group_id) ?? []), r.id]);
    const byId = new Map(mrows.map(r => [r.id as string, r])); const memo = new Map<string, string[]>();
    const cand = (id: string): string[] => {
      const hit = memo.get(id); if (hit) return hit;
      memo.set(id, []); const r = byId.get(id)!; const set = new Set<string>();
      for (const [kind, team, srcMatch, srcGroup] of [[r.hk, r.ht, r.hm, r.hg], [r.ak, r.at, r.am, r.ag]] as const) {
        if (kind === 'TEAM' && team) set.add(team);
        else if (kind === 'GROUP_RANK' && srcGroup) (groupTeams.get(srcGroup) ?? []).forEach(t => set.add(t));
        else if ((kind === 'WINNER' || kind === 'LOSER') && srcMatch) cand(srcMatch).forEach(t => set.add(t));
      }
      const out = [...set]; memo.set(id, out); return out;
    };
    const matches = new Map<string, MatchInfo>();
    for (const r of mrows) {
      const after = new Set<string>();
      for (const [kind, srcMatch, srcGroup] of [[r.hk, r.hm, r.hg], [r.ak, r.am, r.ag]] as const) {
        if ((kind === 'WINNER' || kind === 'LOSER') && srcMatch) after.add(srcMatch);
        if (kind === 'GROUP_RANK' && srcGroup) (groupMatches.get(srcGroup) ?? []).forEach(x => after.add(x));
      }
      matches.set(r.id, { id: r.id, round: r.round_no, status: r.status, label: r.label ?? undefined, candidates: cand(r.id), after: [...after] });
    }
    const org = season.organization_id;
    const pitches = new Map<string, { active: boolean }>();
    for (const r of (await c.query('SELECT p.id,p.status FROM pitches p JOIN venues v ON v.id=p.venue_id WHERE v.organization_id=$1', [org])).rows) pitches.set(r.id, { active: r.status === 'ACTIVE' });
    const refereeTeams = new Map<string, RefereeMember[]>();
    for (const r of (await c.query(`SELECT m.referee_team_id,m.referee_id,m.starts_at,m.ends_at FROM referee_team_members m JOIN referee_teams t ON t.id=m.referee_team_id WHERE t.organization_id=$1`, [org])).rows)
      refereeTeams.set(r.referee_team_id, [...(refereeTeams.get(r.referee_team_id) ?? []), { refereeId: r.referee_id, startsAt: ms(r.starts_at), endsAt: r.ends_at ? ms(r.ends_at) : null }]);
    const affiliations = new Map<string, Set<string>>();
    for (const r of (await c.query(`SELECT rp.id AS referee_id,rb.team_id FROM referee_profiles rp JOIN role_bindings rb ON rb.user_id=rp.user_id AND rb.revoked_at IS NULL AND rb.scope_type='TEAM' WHERE rp.organization_id=$1`, [org])).rows)
      affiliations.set(r.referee_id, new Set([...(affiliations.get(r.referee_id) ?? []), r.team_id]));
    const teamIds = [...new Set([...matches.values()].flatMap(m => m.candidates))];
    const blocks: Block[] = [];
    for (const r of (await c.query(`SELECT b.id,r.kind,COALESCE(r.pitch_id,r.team_id,r.referee_id) AS target,b.starts_at,b.ends_at,b.hardness,b.reason FROM resource_blocks b JOIN resources r ON r.id=b.resource_id
      WHERE b.cancelled_at IS NULL AND (r.pitch_id=ANY($1::uuid[]) OR r.team_id=ANY($2::uuid[]) OR r.referee_id IN (SELECT id FROM referee_profiles WHERE organization_id=$3)) ORDER BY b.id`, [[...pitches.keys()], teamIds, org])).rows)
      blocks.push({ kind: r.kind, id: r.target, startsAt: ms(r.starts_at), endsAt: ms(r.ends_at), hardness: r.hardness, reason: r.reason });
    // EX-03: customer bookings occupy the same pitch ledger; live holds and confirmed bookings are hard blocks for the planner (the DB exclusion constraint stays the final arbiter).
    // P22.02/P22.08: a request waiting for the venue (REQUESTED) occupies the pitch like a hold; the reason names the booking code (never the contact).
    for (const r of (await c.query(`SELECT r.id,res.pitch_id,r.starts_at,r.ends_at,b.code,b.status FROM resource_reservations r JOIN resources res ON res.id=r.resource_id JOIN bookings b ON b.id=r.booking_id
      WHERE r.active AND res.pitch_id=ANY($1::uuid[]) AND (b.status='CONFIRMED' OR (b.status IN ('HELD','REQUESTED') AND b.expires_at>clock_timestamp())) ORDER BY r.id`, [[...pitches.keys()]])).rows)
      blocks.push({ kind: 'PITCH', id: r.pitch_id, startsAt: ms(r.starts_at), endsAt: ms(r.ends_at), hardness: 'HARD', reason: `Đã có khách đặt sân (mã ${r.code}${r.status === 'CONFIRMED' ? '' : ', chờ xác nhận'})` });
    const locked = new Map<string, Assignment>();
    if (season.published_schedule_id) {
      for (const a of (await this.assignments(c, season.published_schedule_id))) if (LOCKED_STATUSES.includes(matches.get(a.matchId)?.status ?? '')) locked.set(a.matchId, a);
    }
    const ctx: ScheduleContext = { config, window: { start: ms(season.start_at), end: ms(season.end_at) }, matches, pitches, refereeTeams, affiliations, blocks, locked, calendar: calendarOf(season.schedule_config) };
    const assignments = versionId ? await this.assignments(c, versionId) : [];
    // The hash covers every input the validator reads; publication requires the validated hash to still match (H6, stale input).
    const hash = createHash('sha256').update(JSON.stringify({ draw: draw.checksum, rule: rule?.checksum, config, calendar: season.schedule_config ?? null, pitches: [...pitches], blocks, crews: [...refereeTeams].sort(), locked: [...locked.keys()].sort(), assignments: [...assignments].sort((x, y) => x.matchId.localeCompare(y.matchId)) })).digest('hex');
    return { ctx, assignments, hash, rules };
  }

  async assignments(c: Q, versionId: string): Promise<Assignment[]> {
    return (await c.query('SELECT match_id,starts_at,ends_at,pitch_id,referee_team_id FROM schedule_assignments WHERE schedule_version_id=$1 ORDER BY match_id', [versionId])).rows
      .map(r => ({ matchId: r.match_id, startsAt: ms(r.starts_at), endsAt: ms(r.ends_at), pitchId: r.pitch_id, refereeTeamId: r.referee_team_id }));
  }

  async version(c: Q, seasonId: string, versionId: string, lock = false) {
    const v = (await c.query(`SELECT * FROM schedule_versions WHERE id=$1 AND season_id=$2${lock ? ' FOR UPDATE' : ''}`, [versionId, seasonId])).rows[0];
    if (!v) throw new AuthError('NOT_FOUND', 'Schedule version not found', 404);
    return v as Row;
  }
  editable(v: Row) { if (!['DRAFT', 'VALIDATED'].includes(v.status)) throw conflict('SCHEDULE_NOT_EDITABLE', 'Published or stale schedules cannot be edited; create a new draft'); }
  fail(violations: Violation[]): never { throw new AuthError('SCHEDULE_VIOLATION', 'The schedule breaks hard constraints', 422, { violations: violations.filter(v => v.severity === 'ERROR').slice(0, 50).map(v => `${v.code}:${v.matchId}${v.otherMatchId ? ':' + v.otherMatchId : ''}:${v.message}`) }); }
  private async authorize(identity: Identity, seasonId: string, view = false) { uuid(seasonId); await this.permissions[view ? 'authorizeView' : 'authorize'](identity, 'SEASON', seasonId, 'ORGANIZER'); }

  async create(identity: Identity, seasonId: string, input: unknown, requestId: string, outer?: PoolClient) {
    await this.authorize(identity, seasonId);
    const reason = object(input ?? {}, ['reason']).reason === undefined ? 'Schedule draft created' : string((input as Row).reason, 'reason', 3, 300).trim();
    return this.tx(outer, async c => {
      await c.query("SELECT pg_advisory_xact_lock(hashtextextended('season-schedule:'||$1,0))", [seasonId]);
      const season = await this.season(c, seasonId, true);
      if (!['REGISTRATION_LOCKED', 'SCHEDULED', 'ONGOING'].includes(season.status)) throw conflict('SEASON_NOT_READY', 'Schedules are built after registration is locked');
      const open = (await c.query("SELECT id FROM schedule_versions WHERE season_id=$1 AND status IN ('DRAFT','VALIDATED')", [seasonId])).rows[0];
      if (open) throw conflict('DRAFT_EXISTS', 'Finish or discard the open draft first', { draftId: [open.id] });
      const base = season.published_schedule_id as string | null;
      const no = ((await c.query('SELECT COALESCE(max(version_no),0)+1 AS n FROM schedule_versions WHERE season_id=$1', [seasonId])).rows[0].n) as number;
      const probe = await this.context(c, season, base);
      const v = (await c.query("INSERT INTO schedule_versions(season_id,version_no,input_hash,status,base_version_id,created_by,created_reason) VALUES($1,$2,$3,'DRAFT',$4,$5,$6) RETURNING id", [seasonId, no, probe.hash, base, identity.userId, reason])).rows[0];
      if (base) await c.query(`INSERT INTO schedule_assignments(schedule_version_id,season_id,match_id,starts_at,ends_at,pitch_id,referee_team_id)
        SELECT $1,a.season_id,a.match_id,a.starts_at,a.ends_at,a.pitch_id,a.referee_team_id FROM schedule_assignments a JOIN matches m ON m.id=a.match_id WHERE a.schedule_version_id=$2 AND m.status<>'POSTPONED'`, [v.id, base]);
      await this.permissions.audit(c, identity.userId, 'SCHEDULE_DRAFT_CREATED', 'season', seasonId, null, { versionId: v.id, versionNo: no, baseVersionId: base }, reason, requestId);
      return { id: v.id, versionNo: no, status: 'DRAFT', baseVersionId: base };
    });
  }

  async list(identity: Identity, seasonId: string) {
    await this.authorize(identity, seasonId, true);
    const rows = (await this.store.pool.query(`SELECT v.id,v.version_no,v.status,v.published_at,v.reason,v.base_version_id,v.created_at,(SELECT count(*)::int FROM schedule_assignments a WHERE a.schedule_version_id=v.id) AS assigned,
      (s.published_schedule_id=v.id) AS current FROM schedule_versions v JOIN seasons s ON s.id=v.season_id WHERE v.season_id=$1 ORDER BY v.version_no DESC`, [seasonId])).rows;
    return { versions: rows.map(r => ({ id: r.id, versionNo: r.version_no, status: r.status, publishedAt: r.published_at, reason: r.reason, baseVersionId: r.base_version_id, createdAt: r.created_at, assigned: r.assigned, current: r.current })) };
  }

  async detail(identity: Identity, seasonId: string, versionId: string) {
    await this.authorize(identity, seasonId, true); uuid(versionId);
    const c = this.store.pool; const season = await this.season(c, seasonId); const v = await this.version(c, seasonId, versionId);
    const { ctx, assignments } = await this.context(c, season, versionId);
    const violations = validateSchedule(ctx, assignments, { complete: ['DRAFT', 'VALIDATED'].includes(v.status) });
    const names = await this.matchNames(c, seasonId);
    const byMatch = new Map(assignments.map(a => [a.matchId, a]));
    const pitchNames = new Map((await c.query('SELECT p.id,p.name||\' – \'||ve.name AS name FROM pitches p JOIN venues ve ON ve.id=p.venue_id WHERE ve.organization_id=$1', [season.organization_id])).rows.map(r => [r.id, r.name]));
    const crewNames = new Map((await c.query('SELECT id,name FROM referee_teams WHERE organization_id=$1', [season.organization_id])).rows.map(r => [r.id, r.name]));
    // P21.U5: referees' answers that still match the assignment (same kick-off and crew) in this version.
    const answers = new Map<string, Row[]>();
    for (const r of (await c.query(`SELECT rr.match_id,rr.decision,rr.reason,u.display_name FROM referee_responses rr JOIN schedule_assignments sa ON sa.match_id=rr.match_id AND sa.schedule_version_id=$1
      AND sa.starts_at=rr.starts_at AND sa.referee_team_id=rr.referee_team_id JOIN users u ON u.id=rr.user_id ORDER BY u.display_name`, [versionId])).rows) answers.set(r.match_id, [...(answers.get(r.match_id) ?? []), { referee: r.display_name, decision: r.decision, reason: r.reason }]);
    return {
      version: { id: v.id, versionNo: v.version_no, status: v.status, publishedAt: v.published_at, baseVersionId: v.base_version_id, inputHash: v.input_hash, validatedAt: v.validated_at },
      config: ctx.config,
      matches: [...ctx.matches.values()].map(m => { const a = byMatch.get(m.id); return { id: m.id, round: m.round, status: m.status, label: m.label ?? null, ...names.get(m.id),
        assignment: a ? { startsAt: iso(a.startsAt), endsAt: iso(a.endsAt), pitchId: a.pitchId, pitch: pitchNames.get(a.pitchId) ?? '', refereeTeamId: a.refereeTeamId, refereeTeam: crewNames.get(a.refereeTeamId) ?? '' } : null, refereeResponses: answers.get(m.id) ?? [] }; }),
      violations, valid: !hasErrors(violations),
    };
  }

  private async matchNames(c: Q, seasonId: string) {
    const rows = (await c.query(`SELECT m.id,hs.resolved_team_id AS home_id,aws.resolved_team_id AS away_id,COALESCE(ht.snapshot->>'name',CASE hs.source_kind WHEN 'GROUP_RANK' THEN 'Hạng '||hs.source_rank||' bảng '||hg.name ELSE 'Thắng/Thua '||COALESCE(hm.label,'') END) AS home,
      COALESCE(at.snapshot->>'name',CASE aws.source_kind WHEN 'GROUP_RANK' THEN 'Hạng '||aws.source_rank||' bảng '||ag.name ELSE 'Thắng/Thua '||COALESCE(am.label,'') END) AS away
      FROM matches m JOIN match_slots hs ON hs.match_id=m.id AND hs.side='HOME' JOIN match_slots aws ON aws.match_id=m.id AND aws.side='AWAY'
      LEFT JOIN season_teams ht ON ht.id=hs.resolved_team_id LEFT JOIN season_teams at ON at.id=aws.resolved_team_id
      LEFT JOIN groups hg ON hg.id=hs.source_group_id LEFT JOIN groups ag ON ag.id=aws.source_group_id LEFT JOIN matches hm ON hm.id=hs.source_match_id LEFT JOIN matches am ON am.id=aws.source_match_id
      WHERE m.season_id=$1 AND m.draw_id IS NOT NULL`, [seasonId])).rows;
    return new Map(rows.map(r => [r.id as string, { home: r.home as string, away: r.away as string, homeTeamId: (r.home_id ?? null) as string | null, awayTeamId: (r.away_id ?? null) as string | null }]));
  }

  /** Writes one assignment. The validator runs against the draft snapshot first; on any hard violation nothing is written (the old schedule is kept). */
  async assign(identity: Identity, seasonId: string, versionId: string, matchId: string, input: unknown, requestId: string, outer?: PoolClient) {
    await this.authorize(identity, seasonId); uuid(versionId); uuid(matchId);
    const b = object(input, ['startsAt', 'pitchId', 'refereeTeamId', 'reason']);
    const startsAt = instant(b.startsAt, 'startsAt'); const pitchId = uuid(b.pitchId); const refereeTeamId = uuid(b.refereeTeamId);
    const reason = b.reason === undefined ? 'Manual assignment' : string(b.reason, 'reason', 3, 300).trim();
    return this.tx(outer, async c => {
      await c.query("SELECT pg_advisory_xact_lock(hashtextextended('season-schedule:'||$1,0))", [seasonId]);
      const season = await this.season(c, seasonId, true); const v = await this.version(c, seasonId, versionId, true); this.editable(v);
      const { ctx, assignments } = await this.context(c, season, versionId);
      const endsAt = startsAt + ctx.config.durationMinutes * 60_000;
      const next: Assignment = { matchId, startsAt, endsAt, pitchId, refereeTeamId };
      const before = assignments.find(a => a.matchId === matchId) ?? null;
      const violations = validateSchedule(ctx, [...assignments.filter(a => a.matchId !== matchId), next], { only: matchId });
      if (hasErrors(violations)) this.fail(violations);
      await c.query(`INSERT INTO schedule_assignments(schedule_version_id,season_id,match_id,starts_at,ends_at,pitch_id,referee_team_id) VALUES($1,$2,$3,$4,$5,$6,$7)
        ON CONFLICT(schedule_version_id,match_id) DO UPDATE SET starts_at=EXCLUDED.starts_at,ends_at=EXCLUDED.ends_at,pitch_id=EXCLUDED.pitch_id,referee_team_id=EXCLUDED.referee_team_id`, [versionId, seasonId, matchId, iso(startsAt), iso(endsAt), pitchId, refereeTeamId]);
      await c.query("UPDATE schedule_versions SET status='DRAFT',validated_hash=NULL,validated_at=NULL WHERE id=$1", [versionId]);
      await this.permissions.audit(c, identity.userId, before ? 'SCHEDULE_ASSIGNMENT_CHANGED' : 'SCHEDULE_ASSIGNMENT_SET', 'match', matchId, before && { startsAt: iso(before.startsAt), pitchId: before.pitchId, refereeTeamId: before.refereeTeamId }, { versionId, startsAt: iso(startsAt), pitchId, refereeTeamId }, reason, requestId);
      return { matchId, startsAt: iso(startsAt), endsAt: iso(endsAt), pitchId, refereeTeamId, warnings: violations.filter(x => x.severity === 'WARNING') };
    });
  }

  async unassign(identity: Identity, seasonId: string, versionId: string, matchId: string, requestId: string) {
    await this.authorize(identity, seasonId); uuid(versionId); uuid(matchId);
    return this.store.transaction(async c => {
      await c.query("SELECT pg_advisory_xact_lock(hashtextextended('season-schedule:'||$1,0))", [seasonId]);
      const season = await this.season(c, seasonId, true); const v = await this.version(c, seasonId, versionId, true); this.editable(v);
      const { ctx } = await this.context(c, season, versionId);
      if (ctx.locked.has(matchId)) throw conflict('LOCKED_MATCH', 'Started or played matches cannot be unscheduled');
      const done = await c.query('DELETE FROM schedule_assignments WHERE schedule_version_id=$1 AND match_id=$2', [versionId, matchId]);
      await c.query("UPDATE schedule_versions SET status='DRAFT',validated_hash=NULL,validated_at=NULL WHERE id=$1", [versionId]);
      if (done.rowCount) await this.permissions.audit(c, identity.userId, 'SCHEDULE_ASSIGNMENT_REMOVED', 'match', matchId, { versionId }, null, 'Assignment removed from draft', requestId);
      return { matchId, removed: done.rowCount === 1 };
    });
  }

  /** Greedy baseline over still-unassigned matches (P15 replaces it with CP-SAT). Output is re-verified by the same validator before writing. */
  async auto(identity: Identity, seasonId: string, versionId: string, input: unknown, requestId: string) {
    await this.authorize(identity, seasonId); uuid(versionId);
    const b = object(input ?? {}, ['from', 'days', 'dayStart', 'dayEnd', 'stepMinutes', 'pitchIds', 'refereeTeamIds']);
    const time = (v: unknown, def: number, field: string) => { if (v === undefined) return def; const m = /^(\d{2}):(\d{2})$/.exec(String(v)); if (!m || +m[1] > 23 || +m[2] > 59) throw invalid(field, 'HH:MM'); return +m[1] * 60 + +m[2]; };
    const dayStart = time(b.dayStart, 480, 'dayStart'); const dayEnd = time(b.dayEnd, 1260, 'dayEnd');
    const step = b.stepMinutes === undefined ? 30 : b.stepMinutes; const days = b.days === undefined ? 120 : b.days;
    if (typeof step !== 'number' || !Number.isInteger(step) || step < 15 || step > 240) throw invalid('stepMinutes', '15–240');
    if (typeof days !== 'number' || !Number.isInteger(days) || days < 1 || days > 366) throw invalid('days', '1–366');
    if (dayStart >= dayEnd) throw invalid('dayEnd', 'Must be after dayStart');
    return this.store.transaction(async c => {
      await c.query("SELECT pg_advisory_xact_lock(hashtextextended('season-schedule:'||$1,0))", [seasonId]);
      const season = await this.season(c, seasonId, true); const v = await this.version(c, seasonId, versionId, true); this.editable(v);
      const { ctx, assignments } = await this.context(c, season, versionId);
      const only = (v: unknown, field: string, known: Map<string, unknown>) => {
        if (v === undefined) return null;
        if (!Array.isArray(v) || v.length > 50) throw invalid(field, 'List of ids required');
        const ids = v.map(x => uuid(x)); if (ids.some(x => !known.has(x))) throw invalid(field, 'Unknown resource'); return ids;
      };
      const wantPitches = only(b.pitchIds, 'pitchIds', ctx.pitches); const wantCrews = only(b.refereeTeamIds, 'refereeTeamIds', ctx.refereeTeams);
      const pitchIds = [...ctx.pitches].filter(([id, p]) => p.active && (!wantPitches || wantPitches.includes(id))).map(([id]) => id).sort();
      const refereeTeamIds = [...ctx.refereeTeams].filter(([id, m]) => m.length && (!wantCrews || wantCrews.includes(id))).map(([id]) => id).sort();
      if (!pitchIds.length || !refereeTeamIds.length) throw conflict('NO_RESOURCES', 'Register at least one active pitch and one referee crew first');
      const from = b.from === undefined ? Math.max(Date.now(), ctx.window.start) : instant(b.from, 'from');
      const result = autoAssign(ctx, assignments, { fromMs: from, days, dayStartMinute: dayStart, dayEndMinute: dayEnd, stepMinutes: step, tzOffsetMinutes: 420, pitchIds, refereeTeamIds });
      const check = validateSchedule(ctx, [...assignments, ...result.added]);
      if (hasErrors(check)) this.fail(check); // defensive: the baseline must never emit an invalid plan
      for (const a of result.added) await c.query('INSERT INTO schedule_assignments(schedule_version_id,season_id,match_id,starts_at,ends_at,pitch_id,referee_team_id) VALUES($1,$2,$3,$4,$5,$6,$7)', [versionId, seasonId, a.matchId, iso(a.startsAt), iso(a.endsAt), a.pitchId, a.refereeTeamId]);
      if (result.added.length) await c.query("UPDATE schedule_versions SET status='DRAFT',validated_hash=NULL,validated_at=NULL WHERE id=$1", [versionId]);
      await this.permissions.audit(c, identity.userId, 'SCHEDULE_AUTO_ASSIGNED', 'season', seasonId, null, { versionId, assigned: result.added.length, unassigned: result.unassigned.length, algorithm: 'greedy-v1' }, 'Baseline assignment', requestId);
      return { assigned: result.added.length, unassigned: result.unassigned };
    });
  }

  /** P21.S1: season calendar (match days, fixed start slots, max matches/day, one round per week). Not part of the locked rules. */
  async getCalendar(identity: Identity, seasonId: string) {
    await this.authorize(identity, seasonId, true);
    const s = await this.season(this.store.pool, seasonId);
    const rule = (await this.store.pool.query('SELECT rules_json FROM rule_versions WHERE season_id=$1 ORDER BY version_no DESC LIMIT 1', [seasonId])).rows[0]?.rules_json ?? {};
    const duration = rule.scheduling?.matchMinutes ?? (rule.match?.halves ?? 2) * (rule.match?.halfMinutes ?? 45) + 15;
    return { config: s.schedule_config ?? null, matchMinutes: duration, timezone: 'Asia/Ho_Chi_Minh' };
  }

  async setCalendar(identity: Identity, seasonId: string, input: unknown, requestId: string) {
    await this.authorize(identity, seasonId);
    const b = object(input, ['config', 'reason']); const reason = string(b.reason, 'reason', 3, 300).trim();
    return this.store.transaction(async c => {
      await c.query("SELECT pg_advisory_xact_lock(hashtextextended('season-schedule:'||$1,0))", [seasonId]);
      const season = await this.season(c, seasonId, true);
      if (['COMPLETED', 'ARCHIVED', 'CANCELLED'].includes(season.status)) throw conflict('SEASON_CLOSED', 'The season is closed');
      const rule = (await c.query('SELECT rules_json FROM rule_versions WHERE season_id=$1 ORDER BY version_no DESC LIMIT 1', [seasonId])).rows[0]?.rules_json ?? {};
      const duration = rule.scheduling?.matchMinutes ?? (rule.match?.halves ?? 2) * (rule.match?.halfMinutes ?? 45) + 15;
      const next = b.config === null ? null : parseCalendar(b.config, duration);
      await c.query('UPDATE seasons SET schedule_config=$2 WHERE id=$1', [seasonId, next === null ? null : JSON.stringify(next)]);
      await this.permissions.audit(c, identity.userId, 'SCHEDULE_CONFIG_UPDATED', 'season', seasonId, season.schedule_config ?? null, next, reason, requestId);
      return { config: next, matchMinutes: duration };
    });
  }

  async validate(identity: Identity, seasonId: string, versionId: string, requestId: string, outer?: PoolClient) {
    await this.authorize(identity, seasonId); uuid(versionId);
    return this.tx(outer, async c => {
      await c.query("SELECT pg_advisory_xact_lock(hashtextextended('season-schedule:'||$1,0))", [seasonId]);
      const season = await this.season(c, seasonId, true); const v = await this.version(c, seasonId, versionId, true); this.editable(v);
      const { ctx, assignments, hash } = await this.context(c, season, versionId);
      const violations = validateSchedule(ctx, assignments, { complete: true }); const ok = !hasErrors(violations);
      await c.query('UPDATE schedule_versions SET status=$2,validated_hash=$3,validated_at=$4,input_hash=$5 WHERE id=$1', [versionId, ok ? 'VALIDATED' : 'DRAFT', ok ? hash : null, ok ? new Date().toISOString() : null, hash]);
      await this.permissions.audit(c, identity.userId, 'SCHEDULE_VALIDATED', 'season', seasonId, null, { versionId, valid: ok, errors: violations.filter(x => x.severity === 'ERROR').length }, 'Schedule validation', requestId);
      return { valid: ok, status: ok ? 'VALIDATED' : 'DRAFT', inputHash: hash, violations };
    });
  }

  /** P22.08: name the occupant that blocked a publication (customer booking, maintenance or another season's match) so the organizer can act.
   * Read outside the aborted transaction; the blocking row is committed. Contacts are never included. */
  private async clash(cur: { kind: string; resource: string; matchId: string; from: number; to: number } | null) {
    const generic = 'A pitch, team or referee was taken by another schedule or a customer booking; the previous schedule stays in force';
    if (!cur) return conflict('RESOURCE_CONFLICT', generic);
    const hit = (await this.store.pool.query(`SELECT CASE WHEN r.booking_id IS NOT NULL THEN 'BOOKING' WHEN r.block_id IS NOT NULL THEN 'MAINTENANCE' ELSE 'MATCH' END AS kind,b.code,r.starts_at,r.ends_at,p.name AS pitch
      FROM resource_reservations r LEFT JOIN bookings b ON b.id=r.booking_id LEFT JOIN resources x ON x.id=r.resource_id LEFT JOIN pitches p ON p.id=x.pitch_id
      WHERE r.resource_id=$1 AND r.active AND r.starts_at<$3 AND r.ends_at>$2 ORDER BY r.starts_at LIMIT 1`, [cur.resource, iso(cur.from), iso(cur.to)])).rows[0];
    const m = (await this.store.pool.query(`SELECT COALESCE(ht.name,'?') AS home,COALESCE(at.name,'?') AS away FROM match_slots hs JOIN match_slots aws ON aws.match_id=hs.match_id AND aws.side='AWAY'
      LEFT JOIN season_teams h ON h.id=hs.resolved_team_id LEFT JOIN teams ht ON ht.id=h.team_id LEFT JOIN season_teams a ON a.id=aws.resolved_team_id LEFT JOIN teams at ON at.id=a.team_id
      WHERE hs.match_id=$1 AND hs.side='HOME'`, [cur.matchId])).rows[0];
    if (!hit) return conflict('RESOURCE_CONFLICT', generic);
    return conflict('RESOURCE_CONFLICT', `The ${cur.kind.toLowerCase()} of ${m?.home ?? '?'} – ${m?.away ?? '?'} is taken by ${hit.kind === 'BOOKING' ? `customer booking ${hit.code}` : hit.kind === 'MAINTENANCE' ? 'a maintenance block' : 'another published match'}; the previous schedule stays in force`,
      { conflict: [hit.kind, cur.kind, hit.code ?? '', new Date(hit.starts_at).toISOString(), new Date(hit.ends_at).toISOString(), hit.pitch ?? '', `${m?.home ?? '?'} – ${m?.away ?? '?'}`, cur.matchId] });
  }

  async publish(identity: Identity, seasonId: string, versionId: string, input: unknown, requestId: string, outer?: PoolClient) {
    await this.authorize(identity, seasonId); uuid(versionId);
    const reason = string(object(input, ['reason']).reason, 'reason', 3, 300).trim();
    return this.tx(outer, async c => {
      await c.query("SELECT pg_advisory_xact_lock(hashtextextended('season-schedule:'||$1,0))", [seasonId]);
      const season = await this.season(c, seasonId, true); const v = await this.version(c, seasonId, versionId, true);
      if (v.status === 'PUBLISHED') throw conflict('ALREADY_PUBLISHED', 'This version is already published');
      this.editable(v);
      if ((v.base_version_id ?? null) !== (season.published_schedule_id ?? null)) throw conflict('STALE_SCHEDULE', 'Another schedule was published after this draft was created; create a new draft');
      const { ctx, assignments, hash } = await this.context(c, season, versionId);
      if (v.validated_hash !== hash) throw conflict('NOT_VALIDATED', 'Inputs changed since the last validation; validate the draft again');
      const violations = validateSchedule(ctx, assignments, { complete: true });
      if (hasErrors(violations)) this.fail(violations);
      await c.query('SELECT expire_stale_booking_holds()'); // EX-03: stale customer holds never block a publication
      // Release the previous version's reservations, then take the new ones; the DB exclusion constraint settles any race with another season sharing a resource.
      if (season.published_schedule_id) await c.query('UPDATE resource_reservations SET active=false WHERE assignment_id IN (SELECT id FROM schedule_assignments WHERE schedule_version_id=$1)', [season.published_schedule_id]);
      const rest = ctx.config.restMinutes * 60_000; const buffer = ctx.config.bufferMinutes * 60_000;
      const rows = (await c.query(`SELECT a.id,a.match_id,hst.team_id AS ht,ast.team_id AS at FROM schedule_assignments a JOIN match_slots hs ON hs.match_id=a.match_id AND hs.side='HOME' JOIN match_slots aws ON aws.match_id=a.match_id AND aws.side='AWAY'
        LEFT JOIN season_teams hst ON hst.id=hs.resolved_team_id LEFT JOIN season_teams ast ON ast.id=aws.resolved_team_id WHERE a.schedule_version_id=$1`, [versionId])).rows;
      const byMatch = new Map(assignments.map(a => [a.matchId, a]));
      let cur: { kind: string; resource: string; matchId: string; from: number; to: number } | null = null; // P22.08: which reservation clashed
      try {
        for (const r of rows) {
          const a = byMatch.get(r.match_id)!; const reserve = async (kind: 'PITCH' | 'TEAM' | 'REFEREE', id: string, to: number) => {
            const resource = await this.resources.resourceId(c, kind, id); cur = { kind, resource, matchId: r.match_id, from: a.startsAt, to };
            return c.query('INSERT INTO resource_reservations(resource_id,assignment_id,starts_at,ends_at) VALUES($1,$2,$3,$4)', [resource, r.id, iso(a.startsAt), iso(to)]);
          };
          await reserve('PITCH', a.pitchId, a.endsAt + buffer);
          for (const t of [r.ht, r.at].filter(Boolean)) await reserve('TEAM', t, a.endsAt + rest);
          const crew = (ctx.refereeTeams.get(a.refereeTeamId) ?? []).filter(m => m.startsAt <= a.startsAt && (m.endsAt === null || m.endsAt >= a.endsAt));
          for (const m of crew) await reserve('REFEREE', m.refereeId, a.endsAt);
        }
      } catch (e) {
        if ((e as { code?: string }).code === '23P01') throw await this.clash(cur);
        throw e;
      }
      // FR-16/FR-30: matches whose time or pitch differ from the schedule in force (all of them on a first publication) drive the follower notifications.
      const changed = (await c.query(`SELECT n.match_id FROM schedule_assignments n LEFT JOIN schedule_assignments o ON o.schedule_version_id=$2 AND o.match_id=n.match_id
        WHERE n.schedule_version_id=$1 AND (o.id IS NULL OR o.starts_at<>n.starts_at OR o.pitch_id<>n.pitch_id) ORDER BY n.match_id`, [versionId, season.published_schedule_id ?? null])).rows.map(r => r.match_id as string);
      await c.query("UPDATE schedule_versions SET status='PUBLISHED',published_at=now(),reason=$2,validated_hash=$3 WHERE id=$1", [versionId, reason, hash]);
      await c.query("UPDATE seasons SET published_schedule_id=$2 WHERE id=$1", [seasonId, versionId]);
      await c.query("UPDATE matches SET status='SCHEDULED' WHERE id IN (SELECT match_id FROM schedule_assignments WHERE schedule_version_id=$1) AND status IN ('DRAFT','POSTPONED')", [versionId]);
      const seq = (await c.query("SELECT COALESCE(max(sequence),0)+1 AS n FROM outbox_events WHERE aggregate_type='SEASON_SCHEDULE' AND aggregate_id=$1", [seasonId])).rows[0].n;
      await c.query("INSERT INTO outbox_events(aggregate_type,aggregate_id,aggregate_version,sequence,event_type,payload,visibility) VALUES('SEASON_SCHEDULE',$1,$2,$3,'SCHEDULE_PUBLISHED',$4,'PUBLIC')", [seasonId, v.version_no, seq, JSON.stringify({ versionId, versionNo: v.version_no, matches: assignments.length, republished: Boolean(season.published_schedule_id), changedMatchIds: changed })]);
      await this.permissions.audit(c, identity.userId, v.base_version_id ? 'SCHEDULE_REPUBLISHED' : 'SCHEDULE_PUBLISHED', 'season', seasonId, { versionId: season.published_schedule_id }, { versionId, versionNo: v.version_no, matches: assignments.length }, reason, requestId);
      return { id: versionId, versionNo: v.version_no, status: 'PUBLISHED', matches: assignments.length };
    });
  }

  async discard(identity: Identity, seasonId: string, versionId: string, requestId: string) {
    await this.authorize(identity, seasonId); uuid(versionId);
    return this.store.transaction(async c => {
      await c.query("SELECT pg_advisory_xact_lock(hashtextextended('season-schedule:'||$1,0))", [seasonId]);
      await this.season(c, seasonId, true); const v = await this.version(c, seasonId, versionId, true); this.editable(v);
      await c.query('DELETE FROM schedule_assignments WHERE schedule_version_id=$1', [versionId]);
      await c.query('DELETE FROM schedule_versions WHERE id=$1', [versionId]);
      await this.permissions.audit(c, identity.userId, 'SCHEDULE_DRAFT_DISCARDED', 'season', seasonId, { versionId, versionNo: v.version_no }, null, 'Draft discarded', requestId);
      return { discarded: true };
    });
  }

  /** Runs inside the caller's transaction when given (reschedule composes create → assign → validate → publish atomically). */
  private tx<T>(outer: PoolClient | undefined, run: (c: PoolClient) => Promise<T>): Promise<T> { return outer ? run(outer) : this.store.transaction(run); }

  /**
   * P21.U5: move one published (or postponed) match to a new time/pitch in a single step. It builds a new schedule version from the one in force,
   * so every rule (pitch/team/referee overlap, rest, season window, bookings) and the follower/team/referee notifications are the publication's own.
   * Any violation rolls the whole thing back; the schedule in force is untouched.
   */
  async reschedule(identity: Identity, seasonId: string, matchId: string, input: unknown, requestId: string) {
    await this.authorize(identity, seasonId); uuid(matchId);
    const b = object(input, ['startsAt', 'pitchId', 'refereeTeamId', 'reason']);
    const reason = string(b.reason, 'reason', 3, 300).trim();
    return this.store.transaction(async c => {
      await c.query("SELECT pg_advisory_xact_lock(hashtextextended('season-schedule:'||$1,0))", [seasonId]);
      const season = await this.season(c, seasonId, true);
      if (!season.published_schedule_id) throw conflict('NOT_PUBLISHED', 'Publish a schedule before moving matches');
      const m = (await c.query('SELECT status FROM matches WHERE id=$1 AND season_id=$2', [matchId, seasonId])).rows[0];
      if (!m) throw new AuthError('NOT_FOUND', 'Match not found', 404);
      if (!['SCHEDULED', 'POSTPONED'].includes(m.status)) throw conflict('MATCH_NOT_MOVABLE', 'Only scheduled or postponed matches can be moved');
      const old = (await c.query('SELECT referee_team_id FROM schedule_assignments WHERE schedule_version_id=$1 AND match_id=$2', [season.published_schedule_id, matchId])).rows[0];
      const refereeTeamId = b.refereeTeamId ?? old?.referee_team_id;
      if (!refereeTeamId) throw invalid('refereeTeamId', 'Required');
      const draft = await this.create(identity, seasonId, { reason: `Dời trận: ${reason}` }, requestId, c);
      const moved = await this.assign(identity, seasonId, draft.id, matchId, { startsAt: b.startsAt, pitchId: b.pitchId, refereeTeamId, reason }, requestId, c);
      const check = await this.validate(identity, seasonId, draft.id, requestId, c);
      if (!check.valid) this.fail(check.violations);
      await this.publish(identity, seasonId, draft.id, { reason: `Dời trận: ${reason}` }, requestId, c);
      return { matchId, versionId: draft.id, versionNo: draft.versionNo, startsAt: moved.startsAt, endsAt: moved.endsAt, pitchId: moved.pitchId, refereeTeamId, warnings: moved.warnings };
    });
  }

  /** Postponement only changes the match status and frees its slot; it never records a result or forfeit (BR / TC-22). */
  async postpone(identity: Identity, seasonId: string, matchId: string, input: unknown, requestId: string) {
    await this.authorize(identity, seasonId); uuid(matchId);
    const reason = string(object(input, ['reason']).reason, 'reason', 3, 300).trim();
    return this.store.transaction(async c => {
      await c.query("SELECT pg_advisory_xact_lock(hashtextextended('season-schedule:'||$1,0))", [seasonId]);
      const season = await this.season(c, seasonId, true);
      const m = (await c.query('SELECT id,status,version FROM matches WHERE id=$1 AND season_id=$2 FOR UPDATE', [matchId, seasonId])).rows[0];
      if (!m) throw new AuthError('NOT_FOUND', 'Match not found', 404);
      if (m.status !== 'SCHEDULED') throw conflict('MATCH_NOT_POSTPONABLE', 'Only scheduled matches can be postponed');
      await c.query("UPDATE matches SET status='POSTPONED' WHERE id=$1", [matchId]);
      if (season.published_schedule_id) await c.query('UPDATE resource_reservations SET active=false WHERE assignment_id IN (SELECT id FROM schedule_assignments WHERE schedule_version_id=$1 AND match_id=$2)', [season.published_schedule_id, matchId]);
      const seq = (await c.query("SELECT COALESCE(max(sequence),0)+1 AS n FROM outbox_events WHERE aggregate_type='MATCH' AND aggregate_id=$1", [matchId])).rows[0].n;
      await c.query("INSERT INTO outbox_events(aggregate_type,aggregate_id,aggregate_version,sequence,event_type,payload,visibility) VALUES('MATCH',$1,$2,$3,'MATCH_POSTPONED',$4,'PUBLIC')", [matchId, m.version + 1, seq, JSON.stringify({ seasonId, reason })]);
      await this.permissions.audit(c, identity.userId, 'MATCH_POSTPONED', 'match', matchId, { status: 'SCHEDULED' }, { status: 'POSTPONED' }, reason, requestId);
      return { matchId, status: 'POSTPONED' };
    });
  }

  /** Public view: only the published version, never drafts. */
  async publicSchedule(slug: string) {
    const season = (await this.store.pool.query('SELECT id,name,published_schedule_id FROM seasons WHERE slug=$1 AND is_public', [string(slug, 'slug', 3, 80)])).rows[0];
    if (!season || !season.published_schedule_id) throw new AuthError('NOT_FOUND', 'Schedule not published', 404);
    const names = await this.matchNames(this.store.pool, season.id);
    const rows = (await this.store.pool.query(`SELECT m.id,m.round_no,m.status,m.label,g.name AS group_name,a.starts_at,a.ends_at,p.name||' – '||v.name AS pitch FROM schedule_assignments a JOIN matches m ON m.id=a.match_id
      JOIN pitches p ON p.id=a.pitch_id JOIN venues v ON v.id=p.venue_id LEFT JOIN groups g ON g.id=m.group_id WHERE a.schedule_version_id=$1 ORDER BY a.starts_at,m.id`, [season.published_schedule_id])).rows;
    const version = (await this.store.pool.query('SELECT version_no,published_at FROM schedule_versions WHERE id=$1', [season.published_schedule_id])).rows[0];
    return { season: season.name, versionNo: version.version_no, publishedAt: version.published_at,
      matches: rows.map(r => ({ id: r.id, round: r.round_no, label: r.label, group: r.group_name, status: r.status, startsAt: r.starts_at, endsAt: r.ends_at, pitch: r.pitch, ...names.get(r.id) })) };
  }
}
