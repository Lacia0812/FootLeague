import { Injectable } from '@nestjs/common';
import { createHash } from 'node:crypto';
import { PoolClient } from 'pg';
import { AuthStore } from '../auth/store';
import { Permissions } from '../auth/permissions';
import { Identity } from '../auth/sessions';
import { AuthError, object, string, uuid } from '../auth/input';
import { calculateStandings, Criterion, OfficialResult, resolveGroupAdvancement } from '../competition/engine';
import { MatchContext, MatchesService } from '../matches/matches.service';
import { Kick, MatchError, replay, Replay, shootoutState } from '../matches/timeline';

type Row = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any -- pg rows are untyped
const conflict = (code: string, message: string) => new AuthError(code, message, 409);
const invalid = (field: string, message: string) => new AuthError('INVALID_INPUT', 'Check the highlighted fields', 422, { [field]: [message] });

export interface ComputedResult { regular: { home: number; away: number }; extra: { home: number; away: number }; shootout: { home: number; away: number } | null; winnerTeamId: string | null; replay: Replay }

/** FR-22–27/37: report → confirm. Official data is only written here, in one transaction, under the season lock (NFR-04). */
@Injectable()
export class ResultsService {
  constructor(private readonly store: AuthStore, private readonly permissions: Permissions, private readonly matches: MatchesService) {}

  // ---------- computation (shared by report, confirm and aggregates) ----------
  async compute(c: PoolClient, ctx: MatchContext): Promise<{ result: ComputedResult; hash: string }> {
    const { events } = await this.matches.effective(c, ctx.match.id); const kicks = await this.matches.kicks(c, ctx.match.id);
    let r: Replay; try { r = replay(events, ctx.home, ctx.away, ctx.config); } catch (e) { if (e instanceof MatchError) throw new AuthError(e.code, e.message, 422); throw e; }
    const home = r.regular.home + r.extra.home; const away = r.regular.away + r.extra.away;
    let shootout: ComputedResult['shootout'] = null; let winner: string | null = home > away ? ctx.homeId : away > home ? ctx.awayId : null;
    if (kicks.length) { const so = shootoutState(kicks, ctx.homeId, ctx.awayId, kicks[0].teamId); shootout = { home: so.home, away: so.away }; if (home === away) winner = so.winnerTeamId; }
    const hash = createHash('sha256').update(JSON.stringify({ events: events.map(e => [e.id, e.type, e.teamId, e.playerId, e.relatedId, e.period, e.minute, e.added]), kicks: kicks.map((k: Kick) => [k.orderNo, k.teamId, k.playerId, k.scored]) })).digest('hex');
    return { result: { regular: r.regular, extra: r.extra, shootout, winnerTeamId: winner, replay: r }, hash };
  }

  private async season(c: PoolClient, seasonId: string) { return (await c.query('SELECT id,published_revision,organization_id,single_approver_reason FROM seasons WHERE id=$1 FOR UPDATE', [seasonId])).rows[0] as Row; }
  /** Re-checked inside the transaction after the season lock: a role revoked meanwhile can no longer write official data. */
  private recheck(c: PoolClient, identity: Identity, seasonId: string) { return this.permissions.authorize(identity, 'SEASON', seasonId, 'ORGANIZER', c); }
  private async organizer(identity: Identity, matchId: string) {
    uuid(matchId); const m = await this.matches.loadMatch(this.store.pool, matchId); await this.permissions.authorize(identity, 'SEASON', m.season_id, 'ORGANIZER'); return m;
  }

  // ---------- referee: submit report ----------
  async reportContext(identity: Identity, matchId: string) {
    uuid(matchId);
    await this.matches.assertOperator(identity, matchId);
    const { rows } = await this.store.pool.query(`
      SELECT CASE WHEN (SELECT status FROM match_reports WHERE match_id=$1 ORDER BY version_no DESC LIMIT 1)='RETURNED'
        THEN (SELECT reason FROM audit_logs WHERE object_type='match' AND object_id=$1 AND action='MATCH_REPORT_RETURNED' ORDER BY occurred_at DESC LIMIT 1)
        END AS "returnReason",
        (SELECT after_data->>'firstTeamId' FROM audit_logs WHERE object_type='match' AND object_id=$1 AND action='SHOOTOUT_STARTED' ORDER BY occurred_at DESC LIMIT 1) AS "firstTeamId"`, [matchId]);
    return rows[0];
  }

  async submitReport(identity: Identity, matchId: string, input: unknown, requestId: string) {
    uuid(matchId); const b = object(input, ['notes', 'expectedLiveVersion']);
    const notes = b.notes === undefined ? '' : string(b.notes, 'notes', 0, 2000);
    if (typeof b.expectedLiveVersion !== 'number') throw invalid('expectedLiveVersion', 'Required');
    await this.matches.assertOperator(identity, matchId);
    return this.store.transaction(async c => {
      const ctx = await this.matches.context(c, matchId, true); const m = ctx.match;
      if (m.live_version !== b.expectedLiveVersion) throw conflict('STALE_MATCH_VERSION', 'The match changed; reload before submitting');
      if (m.status !== 'FINISHED') throw conflict('MATCH_NOT_FINISHED', 'Only a finished match can be reported');
      const { result, hash } = await this.compute(c, ctx);
      if (ctx.decisive && !result.winnerTeamId) throw new AuthError('TIE_UNRESOLVED', 'A knockout match needs a winner (extra time or shootout)', 422);
      const no = Number((await c.query('SELECT COALESCE(max(version_no),0)+1 AS n FROM match_reports WHERE match_id=$1', [matchId])).rows[0].n);
      const body = { notes, score: { regular: result.regular, extra: result.extra, shootout: result.shootout }, winnerTeamId: result.winnerTeamId, alerts: result.replay.alerts,
        dismissals: [...result.replay.players].filter(([, t]) => t.sentOff).map(([id, t]) => ({ playerId: id, reason: t.sentOff })) };
      const rep = (await c.query('INSERT INTO match_reports(match_id,version_no,submitted_by,body,event_revision_hash) VALUES($1,$2,$3,$4,$5) RETURNING id', [matchId, no, identity.userId, JSON.stringify(body), hash])).rows[0];
      await c.query("UPDATE matches SET status='SUBMITTED',live_version=live_version+1 WHERE id=$1", [matchId]);
      await c.query("INSERT INTO outbox_events(aggregate_type,aggregate_id,aggregate_version,sequence,event_type,payload,visibility) VALUES('MATCH_LIVE',$1,$2,$3,'MATCH_REPORT_SUBMITTED',$4,'PRIVATE')", [matchId, m.live_version + 1, m.live_version + 1, JSON.stringify({ matchId, reportId: rep.id })]);
      await this.permissions.audit(c, identity.userId, 'MATCH_REPORT_SUBMITTED', 'match', matchId, null, { reportId: rep.id, versionNo: no, score: body.score }, 'Referee report submitted', requestId);
      return { reportId: rep.id, versionNo: no, status: 'SUBMITTED', provisional: true, ...body };
    });
  }

  async returnReport(identity: Identity, matchId: string, input: unknown, requestId: string) {
    const m0 = await this.organizer(identity, matchId); const b = object(input, ['reportId', 'reason']); const reportId = uuid(b.reportId); const reason = string(b.reason, 'reason', 3, 300).trim();
    return this.store.transaction(async c => {
      await this.season(c, m0.season_id); await this.recheck(c, identity, m0.season_id); const m = await this.matches.loadMatch(c, matchId, true);
      const rep = (await c.query('SELECT id,status FROM match_reports WHERE id=$1 AND match_id=$2 FOR UPDATE', [reportId, matchId])).rows[0];
      if (!rep) throw new AuthError('NOT_FOUND', 'Report not found', 404);
      if (m.status !== 'SUBMITTED' || rep.status !== 'SUBMITTED') throw conflict('INVALID_STATE', 'Only a submitted report can be returned');
      await c.query("UPDATE match_reports SET status='RETURNED' WHERE id=$1", [reportId]);
      await c.query("UPDATE matches SET status='FINISHED',live_version=live_version+1 WHERE id=$1", [matchId]);
      await this.permissions.audit(c, identity.userId, 'MATCH_REPORT_RETURNED', 'match', matchId, { reportId }, { status: 'FINISHED' }, reason, requestId);
      return { returned: true };
    });
  }

  // ---------- organizer: confirm ----------
  async confirm(identity: Identity, matchId: string, input: unknown, requestId: string) {
    const m0 = await this.organizer(identity, matchId); const b = object(input, ['reportId', 'reason']); const reportId = uuid(b.reportId);
    const reason = b.reason === undefined ? 'Result confirmed' : string(b.reason, 'reason', 3, 300).trim();
    return this.store.transaction(async c => {
      const season = await this.season(c, m0.season_id); // lock order: season -> match -> aggregates
      await this.recheck(c, identity, m0.season_id);
      const ctx = await this.matches.context(c, matchId, true); const m = ctx.match;
      const rep = (await c.query('SELECT * FROM match_reports WHERE id=$1 AND match_id=$2 FOR UPDATE', [reportId, matchId])).rows[0];
      if (!rep) throw new AuthError('NOT_FOUND', 'Report not found', 404);
      if (m.status === 'CONFIRMED' && rep.status === 'APPROVED') { // repeated confirmation: nothing is added a second time
        const done = (await c.query('SELECT id,version_no,published_revision,report_id FROM result_revisions WHERE id=$1', [m.confirmed_revision_id])).rows[0];
        // After a reopen, an older approved report is not the official one: a stale retry must not be told "unchanged".
        if (done.report_id !== rep.id) throw conflict('REPORT_SUPERSEDED', 'This report is no longer the confirmed one; reload the match');
        return { unchanged: true, resultRevisionId: done.id, versionNo: done.version_no, publishedRevision: done.published_revision };
      }
      if (m.status !== 'SUBMITTED' || rep.status !== 'SUBMITTED') throw conflict('INVALID_STATE', 'Only a submitted report can be confirmed');
      // Default: two people (submitter ≠ approver). A season-level admin exception (SRS 3.2) allows one person; the result is marked for good.
      const single = rep.submitted_by === identity.userId;
      if (single && !season.single_approver_reason) throw new AuthError('SELF_APPROVAL', 'The person who submitted the report cannot confirm it', 403);
      const { result, hash } = await this.compute(c, ctx);
      if (hash !== rep.event_revision_hash) throw conflict('STALE_REPORT', 'Events changed after the report was submitted; return it for a new report');
      if (ctx.decisive && !result.winnerTeamId) throw new AuthError('TIE_UNRESOLVED', 'A knockout match needs a winner', 422);
      const rev = await this.nextRevision(c, season);
      const res = await this.insertResult(c, m, rep.id, result, 'PLAYED', hash, identity.userId, reason, rev, null, single);
      await c.query("UPDATE match_reports SET status='APPROVED' WHERE id=$1", [reportId]);
      await c.query("UPDATE matches SET status='CONFIRMED',confirmed_revision_id=$2,live_version=live_version+1 WHERE id=$1", [matchId, res.id]);
      const impact = await this.aggregates(c, m.season_id, rev, identity.userId, requestId, { confirmedMatch: matchId, resultId: res.id });
      await this.permissions.audit(c, identity.userId, 'RESULT_CONFIRMED', 'match', matchId, null, { resultRevisionId: res.id, versionNo: res.version_no, publishedRevision: rev, winnerTeamId: result.winnerTeamId, singleApprover: single }, reason, requestId);
      await this.emit(c, matchId, 'RESULT_CONFIRMED', { seasonId: m.season_id, publishedRevision: rev });
      return { unchanged: false, resultRevisionId: res.id, versionNo: res.version_no, publishedRevision: rev, winnerTeamId: result.winnerTeamId, singleApprover: single, ...impact };
    });
  }

  private async emit(c: PoolClient, matchId: string, type: string, payload: Row) {
    const seq = Number((await c.query("SELECT COALESCE(max(sequence),0)+1 AS n FROM outbox_events WHERE aggregate_type='MATCH_RESULT' AND aggregate_id=$1", [matchId])).rows[0].n);
    await c.query("INSERT INTO outbox_events(aggregate_type,aggregate_id,aggregate_version,sequence,event_type,payload,visibility) VALUES('MATCH_RESULT',$1,$2,$3,$4,$5,'PUBLIC')", [matchId, seq, seq, type, JSON.stringify({ matchId, ...payload })]);
  }
  private async nextRevision(c: PoolClient, season: Row): Promise<number> {
    const rev = season.published_revision + 1;
    await c.query('INSERT INTO season_revisions(season_id,revision_no) VALUES($1,$2)', [season.id, rev]);
    await c.query('UPDATE seasons SET published_revision=$2 WHERE id=$1', [season.id, rev]);
    return rev;
  }
  private async insertResult(c: PoolClient, m: Row, reportId: string, r: ComputedResult, outcome: 'PLAYED' | 'ADMINISTRATIVE', hash: string, userId: string, reason: string, rev: number, decision: { home: number; away: number } | null, single = false) {
    const no = Number((await c.query('SELECT COALESCE(max(version_no),0)+1 AS n FROM result_revisions WHERE match_id=$1', [m.id])).rows[0].n);
    return (await c.query(`INSERT INTO result_revisions(match_id,season_id,version_no,report_id,regular_home,regular_away,extra_home,extra_away,shootout_home,shootout_away,decision_home,decision_away,outcome_type,winner_id,source_event_revision,approver_id,reason,published_revision,single_approver)
      VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19) RETURNING id,version_no`,
    [m.id, m.season_id, no, reportId, r.regular.home, r.regular.away, r.extra.home, r.extra.away, r.shootout?.home ?? null, r.shootout?.away ?? null, decision?.home ?? null, decision?.away ?? null, outcome, r.winnerTeamId, hash, userId, reason, rev, single])).rows[0] as { id: string; version_no: number };
  }

  // ---------- administrative result (forfeit / withdrawal): never attributed to players ----------
  async administrative(identity: Identity, matchId: string, input: unknown, requestId: string) {
    const m0 = await this.organizer(identity, matchId);
    const b = object(input, ['kind', 'winnerSeasonTeamId', 'decisionHome', 'decisionAway', 'reason']);
    if (b.kind !== 'FORFEIT' && b.kind !== 'WITHDRAWAL') throw invalid('kind', 'FORFEIT or WITHDRAWAL');
    const winner = uuid(b.winnerSeasonTeamId); const reason = string(b.reason, 'reason', 3, 300).trim();
    const score = (v: unknown, f: string, def: number) => { if (v === undefined) return def; if (typeof v !== 'number' || !Number.isInteger(v) || v < 0 || v > 20) throw invalid(f, 'Integer 0–20'); return v; };
    return this.store.transaction(async c => {
      const season = await this.season(c, m0.season_id); await this.recheck(c, identity, m0.season_id); const m = await this.matches.loadMatch(c, matchId, true);
      const slots = (await c.query('SELECT side,resolved_team_id FROM match_slots WHERE match_id=$1', [matchId])).rows;
      const homeId = slots.find(s => s.side === 'HOME')?.resolved_team_id; const awayId = slots.find(s => s.side === 'AWAY')?.resolved_team_id;
      if (!homeId || !awayId) throw conflict('TEAMS_NOT_DECIDED', 'Both teams must be decided first');
      if (m.actual_started_at || !['DRAFT', 'SCHEDULED', 'POSTPONED'].includes(m.status)) throw conflict('MATCH_STARTED', 'Administrative results apply to matches that have not started');
      if (winner !== homeId && winner !== awayId) throw invalid('winnerSeasonTeamId', 'Not a team of this match');
      const hg = score(b.decisionHome, 'decisionHome', winner === homeId ? 3 : 0); const ag = score(b.decisionAway, 'decisionAway', winner === awayId ? 3 : 0);
      if (hg === ag || (winner === homeId) !== (hg > ag)) throw invalid('decisionHome', 'The decision score must favour the winner');
      const rep = (await c.query("INSERT INTO match_reports(match_id,version_no,submitted_by,body,event_revision_hash,status) VALUES($1,(SELECT COALESCE(max(version_no),0)+1 FROM match_reports WHERE match_id=$1),$2,$3,'administrative','APPROVED') RETURNING id", [matchId, identity.userId, JSON.stringify({ administrative: true, kind: b.kind, reason, previousStatus: m.status })])).rows[0];
      const rev = await this.nextRevision(c, season);
      const res = await this.insertResult(c, m, rep.id, { regular: { home: 0, away: 0 }, extra: { home: 0, away: 0 }, shootout: null, winnerTeamId: winner, replay: null as unknown as Replay }, 'ADMINISTRATIVE', 'administrative', identity.userId, reason, rev, { home: hg, away: ag });
      await c.query("UPDATE matches SET status='CONFIRMED',confirmed_revision_id=$2,phase='ENDED',live_version=live_version+1 WHERE id=$1", [matchId, res.id]);
      if (season) await c.query("UPDATE resource_reservations SET active=false WHERE assignment_id IN (SELECT a.id FROM schedule_assignments a JOIN seasons s ON s.published_schedule_id=a.schedule_version_id WHERE a.match_id=$1 AND s.id=$2)", [matchId, m.season_id]);
      const impact = await this.aggregates(c, m.season_id, rev, identity.userId, requestId, { confirmedMatch: matchId, resultId: res.id });
      await this.permissions.audit(c, identity.userId, 'RESULT_ADMINISTRATIVE', 'match', matchId, { status: m.status }, { kind: b.kind, winner, decision: { home: hg, away: ag }, resultRevisionId: res.id }, reason, requestId);
      await this.emit(c, matchId, 'RESULT_CONFIRMED', { seasonId: m.season_id, publishedRevision: rev, administrative: true });
      return { resultRevisionId: res.id, publishedRevision: rev, decision: { home: hg, away: ag }, ...impact };
    });
  }

  // ---------- reopen (correction after confirmation) ----------
  async reopen(identity: Identity, matchId: string, input: unknown, requestId: string) {
    const m0 = await this.organizer(identity, matchId); const b = object(input, ['reason', 'preview']); const reason = string(b.reason, 'reason', 3, 300).trim();
    return this.store.transaction(async c => {
      const season = await this.season(c, m0.season_id); await this.recheck(c, identity, m0.season_id); const m = await this.matches.loadMatch(c, matchId, true);
      if (m.status !== 'CONFIRMED') throw conflict('INVALID_STATE', 'Only a confirmed match can be reopened');
      const dependents = (await c.query(`SELECT DISTINCT d.id,d.status,d.actual_started_at,d.label,d.round_no,
        EXISTS(SELECT 1 FROM lineup_revisions l WHERE l.match_id=d.id) AS has_lineups
        FROM matches d JOIN match_slots s ON s.match_id=d.id WHERE d.season_id=$1 AND (s.source_match_id=$2 OR (s.source_kind='GROUP_RANK' AND s.source_group_id=$3 AND $3::uuid IS NOT NULL))`, [m.season_id, matchId, m.group_id])).rows;
      const blockedBy = dependents.filter(d => d.actual_started_at || d.has_lineups || d.status === 'CONFIRMED');
      const impact = { dependents: dependents.map(d => ({ matchId: d.id, label: d.label, round: d.round_no, status: d.status, started: !!d.actual_started_at, hasLineups: d.has_lineups })), blocked: blockedBy.map(d => d.id) };
      // An administrative result released the match's reservations; reopening puts the match back where it was, so its slot must be held again.
      const confirmed = (await c.query("SELECT rr.outcome_type,mr.body->>'previousStatus' AS previous FROM result_revisions rr LEFT JOIN match_reports mr ON mr.id=rr.report_id WHERE rr.id=$1", [m.confirmed_revision_id])).rows[0];
      const administrative = confirmed?.outcome_type === 'ADMINISTRATIVE';
      const restored = !administrative ? 'FINISHED' : ['DRAFT', 'SCHEDULED', 'POSTPONED'].includes(confirmed.previous) ? confirmed.previous : 'SCHEDULED';
      const slotFree = restored === 'SCHEDULED' ? await this.restoreReservations(c, matchId, m.season_id) : true;
      if (b.preview === true) return { preview: true, canReopen: !blockedBy.length && slotFree, slotTaken: !slotFree, ...impact };
      if (!slotFree) throw new AuthError('MATCH_SLOT_UNAVAILABLE', 'The match slot was taken after the administrative result; free or move it before reopening', 409, { matchId: [matchId] });
      if (blockedBy.length) throw new AuthError('BRANCH_STARTED', 'A dependent match has started, has lineups or is confirmed; it must be reverted first', 409, { matches: blockedBy.map(d => d.id) });
      for (const d of dependents) await c.query("UPDATE match_slots SET resolved_team_id=NULL WHERE match_id=$1 AND source_kind IN ('WINNER','LOSER','GROUP_RANK')", [d.id]);
      if (restored === 'SCHEDULED' && !(await this.restoreReservations(c, matchId, m.season_id, true))) throw new AuthError('MATCH_SLOT_UNAVAILABLE', 'The match slot was taken after the administrative result; free or move it before reopening', 409, { matchId: [matchId] });
      await c.query('UPDATE matches SET status=$2,confirmed_revision_id=NULL,live_version=live_version+1 WHERE id=$1', [matchId, restored]);
      // Discipline derived from the old result must be reviewed again (BR-05/BR-18).
      await c.query("UPDATE discipline_decisions SET status='REVIEW_REQUIRED' WHERE source_result_id IN (SELECT id FROM result_revisions WHERE match_id=$1) AND status IN ('PROPOSED','APPROVED')", [matchId]);
      await c.query('DELETE FROM suspension_services WHERE match_id=$1', [matchId]);
      const rev = await this.nextRevision(c, season);
      await this.aggregates(c, m.season_id, rev, identity.userId, requestId, { reopenedMatch: matchId });
      await this.permissions.audit(c, identity.userId, 'RESULT_REOPENED', 'match', matchId, { resultRevisionId: m.confirmed_revision_id }, { publishedRevision: rev, status: restored }, reason, requestId);
      await this.emit(c, matchId, 'RESULT_REOPENED', { seasonId: m.season_id, publishedRevision: rev });
      return { reopened: true, publishedRevision: rev, ...impact };
    });
  }

  /** Re-activates the reservations of the match's published assignment. Dry run (default) only reports whether the slot is still free. */
  private async restoreReservations(c: PoolClient, matchId: string, seasonId: string, apply = false): Promise<boolean> {
    await c.query('SELECT expire_stale_booking_holds()'); // a stale customer hold never blocks the league
    await c.query('SAVEPOINT restore_slot');
    try {
      await c.query(`UPDATE resource_reservations r SET active=true FROM schedule_assignments a JOIN seasons s ON s.published_schedule_id=a.schedule_version_id
        WHERE r.assignment_id=a.id AND a.match_id=$1 AND s.id=$2 AND NOT r.active`, [matchId, seasonId]);
      await c.query(apply ? 'RELEASE SAVEPOINT restore_slot' : 'ROLLBACK TO SAVEPOINT restore_slot');
      return true;
    } catch (e) {
      await c.query('ROLLBACK TO SAVEPOINT restore_slot');
      if ((e as { code?: string }).code === '23P01') return false; // exclusion: a booking/block/other match holds the slot now
      throw e;
    }
  }

  // ---------- aggregates: standings, stats, advancement, discipline (same transaction) ----------
  private async aggregates(c: PoolClient, seasonId: string, rev: number, userId: string, requestId: string, trigger: { confirmedMatch?: string; resultId?: string; reopenedMatch?: string }) {
    const rules = (await c.query('SELECT rules_json FROM rule_versions WHERE season_id=$1 AND locked_at IS NOT NULL ORDER BY version_no DESC LIMIT 1', [seasonId])).rows[0]?.rules_json ?? {};
    const confirmed = (await c.query(`SELECT m.id,m.stage_id,m.group_id,m.label,rr.id AS result_id,rr.outcome_type,rr.regular_home,rr.regular_away,rr.extra_home,rr.extra_away,rr.decision_home,rr.decision_away,rr.winner_id,
      hs.resolved_team_id AS home,aws.resolved_team_id AS away FROM matches m JOIN result_revisions rr ON rr.id=m.confirmed_revision_id JOIN match_slots hs ON hs.match_id=m.id AND hs.side='HOME' JOIN match_slots aws ON aws.match_id=m.id AND aws.side='AWAY'
      WHERE m.season_id=$1 AND m.status='CONFIRMED'`, [seasonId])).rows;
    const goals = (r: Row) => r.outcome_type === 'ADMINISTRATIVE' ? [r.decision_home, r.decision_away] : [r.regular_home + r.extra_home, r.regular_away + r.extra_away];
    const stages = (await c.query('SELECT id,kind FROM stages WHERE season_id=$1 ORDER BY position', [seasonId])).rows;
    const fairPlay = new Map<string, number>(); const stats = new Map<string, { played: number; goals: number; assists: number; yellow: number; red: number }>();
    const bump = (id: string) => { let s = stats.get(id); if (!s) { s = { played: 0, goals: 0, assists: 0, yellow: 0, red: 0 }; stats.set(id, s); } return s; };
    for (const cm of confirmed) {
      if (cm.outcome_type !== 'PLAYED') continue;
      const ctx = await this.matches.context(c, cm.id); const { events } = await this.matches.effective(c, cm.id); const r = replay(events, ctx.home, ctx.away, ctx.config);
      const teamOf = (pid: string) => ctx.home.starters.concat(ctx.home.substitutes).includes(pid) ? ctx.homeId : ctx.awayId;
      for (const [pid, t] of r.players) { const s = bump(pid); s.goals += t.goals; s.assists += t.assists; s.yellow += t.yellows; s.red += t.reds; fairPlay.set(teamOf(pid), (fairPlay.get(teamOf(pid)) ?? 0) + t.fairPlay); }
      const entered = events.filter(e => e.type === 'SUBSTITUTION' && e.relatedId).map(e => e.relatedId as string);
      for (const pid of new Set([...ctx.home.starters, ...ctx.away.starters, ...entered])) bump(pid).played++;
    }
    const criteria = (rules.ranking ?? ['POINTS', 'GOAL_DIFFERENCE', 'GOALS_FOR', 'DRAW_LOT']) as Criterion[]; const points = rules.points ?? { win: 3, draw: 1, loss: 0 };
    const groupStates: { name: string; rows: ReturnType<typeof calculateStandings>; expectedMatches: number; officialMatches: number; id: string }[] = [];
    let standingsRows = 0;
    for (const st of stages) {
      if (st.kind === 'KNOCKOUT') continue;
      const groups = st.kind === 'GROUP' ? (await c.query('SELECT id,name FROM groups WHERE stage_id=$1 ORDER BY name', [st.id])).rows : [{ id: null, name: 'League' }];
      for (const g of groups) {
        const teams = (g.id ? (await c.query('SELECT season_team_id AS id FROM group_members WHERE group_id=$1', [g.id])) : (await c.query('SELECT id FROM season_teams WHERE season_id=$1 AND locked_at IS NOT NULL', [seasonId]))).rows.map(r => r.id as string);
        const own = confirmed.filter(cm => cm.stage_id === st.id && (g.id ? cm.group_id === g.id : true));
        const results: OfficialResult[] = own.map(cm => { const [hg, ag] = goals(cm); return { matchId: cm.id, home: cm.home, away: cm.away, homeGoals: hg, awayGoals: ag, official: true }; });
        const rows = calculateStandings({ teams, results, criteria, points, fairPlay: Object.fromEntries(teams.map(t => [t, fairPlay.get(t) ?? 0])) });
        for (const r of rows) {
          await c.query(`INSERT INTO standings_snapshots(season_id,stage_id,group_id,published_revision,season_team_id,played,won,drawn,lost,goals_for,goals_against,points,point_adjustment,ranking,criteria)
            VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15)`, [seasonId, st.id, g.id, rev, r.teamId, r.played, r.wins, r.draws, r.losses, r.goalsFor, r.goalsAgainst, r.points, r.adjustment, r.rank, JSON.stringify({ decidedBy: r.decidedBy, tied: r.tied, fairPlay: r.fairPlay, criteria })]);
          standingsRows++;
        }
        const expected = g.id ? (teams.length * (teams.length - 1)) / 2 : null;
        if (g.id) groupStates.push({ id: g.id, name: g.name, rows, expectedMatches: expected!, officialMatches: own.length });
      }
    }
    for (const [pid, s] of stats) await c.query('INSERT INTO player_stats_snapshots(season_id,published_revision,season_player_id,played,goals,assists,yellow_cards,red_cards) VALUES($1,$2,$3,$4,$5,$6,$7,$8)', [seasonId, rev, pid, s.played, s.goals, s.assists, s.yellow, s.red]);
    // Advancement: winners/losers into later matches, group ranks once a group is complete and untied.
    let advanced = 0;
    for (const cm of confirmed) {
      const loser = cm.winner_id ? (cm.winner_id === cm.home ? cm.away : cm.home) : null;
      for (const [kind, team] of [['WINNER', cm.winner_id], ['LOSER', loser]] as const) {
        if (!team) continue;
        const res = await c.query(`UPDATE match_slots s SET resolved_team_id=$3 FROM matches d WHERE s.match_id=d.id AND s.source_match_id=$1 AND s.source_kind=$2 AND s.resolved_team_id IS DISTINCT FROM $3 AND d.actual_started_at IS NULL`, [cm.id, kind, team]);
        advanced += res.rowCount ?? 0;
        await c.query('UPDATE bracket_edges SET resolution_revision=$2 WHERE source_match_id=$1', [cm.id, rev]);
      }
    }
    const adv = rules.groups?.advancePerGroup as number | undefined; const blocked: { group: string; reason: string }[] = [];
    if (adv && groupStates.length) {
      const ready = resolveGroupAdvancement(groupStates.map(g => ({ name: g.name, rows: g.rows, expectedMatches: g.expectedMatches, officialMatches: g.officialMatches })), adv);
      blocked.push(...ready.blocked);
      for (const g of groupStates) for (let rank = 1; rank <= adv; rank++) {
        const team = ready.qualifiers[`${g.name}${rank}`]; if (!team) continue;
        const res = await c.query(`UPDATE match_slots s SET resolved_team_id=$3 FROM matches d WHERE s.match_id=d.id AND s.source_kind='GROUP_RANK' AND s.source_group_id=$1 AND s.source_rank=$2 AND s.resolved_team_id IS DISTINCT FROM $3 AND d.actual_started_at IS NULL`, [g.id, rank, team]);
        advanced += res.rowCount ?? 0;
        await c.query('UPDATE bracket_edges SET resolution_revision=$3 WHERE source_group_id=$1 AND source_rank=$2', [g.id, rank, rev]);
      }
    }
    const discipline = trigger.confirmedMatch ? await this.discipline(c, seasonId, trigger.confirmedMatch, trigger.resultId!, stats) : { served: 0, proposed: 0, accumulated: 0 };
    void userId; void requestId;
    return { standingsRows, playersWithStats: stats.size, slotsAdvanced: advanced, advancementBlocked: blocked, discipline };
  }

  /** BR-05/BR-18: serve suspensions first (a card from this very match never counts for itself), then propose new ones. */
  private async discipline(c: PoolClient, seasonId: string, matchId: string, resultId: string, totals: Map<string, { yellow: number }>) {
    const ctx = await this.matches.context(c, matchId); const { events } = await this.matches.effective(c, matchId); const r = replay(events, ctx.home, ctx.away, ctx.config);
    const played = new Set([...ctx.home.starters, ...ctx.away.starters, ...events.filter(e => e.type === 'SUBSTITUTION' && e.relatedId).map(e => e.relatedId as string)]);
    const open = (await c.query(`SELECT d.id,d.season_player_id,d.version FROM discipline_decisions d JOIN season_players sp ON sp.id=d.season_player_id
      WHERE d.season_id=$1 AND d.status='APPROVED' AND d.games IS NOT NULL AND sp.season_team_id IN ($2,$3) AND d.games > (SELECT count(*) FROM suspension_services s WHERE s.decision_id=d.id)`, [seasonId, ctx.homeId, ctx.awayId])).rows;
    let served = 0;
    for (const d of open) if (!played.has(d.season_player_id)) { await c.query('INSERT INTO suspension_services(decision_id,match_id,season_id,decision_version,result_revision_id) VALUES($1,$2,$3,$4,$5) ON CONFLICT DO NOTHING', [d.id, matchId, seasonId, d.version, resultId]); served++; }
    let proposed = 0;
    for (const [pid, t] of r.players) if (t.sentOff) {
      const reason = t.sentOff === 'RED' ? 'RED_CARD' : 'SECOND_YELLOW';
      await c.query("INSERT INTO discipline_decisions(season_id,season_player_id,source_result_id,reason,status,games) VALUES($1,$2,$3,$4,'PROPOSED',1)", [seasonId, pid, resultId, reason]); proposed++;
    }
    let accumulated = 0;
    for (const [pid] of r.players) {
      const yellows = totals.get(pid)?.yellow ?? 0; const have = Number((await c.query("SELECT count(*) AS n FROM discipline_decisions WHERE season_player_id=$1 AND reason='YELLOW_ACCUMULATION' AND status NOT IN ('REJECTED','REVOKED')", [pid])).rows[0].n);
      for (let i = have; i < Math.floor(yellows / 3); i++) { await c.query("INSERT INTO discipline_decisions(season_id,season_player_id,source_result_id,reason,status,games) VALUES($1,$2,$3,'YELLOW_ACCUMULATION','APPROVED',1)", [seasonId, pid, resultId]); accumulated++; }
    }
    return { served, proposed, accumulated };
  }

  // ---------- reads ----------
  async pending(identity: Identity, seasonId: string) {
    uuid(seasonId); await this.permissions.authorizeView(identity, 'SEASON', seasonId, 'ORGANIZER');
    const rows = (await this.store.pool.query(`SELECT m.id,m.status,m.label,m.round_no,m.live_version,hs.resolved_team_id AS home,aws.resolved_team_id AS away,
      COALESCE(ht.snapshot->>'name','') AS home_name,COALESCE(at.snapshot->>'name','') AS away_name,
      (SELECT jsonb_build_object('id',r.id,'versionNo',r.version_no,'body',r.body,'submittedBy',r.submitted_by) FROM match_reports r WHERE r.match_id=m.id AND r.status='SUBMITTED' ORDER BY r.version_no DESC LIMIT 1) AS report,
      rr.single_approver,rr.outcome_type,rr.regular_home,rr.regular_away,rr.extra_home,rr.extra_away,rr.shootout_home,rr.shootout_away,rr.decision_home,rr.decision_away
      FROM matches m LEFT JOIN result_revisions rr ON rr.id=m.confirmed_revision_id JOIN match_slots hs ON hs.match_id=m.id AND hs.side='HOME' JOIN match_slots aws ON aws.match_id=m.id AND aws.side='AWAY'
      LEFT JOIN season_teams ht ON ht.id=hs.resolved_team_id LEFT JOIN season_teams at ON at.id=aws.resolved_team_id
      WHERE m.season_id=$1 AND (m.status IN ('LIVE','FINISHED','SUBMITTED','CONFIRMED') OR (m.status IN ('DRAFT','SCHEDULED','POSTPONED') AND m.actual_started_at IS NULL AND hs.resolved_team_id IS NOT NULL AND aws.resolved_team_id IS NOT NULL)) ORDER BY m.status,m.round_no,m.id`, [seasonId])).rows;
    const flag = (await this.store.pool.query('SELECT single_approver_reason FROM seasons WHERE id=$1', [seasonId])).rows[0]?.single_approver_reason ?? null;
    // Confirmed score as the organizer list shows it: goals after extra time, or the decision score of an administrative result.
    const official = (r: Row) => !r.outcome_type ? null : { administrative: r.outcome_type === 'ADMINISTRATIVE', home: r.outcome_type === 'ADMINISTRATIVE' ? r.decision_home : r.regular_home + r.extra_home, away: r.outcome_type === 'ADMINISTRATIVE' ? r.decision_away : r.regular_away + r.extra_away,
      shootout: r.shootout_home === null ? null : { home: r.shootout_home, away: r.shootout_away } };
    return { singleApprover: { enabled: flag !== null, reason: flag }, matches: rows.map(r => ({ id: r.id, status: r.status, label: r.label, round: r.round_no, liveVersion: r.live_version, home: r.home_name, away: r.away_name, homeTeamId: r.home, awayTeamId: r.away, report: r.report, official: official(r), singleApprover: r.single_approver === true })) };
  }

  async publicStandings(slug: string) {
    const season = (await this.store.pool.query('SELECT id,name,published_revision FROM seasons WHERE slug=$1 AND is_public', [string(slug, 'slug', 3, 80)])).rows[0];
    if (!season) throw new AuthError('NOT_FOUND', 'Season not found', 404);
    const rows = (await this.store.pool.query(`SELECT o.group_id,g.name AS group_name,o.season_team_id,st.team_id AS club_id,st.snapshot->>'name' AS team,o.played,o.won,o.drawn,o.lost,o.goals_for,o.goals_against,o.points,o.point_adjustment,o.ranking,o.criteria
      FROM official_standings o JOIN season_teams st ON st.id=o.season_team_id LEFT JOIN groups g ON g.id=o.group_id WHERE o.season_id=$1 ORDER BY g.name NULLS FIRST,o.ranking,team`, [season.id])).rows;
    return { season: season.name, official: true, publishedRevision: season.published_revision, rows: rows.map(r => ({ group: r.group_name, teamId: r.season_team_id, clubId: r.club_id, team: r.team, played: r.played, won: r.won, drawn: r.drawn, lost: r.lost, goalsFor: r.goals_for, goalsAgainst: r.goals_against, goalDifference: r.goals_for - r.goals_against, points: r.points, adjustment: r.point_adjustment, rank: r.ranking, tied: r.criteria?.tied === true, basis: r.criteria?.decidedBy ?? null })) };
  }

  async publicStats(slug: string) {
    const season = (await this.store.pool.query('SELECT id,name,published_revision FROM seasons WHERE slug=$1 AND is_public', [string(slug, 'slug', 3, 80)])).rows[0];
    if (!season) throw new AuthError('NOT_FOUND', 'Season not found', 404);
    const rows = (await this.store.pool.query(`SELECT o.season_player_id,COALESCE(sp.snapshot->>'name',sp.snapshot->>'displayName',p.display_name,'') AS player,st.snapshot->>'name' AS team,st.team_id AS club_id,o.played,o.goals,o.assists,o.yellow_cards,o.red_cards
      FROM official_player_stats o JOIN season_players sp ON sp.id=o.season_player_id JOIN players p ON p.id=sp.player_id JOIN season_teams st ON st.id=sp.season_team_id WHERE o.season_id=$1 ORDER BY o.goals DESC,o.assists DESC,player`, [season.id])).rows;
    const map = (r: Row) => ({ playerId: r.season_player_id, player: r.player, team: r.team, clubId: r.club_id, played: r.played, goals: r.goals, assists: r.assists, yellowCards: r.yellow_cards, redCards: r.red_cards });
    return { official: true, publishedRevision: season.published_revision, scope: 'Confirmed matches only; shootout kicks and administrative scores are not counted', topScorers: rows.filter(r => r.goals > 0).slice(0, 20).map(map), topAssists: [...rows].filter(r => r.assists > 0).sort((a, b) => b.assists - a.assists).slice(0, 20).map(map),
      cards: rows.filter(r => r.yellow_cards + r.red_cards > 0).sort((a, b) => b.red_cards - a.red_cards || b.yellow_cards - a.yellow_cards).slice(0, 30).map(map),
      suspended: await this.activeSuspensions(season.id), players: rows.map(map) };
  }

  /** Approved suspensions not yet fully served (by match count) or still inside their date range. Public: name, team, reason, games left. */
  async activeSuspensions(seasonId: string) {
    const rows = (await this.store.pool.query(`SELECT d.id,COALESCE(sp.snapshot->>'name',sp.snapshot->>'displayName',p.display_name,'') AS player,st.snapshot->>'name' AS team,d.reason,d.games,d.ends_at,
      (SELECT count(*)::int FROM suspension_services s WHERE s.decision_id=d.id) AS served
      FROM discipline_decisions d JOIN season_players sp ON sp.id=d.season_player_id JOIN players p ON p.id=sp.player_id JOIN season_teams st ON st.id=sp.season_team_id
      WHERE d.season_id=$1 AND d.status='APPROVED' AND ((d.games IS NOT NULL AND (SELECT count(*) FROM suspension_services s WHERE s.decision_id=d.id)<d.games) OR (d.games IS NULL AND d.starts_at<=now() AND d.ends_at>now()))
      ORDER BY team,player`, [seasonId])).rows;
    return rows.map(r => ({ id: r.id, player: r.player, team: r.team, reason: r.reason, games: r.games, served: r.served, remaining: r.games === null ? null : r.games - r.served, until: r.ends_at }));
  }

  async publicFixtures(slug: string) {
    const season = (await this.store.pool.query('SELECT id,name,published_schedule_id FROM seasons WHERE slug=$1 AND is_public', [string(slug, 'slug', 3, 80)])).rows[0];
    if (!season) throw new AuthError('NOT_FOUND', 'Season not found', 404);
    const rows = (await this.store.pool.query(`SELECT m.id,m.status,m.label,m.round_no,m.phase,m.actual_started_at,sg.name AS stage,sg.kind,g.name AS group_name,
      hs.resolved_team_id AS home_id,aws.resolved_team_id AS away_id,COALESCE(ht.snapshot->>'name','') AS home,COALESCE(at.snapshot->>'name','') AS away,
      hs.source_kind AS home_src,aws.source_kind AS away_src,sa.starts_at,p.name AS pitch,rr.regular_home,rr.regular_away,rr.extra_home,rr.extra_away,rr.shootout_home,rr.shootout_away,rr.winner_id,rr.single_approver
      FROM matches m JOIN stages sg ON sg.id=m.stage_id LEFT JOIN groups g ON g.id=m.group_id
      JOIN match_slots hs ON hs.match_id=m.id AND hs.side='HOME' JOIN match_slots aws ON aws.match_id=m.id AND aws.side='AWAY'
      LEFT JOIN season_teams ht ON ht.id=hs.resolved_team_id LEFT JOIN season_teams at ON at.id=aws.resolved_team_id
      LEFT JOIN schedule_assignments sa ON sa.match_id=m.id AND sa.schedule_version_id=$2 LEFT JOIN pitches p ON p.id=sa.pitch_id
      LEFT JOIN result_revisions rr ON rr.id=m.confirmed_revision_id
      WHERE m.season_id=$1 AND m.status<>'DRAFT' ORDER BY sg.position,m.round_no,sa.starts_at NULLS LAST,m.id`, [season.id, season.published_schedule_id])).rows;
    return { season: season.name, matches: rows.map(r => ({ id: r.id, stage: r.stage, kind: r.kind, group: r.group_name, round: r.round_no, label: r.label, status: r.status, startsAt: r.starts_at, pitch: r.pitch,
      singleApprover: r.single_approver === true, home: r.home || null, away: r.away || null, homeTeamId: r.home_id ?? null, awayTeamId: r.away_id ?? null, startedAt: r.actual_started_at ?? null, official: r.status === 'CONFIRMED' && r.regular_home !== null ? { regular: { home: r.regular_home, away: r.regular_away }, extra: { home: r.extra_home, away: r.extra_away }, shootout: r.shootout_home === null ? null : { home: r.shootout_home, away: r.shootout_away }, winnerSide: r.winner_id === null ? null : r.winner_id === r.home_id ? 'HOME' : 'AWAY' } : null })) };
  }

  async audit(identity: Identity, seasonId: string) {
    uuid(seasonId); await this.permissions.authorizeView(identity, 'SEASON', seasonId, 'ORGANIZER');
    const rows = (await this.store.pool.query(`SELECT a.id,a.action,a.object_type,a.object_id,a.reason,a.occurred_at,u.display_name FROM audit_logs a JOIN users u ON u.id=a.actor_id
      WHERE a.object_id=$1 OR a.object_id IN (SELECT id FROM matches WHERE season_id=$1) OR a.object_id IN (SELECT id FROM season_teams WHERE season_id=$1) ORDER BY a.occurred_at DESC LIMIT 200`, [seasonId])).rows;
    return { entries: rows.map(r => ({ id: r.id, action: r.action, objectType: r.object_type, objectId: r.object_id, reason: r.reason, at: r.occurred_at, actor: r.display_name })) };
  }
}
