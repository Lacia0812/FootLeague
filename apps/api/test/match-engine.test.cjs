const { test } = require('node:test');
const assert = require('node:assert/strict');
const { transition, replay, shootoutState, validateKick, MatchError } = require('../dist/matches/timeline');
const ids = (p, n) => Array.from({ length: n }, (_, i) => `${p}${i + 1}`);
const H = { teamId: 'H', starters: ids('h', 11), substitutes: ids('hs', 5) }; const A = { teamId: 'A', starters: ids('a', 11), substitutes: ids('as', 5) };
let seq = 0;
const ev = (type, teamId, playerId, o = {}) => ({ id: `e${++seq}`, type, teamId, playerId, relatedId: null, period: 'FIRST_HALF', minute: 10, added: 0, sequence: seq, phase: null, ...o });
const code = fn => { try { fn(); } catch (e) { assert.ok(e instanceof MatchError, e.stack); return e.code; } return null; };
const ctx = (o = {}) => ({ decisive: false, extraTime: true, penaltyShootout: true, tied: false, shootoutDecided: false, ...o });

test('FR-18 phase machine: normal flow and illegal jumps', () => {
  let p = 'NOT_STARTED';
  for (const [c, n] of [['KICK_OFF', 'FIRST_HALF'], ['END_FIRST_HALF', 'HALF_TIME'], ['START_SECOND_HALF', 'SECOND_HALF'], ['END_REGULAR_TIME', 'ENDED']]) { p = transition(p, c, ctx()); assert.equal(p, n); }
  assert.equal(code(() => transition('NOT_STARTED', 'END_FIRST_HALF', ctx())), 'INVALID_TRANSITION');
  assert.equal(code(() => transition('FIRST_HALF', 'KICK_OFF', ctx())), 'INVALID_TRANSITION');
  assert.equal(code(() => transition('HALF_TIME', 'END_REGULAR_TIME', ctx())), 'INVALID_TRANSITION');
});
test('BR-12/FR-21: decisive tie needs extra time then shootout; league ties just end', () => {
  const tie = ctx({ decisive: true, tied: true });
  assert.equal(code(() => transition('SECOND_HALF', 'END_REGULAR_TIME', tie)), 'INVALID_TRANSITION');
  assert.equal(transition('SECOND_HALF', 'START_EXTRA_TIME', tie), 'EXTRA_TIME_1');
  assert.equal(transition('EXTRA_TIME_1', 'END_EXTRA_FIRST', tie), 'EXTRA_BREAK'); assert.equal(transition('EXTRA_BREAK', 'START_EXTRA_SECOND', tie), 'EXTRA_TIME_2');
  assert.equal(code(() => transition('EXTRA_TIME_2', 'END_EXTRA_TIME', tie)), 'INVALID_TRANSITION'); // 0-0 after extra time
  assert.equal(transition('EXTRA_TIME_2', 'START_SHOOTOUT', tie), 'SHOOTOUT');
  assert.equal(code(() => transition('SHOOTOUT', 'END_SHOOTOUT', tie)), 'INVALID_TRANSITION');
  assert.equal(transition('SHOOTOUT', 'END_SHOOTOUT', { ...tie, shootoutDecided: true }), 'ENDED');
  assert.equal(transition('EXTRA_TIME_2', 'END_EXTRA_TIME', ctx({ decisive: true, tied: false })), 'ENDED');
  assert.equal(code(() => transition('SECOND_HALF', 'START_EXTRA_TIME', ctx({ decisive: false, tied: true }))), 'INVALID_TRANSITION');
  assert.equal(transition('SECOND_HALF', 'START_SHOOTOUT', { ...tie, extraTime: false }), 'SHOOTOUT'); // rules without extra time
  assert.equal(code(() => transition('SECOND_HALF', 'START_SHOOTOUT', tie)), 'INVALID_TRANSITION'); // extra time is mandatory first here
});
test('replay: goals, own goal, assist, periods separate regular/extra', () => {
  const r = replay([ev('GOAL', 'H', 'h9', { relatedId: 'h10' }), ev('OWN_GOAL', 'H', 'h3', { minute: 30 }), ev('GOAL', 'A', 'a9', { period: 'EXTRA_TIME_1', minute: 95 })], H, A);
  assert.deepEqual(r.regular, { home: 1, away: 1 }); assert.deepEqual(r.extra, { home: 0, away: 1 });
  assert.equal(r.players.get('h10').assists, 1); assert.equal(r.players.get('h3').ownGoals, 1); assert.equal(r.players.get('h3').goals, 0);
});
test('TC-15: goal after leaving the pitch / invalid substitution / assist rules are rejected', () => {
  assert.equal(code(() => replay([ev('SUBSTITUTION', 'H', 'h9', { relatedId: 'hs1', minute: 50, period: 'SECOND_HALF' }), ev('GOAL', 'H', 'h9', { minute: 60, period: 'SECOND_HALF' })], H, A)), 'PLAYER_NOT_ON_PITCH');
  assert.equal(code(() => replay([ev('GOAL', 'H', 'hs1')], H, A)), 'PLAYER_NOT_ON_PITCH');
  assert.equal(code(() => replay([ev('SUBSTITUTION', 'H', 'h9', { relatedId: 'h10' })], H, A)), 'SUBSTITUTE_UNAVAILABLE');
  assert.equal(code(() => replay([ev('SUBSTITUTION', 'H', 'h9', { relatedId: 'hs1' }), ev('SUBSTITUTION', 'H', 'h8', { relatedId: 'hs1', minute: 20 })], H, A)), 'SUBSTITUTE_UNAVAILABLE');
  assert.equal(code(() => replay([ev('GOAL', 'H', 'h9', { relatedId: 'h9' })], H, A)), 'ASSIST_INVALID');
  assert.equal(code(() => replay([ev('OWN_GOAL', 'H', 'h9', { relatedId: 'h8' })], H, A)), 'ASSIST_INVALID');
  assert.equal(code(() => replay([ev('ASSIST', 'H', 'h9')], H, A)), 'USE_RELATED_PLAYER');
  // moving the substitution earlier than a goal by the leaving player makes the goal illegal: whole timeline rejected
  const goal = ev('GOAL', 'H', 'h9', { minute: 40 }); const sub = ev('SUBSTITUTION', 'H', 'h9', { relatedId: 'hs1', minute: 41 });
  assert.equal(replay([goal, sub], H, A).regular.home, 1); assert.equal(code(() => replay([goal, { ...sub, minute: 39 }], H, A)), 'PLAYER_NOT_ON_PITCH');
});
test('BR-04: 5 substitutions in 3 windows; half-time changes use no window', () => {
  const sub = (out, inn, minute, extra = {}) => ev('SUBSTITUTION', 'H', out, { relatedId: inn, minute, period: 'SECOND_HALF', ...extra });
  assert.equal(code(() => replay([sub('h1', 'hs1', 60), sub('h2', 'hs2', 70), sub('h3', 'hs3', 80), sub('h4', 'hs4', 85)], H, A)), 'SUBSTITUTION_WINDOWS_LIMIT');
  assert.equal(replay([sub('h1', 'hs1', 60), sub('h2', 'hs2', 60), sub('h3', 'hs3', 60), sub('h4', 'hs4', 70), sub('h5', 'hs5', 80)], H, A).substitutions.home, 5);
  assert.equal(code(() => replay([sub('h1', 'hs1', 60), sub('h2', 'hs2', 60), sub('h3', 'hs3', 60), sub('h4', 'hs4', 60), sub('h5', 'hs5', 60), sub('h6', 'hs6', 60)], { ...H, substitutes: ids('hs', 6) }, A)), 'SUBSTITUTION_LIMIT');
  assert.equal(replay([sub('h1', 'hs1', 45, { phase: 'HALF_TIME' }), sub('h2', 'hs2', 45, { phase: 'HALF_TIME' }), sub('h3', 'hs3', 60), sub('h4', 'hs4', 70), sub('h5', 'hs5', 80)], H, A).substitutions.home, 5);
});
test('TC-17: two yellows = one dismissal, fair play 3; yellow+red 5; direct red 4; below 7 alerts (BR-03)', () => {
  const two = replay([ev('YELLOW_CARD', 'H', 'h5', { minute: 10 }), ev('YELLOW_CARD', 'H', 'h5', { minute: 50, period: 'SECOND_HALF' })], H, A);
  assert.equal(two.players.get('h5').yellows, 2); assert.equal(two.players.get('h5').reds, 0); assert.equal(two.players.get('h5').sentOff, 'SECOND_YELLOW'); assert.equal(two.fairPlay.home, 3); assert.equal(two.onPitch.home.length, 10);
  assert.equal(code(() => replay([ev('YELLOW_CARD', 'H', 'h5'), ev('YELLOW_CARD', 'H', 'h5', { minute: 20 }), ev('RED_CARD', 'H', 'h5', { minute: 21 })], H, A)), 'PLAYER_SENT_OFF');
  assert.equal(replay([ev('YELLOW_CARD', 'A', 'a5'), ev('RED_CARD', 'A', 'a5', { minute: 30 })], H, A).fairPlay.away, 5);
  assert.equal(replay([ev('RED_CARD', 'A', 'a6')], H, A).fairPlay.away, 4);
  const reds = replay(ids('a', 5).map((p, i) => ev('RED_CARD', 'A', p, { minute: 20 + i })), H, A); assert.deepEqual(reds.alerts, [{ code: 'BELOW_MINIMUM_PLAYERS', teamId: 'A' }]);
  assert.equal(code(() => replay([ev('GOAL', 'A', 'a1', { minute: 40 }), ev('RED_CARD', 'A', 'a1', { minute: 30 })], H, A)), 'PLAYER_SENT_OFF'); // timeline order wins over insertion order
});
test('FR-21: shootout 5-4, early finish, sudden death, kicking order and eligibility', () => {
  const k = (n, teamId, scored, p = `${teamId.toLowerCase()}${(Math.ceil(n / 2))}`) => ({ orderNo: n, teamId, playerId: p, scored });
  const pattern = [['H', 1], ['A', 1], ['H', 1], ['A', 1], ['H', 1], ['A', 1], ['H', 1], ['A', 1], ['H', 1], ['A', 0]];
  const kicks = pattern.map(([t, s], i) => k(i + 1, t, !!s)); const st = shootoutState(kicks, 'H', 'A', 'H');
  assert.equal(st.home, 5); assert.equal(st.away, 4); assert.equal(st.decided, true); assert.equal(st.winnerTeamId, 'H');
  assert.equal(shootoutState([k(1, 'H', true), k(2, 'A', false), k(3, 'H', true), k(4, 'A', false), k(5, 'H', true), k(6, 'A', false)], 'H', 'A', 'H').decided, true); // 3-0 with 2 left
  const level = [...kicks.slice(0, 9), k(10, 'A', true)]; const l = shootoutState(level, 'H', 'A', 'H'); assert.equal(l.decided, false); assert.equal(l.suddenDeath, true);
  const sd = shootoutState([...level, k(11, 'H', true), k(12, 'A', false)], 'H', 'A', 'H'); assert.equal(sd.decided, true); assert.equal(sd.winnerTeamId, 'H');
  const early = shootoutState([k(1, 'H', true)], 'H', 'A', 'H'); assert.equal(early.nextTeamId, 'A');
  const elig = ids('h', 11);
  assert.equal(code(() => validateKick([k(1, 'H', true, 'h1')], { teamId: 'H', playerId: 'h2' }, shootoutState([k(1, 'H', true, 'h1')], 'H', 'A', 'H'), elig)), 'WRONG_KICKING_TEAM');
  assert.equal(code(() => validateKick([], { teamId: 'H', playerId: 'zzz' }, shootoutState([], 'H', 'A', 'H'), elig)), 'KICKER_NOT_ELIGIBLE');
  const two = [k(1, 'H', true, 'h1'), k(2, 'A', true, 'a1')]; assert.equal(code(() => validateKick(two, { teamId: 'H', playerId: 'h1' }, shootoutState(two, 'H', 'A', 'H'), elig)), 'KICKER_ALREADY_TOOK');
});
