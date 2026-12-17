"""EX-08 feature definition (SRS 12.3). Single source of truth for the Python pipeline; apps/api/src/prediction/features.ts
re-implements the SAME definition and a shared fixture test (fixtures/parity_fixture.json) proves both agree.

Rules enforced here:
  * Every feature of a match is computed from matches whose kickoff is STRICTLY BEFORE that match's kickoff.
  * Labels and the Elo/form/goal updates use the 90-minute (regular time) score only; extra time and shootouts are never read.
  * Matches that share a kickoff instant do not see each other (they are processed as one group).
"""
from __future__ import annotations

import hashlib
import json
import math
from dataclasses import dataclass
from pathlib import Path

SPEC_PATH = Path(__file__).with_name("feature_spec.json")
CLASSES = ("HOME", "DRAW", "AWAY")  # integer label = index in this tuple


def load_spec(path: Path = SPEC_PATH) -> dict:
    return json.loads(Path(path).read_text(encoding="utf-8"))


def spec_hash(spec: dict) -> str:
    """sha256 of the canonical JSON (sorted keys, compact separators). The spec is ASCII only and uses no integral floats."""
    return hashlib.sha256(json.dumps(spec, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode("ascii")).hexdigest()


@dataclass(frozen=True)
class Match:
    match_id: str
    kickoff_ms: int          # epoch milliseconds of the scheduled/actual kickoff
    home: str                # persistent team id (not the per-season id)
    away: str
    home_goals: int          # 90-minute score
    away_goals: int
    home_adv: int            # 1 only when the home side is a real home side (league home/away legs)

    @property
    def label(self) -> int:
        return 0 if self.home_goals > self.away_goals else (1 if self.home_goals == self.away_goals else 2)


def match_from_dict(d: dict) -> Match:
    return Match(str(d["matchId"]), int(d["kickoffMs"]), str(d["home"]), str(d["away"]), int(d["homeGoals"]), int(d["awayGoals"]), 1 if d["homeAdv"] else 0)


def match_to_dict(m: Match) -> dict:
    return {"matchId": m.match_id, "kickoffMs": m.kickoff_ms, "home": m.home, "away": m.away, "homeGoals": m.home_goals, "awayGoals": m.away_goals, "homeAdv": m.home_adv}


def order(matches) -> list:
    return sorted(matches, key=lambda m: (m.kickoff_ms, m.match_id))


class _Team:
    __slots__ = ("elo", "points", "n", "gf", "ga")

    def __init__(self, elo: float):
        self.elo = float(elo); self.points: list = []; self.n = 0; self.gf = 0; self.ga = 0


class Ratings:
    """Rolling state; `features()` only reads, `apply()` is the only mutation and must be called after the match is played."""

    def __init__(self, spec: dict):
        self.spec = spec; self.teams: dict = {}

    def _t(self, team: str) -> _Team:
        t = self.teams.get(team)
        if t is None:
            t = self.teams[team] = _Team(self.spec["elo"]["initial"])
        return t

    def _expected(self, diff: float) -> float:
        return 1.0 / (1.0 + 10.0 ** (-diff / self.spec["elo"]["scale"]))

    def _form(self, t: _Team) -> float:
        f = self.spec["form"]; w = f["window"]; last = t.points[-w:]
        return (sum(last) + (w - len(last)) * f["prior_points"]) / (w * f["max_points_per_match"])

    def _goals(self, t: _Team):
        g = self.spec["goals"]; d = t.n + g["prior_matches"]; p = g["prior_matches"] * g["prior_goals"]
        return (t.gf + p) / d, (t.ga + p) / d

    def features(self, home: str, away: str, home_adv: int) -> list:
        e = self.spec["elo"]; h = self._t(home); a = self._t(away)
        ha = e["home_advantage"] if home_adv else 0
        hgf, hga = self._goals(h); agf, aga = self._goals(a)
        values = {
            "elo_diff": (h.elo - a.elo) / e["scale"],
            "home_adv": float(1 if home_adv else 0),
            "form_diff": self._form(h) - self._form(a),
            "gf_diff": hgf - agf,
            "ga_diff": hga - aga,
            "strength_diff": self._expected(h.elo + ha - a.elo) - 0.5,
        }
        return [values[name] for name in self.spec["features"]]

    def apply(self, m: Match) -> None:
        e = self.spec["elo"]; h = self._t(m.home); a = self._t(m.away)
        ha = e["home_advantage"] if m.home_adv else 0
        expected = self._expected(h.elo + ha - a.elo)
        score = 1.0 if m.label == 0 else (0.5 if m.label == 1 else 0.0)
        delta = e["k"] * (score - expected)
        h.elo += delta; a.elo -= delta
        h.points.append(3 if m.label == 0 else (1 if m.label == 1 else 0)); a.points.append(3 if m.label == 2 else (1 if m.label == 1 else 0))
        h.n += 1; a.n += 1; h.gf += m.home_goals; h.ga += m.away_goals; a.gf += m.away_goals; a.ga += m.home_goals


def build_dataset(matches, spec: dict):
    """Chronological pass. Returns [(match, features, label)] where features never include the match itself or any later/same-instant match."""
    ratings = Ratings(spec); rows = []; ordered = order(matches); i = 0
    while i < len(ordered):
        j = i
        while j < len(ordered) and ordered[j].kickoff_ms == ordered[i].kickoff_ms:
            j += 1
        group = ordered[i:j]
        for m in group:
            rows.append((m, ratings.features(m.home, m.away, m.home_adv), m.label))
        for m in group:
            ratings.apply(m)
        i = j
    return rows


def features_at(history, spec: dict, home: str, away: str, kickoff_ms: int, home_adv: int) -> list:
    """Features for a (future) match at `kickoff_ms`: only history with kickoff < kickoff_ms is read (strict)."""
    ratings = Ratings(spec)
    for m in order(h for h in history if h.kickoff_ms < kickoff_ms):
        ratings.apply(m)
    return ratings.features(home, away, home_adv)


def softmax_probabilities(weights, intercept, x) -> list:
    z = [sum(w * v for w, v in zip(row, x)) + b for row, b in zip(weights, intercept)]
    top = max(z); ex = [math.exp(v - top) for v in z]; s = sum(ex)
    return [v / s for v in ex]


def basis_points(p) -> list:
    """Largest-remainder rounding of a probability vector to integer basis points that sum to exactly 10000 (ties: lower index first)."""
    total = sum(p); scaled = [v / total * 10000 for v in p]; base = [math.floor(v) for v in scaled]
    short = 10000 - sum(base)
    for idx in sorted(range(len(p)), key=lambda k: (-(scaled[k] - base[k]), k))[:short]:
        base[idx] += 1
    return base
