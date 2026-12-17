"""CP-SAT schedule solver (SRS 6.6). Pure function of a JSON snapshot: no database, no network, no clock.

All times are integer minutes from the snapshot origin. The API re-validates every returned plan with its own independent validator
and refuses to offer a plan that fails, so this module is a proposal generator, never the authority.

Hard constraints modelled (H1-H6): one placement per match, no overlap on a pitch (with buffer), per team (with rest), per referee person,
blocks/closed pitches, season window, referee conflict of interest, dependency order (+rest), locked matches fixed.
Soft terms (S1-S4, weights 10/3/2/1/20): rest below target, unpreferred hours, home/away streaks (direction is locked by the draw, so this
term is reported but constant), referee load imbalance, changes to the previously published schedule.
"""
from __future__ import annotations

import hashlib
import json
import math
import time

from ortools.sat.python import cp_model

MODEL_VERSION = 'cpsat-v1'
DEFAULT_WEIGHTS = {'rest': 10, 'hours': 3, 'homeAway': 2, 'referee': 1, 'change': 20}
REST_BLOCK = 12 * 60  # rest differences are counted in 12-hour blocks


def input_hash(snapshot: dict) -> str:
    return hashlib.sha256(json.dumps(snapshot, sort_keys=True, separators=(',', ':')).encode()).hexdigest()


def _grid(snap: dict) -> tuple[int, list[int], list[int]]:
    """Start = firstDay + day*1440 + offsets[k]. offsets = the season's fixed slots (P21.S1) or dayStart + k*step.
    Returns (days, offsets, unpreferred cost per k)."""
    step = snap['stepMinutes']; duration = snap['config']['durationMinutes']
    if snap.get('slotMinutes'):
        offsets = sorted(snap['slotMinutes'])
    else:
        count = (snap['dayEndMinute'] - snap['dayStartMinute'] - duration) // step + 1
        offsets = [snap['dayStartMinute'] + k * step for k in range(max(0, count))]
    pref = snap.get('preferredStartMinute'), snap.get('preferredEndMinute')
    cost = [0 if pref[0] is None or pref[1] is None or (pref[0] <= local and local + duration <= pref[1]) else 1 for local in offsets]
    return snap['days'], offsets, cost


def solve(snap: dict, seed: int = 1, time_limit: float = 60.0, weights: dict | None = None) -> dict:
    t0 = time.monotonic()
    w = {**DEFAULT_WEIGHTS, **(weights or {})}
    cfg = snap['config']; duration = cfg['durationMinutes']; buffer = cfg['bufferMinutes']; rest = cfg['restMinutes']
    matches = {m['id']: m for m in snap['matches']}
    free = [m for m in snap['matches'] if not m.get('fixed')]
    fixed = [m for m in snap['matches'] if m.get('fixed')]
    pitches = [p['id'] for p in snap['pitches']]
    crews = {c['id']: c for c in snap['refereeTeams']}
    days, offsets, cost_k = _grid(snap); per_day = len(offsets)
    allowed_days = [d for d in snap['allowedDays'] if 0 <= d < days] if snap.get('allowedDays') is not None else list(range(days))
    result = {'modelVersion': MODEL_VERSION, 'seed': seed, 'inputHash': input_hash(snap), 'weights': w}
    if not free:
        return {**result, 'status': 'OPTIMAL', 'objective': 0.0, 'bestBound': 0.0, 'runtimeMs': 0, 'assignments': [], 'terms': {}}
    if per_day <= 0 or days <= 0 or not allowed_days or not pitches or not crews:
        return {**result, 'status': 'INFEASIBLE', 'objective': None, 'bestBound': None, 'runtimeMs': int((time.monotonic() - t0) * 1000), 'assignments': [], 'terms': {}, 'reason': 'no slots, pitches or referee crews'}

    model = cp_model.CpModel()
    start = {}; day_var = {}; k_var = {}; pitch_bool = {}; crew_bool = {}
    aux = {'pres': [], 'hours': [], 'rest': [], 'loads': {}, 'devs': {}, 'same': []}  # derived variables, hinted so the baseline plan is a complete solution
    first_day = snap['firstDayMinute']
    for m in free:
        # H1: exactly one start / pitch / crew per match. Start is restricted to the slot grid through index variables:
        # d = allowed day (season weekdays, P21.S1), k = slot of the day; off = offsets[k].
        # Dependency lower bound (H4) from sources that are fixed is applied directly; free sources by constraint below.
        d = model.NewIntVarFromDomain(cp_model.Domain.FromValues(allowed_days), f'd_{m["id"]}'); k = model.NewIntVar(0, per_day - 1, f'k_{m["id"]}')
        off = model.NewIntVar(min(offsets), max(offsets), f'o_{m["id"]}'); model.AddElement(k, offsets, off)
        s = model.NewIntVar(first_day + min(offsets), first_day + (days - 1) * 1440 + max(offsets), f's_{m["id"]}')
        model.Add(s == first_day + d * 1440 + off)
        model.Add(s >= snap['fromMinute']); model.Add(s + duration <= snap['window']['end']); model.Add(s >= snap['window']['start'])
        start[m['id']] = s; day_var[m['id']] = d; k_var[m['id']] = k
        pitch_bool[m['id']] = {p: model.NewBoolVar(f'p_{m["id"]}_{p}') for p in pitches}
        model.AddExactlyOne(pitch_bool[m['id']].values())
        crew_bool[m['id']] = {c: model.NewBoolVar(f'c_{m["id"]}_{c}') for c in crews}
        model.AddExactlyOne(crew_bool[m['id']].values())

    def interval(mid, length):
        return model.NewIntervalVar(start[mid], length, start[mid] + length, f'iv_{mid}_{length}')

    pitch_iv = {p: [] for p in pitches}
    for m in free:
        for p in pitches:
            pitch_iv[p].append(model.NewOptionalIntervalVar(start[m['id']], duration + buffer, start[m['id']] + duration + buffer, pitch_bool[m['id']][p], f'pi_{m["id"]}_{p}'))
    for fm in fixed:  # H5: matches that already started/played occupy their resources
        f = fm['fixed']
        if f['pitchId'] in pitch_iv:
            pitch_iv[f['pitchId']].append(model.NewIntervalVar(f['start'], duration + buffer, f['start'] + duration + buffer, f'fx_p_{fm["id"]}'))
    for ivs in pitch_iv.values():
        model.AddNoOverlap(ivs)

    # Resource blocks (H3): exact (unpadded) overlap with hard blocks, as the independent validator checks them.
    pitch_blocks = {}; team_blocks = {}; ref_blocks = {}
    for blk in snap['blocks']:
        if blk.get('hard', True):
            {'PITCH': pitch_blocks, 'TEAM': team_blocks, 'REFEREE': ref_blocks}.get(blk['kind'], {}).setdefault(blk['id'], []).append(blk)

    def block_ivs(blocks, tag):
        # Overlapping/duplicate blocks of one resource are merged first: two overlapping fixed intervals would make NoOverlap trivially infeasible.
        merged = []
        for b in sorted((x for x in blocks if x['end'] > x['start']), key=lambda x: (x['start'], x['end'])):
            if merged and b['start'] <= merged[-1][1]:
                merged[-1][1] = max(merged[-1][1], b['end'])
            else:
                merged.append([b['start'], b['end']])
        return [model.NewIntervalVar(a, e - a, e, f'blk_{tag}_{i}') for i, (a, e) in enumerate(merged)]

    for p, blocks in pitch_blocks.items():
        if p not in pitch_iv:
            continue
        ivs = [model.NewOptionalIntervalVar(start[m['id']], duration, start[m['id']] + duration, pitch_bool[m['id']][p], f'pb_{m["id"]}_{p}') for m in free]
        model.AddNoOverlap(ivs + block_ivs(blocks, f'p{p}'))
    for t, blocks in team_blocks.items():
        ivs = [interval(m['id'], duration) for m in free if t in m['candidates']]
        if ivs:
            model.AddNoOverlap(ivs + block_ivs(blocks, f't{t}'))

    # Referee conflict of interest (H3): a crew with a member affiliated to a candidate team cannot take the match.
    for m in free:
        for cid, c in crews.items():
            if not c['members']:
                model.Add(crew_bool[m['id']][cid] == 0)
            elif any(set(snap['affiliations'].get(r, [])) & set(m['candidates']) for r in c['members']):
                model.Add(crew_bool[m['id']][cid] == 0)

    # Referee person overlap (H2): each person may do one match at a time.
    people = {r for c in crews.values() for r in c['members']}
    for r in people:
        ivs = []
        for m in free:
            sel = [crew_bool[m['id']][cid] for cid, c in crews.items() if r in c['members']]
            if sel:
                pres = model.NewBoolVar(f'rp_{r}_{m["id"]}'); aux['pres'].append((r, m['id'], pres))
                model.Add(sum(sel) == pres)
                ivs.append(model.NewOptionalIntervalVar(start[m['id']], duration, start[m['id']] + duration, pres, f'ri_{r}_{m["id"]}'))
        for fm in fixed:
            f = fm['fixed']
            if r in crews.get(f['refereeTeamId'], {'members': []})['members']:
                ivs.append(model.NewIntervalVar(f['start'], duration, f['start'] + duration, f'fx_r_{r}_{fm["id"]}'))
        if r in ref_blocks:
            ivs = ivs + block_ivs(ref_blocks[r], f'r{r}')
        if len(ivs) > 1:
            model.AddNoOverlap(ivs)

    # Team overlap + rest (H2, H6) using intervals padded by the rest time. Cup matches use every possible team (H4).
    by_team: dict[str, list[str]] = {}
    for m in free:
        for t in m['candidates']:
            by_team.setdefault(t, []).append(m['id'])
    fixed_by_team: dict[str, list[dict]] = {}
    for fm in fixed:
        for t in fm['candidates']:
            fixed_by_team.setdefault(t, []).append(fm)
    for t, mids in by_team.items():
        ivs = [interval(mid, duration + rest) for mid in mids]
        for fm in fixed_by_team.get(t, []):
            ivs.append(model.NewIntervalVar(fm['fixed']['start'], duration + rest, fm['fixed']['start'] + duration + rest, f'fx_t_{t}_{fm["id"]}'))
        if len(ivs) > 1:
            model.AddNoOverlap(ivs)

    # Dependency order (H4)
    for m in free:
        for src in m['after']:
            if src in start:
                model.Add(start[m['id']] >= start[src] + duration + rest)
            elif src in matches and matches[src].get('fixed'):
                model.Add(start[m['id']] >= matches[src]['fixed']['start'] + duration + rest)

    # P21.S1 season calendar: at most maxPerDay matches per day; with weeklyRounds every round sits in one week, rounds in order.
    if snap.get('maxPerDay'):
        cap = int(snap['maxPerDay']); fixed_day = {int(k_): v for k_, v in (snap.get('fixedPerDay') or {}).items()}
        on_day = {dd: [] for dd in allowed_days}
        for m in free:
            sel = []
            for dd in allowed_days:
                b = model.NewBoolVar(f'od_{m["id"]}_{dd}'); on_day[dd].append(b); sel.append((dd, b))
            model.AddExactlyOne(b for _, b in sel)
            model.Add(day_var[m['id']] == sum(dd * b for dd, b in sel))
            aux.setdefault('onday', []).append((m['id'], sel))
        for dd, bs in on_day.items():
            model.Add(sum(bs) <= max(0, cap - fixed_day.get(dd, 0)))
    if snap.get('weeklyRounds') and snap.get('dayWeek'):
        day_week = snap['dayWeek']; w0 = min(day_week)
        rel = [w - w0 for w in day_week]
        rounds = sorted({m['round'] for m in free}); week_of = {}
        for r in rounds:
            week_of[r] = model.NewIntVar(0, max(rel), f'wk_{r}')
        for m in free:
            model.AddElement(day_var[m['id']], rel, week_of[m['round']])
        for a_, b_ in zip(rounds, rounds[1:]):
            model.Add(week_of[b_] > week_of[a_])
        aux['weeks'] = (week_of, rel)

    # ---- soft terms ----
    terms = {}
    # S2: unpreferred hours (count of matches outside the preferred daily window)
    hour_vars = []
    for m in free:
        v = model.NewIntVar(0, 1, f'h_{m["id"]}'); model.AddElement(k_var[m['id']], cost_k, v); hour_vars.append(v); aux['hours'].append((m['id'], v))
    terms['hours'] = sum(hour_vars)

    # S1: matches of the same team that come closer than the target rest are penalised per missing 12h block. Only consecutive rounds are
    # compared (the round order is fixed by the draw), which keeps the term linear.
    target = snap.get('restTargetMinutes', 72 * 60)
    rest_pen = []
    for t, mids in by_team.items():
        ordered = sorted(mids, key=lambda x: matches[x]['round'])
        for a, b in zip(ordered, ordered[1:]):
            if matches[a]['round'] == matches[b]['round']:
                continue
            gap = model.NewIntVar(-10 ** 7, 10 ** 7, f'g_{t}_{a}_{b}')
            model.Add(gap == start[b] - start[a] - duration)
            short = model.NewIntVar(0, math.ceil((target + 2 * snap['window']['end']) / REST_BLOCK) + 1, f'sh_{t}_{a}_{b}')  # rounds may be placed out of order, so the gap can be negative
            model.Add(short * REST_BLOCK >= target - gap)
            rest_pen.append(short); aux['rest'].append((a, b, gap, short))
    terms['rest'] = sum(rest_pen) if rest_pen else 0

    # S4a: referee load imbalance relative to the rounded mean
    loads = {}
    for cid in crews:
        load = model.NewIntVar(0, len(free), f'load_{cid}'); model.Add(load == sum(crew_bool[m['id']][cid] for m in free)); loads[cid] = load; aux['loads'][cid] = load
    mean = round(len(free) / max(1, len(crews)))
    devs = []
    for cid, load in loads.items():
        d = model.NewIntVar(0, len(free), f'dev_{cid}'); model.AddAbsEquality(d, load - mean); devs.append(d); aux['devs'][cid] = (d, load)
    terms['referee'] = sum(devs)

    # S4b: changes against the previously published schedule (by match)
    changed = []
    for m in free:
        prev = m.get('previous')
        if not prev:
            continue
        same_start = model.NewBoolVar(f'ss_{m["id"]}')
        model.Add(start[m['id']] == prev['start']).OnlyEnforceIf(same_start)
        model.Add(start[m['id']] != prev['start']).OnlyEnforceIf(same_start.Not())
        keeps = [same_start]
        if prev['pitchId'] in pitch_bool[m['id']]:
            keeps.append(pitch_bool[m['id']][prev['pitchId']])
        if prev['refereeTeamId'] in crew_bool[m['id']]:
            keeps.append(crew_bool[m['id']][prev['refereeTeamId']])
        same = model.NewBoolVar(f'same_{m["id"]}')
        model.AddBoolAnd(keeps).OnlyEnforceIf(same)
        model.AddBoolOr([k.Not() for k in keeps]).OnlyEnforceIf(same.Not())
        changed.append(same.Not()); aux['same'].append((m['id'], same_start, same))
    terms['change'] = sum(changed) if changed else 0

    # S3: direction is locked by the draw, so the term is constant; we report it for transparency.
    objective = w['rest'] * terms['rest'] + w['hours'] * terms['hours'] + w['referee'] * terms['referee'] + w['change'] * terms['change']
    model.Minimize(objective)

    solver = cp_model.CpSolver()
    solver.parameters.max_time_in_seconds = float(time_limit)
    solver.parameters.random_seed = int(seed)
    solver.parameters.num_workers = 8
    solver.parameters.cp_model_probing_level = 0  # probing exhausts the time limit in presolve on 500+ match models (measured: UNKNOWN at 32 teams otherwise)
    solver.parameters.log_search_progress = bool(__import__('os').environ.get('P15_LOG'))
    # A hint from the baseline (when given) lets CP-SAT start from a known-good plan and never end worse than it.
    hints = {h['matchId']: h for h in snap.get('hint', []) if h['matchId'] in day_var}
    if hints and len(hints) == len(free):
        def slot_of(h):  # (day index, slot index) of a hinted start on the grid
            rel_ = h['start'] - first_day; dd = rel_ // 1440; o = rel_ % 1440
            return dd, (offsets.index(o) if o in offsets else 0)
        for mid, h in hints.items():
            dd, kk = slot_of(h)
            model.AddHint(day_var[mid], dd); model.AddHint(k_var[mid], kk); model.AddHint(start[mid], h['start'])
        for mid, sel in aux.get('onday', []):
            dd = slot_of(hints[mid])[0]
            for d_, b in sel:
                model.AddHint(b, 1 if d_ == dd else 0)
        if 'weeks' in aux:
            week_of, rel = aux['weeks']
            for r, wv in week_of.items():
                ds = [slot_of(h)[0] for mid, h in hints.items() if matches[mid]['round'] == r]
                if ds and 0 <= ds[0] < len(rel):
                    model.AddHint(wv, rel[ds[0]])
            for p in pitches:
                model.AddHint(pitch_bool[mid][p], 1 if p == h['pitchId'] else 0)
            for c in crews:
                model.AddHint(crew_bool[mid][c], 1 if c == h['refereeTeamId'] else 0)
        for r, mid, pres in aux['pres']:
            model.AddHint(pres, 1 if r in crews[hints[mid]['refereeTeamId']]['members'] else 0)
        for mid, v in aux['hours']:
            model.AddHint(v, cost_k[slot_of(hints[mid])[1]])
        tgt = snap.get('restTargetMinutes', 72 * 60)
        for a_, b_, gap, short in aux['rest']:
            g = hints[b_]['start'] - hints[a_]['start'] - duration
            model.AddHint(gap, g); model.AddHint(short, max(0, -((g - tgt) // REST_BLOCK)))
        load_val = {c: sum(1 for h in hints.values() if h['refereeTeamId'] == c) for c in crews}
        for c, load in aux['loads'].items():
            model.AddHint(load, load_val[c])
        for c, (d, load) in aux['devs'].items():
            model.AddHint(d, abs(load_val[c] - mean))
        for mid, same_start, same in aux['same']:
            prev = matches[mid]['previous']; h = hints[mid]
            ss = prev['start'] == h['start']; model.AddHint(same_start, 1 if ss else 0)
            model.AddHint(same, 1 if ss and prev['pitchId'] == h['pitchId'] and prev['refereeTeamId'] == h['refereeTeamId'] else 0)
    status = solver.Solve(model)
    name = {cp_model.OPTIMAL: 'OPTIMAL', cp_model.FEASIBLE: 'FEASIBLE', cp_model.INFEASIBLE: 'INFEASIBLE', cp_model.MODEL_INVALID: 'MODEL_INVALID', cp_model.UNKNOWN: 'UNKNOWN'}[status]
    runtime = int((time.monotonic() - t0) * 1000)
    if name not in ('OPTIMAL', 'FEASIBLE'):
        return {**result, 'status': name, 'objective': None, 'bestBound': None, 'runtimeMs': runtime, 'assignments': [], 'terms': {}}
    out = []
    for m in free:
        mid = m['id']
        out.append({'matchId': mid, 'start': solver.Value(start[mid]), 'end': solver.Value(start[mid]) + duration,
                    'pitchId': next(p for p in pitches if solver.Value(pitch_bool[mid][p])), 'refereeTeamId': next(c for c in crews if solver.Value(crew_bool[mid][c]))})
    tv = {k: (solver.Value(v) if not isinstance(v, int) else v) for k, v in terms.items()}
    return {**result, 'status': name, 'objective': solver.ObjectiveValue(), 'bestBound': solver.BestObjectiveBound(), 'runtimeMs': runtime, 'assignments': out,
            'terms': {k: int(v) for k, v in tv.items()}, 'homeAwayConstant': 0}


def _forbid(model, s, duration, b_start, b_end, only_if):
    """Forbid [s, s+duration) overlapping [b_start, b_end): s + duration <= b_start OR s >= b_end (enforced only when `only_if` is true)."""
    before = model.NewBoolVar('')
    c1 = model.Add(s + duration <= b_start).OnlyEnforceIf(before)
    c2 = model.Add(s >= b_end).OnlyEnforceIf(before.Not())
    if only_if is not None:
        c1.OnlyEnforceIf(only_if); c2.OnlyEnforceIf(only_if)
