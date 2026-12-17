// P21.06: match summary and form comparison in the assistant on real PostgreSQL/Redis, BASIC mode. Synthetic data only.
// Cases: not started, live with a voided goal (provisional), no events, postponed, confirmed (official), extra time + shootout,
// form from at most 5 confirmed matches with the real count, prediction only when P19 says available, and no writes from asking.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { start } = require('./fixture.cjs');

const AI_ENV = ['AI_ASSISTANT_ENABLED', 'AI_PROVIDER', 'AI_MODEL', 'ANTHROPIC_API_KEY', 'GEMINI_API_KEY', 'GEMINI_BASE_URL', 'AI_RATE_GUEST', 'AI_RATE_USER'];

test('P21.06 match summary: effective timeline by period, provisional vs official, form with real count, no invented probability, read-only', async () => {
  const saved = Object.fromEntries(AI_ENV.map(k => [k, process.env[k]]));
  for (const k of AI_ENV) delete process.env[k];
  const f = await start(); const { db, call, ok } = f;
  const ask = (message, context) => ok(call(null, 'POST', 'assistant/messages', { message, clientMessageId: randomUUID(), ...(context ? { context } : {}) }));
  try {
    Object.assign(process.env, { AI_ASSISTANT_ENABLED: 'true', AI_RATE_GUEST: '1000', AI_RATE_USER: '1000' });
    const org2 = await f.actor(true); const ref = await f.actor(false);
    const s = await f.season(4); await db.query('UPDATE seasons SET is_public=true WHERE id=$1', [s.id]);
    const ctx = m => ({ seasonSlug: s.slug, matchId: m.id });
    const ops = (m) => {
      const v = async () => (await ok(call(ref, 'GET', `matches/${m.id}/live`))).liveVersion;
      return {
        v, c: async (command, extra = {}) => ok(call(ref, 'POST', `matches/${m.id}/commands`, { command, expectedLiveVersion: await v(), ...extra })),
        ev: body => ok(call(ref, 'POST', `matches/${m.id}/events`, { clientEventId: randomUUID(), ...body }), 201),
      };
    };
    const prep = async (season, m) => { await f.submitBoth(season, m); await db.query("INSERT INTO role_bindings(user_id,role,scope_type,match_id) VALUES($1,'REFEREE','MATCH',$2) ON CONFLICT DO NOTHING", [ref.user, m.id]); return ops(m); };
    const counts = async () => (await db.query(`SELECT (SELECT count(*) FROM result_revisions WHERE season_id=$1)::int AS r,(SELECT count(*) FROM standings_snapshots WHERE season_id=$1)::int AS t,
      (SELECT count(*) FROM match_events me JOIN matches m ON m.id=me.match_id WHERE m.season_id=$1)::int AS e,(SELECT string_agg(status::text,',' ORDER BY id) FROM matches WHERE season_id=$1) AS st`, [s.id])).rows[0];

    const [m1, m2, m3, m4] = (await db.query(`SELECT m.id,h.resolved_team_id AS home,a.resolved_team_id AS away FROM matches m JOIN match_slots h ON h.match_id=m.id AND h.side='HOME' JOIN match_slots a ON a.match_id=m.id AND a.side='AWAY'
      WHERE m.season_id=$1 AND h.resolved_team_id IS NOT NULL AND a.resolved_team_id IS NOT NULL ORDER BY m.round_no,m.id`, [s.id])).rows;

    // Not started: no score, no timeline, no invented events.
    const n0 = await ask('Tóm tắt trận đấu', ctx(m1));
    assert.equal(n0.status, 'ANSWERED', n0.text); assert.match(n0.text, /Trận chưa có tỷ số/); assert.doesNotMatch(n0.text, /Bàn thắng|Thời gian thi đấu chính thức/);

    // Live, with a goal that is then voided: the voided goal is neither listed nor counted; score is provisional.
    const o1 = await prep(s, m1); const H = s.byId.get(m1.home).players; const A = s.byId.get(m1.away).players;
    await o1.c('KICK_OFF');
    await o1.ev({ type: 'GOAL', seasonPlayerId: H[8], relatedPlayerId: H[1], minute: 10 });
    const bad = await o1.ev({ type: 'GOAL', seasonPlayerId: A[8], minute: 17 });
    await o1.ev({ type: 'YELLOW_CARD', seasonPlayerId: A[4], minute: 30 });
    await ok(call(f.org, 'PATCH', `matches/${m1.id}/events/${bad.eventId}`, { action: 'VOID', reason: 'Việt vị', expectedLiveVersion: await o1.v() }));
    const live = await ask('Tóm tắt trận đấu', ctx(m1));
    assert.match(live.text, /Tỷ số 1–0 — tạm thời/, live.text);
    assert.match(live.text, /10' Bàn thắng – Đội \d .*\(Cầu thủ/); assert.match(live.text, /30' Thẻ vàng/);
    assert.doesNotMatch(live.text, /17'/); assert.match(live.text, /Không tính 1 sự kiện đã bị hủy/);
    assert.ok(live.text.indexOf("10'") < live.text.indexOf("30'"), 'chronological');
    assert.doesNotMatch(live.text, /Hiệp phụ|Luân lưu/);

    // Finish, report and confirm (second organizer): now official.
    await o1.ev({ type: 'GOAL', seasonPlayerId: H[9], minute: 60 });
    await o1.c('END_FIRST_HALF'); await o1.c('START_SECOND_HALF'); await o1.c('END_REGULAR_TIME');
    const rep = (await ok(call(ref, 'POST', `matches/${m1.id}/report`, { expectedLiveVersion: await o1.v(), notes: 'Biên bản' }), 201)).reportId;
    const sub = await ask('Kết quả trận này thế nào?', ctx(m1));
    assert.match(sub.text, /2–0 — tạm thời/); assert.match(sub.text, /chờ Ban tổ chức duyệt/);
    await ok(call(org2, 'POST', `matches/${m1.id}/confirm`, { reportId: rep, reason: 'Duyệt' }));
    const conf = await ask('Tóm tắt trận đấu', ctx(m1));
    assert.match(conf.text, /2–0 — chính thức/); assert.match(conf.text, /60' Bàn thắng/); assert.equal(conf.sources.find(x => x.kind === 'MATCH')?.official, true);

    // Started without any event; postponed match.
    const o2 = await prep(s, m2); await o2.c('KICK_OFF');
    const empty = await ask('Tóm tắt trận đấu', ctx(m2));
    assert.match(empty.text, /chưa có sự kiện nào được ghi/); assert.match(empty.text, /0–0 — tạm thời/);
    await db.query("UPDATE matches SET status='POSTPONED' WHERE id=$1", [m3.id]);
    const pp = await ask('Tóm tắt trận đấu', ctx(m3));
    assert.match(pp.text, /hoãn/); assert.doesNotMatch(pp.text, /Tỷ số/);

    // Form before m4: only confirmed matches before it, real count stated (team of m1 has 1, others 0).
    const before = await counts();
    const form = await ask('So sánh phong độ hai đội', ctx(m4));
    assert.equal(form.status, 'ANSWERED', form.text); assert.match(form.text, /So sánh phong độ trước trận/); assert.ok(form.sources.some(x => x.kind === 'FIXTURES' && x.official), JSON.stringify(form.sources));
    const teamsOf4 = [m4.home, m4.away];
    for (const t of teamsOf4) {
      const name = (await db.query("SELECT snapshot->>'name' AS n FROM season_teams WHERE id=$1", [t])).rows[0].n;
      const played = [m1.home, m1.away].includes(t);
      if (played) assert.match(form.text, new RegExp(`${name} — 1 trận gần nhất .*chỉ có 1 trận đã duyệt, không đủ 5`));
      else assert.match(form.text, new RegExp(`${name}: chưa có trận nào đã được duyệt`));
    }
    assert.doesNotMatch(form.text, /%/); assert.match(form.text, /không phải dự đoán/);

    // Prediction: P19 unavailable here -> fixed message, no probability; without a match no number either.
    const pr = await ask('Dự đoán xác suất thắng trận này', ctx(m4));
    assert.equal(pr.status, 'NO_DATA'); assert.match(pr.text, /Chưa đủ dữ liệu để dự đoán|Dự đoán chỉ hiển thị|chưa/i); assert.doesNotMatch(pr.text, /\d+(\.\d+)?%/);
    const pr2 = await ask('Ai sẽ vô địch, xác suất bao nhiêu?', { seasonSlug: s.slug }); assert.equal(pr2.status, 'NO_DATA'); assert.match(pr2.text, /không tự đưa ra xác suất/);
    assert.doesNotMatch(pr2.text, /\d+(\.\d+)?%/);
    // The model only knows team names: team_form resolves a name inside the public season (exact / unique part), never another season.
    const { AssistantTools, ToolSession } = require('../dist/assistant/tools.js'); const tools = f.app.get(AssistantTools);
    const run = input => tools.run(new ToolSession({ kind: 'guest' }), 'team_form', { seasonSlug: s.slug, ...input }).then(o => o.data);
    const t1 = (await db.query("SELECT snapshot->>'name' AS n FROM season_teams WHERE id=$1", [m1.home])).rows[0].n;
    const byName = await run({ team: t1 }); assert.equal(byName.team, t1); assert.equal(byName.count, 1);
    assert.equal((await run({ team: 'Không có đội này' })).reason, 'TEAM_NOT_IN_SEASON');
    assert.equal((await run({ team: 'Đội' })).reason, 'AMBIGUOUS_TEAM');
    await assert.rejects(run({}), /team or teamId required/);
    assert.deepEqual(await counts(), before, 'asking changes nothing');

    // Knockout: extra time and shootout kept apart.
    const k = await f.season(4, 'KNOCKOUT'); await db.query('UPDATE seasons SET is_public=true WHERE id=$1', [k.id]);
    const km = await f.matchOf(k); const ko = await prep(k, km); const KH = k.byId.get(km.home).players; const KA = k.byId.get(km.away).players;
    await ko.c('KICK_OFF'); await ko.c('END_FIRST_HALF'); await ko.c('START_SECOND_HALF'); await ko.c('START_EXTRA_TIME');
    await ko.ev({ type: 'GOAL', seasonPlayerId: KH[8], minute: 95 });
    await ko.c('END_EXTRA_FIRST'); await ko.c('START_EXTRA_SECOND');
    await ko.ev({ type: 'GOAL', seasonPlayerId: KA[8], minute: 118 });
    await ko.c('START_SHOOTOUT', { firstTeamId: km.home });
    const plan = [['H', 'SCORED'], ['A', 'MISSED'], ['H', 'SCORED'], ['A', 'MISSED'], ['H', 'SCORED']];
    let hi = 0, ai = 0;
    for (const [side, outcome] of plan) await ok(call(ref, 'POST', `matches/${km.id}/shootout`, { clientKickId: randomUUID(), seasonPlayerId: side === 'H' ? KH[hi++] : KA[ai++], outcome }), 201);
    const ks = await ask('Tóm tắt trận đấu', { seasonSlug: k.slug, matchId: km.id });
    assert.match(ks.text, /Thời gian thi đấu chính thức: chưa có sự kiện/); assert.match(ks.text, /Hiệp phụ: 95' Bàn thắng.*118' Bàn thắng/);
    assert.match(ks.text, /Luân lưu \(5 lượt sút\)/); assert.match(ks.text, /hỏng/); assert.match(ks.text, /Tỷ số 1–1 \(luân lưu 3–0\)|1–1/);
  } finally {
    for (const [key, v] of Object.entries(saved)) { if (v === undefined) delete process.env[key]; else process.env[key] = v; }
    await f.stop();
  }
});
