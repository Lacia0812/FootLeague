const { test } = require('node:test');
const assert = require('node:assert/strict');
const { HttpException } = require('@nestjs/common');
const { BusinessException } = require('../dist/errors');
const { SafeExceptionFilter } = require('../dist/http');

function envelope(error) {
  let status;
  let body;
  const response = { status(value) { status = value; return this; }, json(value) { body = value; }, getHeader() { return 'request-id'; } };
  new SafeExceptionFilter().catch(error, { switchToHttp: () => ({ getResponse: () => response }) });
  return { status, body };
}

test('safe errors redact untrusted exceptions and expose only explicit domain details', () => {
  for (const error of [new Error('password SQL secret'), new HttpException({ message: 'SQL secret' }, 400)]) {
    assert.doesNotMatch(JSON.stringify(envelope(error)), /SQL|secret|password/);
  }
  const conflict = envelope(new BusinessException('VERSION_CONFLICT', { currentVersion: 3, secret: 'hidden' }));
  assert.equal(conflict.status, 409);
  assert.equal(conflict.body.currentVersion, 3);
  assert.equal(conflict.body.secret, undefined);
  assert.equal(envelope(new BusinessException('VERSION_CONFLICT')).body.currentVersion, undefined);
  assert.throws(() => new BusinessException('VERSION_CONFLICT', { currentVersion: -1 }));
  assert.throws(() => new BusinessException('OPTIMIZER_NO_SOLUTION'));
  for (const solverStatus of ['UNKNOWN', 'INFEASIBLE']) {
    assert.equal(envelope(new BusinessException('OPTIMIZER_NO_SOLUTION', { solverStatus })).body.solverStatus, solverStatus);
  }
});
