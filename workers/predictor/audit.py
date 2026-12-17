"""Dataset audit (SRS 12.3 start threshold: >=1000 matches with a valid source AND >=100 per class)."""
from __future__ import annotations

import hashlib
import json

from features import CLASSES, match_to_dict, order

MIN_MATCHES = 1000
MIN_PER_CLASS = 100
REAL_SOURCE = "REAL_OFFICIAL"
SIM_SOURCE = "SIMULATED"


def dataset_hash(matches) -> str:
    payload = json.dumps([match_to_dict(m) for m in order(matches)], sort_keys=True, separators=(",", ":"))
    return hashlib.sha256(payload.encode("utf-8")).hexdigest()


def audit(matches, source: str, provenance: dict | None = None, min_matches: int = MIN_MATCHES, min_per_class: int = MIN_PER_CLASS) -> dict:
    """`sufficient` is False for ANY simulated dataset by construction: simulated data can demonstrate the pipeline, never enable real predictions."""
    ordered = order(matches)
    counts = {c: 0 for c in CLASSES}
    for m in ordered:
        counts[CLASSES[m.label]] += 1
    total = len(ordered)
    meets_total = total >= min_matches
    meets_classes = all(v >= min_per_class for v in counts.values())
    simulated = source != REAL_SOURCE
    provenance = provenance or {}
    provenance_verified = (provenance.get('verified') is True
                           and isinstance(provenance.get('reviewReference'), str)
                           and bool(provenance['reviewReference'].strip())
                           and provenance.get('containsTestData') is False)
    return {
        "source": source,
        "simulated": simulated,
        "label": "REGULAR_TIME_90 (extra time and shootouts are never used for labels)",
        "total": total,
        "counts": counts,
        "thresholds": {"minMatches": min_matches, "minPerClass": min_per_class},
        "meetsTotal": meets_total,
        "meetsPerClass": meets_classes,
        "provenanceVerified": provenance_verified,
        "sufficient": bool(meets_total and meets_classes and not simulated and provenance_verified),
        "firstKickoffMs": ordered[0].kickoff_ms if ordered else None,
        "lastKickoffMs": ordered[-1].kickoff_ms if ordered else None,
        "teams": len({t for m in ordered for t in (m.home, m.away)}),
        "datasetSha256": dataset_hash(ordered),
        "provenance": provenance or {},
    }
