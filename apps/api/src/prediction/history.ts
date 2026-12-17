import { HistoryMatch } from './features';

type Q = { query: (sql: string, params?: unknown[]) => Promise<{ rows: Record<string, unknown>[] }> };

/**
 * Historical OFFICIAL matches usable for EX-08 (SRS 12.3): confirmed, PLAYED (never administrative decisions), non-synthetic seasons,
 * kickoff known, both teams resolved. The label/scores are the 90-minute `regular_home/regular_away` ONLY - extra time and shootouts are never read.
 * HOME is a slot label, not evidence of a team's own venue. Unknown venue advantage is conservatively false.
 * scripts/p19-export-dataset.cjs exports exactly the matches this query returns (asserted in test/prediction.test.cjs).
 */
export const HISTORY_SQL = `SELECT m.id AS match_id, floor(extract(epoch FROM COALESCE(m.actual_started_at, sa.starts_at))*1000)::bigint AS kickoff_ms,
    ht.team_id AS home, atm.team_id AS away, rr.regular_home, rr.regular_away, false AS home_adv
  FROM matches m JOIN seasons s ON s.id=m.season_id AND NOT s.synthetic
  JOIN result_revisions rr ON rr.id=m.confirmed_revision_id AND rr.match_id=m.id AND rr.outcome_type='PLAYED'
  JOIN match_slots hs ON hs.match_id=m.id AND hs.side='HOME' JOIN match_slots aws ON aws.match_id=m.id AND aws.side='AWAY'
  JOIN season_teams ht ON ht.id=hs.resolved_team_id JOIN season_teams atm ON atm.id=aws.resolved_team_id
  LEFT JOIN schedule_assignments sa ON sa.match_id=m.id AND sa.schedule_version_id=s.published_schedule_id
  WHERE m.status='CONFIRMED' AND COALESCE(m.actual_started_at, sa.starts_at) IS NOT NULL`;

const toMatch = (r: Record<string, unknown>): HistoryMatch => ({ matchId: String(r.match_id), kickoffMs: Number(r.kickoff_ms), home: String(r.home), away: String(r.away), homeGoals: Number(r.regular_home), awayGoals: Number(r.regular_away), homeAdv: Boolean(r.home_adv) });

/** All qualifying matches that kicked off strictly before `beforeMs` (or all when omitted). */
export async function loadHistory(c: Q, beforeMs?: number): Promise<HistoryMatch[]> {
  const rows = beforeMs === undefined ? (await c.query(`${HISTORY_SQL} ORDER BY kickoff_ms, m.id`)).rows
    : (await c.query(`SELECT * FROM (${HISTORY_SQL}) h WHERE h.kickoff_ms<$1 ORDER BY h.kickoff_ms, h.match_id`, [beforeMs])).rows;
  return rows.map(toMatch);
}

export async function liveCounts(c: Q) {
  const r = (await c.query(`SELECT count(*)::int AS total, count(*) FILTER (WHERE regular_home>regular_away)::int AS home,
    count(*) FILTER (WHERE regular_home=regular_away)::int AS draw, count(*) FILTER (WHERE regular_home<regular_away)::int AS away FROM (${HISTORY_SQL}) h`)).rows[0];
  return { total: Number(r.total), HOME: Number(r.home), DRAW: Number(r.draw), AWAY: Number(r.away) };
}
