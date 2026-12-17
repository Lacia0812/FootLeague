import { Injectable } from '@nestjs/common';
import { PoolClient } from 'pg';
import { AuthStore } from '../auth/store';
import { Permissions } from '../auth/permissions';
import { Identity } from '../auth/sessions';
import { AuthError, object, string, uuid } from '../auth/input';
import { Q, Row, conflict, denied, instant, invalid, notFound } from '../booking/booking.support';

export const ADVISORY_NOTICE = 'Kết quả bình chọn chỉ mang tính tham khảo, không thay thế quyết định giải thưởng chuyên môn.';
const TYPES = ['PLAYER', 'TEAM'];
const MIN_CANDIDATES = 2;
const MAX_CANDIDATES = 50;
const MIN_LEAD_MS = 60_000;
const MAX_LEAD_MS = 90 * 86_400_000;
const isForbidden = (e: unknown) => e instanceof AuthError && e.code === 'FORBIDDEN';
// A player has "appeared" once he is in a SUBMITTED lineup of a match that has started (or finished) in that season.
const APPEARED = `EXISTS(SELECT 1 FROM lineup_entries le JOIN lineup_revisions lr ON lr.id=le.lineup_revision_id AND lr.submitted_at IS NOT NULL
  JOIN matches m ON m.id=lr.match_id AND m.season_id=sp.season_id AND m.status IN ('LIVE','FINISHED','SUBMITTED','CONFIRMED') WHERE le.season_player_id=sp.id)`;

/**
 * EX-07: award voting. Votes are advisory (results are never written to any prize/standing data), one final ballot per account per poll
 * (UNIQUE(poll_id,voter_id)), deadline and state are checked inside the voting transaction, and individual choices are never exposed.
 */
@Injectable()
export class PollsService {
  constructor(private readonly store: AuthStore, private readonly permissions: Permissions) {}

  private async organizerOf(c: PoolClient | Q, identity: Identity, seasonId: string): Promise<boolean> {
    try { await this.permissions.authorize(identity, 'SEASON', seasonId, 'ORGANIZER', c as PoolClient); return true; } catch (e) { if (isForbidden(e)) return false; throw e; }
  }

  private async tally(c: Q, pollId: string) {
    return (await c.query(`SELECT c.id,c.label,c.season_player_id,c.season_team_id,count(b.id)::int AS votes FROM award_poll_candidates c LEFT JOIN award_ballots b ON b.candidate_id=c.id AND b.poll_id=c.poll_id
      WHERE c.poll_id=$1 GROUP BY c.id ORDER BY votes DESC,c.label,c.id`, [pollId])).rows;
  }

  /** Materialise the deadline: an OPEN poll past closes_at becomes CLOSED exactly once, with an aggregate-only log entry. */
  private async settle(pollId: string): Promise<void> {
    await this.store.transaction(async c => {
      const p = (await c.query("SELECT id FROM award_polls WHERE id=$1 AND status='OPEN' AND closes_at<=clock_timestamp() FOR UPDATE", [pollId])).rows[0];
      if (!p) return;
      const t = await this.tally(c, pollId);
      await c.query("UPDATE award_polls SET status='CLOSED',closed_at=closes_at,close_reason='DEADLINE' WHERE id=$1", [pollId]);
      await c.query("INSERT INTO award_poll_log(poll_id,event,aggregate) VALUES($1,'DEADLINE_REACHED',$2) ON CONFLICT DO NOTHING", [pollId, JSON.stringify({ ballots: t.reduce((n, r) => n + r.votes, 0), tally: t.map(r => ({ candidateId: r.id, votes: r.votes })) })]);
    });
  }

  /** Candidates a season's organizer may pick from. PLAYER: approved roster players with an appearance. TEAM: teams of the season. */
  private async eligible(c: Q, seasonId: string, type: string, ids: string[] | null) {
    if (type === 'PLAYER') {
      return (await c.query(`SELECT sp.id,p.display_name AS label,t.name AS team_name FROM season_players sp JOIN players p ON p.id=sp.player_id JOIN season_teams st ON st.id=sp.season_team_id JOIN teams t ON t.id=st.team_id
        WHERE sp.season_id=$1 AND sp.eligibility_status='APPROVED' AND ${APPEARED} AND ($2::uuid[] IS NULL OR sp.id=ANY($2)) ORDER BY p.display_name,sp.id`, [seasonId, ids])).rows;
    }
    return (await c.query(`SELECT st.id,t.name AS label,NULL::text AS team_name FROM season_teams st JOIN teams t ON t.id=st.team_id WHERE st.season_id=$1 AND ($2::uuid[] IS NULL OR st.id=ANY($2)) ORDER BY t.name,st.id`, [seasonId, ids])).rows;
  }

  async candidates(identity: Identity, q: Row) {
    const seasonId = uuid(q.seasonId); const type = string(q.type ?? 'PLAYER', 'type', 1, 10); if (!TYPES.includes(type)) throw invalid('type', 'PLAYER or TEAM');
    await this.permissions.authorizeView(identity, 'SEASON', seasonId, 'ORGANIZER');
    const rows = (await this.eligible(this.store.pool, seasonId, type, null)).slice(0, 300);
    return { candidateType: type, candidates: rows.map(r => ({ id: r.id, label: r.label, teamName: r.team_name })) };
  }

  async create(identity: Identity, input: unknown, requestId: string) {
    const b = object(input, ['seasonId', 'title', 'description', 'category', 'candidateType', 'candidateIds', 'closesAt', 'resultsVisibility']);
    const seasonId = uuid(b.seasonId); const title = string(b.title, 'title', 3, 120).trim(); const category = string(b.category, 'category', 2, 60).trim();
    if (title.length < 3 || category.length < 2) throw invalid('title', 'Title and category required');
    const description = b.description === undefined || b.description === null ? null : string(b.description, 'description', 0, 500).trim() || null;
    const type = string(b.candidateType, 'candidateType', 1, 10); if (!TYPES.includes(type)) throw invalid('candidateType', 'PLAYER or TEAM');
    const visibility = b.resultsVisibility === undefined ? 'AFTER_CLOSE' : string(b.resultsVisibility, 'resultsVisibility', 1, 20);
    if (!['AFTER_CLOSE', 'LIVE'].includes(visibility)) throw invalid('resultsVisibility', 'AFTER_CLOSE or LIVE');
    if (!Array.isArray(b.candidateIds) || b.candidateIds.length < MIN_CANDIDATES || b.candidateIds.length > MAX_CANDIDATES) throw invalid('candidateIds', `${MIN_CANDIDATES}–${MAX_CANDIDATES} candidates required`);
    const ids = b.candidateIds.map(v => uuid(v)); if (new Set(ids).size !== ids.length) throw invalid('candidateIds', 'Candidates must be distinct');
    const closes = instant(b.closesAt, 'closesAt'); const lead = closes - Date.now();
    if (lead < MIN_LEAD_MS || lead > MAX_LEAD_MS) throw invalid('closesAt', 'Deadline must be between 1 minute and 90 days from now');
    return this.store.transaction(async c => {
      await this.permissions.authorize(identity, 'SEASON', seasonId, 'ORGANIZER', c);
      const found = await this.eligible(c, seasonId, type, ids);
      if (found.length !== ids.length) {
        const ok = new Set(found.map(r => r.id));
        throw new AuthError('INELIGIBLE_CANDIDATE', 'Some candidates are not eligible for this season', 422, { candidateIds: ids.filter(i => !ok.has(i)).map(i => `${i}: not eligible`) });
      }
      const poll = (await c.query(`INSERT INTO award_polls(season_id,created_by,title,description,category,candidate_type,results_visibility,closes_at) VALUES($1,$2,$3,$4,$5,$6,$7,$8) RETURNING id,created_at`,
        [seasonId, identity.userId, title, description, category, type, visibility, new Date(closes).toISOString()])).rows[0];
      for (const r of found) await c.query(`INSERT INTO award_poll_candidates(poll_id,season_id,season_player_id,season_team_id,label) VALUES($1,$2,$3,$4,$5)`, [poll.id, seasonId, type === 'PLAYER' ? r.id : null, type === 'TEAM' ? r.id : null, r.label]);
      await c.query("INSERT INTO award_poll_log(poll_id,event,actor_id,aggregate) VALUES($1,'CREATED',$2,$3)", [poll.id, identity.userId, JSON.stringify({ candidates: found.length })]);
      await this.permissions.audit(c, identity.userId, 'AWARD_POLL_CREATED', 'award_poll', poll.id, null, { seasonId, type, candidates: found.length, closesAt: new Date(closes).toISOString() }, 'Tạo bình chọn giải thưởng', requestId);
      return { id: poll.id, status: 'OPEN', advisoryNotice: ADVISORY_NOTICE };
    });
  }

  async list(identity: Identity, q: Row) {
    const seasonId = q.seasonId === undefined ? null : uuid(q.seasonId);
    const rows = (await this.store.pool.query(`SELECT p.id,p.season_id,s.name AS season_name,s.slug AS season_slug,p.title,p.category,p.candidate_type,p.results_visibility,p.closes_at,p.created_at,
        CASE WHEN p.status='OPEN' AND p.closes_at<=clock_timestamp() THEN 'CLOSED' ELSE p.status END AS status,
        EXISTS(SELECT 1 FROM award_ballots b WHERE b.poll_id=p.id AND b.voter_id=$1) AS voted,
        EXISTS(SELECT 1 FROM role_bindings r WHERE r.user_id=$1 AND r.role='ORGANIZER' AND r.revoked_at IS NULL AND ((r.scope_type='ORGANIZATION' AND r.organization_id=s.organization_id) OR (r.scope_type='SEASON' AND r.season_id=s.id))) AS organizer
      FROM award_polls p JOIN seasons s ON s.id=p.season_id WHERE ($2::uuid IS NULL OR p.season_id=$2)
      AND (s.is_public OR EXISTS(SELECT 1 FROM role_bindings r WHERE r.user_id=$1 AND r.role='ORGANIZER' AND r.revoked_at IS NULL AND ((r.scope_type='ORGANIZATION' AND r.organization_id=s.organization_id) OR (r.scope_type='SEASON' AND r.season_id=s.id))))
      ORDER BY p.created_at DESC,p.id LIMIT 50`, [identity.userId, seasonId])).rows;
    return { advisoryNotice: ADVISORY_NOTICE, polls: rows.map(r => ({ id: r.id, season: { id: r.season_id, name: r.season_name, slug: r.season_slug }, title: r.title, category: r.category, candidateType: r.candidate_type, resultsVisibility: r.results_visibility, closesAt: r.closes_at, status: r.status, voted: r.voted, organizer: r.organizer })) };
  }

  async detail(identity: Identity, id: string) {
    uuid(id); await this.settle(id);
    const c = this.store.pool;
    const p = (await c.query('SELECT p.*,s.name AS season_name,s.slug AS season_slug,s.is_public FROM award_polls p JOIN seasons s ON s.id=p.season_id WHERE p.id=$1', [id])).rows[0];
    if (!p) throw notFound();
    const organizer = await this.organizerOf(c, identity, p.season_id);
    if (!p.is_public && !organizer) throw notFound(); // existence of a private season's poll is not disclosed
    const mine = (await c.query('SELECT id,candidate_id FROM award_ballots WHERE poll_id=$1 AND voter_id=$2', [id, identity.userId])).rows[0];
    const t = await this.tally(c, id); const total = t.reduce((n, r) => n + r.votes, 0);
    const visible = p.status === 'CLOSED' || (p.status === 'OPEN' && p.results_visibility === 'LIVE');
    return { id: p.id, season: { id: p.season_id, name: p.season_name, slug: p.season_slug }, title: p.title, description: p.description, category: p.category, candidateType: p.candidate_type, status: p.status, resultsVisibility: p.results_visibility,
      closesAt: p.closes_at, closedAt: p.closed_at, closeReason: p.close_reason, organizer, canVote: p.status === 'OPEN' && !mine, advisoryNotice: ADVISORY_NOTICE,
      myBallot: mine ? { id: mine.id, candidateId: mine.candidate_id } : null,
      // Stable order independent of votes: the order must never reveal the live ranking while results are hidden.
      candidates: [...t].sort((a, b) => (a.label < b.label ? -1 : a.label > b.label ? 1 : a.id < b.id ? -1 : a.id > b.id ? 1 : 0)).map(r => ({ id: r.id, label: r.label })),
      results: visible ? { visible: true, final: p.status === 'CLOSED', ballots: total, tally: t.map(r => ({ candidateId: r.id, label: r.label, votes: r.votes, percent: total ? Math.round((r.votes / total) * 1000) / 10 : 0 })) }
        : { visible: false, final: false, ballots: organizer && p.status !== 'CANCELLED' ? total : null, tally: [] } };
  }

  /** One final ballot per account per poll. Repeating the SAME choice is an idempotent replay (same ballot id); a DIFFERENT choice is rejected (ALREADY_VOTED, ballots cannot be changed). */
  async vote(identity: Identity, id: string, input: unknown) {
    uuid(id); const b = object(input, ['candidateId']); const candidateId = uuid(b.candidateId);
    await this.store.limit(`poll:vote:${identity.userId}`, 60, 3600);
    return this.store.transaction(async c => {
      const user = (await c.query('SELECT status,email_verified_at FROM users WHERE id=$1', [identity.userId])).rows[0];
      if (!user || user.status !== 'ACTIVE' || !user.email_verified_at) throw new AuthError('EMAIL_NOT_VERIFIED', 'A verified account is required to vote', 403);
      // FOR SHARE: conflicts with close/cancel/settle (FOR UPDATE), so state and deadline are checked against a stable row.
      const p = (await c.query('SELECT p.id,p.season_id,p.status,s.is_public,(p.closes_at<=clock_timestamp()) AS past FROM award_polls p JOIN seasons s ON s.id=p.season_id WHERE p.id=$1 FOR SHARE OF p', [id])).rows[0];
      if (!p) throw notFound();
      if (!p.is_public && !(await this.organizerOf(c, identity, p.season_id))) throw notFound();
      if (p.status === 'CANCELLED') throw conflict('POLL_CANCELLED', 'The poll was cancelled');
      if (p.status !== 'OPEN' || p.past) throw conflict('POLL_CLOSED', 'Voting has ended');
      const cand = (await c.query('SELECT c.id,c.season_player_id,pl.user_id AS player_user FROM award_poll_candidates c LEFT JOIN season_players sp ON sp.id=c.season_player_id LEFT JOIN players pl ON pl.id=sp.player_id WHERE c.id=$1 AND c.poll_id=$2', [candidateId, id])).rows[0];
      if (!cand) throw new AuthError('INELIGIBLE_CANDIDATE', 'Candidate is not part of this poll', 422, { candidateId: ['Not a candidate of this poll'] });
      if (cand.player_user && cand.player_user === identity.userId) throw conflict('SELF_VOTE', 'You cannot vote for yourself');
      const ins = await c.query('INSERT INTO award_ballots(poll_id,voter_id,candidate_id) VALUES($1,$2,$3) ON CONFLICT(poll_id,voter_id) DO NOTHING RETURNING id', [id, identity.userId, candidateId]);
      if (ins.rowCount) return { ballotId: ins.rows[0].id, candidateId, duplicate: false };
      const prev = (await c.query('SELECT id,candidate_id FROM award_ballots WHERE poll_id=$1 AND voter_id=$2', [id, identity.userId])).rows[0];
      if (prev.candidate_id !== candidateId) throw conflict('ALREADY_VOTED', 'You already voted in this poll; ballots cannot be changed');
      return { ballotId: prev.id, candidateId, duplicate: true };
    });
  }

  private async lifecycle(identity: Identity, id: string, input: unknown, requestId: string, to: 'CLOSED' | 'CANCELLED') {
    uuid(id); const b = object(input, ['reason']);
    const reason = b.reason === undefined ? null : string(b.reason, 'reason', 0, 300).trim() || null;
    return this.store.transaction(async c => {
      const probe = (await c.query('SELECT season_id FROM award_polls WHERE id=$1', [id])).rows[0];
      if (!probe) throw denied();
      await this.permissions.authorize(identity, 'SEASON', probe.season_id, 'ORGANIZER', c);
      const p = (await c.query('SELECT status,closes_at<=clock_timestamp() AS past FROM award_polls WHERE id=$1 FOR UPDATE', [id])).rows[0];
      if (p.status === to) return { id, status: to, duplicate: true };
      if (to === 'CLOSED' && p.status === 'CANCELLED') throw conflict('POLL_CANCELLED', 'The poll was cancelled');
      if (to === 'CANCELLED' && p.status !== 'OPEN') throw conflict('POLL_CLOSED', 'Only an open poll can be cancelled');
      const t = await this.tally(c, id);
      await c.query('UPDATE award_polls SET status=$2,closed_at=now(),close_reason=$3 WHERE id=$1', [id, to, reason ?? (p.past ? 'DEADLINE' : null)]);
      await c.query('INSERT INTO award_poll_log(poll_id,event,actor_id,aggregate) VALUES($1,$2,$3,$4) ON CONFLICT DO NOTHING', [id, to === 'CLOSED' ? 'CLOSED' : 'CANCELLED', identity.userId, JSON.stringify({ ballots: t.reduce((n, r) => n + r.votes, 0), tally: to === 'CLOSED' ? t.map(r => ({ candidateId: r.id, votes: r.votes })) : undefined })]);
      await this.permissions.audit(c, identity.userId, to === 'CLOSED' ? 'AWARD_POLL_CLOSED' : 'AWARD_POLL_CANCELLED', 'award_poll', id, { status: p.status }, { status: to, ballots: t.reduce((n, r) => n + r.votes, 0) }, reason ?? (to === 'CLOSED' ? 'Đóng bình chọn' : 'Hủy bình chọn'), requestId);
      return { id, status: to, duplicate: false };
    });
  }
  close(identity: Identity, id: string, input: unknown, requestId: string) { return this.lifecycle(identity, id, input, requestId, 'CLOSED'); }
  cancel(identity: Identity, id: string, input: unknown, requestId: string) { return this.lifecycle(identity, id, input, requestId, 'CANCELLED'); }

  /** Aggregate log (organizer only): lifecycle events with totals; never contains a voter or a voter-to-candidate link. */
  async log(identity: Identity, id: string) {
    uuid(id); await this.settle(id);
    const p = (await this.store.pool.query('SELECT season_id FROM award_polls WHERE id=$1', [id])).rows[0];
    if (!p) throw denied();
    await this.permissions.authorizeView(identity, 'SEASON', p.season_id, 'ORGANIZER');
    const rows = (await this.store.pool.query('SELECT event,actor_id,aggregate,occurred_at FROM award_poll_log WHERE poll_id=$1 ORDER BY occurred_at,id', [id])).rows;
    return { advisoryNotice: ADVISORY_NOTICE, entries: rows.map(r => ({ event: r.event, actorId: r.actor_id, aggregate: r.aggregate, occurredAt: r.occurred_at })) };
  }
}
