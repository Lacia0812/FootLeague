import { Injectable } from '@nestjs/common';
import { createHash } from 'node:crypto';
import { PoolClient } from 'pg';
import { AuthStore } from '../auth/store';
import { Permissions } from '../auth/permissions';
import { Identity } from '../auth/sessions';
import { AuthError, object, string, uuid } from '../auth/input';
import { LineupsService } from '../lineups/lineups.service';
import { Command, COMMANDS, defaultReplayConfig, EventType, Kick, MatchError, Period, PHASE_PERIOD, Phase, replay, Replay, ReplayConfig, shootoutState, SideSetup, TimelineEvent, transition, validateKick } from './timeline';

type Row = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any -- pg rows are untyped
export type Q = { query: PoolClient['query'] };
const conflict = (code: string, message: string) => new AuthError(code, message, 409);
const invalid = (field: string, message: string) => new AuthError('INVALID_INPUT', 'Check the highlighted fields', 422, { [field]: [message] });
const TYPES: EventType[] = ['GOAL', 'OWN_GOAL', 'YELLOW_CARD', 'RED_CARD', 'SUBSTITUTION', 'ASSIST'];
const PLAYING: Phase[] = ['FIRST_HALF', 'SECOND_HALF', 'EXTRA_TIME_1', 'EXTRA_TIME_2'];

/** Everything about a match that the match centre and the result flow need, loaded under the caller's transaction. */
export interface MatchContext {
  match: Row; homeId: string; awayId: string; decisive: boolean; rules: Row; config: ReplayConfig;
  home: SideSetup; away: SideSetup; names: Map<string, string>; lineupsLocked: boolean;
}

/** FR-18–21/28: server-controlled phases, idempotent events, replay-validated corrections, shootout. All scores here are PROVISIONAL (official only via P11). */
@Injectable()
export class MatchesService {
  constructor(private readonly store: AuthStore, private readonly permissions: Permissions, private readonly lineups: LineupsService) {}

  // ---------- loading ----------
  async loadMatch(c: Q, matchId: string, lock = false): Promise<Row> {
    const m = (await c.query(`SELECT m.*,st.kind AS stage_kind FROM matches m JOIN stages st ON st.id=m.stage_id WHERE m.id=$1${lock ? ' FOR UPDATE OF m' : ''}`, [matchId])).rows[0];
    if (!m) throw new AuthError('FORBIDDEN', 'Permission denied', 403);
    return m;
  }

  async context(c: Q, matchId: string, lock = false): Promise<MatchContext> {
    const match = await this.loadMatch(c, matchId, lock);
    const slots = (await c.query('SELECT side,resolved_team_id FROM match_slots WHERE match_id=$1', [matchId])).rows;
    const homeId = slots.find(s => s.side === 'HOME')?.resolved_team_id as string | null; const awayId = slots.find(s => s.side === 'AWAY')?.resolved_team_id as string | null;
    if (!homeId || !awayId) throw conflict('TEAMS_NOT_DECIDED', 'Both teams must be decided first');
    const rules = (await c.query('SELECT rules_json FROM rule_versions WHERE season_id=$1 AND locked_at IS NOT NULL ORDER BY version_no DESC LIMIT 1', [match.season_id])).rows[0]?.rules_json ?? {};
    const config: ReplayConfig = { maxSubstitutions: rules.match?.maxSubstitutions ?? defaultReplayConfig.maxSubstitutions, maxSubstitutionWindows: rules.match?.maxSubstitutionWindows ?? defaultReplayConfig.maxSubstitutionWindows, minOnPitch: rules.lineup?.startersMin ?? defaultReplayConfig.minOnPitch };
    const setup = async (teamId: string): Promise<{ side: SideSetup; locked: boolean }> => {
      const rev = (await c.query('SELECT id,locked_at FROM lineup_revisions WHERE match_id=$1 AND season_team_id=$2 AND submitted_at IS NOT NULL ORDER BY version_no DESC LIMIT 1', [matchId, teamId])).rows[0];
      const entries = rev ? (await c.query('SELECT season_player_id,starter FROM lineup_entries WHERE lineup_revision_id=$1', [rev.id])).rows : [];
      return { locked: !!rev?.locked_at, side: { teamId, starters: entries.filter(e => e.starter).map(e => e.season_player_id), substitutes: entries.filter(e => !e.starter).map(e => e.season_player_id) } };
    };
    const h = await setup(homeId); const a = await setup(awayId);
    const names = new Map<string, string>((await c.query(`SELECT sp.id,COALESCE(sp.snapshot->>'name',p.display_name) AS name FROM season_players sp JOIN players p ON p.id=sp.player_id WHERE sp.season_team_id IN ($1,$2)`, [homeId, awayId])).rows.map(r => [r.id, r.name]));
    return { match, homeId, awayId, decisive: match.stage_kind === 'KNOCKOUT', rules, config, home: h.side, away: a.side, names, lineupsLocked: h.locked && a.locked };
  }

  /** Effective timeline: every event with its latest revision applied; voided events are dropped. */
  async effective(c: Q, matchId: string): Promise<{ events: TimelineEvent[]; voided: Set<string>; revisions: Map<string, number> }> {
    const rows = (await c.query(`SELECT e.id,e.type,e.season_team_id,e.season_player_id,e.related_player_id,e.period,e.minute,e.added_minute,e.sequence,e.phase,
      (SELECT jsonb_build_object('action',r.action,'payload',r.payload,'no',r.revision_no) FROM event_revisions r WHERE r.event_id=e.id ORDER BY r.revision_no DESC LIMIT 1) AS rev FROM match_events e WHERE e.match_id=$1 ORDER BY e.sequence`, [matchId])).rows;
    const events: TimelineEvent[] = []; const voided = new Set<string>(); const revisions = new Map<string, number>();
    for (const r of rows) {
      const rev = r.rev as { action: string; payload: Row; no: number } | null; if (rev) revisions.set(r.id, rev.no);
      if (rev?.action === 'VOID') { voided.add(r.id); continue; }
      const p = rev?.payload ?? {};
      events.push({ id: r.id, type: (p.type ?? r.type) as EventType, teamId: r.season_team_id, playerId: p.playerId ?? r.season_player_id, relatedId: p.relatedId !== undefined ? p.relatedId : r.related_player_id,
        period: (p.period ?? r.period) as Period, minute: p.minute ?? r.minute, added: p.added ?? r.added_minute, sequence: Number(r.sequence), phase: r.phase });
    }
    return { events, voided, revisions };
  }

  async kicks(c: Q, matchId: string): Promise<Kick[]> {
    return (await c.query('SELECT order_no,season_team_id,season_player_id,outcome FROM shootout_kicks WHERE match_id=$1 ORDER BY order_no', [matchId])).rows.map(r => ({ orderNo: r.order_no, teamId: r.season_team_id, playerId: r.season_player_id, scored: r.outcome === 'SCORED' }));
  }

  private async operator(identity: Identity, seasonId: string, matchId: string): Promise<void> {
    try { await this.permissions.authorize(identity, 'SEASON', seasonId, 'ORGANIZER'); return; } catch { /* try the referee path */ }
    const ok = (await this.store.pool.query(`SELECT 1 FROM schedule_assignments a JOIN seasons s ON s.published_schedule_id=a.schedule_version_id JOIN referee_team_members m ON m.referee_team_id=a.referee_team_id AND m.starts_at<=now() AND (m.ends_at IS NULL OR m.ends_at>now())
      JOIN referee_profiles rp ON rp.id=m.referee_id WHERE a.match_id=$1 AND rp.user_id=$2`, [matchId, identity.userId])).rowCount;
    if (ok) return;
    await this.permissions.authorize(identity, 'MATCH', matchId, 'REFEREE');
  }
  async assertOperator(identity: Identity, matchId: string) { uuid(matchId); const m = await this.loadMatch(this.store.pool, matchId); await this.operator(identity, m.season_id, matchId); return m; }

  private summary(ctx: MatchContext, r: Replay, kicks: Kick[], first: string | null) {
    const so = first ? shootoutState(kicks, ctx.homeId, ctx.awayId, first) : null;
    return { regular: r.regular, extra: r.extra, shootout: so ? { home: so.home, away: so.away, decided: so.decided, winnerTeamId: so.winnerTeamId, nextTeamId: so.nextTeamId, suddenDeath: so.suddenDeath } : null };
  }
  private tied(r: Replay) { return r.regular.home + r.extra.home === r.regular.away + r.extra.away; }

  /** Current provisional picture of the match. Never an official result. */
  async snapshot(c: Q, matchId: string) {
    const ctx = await this.context(c, matchId); const { events, voided } = await this.effective(c, matchId); const kicks = await this.kicks(c, matchId);
    let r: Replay; try { r = replay(events, ctx.home, ctx.away, ctx.config); } catch { r = replay([], ctx.home, ctx.away, ctx.config); }
    const tn = (await c.query("SELECT id,snapshot->>'name' AS name FROM season_teams WHERE id=ANY($1::uuid[])", [[ctx.homeId, ctx.awayId]])).rows as { id: string; name: string }[];
    // Published schedule only: a draft time or pitch is never shown.
    const slot = (await c.query(`SELECT a.starts_at,concat_ws(' · ',p.name,v.name) AS place FROM schedule_assignments a JOIN seasons s ON s.published_schedule_id=a.schedule_version_id LEFT JOIN pitches p ON p.id=a.pitch_id LEFT JOIN venues v ON v.id=p.venue_id WHERE a.match_id=$1`, [matchId])).rows[0] as { starts_at: Date; place: string } | undefined;
    const first = kicks.length ? kicks[0].teamId : null; const m = ctx.match; const team = (id: string) => id === ctx.homeId ? 'HOME' : 'AWAY';
    return {
      matchId, official: false, status: m.status, phase: m.phase, paused: !!m.paused_at, liveVersion: m.live_version, startedAt: m.actual_started_at, scheduledAt: slot?.starts_at ?? null, place: slot?.place || null, homeTeamId: ctx.homeId, awayTeamId: ctx.awayId, homeName: tn.find(t => t.id === ctx.homeId)?.name ?? '', awayName: tn.find(t => t.id === ctx.awayId)?.name ?? '',
      score: this.summary(ctx, r, kicks, first), alerts: r.alerts, substitutions: r.substitutions, fairPlay: r.fairPlay, onPitch: r.onPitch, lineupsLocked: ctx.lineupsLocked,
      events: [...events].sort((a, b) => a.sequence - b.sequence).map(e => ({ id: e.id, type: e.type, side: team(e.teamId), teamId: e.teamId, playerId: e.playerId, player: ctx.names.get(e.playerId) ?? '', relatedPlayerId: e.relatedId ?? null, related: e.relatedId ? ctx.names.get(e.relatedId) ?? '' : null, period: e.period, minute: e.minute, addedMinute: e.added, sequence: e.sequence })),
      squad: [['HOME', ctx.home], ['AWAY', ctx.away]].flatMap(([side, set]) => [...(set as SideSetup).starters.map(id => ({ id, side, starter: true })), ...(set as SideSetup).substitutes.map(id => ({ id, side, starter: false }))]).map(p => ({ ...p, name: ctx.names.get(p.id) ?? '', onPitch: (p.side === 'HOME' ? r.onPitch.home : r.onPitch.away).includes(p.id) })),
      voidedEventIds: [...voided], kicks: kicks.map(k => ({ orderNo: k.orderNo, side: team(k.teamId), playerId: k.playerId, player: ctx.names.get(k.playerId) ?? '', scored: k.scored })),
    };
  }

  async live(identity: Identity, matchId: string) { await this.assertOperator(identity, matchId); return this.snapshot(this.store.pool, matchId); }

  /** Public provisional view for published seasons only. */
  async publicLive(matchId: string) {
    uuid(matchId);
    const ok = (await this.store.pool.query('SELECT 1 FROM matches m JOIN seasons s ON s.id=m.season_id WHERE m.id=$1 AND s.is_public', [matchId])).rowCount;
    if (!ok) throw new AuthError('NOT_FOUND', 'Match not found', 404);
    const snap = await this.snapshot(this.store.pool, matchId);
    const started = ['LIVE', 'FINISHED', 'SUBMITTED', 'CONFIRMED'].includes(String((snap as { status?: string }).status));
    return { ...snap, squad: started ? (snap as { squad?: unknown }).squad : [], provisional: true, note: 'Live score is provisional until the organizer confirms the result' };
  }

  /** Work list for the signed-in user: matches they referee, upcoming matches of teams they manage, and (task FOLLOW) scheduled matches of competitions/teams they follow. Own scopes only. */
  async myMatches(identity: Identity) {
    const rows = (await this.store.pool.query(`WITH mine AS (
        SELECT a.match_id,'REFEREE' AS task,NULL::uuid AS own_team,NULL::uuid AS own_player FROM schedule_assignments a JOIN seasons s ON s.published_schedule_id=a.schedule_version_id
          JOIN referee_team_members m ON m.referee_team_id=a.referee_team_id AND m.starts_at<=now() AND (m.ends_at IS NULL OR m.ends_at>now()) JOIN referee_profiles rp ON rp.id=m.referee_id WHERE rp.user_id=$1
        UNION SELECT match_id,'REFEREE',NULL::uuid,NULL::uuid FROM role_bindings WHERE user_id=$1 AND role='REFEREE' AND scope_type='MATCH' AND match_id IS NOT NULL
        UNION SELECT ms.match_id,'TEAM',st.id,NULL::uuid FROM match_slots ms JOIN season_teams st ON st.id=ms.resolved_team_id JOIN role_bindings rb ON rb.team_id=st.team_id AND rb.role='TEAM_MANAGER' AND rb.user_id=$1
        UNION SELECT m2.id,'FOLLOW',NULL::uuid,NULL::uuid FROM follows f JOIN seasons s2 ON s2.competition_id=f.competition_id AND s2.published_schedule_id IS NOT NULL JOIN matches m2 ON m2.season_id=s2.id WHERE f.user_id=$1
        UNION SELECT ms.match_id,'FOLLOW',NULL::uuid,NULL::uuid FROM follows f JOIN season_teams st ON st.team_id=f.team_id JOIN match_slots ms ON ms.resolved_team_id=st.id WHERE f.user_id=$1
        UNION SELECT ms.match_id,'PLAYER',sp.season_team_id,sp.id FROM players p JOIN season_players sp ON sp.player_id=p.id AND sp.eligibility_status<>'WITHDRAWN' JOIN match_slots ms ON ms.resolved_team_id=sp.season_team_id WHERE p.user_id=$1)
      SELECT DISTINCT ON (m.id) m.id,m.status,m.label,m.round_no,mine.task,mine.own_team,mine.own_player,av.status AS availability,sa.starts_at,hs.resolved_team_id AS home_id,aws.resolved_team_id AS away_id,
        COALESCE(ht.snapshot->>'name','') AS home,COALESCE(at.snapshot->>'name','') AS away,
        CASE WHEN rr.starts_at=sa.starts_at AND rr.referee_team_id=sa.referee_team_id THEN rr.decision END AS response,rr.reason AS response_reason
      FROM mine JOIN matches m ON m.id=mine.match_id JOIN seasons s ON s.id=m.season_id
      JOIN match_slots hs ON hs.match_id=m.id AND hs.side='HOME' JOIN match_slots aws ON aws.match_id=m.id AND aws.side='AWAY'
      LEFT JOIN season_teams ht ON ht.id=hs.resolved_team_id LEFT JOIN season_teams at ON at.id=aws.resolved_team_id
      LEFT JOIN schedule_assignments sa ON sa.match_id=m.id AND sa.schedule_version_id=s.published_schedule_id
      LEFT JOIN referee_responses rr ON rr.match_id=m.id AND rr.user_id=$1
      LEFT JOIN match_availability av ON av.match_id=m.id AND av.season_player_id=mine.own_player
      WHERE m.status NOT IN ('CONFIRMED','DRAFT') AND s.deleted_at IS NULL AND (mine.task<>'FOLLOW' OR sa.starts_at IS NOT NULL)
      ORDER BY m.id,CASE mine.task WHEN 'REFEREE' THEN 0 WHEN 'TEAM' THEN 1 WHEN 'PLAYER' THEN 2 ELSE 3 END`, [identity.userId])).rows;
    return { matches: rows.map(r => ({ id: r.id, task: r.task, ownTeamId: r.own_team, status: r.status, label: r.label, round: r.round_no, startsAt: r.starts_at, homeTeamId: r.home_id, awayTeamId: r.away_id, home: r.home, away: r.away, ...(r.task === 'REFEREE' ? { response: r.response ?? null, responseReason: r.response ? r.response_reason : null } : {}), ...(r.task === 'PLAYER' ? { seasonPlayerId: r.own_player, availability: r.availability ?? null } : {}) })).sort((a, b) => time(a.startsAt) - time(b.startsAt)) }; // pg trả Date: so theo mốc thời gian, trận chưa có giờ xếp cuối
  }

  /**
   * P21.U5: a referee of the crew in the published schedule accepts or declines the assignment. A decline needs a reason and tells the season's organizers
   * (outbox → notification). The answer is bound to the current kick-off time and crew, so moving the match asks again. It never changes who may run the match.
   */
  async respond(identity: Identity, matchId: string, input: unknown, requestId: string) {
    uuid(matchId);
    const b = object(input, ['decision', 'reason']);
    if (b.decision !== 'ACCEPTED' && b.decision !== 'DECLINED') throw invalid('decision', 'ACCEPTED or DECLINED');
    const reason = b.reason === undefined || b.reason === null || b.reason === '' ? null : string(b.reason, 'reason', 3, 300).trim();
    if (b.decision === 'DECLINED' && !reason) throw invalid('reason', 'Required when declining');
    return this.store.transaction(async c => {
      const a = (await c.query(`SELECT m.id,m.status,m.season_id,sa.starts_at,sa.referee_team_id FROM matches m JOIN seasons s ON s.id=m.season_id
        JOIN schedule_assignments sa ON sa.match_id=m.id AND sa.schedule_version_id=s.published_schedule_id
        JOIN referee_team_members rm ON rm.referee_team_id=sa.referee_team_id AND rm.starts_at<=now() AND (rm.ends_at IS NULL OR rm.ends_at>now())
        JOIN referee_profiles rp ON rp.id=rm.referee_id AND rp.user_id=$2 WHERE m.id=$1 FOR UPDATE OF m`, [matchId, identity.userId])).rows[0];
      if (!a) throw new AuthError('FORBIDDEN', 'You are not assigned to this match', 403);
      if (a.status !== 'SCHEDULED') throw conflict('MATCH_NOT_SCHEDULED', 'Only upcoming scheduled matches can be answered');
      const before = (await c.query('SELECT decision,reason FROM referee_responses WHERE match_id=$1 AND user_id=$2', [matchId, identity.userId])).rows[0] ?? null;
      await c.query(`INSERT INTO referee_responses(match_id,user_id,decision,reason,starts_at,referee_team_id) VALUES($1,$2,$3,$4,$5,$6)
        ON CONFLICT(match_id,user_id) DO UPDATE SET decision=EXCLUDED.decision,reason=EXCLUDED.reason,starts_at=EXCLUDED.starts_at,referee_team_id=EXCLUDED.referee_team_id,responded_at=now()`,
        [matchId, identity.userId, b.decision, reason, a.starts_at, a.referee_team_id]);
      if (b.decision === 'DECLINED') {
        const seq = (await c.query("SELECT COALESCE(max(sequence),0)+1 AS n FROM outbox_events WHERE aggregate_type='REFEREE_DUTY' AND aggregate_id=$1", [matchId])).rows[0].n;
        await c.query("INSERT INTO outbox_events(aggregate_type,aggregate_id,aggregate_version,sequence,event_type,payload,visibility) VALUES('REFEREE_DUTY',$1,$2,$3,'REFEREE_DECLINED',$4,'PRIVATE')",
          [matchId, Number(seq), seq, JSON.stringify({ matchId, seasonId: a.season_id, refereeUserId: identity.userId, reason })]);
      }
      await this.permissions.audit(c, identity.userId, b.decision === 'ACCEPTED' ? 'REFEREE_ACCEPTED' : 'REFEREE_DECLINED', 'match', matchId, before, { decision: b.decision, reason }, reason ?? 'Referee accepted the assignment', requestId);
      return { matchId, decision: b.decision, reason };
    });
  }

  // ---------- helpers for writes ----------
  private async bump(c: Q, match: Row, userId: string, type: string, payload: Row, extraSet = '') {
    const row = (await c.query(`UPDATE matches SET live_version=live_version+1${extraSet} WHERE id=$1 RETURNING live_version`, [match.id])).rows[0];
    const v = row.live_version as number;
    await c.query("INSERT INTO outbox_events(aggregate_type,aggregate_id,aggregate_version,sequence,event_type,payload,visibility) VALUES('MATCH_LIVE',$1,$2,$3,$4,$5,'PUBLIC')", [match.id, v, v, type, JSON.stringify({ matchId: match.id, seasonId: match.season_id, liveVersion: v, provisional: true, actor: userId, ...payload })]);
    return v;
  }
  private expect(m: Row, v: unknown, required: boolean) {
    if (v === undefined) { if (required) throw invalid('expectedLiveVersion', 'Required'); return; }
    if (typeof v !== 'number' || !Number.isInteger(v) || v < 0) throw invalid('expectedLiveVersion', 'Integer ≥ 0 required');
    if (v !== m.live_version) throw conflict('STALE_MATCH_VERSION', 'The match changed; reload the live state');
  }
  private fromMatchError(e: unknown): never {
    if (e instanceof MatchError) throw new AuthError(e.code, e.message, 422, e.playerId ? { playerId: [e.playerId] } : {});
    throw e;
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
    await c.query("UPDATE idempotency_records SET response=$4,response_status=200 WHERE actor_id=$1 AND operation=$2 AND key=$3", [userId, op, key, JSON.stringify(result)]);
    return result;
  }

  // ---------- commands ----------
  async command(identity: Identity, matchId: string, input: unknown, requestId: string) {
    uuid(matchId);
    const b = object(input, ['command', 'expectedLiveVersion', 'clientCommandId', 'firstTeamId']);
    const command = b.command as string;
    if (command !== 'PAUSE' && command !== 'RESUME' && !(COMMANDS as readonly string[]).includes(command)) throw invalid('command', 'Unknown command');
    const key = b.clientCommandId === undefined ? undefined : uuid(b.clientCommandId);
    const m0 = await this.loadMatch(this.store.pool, matchId); await this.operator(identity, m0.season_id, matchId);
    return this.store.transaction(async c => this.idempotent(c, identity.userId, `match-command:${matchId}`, key, createHash('sha256').update(JSON.stringify(b)).digest('hex'), async () => {
      const ctx = await this.context(c, matchId, true); const m = ctx.match; this.expect(m, b.expectedLiveVersion, true);
      if (['SUBMITTED', 'CONFIRMED', 'ABANDONED', 'FINISHED'].includes(m.status)) throw conflict('MATCH_CLOSED', 'The match is closed for live operations');
      if (command === 'PAUSE' || command === 'RESUME') {
        if (m.status !== 'LIVE' || !PLAYING.includes(m.phase)) throw conflict('INVALID_TRANSITION', 'Only a running period can be paused');
        if ((command === 'PAUSE') === !!m.paused_at) throw conflict('INVALID_TRANSITION', command === 'PAUSE' ? 'Already paused' : 'Not paused');
        const v = await this.bump(c, m, identity.userId, command === 'PAUSE' ? 'MATCH_PAUSED' : 'MATCH_RESUMED', { phase: m.phase }, command === 'PAUSE' ? ', paused_at=now()' : ', paused_at=NULL');
        await this.permissions.audit(c, identity.userId, command === 'PAUSE' ? 'MATCH_PAUSED' : 'MATCH_RESUMED', 'match', matchId, null, { phase: m.phase }, 'Referee command', requestId);
        return { ok: true, phase: m.phase, paused: command === 'PAUSE', liveVersion: v };
      }
      if (m.paused_at) throw conflict('MATCH_PAUSED', 'Resume the match first');
      const { events } = await this.effective(c, matchId); const kicks = await this.kicks(c, matchId);
      let r: Replay; try { r = replay(events, ctx.home, ctx.away, ctx.config); } catch (e) { return this.fromMatchError(e); }
      let first: string | null = kicks.length ? kicks[0].teamId : null;
      if (command === 'KICK_OFF') {
        if (!['DRAFT', 'SCHEDULED'].includes(m.status)) throw conflict('INVALID_TRANSITION', 'The match cannot start from this status');
        await this.lineups.lockWithin(c as PoolClient, matchId, identity.userId, requestId); // refuses with LINEUP_NOT_READY unless both lineups are submitted and eligible
      }
      if (command === 'START_SHOOTOUT') { if (b.firstTeamId === undefined) throw invalid('firstTeamId', 'The team that kicks first is required'); first = uuid(b.firstTeamId); if (first !== ctx.homeId && first !== ctx.awayId) throw invalid('firstTeamId', 'Not a team of this match'); }
      const so = first ? shootoutState(kicks, ctx.homeId, ctx.awayId, first) : null;
      let next: Phase;
      try { next = transition(m.phase, command as Command, { decisive: ctx.decisive, extraTime: ctx.rules.knockout?.extraTime !== false, penaltyShootout: ctx.rules.knockout?.penaltyShootout !== false, tied: this.tied(r), shootoutDecided: !!so?.decided }); } catch (e) { return this.fromMatchError(e); }
      const status = next === 'ENDED' ? 'FINISHED' : 'LIVE';
      const extra = `, phase='${next}', status='${status}'${command === 'KICK_OFF' ? ', actual_started_at=now()' : ''}, paused_at=NULL`;
      const v = await this.bump(c, m, identity.userId, 'MATCH_PHASE_CHANGED', { command, phase: next, status }, extra);
      if (command === 'START_SHOOTOUT') await c.query("INSERT INTO audit_logs(actor_id,action,object_type,object_id,before_data,after_data,reason,request_id) VALUES($1,'SHOOTOUT_STARTED','match',$2,NULL,$3,'First kicker chosen',$4)", [identity.userId, matchId, JSON.stringify({ firstTeamId: first }), requestId]);
      await this.permissions.audit(c, identity.userId, 'MATCH_' + command, 'match', matchId, { phase: m.phase, status: m.status }, { phase: next, status }, 'Referee command', requestId);
      return { ok: true, phase: next, status, liveVersion: v, alerts: r.alerts };
    }));
  }

  // ---------- events ----------
  private periodFor(ctx: MatchContext, phase: Phase): { period: Period; minute?: number } {
    const half = ctx.rules.match?.halfMinutes ?? 45;
    if (PHASE_PERIOD[phase]) return { period: PHASE_PERIOD[phase]! };
    if (phase === 'HALF_TIME') return { period: 'SECOND_HALF', minute: half };
    if (phase === 'EXTRA_BREAK') return { period: 'EXTRA_TIME_2', minute: half * 2 + 15 };
    throw conflict('MATCH_NOT_LIVE', 'Events can only be recorded while the match is running or at an interval');
  }

  async recordEvent(identity: Identity, matchId: string, input: unknown, requestId: string) {
    uuid(matchId);
    const b = object(input, ['clientEventId', 'type', 'seasonPlayerId', 'relatedPlayerId', 'minute', 'addedMinute', 'expectedLiveVersion']);
    const clientEventId = uuid(b.clientEventId); const type = b.type as EventType;
    if (!TYPES.includes(type)) throw invalid('type', 'Unknown event type');
    const playerId = uuid(b.seasonPlayerId); const relatedId = b.relatedPlayerId === undefined || b.relatedPlayerId === null ? null : uuid(b.relatedPlayerId);
    const int = (v: unknown, f: string, def?: number) => { if (v === undefined && def !== undefined) return def; if (typeof v !== 'number' || !Number.isInteger(v) || v < 0 || v > 200) throw invalid(f, 'Integer 0–200 required'); return v; };
    const minute = int(b.minute, 'minute', -1); const added = int(b.addedMinute, 'addedMinute', 0);
    const m0 = await this.loadMatch(this.store.pool, matchId); await this.operator(identity, m0.season_id, matchId);
    return this.store.transaction(async c => {
      const ctx = await this.context(c, matchId, true); const m = ctx.match;
      const dup = (await c.query('SELECT id,sequence FROM match_events WHERE match_id=$1 AND client_event_id=$2', [matchId, clientEventId])).rows[0];
      if (dup) return { duplicate: true, eventId: dup.id, liveVersion: m.live_version, score: (await this.snapshot(c, matchId)).score };
      this.expect(m, b.expectedLiveVersion, false);
      if (m.status !== 'LIVE') throw conflict('MATCH_NOT_LIVE', 'Events can only be recorded while the match is live');
      if (m.paused_at) throw conflict('MATCH_PAUSED', 'Resume the match first');
      if (['GOAL', 'OWN_GOAL'].includes(type) && !PLAYING.includes(m.phase)) throw conflict('MATCH_NOT_LIVE', 'Goals can only be scored while a period is running');
      if (m.phase === 'SHOOTOUT') throw conflict('MATCH_NOT_LIVE', 'Use the shootout kicks during a shootout');
      const where = this.periodFor(ctx, m.phase);
      const team = ctx.home.starters.concat(ctx.home.substitutes).includes(playerId) ? ctx.homeId : ctx.away.starters.concat(ctx.away.substitutes).includes(playerId) ? ctx.awayId : null;
      if (!team) throw new AuthError('PLAYER_NOT_IN_LINEUP', 'The player is not in the match lineup', 422, { playerId: [playerId] });
      const { events } = await this.effective(c, matchId); const seq = Number((await c.query('SELECT COALESCE(max(sequence),0)+1 AS n FROM match_events WHERE match_id=$1', [matchId])).rows[0].n);
      const ev: TimelineEvent = { id: 'new', type, teamId: team, playerId, relatedId, period: where.period, minute: where.minute ?? (minute < 0 ? 0 : minute), added: where.minute !== undefined ? 0 : added, sequence: seq, phase: m.phase };
      if (minute < 0 && where.minute === undefined) throw invalid('minute', 'Required');
      try { replay([...events, ev], ctx.home, ctx.away, ctx.config); } catch (e) { return this.fromMatchError(e); }
      const row = (await c.query(`INSERT INTO match_events(match_id,client_event_id,sequence,type,season_team_id,season_player_id,related_player_id,period,minute,added_minute,occurred_at,recorded_by,phase)
        VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,now(),$11,$12) RETURNING id`, [matchId, clientEventId, seq, type, team, playerId, relatedId, ev.period, ev.minute, ev.added, identity.userId, m.phase])).rows[0];
      const score = (await this.snapshot(c, matchId)).score;
      const v = await this.bump(c, m, identity.userId, 'MATCH_EVENT_RECORDED', { eventId: row.id, type, minute: ev.minute, score });
      await this.permissions.audit(c, identity.userId, 'MATCH_EVENT_RECORDED', 'match', matchId, null, { eventId: row.id, type, playerId, minute: ev.minute }, 'Live event', requestId);
      return { duplicate: false, eventId: row.id, sequence: seq, liveVersion: v, score };
    });
  }

  /** Atomic correction/void: the replay of the whole timeline must succeed, otherwise nothing is written (TC-15). */
  async correctEvent(identity: Identity, matchId: string, eventId: string, input: unknown, requestId: string) {
    uuid(matchId); uuid(eventId);
    const b = object(input, ['action', 'changes', 'reason', 'expectedLiveVersion']);
    if (b.action !== 'CORRECT' && b.action !== 'VOID') throw invalid('action', 'CORRECT or VOID');
    const reason = string(b.reason, 'reason', 3, 300).trim();
    const changes = b.action === 'CORRECT' ? object(b.changes, ['minute', 'addedMinute', 'seasonPlayerId', 'relatedPlayerId', 'type']) : {};
    if (b.action === 'CORRECT' && !Object.keys(changes).length) throw invalid('changes', 'Nothing to change');
    const m0 = await this.loadMatch(this.store.pool, matchId); await this.operator(identity, m0.season_id, matchId);
    return this.store.transaction(async c => {
      const ctx = await this.context(c, matchId, true); const m = ctx.match; this.expect(m, b.expectedLiveVersion, true);
      if (!['LIVE', 'FINISHED'].includes(m.status)) throw conflict('MATCH_CLOSED', 'Only unofficial events can be corrected; the report is already submitted');
      const { events, voided, revisions } = await this.effective(c, matchId);
      if (voided.has(eventId)) throw conflict('EVENT_VOIDED', 'The event is already cancelled');
      const target = events.find(e => e.id === eventId); if (!target) throw new AuthError('NOT_FOUND', 'Event not found', 404);
      const patched: TimelineEvent = { ...target };
      if (b.action === 'CORRECT') {
        if (changes.minute !== undefined) { if (typeof changes.minute !== 'number' || !Number.isInteger(changes.minute) || changes.minute < 0 || changes.minute > 200) throw invalid('minute', 'Integer 0–200'); patched.minute = changes.minute; }
        if (changes.addedMinute !== undefined) { if (typeof changes.addedMinute !== 'number' || !Number.isInteger(changes.addedMinute) || changes.addedMinute < 0 || changes.addedMinute > 60) throw invalid('addedMinute', 'Integer 0–60'); patched.added = changes.addedMinute; }
        if (changes.seasonPlayerId !== undefined) patched.playerId = uuid(changes.seasonPlayerId);
        if (changes.relatedPlayerId !== undefined) patched.relatedId = changes.relatedPlayerId === null ? null : uuid(changes.relatedPlayerId);
        if (changes.type !== undefined) { if (!TYPES.includes(changes.type as EventType)) throw invalid('type', 'Unknown event type'); patched.type = changes.type as EventType; }
        if (changes.seasonPlayerId !== undefined) { const sideOf = (id: string) => ctx.home.starters.concat(ctx.home.substitutes).includes(id) ? ctx.homeId : ctx.away.starters.concat(ctx.away.substitutes).includes(id) ? ctx.awayId : null; const t = sideOf(patched.playerId); if (!t) throw new AuthError('PLAYER_NOT_IN_LINEUP', 'The player is not in the match lineup', 422); patched.teamId = t; }
      }
      const next = b.action === 'VOID' ? events.filter(e => e.id !== eventId) : events.map(e => e.id === eventId ? patched : e);
      const before = replay(events, ctx.home, ctx.away, ctx.config);
      try { replay(next, ctx.home, ctx.away, ctx.config); } catch (e) { return this.fromMatchError(e); }
      const no = (revisions.get(eventId) ?? 0) + 1;
      const payload = b.action === 'VOID' ? { voided: true } : { type: patched.type, playerId: patched.playerId, relatedId: patched.relatedId ?? null, minute: patched.minute, added: patched.added, period: patched.period };
      await c.query('INSERT INTO event_revisions(event_id,revision_no,action,payload,reason,actor_id) VALUES($1,$2,$3,$4,$5,$6)', [eventId, no, b.action, JSON.stringify(payload), reason, identity.userId]);
      const score = (await this.snapshot(c, matchId)).score;
      const v = await this.bump(c, m, identity.userId, 'MATCH_EVENT_CORRECTED', { eventId, action: b.action, score });
      await this.permissions.audit(c, identity.userId, 'MATCH_EVENT_' + (b.action === 'VOID' ? 'VOIDED' : 'CORRECTED'), 'match', matchId, { eventId, score: { regular: before.regular, extra: before.extra } }, { eventId, revisionNo: no, payload, score }, reason, requestId);
      return { eventId, revisionNo: no, liveVersion: v, score };
    });
  }

  // ---------- shootout ----------
  async kick(identity: Identity, matchId: string, input: unknown, requestId: string) {
    uuid(matchId);
    const b = object(input, ['clientKickId', 'seasonPlayerId', 'outcome', 'expectedLiveVersion']);
    const clientKickId = uuid(b.clientKickId); const playerId = uuid(b.seasonPlayerId);
    if (b.outcome !== 'SCORED' && b.outcome !== 'MISSED') throw invalid('outcome', 'SCORED or MISSED');
    const m0 = await this.loadMatch(this.store.pool, matchId); await this.operator(identity, m0.season_id, matchId);
    return this.store.transaction(async c => {
      const ctx = await this.context(c, matchId, true); const m = ctx.match;
      const dup = (await c.query('SELECT order_no FROM shootout_kicks WHERE match_id=$1 AND client_kick_id=$2', [matchId, clientKickId])).rows[0];
      if (dup) return { duplicate: true, orderNo: dup.order_no, liveVersion: m.live_version };
      this.expect(m, b.expectedLiveVersion, false);
      if (m.phase !== 'SHOOTOUT' || m.status !== 'LIVE') throw conflict('MATCH_NOT_LIVE', 'There is no shootout in progress');
      const kicks = await this.kicks(c, matchId);
      const startAudit = (await c.query("SELECT after_data->>'firstTeamId' AS t FROM audit_logs WHERE object_id=$1 AND action='SHOOTOUT_STARTED' ORDER BY occurred_at DESC LIMIT 1", [matchId])).rows[0];
      const first = kicks.length ? kicks[0].teamId : startAudit?.t as string; if (!first) throw conflict('MATCH_NOT_LIVE', 'The shootout has no first kicker');
      const state = shootoutState(kicks, ctx.homeId, ctx.awayId, first);
      const { events } = await this.effective(c, matchId); const r = replay(events, ctx.home, ctx.away, ctx.config);
      const team = state.nextTeamId; const eligible = (team === ctx.homeId ? r.onPitch.home : r.onPitch.away);
      try { validateKick(kicks, { teamId: team, playerId }, state, eligible); } catch (e) { return this.fromMatchError(e); }
      const orderNo = kicks.length + 1;
      await c.query('INSERT INTO shootout_kicks(match_id,order_no,season_team_id,season_player_id,outcome,revision,client_kick_id) VALUES($1,$2,$3,$4,$5,1,$6)', [matchId, orderNo, team, playerId, b.outcome, clientKickId]);
      const after = shootoutState([...kicks, { orderNo, teamId: team, playerId, scored: b.outcome === 'SCORED' }], ctx.homeId, ctx.awayId, first);
      const v = await this.bump(c, m, identity.userId, 'MATCH_SHOOTOUT_KICK', { orderNo, outcome: b.outcome, shootout: { home: after.home, away: after.away, decided: after.decided } });
      await this.permissions.audit(c, identity.userId, 'MATCH_SHOOTOUT_KICK', 'match', matchId, null, { orderNo, playerId, outcome: b.outcome }, 'Shootout kick', requestId);
      return { duplicate: false, orderNo, liveVersion: v, shootout: { home: after.home, away: after.away, decided: after.decided, winnerTeamId: after.winnerTeamId, nextTeamId: after.nextTeamId } };
    });
  }
}

const time = (v: unknown) => (v ? new Date(v as string).getTime() : Number.POSITIVE_INFINITY);
