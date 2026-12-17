import { createHash } from 'node:crypto';

/**
 * EX-08 feature definition. MUST stay identical to workers/predictor/feature_spec.json + features.py; test/prediction.test.cjs proves
 * it on a shared fixture (workers/predictor/fixtures/parity_fixture.json) and asserts the hash equals the JSON file's hash.
 */
export const FEATURE_SPEC = {
  name: 'footleague-ex08-features', version: 1, label: 'REGULAR_TIME_90_HOME_DRAW_AWAY', classes: ['HOME', 'DRAW', 'AWAY'],
  features: ['elo_diff', 'home_adv', 'form_diff', 'gf_diff', 'ga_diff', 'strength_diff'],
  elo: { initial: 1500, k: 20, home_advantage: 60, scale: 400 },
  form: { window: 5, prior_points: 1, max_points_per_match: 3 },
  goals: { prior_matches: 3, prior_goals: 1.3 },
  home_advantage_rule: 'LEAGUE_SEASON_ONLY',
  history_rule: 'official PLAYED matches with kickoff strictly before the target kickoff; 90-minute scores only',
};
export const CLASS_ORDER = ['HOME', 'DRAW', 'AWAY'] as const;
const sortKeys = (v: unknown): unknown => Array.isArray(v) ? v.map(sortKeys) : v && typeof v === 'object' ? Object.fromEntries(Object.keys(v).sort().map(k => [k, sortKeys((v as Record<string, unknown>)[k])])) : v;
export const specHash = (spec: unknown = FEATURE_SPEC) => createHash('sha256').update(JSON.stringify(sortKeys(spec)), 'ascii').digest('hex');
export const FEATURE_SPEC_HASH = specHash();

export interface HistoryMatch { matchId: string; kickoffMs: number; home: string; away: string; homeGoals: number; awayGoals: number; homeAdv: boolean | number }

interface Team { elo: number; points: number[]; n: number; gf: number; ga: number }
const outcome = (m: HistoryMatch) => m.homeGoals > m.awayGoals ? 0 : m.homeGoals === m.awayGoals ? 1 : 2;
const byTime = (a: HistoryMatch, b: HistoryMatch) => a.kickoffMs - b.kickoffMs || (a.matchId < b.matchId ? -1 : a.matchId > b.matchId ? 1 : 0);

class Ratings {
  private teams = new Map<string, Team>();
  private team(id: string): Team { let t = this.teams.get(id); if (!t) { t = { elo: FEATURE_SPEC.elo.initial, points: [], n: 0, gf: 0, ga: 0 }; this.teams.set(id, t); } return t; }
  private expected(diff: number) { return 1 / (1 + Math.pow(10, -diff / FEATURE_SPEC.elo.scale)); }
  private form(t: Team) { const f = FEATURE_SPEC.form; const last = t.points.slice(-f.window); return (last.reduce((s, p) => s + p, 0) + (f.window - last.length) * f.prior_points) / (f.window * f.max_points_per_match); }
  private goals(t: Team): [number, number] { const g = FEATURE_SPEC.goals; const d = t.n + g.prior_matches; const p = g.prior_matches * g.prior_goals; return [(t.gf + p) / d, (t.ga + p) / d]; }
  features(home: string, away: string, homeAdv: boolean | number): number[] {
    const e = FEATURE_SPEC.elo; const h = this.team(home); const a = this.team(away); const ha = homeAdv ? e.home_advantage : 0;
    const [hgf, hga] = this.goals(h); const [agf, aga] = this.goals(a);
    const v: Record<string, number> = { elo_diff: (h.elo - a.elo) / e.scale, home_adv: homeAdv ? 1 : 0, form_diff: this.form(h) - this.form(a), gf_diff: hgf - agf, ga_diff: hga - aga, strength_diff: this.expected(h.elo + ha - a.elo) - 0.5 };
    return FEATURE_SPEC.features.map(name => v[name]);
  }
  apply(m: HistoryMatch): void {
    const e = FEATURE_SPEC.elo; const h = this.team(m.home); const a = this.team(m.away); const ha = m.homeAdv ? e.home_advantage : 0; const label = outcome(m);
    const delta = e.k * ((label === 0 ? 1 : label === 1 ? 0.5 : 0) - this.expected(h.elo + ha - a.elo));
    h.elo += delta; a.elo -= delta;
    h.points.push(label === 0 ? 3 : label === 1 ? 1 : 0); a.points.push(label === 2 ? 3 : label === 1 ? 1 : 0);
    h.n++; a.n++; h.gf += m.homeGoals; h.ga += m.awayGoals; a.gf += m.awayGoals; a.ga += m.homeGoals;
  }
}

/** Features for a match kicking off at `kickoffMs`: ONLY history with kickoff STRICTLY before it is read (no same-instant, no later matches, no own label). */
export function featuresAt(history: HistoryMatch[], home: string, away: string, kickoffMs: number, homeAdv: boolean | number): number[] {
  const ratings = new Ratings();
  for (const m of history.filter(h => h.kickoffMs < kickoffMs).sort(byTime)) ratings.apply(m);
  return ratings.features(home, away, homeAdv);
}

export interface Coefficients { classOrder: string[]; features: string[]; weights: number[][]; intercept: number[] }
export function softmax(c: Coefficients, x: number[]): number[] {
  const z = c.weights.map((row, i) => row.reduce((s, w, j) => s + w * x[j], 0) + c.intercept[i]);
  const top = Math.max(...z); const ex = z.map(v => Math.exp(v - top)); const sum = ex.reduce((s, v) => s + v, 0);
  return ex.map(v => v / sum);
}
/** Largest-remainder rounding to integer basis points summing to exactly 10000 (same rule as features.basis_points). */
export function basisPoints(p: number[]): number[] {
  const total = p.reduce((s, v) => s + v, 0); const scaled = p.map(v => v / total * 10000); const base = scaled.map(Math.floor);
  const short = 10000 - base.reduce((s, v) => s + v, 0);
  [...p.keys()].sort((a, b) => (scaled[b] - base[b]) - (scaled[a] - base[a]) || a - b).slice(0, short).forEach(i => { base[i]++; });
  return base;
}
/** home + draw + away === 1 in IEEE arithmetic (verified exhaustively over all 50,015,001 basis-point triples): away falls back to 1-(home+draw) when bp/10000 would not sum exactly. */
export function exactProbabilities(bp: number[]) {
  const home = bp[0] / 10000; const draw = bp[1] / 10000; let away = bp[2] / 10000;
  if (home + draw + away !== 1) away = 1 - (home + draw);
  return { home, draw, away };
}
