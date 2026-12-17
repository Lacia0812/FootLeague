const { test } = require('node:test');
const assert = require('node:assert/strict');
const { validateSchedule, autoAssign, hasErrors } = require('../dist/scheduling/validator');
const H = 3600_000; const T0 = Date.UTC(2027, 2, 1, 1, 0); // 08:00 +07
const mk = (matches, extra = {}) => ({
  config: { restMinutes: 2880, bufferMinutes: 30, durationMinutes: 105 }, window: { start: T0 - 86400000, end: T0 + 120 * 86400000 },
  matches: new Map(matches.map(m => [m.id, { round: 1, status: 'DRAFT', after: [], ...m }])), pitches: new Map([['p1', { active: true }], ['p2', { active: true }]]),
  refereeTeams: new Map([['c1', [{ refereeId: 'r1', startsAt: 0, endsAt: null }, { refereeId: 'r2', startsAt: 0, endsAt: null }]], ['c2', [{ refereeId: 'r2', startsAt: 0, endsAt: null }]], ['c3', [{ refereeId: 'r3', startsAt: 0, endsAt: null }]]]),
  affiliations: new Map(), blocks: [], locked: new Map(), ...extra });
const A = (matchId, startsAt, pitchId = 'p1', refereeTeamId = 'c1', mins = 105) => ({ matchId, startsAt, endsAt: startsAt + mins * 60000, pitchId, refereeTeamId });
const codes = v => v.map(x => x.code).sort();

test('TC-10: pitch overlap incl. buffer, team overlap/rest, referee member overlap are rejected', () => {
  const ctx = mk([{ id: 'm1', candidates: ['a', 'b'] }, { id: 'm2', candidates: ['c', 'd'] }, { id: 'm3', candidates: ['a', 'c'] }]);
  assert.deepEqual(codes(validateSchedule(ctx, [A('m1', T0), A('m2', T0 + 2.5 * H)])), []); // 105+30 min buffer < 150
  assert.ok(codes(validateSchedule(ctx, [A('m1', T0), A('m2', T0 + 1.9 * H, 'p1', 'c3')])).includes('PITCH_OVERLAP'));
  assert.deepEqual(codes(validateSchedule(ctx, [A('m1', T0), A('m2', T0 + 1.9 * H, 'p2', 'c3')])), []);
  assert.ok(codes(validateSchedule(ctx, [A('m1', T0), A('m3', T0, 'p2', 'c3')])).includes('TEAM_OVERLAP'));
  assert.ok(codes(validateSchedule(ctx, [A('m1', T0), A('m3', T0 + 24 * H, 'p2', 'c3')])).includes('TEAM_REST')); // 48h rest
  assert.deepEqual(codes(validateSchedule(ctx, [A('m1', T0), A('m3', T0 + 48 * H + 105 * 60000, 'p2', 'c3')])), []);
  assert.ok(codes(validateSchedule(ctx, [A('m1', T0, 'p1', 'c1'), A('m2', T0 + H, 'p2', 'c2')])).includes('REFEREE_OVERLAP')); // r2 in both crews
});
test('blocks, window, conflicts of interest, locked matches and dependencies (incl. unknown teams)', () => {
  const ctx = mk([{ id: 'g1', candidates: ['a', 'b'] }, { id: 'g2', candidates: ['c', 'd'] }, { id: 'f', round: 2, candidates: ['a', 'b', 'c', 'd'], after: ['g1', 'g2'] }], {
    blocks: [{ kind: 'PITCH', id: 'p2', startsAt: T0, endsAt: T0 + 10 * H, hardness: 'HARD', reason: 'Bảo trì' }, { kind: 'TEAM', id: 'c', startsAt: T0 + 100 * H, endsAt: T0 + 120 * H, hardness: 'SOFT', reason: 'Thi' }],
    affiliations: new Map([['r3', new Set(['b'])]]) });
  assert.ok(codes(validateSchedule(ctx, [A('g1', T0, 'p2')])).includes('RESOURCE_BLOCKED'));
  assert.ok(codes(validateSchedule(ctx, [A('g1', T0, 'p1', 'c3')])).includes('REFEREE_CONFLICT'));
  assert.ok(codes(validateSchedule(ctx, [A('g1', T0 - 5 * 86400000)])).includes('OUT_OF_WINDOW'));
  const dep = validateSchedule(ctx, [A('g1', T0), A('g2', T0 + 3 * 86400000), A('f', T0 + 4 * 86400000, 'p1', 'c3')]);
  assert.ok(codes(dep).includes('DEPENDENCY_ORDER')); // g2 ended less than 48h before final
  assert.ok(!hasErrors(validateSchedule(ctx, [A('g1', T0), A('g2', T0 + 3 * 86400000), A('f', T0 + 6 * 86400000, 'p1', 'c1')])));
  const soft = validateSchedule(ctx, [A('g2', T0 + 101 * H)]); assert.equal(soft[0].severity, 'WARNING'); assert.ok(!hasErrors(soft));
  const locked = mk([{ id: 'x', status: 'FINISHED', candidates: ['a'] }], { locked: new Map([['x', A('x', T0)]]) });
  assert.ok(codes(validateSchedule(locked, [A('x', T0 + H)])).includes('LOCKED_MATCH'));
  const full = validateSchedule(ctx, [A('g1', T0)], { complete: true }); assert.equal(full.filter(v => v.code === 'MISSING_ASSIGNMENT').length, 2);
  assert.ok(codes(validateSchedule(ctx, [A('g1', T0), A('g1', T0 + 9 * 86400000)])).includes('DUPLICATE_ASSIGNMENT'));
});
test('baseline heuristic output always passes the independent validator and is deterministic', () => {
  const teams = ['a', 'b', 'c', 'd', 'e', 'f']; const matches = []; let n = 0; // single round robin, 5 rounds
  for (let r = 1; r <= 5; r++) for (let i = 0; i < 3; i++) matches.push({ id: `m${String(++n).padStart(2, '0')}`, round: r, candidates: [teams[i], teams[(i + r) % 6 === i ? (i + 3) % 6 : (i + r) % 6]] });
  const ctx = mk(matches);
  const params = { fromMs: T0, days: 60, dayStartMinute: 480, dayEndMinute: 1200, stepMinutes: 30, tzOffsetMinutes: 420, pitchIds: ['p1', 'p2'], refereeTeamIds: ['c1', 'c3'] };
  const r1 = autoAssign(ctx, [], params); const r2 = autoAssign(ctx, [], params);
  assert.deepEqual(r1, r2); assert.equal(r1.unassigned.length, 0, JSON.stringify(r1.unassigned));
  assert.deepEqual(validateSchedule(ctx, r1.added, { complete: true }).filter(v => v.severity === 'ERROR'), []);
  const tight = autoAssign(ctx, [], { ...params, days: 1 }); assert.ok(tight.unassigned.length > 0); // reported, never forced
});

test('P21.S1 season calendar: match days, fixed slots, max matches per day, one round per week (validator + greedy)', () => {
  const D = 24 * H; const sat = T0 - 8 * H + 5 * D; // T0 is Monday 08:00 +07 → local midnight of Saturday
  const calendar = { weekdays: [6, 0], slots: [900, 1035, 1170], maxPerDay: 2, weeklyRounds: true, tzOffsetMinutes: 420 }; // 15:00, 17:15, 19:30
  const ctx = mk([{ id: 'm1', candidates: ['a', 'b'] }, { id: 'm2', candidates: ['c', 'd'] }, { id: 'm4', candidates: ['e', 'f'] }, { id: 'm5', round: 2, candidates: ['e', 'f'] }], { calendar });
  assert.deepEqual(codes(validateSchedule(ctx, [A('m1', T0)])), ['OFF_DAY', 'OFF_SLOT']); // Monday 08:00
  assert.deepEqual(codes(validateSchedule(ctx, [A('m1', sat + 15 * H)])), []);
  assert.deepEqual(codes(validateSchedule(ctx, [A('m1', sat + 16 * H)])), ['OFF_SLOT']);
  const three = validateSchedule(ctx, [A('m1', sat + 15 * H), A('m2', sat + 17.25 * H), A('m4', sat + 19.5 * H)]);
  assert.ok(codes(three).includes('DAY_CAPACITY'));
  assert.ok(codes(validateSchedule(ctx, [A('m1', sat + 15 * H), A('m5', sat + D + 15 * H, 'p2', 'c3')])).includes('ROUND_WEEK')); // round 2 same week as round 1
  assert.ok(codes(validateSchedule(ctx, [A('m1', sat + 15 * H), A('m2', sat + 7 * D + 15 * H, 'p2', 'c3')])).includes('ROUND_WEEK')); // round 1 split over two weeks
  assert.deepEqual(codes(validateSchedule(ctx, [A('m1', sat + 15 * H), A('m2', sat + 17.25 * H), A('m5', sat + 7 * D + 15 * H, 'p2', 'c3')])), []);
  // A locked (already played) match is never reported against the calendar.
  assert.deepEqual(codes(validateSchedule({ ...ctx, locked: new Map([['m1', A('m1', T0)]]) }, [A('m1', T0)])), []);

  const ctx2 = mk([{ id: 'm1', candidates: ['a', 'b'] }, { id: 'm2', candidates: ['c', 'd'] }, { id: 'm5', round: 2, candidates: ['e', 'f'] }], { calendar });
  const r = autoAssign(ctx2, [], { fromMs: T0, days: 30, dayStartMinute: 480, dayEndMinute: 1260, stepMinutes: 30, tzOffsetMinutes: 420, pitchIds: ['p1', 'p2'], refereeTeamIds: ['c1', 'c3'] });
  assert.equal(r.unassigned.length, 0);
  assert.equal(hasErrors(validateSchedule(ctx2, r.added, { complete: true })), false);
  for (const a of r.added) {
    const local = new Date(a.startsAt + 7 * H); assert.ok([6, 0].includes(local.getUTCDay())); assert.ok([900, 1035, 1170].includes(local.getUTCHours() * 60 + local.getUTCMinutes()));
  }
  const at = Object.fromEntries(r.added.map(a => [a.matchId, a.startsAt]));
  assert.ok(at.m5 >= sat + 7 * D, 'round 2 waits for the next week');
});
