import { CupPlan, generateCup, validateCupConfig } from './cup';
import { EngineError, FixtureInput, FixturePlan, FormatKind, generateLeague, validateFixtureInput } from './fixtures';
import { Advancement, AdvancementInput, calculateStandings, resolveAdvancement, StandingRow, StandingsInput } from './standings';

export * from './fixtures';
export * from './cup';
export * from './standings';

/** One strategy per format sharing the same contract (SRS §7). LEAGUE (P06), GROUP_KNOCKOUT and KNOCKOUT (P07). */
export interface CompetitionStrategy {
  validateRules(input: FixtureInput): string[];
  generateFixtures(input: FixtureInput): FixturePlan | CupPlan;
  calculateStandings(input: StandingsInput): StandingRow[];
  resolveAdvancement(input: AdvancementInput): Advancement;
}
const league: CompetitionStrategy = { validateRules: validateFixtureInput, generateFixtures: generateLeague, calculateStandings, resolveAdvancement };
const cup: CompetitionStrategy = { validateRules: validateCupConfig, generateFixtures: generateCup, calculateStandings, resolveAdvancement };
export function strategyFor(format: FormatKind): CompetitionStrategy {
  if (format === 'LEAGUE') return league;
  if (format === 'GROUP_KNOCKOUT' || format === 'KNOCKOUT') return cup;
  throw new EngineError('FORMAT_NOT_IMPLEMENTED', `${format} is not a known format`);
}
/** Dispatcher kept for callers that only need the plan. */
export function generateFixtures(input: FixtureInput): FixturePlan | CupPlan { return strategyFor(input.format).generateFixtures(input); }
