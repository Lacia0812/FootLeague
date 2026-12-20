const { test } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const { randomUUID } = require('node:crypto');
const { assistantSettings } = require('../dist/assistant/settings.js');
const { GeminiProvider } = require('../dist/assistant/llm.js');
const { AssistantService } = require('../dist/assistant/assistant.service.js');

const env = { AI_PROVIDER: 'gemini', AI_MODEL: 'gemini-2.5-flash', AI_FALLBACK_MODELS: 'gemini-3-flash', GEMINI_API_KEY: 'stub', AI_EFFORT: 'low' };
test('P21.04b fallback models are valid, distinct, ordered, capped and Gemini-only', () => {
  const config = { ...env, AI_FALLBACK_MODELS: ' ,ab,bad name,gemini-2.5-flash, one, one,' + 'a'.repeat(101) + ',foo/bar:v2,abc@123,four' };
  assert.deepEqual(assistantSettings(config).llm.fallbackModels, ['one', 'foo/bar:v2', 'abc@123']);
  assert.deepEqual(assistantSettings({ ...env, AI_FALLBACK_MODELS: '' }).llm.fallbackModels, []);
  assert.equal(assistantSettings({ ...config, AI_PROVIDER: 'anthropic', ANTHROPIC_API_KEY: 'stub' }).llm.fallbackModels, undefined);
});

test('P21.04b total and step timeout defaults and bounds', () => {
  const settings = value => assistantSettings({ ...env, AI_TIMEOUT_MS: value, AI_STEP_TIMEOUT_MS: value }).llm;
  for (const value of [undefined, '999', '60001']) {
    assert.equal(settings(value).timeoutMs, 25000);
    assert.equal(settings(value).stepTimeoutMs, 8000);
  }
  for (const value of ['1000', '60000']) assert.equal(settings(value).stepTimeoutMs, Number(value));
});

const hang = Symbol('hang');
const call = { functionCall: { name: 'rules_lookup', args: { seasonSlug: 'demo' } }, thoughtSignature: 'private-to-model' };
const answer = { text: 'Đủ 3 thẻ vàng.' };
async function stub(t, queue) {
  const requests = [];
  const server = http.createServer(async (req, res) => {
    let raw = '';
    for await (const chunk of req) raw += chunk;
    requests.push({ path: req.url, ...JSON.parse(raw) });
    const next = queue.shift();
    if (next === hang) return;
    if (typeof next === 'number') return res.writeHead(next).end();
    res.end(JSON.stringify({
      usageMetadata: { promptTokenCount: 100, candidatesTokenCount: 20, thoughtsTokenCount: 10 },
      candidates: [{ finishReason: typeof next === 'string' ? next : 'STOP', content: { parts: [next ?? answer] } }],
    }));
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  t.after(() => new Promise(resolve => { server.close(resolve); server.closeAllConnections(); }));
  return { requests, baseUrl: 'http://127.0.0.1:' + server.address().port };
}

async function serviceStub(t, queue, overrides = {}) {
  const { requests, baseUrl } = await stub(t, queue);
  const config = { ...env, AI_ASSISTANT_ENABLED: 'true', GEMINI_BASE_URL: baseUrl, AI_MAX_COST_USD: '0.05', ...overrides };
  for (const [key, value] of Object.entries(config)) {
    const previous = process.env[key];
    t.after(() => { if (previous === undefined) delete process.env[key]; else process.env[key] = previous; });
    process.env[key] = value;
  }
  const logs = [];
  t.mock.method(console, 'log', line => { if (line.includes('assistant_message')) logs.push(JSON.parse(line)); });
  const tools = {
    season: async () => ({ name: 'Demo', timezone: 'UTC' }),
    run: async () => ({ data: {}, links: [], sources: [{ kind: 'RULES', label: 'Demo' }] }),
  };
  const memory = { reply: async () => null, claim: async () => true, store: async () => {}, release: async () => {} };
  const service = new AssistantService({ limit: async () => {} }, {}, tools, memory);
  const ask = message => service.message({ header: () => undefined, ip: '127.0.0.1' },
    { message, context: { seasonSlug: 'demo' }, clientMessageId: randomUUID() });
  return { ask, logs, requests };
}

test('P21.04b a stalled Gemini step switches model and logs the answering fallback', async t => {
  const { ask, logs, requests } = await serviceStub(t, [hang, call, answer], { AI_STEP_TIMEOUT_MS: '1000', AI_TIMEOUT_MS: '4000' });
  const reply = await ask('Mấy thẻ vàng thì treo giò?');
  assert.equal(reply.mode, 'LLM');
  assert.equal(reply.degraded, false);
  assert.equal(logs[0].model, env.AI_FALLBACK_MODELS);
  assert.deepEqual(requests.map(r => r.path), [env.AI_MODEL, env.AI_FALLBACK_MODELS, env.AI_FALLBACK_MODELS]
    .map(name => '/v1beta/models/' + name + ':generateContent'));
});

for (const [total, step] of [['1000', '3000'], ['2000', '1000']]) {
  test(`P21.04b total ${total}ms and step ${step}ms leave no time for fallback`, async t => {
    const { ask, logs, requests } = await serviceStub(t, [hang], { AI_TIMEOUT_MS: total, AI_STEP_TIMEOUT_MS: step });
    const reply = await ask('Xin chào');
    assert.equal(reply.mode, 'BASIC');
    assert.equal(reply.degraded, true);
    assert.equal(logs[0].reason, 'TIMEOUT');
    assert.equal(requests.length, 1);
  });
}

test('P21.04b service logs the answering model or the final rate limit without changing the reply contract', async t => {
  const { ask, logs, requests } = await serviceStub(t, [429, call, answer, 429, 429]);
  const ok = await ask('Mấy thẻ vàng thì treo giò?');
  assert.equal(ok.status, 'ANSWERED');
  assert.equal(ok.mode, 'LLM');
  assert.equal(ok.degraded, false);
  assert.equal('model' in ok, false);
  assert.equal(logs[0].model, 'gemini-3-flash');
  const degraded = await ask('Xin chào');
  assert.equal(degraded.mode, 'BASIC');
  assert.equal(degraded.degraded, true);
  assert.equal(logs[1].reason, 'RATE_LIMITED');
  assert.deepEqual(requests.map(r => r.path), [env.AI_MODEL, env.AI_FALLBACK_MODELS, env.AI_FALLBACK_MODELS, env.AI_MODEL, env.AI_FALLBACK_MODELS]
    .map(name => '/v1beta/models/' + name + ':generateContent'));
});

test('P21.04b 503 and 500 restart contents and thinking while sharing tools and cost', async t => {
  const { requests, baseUrl } = await stub(t, [call, 503, 500, call, answer]);
  const cfg = assistantSettings({ ...env, AI_FALLBACK_MODELS: 'other,gemini-3-flash' }).llm;
  let calls = 0;
  const result = await new GeminiProvider({ ...cfg, baseUrl }).run({
    system: 'test', history: [], question: 'rules', tools: [], maxToolCalls: 1,
    execute: async () => { calls++; return { content: 'demo' }; },
  });
  assert.equal(calls, 1);
  assert.equal(result.toolCalls, 1);
  assert.equal(result.inputTokens, 300);
  assert.equal(result.outputTokens, 90);
  assert.equal(result.costUsd, 0.003);
  assert.equal(result.model, 'gemini-3-flash');
  assert.deepEqual(requests[2].contents, requests[0].contents);
  assert.deepEqual(requests[3].contents, requests[0].contents);
  assert.deepEqual(requests[0].generationConfig.thinkingConfig, { thinkingBudget: 0 });
  assert.deepEqual(requests[3].generationConfig.thinkingConfig, { thinkingLevel: 'low' });
  assert.ok(requests[4].contents.at(-1).parts[0].functionResponse.response.error);
});

test('P21.04b no fallback for other HTTP errors, refusal, truncation or exhausted budget', async t => {
  const { requests, baseUrl } = await stub(t, [403, 'SAFETY', 'MAX_TOKENS', call, 503, call]);
  const provider = new GeminiProvider({ ...assistantSettings(env).llm, baseUrl, maxCostUsd: 0.002, fallbackModels: ['second', 'third'] });
  const run = () => provider.run({ system: 'test', question: 'rules', history: [], tools: [], maxToolCalls: 3, execute: async () => ({ content: 'demo' }) });
  for (const reason of ['PROVIDER_ERROR', 'REFUSAL', 'TRUNCATED']) await assert.rejects(run, { reason });
  await assert.rejects(run, { reason: 'BUDGET', usage: { inputTokens: 200, outputTokens: 60, costUsd: 0.002, toolCalls: 1 } });
  assert.equal(requests.length, 6);
});

test('P21.04b timeout and tool loop do not start another model', async t => {
  const { requests, baseUrl } = await stub(t, [call, call]);
  const provider = new GeminiProvider({ ...assistantSettings(env).llm, baseUrl });
  const req = { system: 'test', question: 'rules', history: [], tools: [], maxToolCalls: 1, execute: async () => ({ content: 'demo' }) };
  await assert.rejects(provider.run(req), { reason: 'TOOL_LOOP' });
  assert.equal(requests.length, 2);
  const fetch = t.mock.method(globalThis, 'fetch', async () => { throw new globalThis.DOMException('Timeout', 'TimeoutError'); });
  await assert.rejects(provider.run(req), { reason: 'TIMEOUT' });
  assert.equal(fetch.mock.callCount(), 1);
  const controller = new globalThis.AbortController();
  fetch.mock.mockImplementation(async (_url, { signal }) => {
    controller.abort(new Error('caller cancelled'));
    signal.throwIfAborted();
  });
  await assert.rejects(provider.run({ ...req, signal: controller.signal }), { reason: 'TIMEOUT' });
  assert.equal(fetch.mock.callCount(), 2);
});
