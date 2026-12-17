/**
 * Pure lineup rules (FR-17, BR-03/05). No database or clock: the service loads facts and this module judges them,
 * so the same function runs at submission and again right before kick-off (a ban issued in between is caught).
 */
export interface LineupLimits { startersMax: number; startersMin: number; substitutesMax: number }
export interface RosterPlayer {
  id: string; eligibility: 'APPROVED' | 'SUSPENDED' | 'WITHDRAWN';
  /** Approved suspension still to be served at this match (BR-05). */
  suspended: boolean;
  /** Proposed/under-review discipline or cards in a match whose result is not confirmed yet. */
  pendingDiscipline: boolean;
}
export interface LineupInput { starters: { id: string; position?: string }[]; substitutes: string[]; captainId: string | null; goalkeeperId: string | null; formation?: string | null }
export type LineupCode =
  | 'STARTERS_TOO_FEW' | 'STARTERS_TOO_MANY' | 'SUBSTITUTES_TOO_MANY' | 'DUPLICATE_PLAYER' | 'PLAYER_NOT_IN_TEAM' | 'PLAYER_NOT_APPROVED'
  | 'PLAYER_SUSPENDED' | 'GOALKEEPER_REQUIRED' | 'GOALKEEPER_NOT_STARTER' | 'CAPTAIN_REQUIRED' | 'CAPTAIN_NOT_IN_LINEUP' | 'FORMATION_INVALID' | 'DISCIPLINE_PENDING';
export interface LineupIssue { code: LineupCode; playerId?: string; severity: 'ERROR' | 'WARNING'; message: string }

export const defaultLimits: LineupLimits = { startersMax: 11, startersMin: 7, substitutesMax: 9 };

/** `strict` = pre-kick-off recheck: unresolved discipline blocks the player instead of only warning. */
export function validateLineup(input: LineupInput, roster: Map<string, RosterPlayer>, limits: LineupLimits, opts: { strict: boolean }): LineupIssue[] {
  const out: LineupIssue[] = []; const add = (code: LineupCode, message: string, playerId?: string, severity: 'ERROR' | 'WARNING' = 'ERROR') => out.push({ code, message, playerId, severity });
  const ids = [...input.starters.map(s => s.id), ...input.substitutes];
  if (new Set(ids).size !== ids.length) add('DUPLICATE_PLAYER', 'A player appears twice in the lineup');
  if (input.starters.length < limits.startersMin) add('STARTERS_TOO_FEW', `At least ${limits.startersMin} starters are required`);
  if (input.starters.length > limits.startersMax) add('STARTERS_TOO_MANY', `At most ${limits.startersMax} starters are allowed`);
  if (input.substitutes.length > limits.substitutesMax) add('SUBSTITUTES_TOO_MANY', `At most ${limits.substitutesMax} substitutes are allowed`);
  for (const id of new Set(ids)) {
    const p = roster.get(id);
    if (!p) { add('PLAYER_NOT_IN_TEAM', 'Player is not on the approved roster of this team', id); continue; }
    if (p.eligibility !== 'APPROVED') add('PLAYER_NOT_APPROVED', 'Player is not approved for this season', id);
    if (p.suspended) add('PLAYER_SUSPENDED', 'Player has a suspension to serve in this match', id);
    if (p.pendingDiscipline) add('DISCIPLINE_PENDING', 'Discipline for this player is not decided yet', id, opts.strict ? 'ERROR' : 'WARNING');
  }
  const starterIds = new Set(input.starters.map(s => s.id));
  if (!input.goalkeeperId) add('GOALKEEPER_REQUIRED', 'Exactly one goalkeeper must be chosen');
  else if (!starterIds.has(input.goalkeeperId)) add('GOALKEEPER_NOT_STARTER', 'The goalkeeper must be one of the starters');
  if (!input.captainId) add('CAPTAIN_REQUIRED', 'A captain must be chosen');
  else if (!ids.includes(input.captainId)) add('CAPTAIN_NOT_IN_LINEUP', 'The captain must be in the lineup');
  if (input.formation) {
    const parts = input.formation.split('-').map(Number);
    if (!/^\d(-\d){1,4}$/.test(input.formation) || parts.some(n => n < 1) || parts.reduce((a, b) => a + b, 0) !== input.starters.length - 1) add('FORMATION_INVALID', 'Formation must add up to the outfield starters (e.g. 4-4-2 for 11 starters)');
  }
  return out;
}
export const blocking = (issues: LineupIssue[]) => issues.filter(i => i.severity === 'ERROR');
