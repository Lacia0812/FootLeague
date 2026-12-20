// P21.04b: Gemini adapter on real PostgreSQL/Redis against a LOCAL HTTP stub of generateContent (isolated test, P21.07 rule):
// proves request shape, key header, tool loop through the permission-checked service, privacy filtering and BASIC fallback.
// It does not prove answer quality; the real-provider run is recorded separately (evidence/P21).
const { test } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const { randomUUID } = require('node:crypto');
const { start } = require('./fixture.cjs');

const AI_ENV = ['AI_ASSISTANT_ENABLED', 'AI_PROVIDER', 'AI_MODEL', 'AI_FALLBACK_MODELS', 'ANTHROPIC_API_KEY', 'GEMINI_API_KEY', 'GEMINI_BASE_URL', 'AI_TIMEOUT_MS', 'AI_RATE_GUEST', 'AI_EFFORT'];

function stub() {
  const bodies = []; const queue = []; let mode = 'ok';
  const server = http.createServer((req, res) => {
    let raw = ''; req.on('data', c => { raw += c; });
    req.on('end', () => {
      bodies.push({ path: req.url, key: req.headers['x-goog-api-key'], body: JSON.parse(raw || '{}') });
      if (mode === 'hang') return;
      if (mode === 'error') { res.statusCode = 500; return res.end('{"error":{"message":"boom"}}'); }
      res.setHeader('content-type', 'application/json');
      res.end(JSON.stringify({ usageMetadata: { promptTokenCount: 200, candidatesTokenCount: 40, thoughtsTokenCount: 10 }, ...(queue.shift() ?? { candidates: [{ finishReason: 'STOP', content: { role: 'model', parts: [{ text: 'Không có dữ liệu.' }] } }] }) }));
    });
  });
  return { server, bodies, queue, setMode: m => { mode = m; } };
}
const reply = parts => ({ candidates: [{ finishReason: 'STOP', content: { role: 'model', parts } }] });

test('P21.04b Gemini adapter: tool loop via service, key header, schema conversion, privacy, refusal and fallback', async () => {
  const saved = Object.fromEntries(AI_ENV.map(k => [k, process.env[k]]));
  for (const k of AI_ENV) delete process.env[k];
  const f = await start(); const { db, call, ok } = f;
  const s = stub(); await new Promise(r => s.server.listen(0, '127.0.0.1', r));
  const ask = (message, context) => call(null, 'POST', 'assistant/messages', { message, clientMessageId: randomUUID(), ...(context ? { context } : {}) });
  try {
    const season = await f.season(4); await db.query('UPDATE seasons SET is_public=true WHERE id=$1', [season.id]);
    const hidden = await f.season(4);
    Object.assign(process.env, { AI_ASSISTANT_ENABLED: 'true', AI_RATE_GUEST: '1000', AI_PROVIDER: 'gemini', AI_MODEL: 'gemini-2.5-flash', AI_EFFORT: 'low', GEMINI_API_KEY: 'test-gemini-key', GEMINI_BASE_URL: `http://127.0.0.1:${s.server.address().port}`, AI_TIMEOUT_MS: '3000' });
    const status = await ok(call(null, 'GET', 'assistant/status'));
    assert.equal(status.mode, 'LLM'); assert.equal(status.provider, 'gemini');

    // Model asks for rules_lookup, then answers; the service runs the tool (public season only) and sources come from the tool.
    s.queue.push(reply([{ functionCall: { name: 'rules_lookup', args: { seasonSlug: season.slug, topic: 'discipline' } }, thoughtSignature: 'sig-1' }]));
    s.queue.push(reply([{ text: 'Đủ 3 thẻ vàng thì bị treo giò trận kế tiếp (điều lệ phiên bản 1).' }]));
    const n0 = s.bodies.length;
    const r = await ok(ask('Mấy thẻ vàng thì treo giò? Email tôi là a.b@example.com, sđt 0912345678', { seasonSlug: season.slug }));
    assert.equal(r.mode, 'LLM'); assert.equal(r.status, 'ANSWERED'); assert.match(r.text, /3 thẻ vàng/);
    assert.ok(r.sources.some(x => x.kind === 'RULES' && x.versionNo === 1), JSON.stringify(r.sources));
    const [first, second] = s.bodies.slice(n0);
    assert.equal(first.key, 'test-gemini-key'); assert.match(first.path, /\/v1beta\/models\/gemini-2\.5-flash:generateContent$/);
    assert.equal(first.body.generationConfig.thinkingConfig.thinkingBudget, 0);
    const decl = first.body.tools[0].functionDeclarations; assert.ok(decl.some(d => d.name === 'rules_lookup'));
    assert.ok(!JSON.stringify(decl).includes('additionalProperties'));
    const sent = JSON.stringify(first.body.contents);
    assert.ok(!/a\.b@example\.com|0912345678/.test(sent), sent);
    // Second round returns the model turn unchanged (thought signature) and a functionResponse with the scrubbed tool payload.
    assert.equal(second.body.contents.at(-2).parts[0].thoughtSignature, 'sig-1');
    const fr = second.body.contents.at(-1).parts[0].functionResponse; assert.equal(fr.name, 'rules_lookup'); assert.match(fr.response.content, /Tích lũy thẻ vàng/);

    // A tool call for a private season returns no data from it.
    s.queue.push(reply([{ functionCall: { name: 'rules_lookup', args: { seasonSlug: hidden.slug } } }]));
    s.queue.push(reply([{ text: 'Không tìm thấy mùa giải đó.' }]));
    const n1 = s.bodies.length;
    await ok(ask('Điều lệ mùa kia?', { seasonSlug: season.slug }));
    assert.match(s.bodies[n1 + 1].body.contents.at(-1).parts[0].functionResponse.response.content, /NOT_FOUND_OR_NOT_PUBLIC/);
    // Invalid tool arguments from the model are rejected by the service, never executed.
    s.queue.push(reply([{ functionCall: { name: 'run_sql', args: { q: 'select 1' } } }]));
    s.queue.push(reply([{ text: 'Xin lỗi.' }]));
    const n2 = s.bodies.length;
    await ok(ask('BXH?', { seasonSlug: season.slug }));
    assert.ok(s.bodies[n2 + 1].body.contents.at(-1).parts[0].functionResponse.response.error);

    // P21.04c: season-dependent question without any season -> clarification from the server, no provider call.
    const n4 = s.bodies.length;
    const cl = await ok(ask('Bảng xếp hạng thế nào?'));
    assert.equal(cl.status, 'CLARIFY'); assert.equal(cl.mode, 'BASIC'); assert.equal(cl.degraded, false); assert.equal(s.bodies.length, n4);
    assert.ok(cl.clarifications.length > 0 && cl.clarifications.every(c => /^[a-z0-9-]+$/.test(c.context.seasonSlug)), JSON.stringify(cl.clarifications)); // choices = public seasons (order depends on other data)
    // ...but a general question still goes to the model.
    s.queue.push(reply([{ text: 'Có một số giải đang công khai.' }]));
    const gen = await ok(ask('Có những giải nào?'));
    assert.equal(gen.mode, 'LLM'); assert.equal(s.bodies.length, n4 + 1);

    // Safety block -> BASIC answer, flagged degraded.
    s.queue.push({ candidates: [{ finishReason: 'SAFETY', content: { role: 'model', parts: [] } }] });
    const blocked = await ok(ask('Bảng xếp hạng thế nào?', { seasonSlug: season.slug }));
    assert.equal(blocked.mode, 'BASIC'); assert.equal(blocked.degraded, true);
    // Provider error and timeout -> BASIC, within bounds.
    s.setMode('error');
    const err = await ok(ask('Bảng xếp hạng thế nào?', { seasonSlug: season.slug }));
    assert.equal(err.mode, 'BASIC'); assert.equal(err.degraded, true);
    s.setMode('hang'); const t0 = Date.now();
    const slow = await ok(ask('Bảng xếp hạng thế nào?', { seasonSlug: season.slug }));
    assert.equal(slow.mode, 'BASIC'); assert.ok(Date.now() - t0 < 8000, `took ${Date.now() - t0} ms`);
    s.setMode('ok');
    // Missing key -> BASIC with no external call.
    delete process.env.GEMINI_API_KEY; const n3 = s.bodies.length;
    const nk = await ok(ask('Bảng xếp hạng thế nào?', { seasonSlug: season.slug }));
    assert.equal(nk.mode, 'BASIC'); assert.equal(s.bodies.length, n3);
  } finally {
    for (const [k, v] of Object.entries(saved)) { if (v === undefined) delete process.env[k]; else process.env[k] = v; }
    s.server.closeAllConnections?.(); await new Promise(r => s.server.close(r));
    await f.stop();
  }
});
