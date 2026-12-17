const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID, randomBytes } = require('node:crypto');
const { Buffer } = require('node:buffer');
const { crc32, deflateSync } = require('node:zlib');
const { createApp } = require('../dist/app');
const { loadConfig } = require('../dist/config');
const { AuthStore } = require('../dist/auth/store');
const { digest, token } = require('../dist/auth/crypto');
const { cleanAvatar } = require('../dist/auth/avatar');
process.loadEnvFile('../../.env');

const chunk = (type, body = Buffer.alloc(0)) => { const b = Buffer.concat([Buffer.from(type, 'latin1'), body]); const n = Buffer.alloc(4); n.writeUInt32BE(body.length); const c = Buffer.alloc(4); c.writeUInt32BE(crc32(b)); return Buffer.concat([n, b, c]); };
function png({ w = 256, h = 256, type = 6, extra = [], raw, tail = Buffer.alloc(0), shade = 0 } = {}) {
  const head = Buffer.alloc(13); head.writeUInt32BE(w, 0); head.writeUInt32BE(h, 4); head[8] = 8; head[9] = type;
  return Buffer.concat([Buffer.from('89504e470d0a1a0a', 'hex'), chunk('IHDR', head), ...extra, chunk('IDAT', deflateSync(raw ?? Buffer.alloc(h * (w * (type === 6 ? 4 : 3) + 1), shade))), chunk('IEND'), tail]);
}

test('avatar cleaner keeps a plain picture and refuses everything else', () => {
  const plain = png(); assert.deepEqual(cleanAvatar(plain), plain); assert.ok(cleanAvatar(png({ type: 2 })));
  // GPS, comments and data hidden after the end of the picture never reach the database.
  assert.deepEqual(cleanAvatar(png({ extra: [chunk('eXIf', Buffer.from('GPS 10.98,106.65')), chunk('tEXt', Buffer.from('Comment\0secret'))], tail: Buffer.from('<script>alert(1)</script>') })), plain);
  const broken = Buffer.from(plain); broken[60] ^= 1;
  const bad = { json: {}, text: Buffer.from('<svg onload=alert(1)></svg>'.repeat(5)), small: png({ w: 10, h: 10 }), huge: png({ w: 5000, h: 5000, raw: Buffer.alloc(10) }), palette: png({ type: 3 }), bomb: png({ raw: Buffer.alloc(40_000_000) }),
    short: png({ raw: Buffer.alloc(100) }), broken, cut: plain.subarray(0, plain.length - 6), critical: png({ extra: [chunk('ABCD')] }), noise: Buffer.concat([plain.subarray(0, 8), randomBytes(500)]) };
  for (const [name, value] of Object.entries(bad)) assert.throws(() => cleanAvatar(value), { code: 'INVALID_IMAGE' }, name);
});

test('profile photo: owner only, replace, delete, size limit, no sign-in no picture', async () => {
  const { app } = await createApp(loadConfig()); await app.listen(0, '127.0.0.1');
  const base = await app.getUrl(); const db = app.get(AuthStore).pool; const created = [];
  async function actor() {
    const user = (await db.query("INSERT INTO users(email_normalized,display_name,status,email_verified_at) VALUES($1,'Synthetic Avatar Test','ACTIVE',now()) RETURNING id", [`avatar-${randomUUID()}@example.invalid`])).rows[0].id; created.push(user);
    const session = (await db.query("INSERT INTO auth_sessions(user_id,refresh_hash,device_label,expires_at) VALUES($1,$2,'TEST',now()+interval '1 day') RETURNING id", [user, digest(token())])).rows[0].id;
    const access = token(); await db.query("INSERT INTO auth_access_tokens(token_hash,session_id,expires_at) VALUES($1,$2,now()+interval '15 minutes')", [digest(access), session]); return access;
  }
  const call = (access, method, body, type = 'image/png') => fetch(base + '/api/v1/me/avatar', { method, body, headers: { ...(access ? { authorization: 'Bearer ' + access } : {}), ...(body ? { 'content-type': type } : {}) } });
  const version = async access => (await (await fetch(base + '/api/v1/me', { headers: { authorization: 'Bearer ' + access } })).json()).avatarVersion;
  try {
    const [a, b] = [await actor(), await actor()];
    assert.equal(await version(a), null); assert.equal((await call(a, 'GET')).status, 404);
    for (const m of ['GET', 'DELETE']) assert.equal((await call(null, m)).status, 401);
    assert.equal((await call(null, 'PUT', png())).status, 401);
    const put = await call(a, 'PUT', png({ tail: Buffer.from('hidden') })); assert.equal(put.status, 200);
    const first = (await put.json()).avatarVersion; assert.equal(await version(a), first);
    const got = await call(a, 'GET'); assert.equal(got.status, 200); assert.equal(got.headers.get('content-type'), 'image/png'); assert.equal(got.headers.get('x-content-type-options'), 'nosniff'); assert.match(got.headers.get('cache-control'), /private/);
    assert.deepEqual(Buffer.from(await got.arrayBuffer()), png());
    assert.equal(await version(b), null); assert.equal((await call(b, 'GET')).status, 404); // another account neither sees nor changes it
    assert.equal((await call(b, 'DELETE')).status, 200); assert.equal(await version(a), first);
    assert.equal((await call(a, 'PUT', Buffer.from('not a picture'.repeat(20)))).status, 422);
    assert.equal((await call(a, 'PUT', JSON.stringify({ avatar: 'x' }), 'application/json')).status, 422);
    assert.equal((await call(a, 'PUT', Buffer.alloc(301 * 1024))).status, 413); assert.equal(await version(a), first);
    assert.notEqual((await (await call(a, 'PUT', png({ shade: 1 }))).json()).avatarVersion, first);
    assert.equal((await db.query('SELECT count(*)::int n FROM user_avatars WHERE user_id=$1', [created[0]])).rows[0].n, 1);
    assert.equal((await call(a, 'DELETE')).status, 200); assert.equal(await version(a), null);
  } finally { await db.query('DELETE FROM user_avatars WHERE user_id=ANY($1::uuid[])', [created]); await db.query("UPDATE users SET status='LOCKED' WHERE id=ANY($1::uuid[])", [created]); await app.close(); }
});

test('competition logo: organization organizer only, public only with a published season, audited, versioned', async () => {
  const { id } = require('../database/seed.cjs');
  const { app } = await createApp(loadConfig()); await app.listen(0, '127.0.0.1');
  const base = await app.getUrl(); const db = app.get(AuthStore).pool; const users = []; let competition; const tag = randomUUID().slice(0, 8);
  async function actor(scope, target) {
    const user = (await db.query("INSERT INTO users(email_normalized,display_name,status,email_verified_at) VALUES($1,'Synthetic Logo Test','ACTIVE',now()) RETURNING id", [`logo-${randomUUID()}@example.invalid`])).rows[0].id; users.push(user);
    const session = (await db.query("INSERT INTO auth_sessions(user_id,refresh_hash,device_label,expires_at) VALUES($1,$2,'TEST',now()+interval '1 day') RETURNING id", [user, digest(token())])).rows[0].id;
    const access = token(); await db.query("INSERT INTO auth_access_tokens(token_hash,session_id,expires_at) VALUES($1,$2,now()+interval '15 minutes')", [digest(access), session]);
    if (scope) await db.query(`INSERT INTO role_bindings(user_id,role,scope_type,${scope === 'SEASON' ? 'season_id' : 'organization_id'}) VALUES($1,'ORGANIZER',$2,$3)`, [user, scope, target]);
    return access;
  }
  const call = (access, method, path, body, type = 'image/png') => fetch(base + '/api/v1/' + path, { method, body, headers: { ...(access ? { authorization: 'Bearer ' + access } : {}), ...(body ? { 'content-type': type } : {}) } });
  try {
    const otherOrg = (await db.query("INSERT INTO organizations(name) VALUES($1) RETURNING id", [`Đơn vị khác ${tag}`])).rows[0].id;
    competition = (await db.query('INSERT INTO competitions(organization_id,name,slug) VALUES($1,$2,$3) RETURNING id,slug', [id('org'), `Giải logo ${tag}`, `giai-logo-${tag}`])).rows[0];
    const owner = await actor('ORGANIZATION', id('org'));
    const season = await (await call(owner, 'POST', 'seasons', JSON.stringify({ competitionId: competition.id, name: `Mùa logo ${tag}`, format: 'LEAGUE', startAt: '2027-03-01T08:00:00+07:00', endAt: '2027-05-01T08:00:00+07:00', registrationDeadline: '2027-02-15T00:00:00+07:00' }), 'application/json')).json();
    const [stranger, foreign, seasonOnly] = [await actor(), await actor('ORGANIZATION', otherOrg), await actor('SEASON', season.id)];
    const path = `competitions/${competition.id}/logo`; const open = `public/competitions/${competition.slug}/logo`;
    const detail = async who => (await (await call(who, 'GET', `seasons/${season.id}`)).json()).competition;

    assert.equal((await call(null, 'PUT', path, png())).status, 401);
    for (const who of [stranger, foreign, seasonOnly]) { assert.equal((await call(who, 'PUT', path, png())).status, 403); assert.equal((await call(who, 'DELETE', path)).status, 403); }
    assert.equal((await call(owner, 'PUT', `competitions/${randomUUID()}/logo`, png())).status, 403);
    assert.equal((await call(owner, 'PUT', path, Buffer.from('<svg onload=alert(1)>'.repeat(9)))).status, 422);
    assert.equal((await call(owner, 'PUT', path, Buffer.alloc(301 * 1024))).status, 413);
    assert.equal((await call(owner, 'GET', `seasons/${season.id}/logo`)).status, 404);

    const version = (await (await call(owner, 'PUT', path, png({ tail: Buffer.from('hidden') }))).json()).logoVersion; assert.match(version, /^[a-f0-9]{16}$/);
    assert.deepEqual([(await detail(owner)).logoVersion, (await detail(owner)).canEditLogo, (await detail(seasonOnly)).canEditLogo], [version, true, false]);
    const managed = await call(seasonOnly, 'GET', `seasons/${season.id}/logo`); assert.equal(managed.status, 200); assert.match(managed.headers.get('cache-control'), /no-store/); assert.deepEqual(Buffer.from(await managed.arrayBuffer()), png());
    for (const who of [null, stranger, foreign]) assert.ok([401, 403].includes((await call(who, 'GET', `seasons/${season.id}/logo`)).status));
    assert.equal((await (await call(owner, 'GET', 'me/seasons')).json()).find(s => s.id === season.id).competition.logoVersion, version);

    assert.equal((await call(null, 'GET', open)).status, 404); // nothing published yet
    assert.equal((await call(owner, 'POST', `seasons/${season.id}/publication`, JSON.stringify({ public: true, expectedVersion: season.version, reason: 'Kiểm thử logo' }), 'application/json')).status, 200);
    const got = await call(null, 'GET', `${open}?v=${version}`); assert.equal(got.status, 200); assert.equal(got.headers.get('content-type'), 'image/png'); assert.equal(got.headers.get('x-content-type-options'), 'nosniff'); assert.match(got.headers.get('cache-control'), /max-age=604800/);
    assert.match((await call(null, 'GET', `${open}?v=old`)).headers.get('cache-control'), /max-age=60$/);
    const listed = (await (await call(null, 'GET', `public/seasons?competition=${competition.slug}`)).json()).items[0]; assert.equal(listed.competition.logoVersion, version);
    assert.equal((await (await call(null, 'GET', `public/seasons/${listed.slug}`)).json()).competition.logoVersion, version);

    assert.equal((await call(owner, 'PUT', path, png())).status, 200); // same picture again: no second audit row
    assert.equal((await call(owner, 'DELETE', path)).status, 200); assert.equal((await call(null, 'GET', open)).status, 404); assert.equal((await detail(owner)).logoVersion, null);
    assert.deepEqual((await db.query("SELECT action FROM audit_logs WHERE object_id::text=$1 AND action LIKE 'COMPETITION_LOGO%' ORDER BY occurred_at", [competition.id])).rows.map(r => r.action), ['COMPETITION_LOGO_SET', 'COMPETITION_LOGO_REMOVED']);
  } finally {
    if (competition) await db.query('UPDATE seasons SET is_public=false WHERE competition_id=$1', [competition.id]);
    await db.query('UPDATE role_bindings SET revoked_at=now() WHERE user_id=ANY($1::uuid[])', [users]); await db.query("UPDATE users SET status='LOCKED' WHERE id=ANY($1::uuid[])", [users]); await app.close();
  }
});
