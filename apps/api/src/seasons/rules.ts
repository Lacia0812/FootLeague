import { createHash } from 'node:crypto';
import { AuthError } from '../auth/input';

export type Format = 'LEAGUE' | 'GROUP_KNOCKOUT' | 'KNOCKOUT';
export const FORMATS: readonly Format[] = ['LEAGUE', 'GROUP_KNOCKOUT', 'KNOCKOUT'];
const CRITERIA = ['POINTS', 'GOAL_DIFFERENCE', 'GOALS_FOR', 'HEAD_TO_HEAD_POINTS', 'HEAD_TO_HEAD_GOAL_DIFFERENCE', 'HEAD_TO_HEAD_GOALS_FOR', 'WINS', 'FAIR_PLAY', 'DRAW_LOT'];
const TOP = ['teamCount', 'roster', 'match', 'points', 'ranking', 'discipline', 'league', 'groups', 'knockout', 'scheduling', 'lineup', 'registrationNote'];

type Json = Record<string, unknown>;
const bad = (path: string, message: string): never => { throw new AuthError('INVALID_RULES', 'Rules are not valid for this format', 422, { [path]: [message] }); };
const obj = (v: unknown, path: string, allowed: string[]): Json => {
  if (!v || typeof v !== 'object' || Array.isArray(v)) return bad(path, 'Must be an object');
  for (const k of Object.keys(v)) if (!allowed.includes(k)) bad(`${path}.${k}`, 'Unknown field');
  return v as Json;
};
const int = (v: unknown, path: string, min: number, max: number): number => {
  if (typeof v !== 'number' || !Number.isInteger(v) || v < min || v > max) return bad(path, `Integer ${min}–${max} required`);
  return v;
};
const bool = (v: unknown, path: string): boolean => typeof v === 'boolean' ? v : bad(path, 'Boolean required');

/** Default rules are valid for the format so a draft can be previewed immediately. */
export function defaultRules(format: Format): Json {
  const base: Json = {
    roster: { min: 7, max: 25 },
    match: { halfMinutes: 45, halves: 2 },
    points: { win: 3, draw: 1, loss: 0 },
    ranking: ['POINTS', 'GOAL_DIFFERENCE', 'GOALS_FOR', 'HEAD_TO_HEAD_POINTS', 'DRAW_LOT'],
    discipline: { yellowCardsForSuspension: 3, redCardSuspensionMatches: 1 },
  };
  if (format === 'LEAGUE') return { ...base, teamCount: { min: 4, max: 20 }, league: { doubleRound: true } };
  if (format === 'GROUP_KNOCKOUT') return { ...base, teamCount: { min: 8, max: 32 }, groups: { count: 2, advancePerGroup: 2 }, knockout: { extraTime: true, penaltyShootout: true, thirdPlace: false } };
  const { points: _p, ranking: _r, ...rest } = base; void _p; void _r;
  return { ...rest, teamCount: { min: 4, max: 32 }, knockout: { extraTime: true, penaltyShootout: true, thirdPlace: false } };
}

export function validateRules(format: Format, input: unknown): Json {
  const r = obj(input, 'rules', TOP);
  const teamCount = obj(r.teamCount, 'teamCount', ['min', 'max']);
  const min = int(teamCount.min, 'teamCount.min', 2, 128); const max = int(teamCount.max, 'teamCount.max', 2, 128);
  if (min > max) bad('teamCount', 'min must not exceed max');
  const roster = obj(r.roster, 'roster', ['min', 'max']);
  const rmin = int(roster.min, 'roster.min', 1, 50); const rmax = int(roster.max, 'roster.max', 1, 50);
  if (rmin > rmax) bad('roster', 'min must not exceed max');
  const match = obj(r.match, 'match', ['halfMinutes', 'halves', 'maxSubstitutions', 'maxSubstitutionWindows']);
  if (match.maxSubstitutions !== undefined) int(match.maxSubstitutions, 'match.maxSubstitutions', 0, 15);
  if (match.maxSubstitutionWindows !== undefined) int(match.maxSubstitutionWindows, 'match.maxSubstitutionWindows', 1, 10);
  int(match.halfMinutes, 'match.halfMinutes', 5, 60); int(match.halves, 'match.halves', 2, 2);
  const d = obj(r.discipline, 'discipline', ['yellowCardsForSuspension', 'redCardSuspensionMatches']);
  int(d.yellowCardsForSuspension, 'discipline.yellowCardsForSuspension', 1, 10); int(d.redCardSuspensionMatches, 'discipline.redCardSuspensionMatches', 1, 10);
  if (r.scheduling !== undefined) { // optional scheduling hard limits (H6); defaults 48h team rest, 30' pitch buffer, halves+15' duration
    const sc = obj(r.scheduling, 'scheduling', ['teamRestMinutes', 'pitchBufferMinutes', 'matchMinutes']);
    if (sc.teamRestMinutes !== undefined) int(sc.teamRestMinutes, 'scheduling.teamRestMinutes', 0, 20160);
    if (sc.pitchBufferMinutes !== undefined) int(sc.pitchBufferMinutes, 'scheduling.pitchBufferMinutes', 0, 240);
    if (sc.matchMinutes !== undefined) int(sc.matchMinutes, 'scheduling.matchMinutes', 30, 240);
  }
  if (r.lineup !== undefined) { // optional lineup limits (BR-03): at most 11 on the pitch, at least 7 to start
    const l = obj(r.lineup, 'lineup', ['startersMax', 'startersMin', 'substitutesMax', 'submitDeadlineMinutes']);
    const smax = l.startersMax === undefined ? 11 : int(l.startersMax, 'lineup.startersMax', 1, 11); const smin = l.startersMin === undefined ? 7 : int(l.startersMin, 'lineup.startersMin', 1, 11);
    if (smin > smax) bad('lineup', 'startersMin must not exceed startersMax');
    if (l.substitutesMax !== undefined) int(l.substitutesMax, 'lineup.substitutesMax', 0, 15);
    if (l.submitDeadlineMinutes !== undefined) int(l.submitDeadlineMinutes, 'lineup.submitDeadlineMinutes', 0, 1440);
  }
  if (r.registrationNote !== undefined && (typeof r.registrationNote !== 'string' || r.registrationNote.length > 1000)) bad('registrationNote', 'At most 1000 characters');
  const needsTable = format !== 'KNOCKOUT';
  if (needsTable) {
    const p = obj(r.points, 'points', ['win', 'draw', 'loss']);
    const w = int(p.win, 'points.win', 0, 10); const dr = int(p.draw, 'points.draw', 0, 10); const l = int(p.loss, 'points.loss', 0, 10);
    if (!(w > dr && dr >= l)) bad('points', 'Requires win > draw >= loss');
    if (!Array.isArray(r.ranking) || r.ranking.length < 1 || r.ranking.length > CRITERIA.length || new Set(r.ranking).size !== r.ranking.length || r.ranking.some(c => !CRITERIA.includes(c as string))) bad('ranking', 'Unique known criteria required');
    const ranking = r.ranking as string[];
    if (ranking[0] !== 'POINTS') bad('ranking', 'POINTS must be first');
    if (!ranking.includes('DRAW_LOT')) bad('ranking', 'DRAW_LOT must close the tie-break chain');
    if (ranking[ranking.length - 1] !== 'DRAW_LOT') bad('ranking', 'DRAW_LOT must be last');
  } else if (r.points !== undefined || r.ranking !== undefined) bad('points', 'Knockout format does not use a points table');
  if (format === 'LEAGUE') {
    bool(obj(r.league, 'league', ['doubleRound']).doubleRound, 'league.doubleRound');
    if (r.groups !== undefined || r.knockout !== undefined) bad('groups', 'Not applicable to league format');
    if (min < 3) bad('teamCount.min', 'League needs at least 3 teams');
  } else {
    const k = obj(r.knockout, 'knockout', ['extraTime', 'penaltyShootout', 'thirdPlace']);
    bool(k.extraTime, 'knockout.extraTime'); bool(k.thirdPlace, 'knockout.thirdPlace');
    if (bool(k.penaltyShootout, 'knockout.penaltyShootout') === false) bad('knockout.penaltyShootout', 'A knockout draw needs a deciding method');
    if (r.league !== undefined) bad('league', 'Not applicable to this format');
    if (format === 'GROUP_KNOCKOUT') {
      const g = obj(r.groups, 'groups', ['count', 'advancePerGroup']);
      const count = int(g.count, 'groups.count', 2, 16); const adv = int(g.advancePerGroup, 'groups.advancePerGroup', 1, 8);
      if (min < count * 3) bad('teamCount.min', 'Each group needs at least 3 teams');
      if (adv >= Math.floor(min / count)) bad('groups.advancePerGroup', 'Must be fewer than the smallest group size');
      if (count * adv < 2 || (count * adv & (count * adv - 1)) !== 0) bad('groups', 'Advancing teams in total must be a power of two (2, 4, 8 ...)');
    } else if (r.groups !== undefined) bad('groups', 'Not applicable to knockout format');
  }
  return canonical(r) as Json;
}

/** Stable key order so identical rules always have identical checksum. */
export function canonical(value: unknown): unknown {
  if (Array.isArray(value)) return value.map(canonical);
  if (value && typeof value === 'object') return Object.fromEntries(Object.keys(value).sort().map(k => [k, canonical((value as Json)[k])]));
  return value;
}
export const checksum = (rules: unknown): string => createHash('sha256').update(JSON.stringify(canonical(rules))).digest('hex');

/** Lower-case, accent-free text used for Vietnamese accent-insensitive search. */
export function fold(text: string): string {
  return text.normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/đ/g, 'd').replace(/Đ/g, 'd').toLowerCase().replace(/\s+/g, ' ').trim();
}
export function slugify(text: string): string {
  return fold(text).replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 80).replace(/-+$/, '');
}
