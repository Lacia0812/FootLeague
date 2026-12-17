const { test } = require('node:test');
const assert = require('node:assert/strict');
const { generateKeyPairSync, verify } = require('node:crypto');
const { Buffer } = require('node:buffer');
const { URLSearchParams } = require('node:url');
const { fcmTransport } = require('../dist/notifications/fcm.transport');

test('FCM signs scoped JWT, coalesces OAuth, handles unregistered tokens and never leaks responses', async () => {
  const { privateKey, publicKey } = generateKeyPairSync('rsa', { modulusLength: 2048 });
  let oauth = 0; let status = 200;
  const http = async (url, options) => {
    assert.equal(options.redirect, 'error');
    if (url === 'https://oauth2.googleapis.com/token') {
      oauth++;
      const jwt = new URLSearchParams(options.body).get('assertion').split('.');
      assert.ok(verify('RSA-SHA256', Buffer.from(jwt.slice(0, 2).join('.')), publicKey, Buffer.from(jwt[2], 'base64url')));
      const claims = JSON.parse(Buffer.from(jwt[1], 'base64url'));
      assert.equal(claims.scope, 'https://www.googleapis.com/auth/firebase.messaging');
      assert.equal(claims.aud, url);
      return { ok: true, json: async () => ({ access_token: 'secret', expires_in: 3600 }) };
    }
    assert.equal(url, 'https://fcm.googleapis.com/v1/projects/demo-test/messages:send');
    return { status, ok: status === 200, json: async () => status === 200 ? { name: 'messages/1' } : { error: { message: 'private response', details: [{ '@type': 'type.googleapis.com/google.firebase.fcm.v1.FcmError', errorCode: 'UNREGISTERED' }] } } };
  };
  const send = fcmTransport(JSON.stringify({ type: 'service_account', client_email: 'synthetic@example.invalid', private_key: privateKey.export({ type: 'pkcs8', format: 'pem' }), token_uri: 'https://evil.invalid' }), http);
  const request = { projectId: 'demo-test', body: { message: { token: 'device' } } };
  assert.deepEqual(await Promise.all([send(request), send(request)]), [{ ok: true }, { ok: true }]);
  assert.equal(oauth, 1);
  status = 404;
  const result = await send(request); assert.equal(result.invalidToken, true); assert.doesNotMatch(JSON.stringify(result), /private|secret/);
  assert.deepEqual(await fcmTransport('{}', http)(request), { ok: false, reason: 'FCM_TRANSPORT_FAILED' });
});
