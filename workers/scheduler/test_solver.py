import unittest

from solver import solve


def snapshot(**over):
    snap = {
        'window': {'start': 0, 'end': 14 * 1440}, 'config': {'restMinutes': 2880, 'bufferMinutes': 30, 'durationMinutes': 120},
        'stepMinutes': 60, 'days': 14, 'dayStartMinute': 480, 'dayEndMinute': 1200, 'firstDayMinute': 0, 'fromMinute': 0,
        'preferredStartMinute': 540, 'preferredEndMinute': 1080, 'restTargetMinutes': 4320,
        'pitches': [{'id': 'P1'}], 'refereeTeams': [{'id': 'C1', 'members': ['r1']}, {'id': 'C2', 'members': ['r2']}], 'affiliations': {}, 'blocks': [],
        'matches': [
            {'id': 'm1', 'round': 1, 'candidates': ['A', 'B'], 'after': [], 'previous': None, 'fixed': None},
            {'id': 'm2', 'round': 1, 'candidates': ['C', 'D'], 'after': [], 'previous': None, 'fixed': None},
            {'id': 'm3', 'round': 2, 'candidates': ['A', 'C'], 'after': [], 'previous': None, 'fixed': None},
        ],
    }
    snap.update(over)
    return snap


def overlaps(a, b, gap=0):
    return a['start'] < b['end'] + gap and b['start'] < a['end'] + gap


class SolverTest(unittest.TestCase):
    def test_hard_constraints_hold(self):
        r = solve(snapshot(), seed=1, time_limit=10)
        self.assertIn(r['status'], ('OPTIMAL', 'FEASIBLE'))
        a = {x['matchId']: x for x in r['assignments']}
        self.assertEqual(set(a), {'m1', 'm2', 'm3'})
        self.assertFalse(overlaps(a['m1'], a['m2'], 30))  # one pitch + buffer
        for x, y in (('m1', 'm3'), ('m2', 'm3')):  # shared team => rest 48h between end and next start
            first, second = sorted((a[x], a[y]), key=lambda v: v['start'])
            self.assertGreaterEqual(second['start'], first['end'] + 2880)

    def test_deterministic_for_same_seed(self):
        one = solve(snapshot(), seed=7, time_limit=10); two = solve(snapshot(), seed=7, time_limit=10)
        self.assertEqual(one['inputHash'], two['inputHash']); self.assertEqual(one['objective'], two['objective'])

    def test_overlapping_duplicate_blocks_do_not_make_it_infeasible(self):
        block = {'kind': 'TEAM', 'id': 'A', 'start': 0, 'end': 1440, 'hard': True}
        r = solve(snapshot(blocks=[block, dict(block)]), seed=1, time_limit=10)
        self.assertIn(r['status'], ('OPTIMAL', 'FEASIBLE'))
        for x in r['assignments']:
            if x['matchId'] in ('m1', 'm3'):
                self.assertGreaterEqual(x['start'], 1440)

    def test_impossible_input_is_infeasible_not_a_plan(self):
        r = solve(snapshot(window={'start': 0, 'end': 300}, days=1), seed=1, time_limit=10)
        self.assertIn(r['status'], ('INFEASIBLE', 'UNKNOWN', 'MODEL_INVALID')); self.assertEqual(r['assignments'], [])

    def test_referee_conflict_of_interest_excluded(self):
        r = solve(snapshot(affiliations={'r1': ['A']}), seed=1, time_limit=10)
        for x in r['assignments']:
            if x['matchId'] in ('m1', 'm3'):
                self.assertEqual(x['refereeTeamId'], 'C2')

    def test_locked_match_is_never_moved_and_occupies_its_pitch(self):
        snap = snapshot(); snap['matches'][0]['fixed'] = {'start': 540, 'pitchId': 'P1', 'refereeTeamId': 'C1'}
        r = solve(snap, seed=1, time_limit=10)
        self.assertNotIn('m1', {x['matchId'] for x in r['assignments']})
        for x in r['assignments']:
            self.assertFalse(overlaps({'start': 540, 'end': 660}, x, 30))


    def test_season_calendar_days_slots_capacity_and_weekly_rounds(self):
        # P21.S1: day 0 is a Monday (dayWeek counts Mon-Sun weeks); only Sat/Sun allowed, fixed slots, max 1 match per day, one round per week.
        days = 21
        snap = snapshot(days=days, window={'start': 0, 'end': days * 1440}, pitches=[{'id': 'P1'}, {'id': 'P2'}],
                        slotMinutes=[930, 1065], allowedDays=[d for d in range(days) if d % 7 in (5, 6)], maxPerDay=1,
                        weeklyRounds=True, dayWeek=[d // 7 for d in range(days)])
        r = solve(snap, seed=1, time_limit=20)
        self.assertIn(r['status'], ('OPTIMAL', 'FEASIBLE'))
        a = {x['matchId']: x for x in r['assignments']}
        for x in a.values():
            self.assertIn((x['start'] // 1440) % 7, (5, 6))
            self.assertIn(x['start'] % 1440, (930, 1065))
        per_day = {}
        for x in a.values():
            per_day[x['start'] // 1440] = per_day.get(x['start'] // 1440, 0) + 1
        self.assertLessEqual(max(per_day.values()), 1)
        week = lambda m: a[m]['start'] // 1440 // 7
        self.assertEqual(week('m1'), week('m2'))
        self.assertGreater(week('m3'), week('m1'))

    def test_season_calendar_too_tight_is_infeasible(self):
        r = solve(snapshot(slotMinutes=[930], allowedDays=[5], maxPerDay=1), seed=1, time_limit=10)  # one slot in two weeks for 3 matches
        self.assertEqual(r['status'], 'INFEASIBLE')

if __name__ == '__main__':
    unittest.main()
