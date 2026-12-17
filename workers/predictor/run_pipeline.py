"""EX-08 pipeline entry point.

  python run_pipeline.py [--real evidence/P19/real_matches.json] [--out evidence/P19/prediction_report.json] [--served-out evidence/P19/served_model_simulated.json]

* The real dataset (exported by scripts/p19-export-dataset.cjs from this system's own OFFICIAL confirmed results) is audited first.
* If the SRS threshold (>=1000 matches AND >=100 per class) is NOT met, real predictions are REFUSED: no model is fitted on real data and
  nothing in the report may be read as real performance. The pipeline then runs on a clearly labelled SIMULATED league (fixed seed).
* No network access, no personal data. Every simulated block carries "simulated": true and the SIMULATED banner.
"""
from __future__ import annotations

import argparse
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

from audit import REAL_SOURCE, SIM_SOURCE, audit
from features import load_spec, match_from_dict, spec_hash
from modeling import evaluate
from simulate import simulate_matches

BANNER = "SIMULATED — dữ liệu mô phỏng, KHÔNG phải hiệu năng thật; không dùng để bật dự đoán thật."
SIM_SEED = 20260101


def load_real(path: Path | None):
    if path is None or not Path(path).exists():
        return [], {"available": False, "note": "no real dataset file supplied"}
    doc = json.loads(Path(path).read_text(encoding="utf-8"))
    return [match_from_dict(d) for d in doc["matches"]], doc.get("provenance", {})


def run(real_matches, real_provenance: dict, simulation_seed: int = SIM_SEED, min_matches: int = 1000, min_per_class: int = 100) -> dict:
    spec = load_spec(); h = spec_hash(spec)
    real_audit = audit(real_matches, REAL_SOURCE, real_provenance, min_matches, min_per_class)
    report = {"experiment": "EX-08", "featureSpecSha256": h, "featureSpec": spec, "realData": {"audit": real_audit}, "realPredictionsEnabled": False}
    if real_audit["sufficient"]:
        result = evaluate(real_matches, spec)
        report["realData"].update({"status": "TRAINED", "evaluation": result, "simulated": False})
        report["realPredictionsEnabled"] = True  # still requires the admin to register + activate the model and PREDICTION_ENABLED=true
        report["simulation"] = {"status": "NOT_RUN", "reason": "real data is sufficient"}
    else:
        reasons = []
        if not real_audit['provenanceVerified']:
            reasons.append('Source/use rights and exclusion of test data have not been verified; a source label alone is insufficient')
        if not real_audit["meetsTotal"]:
            reasons.append(f"total {real_audit['total']} < {min_matches}")
        if not real_audit["meetsPerClass"]:
            reasons.append("class counts " + json.dumps(real_audit["counts"]) + f" (need >= {min_per_class} each)")
        report["realData"].update({"status": "REFUSED_INSUFFICIENT_DATA", "reasons": reasons, "evaluation": None, "simulated": False})
        sim = simulate_matches(simulation_seed)
        sim_audit = audit(sim, SIM_SOURCE, {"generator": "simulate.py", "seed": simulation_seed, "teams": 24, "seasons": 3})
        evaluation = evaluate(sim, spec)
        report["simulation"] = {"status": "RUN", "simulated": True, "banner": BANNER, "audit": sim_audit, "evaluation": evaluation}
        report["servedModelCandidate"] = {
            "version": f"sim-lr-{h[:8]}-s{simulation_seed}", "algorithm": "LOGISTIC_REGRESSION", "featureSpecHash": h, "simulated": True, "banner": BANNER,
            "datasetAudit": sim_audit, "coefficients": evaluation["servedLogistic"],
            "note": "Registrable in the API but never activatable: sufficient=false because the source is SIMULATED."}
    return report


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    root = Path(__file__).resolve().parents[2]
    ap.add_argument("--real", type=Path, default=root / "evidence/P19/real_matches.json")
    ap.add_argument("--out", type=Path, default=root / "evidence/P19/prediction_report.json")
    ap.add_argument("--served-out", type=Path, default=root / "evidence/P19/served_model_simulated.json")
    ap.add_argument("--seed", type=int, default=SIM_SEED)
    args = ap.parse_args(argv)
    sys.stdout.reconfigure(encoding="utf-8")
    real, prov = load_real(args.real)
    report = run(real, prov, args.seed)
    report["generatedAt"] = datetime.now(timezone.utc).isoformat(timespec="seconds")
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps(report, indent=2, ensure_ascii=False), encoding="utf-8")
    cand = report.get("servedModelCandidate")
    if cand:
        cand = {**cand, "trainedAt": report["generatedAt"]}
        args.served_out.write_text(json.dumps(cand, indent=2, ensure_ascii=False), encoding="utf-8")
    a = report["realData"]["audit"]
    print(f"real: total={a['total']} counts={a['counts']} sufficient={a['sufficient']} status={report['realData']['status']}")
    if report.get("simulation", {}).get("status") == "RUN":
        print(BANNER)
        for name, m in report["simulation"]["evaluation"]["models"].items():
            t = m["test"]; print(f"  [SIMULATED] {name:20s} acc={t['accuracy']:.4f} macroF1={t['macroF1']:.4f} logLoss={t['logLoss']:.4f}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
