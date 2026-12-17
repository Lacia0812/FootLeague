// P18a-2: FR-32 content (draft/publish, safety), FR-40 video links, FR-31 push opt-in, TC-32. Real PostgreSQL; the push provider is a spy (no external calls).
const { setTimeout } = require('node:timers');
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { mkdtempSync, rmSync, writeFileSync } = require('node:fs');
const { tmpdir } = require('node:os');
const { join } = require('node:path');
const { start } = require('./fixture.cjs');
const { RealtimeService } = require('../dist/realtime/realtime.service');
const { PushDispatcher } = require('../dist/notifications/push.dispatcher');
const { FcmPushProvider, LogPushProvider, providerFromEnv } = require('../dist/notifications/push.provider');
const { parseVideoSources, checkVideoUrl, stripMarkup } = require('../dist/content/safe');

let f; let s; let slug; let spy; let dispatcher;
const sleep = ms => new Promise(r => setTimeout(r, ms));
async function until(cond, ms = 8000) { const t0 = Date.now(); for (;;) { const v = await cond(); if (v) return v; if (Date.now() - t0 > ms) throw new Error('timeout'); await sleep(100); } }
const pub = async path => { const r = await fetch(f.base + '/api/v1/' + path); return { status: r.status, body: await r.json(), headers: r.headers }; };

before(async () => {
  f = await start(); s = await f.season(4);
  slug = (await f.db.query('SELECT slug FROM seasons WHERE id=$1', [s.id])).rows[0].slug;
  dispatcher = f.app.get(PushDispatcher);
  spy = { name: 'spy', enabled: true, sent: [], mode: 'ok', async send(m) { this.sent.push(m); if (this.mode === 'throw') throw new Error('boom'); return this.mode === 'invalid' ? { ok: false, invalidToken: true, reason: 'UNREGISTERED' } : { ok: true }; } };
  dispatcher.useProvider(spy);
});
after(async () => { await f.stop(); });

const tick = () => f.app.get(RealtimeService).tick();
async function notificationsOf(a) { return (await f.ok(f.call(a, 'GET', 'me/notifications'))).notifications; }

test('FR-32 content: draft/publish lifecycle, safe text, URL validation, RBAC, audit and no draft leak on any public path', async () => {
  const { call, ok, db, org } = f; const stranger = await f.actor(false);
  const base = `seasons/${s.id}/content`;
  const draft = await ok(call(org, 'POST', base, { kind: 'NEWS', title: '<img src=x onerror=alert(1)>Khai mạc giải', body: '<script>alert(document.cookie)</script>Lễ khai mạc diễn ra lúc 8h.\n<b onmouseover=x>đậm</b> <!-- ẩn -->' }), 201);
  assert.equal(draft.status, 'DRAFT'); assert.equal(draft.version, 1);
  assert.ok(!/[<>]/.test(draft.title + draft.body), 'markup must be stripped on write'); assert.match(draft.body, /Lễ khai mạc diễn ra lúc 8h\./); assert.equal(draft.title, 'Khai mạc giải');
  const row = (await db.query('SELECT title,body FROM content_items WHERE id=$1', [draft.id])).rows[0]; assert.ok(!/[<>]/.test(row.title + row.body), 'stored value is inert too');
  assert.equal((await call(org, 'POST', base, { kind: 'NEWS', title: '<p></p>', body: 'x' })).status, 422, 'a title that is only markup is empty');

  // RBAC: anonymous 401, stranger 403 on list and every write
  assert.equal((await call(null, 'POST', base, { kind: 'NEWS', title: 'Abc', body: 'x' })).status, 401);
  for (const [m, p, b] of [['GET', base], ['POST', base, { kind: 'NEWS', title: 'Hack', body: 'x' }], ['PATCH', `${base}/${draft.id}`, { expectedVersion: 1, title: 'Hacked' }], ['POST', `${base}/${draft.id}/transition`, { expectedVersion: 1, action: 'PUBLISH' }]]) assert.equal((await call(stranger, m, p, b)).status, 403, `${m} ${p}`);
  assert.equal((await call(org, 'POST', base, { kind: 'WHAT', title: 'Abc', body: 'x' })).status, 422);
  assert.equal((await call(org, 'POST', base, { kind: 'NEWS', title: 'Abc', body: 'x', status: 'PUBLISHED' })).status, 400, 'status cannot be forced on create');
  assert.equal((await call(org, 'POST', base, { kind: 'NEWS', title: 'Abc', body: 'x', linkUrl: 'https://a.example.org' })).status, 422, 'links are only for sponsors');
  const mine = await ok(call(org, 'GET', base)); assert.ok(mine.items.some(i => i.id === draft.id && i.status === 'DRAFT'), 'organizer sees drafts');

  // sponsors / prizes / charter
  for (const bad of ['javascript:alert(1)', 'data:text/html,<script>1</script>', 'file:///etc/passwd', 'http://127.0.0.1/x', 'https://localhost/x', 'https://[::1]/x', 'https://u:p@sponsor.vn/x', 'https://sponsor.vn:8443/x', 'ftp://sponsor.vn/x', 'https://sponsor/x', 'https://sponsor.vn/a b', 'https://' + 'a'.repeat(600) + '.vn', 'https://tai-tro.vn/' + 'ệ'.repeat(120)])
    assert.equal((await call(org, 'POST', base, { kind: 'SPONSOR', title: 'Nhà tài trợ', linkUrl: bad })).status, 422, bad);
  const sponsor = await ok(call(org, 'POST', base, { kind: 'SPONSOR', title: 'Công ty Tài Trợ', body: 'Nhà tài trợ vàng', linkUrl: 'https://tai-tro.vn/gioi-thieu#x', logoUrl: 'https://cdn.tai-tro.vn/logo.png' }), 201);
  assert.equal(sponsor.linkUrl, 'https://tai-tro.vn/gioi-thieu', 'fragment dropped');
  // raw length <= 500 but percent-encoded form > 500 must be 422 (never a DB CHECK violation -> 500), on create (logoUrl) and update
  const longVi = 'https://tai-tro.vn/' + 'ệ'.repeat(120);
  assert.equal((await call(org, 'POST', base, { kind: 'SPONSOR', title: 'Logo dài', logoUrl: longVi })).status, 422, 'logoUrl normalised length');
  assert.equal((await call(org, 'PATCH', `${base}/${sponsor.id}`, { expectedVersion: sponsor.version, linkUrl: longVi })).status, 422, 'update normalised length');
  const prize = await ok(call(org, 'POST', base, { kind: 'PRIZE', title: 'Giải nhất', body: 'Cúp và 10.000.000 đồng', position: 1 }), 201);
  assert.equal((await call(org, 'POST', base, { kind: 'PRIZE', title: 'Bad', position: -1 })).status, 422);
  const charter = await ok(call(org, 'POST', base, { kind: 'CHARTER', title: 'Điều lệ giải', body: 'Điều 1. Phạm vi.\nĐiều 2. Đối tượng.' }), 201);
  assert.equal((await call(org, 'POST', base, { kind: 'CHARTER', title: 'Điều lệ 2', body: 'x' })).status, 409, 'one charter per season');

  // nothing is public: private season -> 404 on every public path; public season with only drafts -> empty / 404
  for (const p of [`public/seasons/${slug}/content`, `public/seasons/${slug}/news`, `public/seasons/${slug}/content/${draft.id}`]) assert.equal((await pub(p)).status, 404, 'private season ' + p);
  await db.query('UPDATE seasons SET is_public=true WHERE id=$1', [s.id]);
  const all = (await pub(`public/seasons/${slug}/content`)).body;
  assert.deepEqual([all.news, all.sponsors, all.prizes, all.charter], [[], [], [], null]); assert.equal(all.newsTotal, 0);
  assert.equal((await pub(`public/seasons/${slug}/news`)).body.total, 0);
  for (const id of [draft.id, sponsor.id, prize.id, charter.id]) assert.equal((await pub(`public/seasons/${slug}/content/${id}`)).status, 404, 'draft by id');
  for (const q of ['Khai', 'tai tro', 'Dieu le']) for (const type of ['team', 'player']) { const r = await pub(`public/seasons/${slug}/search?q=${encodeURIComponent(q)}&type=${type}`); assert.ok(!/Khai mạc|Tài Trợ|Điều lệ/.test(JSON.stringify(r.body)), 'search never shows drafts'); }
  assert.ok(!JSON.stringify((await pub(`public/seasons/${slug}`)).body).includes('Công ty Tài Trợ'));
  assert.equal((await db.query("SELECT count(*)::int AS n FROM outbox_events WHERE aggregate_type='CONTENT' AND aggregate_id=ANY($1::uuid[])", [[draft.id, sponsor.id, prize.id, charter.id]])).rows[0].n, 0, 'drafts never reach the outbox');

  // optimistic locking, edit, publish, idempotent re-publish
  assert.equal((await call(org, 'PATCH', `${base}/${draft.id}`, { expectedVersion: 7, title: 'Stale' })).status, 409);
  assert.equal((await call(org, 'PATCH', `${base}/${draft.id}`, { title: 'No version' })).status, 422);
  const edited = await ok(call(org, 'PATCH', `${base}/${draft.id}`, { expectedVersion: 1, title: 'Khai mạc giải bóng đá', body: 'Lễ khai mạc lúc 8h tại sân chính.' })); assert.equal(edited.version, 2);
  const published = await ok(call(org, 'POST', `${base}/${draft.id}/transition`, { expectedVersion: 2, action: 'PUBLISH' })); assert.equal(published.status, 'PUBLISHED'); assert.equal(published.version, 3);
  assert.equal((await ok(call(org, 'POST', `${base}/${draft.id}/transition`, { expectedVersion: 3, action: 'PUBLISH' }))).version, 3, 'repeat is a no-op');
  assert.equal((await call(org, 'POST', `${base}/${draft.id}/transition`, { expectedVersion: 2, action: 'PUBLISH' })).status, 409);
  for (const it of [sponsor, prize, charter]) await ok(call(org, 'POST', `${base}/${it.id}/transition`, { expectedVersion: 1, action: 'PUBLISH' }));
  const pc = await pub(`public/seasons/${slug}/content`); assert.equal(pc.status, 200); assert.match(pc.headers.get('cache-control'), /max-age/);
  assert.equal(pc.body.news.length, 1); assert.equal(pc.body.news[0].excerpt, 'Lễ khai mạc lúc 8h tại sân chính.'); assert.equal(pc.body.news[0].body, undefined, 'list carries an excerpt only');
  assert.equal(pc.body.sponsors[0].linkUrl, 'https://tai-tro.vn/gioi-thieu'); assert.equal(pc.body.prizes[0].title, 'Giải nhất'); assert.match(pc.body.charter.body, /Điều 2/);
  assert.equal((await pub(`public/seasons/${slug}/content/${draft.id}`)).body.body, 'Lễ khai mạc lúc 8h tại sân chính.');
  assert.ok(!JSON.stringify(pc.body).includes(f.org.user), 'no author id leaks');
  // unpublish hides it again everywhere, archive hides it from the organizer default list and the public
  await ok(call(org, 'POST', `${base}/${draft.id}/transition`, { expectedVersion: 3, action: 'UNPUBLISH' }));
  assert.equal((await pub(`public/seasons/${slug}/content/${draft.id}`)).status, 404); assert.equal((await pub(`public/seasons/${slug}/news`)).body.total, 0);
  await ok(call(org, 'POST', `${base}/${sponsor.id}/transition`, { expectedVersion: 2, action: 'ARCHIVE' }));
  assert.ok(!(await ok(call(org, 'GET', base))).items.some(i => i.id === sponsor.id)); assert.equal((await pub(`public/seasons/${slug}/content`)).body.sponsors.length, 0);
  assert.equal((await call(org, 'PATCH', `${base}/${sponsor.id}`, { expectedVersion: 3, title: 'Zombie' })).status, 404);
  // an item of another season is unreachable through this season's path
  const other = await f.season(4); assert.equal((await call(org, 'PATCH', `seasons/${other.id}/content/${draft.id}`, { expectedVersion: 4, title: 'Cross' })).status, 404);
  const audit = (await db.query("SELECT action FROM audit_logs WHERE object_type='content_item' AND object_id=$1 ORDER BY occurred_at", [draft.id])).rows.map(r => r.action);
  assert.deepEqual(audit, ['CONTENT_CREATED', 'CONTENT_UPDATED', 'CONTENT_PUBLISHED', 'CONTENT_UNPUBLISHED']);
  assert.equal((await pub(`public/seasons/${slug}/news?limit=0`)).status, 422); assert.equal((await pub(`public/seasons/${slug}/news?limit=abc`)).status, 422);
  assert.equal((await pub(`public/seasons/${slug}/content/not-a-uuid`)).status, 422);
});

test('safe text and URL policy units', () => {
  assert.equal(stripMarkup('a<script>alert(1)</script>b'), 'aalert(1)b');
  assert.ok(!/<[a-z]/i.test(stripMarkup('<<img src=x onerror=1>img src=x onerror=1>')), 'nested tag reassembly is neutralised');
  assert.equal(stripMarkup('3 < 5 và 7 > 2'), '3 < 5 và 7 > 2', 'plain comparisons survive');
  assert.equal(stripMarkup('x\u0000y\r\nz'), 'xy\nz');
  const src = parseVideoSources(undefined); assert.deepEqual(src.map(x => x.host + x.path), ['youtube.com', 'youtu.be', 'vimeo.com', 'facebook.com/watch']);
  assert.equal(checkVideoUrl('https://www.youtube.com/watch?v=abc#t=1', 'url', src).url, 'https://www.youtube.com/watch?v=abc');
  assert.equal(checkVideoUrl('https://youtu.be/abc', 'url', src).provider, 'YOUTUBE');
  assert.throws(() => checkVideoUrl('https://facebook.com/someone/videos/1', 'url', src), /allowed sources/);
  assert.throws(() => checkVideoUrl('https://youtube.com.evil.example.org/x', 'url', src), /allowed sources/);
  assert.deepEqual(parseVideoSources('bad host, tv.example.org/live ,127.0.0.1').map(x => x.host + x.path), ['tv.example.org/live']);
});

test('FR-40 video links: allow-list, hostile URLs rejected, idempotent attach, RBAC, empty state, public visibility (TC-32)', async () => {
  const { call, ok, db, org } = f; const stranger = await f.actor(false); const ref = await f.actor(false); const refElsewhere = await f.actor(false);
  const s2 = await f.season(4); const m = await f.matchOf(s2);
  await db.query("INSERT INTO role_bindings(user_id,role,scope_type,match_id) VALUES($1,'REFEREE','MATCH',$2)", [ref.user, m.id]);
  await db.query("INSERT INTO role_bindings(user_id,role,scope_type,match_id) VALUES($1,'REFEREE','MATCH',$2)", [refElsewhere.user, (await f.matchOf(s)).id]);
  const vp = `matches/${m.id}/videos`;
  assert.equal((await pub(`public/matches/${m.id}/videos`)).status, 404, 'private season');
  await db.query('UPDATE seasons SET is_public=true WHERE id=$1', [s2.id]);
  const empty = await pub(`public/matches/${m.id}/videos`); assert.equal(empty.status, 200); assert.deepEqual(empty.body, { matchId: m.id, hasVideo: false, videos: [] });
  assert.equal((await pub(`public/matches/${randomUUID()}/videos`)).status, 404);

  const bad = ['javascript:alert(1)', 'JAVASCRIPT:alert(1)', 'data:text/html;base64,PHNjcmlwdD4=', 'file:///etc/passwd', 'http://www.youtube.com/watch?v=1', 'https://localhost/watch', 'https://127.0.0.1/watch?v=1', 'https://169.254.169.254/latest', 'https://[::1]/x',
    'https://user:pass@www.youtube.com/watch?v=1', 'https://youtube.com.evil.example.org/watch?v=1', 'https://evil.com/youtube.com/watch', 'https://notyoutube.com/watch?v=1', 'https://facebook.com/other/page', 'https://www.youtube.com:444/watch?v=1',
    'https://www.youtube.com/watch?v=1 onclick=x', 'https://www.youtube.com/' + 'a'.repeat(600), 'https://www.youtube.com/watch?v=' + 'ệ'.repeat(120), 'https://www.youtube.com/watch?v=' + 'ế'.repeat(100), '','not a url', '//youtube.com/x'];
  for (const url of bad) { const r = await call(org, 'POST', vp, { url, label: 'x', kind: 'HIGHLIGHT' }); assert.equal(r.status, 422, `${url.slice(0, 60)} -> ${r.status}`); }
  assert.equal((await call(org, 'POST', vp, { url: 'https://youtu.be/abc12345', kind: 'NOPE' })).status, 422);
  assert.equal((await call(org, 'POST', vp, { url: 12, label: ['x'], kind: {} })).status, 422);
  assert.equal((await call(org, 'POST', vp, 'text')).status, 400);
  assert.equal((await pub(`public/matches/${m.id}/videos`)).body.hasVideo, false, 'rejected links are never stored');

  assert.equal((await call(null, 'POST', vp, { url: 'https://youtu.be/abc12345', kind: 'HIGHLIGHT' })).status, 401);
  assert.equal((await call(stranger, 'POST', vp, { url: 'https://youtu.be/abc12345', kind: 'HIGHLIGHT' })).status, 403);
  assert.equal((await call(stranger, 'GET', vp)).status, 403);
  const v1 = await ok(call(org, 'POST', vp, { url: 'https://www.youtube.com/watch?v=abc12345#t=5', label: '<b>Highlight</b> hiệp 1', kind: 'HIGHLIGHT' }), 201);
  assert.equal(v1.provider, 'YOUTUBE'); assert.equal(v1.url, 'https://www.youtube.com/watch?v=abc12345'); assert.equal(v1.label, 'Highlight hiệp 1');
  const again = await ok(call(org, 'POST', vp, { url: 'https://www.youtube.com/watch?v=abc12345', kind: 'HIGHLIGHT' }), 200); assert.equal(again.id, v1.id); assert.equal(again.created, false);
  assert.equal((await ok(call(ref, 'POST', vp, { url: 'https://vimeo.com/123456', label: 'Toàn trận', kind: 'FULL' }), 201)).provider, 'VIMEO');
  assert.equal((await ok(call(org, 'POST', vp, { url: 'https://www.facebook.com/watch/?v=99', kind: 'FULL' }), 201)).provider, 'FACEBOOK');
  const pubList = (await pub(`public/matches/${m.id}/videos`)).body; assert.equal(pubList.hasVideo, true); assert.equal(pubList.videos.length, 3);
  assert.ok(pubList.videos.every(v => v.url.startsWith('https://') && !('createdBy' in v)));
  assert.ok((await ok(call(org, 'GET', vp))).allowedSources.includes('youtube.com'));
  // the referee of a different match cannot attach or remove here
  assert.equal((await call(refElsewhere, 'POST', vp, { url: 'https://youtu.be/zzzzzz1', kind: 'FULL' })).status, 403);
  assert.equal((await call(stranger, 'DELETE', `${vp}/${v1.id}`)).status, 403); assert.equal((await call(org, 'DELETE', `${vp}/${randomUUID()}`)).status, 404);
  await ok(call(org, 'DELETE', `${vp}/${v1.id}`)); await ok(call(org, 'DELETE', `${vp}/${v1.id}`));
  assert.equal((await pub(`public/matches/${m.id}/videos`)).body.videos.length, 2);
  assert.deepEqual((await db.query("SELECT action FROM audit_logs WHERE object_type='match_video' AND object_id=$1 ORDER BY occurred_at", [v1.id])).rows.map(r => r.action), ['MATCH_VIDEO_ADDED', 'MATCH_VIDEO_REMOVED']);
});

test('FR-31 push opt-in + TC-32: preferences, idempotent devices, push denied keeps in-app, provider spy honours preferences/session/at-most-once', async () => {
  const { call, ok, db, org } = f; const fan = await f.actor(false); const other = await f.actor(false);
  await db.query('UPDATE seasons SET is_public=true WHERE id=$1', [s.id]);
  // defaults: everything OFF, in-app always on
  const p0 = await ok(call(fan, 'GET', 'me/notification-preferences')); assert.equal(p0.inApp.always, true); assert.equal(p0.devices, 0);
  assert.deepEqual(p0.categories.map(c => c.category), ['RESULT_CONFIRMED', 'MATCH_STARTED', 'SCHEDULE_CHANGE', 'NEWS']); assert.ok(p0.categories.every(c => c.pushEnabled === false));
  assert.equal((await call(null, 'GET', 'me/notification-preferences')).status, 401);
  assert.equal((await call(fan, 'PUT', 'me/notification-preferences', { categories: { SPAM: true } })).status, 400);
  assert.equal((await call(fan, 'PUT', 'me/notification-preferences', { categories: { NEWS: 'yes' } })).status, 422);
  assert.equal((await call(fan, 'PUT', 'me/notification-preferences', { categories: { NEWS: true }, extra: 1 })).status, 400);

  // device registration: validation, idempotent upsert, token never echoed, listing, ownership
  const token = 'fcm-synthetic-token-' + randomUUID();
  for (const b of [{ platform: 'SYMBIAN', token }, { platform: 'ANDROID', token: 'short' }, { platform: 'ANDROID', token: 'has space ' + token }, { platform: 'ANDROID' }, { platform: 'ANDROID', token, label: '<b>x' }]) assert.equal((await call(fan, 'PUT', 'me/push-devices', b)).status, 422, JSON.stringify(b));
  assert.equal((await call(null, 'PUT', 'me/push-devices', { platform: 'ANDROID', token })).status, 401);
  const d1 = await ok(call(fan, 'PUT', 'me/push-devices', { platform: 'ANDROID', token, label: 'Pixel thử nghiệm' }), 201);
  const d2 = await ok(call(fan, 'PUT', 'me/push-devices', { platform: 'ANDROID', token }), 200); assert.equal(d1.id, d2.id); assert.equal(d2.created, false);
  assert.ok(!JSON.stringify(d1).includes(token));
  const list = await ok(call(fan, 'GET', 'me/push-devices')); assert.equal(list.devices.length, 1); assert.ok(!JSON.stringify(list).includes(token)); assert.equal(list.devices[0].current, true);
  assert.equal((await call(other, 'DELETE', `me/push-devices/${d1.id}`)).status, 404, "cannot revoke someone else's device");
  assert.equal((await ok(call(fan, 'GET', 'me/notification-preferences'))).devices, 1);
  assert.equal((await db.query("SELECT count(*)::int AS n FROM push_devices WHERE user_id=$1", [fan.user])).rows[0].n, 1);

  // followers + news: drafts never notify; publishing creates in-app notifications; push OFF by default -> spy untouched (TC-32: push denied, in-app works)
  const competitionId = (await db.query('SELECT competition_id FROM seasons WHERE id=$1', [s.id])).rows[0].competition_id;
  await ok(call(fan, 'PUT', 'me/follows', { competitionId }), 201); await ok(call(other, 'PUT', 'me/follows', { competitionId }), 201);
  const base = `seasons/${s.id}/content`;
  await ok(call(org, 'POST', base, { kind: 'NEWS', title: 'Tin nháp chưa công bố', body: 'Không được lộ.' }), 201);
  await tick(); assert.equal((await notificationsOf(fan)).filter(n => n.eventType === 'NEWS_PUBLISHED').length, 0, 'drafts never notify');
  const news = await ok(call(org, 'POST', base, { kind: 'NEWS', title: 'Lịch khai mạc đã có', body: 'Khai mạc 8h sáng thứ bảy.' }), 201);
  spy.sent.length = 0; await ok(call(org, 'POST', `${base}/${news.id}/transition`, { expectedVersion: 1, action: 'PUBLISH' })); await tick();
  const inApp = await until(async () => { const n = (await notificationsOf(fan)).filter(x => x.eventType === 'NEWS_PUBLISHED'); return n.length ? n : null; });
  assert.equal(inApp.length, 1); assert.equal(inApp[0].targetType, 'SEASON'); assert.equal(inApp[0].payload.slug, slug); assert.equal(inApp[0].payload.title, 'Lịch khai mạc đã có'); assert.ok(!JSON.stringify(inApp[0]).includes('nháp'));
  assert.equal((await notificationsOf(other)).filter(n => n.eventType === 'NEWS_PUBLISHED').length, 1, 'in-app for every follower regardless of push');
  await sleep(300); assert.equal(spy.sent.length, 0, 'push OFF by default: nothing sent, in-app still delivered');
  // republish does not notify twice
  await ok(call(org, 'POST', `${base}/${news.id}/transition`, { expectedVersion: 2, action: 'UNPUBLISH' })); await ok(call(org, 'POST', `${base}/${news.id}/transition`, { expectedVersion: 3, action: 'PUBLISH' })); await tick(); await sleep(200);
  assert.equal((await notificationsOf(fan)).filter(n => n.eventType === 'NEWS_PUBLISHED').length, 1);

  // opt-in NEWS: dispatcher honours preference, device, session, category; at most once per notification+device
  const prefs = await ok(call(fan, 'PUT', 'me/notification-preferences', { categories: { NEWS: true } })); assert.deepEqual(prefs.categories.filter(c => c.pushEnabled).map(c => c.category), ['NEWS']);
  const note = async (user, type = 'NEWS_PUBLISHED') => {
    const n = (await db.query("INSERT INTO notifications(user_id,dedupe_key,event_type,target_type,target_id,payload) VALUES($1,$2,$3,'SEASON',$4,$5) RETURNING *", [user, 'test:' + randomUUID(), type, s.id, JSON.stringify({ title: 'Tin thử', slug })])).rows[0];
    return { id: n.id, userId: user, eventType: n.event_type, targetType: n.target_type, targetId: n.target_id, payload: n.payload };
  };
  const n1 = await note(fan.user); const r1 = await dispatcher.dispatch(n1);
  assert.deepEqual([r1.attempted, r1.sent], [1, 1]); assert.equal(spy.sent.length, 1); assert.equal(spy.sent[0].token, token); assert.equal(spy.sent[0].title, 'Tin thử'); assert.equal(spy.sent[0].data.notificationId, n1.id); assert.ok(!JSON.stringify(spy.sent[0].data).includes(token));
  assert.equal((await dispatcher.dispatch(n1)).attempted, 0); assert.equal(spy.sent.length, 1, 'at most once per notification and device');
  assert.equal((await dispatcher.dispatch(await note(fan.user, 'RESULT_CONFIRMED'))).skipped, 'PREFERENCE_OFF'); assert.equal(spy.sent.length, 1, 'other categories stay OFF');
  assert.equal((await dispatcher.dispatch(await note(fan.user, 'SOMETHING_ELSE'))).skipped, 'NO_CATEGORY');
  assert.equal((await dispatcher.dispatch(await note(other.user))).skipped, 'PREFERENCE_OFF'); assert.equal(spy.sent.length, 1);
  // push permission denied on the device = no device row: preference ON but nothing to send to; in-app untouched
  await ok(call(other, 'PUT', 'me/notification-preferences', { categories: { NEWS: true } }));
  assert.equal((await dispatcher.dispatch(await note(other.user))).skipped, 'NO_DEVICE'); assert.equal(spy.sent.length, 1);
  assert.ok((await notificationsOf(other)).some(n => n.payload.title === 'Lịch khai mạc đã có'), 'in-app list unaffected by missing push');
  // a disabled provider sends nothing even with preference + device
  dispatcher.useProvider(new LogPushProvider(false)); assert.equal((await dispatcher.dispatch(await note(fan.user))).skipped, 'PROVIDER_DISABLED');
  assert.equal((await ok(call(fan, 'GET', 'me/notification-preferences'))).push.available, false); dispatcher.useProvider(spy);
  assert.equal((await ok(call(fan, 'GET', 'me/notification-preferences'))).push.available, true);
  // provider failure never throws and is recorded; an invalid token revokes the device
  spy.mode = 'throw'; const rf = await dispatcher.dispatch(await note(fan.user)); assert.deepEqual([rf.attempted, rf.sent, rf.failed], [1, 0, 1]);
  spy.mode = 'invalid'; await dispatcher.dispatch(await note(fan.user)); assert.equal((await ok(call(fan, 'GET', 'me/push-devices'))).devices.length, 0, 'invalid token revokes the device'); spy.mode = 'ok';

  // re-registering the same token re-activates it; logout revokes the session's devices and push stops
  await ok(call(fan, 'PUT', 'me/push-devices', { platform: 'ANDROID', token }), 200);
  const before = spy.sent.length; assert.equal((await dispatcher.dispatch(await note(fan.user))).sent, 1); assert.equal(spy.sent.length, before + 1);
  const res = await fetch(f.base + '/api/v1/auth/logout', { method: 'POST', headers: { 'content-type': 'application/json', authorization: 'Bearer ' + fan.access }, body: '{}' }); assert.equal(res.status, 200);
  assert.equal((await db.query('SELECT count(*)::int AS n FROM push_devices WHERE user_id=$1 AND revoked_at IS NULL', [fan.user])).rows[0].n, 0, 'logout revokes devices');
  assert.equal((await dispatcher.dispatch(await note(fan.user))).skipped, 'NO_DEVICE'); assert.equal(spy.sent.length, before + 1);
  // a revoked session alone (without the explicit revoke) also blocks push
  const solo = await f.actor(false); await ok(call(solo, 'PUT', 'me/notification-preferences', { categories: { NEWS: true } })); await ok(call(solo, 'PUT', 'me/push-devices', { platform: 'WEB', token: 'web-synthetic-token-' + randomUUID() }), 201);
  await db.query('UPDATE auth_sessions SET revoked_at=now() WHERE user_id=$1', [solo.user]); assert.equal((await dispatcher.dispatch(await note(solo.user))).skipped, 'NO_DEVICE');
  // explicit revoke of one's own device
  const own = await f.actor(false); const dev = await ok(call(own, 'PUT', 'me/push-devices', { platform: 'ANDROID', token: 'own-synthetic-token-' + randomUUID() }), 201);
  await ok(call(own, 'DELETE', `me/push-devices/${dev.id}`)); assert.equal((await ok(call(own, 'GET', 'me/push-devices'))).devices.length, 0);
});

test('FR-31 providers: default is a disabled no-op, FCM skeleton is disabled without server credentials and never logs tokens', async () => {
  const lines = []; const log = new LogPushProvider(true, l => lines.push(l));
  assert.equal(providerFromEnv({}).enabled, false); assert.equal(providerFromEnv({ PUSH_PROVIDER: 'fcm' }).enabled, false, 'fcm without credentials falls back to disabled');
  assert.equal(providerFromEnv({ PUSH_PROVIDER: 'fcm', FCM_PROJECT_ID: 'p' }).enabled, false); assert.equal(providerFromEnv({ PUSH_PROVIDER: 'log' }).enabled, true);
  // key file: valid enables push and supplies the project id; empty, missing or malformed keeps it off without quoting the content
  const dir = mkdtempSync(join(tmpdir(), 'fl-push-')); const file = join(dir, 'k.json'); const warned = []; const warn = console.warn; console.warn = l => warned.push(String(l));
  try {
    const fromFile = body => { writeFileSync(file, body); return providerFromEnv({ PUSH_PROVIDER: 'fcm', FCM_SERVICE_ACCOUNT_FILE: file }); };
    const good = fromFile(JSON.stringify({ type: 'service_account', project_id: 'synthetic-proj', client_email: 'a@example.invalid', private_key: 'x' }));
    assert.equal(good.enabled, true); assert.equal(good.build({ token: 't', title: '', body: '', data: {} }).projectId, 'synthetic-proj');
    assert.equal(fromFile('').enabled, false); assert.equal(fromFile('LEAKME{').enabled, false); assert.equal(fromFile('{"type":"authorized_user"}').enabled, false);
    assert.equal(providerFromEnv({ PUSH_PROVIDER: 'fcm', FCM_SERVICE_ACCOUNT_FILE: join(dir, 'none.json') }).enabled, false);
    assert.equal(warned.length, 3); assert.ok(!warned.join().includes('LEAKME'));
  } finally { console.warn = warn; rmSync(dir, { recursive: true, force: true }); }
  const secret = 'super-secret-device-token-1234567890'; const msg = { token: secret, platform: 'ANDROID', title: 'T', body: 'B', data: { a: '1' } };
  await log.send(msg); assert.ok(lines.length === 1 && !lines[0].includes(secret));
  const off = new FcmPushProvider({}); assert.equal(off.enabled, false); assert.deepEqual(await off.send(msg), { ok: false, reason: 'FCM_DISABLED' });
  const on = new FcmPushProvider({ projectId: 'proj', serviceAccountJson: '{}' }); assert.equal(on.enabled, true);
  assert.deepEqual(await on.send(msg), { ok: false, reason: 'FCM_TRANSPORT_MISSING' }, 'never reports a send that did not happen');
  assert.equal(on.build(msg).body.message.token, secret); assert.equal(on.build(msg).body.message.notification.title, 'T');
  const wired = new FcmPushProvider({ projectId: 'proj', serviceAccountJson: '{}' }, async () => ({ ok: true })); assert.equal((await wired.send(msg)).ok, true);
});
