"""EX-08 unit tests: leakage, chronological split, probability sums, insufficient-data refusal, determinism, parity fixture drift."""
import json
import random
import unittest
from dataclasses import replace
from pathlib import Path

from audit import REAL_SOURCE, SIM_SOURCE, audit
from features import Match, basis_points, build_dataset, features_at, load_spec, match_to_dict, softmax_probabilities, spec_hash
from make_parity_fixture import build as build_parity
from modeling import chronological_split, evaluate
from run_pipeline import run
from simulate import simulate_matches

SPEC = load_spec()
HERE = Path(__file__).parent


def small_history(n=60, seed=3):
    r = random.Random(seed); ms = []
    for i in range(n):
        h, a = r.sample(range(8), 2)
        ms.append(Match(f"M{i:04d}", 1_800_000_000_000 + i * 3_600_000 * 24, f"T{h}", f"T{a}", r.randint(0, 4), r.randint(0, 3), 1))
    return ms


class Leakage(unittest.TestCase):
    def test_shuffling_future_matches_does_not_change_features(self):
        ms = small_history(); cut = 40
        base = build_dataset(ms, SPEC)[: cut]
        future = ms[cut:]
        scrambled = []
        r = random.Random(11)
        for m in future:  # change future scores, swap teams, shuffle order: nothing before `cut` may react
            scrambled.append(replace(m, home_goals=r.randint(0, 9), away_goals=r.randint(0, 9), home=m.away, away=m.home))
        r.shuffle(scrambled)
        again = build_dataset(ms[:cut] + scrambled, SPEC)[: cut]
        self.assertEqual([(a[0].match_id, a[1]) for a in base], [(a[0].match_id, a[1]) for a in again])

    def test_features_at_time_t_ignore_matches_with_kickoff_ge_t(self):
        ms = small_history(); t = ms[30].kickoff_ms
        x = features_at(ms, SPEC, "T1", "T2", t, 1)
        # matches AT t and after t are mutated beyond recognition; the feature vector must be identical
        mutated = [replace(m, home_goals=9, away_goals=0) if m.kickoff_ms >= t else m for m in ms]
        self.assertEqual(x, features_at(mutated, SPEC, "T1", "T2", t, 1))
        self.assertEqual(x, features_at([m for m in ms if m.kickoff_ms < t], SPEC, "T1", "T2", t, 1))
        self.assertNotEqual(x, features_at(ms, SPEC, "T1", "T2", ms[-1].kickoff_ms + 1, 1))  # sanity: later t does see them

    def test_same_instant_matches_do_not_see_each_other_and_label_is_not_a_feature(self):
        a = Match("A", 1000, "X", "Y", 5, 0, 1); b = Match("B", 1000, "X", "Z", 0, 5, 1)
        rows = build_dataset([a, b], SPEC)
        self.assertEqual(rows[0][1], build_dataset([a], SPEC)[0][1])
        flipped = build_dataset([replace(a, home_goals=0, away_goals=5), b], SPEC)
        self.assertEqual(rows[0][1], flipped[0][1])  # own score never feeds own features
        self.assertEqual(rows[1][1], flipped[1][1])

    def test_dataset_builder_agrees_with_point_in_time_features(self):
        ms = small_history()
        for m, x, _ in build_dataset(ms, SPEC)[::7]:
            self.assertEqual(x, features_at(ms, SPEC, m.home, m.away, m.kickoff_ms, m.home_adv))

    def test_label_is_regular_time_only(self):
        # a match decided in extra time/shootout is exported with its 90-minute score (draw); labels cannot be anything else
        self.assertEqual(Match("E", 1, "A", "B", 1, 1, 1).label, 1)
        self.assertEqual({Match("E", 1, "A", "B", h, a, 1).label for h, a in [(2, 1), (1, 1), (0, 4)]}, {0, 1, 2})

    def test_neutral_flag_removes_home_advantage(self):
        ms = small_history()
        self.assertEqual(features_at(ms, SPEC, "T1", "T2", ms[-1].kickoff_ms + 1, 0)[1], 0.0)
        self.assertEqual(features_at(ms, SPEC, "T1", "T2", ms[-1].kickoff_ms + 1, 1)[1], 1.0)


class Split(unittest.TestCase):
    def test_split_is_chronological_and_never_shuffled(self):
        rows = build_dataset(simulate_matches(5, teams=10, seasons=2), SPEC)
        tr, va, te = chronological_split(rows)
        self.assertEqual(len(tr) + len(va) + len(te), len(rows))
        self.assertLess(tr[-1][0].kickoff_ms, va[0][0].kickoff_ms)
        self.assertLess(va[-1][0].kickoff_ms, te[0][0].kickoff_ms)
        self.assertEqual([r[0].match_id for r in tr + va + te], [r[0].match_id for r in rows])

    def test_split_never_cuts_through_one_kickoff_instant(self):
        ms = [Match(f"G{i}", 1000 * (i // 4), f"T{i % 8}", f"T{(i + 1) % 8}", 1, 0, 1) for i in range(100)]
        tr, va, te = chronological_split(build_dataset(ms, SPEC))
        for left, right in ((tr, va), (va, te)):
            if left and right:
                self.assertLess(left[-1][0].kickoff_ms, right[0][0].kickoff_ms)


class Probabilities(unittest.TestCase):
    def test_probabilities_sum_to_one_and_basis_points_to_10000(self):
        r = random.Random(1)
        for _ in range(2000):
            w = [[r.uniform(-3, 3) for _ in range(6)] for _ in range(3)]; b = [r.uniform(-2, 2) for _ in range(3)]; x = [r.uniform(-2, 2) for _ in range(6)]
            p = softmax_probabilities(w, b, x)
            self.assertAlmostEqual(sum(p), 1.0, places=12)
            self.assertEqual(sum(basis_points(p)), 10000)
            self.assertTrue(all(v >= 0 for v in basis_points(p)))

    def test_basis_points_edge_cases(self):
        self.assertEqual(sum(basis_points([1 / 3, 1 / 3, 1 / 3])), 10000)
        self.assertEqual(basis_points([1.0, 0.0, 0.0]), [10000, 0, 0])


class Audit(unittest.TestCase):
    def test_threshold_rules(self):
        ok = [Match(f"{i}", i, "A", "B", [2, 1, 0][i % 3], [0, 1, 2][i % 3], 1) for i in range(1200)]
        verified = {'verified': True, 'reviewReference': 'isolated unit fixture', 'containsTestData': False}
        self.assertTrue(audit(ok, REAL_SOURCE, verified)["sufficient"])
        self.assertFalse(audit(ok, REAL_SOURCE)["sufficient"], 'source label is not provenance')
        self.assertFalse(audit(ok, REAL_SOURCE, {**verified, 'containsTestData': True})['sufficient'])
        self.assertFalse(audit(ok, REAL_SOURCE, {**verified, 'reviewReference': ''})['sufficient'])
        self.assertFalse(audit(ok[:999], REAL_SOURCE)["sufficient"])
        skewed = [Match(f"{i}", i, "A", "B", 1 if i % 50 == 0 else 2, 1 if i % 50 == 0 else 0, 1) for i in range(1200)]  # DRAW has 24 rows
        a = audit(skewed, REAL_SOURCE); self.assertTrue(a["meetsTotal"]); self.assertFalse(a["meetsPerClass"]); self.assertFalse(a["sufficient"])

    def test_simulated_data_is_never_sufficient(self):
        sim = simulate_matches(7)
        a = audit(sim, SIM_SOURCE)
        self.assertTrue(a["meetsTotal"] and a["meetsPerClass"]); self.assertTrue(a["simulated"]); self.assertFalse(a["sufficient"])


class Pipeline(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.report = run([], {"note": "empty"})

    def test_insufficient_real_data_is_refused_and_simulation_is_labelled(self):
        r = self.report
        self.assertFalse(r["realPredictionsEnabled"])
        self.assertEqual(r["realData"]["status"], "REFUSED_INSUFFICIENT_DATA"); self.assertIsNone(r["realData"]["evaluation"])
        sim = r["simulation"]
        self.assertTrue(sim["simulated"]); self.assertIn("SIMULATED", sim["banner"]); self.assertEqual(sim["audit"]["source"], "SIMULATED")
        self.assertGreaterEqual(sim["audit"]["total"], 1500)
        cand = r["servedModelCandidate"]
        self.assertTrue(cand["simulated"]); self.assertFalse(cand["datasetAudit"]["sufficient"]); self.assertEqual(cand["featureSpecHash"], spec_hash(SPEC))

    def test_small_real_dataset_does_not_enable_predictions(self):
        real = [Match(f"R{i}", 1000 + i, "A", "B", 1, 0, 1) for i in range(300)]
        r = run(real, {})
        self.assertFalse(r["realPredictionsEnabled"]); self.assertEqual(r["realData"]["status"], "REFUSED_INSUFFICIENT_DATA")
        self.assertTrue(any("300" in s for s in r["realData"]["reasons"]))

    def test_report_has_required_metrics_and_baseline_side_by_side(self):
        models = self.report["simulation"]["evaluation"]["models"]
        self.assertEqual(set(models), {"majorityBaseline", "logisticRegression", "randomForest"})
        for m in models.values():
            for part in ("validation", "test"):
                for key in ("accuracy", "macroF1", "logLoss", "trueCounts", "predictedCounts", "n"):
                    self.assertIn(key, m[part])
        self.assertEqual(set(self.report["simulation"]["evaluation"]["split"]["classCounts"]["test"]), {"HOME", "DRAW", "AWAY"})
        self.assertNotIn("targetAccuracy", json.dumps(self.report))

    def test_determinism_with_fixed_seed(self):
        a = evaluate(simulate_matches(99, teams=12, seasons=2), SPEC); b = evaluate(simulate_matches(99, teams=12, seasons=2), SPEC)
        self.assertEqual(json.dumps(a, sort_keys=True), json.dumps(b, sort_keys=True))
        self.assertEqual(simulate_matches(5), simulate_matches(5))
        self.assertNotEqual([match_to_dict(m) for m in simulate_matches(5)][:3], [match_to_dict(m) for m in simulate_matches(6)][:3])

    def test_served_coefficients_are_a_valid_3x6_model(self):
        s = self.report["simulation"]["evaluation"]["servedLogistic"]
        self.assertEqual((len(s["weights"]), len(s["weights"][0]), len(s["intercept"])), (3, 6, 3)); self.assertEqual(s["features"], SPEC["features"])


class Parity(unittest.TestCase):
    def test_fixture_matches_current_python_implementation(self):
        stored = json.loads((HERE / "fixtures" / "parity_fixture.json").read_text(encoding="utf-8"))
        self.assertEqual(stored, json.loads(json.dumps(build_parity())), "fixtures/parity_fixture.json is stale: run python make_parity_fixture.py")
        self.assertEqual(stored["featureSpecSha256"], spec_hash(SPEC))


if __name__ == "__main__":
    unittest.main()
