"""Command-line entry used by experiments: reads {snapshot, seed, timeLimitSeconds, weights} from stdin, prints the solver result as JSON."""
import json
import sys

from solver import solve

if __name__ == '__main__':
    req = json.load(sys.stdin)
    print(json.dumps(solve(req['snapshot'], seed=req.get('seed', 1), time_limit=req.get('timeLimitSeconds', 60), weights=req.get('weights'))))
