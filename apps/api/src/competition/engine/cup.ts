import { createHash } from 'node:crypto';
import { circleLeg, EngineError, FixtureInput, prng, seededOrder } from './fixtures';
import { isCutoffResolved, StandingRow } from './standings';

/** Where a bracket slot gets its team from. Names are never stored as strings; sources reference ids, groups or matches (BR-11). */
export type Source =
  | { kind: 'TEAM'; team: string }
  | { kind: 'WINNER' | 'LOSER'; match: string }
  | { kind: 'GROUP_RANK'; group: string; rank: number };

export interface PlannedMatch {
  key: string; stage: 'GROUP' | 'KNOCKOUT'; group?: string; round: number; label: string; home: Source; away: Source;
}
export interface CupPlan {
  algorithm: 'cup-v1'; format: 'GROUP_KNOCKOUT' | 'KNOCKOUT'; seed: number; order: string[];
  groups: { name: string; teams: string[] }[]; groupRounds: number; rounds: number; matches: PlannedMatch[];
  byes: { team: string; seed: number; entersRound: number }[]; mapping: string[]; thirdPlace: boolean;
  summary: { matches: number; groupMatches: number; knockoutMatches: number; byes: number };
  checksum: string;
}

const isPowerOfTwo = (n: number) => n >= 1 && (n & (n - 1)) === 0;
const unsupported = (message: string) => new EngineError('UNSUPPORTED_CONFIG', message);
const groupName = (i: number) => String.fromCharCode(65 + i);

/** BR-08: equal groups of at least 3, equal advancing slots per group, total slots a power of two. Anything else is reported, never "fixed". */
export function validateCupConfig(input: FixtureInput): string[] {
  const errors: string[] = []; const n = input.teams.length;
  if (new Set(input.teams).size !== n) errors.push('teams must be unique');
  if (!Number.isInteger(input.seed) || input.seed < 0 || input.seed > 0xffffffff) errors.push('seed must be an unsigned 32-bit integer');
  if (input.format === 'GROUP_KNOCKOUT') {
    const g = input.groups;
    if (!g || !Number.isInteger(g.count) || !Number.isInteger(g.advancePerGroup)) return [...errors, 'groups.count and groups.advancePerGroup are required'];
    if (g.count < 2) errors.push('at least 2 groups are required');
    else if (n % g.count !== 0) errors.push(`${n} teams cannot be split into ${g.count} equal groups`);
    else {
      const size = n / g.count;
      if (size < 3) errors.push('each group needs at least 3 teams');
      if (g.advancePerGroup < 1 || g.advancePerGroup >= size) errors.push('advancePerGroup must be at least 1 and below the group size');
      if (!isPowerOfTwo(g.count * g.advancePerGroup) || g.count * g.advancePerGroup < 2) errors.push('total advancing teams must be a power of two');
    }
  } else if (n < 3) errors.push('knockout needs at least 3 teams');
  if (input.pots) {
    const flat = input.pots.flat();
    if (new Set(flat).size !== flat.length || flat.length !== n || flat.some(t => !input.teams.includes(t))) errors.push('pots must partition the teams exactly');
    else if (input.format === 'GROUP_KNOCKOUT' && input.groups && input.pots.some(p => p.length % input.groups!.count !== 0)) errors.push('every pot size must be a multiple of the group count');
    if (input.format === 'KNOCKOUT') errors.push('pots apply to group draws; use seeding for knockout');
  }
  return errors;
}

function assignGroups(input: FixtureInput): { groups: { name: string; teams: string[] }[]; order: string[] } {
  const count = input.groups!.count;
  const groups = Array.from({ length: count }, (_, i) => ({ name: groupName(i), teams: [] as string[] }));
  if (input.pots) {
    // One team of every pot per group (pot sizes are multiples of the group count); each pot is shuffled with its own derived seed.
    input.pots.forEach((pot, p) => {
      const sorted = [...pot].sort(); const next = prng((input.seed + Math.imul(p + 1, 0x9e3779b1)) >>> 0);
      for (let i = sorted.length - 1; i > 0; i--) { const j = Math.floor(next() * (i + 1)); [sorted[i], sorted[j]] = [sorted[j], sorted[i]]; }
      sorted.forEach((team, k) => groups[k % count].teams.push(team));
    });
    return { groups, order: groups.flatMap(g => g.teams) };
  }
  const order = seededOrder(input.teams, input.seed, input.seeding);
  order.forEach((team, k) => { // snake distribution keeps strong and weak seeds balanced
    const row = Math.floor(k / count); const col = k % count;
    groups[row % 2 === 0 ? col : count - 1 - col].teams.push(team);
  });
  return { groups, order };
}

/** Number of first-round byes for a knockout of n teams (bracket rounded up to a power of two). */
export const byeCount = (n: number) => 2 ** Math.ceil(Math.log2(Math.max(1, n))) - n;

/**
 * P21.K1: byes go to the first `byeCount` positions of the (random or explicit) order. Teams the organizer marked "no bye" are moved
 * out of those positions: the first eligible teams of the same order take their place, everything else keeps its relative order.
 * Deterministic for a given seed and list, so the draw stays reproducible.
 */
export function withoutByes(order: string[], noBye?: string[]): string[] {
  if (!noBye?.length) return order;
  const blocked = new Set(noBye); const k = byeCount(order.length);
  const eligible = order.filter(t => !blocked.has(t));
  if (eligible.length < k) throw new EngineError('NO_BYE_IMPOSSIBLE', `${k} bye(s) needed but only ${eligible.length} team(s) may receive one`);
  const top = eligible.slice(0, k); const rest = order.filter(t => !top.includes(t));
  return [...top, ...rest];
}

/** Standard seeding positions: q=8 -> 1,8,4,5,2,7,3,6 (adjacent leaves meet in round one). */
export function bracketPositions(q: number): number[] {
  let arr = [1];
  while (arr.length < q) { const m = arr.length * 2; arr = arr.flatMap(x => [x, m + 1 - x]); }
  return arr;
}

const labelFor = (matchesInRound: number, index: number, round: number) =>
  matchesInRound === 1 ? 'Final' : matchesInRound === 2 ? `SF${index}` : matchesInRound === 4 ? `QF${index}` : matchesInRound === 8 ? `R16-${index}` : `R${round}-${index}`;

/** Builds the knockout tree from leaves in bracket order (null = bye). Byes create no match, so they add no goals, wins or points. */
function buildTree(leaves: (Source | null)[], offset: number, seedOf: (s: Source) => number | undefined) {
  const matches: PlannedMatch[] = []; const byes: CupPlan['byes'] = [];
  let current = leaves; let round = 1;
  while (current.length > 1) {
    const next: (Source | null)[] = []; const planned: { key: string; slot: number; home: Source; away: Source }[] = [];
    for (let i = 0; i < current.length; i += 2) {
      const a = current[i]; const b = current[i + 1];
      if (a === null || b === null) {
        const advancing = (a ?? b) as Source; next.push(advancing);
        if (advancing.kind === 'TEAM') byes.push({ team: advancing.team, seed: seedOf(advancing) ?? 0, entersRound: offset + round + 1 });
        continue;
      }
      const key = `R${round}M${i / 2 + 1}`; planned.push({ key, slot: i / 2 + 1, home: a, away: b }); next.push({ kind: 'WINNER', match: key });
    }
    const size = current.length / 2;
    planned.forEach(p => matches.push({ key: p.key, stage: 'KNOCKOUT', round: offset + round, label: labelFor(size, p.slot, round), home: p.home, away: p.away }));
    current = next as (Source | null)[]; round++;
  }
  return { matches, byes, rounds: round - 1 };
}

export function generateCup(input: FixtureInput): CupPlan {
  const errors = validateCupConfig(input);
  if (errors.length) throw unsupported(errors.join('; '));
  const thirdPlace = input.thirdPlace === true;
  let groups: CupPlan['groups'] = []; let order: string[]; let groupMatches: PlannedMatch[] = []; let groupRounds = 0; const mapping: string[] = [];
  let leaves: (Source | null)[]; let offset = 0;
  let seedOf: (s: Source) => number | undefined = () => undefined;

  if (input.format === 'GROUP_KNOCKOUT') {
    const { count, advancePerGroup: adv } = input.groups!;
    ({ groups, order } = assignGroups(input));
    for (const g of groups) {
      const { fixtures, perLeg } = circleLeg(g.teams); groupRounds = Math.max(groupRounds, perLeg);
      fixtures.forEach((f, i) => groupMatches.push({ key: `${g.name}-${i + 1}`, stage: 'GROUP', group: g.name, round: f.round, label: `Bảng ${g.name}`, home: { kind: 'TEAM', team: f.home }, away: { kind: 'TEAM', team: f.away } }));
    }
    groupMatches = groupMatches.sort((x, y) => x.round - y.round || x.key.localeCompare(y.key));
    // Cross-pairing (BR-09): within a pair of adjacent groups, rank i meets rank adv+1-i of the other group (A1-B2, B1-A2 ...).
    const first: PlannedMatch[] = []; // placeholder shape reused for ordering only
    for (let i = 1; i <= adv; i++) {
      for (let p = 0; p < count; p += 2) {
        const g = groupName(p); const h = groupName(p + 1); const other = adv + 1 - i;
        const swap = i % 2 === 0; // alternate home side so A1-B2 / B1-A2 as published
        const left: Source = swap ? { kind: 'GROUP_RANK', group: h, rank: other } : { kind: 'GROUP_RANK', group: g, rank: i };
        const right: Source = swap ? { kind: 'GROUP_RANK', group: g, rank: i } : { kind: 'GROUP_RANK', group: h, rank: other };
        first.push({ key: '', stage: 'KNOCKOUT', round: 0, label: '', home: left, away: right });
        mapping.push(`${(left as { group: string; rank: number }).group}${(left as { rank: number }).rank}-${(right as { group: string }).group}${(right as { rank: number }).rank}`);
      }
    }
    leaves = first.flatMap(m => [m.home, m.away]);
    offset = groupRounds;
  } else {
    order = withoutByes(seededOrder(input.teams, input.seed, input.seeding), input.noBye);
    const q = 2 ** Math.ceil(Math.log2(order.length));
    const seedIndex = new Map(order.map((t, i) => [t, i + 1]));
    seedOf = s => (s.kind === 'TEAM' ? seedIndex.get(s.team) : undefined);
    leaves = bracketPositions(q).map(seed => (seed <= order.length ? { kind: 'TEAM', team: order[seed - 1] } as Source : null));
  }

  const tree = buildTree(leaves, offset, seedOf);
  const knockout = tree.matches;
  if (thirdPlace) {
    const semis = knockout.filter(m => m.label.startsWith('SF'));
    if (semis.length !== 2) throw unsupported('A third-place match needs two real semifinal matches');
    const final = knockout.find(m => m.label === 'Final')!;
    knockout.push({ key: 'T3', stage: 'KNOCKOUT', round: final.round, label: 'Tranh hạng ba', home: { kind: 'LOSER', match: semis[0].key }, away: { kind: 'LOSER', match: semis[1].key } });
  }
  const matches = [...groupMatches, ...knockout];
  const body = { algorithm: 'cup-v1', order, groups, matches, byes: tree.byes };
  return {
    algorithm: 'cup-v1', format: input.format as CupPlan['format'], seed: input.seed, order, groups, groupRounds, rounds: offset + tree.rounds, matches, byes: tree.byes, mapping, thirdPlace,
    summary: { matches: matches.length, groupMatches: groupMatches.length, knockoutMatches: knockout.length, byes: tree.byes.length },
    checksum: createHash('sha256').update(JSON.stringify(body)).digest('hex'),
  };
}

// ---------- Advancement: only official, fully decided data may fill a slot ----------
export interface SlotContext { qualifiers: Record<string, string>; winners: Record<string, string>; losers: Record<string, string> }
export function resolveSource(source: Source, ctx: SlotContext): string | null {
  if (source.kind === 'TEAM') return source.team;
  if (source.kind === 'GROUP_RANK') return ctx.qualifiers[`${source.group}${source.rank}`] ?? null;
  return (source.kind === 'WINNER' ? ctx.winners : ctx.losers)[source.match] ?? null;
}
/** Teams currently known for every match slot; unresolved slots stay null (never guessed). */
export function resolveBracket(plan: CupPlan, ctx: SlotContext): Record<string, { home: string | null; away: string | null }> {
  return Object.fromEntries(plan.matches.map(m => [m.key, { home: resolveSource(m.home, ctx), away: resolveSource(m.away, ctx) }]));
}

export interface GroupState { name: string; rows: StandingRow[]; expectedMatches: number; officialMatches: number }
export interface GroupAdvancement { qualifiers: Record<string, string>; blocked: { group: string; reason: 'MATCHES_PENDING' | 'TIE_PENDING' }[] }
/** Group slots (A1, A2 ...) are filled only when every group match is official and no tie straddles the cut (FR-25). */
export function resolveGroupAdvancement(groups: GroupState[], advancePerGroup: number): GroupAdvancement {
  const qualifiers: Record<string, string> = {}; const blocked: GroupAdvancement['blocked'] = [];
  for (const g of groups) {
    if (g.officialMatches < g.expectedMatches) { blocked.push({ group: g.name, reason: 'MATCHES_PENDING' }); continue; }
    if (!isCutoffResolved(g.rows, advancePerGroup)) { blocked.push({ group: g.name, reason: 'TIE_PENDING' }); continue; }
    // Inside the advancing set every rank must also be individually decided, otherwise A1/A2 would be a guess.
    const top = g.rows.slice(0, advancePerGroup);
    if (top.some(r => r.tied)) { blocked.push({ group: g.name, reason: 'TIE_PENDING' }); continue; }
    top.forEach((r, i) => { qualifiers[`${g.name}${i + 1}`] = r.teamId; });
  }
  return { qualifiers, blocked };
}
