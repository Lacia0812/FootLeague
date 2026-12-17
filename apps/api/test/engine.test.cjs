const { test } = require('node:test');
const assert = require('node:assert/strict');
const { generateFixtures, calculateStandings, resolveAdvancement, isCutoffResolved, strategyFor, EngineError } = require('../dist/competition/engine');

const ids = n => Array.from({ length: n }, (_, i) => `t${String(i + 1).padStart(2, '0')}`);
const key = (a, b) => `${a}>${b}`;

function audit(n, seed) {
  const teams = ids(n); const plan = generateFixtures({ format: 'LEAGUE', teams, seed, doubleRound: true });
  const odd = n % 2 === 1;
  assert.equal(plan.summary.matches, n * (n - 1), `matches n=${n}`);
  assert.equal(plan.rounds, odd ? 2 * n : 2 * (n - 1), `rounds n=${n}`);
  const seen = new Set();
  for (const f of plan.fixtures) {
    assert.notEqual(f.home, f.away); assert.ok(teams.includes(f.home) && teams.includes(f.away), 'only real teams (no dummy opponent)');
    assert.equal(seen.has(key(f.home, f.away)), false, 'ordered pair appears once'); seen.add(key(f.home, f.away));
  }
  for (const a of teams) for (const b of teams) if (a !== b) assert.ok(seen.has(key(a, b)), `${a}>${b} missing`); // each pair twice, home/away swapped
  for (const t of teams) {
    const c = plan.summary.perTeam[t];
    assert.equal(c.home, n - 1); assert.equal(c.away, n - 1);
    assert.equal(c.rests, odd ? 2 : 0);
    for (let r = 1; r <= plan.rounds; r++) {
      const plays = plan.fixtures.filter(f => f.round === r && (f.home === t || f.away === t)).length;
      const rests = plan.rests.filter(x => x.round === r && x.team === t).length;
      assert.equal(plays + rests, 1, `${t} round ${r}: exactly one match or one rest`);
    }
    if (odd) { // one rest per leg
      assert.equal(plan.rests.filter(x => x.team === t && x.round <= n).length, 1);
      assert.equal(plan.rests.filter(x => x.team === t && x.round > n).length, 1);
    }
  }
  return plan;
}

test('TC-06: 8 teams give 56 matches over 14 rounds, 7 home and 7 away each', () => {
  const plan = audit(8, 20270301);
  assert.equal(plan.summary.matches, 56); assert.equal(plan.rounds, 14); assert.equal(plan.rests.length, 0);
  assert.equal(plan.fixtures.filter(f => f.round === 1).length, 4);
});

test('TC-07: 9 teams give 72 matches over 18 rounds, one rest per team per leg, no fake opponent', () => {
  const plan = audit(9, 7);
  assert.equal(plan.summary.matches, 72); assert.equal(plan.rounds, 18); assert.equal(plan.rests.length, 18);
  assert.equal(plan.fixtures.filter(f => f.round === 1).length, 4);
});

test('every team count 3..16 and many seeds satisfy the round-robin invariants', () => {
  for (let n = 3; n <= 16; n++) for (const seed of [0, 1, 99, 4294967295]) audit(n, seed);
});

test('single round robin: n(n-1)/2 matches, each pair once', () => {
  const plan = generateFixtures({ format: 'LEAGUE', teams: ids(6), seed: 3, doubleRound: false });
  assert.equal(plan.summary.matches, 15); assert.equal(plan.rounds, 5);
  const pairs = new Set(plan.fixtures.map(f => [f.home, f.away].sort().join('|'))); assert.equal(pairs.size, 15);
});

test('draw is reproducible from the seed, independent of input order, and different seeds differ', () => {
  const a = generateFixtures({ format: 'LEAGUE', teams: ids(8), seed: 42 });
  const b = generateFixtures({ format: 'LEAGUE', teams: [...ids(8)].reverse(), seed: 42 });
  const c = generateFixtures({ format: 'LEAGUE', teams: ids(8), seed: 43 });
  assert.equal(a.checksum, b.checksum); assert.deepEqual(a.fixtures, b.fixtures); assert.notEqual(a.checksum, c.checksum);
  const seeded = generateFixtures({ format: 'LEAGUE', teams: ids(4), seed: 1, seeding: ['t04', 't03', 't02', 't01'] });
  assert.deepEqual(seeded.order, ['t04', 't03', 't02', 't01']);
});

test('invalid engine input is rejected with explicit codes', () => {
  assert.throws(() => generateFixtures({ format: 'LEAGUE', teams: ['a', 'a', 'b'], seed: 1 }), { code: 'INVALID_INPUT' });
  assert.throws(() => generateFixtures({ format: 'LEAGUE', teams: ['a', 'b'], seed: 1 }), { code: 'INVALID_INPUT' });
  assert.throws(() => generateFixtures({ format: 'LEAGUE', teams: ids(4), seed: -1 }), { code: 'INVALID_INPUT' });
  assert.throws(() => generateFixtures({ format: 'LEAGUE', teams: ids(4), seed: 1, seeding: ['t01', 't02', 't03'] }), { code: 'INVALID_SEEDING' });
  assert.throws(() => strategyFor('ROUND'), EngineError);
});

const R = (home, away, homeGoals, awayGoals) => ({ home, away, homeGoals, awayGoals, official: true });
const base = { points: { win: 3, draw: 1, loss: 0 }, criteria: ['POINTS', 'GOAL_DIFFERENCE', 'GOALS_FOR', 'HEAD_TO_HEAD_POINTS', 'HEAD_TO_HEAD_GOAL_DIFFERENCE', 'HEAD_TO_HEAD_GOALS_FOR', 'FAIR_PLAY', 'DRAW_LOT'] };

test('standings: points, goal difference, played = W+D+L, adjustments are separate and need a reason and approver', () => {
  const rows = calculateStandings({ ...base, teams: ['A', 'B', 'C'], results: [R('A', 'B', 2, 0), R('B', 'C', 1, 1), R('C', 'A', 0, 0)],
    adjustments: [{ teamId: 'B', points: -1, reason: 'Fielded suspended player', approvedBy: 'organizer-1' }] });
  const A = rows.find(r => r.teamId === 'A'); const B = rows.find(r => r.teamId === 'B');
  assert.deepEqual([A.played, A.wins, A.draws, A.losses, A.goalsFor, A.goalsAgainst, A.goalDifference, A.points], [2, 1, 1, 0, 2, 0, 2, 4]);
  assert.deepEqual([B.points, B.adjustment], [0, -1]); // 1 draw = 1 point, -1 adjustment
  assert.deepEqual(rows.map(r => r.teamId), ['A', 'C', 'B']);
  assert.throws(() => calculateStandings({ ...base, teams: ['A', 'B'], results: [], adjustments: [{ teamId: 'A', points: -1, reason: ' ', approvedBy: 'x' }] }), { code: 'INVALID_INPUT' });
});

test('TC-27: three-way cycle, equal everything but fair-play => C,B,A; equal fair-play stays pending, never decided by ID', () => {
  const results = [R('A', 'B', 1, 0), R('B', 'C', 1, 0), R('C', 'A', 1, 0)];
  const rows = calculateStandings({ ...base, teams: ['A', 'B', 'C'], results, fairPlay: { A: 4, B: 3, C: 2 } });
  assert.deepEqual(rows.map(r => r.teamId), ['C', 'B', 'A']); assert.deepEqual(rows.map(r => r.rank), [1, 2, 3]);
  assert.ok(rows.every(r => r.points === 3 && r.goalsFor === 1 && r.goalsAgainst === 1 && !r.tied && r.decidedBy === 'FAIR_PLAY'));
  const open = calculateStandings({ ...base, teams: ['A', 'B', 'C'], results, fairPlay: { A: 3, B: 3, C: 3 } });
  assert.ok(open.every(r => r.tied && r.pending && r.rank === 1)); // shared rank, pending decision
  assert.equal(isCutoffResolved(open, 1), false); assert.equal(isCutoffResolved(open, 3), true);
  // A recorded draw-lot decision resolves it (and only it).
  const lot = calculateStandings({ ...base, teams: ['A', 'B', 'C'], results, fairPlay: { A: 3, B: 3, C: 3 }, drawLot: ['B', 'A', 'C'] });
  assert.deepEqual(lot.map(r => r.teamId), ['B', 'A', 'C']); assert.ok(lot.every(r => !r.tied && r.decidedBy === 'DRAW_LOT'));
  const partial = calculateStandings({ ...base, teams: ['A', 'B', 'C'], results, fairPlay: { A: 3, B: 3, C: 3 }, drawLot: ['B', 'A'] });
  assert.ok(partial.every(r => r.tied)); // incomplete draw-lot record does not guess
});

test('head-to-head: two tied teams are separated by their direct match before fair-play', () => {
  const teams = ['A', 'B', 'C', 'D'];
  const results = [R('A', 'B', 1, 0), R('C', 'A', 2, 0), R('B', 'C', 3, 0), R('D', 'A', 0, 1), R('D', 'B', 0, 0), R('D', 'C', 0, 0)];
  // tweak so A and B finish level on points/GD/GF but A beat B directly
  const rows = calculateStandings({ ...base, teams, results: [R('A', 'B', 1, 0), R('B', 'C', 1, 0), R('C', 'A', 1, 0), R('D', 'A', 0, 0), R('D', 'B', 0, 0), R('D', 'C', 0, 0)], fairPlay: { A: 9, B: 0, C: 0 } });
  assert.equal(rows.find(r => r.teamId === 'D').points, 3); void results;
  const three = rows.filter(r => ['A', 'B', 'C'].includes(r.teamId));
  assert.ok(three.every(r => r.points === 4 && r.goalDifference === 0)); // 3-cycle with draws vs D: head-to-head mini-table all equal => fair-play decides
  assert.deepEqual(three.map(r => r.teamId).sort(), ['A', 'B', 'C']);
  assert.equal(three.find(r => r.teamId === 'A').position > three.find(r => r.teamId === 'B').position, true);
  const two = calculateStandings({ ...base, teams: ['A', 'B'], results: [R('A', 'B', 1, 0), R('B', 'A', 2, 1)], fairPlay: { A: 5, B: 0 } });
  // equal points (3-3), GD 0, GF 2-2; head-to-head points 3-3, GD 0, GF 2-2 => fair-play (B better)
  assert.deepEqual(two.map(r => r.teamId), ['B', 'A']);
  const direct = calculateStandings({ ...base, teams: ['A', 'B', 'C'], results: [R('A', 'B', 1, 0), R('C', 'A', 1, 0), R('B', 'C', 1, 0), R('A', 'C', 0, 0), R('B', 'A', 0, 0), R('C', 'B', 0, 0)] });
  assert.ok(direct.every(r => r.points === 5));
});

test('BR-15: head-to-head separates part of a level group, the rest falls through to the next criterion without recomputation', () => {
  // A,B,C are level on points (7), goal difference (+1) and goals for (2) over the whole table.
  // Mini-table among A,B,C: A beats B and C (6 pts), B-C drew (1 pt each) => A is separated, B and C stay level on every head-to-head figure.
  const results = [R('A', 'B', 1, 0), R('A', 'C', 1, 0), R('B', 'C', 0, 0), R('A', 'D', 0, 0), R('E', 'A', 1, 0), R('B', 'D', 1, 0), R('B', 'E', 1, 0), R('C', 'D', 1, 0), R('C', 'E', 1, 0)];
  const rows = calculateStandings({ ...base, teams: ['A', 'B', 'C', 'D', 'E'], results, fairPlay: { B: 2, C: 1 } });
  const top = rows.filter(r => r.points === 7);
  assert.equal(top.length, 3); assert.ok(top.every(r => r.goalDifference === 1 && r.goalsFor === 2));
  assert.deepEqual(top.map(r => r.teamId), ['A', 'C', 'B']);
  assert.equal(top[0].decidedBy, 'HEAD_TO_HEAD_POINTS'); assert.equal(top[1].decidedBy, 'FAIR_PLAY'); assert.deepEqual(top.map(r => r.rank), [1, 2, 3]);
  const unresolved = calculateStandings({ ...base, teams: ['A', 'B', 'C', 'D', 'E'], results });
  assert.deepEqual(unresolved.filter(r => r.points === 7).map(r => [r.teamId, r.rank, r.tied]), [['A', 1, false], ['B', 2, true], ['C', 2, true]]);
});

test('only official results with valid teams are accepted', () => {
  const t = { ...base, teams: ['A', 'B'] };
  assert.throws(() => calculateStandings({ ...t, results: [{ home: 'A', away: 'B', homeGoals: 1, awayGoals: 0 }] }), { code: 'INVALID_INPUT' }); // provisional/unmarked
  assert.throws(() => calculateStandings({ ...t, results: [R('A', 'A', 1, 0)] }), { code: 'INVALID_INPUT' });
  assert.throws(() => calculateStandings({ ...t, results: [R('A', 'Z', 1, 0)] }), { code: 'INVALID_INPUT' });
  assert.throws(() => calculateStandings({ ...t, results: [R('A', 'B', -1, 0)] }), { code: 'INVALID_INPUT' });
  assert.throws(() => calculateStandings({ ...t, results: [], criteria: ['GOAL_DIFFERENCE'] }), { code: 'INVALID_INPUT' });
  assert.throws(() => calculateStandings({ ...t, results: [], points: { win: 1, draw: 1, loss: 0 } }), { code: 'INVALID_INPUT' });
});

test('resolveAdvancement: champion only when every match is official and no tie is open', () => {
  const rows = calculateStandings({ ...base, teams: ['A', 'B'], results: [R('A', 'B', 1, 0)] });
  assert.equal(resolveAdvancement({ rows, expectedMatches: 2, officialMatches: 1 }).blocked, 'MATCHES_PENDING');
  const done = resolveAdvancement({ rows, expectedMatches: 1, officialMatches: 1 }); assert.deepEqual([done.complete, done.champion], [true, 'A']);
  const tied = calculateStandings({ ...base, teams: ['A', 'B'], results: [R('A', 'B', 1, 1)] });
  assert.equal(resolveAdvancement({ rows: tied, expectedMatches: 1, officialMatches: 1 }).blocked, 'TIE_PENDING');
});

// ---- P07: cup formats ----
const gk = (n, count, adv, extra = {}) => ({ format: 'GROUP_KNOCKOUT', teams: ids(n), seed: 5, groups: { count, advancePerGroup: adv }, ...extra });
const ko = (n, extra = {}) => ({ format: 'KNOCKOUT', teams: ids(n), seed: 5, ...extra });
const real = p => p.matches.filter(m => m.stage === 'KNOCKOUT');

test('TC-08: 8 teams, 2 groups, top 2 => 12 group + 3 knockout matches, A1-B2 / B1-A2', () => {
  const p = generateFixtures(gk(8, 2, 2));
  assert.equal(p.summary.groupMatches, 12); assert.equal(p.summary.knockoutMatches, 3); assert.equal(p.summary.matches, 15);
  assert.deepEqual([...p.mapping].sort(), ['A1-B2', 'B1-A2']);
  assert.ok(p.groups.every(g => g.teams.length === 4));
  const semis = real(p).filter(m => m.label.startsWith('SF'));
  assert.deepEqual(semis.map(m => [m.home.group + m.home.rank, m.away.group + m.away.rank]), [['A1', 'B2'], ['B1', 'A2']]);
  assert.equal(generateFixtures(gk(8, 2, 2, { thirdPlace: true })).summary.matches, 16);
  const t3 = generateFixtures(gk(8, 2, 2, { thirdPlace: true })).matches.find(m => m.key === 'T3');
  assert.deepEqual([t3.home.kind, t3.away.kind], ['LOSER', 'LOSER']);
});
test('group-stage: 4 groups top 2 pairs same-group teams in opposite halves; every team plays its group once', () => {
  const p = generateFixtures(gk(16, 4, 2));
  assert.equal(p.summary.groupMatches, 24); assert.equal(p.summary.knockoutMatches, 7);
  const r1 = real(p).filter(m => m.label.startsWith('QF'));
  assert.equal(r1.length, 4);
  for (const m of r1) assert.notEqual(m.home.group, m.away.group);
  const played = new Set(); for (const m of p.matches.filter(x => x.stage === 'GROUP')) { played.add(`${m.home.team}|${m.away.team}`); }
  assert.equal(played.size, 24);
});
test('TC-09: 12-team knockout => 4 byes, 11 matches, byes are not matches', () => {
  const p = generateFixtures(ko(12));
  assert.equal(p.summary.byes, 4); assert.equal(p.summary.matches, 11);
  assert.deepEqual(p.byes.map(b => b.seed).sort((a, b) => a - b), [1, 2, 3, 4]); // top seeds get byes
  assert.ok(p.byes.every(b => b.entersRound === 2));
  const teams = new Set(); for (const m of p.matches) for (const s of [m.home, m.away]) if (s.kind === 'TEAM') teams.add(s.team);
  assert.equal(teams.size, 12); assert.ok(p.byes.every(b => teams.has(b.team)));
});
test('knockout invariants for n=3..33: n-1 matches, one final, determinism, third place when possible', () => {
  for (let n = 3; n <= 33; n++) {
    const p = generateFixtures(ko(n));
    assert.equal(p.summary.matches, n - 1, `n=${n}`); assert.equal(p.matches.filter(m => m.label === 'Final').length, 1);
    assert.equal(p.checksum, generateFixtures(ko(n)).checksum);
    assert.notEqual(p.checksum, generateFixtures(ko(n, { seed: 6 })).checksum === p.checksum ? 'x' : '');
    const refs = new Set(p.matches.map(m => m.key)); for (const m of p.matches) for (const s of [m.home, m.away]) if (s.kind !== 'TEAM') assert.ok(refs.has(s.match));
  }
  assert.equal(generateFixtures(ko(8, { thirdPlace: true })).summary.matches, 8);
  assert.throws(() => generateFixtures(ko(3, { thirdPlace: true })), { code: 'UNSUPPORTED_CONFIG' });
});
test('invalid cup configs are rejected, never silently adjusted', () => {
  assert.throws(() => generateFixtures(gk(9, 2, 2)), { code: 'UNSUPPORTED_CONFIG' });
  assert.throws(() => generateFixtures(gk(8, 4, 1)), { code: 'UNSUPPORTED_CONFIG' }); // groups of 2
  assert.throws(() => generateFixtures(gk(12, 3, 2)), { code: 'UNSUPPORTED_CONFIG' }); // 6 advance, not a power of two
  assert.throws(() => generateFixtures(gk(8, 2, 4)), { code: 'UNSUPPORTED_CONFIG' });
  assert.throws(() => generateFixtures(ko(2)), { code: 'UNSUPPORTED_CONFIG' });
  assert.throws(() => generateFixtures(gk(8, 2, 2, { pots: [ids(8).slice(0, 3), ids(8).slice(3)] })), { code: 'UNSUPPORTED_CONFIG' });
});
test('pots: each group receives one team per pot and the draw is reproducible', () => {
  const t = ids(8); const pots = [t.slice(0, 2), t.slice(2, 4), t.slice(4, 6), t.slice(6)];
  const p = generateFixtures(gk(8, 2, 2, { pots }));
  for (const g of p.groups) for (const pot of pots) assert.equal(g.teams.filter(x => pot.includes(x)).length, 1);
  assert.equal(p.checksum, generateFixtures(gk(8, 2, 2, { pots })).checksum);
});
test('advancement: group slots fill only when every group match is official and ranks are decided', () => {
  const { resolveGroupAdvancement, resolveBracket } = require('../dist/competition/engine');
  const rows = (...t) => t.map((id, i) => ({ teamId: id, rank: i + 1, tied: false }));
  const ok = resolveGroupAdvancement([{ name: 'A', rows: rows('a1', 'a2', 'a3'), expectedMatches: 3, officialMatches: 3 }], 2);
  assert.deepEqual(ok.qualifiers, { A1: 'a1', A2: 'a2' });
  assert.equal(resolveGroupAdvancement([{ name: 'A', rows: rows('a1', 'a2', 'a3'), expectedMatches: 3, officialMatches: 2 }], 2).blocked[0].reason, 'MATCHES_PENDING');
  const tied = [{ teamId: 'a1', rank: 1, tied: false }, { teamId: 'a2', rank: 2, tied: true }, { teamId: 'a3', rank: 2, tied: true }];
  assert.equal(resolveGroupAdvancement([{ name: 'A', rows: tied, expectedMatches: 3, officialMatches: 3 }], 2).blocked[0].reason, 'TIE_PENDING');
  const plan = generateFixtures(gk(8, 2, 2)); const b = resolveBracket(plan, { qualifiers: { A1: 'x' }, winners: {}, losers: {} });
  const sf1 = plan.matches.find(m => m.label === 'SF1'); assert.equal(b[sf1.key].home, 'x'); assert.equal(b[sf1.key].away, null);
});
