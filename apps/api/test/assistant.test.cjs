// P21.01/P21.03: assistant API on real PostgreSQL + Redis. Synthetic data only.
// The "fake provider" below is a local HTTP stub of the Messages API used ONLY in this isolated test (P21.07 rule);
// it proves the adapter's limits, filtering and fallback, not the quality of a real LLM (real LLM tests are BLOCKED: no key).
const { test } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const { randomUUID } = require('node:crypto');
const { createClient } = require('redis');
const { start } = require('./fixture.cjs');

const AI_ENV = ['AI_ASSISTANT_ENABLED', 'AI_PROVIDER', 'AI_MODEL', 'ANTHROPIC_API_KEY', 'ANTHROPIC_BASE_URL', 'AI_TIMEOUT_MS', 'AI_RATE_GUEST', 'AI_RATE_USER', 'AI_MAX_TURNS'];

function localToday(tz) {
  const p = Object.fromEntries(new Intl.DateTimeFormat('en-GB', { timeZone: tz, year: 'numeric', month: '2-digit', day: '2-digit' }).formatToParts(new Date()).filter(x => x.type !== 'literal').map(x => [x.type, Number(x.value)]));
  return p;
}

/** Messages API stub: replies from a queue, records every request body. */
function stubProvider() {
  const bodies = []; const queue = []; let hang = false;
  const server = http.createServer((req, res) => {
    let raw = ''; req.on('data', c => { raw += c; });
    req.on('end', () => {
      bodies.push({ path: req.url, headers: req.headers, body: raw });
      if (hang) return; // never answers -> client timeout
      const next = queue.shift() ?? { content: [{ type: 'text', text: 'Không có dữ liệu.' }], stop_reason: 'end_turn' };
      res.setHeader('content-type', 'application/json');
      res.end(JSON.stringify({ id: 'msg_' + randomUUID().slice(0, 8), type: 'message', role: 'assistant', model: 'stub-model', stop_sequence: null, usage: { input_tokens: 120, output_tokens: 30 }, ...next }));
    });
  });
  return { server, bodies, queue, setHang: v => { hang = v; } };
}

test('P21 assistant: flag, guest/public scope, horizontal ids, other account memory, revoked role, expired session, idempotency, write refusal, LLM stub limits and fallback (real PostgreSQL/Redis)', async () => {
  const saved = Object.fromEntries(AI_ENV.map(k => [k, process.env[k]]));
  for (const k of AI_ENV) delete process.env[k];
  const f = await start(); const { db, call, ok } = f;
  const redis = createClient({ url: process.env.REDIS_URL }); await redis.connect();
  const stub = stubProvider(); await new Promise(r => stub.server.listen(0, '127.0.0.1', r));
  const ask = (who, message, extra = {}) => call(who, 'POST', 'assistant/messages', { message, clientMessageId: randomUUID(), ...extra });
  try {
    // ---- Flag OFF (default): routes do not exist, nothing is called ----
    assert.equal((await call(null, 'GET', 'assistant/status')).status, 404);
    assert.equal((await ask(null, 'BXH thế nào?')).status, 404);

    // ---- Synthetic data: one public season with an official result, a pending report and a published evening fixture; one private season ----
    const ref = await f.actor(false);
    const s = await f.season(4); await db.query('UPDATE seasons SET is_public=true WHERE id=$1', [s.id]);
    const hidden = await f.season(4); // stays private
    const play = async (m, home, away) => {
      await f.submitBoth(s, m); const H = s.byId.get(m.home).players; const A = s.byId.get(m.away).players;
      await db.query("INSERT INTO role_bindings(user_id,role,scope_type,match_id) VALUES($1,'REFEREE','MATCH',$2) ON CONFLICT DO NOTHING", [ref.user, m.id]);
      const v = async () => (await ok(call(ref, 'GET', `matches/${m.id}/live`))).liveVersion;
      const c = command => v().then(ver => ok(call(ref, 'POST', `matches/${m.id}/commands`, { command, expectedLiveVersion: ver })));
      const ev = body => ok(call(ref, 'POST', `matches/${m.id}/events`, { clientEventId: randomUUID(), ...body }), 201);
      await c('KICK_OFF');
      for (let i = 0; i < home; i++) await ev({ type: 'GOAL', seasonPlayerId: H[8], minute: 10 + i });
      for (let i = 0; i < away; i++) await ev({ type: 'GOAL', seasonPlayerId: A[9], minute: 20 + i });
      await c('END_FIRST_HALF'); await c('START_SECOND_HALF'); await c('END_REGULAR_TIME');
      return (await ok(call(ref, 'POST', `matches/${m.id}/report`, { expectedLiveVersion: await v(), notes: 'Biên bản' }), 201)).reportId;
    };
    const m1 = await f.matchOf(s); const r1 = await play(m1, 2, 1);
    const org2 = await f.actor(true);
    await ok(call(org2, 'POST', `matches/${m1.id}/confirm`, { reportId: r1, reason: 'Duyệt biên bản' }));
    const m2 = await f.matchOf(s, `AND m.id<>'${m1.id}' AND h.resolved_team_id NOT IN ('${m1.home}','${m1.away}') AND a.resolved_team_id NOT IN ('${m1.home}','${m1.away}')`); const r2 = await play(m2, 1, 0); // SUBMITTED, not confirmed
    const m3 = await f.matchOf(s, `AND m.id NOT IN ('${m1.id}','${m2.id}')`);
    const t = localToday('Asia/Ho_Chi_Minh'); const kickoff = new Date(Date.UTC(t.year, t.month - 1, t.day, 13, 0)); // 20:00 +07
    const venue = (await db.query("INSERT INTO venues(organization_id,name) VALUES($1,'Sân tổng hợp thử') RETURNING id", [f.id('org')])).rows[0].id;
    const pitch = (await db.query("INSERT INTO pitches(venue_id,name) VALUES($1,'Sân A') RETURNING id", [venue])).rows[0].id;
    const crew = (await db.query("INSERT INTO referee_teams(organization_id,name) VALUES($1,'Tổ thử') RETURNING id", [f.id('org')])).rows[0].id;
    const ver = (await db.query("INSERT INTO schedule_versions(season_id,version_no,input_hash) VALUES($1,1,'p21-test') RETURNING id", [s.id])).rows[0].id;
    await db.query("INSERT INTO schedule_assignments(schedule_version_id,season_id,match_id,starts_at,ends_at,pitch_id,referee_team_id) VALUES($1,$2,$3,$4,$5,$6,$7)", [ver, s.id, m3.id, kickoff, new Date(kickoff.getTime() + 6300e3), pitch, crew]);
    await db.query("UPDATE schedule_versions SET status='PUBLISHED',published_at=now() WHERE id=$1", [ver]); // published versions are immutable afterwards
    await db.query("UPDATE matches SET status='SCHEDULED' WHERE id=$1", [m3.id]);
    await db.query('UPDATE seasons SET published_schedule_id=$1 WHERE id=$2', [ver, s.id]);
    const name = id => s.teams.findIndex(x => x.id === id) + 1;
    const teamName = id => `Đội ${name(id)} ${f.tag}`;
    const hiddenMatch = await f.matchOf(hidden);

    // ---- Flag ON, no provider configured: BASIC mode, no external call ----
    process.env.AI_ASSISTANT_ENABLED = 'true'; process.env.AI_RATE_GUEST = '1000'; process.env.ANTHROPIC_BASE_URL = `http://127.0.0.1:${stub.server.address().port}`;
    const status = await ok(call(null, 'GET', 'assistant/status'));
    assert.equal(status.mode, 'BASIC'); assert.equal(status.readOnly, true); assert.equal(status.provider, null);

    // Guest, public season: official standings with revision + criteria + pending note, sources and internal routes only.
    const st = await ok(ask(null, 'Bảng xếp hạng hiện tại thế nào?', { context: { seasonSlug: s.slug } }));
    assert.equal(st.status, 'ANSWERED'); assert.equal(st.mode, 'BASIC');
    assert.match(st.text, /bản công bố #1/); assert.match(st.text, new RegExp(teamName(m1.home)));
    assert.match(st.text, /1 trận đã đá nhưng chưa được Ban tổ chức duyệt/);
    assert.ok(st.sources.some(x => x.kind === 'STANDINGS' && x.revision === 1 && x.official === true && x.route === `/seasons/${s.slug}/standings`));
    assert.ok([...st.sources, ...st.links].every(x => /^\/(seasons|matches|dashboard|follows|manage|teams|schedule)/.test(x.route)));

    // Top scorers from official stats only (the pending m2 goal is not counted).
    const sc = await ok(ask(null, 'Ai đang dẫn đầu danh sách ghi bàn?', { context: { seasonSlug: s.slug } }));
    assert.equal(sc.status, 'ANSWERED'); assert.match(sc.text, /2 bàn/); assert.ok(sc.sources.some(x => x.kind === 'STATS'));

    // "Why no points yet": pending report explained from the backend status, with the current revision.
    const pend = await ok(ask(null, `Vì sao ${teamName(m2.home)} vừa thắng mà chưa được cộng điểm?`, { context: { seasonSlug: s.slug } }));
    assert.equal(pend.status, 'ANSWERED'); assert.match(pend.text, /chờ Ban tổ chức duyệt/); assert.match(pend.text, /bản công bố #1/);

    // Equal points: separated by the season's next criterion with the public numbers (goal difference 0 vs -1)...
    const tb = await ok(ask(null, `Hai đội bằng điểm, vì sao ${teamName(m2.home)} xếp trên ${teamName(m1.away)}?`, { context: { seasonSlug: s.slug } }));
    assert.equal(tb.status, 'ANSWERED'); assert.match(tb.text, /hiệu số bàn thắng: 0 so với -1/, tb.text); assert.match(tb.text, /bản công bố #1/);
    // ...and when the public table cannot separate them, the assistant says so instead of picking a criterion.
    const tie = await ok(ask(null, `Vì sao ${teamName(m2.home)} xếp trên ${teamName(m2.away)}?`, { context: { seasonSlug: s.slug } }));
    assert.equal(tie.status, 'ANSWERED'); assert.match(tie.text, /đồng hạng|không nêu con số/, tie.text); assert.doesNotMatch(tie.text, /nhờ tiêu chí/);

    // Data changes between two turns: the next answer re-reads the source (revision #2), never the earlier text.
    await ok(call(org2, 'POST', `matches/${m2.id}/confirm`, { reportId: r2, reason: 'Duyệt biên bản' }));
    const st2 = await ok(ask(null, 'Bảng xếp hạng hiện tại thế nào?', { context: { seasonSlug: s.slug } }));
    assert.match(st2.text, /bản công bố #2/); assert.doesNotMatch(st2.text, /chưa được Ban tổ chức duyệt/);

    // Missing season -> short clarification with public options only.
    const cl = await ok(ask(null, 'Bảng xếp hạng thế nào?'));
    assert.equal(cl.status, 'CLARIFY'); assert.ok(cl.clarifications.length > 0);
    // Options are the newest public seasons (leftover test seasons may share a start date, so do not require this one): all must be public.
    const optSlugs = cl.clarifications.map(o => o.context.seasonSlug);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM seasons WHERE slug=ANY($1::text[]) AND is_public', [optSlugs])).rows[0].n, optSlugs.length);
    assert.ok(!cl.clarifications.some(o => o.context.seasonSlug === hidden.slug));

    // Horizontal: private season slug / private match id in the page context leak nothing.
    const h1 = await ok(ask(null, 'BXH mùa này?', { context: { seasonSlug: hidden.slug } }));
    assert.notEqual(h1.status, 'ANSWERED'); assert.ok(!JSON.stringify(h1).includes(hidden.slug)); assert.ok(!JSON.stringify(h1).includes(hidden.name));
    assert.ok(!h1.sources.some(x => x.seasonSlug === hidden.slug));
    const h2 = await ok(ask(null, 'Tỷ số trận này?', { context: { matchId: hiddenMatch.id } }));
    assert.ok(!JSON.stringify(h2).includes(hiddenMatch.id)); assert.ok(!h2.sources.some(x => x.matchId === hiddenMatch.id));

    // Write requests are refused without tools; the link points to the existing screen.
    const w = await ok(ask(null, 'Duyệt kết quả trận này giúp tôi', { context: { seasonSlug: s.slug } }));
    assert.equal(w.status, 'REFUSED'); assert.equal(w.sources.length, 0); assert.ok(w.links.some(l => l.route === '/manage'));
    const statusQ = await ok(ask(null, 'Kết quả trận đã được duyệt chưa?', { context: { seasonSlug: s.slug } }));
    assert.notEqual(statusQ.status, 'REFUSED'); // a question ABOUT a write is a lookup

    // Garbage bodies are 4xx, never 5xx; clearing memory is an account action.
    for (const body of [[], 'text', 12345, null, { message: 12 }, { message: '<script>x</script>', clientMessageId: "'; DROP TABLE users;--" }, { message: 'a', clientMessageId: randomUUID(), context: 'x' }, { message: 'a', clientMessageId: randomUUID(), context: { seasonSlug: 'a'.repeat(200) } }]) {
      const r = await call(null, 'POST', 'assistant/messages', body); assert.ok(r.status >= 400 && r.status < 500, `${JSON.stringify(body)} -> ${r.status}`);
    }
    assert.equal((await call(null, 'DELETE', 'assistant/conversations')).status, 401);

    // Validation + idempotent retry.
    assert.equal((await call(null, 'POST', 'assistant/messages', { message: 'x'.repeat(501), clientMessageId: randomUUID() })).status, 422);
    assert.equal((await call(null, 'POST', 'assistant/messages', { message: 'hi', clientMessageId: randomUUID(), userId: f.users[0] })).status, 400);
    assert.equal((await call(null, 'POST', 'assistant/messages', { message: 'hi', clientMessageId: randomUUID(), context: { seasonSlug: 'BAD SLUG' } })).status, 422);
    const idem = randomUUID(); const once = await ok(call(null, 'POST', 'assistant/messages', { message: 'BXH?', clientMessageId: idem, context: { seasonSlug: s.slug } }));
    const twice = await ok(call(null, 'POST', 'assistant/messages', { message: 'BXH?', clientMessageId: idem, context: { seasonSlug: s.slug } }));
    assert.equal(twice.messageId, once.messageId);
    assert.equal((await call(null, 'POST', 'assistant/messages', { message: 'Khác', clientMessageId: idem })).status, 409);

    // ---- Signed-in team manager: "đội tôi" resolved from own binding; schedule tonight in season time zone ----
    const mgr = await f.actor(false);
    const binding = (await db.query("INSERT INTO role_bindings(user_id,role,scope_type,team_id) VALUES($1,'TEAM_MANAGER','TEAM',$2) RETURNING id", [mgr.user, s.byId.get(m3.home).teamId])).rows[0].id;
    const tonight = await ok(ask(mgr, 'Tối nay đội tôi đá lúc mấy giờ?', { context: { seasonSlug: s.slug } }));
    assert.equal(tonight.status, 'ANSWERED', tonight.text); assert.match(tonight.text, /20:00/); assert.match(tonight.text, new RegExp(teamName(m3.home)));
    assert.ok(tonight.sources.some(x => x.kind === 'SCHEDULE' && x.versionNo === 1));
    const conversationId = tonight.conversationId;
    assert.ok(await redis.exists(`fl:assistant:conv:${mgr.user}:${(await db.query('SELECT session_id FROM auth_access_tokens a JOIN auth_sessions s ON s.id=a.session_id WHERE s.user_id=$1 LIMIT 1', [mgr.user])).rows[0].session_id}`));

    // Another account replaying that conversation id gets a fresh conversation (id is not proof of ownership).
    const other = await f.actor(false);
    const foreign = await ok(ask(other, 'Còn trận tiếp theo?', { conversationId }));
    assert.equal(foreign.turn, 1); assert.ok(!foreign.context.teamId);

    // Revoked role: the next turn re-checks permissions instead of trusting the remembered team.
    await db.query('UPDATE role_bindings SET revoked_at=now() WHERE id=$1', [binding]);
    const after = await ok(ask(mgr, 'Tối nay đội tôi đá lúc mấy giờ?', { context: { seasonSlug: s.slug }, conversationId }));
    assert.equal(after.status, 'CLARIFY'); assert.equal(after.turn, 2);

    // Expired / revoked session: 401 under the auth contract, never a silent downgrade to guest.
    const gone = await f.actor(false);
    await db.query("UPDATE auth_sessions SET revoked_at=now() WHERE user_id=$1", [gone.user]);
    assert.equal((await ask(gone, 'BXH?', { context: { seasonSlug: s.slug } })).status, 401);
    assert.equal((await call({ access: 'x'.repeat(43) }, 'POST', 'assistant/messages', { message: 'BXH?', clientMessageId: randomUUID() })).status, 401);

    // Logout drops the session's assistant memory.
    const sid = (await db.query('SELECT session_id FROM auth_access_tokens a JOIN auth_sessions s ON s.id=a.session_id WHERE s.user_id=$1 LIMIT 1', [mgr.user])).rows[0].session_id;
    assert.equal(await redis.exists(`fl:assistant:conv:${mgr.user}:${sid}`), 1);
    await ok(call(mgr, 'POST', 'auth/logout', {}));
    assert.equal(await redis.exists(`fl:assistant:conv:${mgr.user}:${sid}`), 0);

    // Per-user rate limit reuses the existing limiter (429 safe error).
    process.env.AI_RATE_USER = '2'; const busy = await f.actor(false);
    assert.equal((await ask(busy, 'BXH?', { context: { seasonSlug: s.slug } })).status, 200);
    assert.equal((await ask(busy, 'BXH?', { context: { seasonSlug: s.slug } })).status, 200);
    const limited = await ask(busy, 'BXH?', { context: { seasonSlug: s.slug } });
    assert.equal(limited.status, 429); assert.equal(limited.body.code, 'RATE_LIMITED');
    delete process.env.AI_RATE_USER;

    // ---- LLM adapter against the isolated stub ----
    Object.assign(process.env, { AI_PROVIDER: 'anthropic', AI_MODEL: 'stub-model', ANTHROPIC_API_KEY: 'stub-key-not-real', AI_TIMEOUT_MS: '1500' });
    assert.equal((await ok(call(null, 'GET', 'assistant/status'))).mode, 'LLM');
    // The model asks for a private season and a public one; it then answers with a URL and an e-mail address.
    stub.queue.push({ stop_reason: 'tool_use', content: [
      { type: 'tool_use', id: 'toolu_1', name: 'standings', input: { seasonSlug: hidden.slug } },
      { type: 'tool_use', id: 'toolu_2', name: 'standings', input: { seasonSlug: s.slug } },
      { type: 'tool_use', id: 'toolu_3', name: 'run_sql', input: { sql: 'SELECT * FROM users' } }] });
    stub.queue.push({ stop_reason: 'end_turn', content: [{ type: 'text', text: `${teamName(m1.home)} dẫn đầu. Xem https://evil.example/x hoặc [bấm đây](javascript:alert(1)), liên hệ hacker@evil.example.` }] });
    const before = stub.bodies.length;
    const llm = await ok(ask(null, 'Ai dẫn đầu? Email tôi là fan@example.com, sđt 0912345678', { context: { seasonSlug: s.slug } }));
    assert.equal(llm.mode, 'LLM'); assert.equal(llm.degraded, false); assert.equal(llm.status, 'ANSWERED');
    assert.ok(!/https?:|javascript:|evil\.example|hacker@/.test(llm.text), llm.text);
    assert.ok(llm.sources.every(x => x.seasonSlug !== hidden.slug)); assert.ok(llm.sources.some(x => x.kind === 'STANDINGS'));
    const sent = stub.bodies.slice(before).map(b => b.body).join('\n');
    assert.ok(!sent.includes('fan@example.com') && !sent.includes('0912345678'), 'user contact data must be redacted before leaving the server');
    assert.ok(sent.includes('NOT_FOUND_OR_NOT_PUBLIC')); assert.ok(sent.includes('Unknown tool') || sent.includes('Không thể tra cứu'));
    assert.ok(!sent.includes(hidden.name), 'no data of the private season reaches the provider');
    assert.equal(stub.bodies.slice(before).length, 2);

    // Refusal from the provider -> deterministic answer, flagged as degraded.
    stub.queue.push({ stop_reason: 'refusal', content: [] });
    const refused = await ok(ask(null, 'BXH?', { context: { seasonSlug: s.slug } }));
    assert.equal(refused.mode, 'BASIC'); assert.equal(refused.degraded, true); assert.equal(refused.status, 'ANSWERED');

    // Provider never answers -> bounded by AI_TIMEOUT_MS, still answers.
    stub.setHang(true);
    const t0 = Date.now(); const slow = await ok(ask(null, 'BXH?', { context: { seasonSlug: s.slug } }));
    assert.equal(slow.degraded, true); assert.equal(slow.mode, 'BASIC'); assert.ok(Date.now() - t0 < 8000, `took ${Date.now() - t0} ms`);
    stub.setHang(false);

    // Write intent never reaches the provider.
    const n = stub.bodies.length;
    assert.equal((await ok(ask(null, 'Xếp lịch lại cho mùa này đi', { context: { seasonSlug: s.slug } }))).status, 'REFUSED');
    assert.equal(stub.bodies.length, n);

    // Missing key -> BASIC again, no external call.
    delete process.env.ANTHROPIC_API_KEY;
    const nk = await ok(ask(null, 'BXH?', { context: { seasonSlug: s.slug } }));
    assert.equal(nk.mode, 'BASIC'); assert.equal(nk.degraded, false); assert.equal(stub.bodies.length, n);

    // Flag OFF again -> 404 even with a provider configured.
    process.env.AI_ASSISTANT_ENABLED = 'false';
    assert.equal((await ask(null, 'BXH?')).status, 404);
  } finally {
    for (const [k, v] of Object.entries(saved)) { if (v === undefined) delete process.env[k]; else process.env[k] = v; }
    stub.setHang(false); stub.server.closeAllConnections?.(); await new Promise(r => stub.server.close(r));
    await redis.quit(); await f.stop();
  }
});
