// P21.05: role-scoped "my work" in the assistant on real PostgreSQL/Redis, BASIC mode (no provider configured). Synthetic data only.
// Covers: guest, organizer scope (season-scoped organizer sees only its season), team manager (registration reason, lineup deadline
// and server eligibility), referee (assignment + answer), several roles in one account kept apart, revoked role, write refusal.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { start } = require('./fixture.cjs');

const AI_ENV = ['AI_ASSISTANT_ENABLED', 'AI_PROVIDER', 'AI_MODEL', 'ANTHROPIC_API_KEY', 'GEMINI_API_KEY', 'GEMINI_BASE_URL', 'AI_RATE_GUEST', 'AI_RATE_USER'];

test('P21.05 role assistant: scoped work per role, reasons, lineup deadline/eligibility, referee tasks, no mixing, revocation', async () => {
  const saved = Object.fromEntries(AI_ENV.map(k => [k, process.env[k]]));
  for (const k of AI_ENV) delete process.env[k];
  const f = await start(); const { db, call, ok } = f;
  const ask = (who, message) => ok(call(who, 'POST', 'assistant/messages', { message, clientMessageId: randomUUID() }));
  const bind = (user, role, scope, col, id) => db.query(`INSERT INTO role_bindings(user_id,role,scope_type,${col}) VALUES($1,$2,$3,$4) RETURNING id`, [user, role, scope, id]).then(r => r.rows[0].id);
  try {
    Object.assign(process.env, { AI_ASSISTANT_ENABLED: 'true', AI_RATE_GUEST: '1000', AI_RATE_USER: '1000' });
    const S = await f.season(4); const X = await f.season(4);
    await db.query('UPDATE seasons SET is_public=true WHERE id=ANY($1::uuid[])', [[S.id, X.id]]);
    // Registrations: S has one waiting for review and one sent back to team 1 with a reason; X has one waiting for review.
    const extraTeam = async name => (await db.query('INSERT INTO teams(name,search_name) VALUES($1,$1) RETURNING id', [`${name} ${f.tag}`])).rows[0].id;
    const t5 = await extraTeam('Đội chờ duyệt'); const t6 = await extraTeam('Đội X chờ duyệt');
    await db.query("INSERT INTO registrations(season_id,team_id,submitted_by,status) VALUES($1,$2,$3,'SUBMITTED'),($4,$5,$3,'SUBMITTED')", [S.id, t5, f.org.user, X.id, t6]);
    await db.query("INSERT INTO registrations(season_id,team_id,submitted_by,status,reason) VALUES($1,$2,$3,'NEEDS_UPDATE','Thiếu ảnh thẻ cầu thủ số 7')", [S.id, S.teams[0].teamId, f.org.user]);
    await db.query("INSERT INTO registrations(season_id,team_id,submitted_by,status,reason) VALUES($1,$2,$3,'NEEDS_UPDATE','Lý do riêng của đội 2')", [S.id, S.teams[1].teamId, f.org.user]);

    // Published schedule for one upcoming match of team 1 (kick-off in 3 days), crew = synthetic referee team.
    const m = await f.matchOf(S, `AND (h.resolved_team_id='${S.teams[0].id}' OR a.resolved_team_id='${S.teams[0].id}')`);
    const venue = (await db.query("INSERT INTO venues(organization_id,name) VALUES($1,'Sân P21.05') RETURNING id", [f.id('org')])).rows[0].id;
    const pitch = (await db.query("INSERT INTO pitches(venue_id,name) VALUES($1,'Sân 1') RETURNING id", [venue])).rows[0].id;
    const crew = (await db.query("INSERT INTO referee_teams(organization_id,name) VALUES($1,'Tổ P21.05') RETURNING id", [f.id('org')])).rows[0].id;
    const ver = (await db.query("INSERT INTO schedule_versions(season_id,version_no,input_hash) VALUES($1,1,'p21-05') RETURNING id", [S.id])).rows[0].id;
    const kickoff = new Date(Date.now() + 3 * 86400e3);
    await db.query('INSERT INTO schedule_assignments(schedule_version_id,season_id,match_id,starts_at,ends_at,pitch_id,referee_team_id) VALUES($1,$2,$3,$4,$5,$6,$7)', [ver, S.id, m.id, kickoff, new Date(kickoff.getTime() + 6300e3), pitch, crew]);
    await db.query("UPDATE schedule_versions SET status='PUBLISHED',published_at=now() WHERE id=$1", [ver]);
    await db.query("UPDATE matches SET status='SCHEDULED' WHERE id=$1", [m.id]);
    await db.query('UPDATE seasons SET published_schedule_id=$1 WHERE id=$2', [ver, S.id]);

    // Guest: no personal work.
    const g = await ask(null, 'Tôi cần xử lý những việc gì?');
    assert.equal(g.status, 'NO_DATA'); assert.match(g.text, /đăng nhập/);

    // Organizer scoped to season X only: sees X, never S.
    const ox = await f.actor(false); await bind(ox.user, 'ORGANIZER', 'SEASON', 'season_id', X.id);
    const wx = await ask(ox, 'Có hồ sơ nào đang chờ duyệt không?');
    assert.equal(wx.status, 'ANSWERED', wx.text); assert.match(wx.text, new RegExp(`${X.name}: 1 hồ sơ chờ duyệt`)); assert.doesNotMatch(wx.text, new RegExp(S.name));
    assert.ok(wx.links.some(l => l.route === `/manage/${X.id}/registrations`)); assert.ok(!wx.links.some(l => l.route.includes(S.id)));
    assert.doesNotMatch(wx.text, /Thiếu ảnh thẻ/);
    // Organization organizer sees S: review count, team waiting, unscheduled matches of the published schedule.
    const ws = await ask(f.org, 'Việc cần xử lý của tôi là gì?');
    assert.match(ws.text, new RegExp(`${S.name}: 1 hồ sơ chờ duyệt, 2 hồ sơ đang chờ đội bổ sung`)); assert.match(ws.text, /trận chưa có giờ\/sân\/tổ trọng tài/);

    // Team manager of team 1 only: its own reason, never team 2's; lineup deadline from the server (kick-off - 60 min), not submitted yet.
    const mgr = await f.actor(false); const mgrBinding = await bind(mgr.user, 'TEAM_MANAGER', 'TEAM', 'team_id', S.teams[0].teamId);
    const wm = await ask(mgr, 'Hồ sơ đội tôi bị trả về vì sao?');
    assert.equal(wm.status, 'ANSWERED', wm.text); assert.match(wm.text, /BTC yêu cầu bổ sung \(lý do: Thiếu ảnh thẻ cầu thủ số 7\)/);
    assert.doesNotMatch(wm.text, /Lý do riêng của đội 2/); assert.doesNotMatch(wm.text, /hồ sơ chờ duyệt/);
    assert.match(wm.text, /chưa nộp đội hình, hạn/); assert.ok(wm.links.some(l => l.route === `/lineups/${m.id}/${S.teams[0].id}`), JSON.stringify(wm.links));
    // Referee bound to the match: upcoming assignment not answered yet.
    const ref = await f.actor(false); await bind(ref.user, 'REFEREE', 'MATCH', 'match_id', m.id);
    const wr = await ask(ref, 'Trận tiếp theo của tôi được phân công là trận nào?');
    assert.equal(wr.status, 'ANSWERED', wr.text); assert.match(wr.text, /Trọng tài: 1 trận sắp tới/); assert.match(wr.text, /Chưa xác nhận/);
    assert.doesNotMatch(wr.text, /Quản lý đội|Ban tổ chức/);

    // One account, two roles: sections stay separate and each keeps its own scope.
    await bind(mgr.user, 'ORGANIZER', 'SEASON', 'season_id', X.id);
    const both = await ask(mgr, 'Tôi cần làm gì?');
    assert.match(both.text, /Ban tổ chức \(1 mùa được giao\):/); assert.match(both.text, /Quản lý đội:/);
    assert.match(both.text, new RegExp(`${X.name}: 1 hồ sơ chờ duyệt`)); assert.doesNotMatch(both.text, new RegExp(`${S.name}: 1 hồ sơ chờ duyệt`));

    // Revoked role disappears on the next question.
    await db.query('UPDATE role_bindings SET revoked_at=now() WHERE id=$1', [mgrBinding]);
    const after = await ask(mgr, 'Tôi cần làm gì?');
    assert.doesNotMatch(after.text, /Quản lý đội:|Thiếu ảnh thẻ/); assert.match(after.text, /Ban tổ chức/);

    // Asking the assistant to act is still refused.
    const w = await ask(f.org, 'Duyệt hồ sơ giúp tôi');
    assert.equal(w.status, 'REFUSED');
  } finally {
    for (const [k, v] of Object.entries(saved)) { if (v === undefined) delete process.env[k]; else process.env[k] = v; }
    await f.stop();
  }
});

test('P21.05 next match is ordered by instant, not by Date text (weekday names)', () => {
  const { byKickoff } = require('../dist/assistant/tools.js');
  const rows = [{ id: 'sat', startsAt: new Date('2027-02-06T08:00:00Z') }, { id: 'none', startsAt: null }, { id: 'wed', startsAt: new Date('2027-02-03T08:00:00Z') }, { id: 'iso', startsAt: '2027-02-04T08:00:00Z' }];
  assert.deepEqual(rows.sort(byKickoff).map(r => r.id), ['wed', 'iso', 'sat', 'none']);
});
