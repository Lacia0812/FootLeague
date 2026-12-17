import { Injectable } from '@nestjs/common';
import { AuthStore } from '../auth/store';
import { AuthError, uuid } from '../auth/input';

type Row = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any -- pg rows are untyped
const notFound = () => new AuthError('NOT_FOUND', 'Not found', 404);

/**
 * P21.U5: public team and player pages. Only public seasons and official (confirmed) data; never birth dates, contacts or unconfirmed scores.
 * A team or player with no public season is reported as not found.
 */
@Injectable()
export class ProfilesService {
  constructor(private readonly store: AuthStore) {}

  async team(teamId: string) {
    uuid(teamId); const db = this.store.pool;
    const team = (await db.query(`SELECT t.id,t.name,t.locality FROM teams t WHERE t.id=$1 AND EXISTS(SELECT 1 FROM season_teams st JOIN seasons s ON s.id=st.season_id AND s.is_public WHERE st.team_id=t.id)`, [teamId])).rows[0];
    if (!team) throw notFound();
    const seasons = (await db.query(`SELECT s.id,s.name,s.slug,s.status,s.start_at,st.id AS season_team_id,o.ranking,o.played,o.won,o.drawn,o.lost,o.goals_for,o.goals_against,o.points,g.name AS group_name
      FROM season_teams st JOIN seasons s ON s.id=st.season_id AND s.is_public LEFT JOIN official_standings o ON o.season_team_id=st.id LEFT JOIN groups g ON g.id=o.group_id
      WHERE st.team_id=$1 ORDER BY s.start_at DESC NULLS LAST,s.name`, [teamId])).rows;
    const games = (await db.query(`SELECT m.id,m.status,s.slug,s.name AS season,sa.starts_at,me.id AS me_st,op.snapshot->>'name' AS opponent,op.team_id AS opponent_team,
      CASE WHEN hs.resolved_team_id=me.id THEN 'HOME' ELSE 'AWAY' END AS side,rr.regular_home+COALESCE(rr.extra_home,0) AS h,rr.regular_away+COALESCE(rr.extra_away,0) AS a,rr.winner_id,
      rr.shootout_home AS ph,rr.shootout_away AS pa,v.name AS venue,pi.name AS pitch
      FROM season_teams me JOIN seasons s ON s.id=me.season_id AND s.is_public JOIN matches m ON m.season_id=s.id
      JOIN match_slots hs ON hs.match_id=m.id AND hs.side='HOME' JOIN match_slots aws ON aws.match_id=m.id AND aws.side='AWAY'
      JOIN season_teams op ON op.id=CASE WHEN hs.resolved_team_id=me.id THEN aws.resolved_team_id ELSE hs.resolved_team_id END
      LEFT JOIN schedule_assignments sa ON sa.match_id=m.id AND sa.schedule_version_id=s.published_schedule_id
      LEFT JOIN pitches pi ON pi.id=sa.pitch_id LEFT JOIN venues v ON v.id=pi.venue_id
      LEFT JOIN result_revisions rr ON rr.id=m.confirmed_revision_id
      WHERE me.team_id=$1 AND me.id IN (hs.resolved_team_id,aws.resolved_team_id) AND m.status IN ('CONFIRMED','SCHEDULED','LIVE','POSTPONED','FINISHED','SUBMITTED')
      ORDER BY sa.starts_at NULLS LAST,m.id`, [teamId])).rows;
    // P21.U9: neutral-venue league: no home/away wording, expose the pitch instead (venue · pitch), scores from this team's perspective.
    const where = (g: Row) => g.venue ? (g.pitch ? `${g.venue} · ${g.pitch}` : g.venue) : null;
    const played = games.filter(g => g.status === 'CONFIRMED' && g.h !== null).map(g => {
      const gf = g.side === 'HOME' ? g.h : g.a; const ga = g.side === 'HOME' ? g.a : g.h;
      const outcome = g.winner_id ? (g.winner_id === g.me_st ? 'W' : 'L') : gf > ga ? 'W' : gf < ga ? 'L' : 'D';
      return { id: g.id, season: g.season, slug: g.slug, startsAt: g.starts_at, opponent: g.opponent, opponentTeamId: g.opponent_team, venue: where(g), goalsFor: gf, goalsAgainst: ga,
        penalties: g.ph == null ? null : g.side === 'HOME' ? `${g.ph}–${g.pa}` : `${g.pa}–${g.ph}`, outcome };
    });
    const h2h = new Map<string, Row>();
    for (const p of played) {
      const r = h2h.get(p.opponentTeamId) ?? { teamId: p.opponentTeamId, opponent: p.opponent, played: 0, won: 0, drawn: 0, lost: 0, goalsFor: 0, goalsAgainst: 0 };
      r.played++; r[p.outcome === 'W' ? 'won' : p.outcome === 'D' ? 'drawn' : 'lost']++; r.goalsFor += p.goalsFor; r.goalsAgainst += p.goalsAgainst; h2h.set(p.opponentTeamId, r);
    }
    const upcoming = games.filter(g => ['SCHEDULED', 'POSTPONED', 'LIVE'].includes(g.status)).slice(0, 5).map(g => ({ id: g.id, status: g.status, season: g.season, startsAt: g.starts_at, opponent: g.opponent, opponentTeamId: g.opponent_team, venue: where(g) }));
    const players = (await db.query(`SELECT sp.id,COALESCE(sp.snapshot->>'name',sp.snapshot->>'displayName',p.display_name) AS name,sp.shirt_no,sp.position,s.name AS season,s.slug,
      COALESCE(o.played,0) AS played,COALESCE(o.goals,0) AS goals,COALESCE(o.assists,0) AS assists,COALESCE(o.yellow_cards,0) AS yellow,COALESCE(o.red_cards,0) AS red
      FROM season_players sp JOIN players p ON p.id=sp.player_id JOIN season_teams st ON st.id=sp.season_team_id JOIN seasons s ON s.id=st.season_id AND s.is_public
      LEFT JOIN official_player_stats o ON o.season_player_id=sp.id WHERE st.id=$1 ORDER BY goals DESC,assists DESC,sp.shirt_no`, [seasons[0]?.season_team_id ?? null])).rows;
    const results = [...played].reverse();
    return {
      team: { id: team.id, name: team.name, locality: team.locality },
      totals: { played: played.length, won: played.filter(p => p.outcome === 'W').length, drawn: played.filter(p => p.outcome === 'D').length, lost: played.filter(p => p.outcome === 'L').length,
        goalsFor: played.reduce((n, p) => n + p.goalsFor, 0), goalsAgainst: played.reduce((n, p) => n + p.goalsAgainst, 0) },
      form: results.slice(0, 5).map(p => p.outcome),
      seasons: seasons.map(s => ({ name: s.name, slug: s.slug, status: s.status, group: s.group_name, rank: s.ranking, played: s.played, won: s.won, drawn: s.drawn, lost: s.lost, goalsFor: s.goals_for, goalsAgainst: s.goals_against, points: s.points })),
      results: results.slice(0, 10), upcoming,
      headToHead: [...h2h.values()].sort((a, b) => b.played - a.played || a.opponent.localeCompare(b.opponent)),
      squad: { season: players[0]?.season ?? seasons[0]?.name ?? null, players: players.map(r => ({ id: r.id, name: r.name, shirtNo: r.shirt_no, position: r.position, played: r.played, goals: r.goals, assists: r.assists, yellowCards: r.yellow, redCards: r.red })) },
      scope: 'Chỉ mùa giải công khai và trận đã được BTC xác nhận.',
    };
  }

  async player(seasonPlayerId: string) {
    uuid(seasonPlayerId); const db = this.store.pool;
    const me = (await db.query(`SELECT sp.player_id FROM season_players sp JOIN seasons s ON s.id=sp.season_id AND s.is_public WHERE sp.id=$1`, [seasonPlayerId])).rows[0];
    if (!me) throw notFound();
    const rows = (await db.query(`SELECT sp.id,COALESCE(sp.snapshot->>'name',sp.snapshot->>'displayName',p.display_name) AS name,sp.shirt_no,sp.position,st.team_id,st.snapshot->>'name' AS team,s.name AS season,s.slug,s.start_at,
      COALESCE(o.played,0) AS played,COALESCE(o.goals,0) AS goals,COALESCE(o.assists,0) AS assists,COALESCE(o.yellow_cards,0) AS yellow,COALESCE(o.red_cards,0) AS red
      FROM season_players sp JOIN players p ON p.id=sp.player_id JOIN season_teams st ON st.id=sp.season_team_id JOIN seasons s ON s.id=sp.season_id AND s.is_public
      LEFT JOIN official_player_stats o ON o.season_player_id=sp.id WHERE sp.player_id=$1 ORDER BY s.start_at DESC NULLS LAST`, [me.player_id])).rows;
    const cur = rows.find(r => r.id === seasonPlayerId) ?? rows[0];
    const sum = (k: string) => rows.reduce((n, r) => n + Number(r[k]), 0);
    return {
      player: { id: cur.id, name: cur.name, shirtNo: cur.shirt_no, position: cur.position, teamId: cur.team_id, team: cur.team, season: cur.season, slug: cur.slug },
      career: { seasons: rows.length, played: sum('played'), goals: sum('goals'), assists: sum('assists'), yellowCards: sum('yellow'), redCards: sum('red') },
      seasons: rows.map(r => ({ seasonPlayerId: r.id, season: r.season, slug: r.slug, teamId: r.team_id, team: r.team, shirtNo: r.shirt_no, played: r.played, goals: r.goals, assists: r.assists, yellowCards: r.yellow, redCards: r.red })),
      scope: 'Chỉ mùa giải công khai và trận đã được BTC xác nhận.',
    };
  }
}
