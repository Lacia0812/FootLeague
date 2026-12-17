import { createHash } from 'node:crypto';

/** Pure Competition Engine: no framework, database or clock access. Same input => same output. */
export type FormatKind = 'LEAGUE' | 'GROUP_KNOCKOUT' | 'KNOCKOUT';

export interface Fixture { round: number; leg: 1 | 2; home: string; away: string }
export interface Rest { round: number; team: string }
export interface FixtureInput {
  format: FormatKind;
  teams: string[];            // season_team ids
  seed: number;               // 32-bit unsigned integer, stored so a draw can be reproduced
  seeding?: string[];         // explicit order (fixed positions); when present no shuffle happens
  doubleRound?: boolean;      // league: two legs with home/away swapped (default true)
  groups?: { count: number; advancePerGroup: number }; // group + knockout (BR-08)
  thirdPlace?: boolean;       // knockout: add the third-place match between semifinal losers
  pots?: string[][];          // seeded pots for the group draw (strongest pot first); each pot has a multiple of `count` teams
  noBye?: string[];           // knockout (P21.K1): teams the organizer excludes from first-round byes; the draw stays random otherwise
}
export interface FixturePlan {
  algorithm: 'circle-v1';
  seed: number;
  order: string[];            // team order actually used (reproducible from seed or seeding)
  rounds: number;
  fixtures: Fixture[];
  rests: Rest[];              // odd team count: who rests when. Never a fake opponent.
  summary: { matches: number; perTeam: Record<string, { home: number; away: number; rests: number }> };
  checksum: string;
}

export class EngineError extends Error {
  constructor(readonly code: string, message: string) { super(message); }
}

/** Small deterministic PRNG (mulberry32); Math.random is never used so draws are reproducible. */
export function prng(seed: number): () => number {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

export function seededOrder(teams: string[], seed: number, seeding?: string[]): string[] {
  if (seeding) {
    if (seeding.length !== teams.length || new Set(seeding).size !== teams.length || seeding.some(t => !teams.includes(t))) {
      throw new EngineError('INVALID_SEEDING', 'Seeding must list every team exactly once');
    }
    return [...seeding];
  }
  const order = [...teams].sort(); // canonical start so the result depends only on the seed, not on input order
  const next = prng(seed);
  for (let i = order.length - 1; i > 0; i--) {
    const j = Math.floor(next() * (i + 1));
    [order[i], order[j]] = [order[j], order[i]];
  }
  return order;
}

/** Contract: validateRules — engine-level checks only (the API validates the full rule document). */
export function validateFixtureInput(input: FixtureInput): string[] {
  const errors: string[] = [];
  if (!Number.isInteger(input.seed) || input.seed < 0 || input.seed > 0xffffffff) errors.push('seed must be an unsigned 32-bit integer');
  if (new Set(input.teams).size !== input.teams.length) errors.push('teams must be unique');
  if (input.teams.some(t => typeof t !== 'string' || !t)) errors.push('team ids must be non-empty strings');
  if (input.format === 'LEAGUE' && input.teams.length < 3) errors.push('league needs at least 3 teams');
  return errors;
}

/** Circle method for one leg. An odd team count gets a rest position (never a fake opponent). */
export function circleLeg(order: string[]): { fixtures: Fixture[]; rests: Rest[]; perLeg: number } {
  const slots: (string | null)[] = [...order];
  if (slots.length % 2 === 1) slots.push(null);
  const m = slots.length; const perLeg = m - 1;
  const fixed = slots[0]; let rotating = slots.slice(1);
  const fixtures: Fixture[] = []; const rests: Rest[] = [];
  for (let r = 0; r < perLeg; r++) {
    const arrangement = [fixed, ...rotating];
    for (let i = 0; i < m / 2; i++) {
      const a = arrangement[i]; const b = arrangement[m - 1 - i];
      if (a === null || b === null) { rests.push({ round: r + 1, team: (a ?? b) as string }); continue; }
      const homeFirst = i === 0 ? r % 2 === 0 : (r + i) % 2 === 0; // alternate orientation to avoid long home/away runs
      fixtures.push({ round: r + 1, leg: 1, home: homeFirst ? a : b, away: homeFirst ? b : a });
    }
    rotating = [rotating[rotating.length - 1], ...rotating.slice(0, -1)];
  }
  return { fixtures, rests, perLeg };
}

function league(input: FixtureInput): FixturePlan {
  const errors = validateFixtureInput(input);
  if (errors.length) throw new EngineError('INVALID_INPUT', errors.join('; '));
  const order = seededOrder(input.teams, input.seed, input.seeding);
  const { fixtures: first, rests, perLeg } = circleLeg(order);
  const fixtures = [...first];
  let rounds = perLeg;
  if (input.doubleRound !== false) {
    for (const f of first) fixtures.push({ round: f.round + perLeg, leg: 2, home: f.away, away: f.home });
    for (const rest of [...rests]) rests.push({ round: rest.round + perLeg, team: rest.team });
    rounds = perLeg * 2;
  }
  const perTeam: FixturePlan['summary']['perTeam'] = Object.fromEntries(order.map(t => [t, { home: 0, away: 0, rests: 0 }]));
  for (const f of fixtures) { perTeam[f.home].home++; perTeam[f.away].away++; }
  for (const rest of rests) perTeam[rest.team].rests++;
  const body = { algorithm: 'circle-v1', order, fixtures, rests };
  return {
    algorithm: 'circle-v1', seed: input.seed, order, rounds, fixtures, rests, summary: { matches: fixtures.length, perTeam },
    checksum: createHash('sha256').update(JSON.stringify(body)).digest('hex'),
  };
}

/** Contract: generateFixtures. League returns round-robin fixtures; group/knockout formats return a CupPlan (see cup.ts). */
export function generateLeague(input: FixtureInput): FixturePlan { return league(input); }
