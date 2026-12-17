import os
import unittest
from ortools.sat.python import cp_model
from worker import readiness


class WorkerFoundationTests(unittest.TestCase):
    def test_native_solver_runtime(self):
        model = cp_model.CpModel()
        variable = model.new_int_var(0, 3, 'runtime_smoke')
        model.add(variable == 2)
        solver = cp_model.CpSolver()
        self.assertEqual(solver.solve(model), cp_model.OPTIMAL)
        self.assertEqual(solver.value(variable), 2)

    def test_real_redis_ready(self):
        status, body = readiness(os.environ.get('REDIS_URL', 'redis://127.0.0.1:63799'))
        self.assertEqual(status, 200)
        self.assertEqual(body['dependencies']['redis'], 'up')

    def test_unreachable_redis_not_ready(self):
        status, body = readiness('redis://127.0.0.1:1')
        self.assertEqual(status, 503)
        self.assertEqual(body['dependencies']['redis'], 'down')


if __name__ == '__main__':
    unittest.main()
