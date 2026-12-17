const { test } = require('node:test');
const assert = require('node:assert/strict');
const { validateLineup, defaultLimits, blocking } = require('../dist/lineups/eligibility');
const ids = n => Array.from({ length: n }, (_, i) => `p${i + 1}`);
const roster = (n, over = {}) => new Map(ids(n).map(id => [id, { id, eligibility: 'APPROVED', suspended: false, pendingDiscipline: false, ...(over[id] ?? {}) }]));
const lineup = (s, subs = [], extra = {}) => ({ starters: ids(s).map(id => ({ id })), substitutes: subs, captainId: 'p2', goalkeeperId: 'p1', formation: null, ...extra });
const codes = (i) => i.map(x => x.code).sort();

test('TC-13: valid 11 + subs passes; counts, duplicates and roster membership are enforced (BR-03)', () => {
  assert.deepEqual(validateLineup(lineup(11, ['p12', 'p13'], { formation: '4-4-2' }), roster(15), defaultLimits, { strict: true }), []);
  assert.deepEqual(codes(validateLineup(lineup(6), roster(15), defaultLimits, { strict: false })), ['STARTERS_TOO_FEW']);
  assert.ok(codes(validateLineup(lineup(7), roster(15), defaultLimits, { strict: false })).length === 0); // 7 is the minimum
  assert.deepEqual(codes(validateLineup(lineup(12), roster(15), defaultLimits, { strict: false })), ['STARTERS_TOO_MANY']);
  assert.ok(codes(validateLineup(lineup(11, ids(15).slice(11).concat(['p16', 'p17', 'p18', 'p19', 'p20', 'p21'])), roster(30), defaultLimits, { strict: false })).includes('SUBSTITUTES_TOO_MANY'));
  assert.ok(codes(validateLineup(lineup(11, ['p3']), roster(15), defaultLimits, { strict: false })).includes('DUPLICATE_PLAYER'));
  assert.ok(codes(validateLineup(lineup(11, ['zzz']), roster(15), defaultLimits, { strict: false })).includes('PLAYER_NOT_IN_TEAM'));
});
test('TC-13: unapproved, suspended and pending-discipline players; strict recheck blocks pending', () => {
  const r = roster(15, { p4: { eligibility: 'WITHDRAWN' }, p5: { suspended: true }, p6: { pendingDiscipline: true } });
  const loose = validateLineup(lineup(11), r, defaultLimits, { strict: false });
  assert.deepEqual(codes(blocking(loose)), ['PLAYER_NOT_APPROVED', 'PLAYER_SUSPENDED']); assert.equal(loose.find(i => i.code === 'DISCIPLINE_PENDING').severity, 'WARNING');
  assert.ok(codes(blocking(validateLineup(lineup(11), r, defaultLimits, { strict: true }))).includes('DISCIPLINE_PENDING'));
});
test('goalkeeper, captain and formation rules', () => {
  const r = roster(15);
  assert.ok(codes(validateLineup(lineup(11, [], { goalkeeperId: null }), r, defaultLimits, { strict: false })).includes('GOALKEEPER_REQUIRED'));
  assert.ok(codes(validateLineup(lineup(11, ['p12'], { goalkeeperId: 'p12' }), r, defaultLimits, { strict: false })).includes('GOALKEEPER_NOT_STARTER'));
  assert.ok(codes(validateLineup(lineup(11, [], { captainId: null }), r, defaultLimits, { strict: false })).includes('CAPTAIN_REQUIRED'));
  assert.ok(codes(validateLineup(lineup(11, [], { captainId: 'p14' }), r, defaultLimits, { strict: false })).includes('CAPTAIN_NOT_IN_LINEUP'));
  assert.ok(codes(validateLineup(lineup(11, [], { formation: '4-4-3' }), r, defaultLimits, { strict: false })).includes('FORMATION_INVALID'));
  assert.deepEqual(validateLineup(lineup(9, [], { formation: '3-3-2' }), r, defaultLimits, { strict: false }), []);
});
