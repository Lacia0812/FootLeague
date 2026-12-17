const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { createApp } = require('../dist/app');
const { loadConfig } = require('../dist/config');
const { AuthStore } = require('../dist/auth/store');
const { digest, token } = require('../dist/auth/crypto');
const { id } = require('../database/seed.cjs');
process.loadEnvFile('../../.env');

test('P04 seasons: organizer scope, dates, rule lock, state machine, publication and public search use the real DB', async () => {
  const { app } = await createApp(loadConfig()); await app.listen(0, '127.0.0.1');
  const base = await app.getUrl(); const db = app.get(AuthStore).pool;
  const users = []; const seasonIds = []; const tag = randomUUID().slice(0, 8);
  async function actor(binding) {
    const user = (await db.query("INSERT INTO users(email_normalized,display_name,status,email_verified_at) VALUES($1,'Synthetic Season Test','ACTIVE',now()) RETURNING id", [`season-${randomUUID()}@example.invalid`])).rows[0].id;
    users.push(user);
    const session = (await db.query("INSERT INTO auth_sessions(user_id,refresh_hash,device_label,expires_at) VALUES($1,$2,'TEST',now()+interval '1 day') RETURNING id", [user, digest(token())])).rows[0].id;
    const access = token(); await db.query("INSERT INTO auth_access_tokens(token_hash,session_id,expires_at) VALUES($1,$2,now()+interval '15 minutes')", [digest(access), session]);
    if (binding) await db.query('INSERT INTO role_bindings(user_id,role,scope_type,organization_id) VALUES($1,$2,$3,$4)', [user, 'ORGANIZER', 'ORGANIZATION', id('org')]);
    return { user, access };
  }
  async function call(a, method, path, body) {
    const r = await fetch(base + '/api/v1/' + path, { method, headers: { 'content-type': 'application/json', ...(a ? { authorization: 'Bearer ' + a.access } : {}) }, body: body === undefined ? undefined : JSON.stringify(body) });
    return { status: r.status, body: await r.json(), headers: r.headers };
  }
  const dates = { startAt: '2027-03-01T08:00:00+07:00', endAt: '2027-05-01T08:00:00+07:00', registrationDeadline: '2027-02-15T00:00:00+07:00' };
  const league = {
    teamCount: { min: 4, max: 12 }, roster: { min: 8, max: 20 }, match: { halfMinutes: 40, halves: 2 }, points: { win: 3, draw: 1, loss: 0 },
    ranking: ['POINTS', 'GOAL_DIFFERENCE', 'DRAW_LOT'], discipline: { yellowCardsForSuspension: 3, redCardSuspensionMatches: 1 }, league: { doubleRound: false },
  };
  const league8Public = (await db.query('SELECT is_public FROM seasons WHERE id=$1', [id('league8')])).rows[0].is_public;
  try {
    const organizer = await actor(true); const stranger = await actor(false);
    const company = { organizationId: id('org'), name: `Giải Bóng Đá Đông Á ${tag}`, description: 'Synthetic P04 test' };
    assert.equal((await call(stranger, 'POST', 'competitions', company)).status, 403);
    assert.equal((await call(null, 'POST', 'competitions', company)).status, 401);
    const competition = await call(organizer, 'POST', 'competitions', company);
    assert.equal(competition.status, 201);
    assert.match(competition.body.slug, /^giai-bong-da-dong-a-/);
    const input = { competitionId: competition.body.id, name: `Mùa Xuân ${tag}`, format: 'LEAGUE', location: 'Đà Nẵng', ...dates };

    // TC-03: end before start / deadline after start / bad zone / naive datetime are rejected.
    assert.equal((await call(organizer, 'POST', 'seasons', { ...input, endAt: '2027-02-01T08:00:00+07:00' })).status, 422);
    assert.equal((await call(organizer, 'POST', 'seasons', { ...input, registrationDeadline: '2027-03-02T00:00:00+07:00' })).status, 422);
    assert.equal((await call(organizer, 'POST', 'seasons', { ...input, timezone: 'Mars/Base' })).status, 422);
    assert.equal((await call(organizer, 'POST', 'seasons', { ...input, startAt: '2027-03-01 08:00' })).status, 422);
    assert.equal((await call(organizer, 'POST', 'seasons', { ...input, isPublic: true })).status, 400); // mass assignment
    assert.equal((await call(stranger, 'POST', 'seasons', input)).status, 403);

    const season = await call(organizer, 'POST', 'seasons', input);
    assert.equal(season.status, 201); seasonIds.push(season.body.id);
    const sid = season.body.id;
    assert.equal(season.body.status, 'DRAFT'); assert.equal(season.body.isPublic, false);
    assert.equal(season.body.rules.versionNo, 1); assert.equal(season.body.rules.locked, false);
    assert.equal((await call(organizer, 'POST', 'seasons', { ...input, slug: season.body.slug })).status, 409); // unique slug
    const second = await call(organizer, 'POST', 'seasons', input); seasonIds.push(second.body.id);
    assert.equal(second.status, 201); assert.notEqual(second.body.slug, season.body.slug); // auto slug deduped

    // Horizontal/vertical: a user without a binding cannot read/write/preview/publish.
    for (const [m, p, b] of [['GET', `seasons/${sid}`], ['PATCH', `seasons/${sid}`, { expectedVersion: 1, name: 'Hacked name' }], ['GET', `seasons/${sid}/preview`],
      ['POST', `seasons/${sid}/publication`, { public: true, expectedVersion: 1, reason: 'not allowed' }], ['PUT', `seasons/${sid}/rules`, { rules: league, expectedVersionNo: 1, reason: 'not allowed' }]]) {
      assert.equal((await call(stranger, m, p, b)).status, 403, `${m} ${p}`);
    }
    assert.equal((await call(stranger, 'GET', `seasons/${randomUUID()}`)).status, 403);
    assert.equal((await call(organizer, 'GET', `seasons/${randomUUID()}`)).status, 403); // unknown id is indistinguishable

    // Draft is invisible publicly; preview shows what would be published.
    assert.equal((await call(null, 'GET', `public/seasons/${season.body.slug}`)).status, 404);
    const preview = await call(organizer, 'GET', `seasons/${sid}/preview`);
    assert.equal(preview.status, 200); assert.equal(preview.body.preview, true); assert.equal(preview.body.id, undefined);

    // Update with optimistic version.
    const upd = await call(organizer, 'PATCH', `seasons/${sid}`, { expectedVersion: 1, description: 'Mô tả', reason: 'Add description' });
    assert.equal(upd.status, 200); assert.equal(upd.body.version, 2);
    assert.equal((await call(organizer, 'PATCH', `seasons/${sid}`, { expectedVersion: 1, description: 'stale' })).status, 409);
    assert.equal((await call(organizer, 'PATCH', `seasons/${sid}`, { expectedVersion: 2, endAt: '2027-01-01T00:00:00Z' })).status, 422);

    // Rules: invalid configs rejected, valid saved as new version, stale version conflicts.
    const bad = (patch, key) => ({ ...league, ...patch, ...(key ? {} : {}) });
    for (const rules of [bad({ teamCount: { min: 10, max: 4 } }), bad({ points: { win: 1, draw: 1, loss: 0 } }), bad({ ranking: ['GOAL_DIFFERENCE', 'DRAW_LOT'] }),
      bad({ ranking: ['POINTS', 'POINTS', 'DRAW_LOT'] }), bad({ ranking: ['POINTS', 'DRAW_LOT', 'GOAL_DIFFERENCE'] }), bad({ knockout: { extraTime: true, penaltyShootout: true, thirdPlace: false } }), bad({ unknown: 1 })]) {
      assert.equal((await call(organizer, 'PUT', `seasons/${sid}/rules`, { rules, expectedVersionNo: 1, reason: 'Invalid rules test' })).status, 422);
    }
    const saved = await call(organizer, 'PUT', `seasons/${sid}/rules`, { rules: league, expectedVersionNo: 1, reason: 'Configure league' });
    assert.equal(saved.status, 200); assert.equal(saved.body.versionNo, 2);
    assert.equal((await call(organizer, 'PUT', `seasons/${sid}/rules`, { rules: league, expectedVersionNo: 1, reason: 'Stale version' })).status, 409);
    // Format change in draft resets rules to a valid default; revert for the rest of the scenario.
    assert.equal((await call(organizer, 'PATCH', `seasons/${sid}`, { expectedVersion: 2, format: 'KNOCKOUT' })).status, 200);
    assert.equal((await call(organizer, 'PATCH', `seasons/${sid}`, { expectedVersion: 3, format: 'LEAGUE' })).status, 200);
    const detail = await call(organizer, 'GET', `seasons/${sid}`);
    assert.equal(detail.body.rules.versionNo, 4);
    const final = await call(organizer, 'PUT', `seasons/${sid}/rules`, { rules: league, expectedVersionNo: 4, reason: 'Configure league again' });
    assert.equal(final.status, 200);

    // Publish, public listing with/without accents, filters, pagination, private fields.
    assert.equal((await call(organizer, 'POST', `seasons/${sid}/publication`, { public: true, expectedVersion: 4, reason: 'Publish test' })).status, 200);
    const pub = await call(null, 'GET', `public/seasons/${season.body.slug}`);
    assert.equal(pub.status, 200); assert.equal(pub.body.revision, 1); assert.equal(pub.body.rules.locked, false);
    for (const key of ['id', 'organizationId', 'competitionId', 'version', 'isPublic']) assert.equal(pub.body[key], undefined, key);
    for (const q of [`dong a ${tag}`, `ĐÔNG Á ${tag}`, `xuan ${tag}`, `da nang ${tag}`]) {
      const list = await call(null, 'GET', `public/seasons?q=${encodeURIComponent(q)}`);
      assert.equal(list.body.total, 1, q); assert.equal(list.body.items[0].slug, season.body.slug);
    }
    assert.equal((await call(null, 'GET', `public/seasons?q=${encodeURIComponent(tag)}&location=da%20nang`)).body.total, 1); // second season still draft
    assert.equal((await call(null, 'GET', `public/seasons?q=${encodeURIComponent(tag)}&location=hue`)).body.total, 0);
    assert.equal((await call(null, 'GET', `public/seasons?q=${encodeURIComponent(tag)}&status=ONGOING`)).body.total, 0);
    assert.equal((await call(null, 'GET', `public/seasons?q=${encodeURIComponent(tag)}&status=DRAFT`)).status, 422);
    assert.equal((await call(null, 'GET', 'public/seasons?q=%25')).body.total, 0); // LIKE wildcard is literal
    assert.equal((await call(null, 'GET', 'public/seasons?pageSize=0')).status, 422);
    const paged = await call(null, 'GET', 'public/seasons?pageSize=1&page=1');
    assert.equal(paged.body.items.length <= 1, true); assert.equal(paged.body.pageSize, 1);
    assert.equal((await call(null, 'GET', `public/seasons?q=${encodeURIComponent(tag)}`)).headers.get('cache-control'), 'public, max-age=30');
    assert.equal((await call(organizer, 'PATCH', `seasons/${sid}`, { expectedVersion: 5, slug: 'renamed-slug-' + tag })).status, 409); // published slug is stable

    // State machine: skipping states rejected; opening registration locks the rules; rules/format can no longer change.
    assert.equal((await call(organizer, 'POST', `seasons/${sid}/transitions`, { to: 'ONGOING', expectedVersion: 5, reason: 'Skip states' })).status, 409);
    const open = await call(organizer, 'POST', `seasons/${sid}/transitions`, { to: 'REGISTRATION_OPEN', expectedVersion: 5, reason: 'Open registration' });
    assert.equal(open.status, 200); assert.equal(open.body.status, 'REGISTRATION_OPEN');
    const locked = await call(organizer, 'GET', `seasons/${sid}`);
    assert.equal(locked.body.rules.locked, true);
    assert.equal((await call(organizer, 'PUT', `seasons/${sid}/rules`, { rules: { ...league, roster: { min: 9, max: 20 } }, expectedVersionNo: 4, reason: 'After lock' })).status, 409);
    assert.equal((await call(organizer, 'PATCH', `seasons/${sid}`, { expectedVersion: 7, format: 'KNOCKOUT' })).status, 409); // TC-03: format after lock
    assert.equal((await call(organizer, 'POST', `seasons/${sid}/transitions`, { to: 'REGISTRATION_LOCKED', expectedVersion: locked.body.version, reason: 'Close registration' })).status, 200);
    assert.equal((await call(organizer, 'POST', `seasons/${sid}/transitions`, { to: 'SCHEDULED', expectedVersion: 99, reason: 'Wrong version' })).status, 409);
    const current = (await call(organizer, 'GET', `seasons/${sid}`)).body.version;
    assert.equal((await call(organizer, 'POST', `seasons/${sid}/transitions`, { to: 'SCHEDULED', expectedVersion: current, reason: 'No schedule yet' })).body.code, 'SCHEDULE_REQUIRED');
    // DB-level defence: locked rule versions and format cannot be changed even by direct SQL.
    await assert.rejects(db.query("UPDATE rule_versions SET rules_json='{}' WHERE season_id=$1 AND locked_at IS NOT NULL", [sid]), /RULES?_LOCKED/);
    await assert.rejects(db.query("UPDATE seasons SET format='KNOCKOUT' WHERE id=$1", [sid]), /FORMAT_LOCKED/);

    // Opening registration needs a future deadline.
    const pastDeadline = await call(organizer, 'POST', 'seasons', { ...input, name: `Mùa Cũ ${tag}`, startAt: '2026-12-20T08:00:00Z', endAt: '2027-01-20T08:00:00Z', registrationDeadline: '2026-12-12T00:00:00Z' });
    seasonIds.push(pastDeadline.body.id);
    const early = await call(organizer, 'POST', `seasons/${pastDeadline.body.id}/transitions`, { to: 'REGISTRATION_OPEN', expectedVersion: 1, reason: 'Deadline elapsed' });
    if (new Date() > new Date('2026-12-12T00:00:00Z')) assert.equal(early.status, 422);

    // Audit trail is complete and immutable-by-reason.
    const audit = (await db.query("SELECT action FROM audit_logs WHERE object_id=$1 ORDER BY occurred_at", [sid])).rows.map(r => r.action);
    for (const action of ['SEASON_CREATED', 'SEASON_UPDATED', 'RULES_SAVED', 'SEASON_PUBLISHED', 'RULES_LOCKED', 'SEASON_STATUS_CHANGED']) assert.ok(audit.includes(action), action);

    // In-season team/player search is accent-insensitive and limited to published seasons (seeded synthetic data).
    const seeded = (await db.query('SELECT slug FROM seasons WHERE id=$1', [id('league8')])).rows[0].slug;
    assert.equal((await call(null, 'GET', `public/seasons/${seeded}/search?q=doi`)).status, 404); // not public yet
    await db.query('UPDATE seasons SET is_public=true WHERE id=$1', [id('league8')]);
    const teams = await call(null, 'GET', `public/seasons/${seeded}/search?q=${encodeURIComponent('Đội 1')}`);
    assert.equal(teams.status, 200); assert.ok(teams.body.total >= 1);
    assert.deepEqual(Object.keys(teams.body.items[0]).sort(), ['id', 'locality', 'name']);
    assert.equal((await call(null, 'GET', `public/seasons/${seeded}/search?q=doi%201`)).body.total, teams.body.total);
    const players = await call(null, 'GET', `public/seasons/${seeded}/search?type=player&q=${encodeURIComponent('Cầu thủ 1-1')}&pageSize=2`);
    assert.equal(players.status, 200); assert.ok(players.body.total >= 1);
    assert.deepEqual(Object.keys(players.body.items[0]).sort(), ['displayName', 'id', 'position', 'shirtNo', 'teamId', 'teamName']);
    assert.equal((await call(null, 'GET', `public/seasons/${seeded}/search?q=zzzzqqq`)).body.total, 0);
    assert.equal((await call(null, 'GET', `public/seasons/${seeded}/search`)).status, 422);
    assert.equal((await call(null, 'GET', `public/seasons/${seeded}/search?q=a&type=email`)).status, 422);
    // Area filter: whole trailing parts only (province, or ward + province).
    const area = async (stored, picked) => { await db.query('UPDATE seasons SET location=$2 WHERE id=$1', [areaSeason, stored]); return (await call(null, 'GET', `public/seasons?q=${encodeURIComponent(tag)}&area=${encodeURIComponent(picked)}`)).body.total; };
    const areaSeason = (await db.query("SELECT id FROM seasons WHERE is_public AND name LIKE '%' || $1 || '%'", [tag])).rows[0].id;
    assert.equal(await area('Sân A, Phường An Phú, TP. Hồ Chí Minh', 'Phường An Phú, TP. Hồ Chí Minh'), 1);
    assert.equal(await area('Phường An Phú, TP. Hồ Chí Minh', 'TP. Hồ Chí Minh'), 1);
    assert.equal(await area('Phường An Phú Đông, TP. Hồ Chí Minh', 'Phường An Phú, TP. Hồ Chí Minh'), 0);
    assert.equal(await area('Phường Phú An, TP. Hồ Chí Minh', 'Phường An Phú, TP. Hồ Chí Minh'), 0);
    assert.equal(await area('Phường Phú An, TP. Hồ Chí Minh', '%'), 0);
    assert.equal(await area('Phường Phú An, TP. Hồ Chí Minh', ' '), 1);
    await db.query("UPDATE seasons SET location='Đà Nẵng' WHERE id=$1", [areaSeason]);
  } finally {
    await db.query('UPDATE seasons SET is_public=$2 WHERE id=$1', [id('league8'), league8Public]);
    if (seasonIds.length) await db.query("UPDATE seasons SET is_public=false,synthetic=true WHERE id=ANY($1::uuid[])", [seasonIds]);
    await db.query('UPDATE role_bindings SET revoked_at=now() WHERE user_id=ANY($1::uuid[]) AND revoked_at IS NULL', [users]);
    await db.query("UPDATE users SET status='LOCKED' WHERE id=ANY($1::uuid[])", [users]);
    await app.close();
  }
});
