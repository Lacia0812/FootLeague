# Scheduler foundation

Python 3.10.11; exact resolved dependencies in `requirements.lock`. Install with `python -m pip install -r requirements.lock`. `requirements.in` records direct dependencies; update the lock only after compatibility tests.

Run `python worker.py` with `REDIS_URL` configured; `/health` is process liveness, `/ready` checks Redis and loads the OR-Tools native solver. Compose supplies this configuration. `python -m unittest -v` exercises real Redis (default localhost:63799), an unreachable Redis, and a tiny native solver smoke case.

This stage does not consume jobs, schedule matches, claim FR-15 acceptance, or publish schedules. Snapshot contracts, job states, independent validator and scheduling experiments belong to P15. The worker has no database credentials.
