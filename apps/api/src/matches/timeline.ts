/**
 * Pure match-centre engine (FR-18–21, BR-03/04/12): phase state machine, timeline replay, shootout.
 * No database, clock or framework. The service replays the *effective* events through this module before
 * every write, so a correction that would make a later event illegal is rejected as a whole (TC-15).
 */
export type Phase = 'NOT_STARTED' | 'FIRST_HALF' | 'HALF_TIME' | 'SECOND_HALF' | 'EXTRA_TIME_1' | 'EXTRA_BREAK' | 'EXTRA_TIME_2' | 'SHOOTOUT' | 'ENDED';
export type Command = 'KICK_OFF' | 'END_FIRST_HALF' | 'START_SECOND_HALF' | 'END_REGULAR_TIME' | 'START_EXTRA_TIME' | 'END_EXTRA_FIRST' | 'START_EXTRA_SECOND' | 'END_EXTRA_TIME' | 'START_SHOOTOUT' | 'END_SHOOTOUT';
export const COMMANDS: readonly Command[] = ['KICK_OFF', 'END_FIRST_HALF', 'START_SECOND_HALF', 'END_REGULAR_TIME', 'START_EXTRA_TIME', 'END_EXTRA_FIRST', 'START_EXTRA_SECOND', 'END_EXTRA_TIME', 'START_SHOOTOUT', 'END_SHOOTOUT'];
export type Period = 'FIRST_HALF' | 'SECOND_HALF' | 'EXTRA_TIME_1' | 'EXTRA_TIME_2';
export const PERIOD_RANK: Record<Period, number> = { FIRST_HALF: 1, SECOND_HALF: 2, EXTRA_TIME_1: 3, EXTRA_TIME_2: 4 };
export const PHASE_PERIOD: Partial<Record<Phase, Period>> = { FIRST_HALF: 'FIRST_HALF', SECOND_HALF: 'SECOND_HALF', EXTRA_TIME_1: 'EXTRA_TIME_1', EXTRA_TIME_2: 'EXTRA_TIME_2' };

export class MatchError extends Error { constructor(readonly code: string, message: string, readonly playerId?: string) { super(message); } }

export interface TransitionContext { decisive: boolean; extraTime: boolean; penaltyShootout: boolean; tied: boolean; shootoutDecided: boolean }
/** Server-side phase machine. The device clock never decides anything: the caller passes the command, the server answers with the next phase. */
export function transition(phase: Phase, command: Command, ctx: TransitionContext): Phase {
  const bad = (message: string): never => { throw new MatchError('INVALID_TRANSITION', message); };
  switch (command) {
    case 'KICK_OFF': return phase === 'NOT_STARTED' ? 'FIRST_HALF' : bad('The match has already started');
    case 'END_FIRST_HALF': return phase === 'FIRST_HALF' ? 'HALF_TIME' : bad('Not in the first half');
    case 'START_SECOND_HALF': return phase === 'HALF_TIME' ? 'SECOND_HALF' : bad('Not at half time');
    case 'END_REGULAR_TIME':
      if (phase !== 'SECOND_HALF') return bad('Not in the second half');
      if (ctx.decisive && ctx.tied) return bad(ctx.extraTime ? 'A knockout match level after 90 minutes needs extra time' : ctx.penaltyShootout ? 'A knockout match level after 90 minutes needs a shootout' : 'A knockout match needs a winner');
      return 'ENDED';
    case 'START_EXTRA_TIME':
      if (phase !== 'SECOND_HALF') return bad('Extra time follows the second half');
      if (!ctx.decisive || !ctx.tied) return bad('Extra time is only played when a decisive match is level');
      return ctx.extraTime ? 'EXTRA_TIME_1' : bad('The rules do not allow extra time');
    case 'END_EXTRA_FIRST': return phase === 'EXTRA_TIME_1' ? 'EXTRA_BREAK' : bad('Not in the first extra period');
    case 'START_EXTRA_SECOND': return phase === 'EXTRA_BREAK' ? 'EXTRA_TIME_2' : bad('Not in the extra-time break');
    case 'END_EXTRA_TIME':
      if (phase !== 'EXTRA_TIME_2') return bad('Not in the second extra period');
      if (ctx.decisive && ctx.tied) return bad(ctx.penaltyShootout ? 'Level after extra time: start the shootout' : 'A knockout match needs a winner');
      return 'ENDED';
    case 'START_SHOOTOUT':
      if (!ctx.penaltyShootout) return bad('The rules do not allow a penalty shootout');
      if (!ctx.decisive || !ctx.tied) return bad('A shootout is only played when a decisive match is level');
      if (phase === 'EXTRA_TIME_2' || (phase === 'SECOND_HALF' && !ctx.extraTime)) return 'SHOOTOUT';
      return bad('The shootout follows extra time (or the second half when extra time is not used)');
    case 'END_SHOOTOUT': return phase === 'SHOOTOUT' ? (ctx.shootoutDecided ? 'ENDED' : bad('The shootout is not decided yet')) : bad('Not in a shootout');
    default: return bad('Unknown command');
  }
}

// ---------- Timeline replay ----------
export type EventType = 'GOAL' | 'OWN_GOAL' | 'ASSIST' | 'YELLOW_CARD' | 'RED_CARD' | 'SUBSTITUTION';
export interface TimelineEvent {
  id: string; type: EventType; teamId: string; playerId: string; relatedId?: string | null; period: Period; minute: number; added: number; sequence: number; phase?: string | null;
}
export interface SideSetup { teamId: string; starters: string[]; substitutes: string[] }
export interface ReplayConfig { maxSubstitutions: number; maxSubstitutionWindows: number; minOnPitch: number }
export const defaultReplayConfig: ReplayConfig = { maxSubstitutions: 5, maxSubstitutionWindows: 3, minOnPitch: 7 };
export interface PlayerTally { goals: number; assists: number; yellows: number; reds: number; ownGoals: number; fairPlay: number; sentOff: 'RED' | 'SECOND_YELLOW' | null }
export interface Replay {
  regular: { home: number; away: number }; extra: { home: number; away: number };
  players: Map<string, PlayerTally>; onPitch: { home: string[]; away: string[] }; substitutions: { home: number; away: number };
  fairPlay: { home: number; away: number }; alerts: { code: 'BELOW_MINIMUM_PLAYERS'; teamId: string }[];
}

export const eventOrder = (a: TimelineEvent, b: TimelineEvent) => PERIOD_RANK[a.period] - PERIOD_RANK[b.period] || a.minute - b.minute || a.added - b.added || a.sequence - b.sequence;

export function replay(events: TimelineEvent[], home: SideSetup, away: SideSetup, config: ReplayConfig = defaultReplayConfig): Replay {
  const side = (teamId: string) => teamId === home.teamId ? 'home' as const : teamId === away.teamId ? 'away' as const : null;
  const state = {
    home: { pitch: new Set(home.starters), bench: new Set(home.substitutes), squad: new Set([...home.starters, ...home.substitutes]), used: 0, windows: new Set<string>() },
    away: { pitch: new Set(away.starters), bench: new Set(away.substitutes), squad: new Set([...away.starters, ...away.substitutes]), used: 0, windows: new Set<string>() },
  };
  const players = new Map<string, PlayerTally>(); const tally = (id: string) => { let t = players.get(id); if (!t) { t = { goals: 0, assists: 0, yellows: 0, reds: 0, ownGoals: 0, fairPlay: 0, sentOff: null }; players.set(id, t); } return t; };
  const out: Replay = { regular: { home: 0, away: 0 }, extra: { home: 0, away: 0 }, players, onPitch: { home: [], away: [] }, substitutions: { home: 0, away: 0 }, fairPlay: { home: 0, away: 0 }, alerts: [] };
  const sentOff = new Set<string>(); const sorted = [...events].sort(eventOrder);
  for (const e of sorted) {
    const s = side(e.teamId); if (!s) throw new MatchError('TEAM_NOT_IN_MATCH', 'Event team does not play in this match', e.playerId);
    const st = state[s]; const other = s === 'home' ? 'away' : 'home';
    if (!Number.isInteger(e.minute) || e.minute < 0 || !Number.isInteger(e.added) || e.added < 0) throw new MatchError('INVALID_MINUTE', 'Minute must be a non-negative integer', e.playerId);
    const needPitch = (id: string) => { if (sentOff.has(id)) throw new MatchError('PLAYER_SENT_OFF', 'The player was already sent off', id); if (!st.pitch.has(id)) throw new MatchError('PLAYER_NOT_ON_PITCH', 'The player is not on the pitch at that time', id); };
    switch (e.type) {
      case 'GOAL': case 'OWN_GOAL': {
        needPitch(e.playerId);
        if (e.type === 'GOAL') {
          if (e.relatedId) { if (e.relatedId === e.playerId) throw new MatchError('ASSIST_INVALID', 'A player cannot assist their own goal', e.relatedId); needPitch(e.relatedId); tally(e.relatedId).assists++; }
          tally(e.playerId).goals++;
        } else { if (e.relatedId) throw new MatchError('ASSIST_INVALID', 'An own goal has no assist', e.relatedId); tally(e.playerId).ownGoals++; }
        const scoring = e.type === 'GOAL' ? s : other; const bucket = e.period === 'EXTRA_TIME_1' || e.period === 'EXTRA_TIME_2' ? out.extra : out.regular; bucket[scoring]++;
        break;
      }
      case 'ASSIST': throw new MatchError('USE_RELATED_PLAYER', 'Record the assist on the goal (relatedPlayerId), not as a separate event', e.playerId);
      case 'YELLOW_CARD': case 'RED_CARD': {
        if (e.relatedId) throw new MatchError('RELATED_NOT_ALLOWED', 'A card has no related player', e.relatedId);
        if (sentOff.has(e.playerId)) throw new MatchError('PLAYER_SENT_OFF', 'The player was already sent off', e.playerId);
        if (!st.squad.has(e.playerId)) throw new MatchError('PLAYER_NOT_IN_LINEUP', 'The player is not in the match lineup', e.playerId);
        const t = tally(e.playerId);
        if (e.type === 'YELLOW_CARD') { t.yellows++; if (t.yellows >= 2) { t.sentOff = 'SECOND_YELLOW'; sentOff.add(e.playerId); st.pitch.delete(e.playerId); st.bench.delete(e.playerId); } }
        else { t.reds++; t.sentOff = 'RED'; sentOff.add(e.playerId); st.pitch.delete(e.playerId); st.bench.delete(e.playerId); }
        break;
      }
      case 'SUBSTITUTION': {
        if (!e.relatedId) throw new MatchError('SUBSTITUTE_REQUIRED', 'A substitution needs the incoming player');
        needPitch(e.playerId);
        if (sentOff.has(e.relatedId) || !st.bench.has(e.relatedId)) throw new MatchError('SUBSTITUTE_UNAVAILABLE', 'The incoming player is not an unused substitute', e.relatedId);
        if (st.used + 1 > config.maxSubstitutions) throw new MatchError('SUBSTITUTION_LIMIT', `At most ${config.maxSubstitutions} substitutions are allowed`, e.playerId);
        const duringBreak = e.phase === 'HALF_TIME' || e.phase === 'EXTRA_BREAK'; // half-time changes do not use a window (BR-04)
        const key = `${e.period}:${e.minute}:${e.added}`;
        if (!duringBreak && !st.windows.has(key) && st.windows.size + 1 > config.maxSubstitutionWindows) throw new MatchError('SUBSTITUTION_WINDOWS_LIMIT', `At most ${config.maxSubstitutionWindows} substitution windows are allowed`, e.playerId);
        if (!duringBreak) st.windows.add(key);
        st.pitch.delete(e.playerId); st.bench.delete(e.relatedId); st.pitch.add(e.relatedId); st.used++;
        break;
      }
    }
  }
  for (const s of ['home', 'away'] as const) {
    out.onPitch[s] = [...state[s].pitch]; out.substitutions[s] = state[s].used;
    if (state[s].pitch.size < config.minOnPitch) out.alerts.push({ code: 'BELOW_MINIMUM_PLAYERS', teamId: s === 'home' ? home.teamId : away.teamId });
  }
  // Fair play per player-match (BR-16): yellow 1; second-yellow dismissal 3 in total; direct red 4; yellow then direct red 5. One branch only.
  for (const [id, t] of players) {
    t.fairPlay = t.sentOff === 'SECOND_YELLOW' ? 3 : t.sentOff === 'RED' ? 4 + (t.yellows >= 1 ? 1 : 0) : t.yellows;
    const team = home.starters.includes(id) || home.substitutes.includes(id) ? 'home' : 'away'; out.fairPlay[team] += t.fairPlay;
  }
  return out;
}

// ---------- Shootout ----------
export interface Kick { orderNo: number; teamId: string; playerId: string; scored: boolean }
export interface ShootoutState { home: number; away: number; takenHome: number; takenAway: number; decided: boolean; winnerTeamId: string | null; nextTeamId: string; suddenDeath: boolean }
/** Standard rules: alternate kicks, best of five, early end when one side cannot catch up, then sudden death after equal kicks. `first` kicks first. */
export function shootoutState(kicks: Kick[], homeId: string, awayId: string, first: string): ShootoutState {
  const second = first === homeId ? awayId : homeId; const score = { [homeId]: 0, [awayId]: 0 } as Record<string, number>; const taken = { [homeId]: 0, [awayId]: 0 } as Record<string, number>;
  for (const k of [...kicks].sort((a, b) => a.orderNo - b.orderNo)) { taken[k.teamId]++; if (k.scored) score[k.teamId]++; }
  const tF = taken[first], tS = taken[second], sF = score[first], sS = score[second];
  let decided = false;
  if (tF <= 5 && tS <= 5) {
    const remF = 5 - tF, remS = 5 - tS;
    if (sF > sS + remS || sS > sF + remF) decided = true;
  }
  if (!decided && tF === tS && tF >= 5 && sF !== sS) decided = true;
  const winner = decided ? (sF > sS ? first : second) : null;
  return { home: score[homeId], away: score[awayId], takenHome: taken[homeId], takenAway: taken[awayId], decided, winnerTeamId: winner, nextTeamId: tF <= tS ? first : second, suddenDeath: tF >= 5 && tS >= 5 };
}
/** Validates the next kick: right team, an eligible player (on the pitch at the end, not sent off) who has not already kicked in the current cycle. */
export function validateKick(existing: Kick[], next: { teamId: string; playerId: string }, state: ShootoutState, eligible: string[]): void {
  if (state.decided) throw new MatchError('SHOOTOUT_DECIDED', 'The shootout is already decided');
  if (next.teamId !== state.nextTeamId) throw new MatchError('WRONG_KICKING_TEAM', 'Kicks alternate between the teams');
  if (!eligible.includes(next.playerId)) throw new MatchError('KICKER_NOT_ELIGIBLE', 'Only players on the pitch at the end of the match may kick', next.playerId);
  const mine = existing.filter(k => k.teamId === next.teamId); const cycle = Math.floor(mine.length / eligible.length);
  const inCycle = mine.slice(cycle * eligible.length);
  if (inCycle.some(k => k.playerId === next.playerId)) throw new MatchError('KICKER_ALREADY_TOOK', 'Every eligible player kicks once before anyone kicks again', next.playerId);
}
