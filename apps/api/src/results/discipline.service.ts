import { Injectable } from '@nestjs/common';
import { AuthStore } from '../auth/store';
import { Permissions } from '../auth/permissions';
import { Identity } from '../auth/sessions';
import { AuthError, object, string, uuid } from '../auth/input';

const conflict = (code: string, message: string) => new AuthError(code, message, 409);
const invalid = (field: string, message: string) => new AuthError('INVALID_INPUT', 'Check the highlighted fields', 422, { [field]: [message] });

/** FR-26: suspension decisions (proposed by the system, decided by the organizer) and appeals. Never rewrites official results. */
@Injectable()
export class DisciplineService {
  constructor(private readonly store: AuthStore, private readonly permissions: Permissions) {}

  async list(identity: Identity, seasonId: string) {
    uuid(seasonId); await this.permissions.authorizeView(identity, 'SEASON', seasonId, 'ORGANIZER');
    const rows = (await this.store.pool.query(`SELECT d.id,d.status,d.reason,d.games,d.starts_at,d.ends_at,d.version,d.created_at,sp.id AS player_id,COALESCE(sp.snapshot->>'name',sp.snapshot->>'displayName',p.display_name,'') AS player,st.snapshot->>'name' AS team,
      (SELECT count(*)::int FROM suspension_services s WHERE s.decision_id=d.id) AS served FROM discipline_decisions d JOIN season_players sp ON sp.id=d.season_player_id JOIN players p ON p.id=sp.player_id JOIN season_teams st ON st.id=sp.season_team_id
      WHERE d.season_id=$1 ORDER BY d.created_at DESC`, [seasonId])).rows;
    const appeals = (await this.store.pool.query('SELECT id,discipline_id,match_id,status,body,decision,deadline,version FROM appeals WHERE season_id=$1 ORDER BY created_at DESC', [seasonId])).rows;
    return { decisions: rows.map(r => ({ id: r.id, status: r.status, reason: r.reason, games: r.games, startsAt: r.starts_at, endsAt: r.ends_at, version: r.version, playerId: r.player_id, player: r.player, team: r.team, served: r.served, remaining: r.games === null ? null : Math.max(0, r.games - r.served) })),
      appeals: appeals.map(a => ({ id: a.id, disciplineId: a.discipline_id, matchId: a.match_id, status: a.status, body: a.body, decision: a.decision, deadline: a.deadline, version: a.version })) };
  }

  /** Approve (with the number of matches), reject, or revoke. Optimistic version check; every change is audited with the reason. */
  async decide(identity: Identity, seasonId: string, decisionId: string, input: unknown, requestId: string) {
    uuid(seasonId); uuid(decisionId); await this.permissions.authorize(identity, 'SEASON', seasonId, 'ORGANIZER');
    const b = object(input, ['action', 'games', 'reason', 'expectedVersion']);
    if (!['APPROVE', 'REJECT', 'REVOKE'].includes(b.action as string)) throw invalid('action', 'APPROVE, REJECT or REVOKE');
    const reason = string(b.reason, 'reason', 3, 300).trim();
    if (typeof b.expectedVersion !== 'number') throw invalid('expectedVersion', 'Required');
    let games: number | null = null;
    if (b.action === 'APPROVE' && b.games !== undefined) { if (typeof b.games !== 'number' || !Number.isInteger(b.games) || b.games < 1 || b.games > 20) throw invalid('games', 'Integer 1–20'); games = b.games; }
    return this.store.transaction(async c => {
      const d = (await c.query('SELECT * FROM discipline_decisions WHERE id=$1 AND season_id=$2 FOR UPDATE', [decisionId, seasonId])).rows[0];
      if (!d) throw new AuthError('NOT_FOUND', 'Decision not found', 404);
      if (d.version !== b.expectedVersion) throw conflict('STALE_DECISION', 'The decision was changed by someone else');
      const allowed: Record<string, string[]> = { APPROVE: ['PROPOSED', 'REVIEW_REQUIRED'], REJECT: ['PROPOSED', 'REVIEW_REQUIRED'], REVOKE: ['APPROVED'] };
      if (!allowed[b.action as string].includes(d.status)) throw conflict('INVALID_STATE', `A ${d.status} decision cannot be ${(b.action as string).toLowerCase()}d`);
      const status = b.action === 'APPROVE' ? 'APPROVED' : b.action === 'REJECT' ? 'REJECTED' : 'REVOKED';
      await c.query('UPDATE discipline_decisions SET status=$2,games=COALESCE($3,games),approver_id=$4,updated_at=now() WHERE id=$1', [decisionId, status, games, identity.userId]);
      await this.permissions.audit(c, identity.userId, 'DISCIPLINE_' + status, 'discipline_decision', decisionId, { status: d.status, games: d.games }, { status, games: games ?? d.games }, reason, requestId);
      return { id: decisionId, status, version: d.version + 1 };
    });
  }

  async appeal(identity: Identity, seasonId: string, input: unknown, requestId: string) {
    uuid(seasonId); const b = object(input, ['disciplineId', 'body']); const disciplineId = uuid(b.disciplineId); const body = string(b.body, 'body', 10, 2000).trim();
    const d = (await this.store.pool.query('SELECT st.team_id FROM discipline_decisions d JOIN season_players sp ON sp.id=d.season_player_id JOIN season_teams st ON st.id=sp.season_team_id WHERE d.id=$1 AND d.season_id=$2', [disciplineId, seasonId])).rows[0];
    if (!d) throw new AuthError('FORBIDDEN', 'Permission denied', 403);
    await this.permissions.authorize(identity, 'TEAM', d.team_id, 'TEAM_MANAGER');
    return this.store.transaction(async c => {
      const a = (await c.query("INSERT INTO appeals(season_id,discipline_id,submitted_by,body,deadline) VALUES($1,$2,$3,$4,now()+interval '7 days') RETURNING id", [seasonId, disciplineId, identity.userId, body])).rows[0];
      await c.query("UPDATE discipline_decisions SET status='REVIEW_REQUIRED',updated_at=now() WHERE id=$1 AND status='PROPOSED'", [disciplineId]);
      await this.permissions.audit(c, identity.userId, 'APPEAL_SUBMITTED', 'appeal', a.id, null, { disciplineId }, 'Team appeal', requestId);
      return { id: a.id, status: 'OPEN' };
    });
  }

  async decideAppeal(identity: Identity, seasonId: string, appealId: string, input: unknown, requestId: string) {
    uuid(seasonId); uuid(appealId); await this.permissions.authorize(identity, 'SEASON', seasonId, 'ORGANIZER');
    const b = object(input, ['outcome', 'decision', 'expectedVersion']);
    if (b.outcome !== 'ACCEPTED' && b.outcome !== 'REJECTED') throw invalid('outcome', 'ACCEPTED or REJECTED'); const decision = string(b.decision, 'decision', 3, 1000).trim();
    if (typeof b.expectedVersion !== 'number') throw invalid('expectedVersion', 'Required');
    return this.store.transaction(async c => {
      const a = (await c.query('SELECT * FROM appeals WHERE id=$1 AND season_id=$2 FOR UPDATE', [appealId, seasonId])).rows[0];
      if (!a) throw new AuthError('NOT_FOUND', 'Appeal not found', 404);
      if (a.version !== b.expectedVersion) throw conflict('STALE_APPEAL', 'The appeal was changed by someone else');
      if (!['OPEN', 'IN_REVIEW'].includes(a.status)) throw conflict('INVALID_STATE', 'The appeal is already decided');
      await c.query('UPDATE appeals SET status=$2,decision=$3,decided_by=$4,updated_at=now(),version=version+1 WHERE id=$1', [appealId, b.outcome, decision, identity.userId]);
      if (b.outcome === 'ACCEPTED' && a.discipline_id) await c.query("UPDATE discipline_decisions SET status='REVOKED',updated_at=now() WHERE id=$1 AND status IN ('PROPOSED','APPROVED','REVIEW_REQUIRED')", [a.discipline_id]);
      await this.permissions.audit(c, identity.userId, 'APPEAL_' + b.outcome, 'appeal', appealId, { status: a.status }, { status: b.outcome }, decision, requestId);
      return { id: appealId, status: b.outcome };
    });
  }
}
