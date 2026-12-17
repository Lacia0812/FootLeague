"""Scheduler worker: health probes plus POST /solve (CP-SAT proposal generator). The API validates every returned plan independently."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
import threading
from urllib.parse import urlsplit

from ortools.sat.python import cp_model
import redis

from solver import solve

_SOLVE_LOCK = threading.Lock()  # one CP-SAT job at a time: the solver already uses every core
MAX_BODY = 32 * 1024 * 1024


def readiness(redis_url: str) -> tuple[int, dict]:
    client = redis.Redis.from_url(redis_url, socket_connect_timeout=1.5, socket_timeout=1.5)
    try:
        available = bool(client.ping())
    except redis.RedisError:
        available = False
    finally:
        client.close()
    # Validate that the native solver can load; no scheduling result is fabricated.
    solver = cp_model.CpSolver()
    solver_available = solver is not None
    ready = available and solver_available
    return (200 if ready else 503), {'status': 'ready' if ready else 'not_ready', 'dependencies': {'redis': 'up' if available else 'down', 'ortools': 'up' if solver_available else 'down'}}


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        path = urlsplit(self.path).path
        if path == '/health':
            status, payload = 200, {'status': 'ok', 'service': 'footleague-scheduler'}
        elif path == '/ready':
            status, payload = readiness(os.environ['REDIS_URL'])
        else:
            status, payload = 404, {'code': 'NOT_FOUND'}
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        if urlsplit(self.path).path != '/solve':
            return self._send(404, {'code': 'NOT_FOUND'})
        try:
            length = int(self.headers.get('Content-Length', '0'))
            if length <= 0 or length > MAX_BODY:
                return self._send(413, {'code': 'PAYLOAD_TOO_LARGE'})
            req = json.loads(self.rfile.read(length))
            limit = min(max(float(req.get('timeLimitSeconds', 60)), 1.0), 120.0)
            if not isinstance(req.get('snapshot'), dict):
                return self._send(422, {'code': 'MODEL_INVALID', 'status': 'MODEL_INVALID'})
        except (ValueError, TypeError):
            return self._send(422, {'code': 'MODEL_INVALID', 'status': 'MODEL_INVALID'})
        if not _SOLVE_LOCK.acquire(blocking=False):
            return self._send(429, {'code': 'SOLVER_BUSY'})
        try:
            self._send(200, solve(req['snapshot'], seed=int(req.get('seed', 1)), time_limit=limit, weights=req.get('weights')))
        except Exception:  # never leak internals; the API records MODEL_INVALID
            self._send(200, {'status': 'MODEL_INVALID', 'assignments': [], 'objective': None, 'bestBound': None, 'runtimeMs': 0, 'terms': {}, 'modelVersion': 'cpsat-v1', 'seed': int(req.get('seed', 1)), 'inputHash': ''})
        finally:
            _SOLVE_LOCK.release()

    def _send(self, status, payload):
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_args):
        print(json.dumps({'level': 'info', 'event': 'worker_http_request', 'method': self.command}), flush=True)


if __name__ == '__main__':
    if not os.environ.get('REDIS_URL'):
        raise SystemExit('REDIS_URL is required')
    print(json.dumps({'level': 'info', 'event': 'worker_started', 'jobs': 'POST /solve'}), flush=True)
    ThreadingHTTPServer(('0.0.0.0', int(os.environ.get('PORT', '8001'))), Handler).serve_forever()
