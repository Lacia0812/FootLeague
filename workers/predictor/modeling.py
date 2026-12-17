"""Chronological split, baseline / Logistic Regression / Random Forest training and evaluation (EX-08). Fixed seeds, single-threaded."""
from __future__ import annotations

import warnings

import numpy as np
from sklearn.ensemble import RandomForestClassifier
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import accuracy_score, confusion_matrix, f1_score, log_loss

from features import CLASSES, build_dataset, order

SEED = 20260101
LABELS = [0, 1, 2]
LR_GRID = [0.01, 0.1, 1.0, 10.0]
RF_GRID = [{"n_estimators": n, "max_depth": d, "min_samples_leaf": leaf} for n in (100, 300) for d in (3, 5, 8, None) for leaf in (5, 20)]
PROB_FLOOR = 1e-6


def chronological_split(rows, train: float = 0.6, validation: float = 0.2):
    """rows are chronologically ordered. Cuts are moved forward to a kickoff boundary so no instant straddles two sets; no shuffling."""
    n = len(rows)
    def cut(frac):
        i = int(n * frac)
        while 0 < i < n and rows[i][0].kickoff_ms == rows[i - 1][0].kickoff_ms:
            i += 1
        return i
    a = cut(train); b = max(a, cut(train + validation))
    return rows[:a], rows[a:b], rows[b:]


def _xy(rows):
    return np.array([r[1] for r in rows], dtype=float).reshape(len(rows), -1), np.array([r[2] for r in rows], dtype=int)


def _full_proba(model, x):
    """Always return an (n,3) matrix in HOME/DRAW/AWAY order even if a class is missing from the training labels."""
    raw = model.predict_proba(x); out = np.zeros((x.shape[0], 3))
    for col, cls in enumerate(model.classes_):
        out[:, int(cls)] = raw[:, col]
    return out


def _metrics(y, proba) -> dict:
    p = np.clip(proba, PROB_FLOOR, 1.0); p = p / p.sum(axis=1, keepdims=True)
    pred = proba.argmax(axis=1)
    return {
        "n": int(len(y)),
        "accuracy": round(float(accuracy_score(y, pred)), 6),
        "macroF1": round(float(f1_score(y, pred, labels=LABELS, average="macro", zero_division=0)), 6),
        "logLoss": round(float(log_loss(y, p, labels=LABELS)), 6),
        "trueCounts": {c: int((y == i).sum()) for i, c in enumerate(CLASSES)},
        "predictedCounts": {c: int((pred == i).sum()) for i, c in enumerate(CLASSES)},
        "confusion": confusion_matrix(y, pred, labels=LABELS).tolist(),
    }


class _Majority:
    """Majority-class baseline: always predicts the most common training class, probabilities = training class frequencies."""
    def __init__(self, y):
        counts = np.bincount(y, minlength=3).astype(float); self.freq = counts / counts.sum()
    def proba(self, x):
        return np.tile(self.freq, (x.shape[0], 1))


def _lr(c, x, y):
    with warnings.catch_warnings():
        warnings.simplefilter("ignore")
        return LogisticRegression(C=c, max_iter=2000, solver="lbfgs", random_state=SEED).fit(x, y)


def _rf(params, x, y):
    return RandomForestClassifier(random_state=SEED, n_jobs=1, **params).fit(x, y)


def evaluate(matches, spec: dict) -> dict:
    """Features -> chronological split -> tune on validation -> refit on train+validation -> evaluate once on the later test set."""
    rows = build_dataset(order(matches), spec)
    train, valid, test = chronological_split(rows)
    if not train or not valid or not test:
        raise ValueError("not enough matches for a train/validation/test split")
    xt, yt = _xy(train); xv, yv = _xy(valid); xs, ys = _xy(test)
    split = {"train": len(train), "validation": len(valid), "test": len(test),
             "trainEndKickoffMs": train[-1][0].kickoff_ms, "validationStartKickoffMs": valid[0][0].kickoff_ms, "validationEndKickoffMs": valid[-1][0].kickoff_ms, "testStartKickoffMs": test[0][0].kickoff_ms,
             "shuffled": False}
    classes = lambda y: {c: int((y == i).sum()) for i, c in enumerate(CLASSES)}
    split["classCounts"] = {"train": classes(yt), "validation": classes(yv), "test": classes(ys)}

    lr_val = [(c, _metrics(yv, _full_proba(_lr(c, xt, yt), xv))["logLoss"]) for c in LR_GRID]
    best_c = min(lr_val, key=lambda t: (t[1], t[0]))[0]
    rf_val = [(p, _metrics(yv, _full_proba(_rf(p, xt, yt), xv))["logLoss"]) for p in RF_GRID]
    best_rf = min(rf_val, key=lambda t: t[1])[0]

    xf = np.vstack([xt, xv]); yf = np.concatenate([yt, yv])
    maj_val = _Majority(yt); maj_final = _Majority(yf)
    lr_final = _lr(best_c, xf, yf); rf_final = _rf(best_rf, xf, yf)
    models = {
        "majorityBaseline": {"validation": _metrics(yv, maj_val.proba(xv)), "test": _metrics(ys, maj_final.proba(xs)), "majorityClass": CLASSES[int(np.argmax(maj_final.freq))]},
        "logisticRegression": {"role": "baseline model", "chosenC": best_c, "validation": _metrics(yv, _full_proba(_lr(best_c, xt, yt), xv)), "test": _metrics(ys, _full_proba(lr_final, xs))},
        "randomForest": {"role": "comparison model", "chosenParams": best_rf, "validation": _metrics(yv, _full_proba(_rf(best_rf, xt, yt), xv)), "test": _metrics(ys, _full_proba(rf_final, xs))},
    }
    # Honest comparison against the baselines; no target accuracy is set in advance.
    for name in ("logisticRegression", "randomForest"):
        t = models[name]["test"]; b = models["majorityBaseline"]["test"]
        models[name]["vsMajorityOnTest"] = {"accuracyDelta": round(t["accuracy"] - b["accuracy"], 6), "macroF1Delta": round(t["macroF1"] - b["macroF1"], 6), "logLossDelta": round(t["logLoss"] - b["logLoss"], 6)}
    served = {"classOrder": list(CLASSES), "features": list(spec["features"]),
              "weights": [[float(v) for v in row] for row in lr_final.coef_.tolist()], "intercept": [float(v) for v in lr_final.intercept_.tolist()], "C": best_c}
    return {"split": split, "tuning": {"logisticRegression": [{"C": c, "validationLogLoss": round(v, 6)} for c, v in lr_val],
                                       "randomForest": [{**p, "validationLogLoss": round(v, 6)} for p, v in rf_val]},
            "models": models, "servedLogistic": served}
