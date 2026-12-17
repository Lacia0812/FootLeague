import { EngineError } from './fixtures';

export const CRITERIA = ['POINTS', 'GOAL_DIFFERENCE', 'GOALS_FOR', 'HEAD_TO_HEAD_POINTS', 'HEAD_TO_HEAD_GOAL_DIFFERENCE', 'HEAD_TO_HEAD_GOALS_FOR', 'WINS', 'FAIR_PLAY', 'DRAW_LOT'] as const;
export type Criterion = typeof CRITERIA[number];
const H2H: Criterion[] = ['HEAD_TO_HEAD_POINTS', 'HEAD_TO_HEAD_GOAL_DIFFERENCE', 'HEAD_TO_HEAD_GOALS_FOR'];

/** Only confirmed (official) results may enter a standings calculation; provisional data is rejected by type and at runtime. */
export interface OfficialResult { matchId?: string; home: string; away: string; homeGoals: number; awayGoals: number; official: true }
export interface PointAdjustment { teamId: string; points: number; reason: string; approvedBy: string }
export interface StandingsInput {
  teams: string[];
  results: OfficialResult[];
  criteria: Criterion[];
  points: { win: number; draw: number; loss: number };
  adjustments?: PointAdjustment[];
  fairPlay?: Record<string, number>;   // lower is better; computed from official events by the caller
  drawLot?: string[];                  // recorded draw-lot outcome, best to worst; only used by the DRAW_LOT criterion
}
export interface StandingRow {
  teamId: string; rank: number; position: number;
  played: number; wins: number; draws: number; losses: number; goalsFor: number; goalsAgainst: number; goalDifference: number;
  adjustment: number; points: number; fairPlay: number;
  tied: boolean;            // shares its rank with at least one other team after every configured criterion
  pending: boolean;         // same as tied: needs an organizer decision; never resolved by ID or name
  decidedBy: Criterion | null;
}
interface Stat { wins: number; draws: number; losses: number; gf: number; ga: number; adj: number }

export function validateStandingsInput(input: StandingsInput): string[] {
  const errors: string[] = []; const teams = new Set(input.teams);
  if (teams.size !== input.teams.length) errors.push('teams must be unique');
  if (!input.criteria.length || new Set(input.criteria).size !== input.criteria.length || input.criteria.some(c => !CRITERIA.includes(c))) errors.push('criteria must be unique known values');
  if (input.criteria[0] !== 'POINTS') errors.push('POINTS must be the first criterion');
  const { win, draw, loss } = input.points;
  if (![win, draw, loss].every(Number.isInteger) || !(win > draw && draw >= loss)) errors.push('points require win > draw >= loss');
  for (const r of input.results) {
    if ((r as { official?: unknown }).official !== true) errors.push('only official results are allowed');
    else if (!teams.has(r.home) || !teams.has(r.away) || r.home === r.away) errors.push('result references unknown team or a team against itself');
    else if (![r.homeGoals, r.awayGoals].every(g => Number.isInteger(g) && g >= 0)) errors.push('goals must be non-negative integers');
  }
  for (const a of input.adjustments ?? []) {
    if (!teams.has(a.teamId) || !Number.isInteger(a.points) || a.points === 0 || !a.reason?.trim() || !a.approvedBy?.trim()) errors.push('adjustment needs team, non-zero points, reason and approver');
  }
  return errors;
}

function tally(teams: string[], results: OfficialResult[]): Map<string, Stat> {
  const stats = new Map(teams.map(t => [t, { wins: 0, draws: 0, losses: 0, gf: 0, ga: 0, adj: 0 }]));
  for (const r of results) {
    const h = stats.get(r.home)!; const a = stats.get(r.away)!;
    h.gf += r.homeGoals; h.ga += r.awayGoals; a.gf += r.awayGoals; a.ga += r.homeGoals;
    if (r.homeGoals > r.awayGoals) { h.wins++; a.losses++; } else if (r.homeGoals < r.awayGoals) { a.wins++; h.losses++; } else { h.draws++; a.draws++; }
  }
  return stats;
}

/** Contract: calculateStandings. Ties are only split by configured criteria; leftovers stay tied (rank shared) and pending. */
export function calculateStandings(input: StandingsInput): StandingRow[] {
  const errors = validateStandingsInput(input);
  if (errors.length) throw new EngineError('INVALID_INPUT', [...new Set(errors)].join('; '));
  const { win, draw, loss } = input.points;
  const stats = tally(input.teams, input.results);
  for (const a of input.adjustments ?? []) stats.get(a.teamId)!.adj += a.points;
  const pts = (s: Stat) => s.wins * win + s.draws * draw + s.losses * loss;
  const total = (t: string) => pts(stats.get(t)!) + stats.get(t)!.adj;
  const gd = (t: string) => stats.get(t)!.gf - stats.get(t)!.ga;
  const fair = (t: string) => input.fairPlay?.[t] ?? 0;
  const decided = new Map<string, Criterion | null>(input.teams.map(t => [t, null]));

  // Mini-table over the "base" group (BR-15): one set of figures reused by every consecutive head-to-head criterion.
  const mini = (base: string[]) => {
    const set = new Set(base);
    const table = tally(base, input.results.filter(r => set.has(r.home) && set.has(r.away)));
    return (t: string) => { const s = table.get(t)!; return { points: pts(s), gd: s.gf - s.ga, gf: s.gf }; };
  };
  const value = (criterion: Criterion, t: string, h2h: ReturnType<typeof mini> | null): number => {
    switch (criterion) {
      case 'POINTS': return total(t);
      case 'GOAL_DIFFERENCE': return gd(t);
      case 'GOALS_FOR': return stats.get(t)!.gf;
      case 'WINS': return stats.get(t)!.wins;
      case 'FAIR_PLAY': return -fair(t); // lower penalty ranks higher
      case 'HEAD_TO_HEAD_POINTS': return h2h!(t).points;
      case 'HEAD_TO_HEAD_GOAL_DIFFERENCE': return h2h!(t).gd;
      case 'HEAD_TO_HEAD_GOALS_FOR': return h2h!(t).gf;
      default: return 0;
    }
  };

  // Splits a tied group into ordered classes; each class is [better..worse]. Remaining ties stay as multi-team classes.
  function split(group: string[], index: number, base: string[] | null, h2h: ReturnType<typeof mini> | null): string[][] {
    if (group.length === 1 || index >= input.criteria.length) return [group];
    const criterion = input.criteria[index];
    let nextBase = base; let nextH2h = h2h;
    if (H2H.includes(criterion)) {
      if (!h2h || !base) { nextBase = group; nextH2h = mini(group); }  // new head-to-head block: the current group is the "origin group"
    } else { nextBase = null; nextH2h = null; }
    if (criterion === 'DRAW_LOT') {
      const order = input.drawLot ?? [];
      if (!group.every(t => order.includes(t))) return split(group, index + 1, nextBase, nextH2h);
      group.forEach(t => decided.set(t, criterion));
      return [...group].sort((x, y) => order.indexOf(x) - order.indexOf(y)).map(t => [t]);
    }
    const buckets = new Map<number, string[]>();
    for (const t of group) { const v = value(criterion, t, nextH2h); buckets.set(v, [...(buckets.get(v) ?? []), t]); }
    if (buckets.size > 1) for (const t of group) decided.set(t, criterion);
    return [...buckets.entries()].sort((x, y) => y[0] - x[0]).flatMap(([, members]) => split(members, index + 1, nextBase, nextH2h));
  }

  const classes = split([...input.teams], 0, null, null);
  const rows: StandingRow[] = []; let before = 0;
  for (const cls of classes) {
    const tied = cls.length > 1;
    // Display order inside an unresolved class is by team id for stability only; it never decides qualification.
    for (const teamId of tied ? [...cls].sort() : cls) {
      const s = stats.get(teamId)!;
      rows.push({
        teamId, rank: before + 1, position: rows.length + 1, played: s.wins + s.draws + s.losses, wins: s.wins, draws: s.draws, losses: s.losses,
        goalsFor: s.gf, goalsAgainst: s.ga, goalDifference: gd(teamId), adjustment: s.adj, points: total(teamId), fairPlay: fair(teamId),
        tied, pending: tied, decidedBy: decided.get(teamId) ?? null,
      });
    }
    before += cls.length;
  }
  return rows;
}

/** A qualification cut is safe only if no unresolved tie straddles it (FR-25: never decide a slot while a tie is open). */
export function isCutoffResolved(rows: StandingRow[], slots: number): boolean {
  if (slots <= 0 || slots >= rows.length) return true;
  return !(rows[slots - 1].tied && rows[slots - 1].rank === rows[slots].rank);
}

export interface AdvancementInput { rows: StandingRow[]; expectedMatches: number; officialMatches: number; slots?: number }
export interface Advancement { complete: boolean; champion: string | null; qualified: string[]; blocked: 'MATCHES_PENDING' | 'TIE_PENDING' | null }
/** Contract: resolveAdvancement (league flavour). Group/knockout resolution is added with their strategies in P07. */
export function resolveAdvancement(input: AdvancementInput): Advancement {
  if (input.officialMatches < input.expectedMatches) return { complete: false, champion: null, qualified: [], blocked: 'MATCHES_PENDING' };
  const slots = input.slots ?? 1;
  if (!isCutoffResolved(input.rows, slots)) return { complete: false, champion: null, qualified: [], blocked: 'TIE_PENDING' };
  const qualified = input.rows.slice(0, slots).map(r => r.teamId);
  return { complete: true, champion: slots === 1 ? qualified[0] : null, qualified, blocked: null };
}
