"""SIMULATED match generator (EX-08, SRS 12.3: 'thử nghiệm dữ liệu mô phỏng có nhãn rõ').
Latent attack/defence strengths drive Poisson goals; it exists only to demonstrate the pipeline end to end. Nothing here is real data
and no metric computed from it may be presented as real performance. Fixed seed -> byte-identical output."""
from __future__ import annotations

import numpy as np

from features import Match

SIMULATED_LABEL = "SIMULATED"
WEEK_MS = 7 * 24 * 3600 * 1000
START_MS = 1_735_689_600_000  # 2025-01-01T00:00:00Z, arbitrary fixed origin


def simulate_matches(seed: int = 20260101, teams: int = 24, seasons: int = 3, home_effect: float = 0.25, base_log_rate: float = 0.2) -> list:
    rng = np.random.RandomState(seed)
    attack = rng.normal(0.0, 0.30, teams); defence = rng.normal(0.0, 0.30, teams)
    out = []; clock = START_MS; n = 0
    for _ in range(seasons):
        # round-robin by circle method, then the reverse leg with home/away swapped (BR-07)
        ids = list(range(teams)); rounds = []
        for r in range(teams - 1):
            rounds.append([(ids[i], ids[teams - 1 - i]) if (i + r) % 2 == 0 else (ids[teams - 1 - i], ids[i]) for i in range(teams // 2)])
            ids = [ids[0]] + [ids[-1]] + ids[1:-1]
        rounds = rounds + [[(b, a) for a, b in rd] for rd in rounds]
        for rd in rounds:
            for k, (h, a) in enumerate(rd):
                lam_h = float(np.exp(base_log_rate + home_effect + attack[h] - defence[a]))
                lam_a = float(np.exp(base_log_rate + attack[a] - defence[h]))
                n += 1
                out.append(Match(f"SIM-{n:05d}", clock + k * 3600 * 1000, f"SIM-T{h + 1:02d}", f"SIM-T{a + 1:02d}", int(rng.poisson(lam_h)), int(rng.poisson(lam_a)), 1))
            clock += WEEK_MS
        # strengths drift a little between seasons (transfers, form): a real system never sees fixed strengths
        attack = attack + rng.normal(0.0, 0.08, teams); defence = defence + rng.normal(0.0, 0.08, teams)
        clock += 8 * WEEK_MS
    return out
