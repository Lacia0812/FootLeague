const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { Buffer } = require('node:buffer');
const { start } = require('./fixture.cjs');

// P18a FR-11 (CSV roster import) + FR-33 (CSV/PDF export) + TC-31, on real PostgreSQL.
let f; let manager; let other; let stranger; let organizer; let team; let season; let reg; let importCsv;
const pageText = body => body.toString('latin1');

before(async () => {
  f = await start();
  const { call, ok, db } = f;
  organizer = f.org; manager = await f.actor(false); other = await f.actor(false); stranger = await f.actor(false);
  const competition = await ok(call(organizer, 'POST', 'competitions', { organizationId: f.id('org'), name: `Giải CSV ${f.tag}` }), 201);
  season = await ok(call(organizer, 'POST', 'seasons', { competitionId: competition.id, name: `Mùa CSV ${f.tag}`, format: 'LEAGUE', startAt: '2027-03-01T08:00:00+07:00', endAt: '2027-05-01T08:00:00+07:00', registrationDeadline: '2027-02-15T00:00:00+07:00' }), 201);
  await ok(call(organizer, 'PUT', `seasons/${season.id}/rules`, { rules: { ...season.rules.rules, roster: { min: 2, max: 20 }, teamCount: { min: 4, max: 12 } }, expectedVersionNo: 1, reason: 'Roster limits' }));
  const refresh = async () => ok(call(organizer, 'GET', `seasons/${season.id}`));
  await ok(call(organizer, 'POST', `seasons/${season.id}/publication`, { public: true, expectedVersion: (await refresh()).version, reason: 'Open for CSV test' }));
  await ok(call(organizer, 'POST', `seasons/${season.id}/transitions`, { to: 'REGISTRATION_OPEN', expectedVersion: (await refresh()).version, reason: 'Open registration' }));
  team = await ok(call(manager, 'POST', 'teams', { name: `Đội CSV ${f.tag}`, locality: 'Hà Nội', contactEmail: 'private-contact@example.invalid', contactPhone: '0900000001' }), 201);
  reg = await ok(call(manager, 'POST', `seasons/${season.id}/registrations`, { teamId: team.id }), 201);
  importCsv = {
    preview: (a, csv, extra = {}, id = reg.id) => call(a, 'POST', `registrations/${id}/roster-imports/preview`, { csv, ...extra }),
    commit: (a, batch, mode, id = reg.id) => call(a, 'POST', `registrations/${id}/roster-imports/${batch}/commit`, { mode }),
    players: async () => (await db.query('SELECT count(*)::int AS n FROM team_memberships WHERE team_id=$1 AND ends_at IS NULL', [team.id])).rows[0].n,
    regRow: async () => (await db.query('SELECT version,draft_roster FROM registrations WHERE id=$1', [reg.id])).rows[0],
    batches: async () => (await db.query('SELECT count(*)::int AS n FROM roster_import_batches WHERE registration_id=$1', [reg.id])).rows[0].n,
  };
});
after(async () => { await f.stop(); });

const TC31 = ['displayName,shirtNo,position,birthDate',
  'Nguyễn Văn An,9,FWD,2000-01-02',
  '"=HYPERLINK(""http://evil.example"",""x"")",10,MID,2001-02-03',
  'Trần Bình,abc,GK,2000-01-01',
  'Lê Cường,11,XX,2000-01-01',
  'Phạm Dũng,9,DEF,1999-03-04',
  'Đỗ Em,12,,31/12/1998',
  'Hồ Giang,13,GK,2999-01-01'].join('\n');

test('FR-11 / TC-31: preview reports per-row errors, neutralises formulas and persists only the batch', async () => {
  const before = { players: await importCsv.players(), reg: await importCsv.regRow() };
  const r = await f.ok(importCsv.preview(manager, '﻿' + TC31, { fileName: 'doi.csv', contentType: 'text/csv; charset=utf-8' }), 201);
  assert.match(r.batchId, /^[0-9a-f-]{36}$/); assert.match(r.contentHash, /^[0-9a-f]{64}$/); assert.equal(r.registrationVersion, before.reg.version);
  assert.deepEqual({ total: r.summary.total, valid: r.summary.valid, invalid: r.summary.invalid }, { total: 7, valid: 3, invalid: 4 });
  const byLine = Object.fromEntries(r.rows.map(x => [x.line, x]));
  assert.equal(byLine[2].status, 'VALID'); assert.equal(byLine[2].values.displayName, 'Nguyễn Văn An');
  // formula cell: kept inert (leading apostrophe) and reported as a warning
  assert.equal(byLine[3].status, 'VALID'); assert.ok(byLine[3].values.displayName.startsWith("'=HYPERLINK("), byLine[3].values.displayName);
  assert.deepEqual(byLine[3].warnings.map(w => w.code), ['FORMULA_NEUTRALISED']);
  assert.equal(byLine[4].errors[0].code, 'SHIRT_INVALID'); assert.ok(byLine[4].errors[0].messageVi && byLine[4].errors[0].message);
  assert.equal(byLine[5].errors[0].code, 'POSITION_INVALID');
  assert.equal(byLine[6].errors[0].code, 'DUPLICATE_SHIRT_IN_FILE');
  assert.equal(byLine[7].status, 'VALID'); assert.equal(byLine[7].values.birthDate, '1998-12-31'); // DD/MM/YYYY normalised
  assert.equal(byLine[8].errors[0].code, 'BIRTH_DATE_INVALID');
  // preview wrote nothing but the batch record
  assert.equal(await importCsv.players(), before.players); assert.deepEqual(await importCsv.regRow(), before.reg);
  assert.equal((await f.db.query("SELECT count(*)::int AS n FROM audit_logs WHERE action='ROSTER_IMPORT_COMMITTED' AND object_id=$1", [reg.id])).rows[0].n, 0);
  f.batchTC31 = r;
});

test('FR-11: ALL_OR_NOTHING with an invalid row writes nothing (422 lists rows); VALID_ONLY commits atomically and idempotently', async () => {
  const batch = f.batchTC31; const before = { players: await importCsv.players(), reg: await importCsv.regRow() };
  const rejected = await importCsv.commit(manager, batch.batchId, 'ALL_OR_NOTHING');
  assert.equal(rejected.status, 422); assert.equal(rejected.body.code, 'IMPORT_HAS_INVALID_ROWS');
  assert.deepEqual(rejected.body.rows.map(x => x.line), [4, 5, 6, 8]); assert.ok(Object.keys(rejected.body.fieldErrors).every(k => /^rows\.\d+$/.test(k)));
  assert.equal(await importCsv.players(), before.players); assert.deepEqual(await importCsv.regRow(), before.reg);
  assert.equal((await f.db.query('SELECT status FROM roster_import_batches WHERE id=$1', [batch.batchId])).rows[0].status, 'PREVIEWED');

  assert.equal((await importCsv.commit(manager, batch.batchId, 'WHATEVER')).status, 422);
  const done = await f.ok(importCsv.commit(manager, batch.batchId, 'VALID_ONLY'));
  assert.deepEqual({ written: done.written, skipped: done.skipped, created: done.createdPlayers, size: done.rosterSize, replayed: done.replayed }, { written: 3, skipped: 4, created: 3, size: 3, replayed: false });
  const afterRow = await importCsv.regRow(); assert.equal(afterRow.draft_roster.length, 3); assert.deepEqual(afterRow.draft_roster.map(x => x.shirtNo).sort((a, b) => a - b), [9, 10, 12]);
  assert.equal(await importCsv.players(), before.players + 3);
  const stored = (await f.db.query("SELECT p.display_name,v.birth_date::text AS birth FROM players p JOIN player_private_profiles v ON v.player_id=p.id JOIN team_memberships m ON m.player_id=p.id WHERE m.team_id=$1 AND p.display_name LIKE $2", [team.id, "'=%"])).rows;
  assert.equal(stored.length, 1); assert.ok(stored[0].display_name.startsWith("'=HYPERLINK")); // never stored as a live formula
  assert.equal((await f.db.query("SELECT count(*)::int AS n FROM audit_logs WHERE action='ROSTER_IMPORT_COMMITTED' AND object_id=$1", [reg.id])).rows[0].n, 1);

  // idempotent replay: same stored result, no duplicate players/rows/audit
  const replay = await f.ok(importCsv.commit(manager, batch.batchId, 'VALID_ONLY'));
  assert.equal(replay.replayed, true); assert.equal(replay.written, 3); assert.equal(await importCsv.players(), before.players + 3); assert.deepEqual((await importCsv.regRow()).draft_roster, afterRow.draft_roster);
  assert.equal((await importCsv.commit(manager, batch.batchId, 'ALL_OR_NOTHING')).body.code, 'IMPORT_ALREADY_COMMITTED');
  assert.equal((await f.db.query("SELECT count(*)::int AS n FROM audit_logs WHERE action='ROSTER_IMPORT_COMMITTED' AND object_id=$1", [reg.id])).rows[0].n, 1);
  // the draft roster is the real roster: the existing save/submit flow accepts it as is
  const saved = await f.ok(f.call(manager, 'PUT', `registrations/${reg.id}/roster`, { items: afterRow.draft_roster, expectedVersion: afterRow.version }));
  assert.equal(saved.items.length, 3);
});

test('FR-11: duplicates against the draft roster are errors; stale roster blocks commit; concurrent commits write once', async () => {
  const again = await f.ok(importCsv.preview(manager, 'displayName,shirtNo\nNguyễn Văn An,15\nVõ Thanh,9\nLê Khoa,16'), 201);
  // An matches no existing player (no birth date given) => new player + warning; shirt 9 is already in the roster
  const byLine = Object.fromEntries(again.rows.map(x => [x.line, x]));
  assert.equal(byLine[2].status, 'VALID'); assert.deepEqual(byLine[2].warnings.map(w => w.code), ['NAME_EXISTS_IN_TEAM']);
  assert.equal(byLine[3].errors[0].code, 'SHIRT_TAKEN_IN_ROSTER');
  const dup = await f.ok(importCsv.preview(manager, 'displayName,shirtNo,birthDate\nNguyễn Văn An,30,2000-01-02\nTrần Hai,31,1999-09-09\ntran hai,32,1999-09-09'), 201);
  const d = Object.fromEntries(dup.rows.map(x => [x.line, x]));
  assert.equal(d[2].errors[0].code, 'ALREADY_IN_ROSTER'); assert.equal(d[3].status, 'VALID'); assert.equal(d[4].errors[0].code, 'DUPLICATE_PLAYER_IN_FILE'); // accent/case-insensitive duplicate inside the file

  // stale: the roster changes after the preview
  const cur = await importCsv.regRow();
  await f.ok(f.call(manager, 'PUT', `registrations/${reg.id}/roster`, { items: cur.draft_roster, expectedVersion: cur.version }));
  const playersBefore = await importCsv.players();
  const stale = await importCsv.commit(manager, again.batchId, 'VALID_ONLY'); assert.equal(stale.status, 409); assert.equal(stale.body.code, 'ROSTER_STALE');
  assert.equal(await importCsv.players(), playersBefore);

  // two concurrent commits of one fresh batch: exactly one write, both answers identical
  const fresh = await f.ok(importCsv.preview(manager, 'displayName,shirtNo,position\nLê Khoa,16,GK\nBùi Long,17,DEF'), 201);
  const before = await importCsv.players();
  const [a, b] = await Promise.all([importCsv.commit(manager, fresh.batchId, 'ALL_OR_NOTHING'), importCsv.commit(manager, fresh.batchId, 'ALL_OR_NOTHING')]);
  assert.equal(a.status, 200, JSON.stringify(a.body)); assert.equal(b.status, 200, JSON.stringify(b.body));
  assert.equal([a.body, b.body].filter(x => x.replayed === false).length, 1); assert.equal(a.body.written, 2);
  assert.equal(await importCsv.players(), before + 2);
  assert.equal((await importCsv.regRow()).draft_roster.length, 5);
});

test('FR-11: file safety — executable/binary/oversize/type/header/row-count rejected without creating a batch', async () => {
  const n = await importCsv.batches(); const head = 'displayName,shirtNo\n';
  const reject = async (csv, status, code, extra = {}) => { const r = await importCsv.preview(manager, csv, extra); assert.equal(r.status, status, `${code}: ${JSON.stringify(r.body)}`); assert.equal(r.body.code, code); };
  await reject('MZ\u0090\u0000\u0003' + head, 422, 'BINARY_CONTENT');
  await reject('\u007fELF' + head, 422, 'BINARY_CONTENT');
  await reject('PK\u0003\u0004' + head, 422, 'BINARY_CONTENT');
  await reject('%PDF-1.4\n' + head, 422, 'BINARY_CONTENT');
  await reject('#!/bin/sh\n' + head, 422, 'BINARY_CONTENT');
  await reject(head + 'Nguyễn A\u0000,5', 422, 'BINARY_CONTENT');
  await reject(head + 'Nguyễn Văn,5', 415, 'UNSUPPORTED_FILE_TYPE', { fileName: 'players.exe' });
  await reject(head + 'Nguyễn Văn,5', 415, 'UNSUPPORTED_FILE_TYPE', { contentType: 'application/x-msdownload' });
  await reject(head + 'Nguyễn Văn,5\n'.repeat(5000), 413, 'FILE_TOO_LARGE');
  await reject('', 422, 'EMPTY_FILE'); await reject(head, 422, 'EMPTY_FILE');
  await reject('name,shirt,password\nA B,5,x', 422, 'INVALID_CSV_HEADER'); await reject('name\nA B', 422, 'INVALID_CSV_HEADER'); await reject('name,name,shirt\nA,B,5', 422, 'INVALID_CSV_HEADER');
  await reject(head + Array.from({ length: 101 }, (_, i) => `Cầu thủ ${i},${(i % 99) + 1}`).join('\n'), 422, 'TOO_MANY_ROWS');
  await reject(head + '"unterminated,5', 422, 'MALFORMED_CSV');
  // lone surrogates / NUL or control characters in the file name used to reach PostgreSQL and surface as 500 (22P02 / 22021)
  await reject(head + 'AB\ud800CD,5\n', 422, 'INVALID_ENCODING'); await reject(head + 'AB\udc00CD,5\n', 422, 'INVALID_ENCODING');
  await reject(head + 'ABCD,5\n', 415, 'UNSUPPORTED_FILE_TYPE', { fileName: 'a\u0000b.csv' });
  await reject(head + 'ABCD,5\n', 415, 'UNSUPPORTED_FILE_TYPE', { fileName: 'a\nb.csv' });
  await reject(head + 'ABCD,5\n', 415, 'UNSUPPORTED_FILE_TYPE', { fileName: 'a\ud800b.csv' });
  const huge = await fetch(f.base + `/api/v1/registrations/${reg.id}/roster-imports/preview`, { method: 'POST', headers: { 'content-type': 'application/json', authorization: 'Bearer ' + manager.access }, body: JSON.stringify({ csv: head + 'x'.repeat(300_000) }) });
  assert.equal(huge.status, 413);
  assert.equal(await importCsv.batches(), n);
  // semicolon delimiter, BOM, header aliases (Vietnamese) all work; extra whitespace and quoted separators survive
  const ok = await f.ok(importCsv.preview(manager, '﻿họ tên;số áo;vị trí\n"Trương, Văn Hùng";40;gk\n'), 201);
  assert.equal(ok.delimiter, ';'); assert.deepEqual(ok.rows[0].values, { displayName: 'Trương, Văn Hùng', shirtNo: 40, position: 'GK', birthDate: null });
});

test('FR-11: only the registration manager can import; others get 403 without learning whether the id exists', async () => {
  const csv = 'displayName,shirtNo\nQuyền Test,50';
  const prev = await f.ok(importCsv.preview(manager, csv), 201);
  for (const [who, label] of [[stranger, 'stranger'], [other, 'other team manager'], [organizer, 'organizer']]) {
    const p = await importCsv.preview(who, csv); assert.equal(p.status, 403, label);
    const c = await importCsv.commit(who, prev.batchId, 'VALID_ONLY'); assert.equal(c.status, 403, label);
  }
  assert.equal((await importCsv.preview(manager, csv, {}, randomUUID())).status, 403); // unknown registration = same answer
  const anon = await fetch(f.base + `/api/v1/registrations/${reg.id}/roster-imports/preview`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ csv }) });
  assert.equal(anon.status, 401);
  // another manager's registration cannot use this manager's batch id
  const otherTeam = await f.ok(f.call(other, 'POST', 'teams', { name: `Đội Khác ${f.tag}` }), 201);
  const otherReg = await f.ok(f.call(other, 'POST', `seasons/${season.id}/registrations`, { teamId: otherTeam.id }), 201);
  assert.equal((await importCsv.commit(other, prev.batchId, 'VALID_ONLY', otherReg.id)).status, 403);
  assert.equal((await importCsv.commit(manager, prev.batchId, 'VALID_ONLY', otherReg.id)).status, 403);
  // a withdrawn (non-editable) registration refuses imports
  const w = await f.ok(f.call(other, 'POST', `registrations/${otherReg.id}/withdraw`, { expectedVersion: otherReg.version, reason: 'Rút hồ sơ test' }));
  assert.equal(w.status, 'WITHDRAWN'); assert.equal((await importCsv.preview(other, csv, {}, otherReg.id)).body.code, 'REGISTRATION_LOCKED');
});

// ---------------------------------------------------------------------------------------------------------------------------------------------
// FR-33 exports
// ---------------------------------------------------------------------------------------------------------------------------------------------
async function raw(a, path) {
  const r = await fetch(f.base + '/api/v1/' + path, { headers: a ? { authorization: 'Bearer ' + a.access } : {} });
  return { status: r.status, headers: r.headers, buf: Buffer.from(await r.arrayBuffer()) };
}
const csvText = r => r.buf.toString('utf8');

test('FR-33 / TC-31: schedule, team list and match report export with header block, official-vs-provisional and scoped access', async () => {
  const { call, ok, db } = f; const ORG = f.id('org');
  const s = await f.season(4); await db.query('UPDATE seasons SET is_public=true WHERE id=$1', [s.id]);
  const venue = await ok(call(organizer, 'POST', `organizations/${ORG}/venues`, { name: `Sân Xuất ${f.tag}`, pitches: ['=Sân 1', '@Sân 2'] }), 201); // organizer-typed pitch names that look like formulas
  const mkRef = async () => { const email = `ref-${randomUUID()}@example.invalid`; const u = (await db.query("INSERT INTO users(email_normalized,display_name,status,email_verified_at) VALUES($1,'Synthetic Referee','ACTIVE',now()) RETURNING id", [email])).rows[0].id; f.users.push(u); return email; };
  const crew = await ok(call(organizer, 'POST', `organizations/${ORG}/referee-teams`, { name: `Tổ Xuất ${f.tag}`, refereeEmails: [await mkRef(), await mkRef()] }), 201);
  const v1 = await ok(call(organizer, 'POST', `seasons/${s.id}/schedules`, { reason: 'Lịch xuất' }), 201);
  await ok(call(organizer, 'POST', `seasons/${s.id}/schedules/${v1.id}/auto`, { days: 60, pitchIds: venue.pitches.map(p => p.id), refereeTeamIds: [crew.id] }));

  // unpublished schedule: organizer may export (marked as draft), the public may not
  const draft = await raw(organizer, `seasons/${s.id}/export/schedule?format=csv`); assert.equal(draft.status, 200);
  assert.match(draft.headers.get('content-type'), /^text\/csv/); assert.match(draft.headers.get('content-disposition'), /^attachment; filename="footleague-[a-z0-9-]+-schedule-\d{8}\.csv"$/); assert.equal(draft.headers.get('cache-control'), 'no-store');
  const dt = csvText(draft); assert.equal(dt.charCodeAt(0), 0xfeff); assert.match(dt, /NHÁP \/ TẠM THỜI/); assert.match(dt, /Thời điểm xuất,/); assert.match(dt, /Lịch phiên bản 1/); assert.match(dt, /Phạm vi,Riêng tư/);
  assert.equal((await raw(null, `public/seasons/${s.slug}/export/schedule`)).status, 404);

  // spectator / stranger / anonymous on private exports
  for (const path of [`seasons/${s.id}/export/schedule`, `seasons/${s.id}/export/teams`, `seasons/${s.id}/export/teams?detail=players`, `seasons/${s.id}/export/matches/${randomUUID()}/report`]) {
    assert.equal((await raw(stranger, path)).status, 403, path); assert.equal((await raw(null, path)).status, 401, path);
  }
  assert.equal((await raw(manager, `seasons/${s.id}/export/teams?detail=players`)).status, 403); // a team manager is not the organizer

  await ok(call(organizer, 'POST', `seasons/${s.id}/schedules/${v1.id}/validate`, {}));
  await ok(call(organizer, 'POST', `seasons/${s.id}/schedules/${v1.id}/publish`, { reason: 'Công bố lịch' }));
  const pub = await raw(null, `public/seasons/${s.slug}/export/schedule?format=csv`); assert.equal(pub.status, 200); const pt = csvText(pub);
  assert.match(pt, /CHÍNH THỨC \(đã công bố\)/); assert.match(pt, /Phạm vi,Công khai/); assert.equal(pub.headers.get('cache-control'), 'public, max-age=30');
  assert.ok(!pt.includes('Tổ trọng tài') && !pt.includes(`Tổ Xuất ${f.tag}`), 'public schedule must not list referee crews');
  assert.equal(pt.split('\r\n').filter(l => /^\d+,/.test(l)).length, 12); // 4 teams, single round robin
  assert.ok(pt.includes("'=Sân 1") || pt.includes("'@Sân 2"), 'formula-looking pitch names are neutralised'); assert.ok(!/(^|,|\r\n)[=@]S/.test(pt), 'no cell may start with = or @');
  const priv = csvText(await raw(organizer, `seasons/${s.id}/export/schedule`)); assert.match(priv, /Tổ trọng tài/); assert.match(priv, /CHÍNH THỨC \(đã công bố\)/);

  // team list: public = names only; private = contacts and birth dates
  const pteams = csvText(await raw(null, `public/seasons/${s.slug}/export/teams`)); assert.match(pteams, new RegExp(`Đội 1 ${f.tag}`)); assert.match(pteams, /CHÍNH THỨC \(danh sách đã khóa\)/);
  assert.ok(!/@|Ngày sinh|Email/.test(pteams), 'public team list has no contact data');
  await db.query("INSERT INTO team_private_contacts(team_id,email,phone) SELECT team_id,'ban-to-chuc@example.invalid','+84911222333' FROM season_teams WHERE id=$1 ON CONFLICT(team_id) DO UPDATE SET email=excluded.email,phone=excluded.phone", [s.teams[1].id]);
  await db.query("INSERT INTO registrations(season_id,team_id,submitted_by,status,submission_version) SELECT season_id,team_id,$2,'APPROVED',1 FROM season_teams WHERE id=$1", [s.teams[1].id, f.users[0]]);
  const rteams = csvText(await raw(organizer, `seasons/${s.id}/export/teams`)); assert.match(rteams, /ban-to-chuc@example\.invalid/); assert.ok(rteams.includes("'+84911222333"), 'phone starting with + is neutralised'); assert.match(rteams, /Email liên hệ/); assert.match(rteams, /Số cầu thủ/);
  await db.query("UPDATE player_private_profiles SET birth_date='2001-02-03' WHERE player_id IN (SELECT player_id FROM season_players WHERE season_team_id=$1 AND shirt_no=1)", [s.teams[1].id]);
  const plist = csvText(await raw(organizer, `seasons/${s.id}/export/teams?detail=players`)); assert.match(plist, /Ngày sinh/); assert.match(plist, /Cầu thủ 2\.1/);

  // match report: provisional (private only) vs confirmed (public)
  const ref = await f.actor(false);
  const play = async (m, home, away) => {
    await f.submitBoth(s, m); const H = s.byId.get(m.home).players; const A = s.byId.get(m.away).players;
    await db.query("INSERT INTO role_bindings(user_id,role,scope_type,match_id) VALUES($1,'REFEREE','MATCH',$2) ON CONFLICT DO NOTHING", [ref.user, m.id]);
    const v = async () => (await ok(call(ref, 'GET', `matches/${m.id}/live`))).liveVersion;
    const c = async (command) => ok(call(ref, 'POST', `matches/${m.id}/commands`, { command, expectedLiveVersion: await v() }));
    const ev = body => ok(call(ref, 'POST', `matches/${m.id}/events`, { clientEventId: randomUUID(), ...body }), 201);
    await c('KICK_OFF');
    for (let i = 0; i < home; i++) await ev({ type: 'GOAL', seasonPlayerId: H[8 + i], relatedPlayerId: H[1], minute: 10 + i });
    for (let i = 0; i < away; i++) await ev({ type: 'GOAL', seasonPlayerId: A[8 + i], minute: 20 + i });
    await c('END_FIRST_HALF'); await c('START_SECOND_HALF'); await c('END_REGULAR_TIME');
    return (await ok(call(ref, 'POST', `matches/${m.id}/report`, { expectedLiveVersion: await v(), notes: 'Ghi chú nội bộ ' + f.tag }), 201)).reportId;
  };
  const m1 = await f.matchOf(s); const report = await play(m1, 2, 1);
  assert.equal((await raw(null, `public/seasons/${s.slug}/export/matches/${m1.id}/report`)).status, 404); // provisional is never public
  const prov = csvText(await raw(organizer, `seasons/${s.id}/export/matches/${m1.id}/report`)); assert.match(prov, /TẠM THỜI \(chưa xác nhận\)/); assert.match(prov, new RegExp('Ghi chú nội bộ ' + f.tag)); assert.match(prov, /Bàn thắng/);
  await ok(call(organizer, 'POST', `matches/${m1.id}/confirm`, { reportId: report, reason: 'Duyệt biên bản' }));
  const off = await raw(null, `public/seasons/${s.slug}/export/matches/${m1.id}/report?format=csv`); assert.equal(off.status, 200); const ot = csvText(off);
  assert.match(ot, /CHÍNH THỨC \(đã xác nhận\)/); assert.match(ot, /Kết quả phiên bản 1/); assert.match(ot, /Kết quả 90 phút,2 - 1/); assert.match(ot, /Kiến tạo|Bàn thắng/);
  assert.ok(!ot.includes('Ghi chú nội bộ'), 'public report omits internal referee notes');
  assert.equal((await raw(null, `public/seasons/${s.slug}/export/matches/${randomUUID()}/report`)).status, 404);
  const m2 = await f.matchOf(s, `AND m.id<>'${m1.id}'`); assert.equal((await raw(null, `public/seasons/${s.slug}/export/matches/${m2.id}/report`)).status, 404); // scheduled, not confirmed

  // PDF: valid file, correct headers, embedded Vietnamese-capable font
  for (const [path, who] of [[`public/seasons/${s.slug}/export/schedule?format=pdf`, null], [`seasons/${s.id}/export/teams?format=pdf&detail=players`, organizer], [`public/seasons/${s.slug}/export/matches/${m1.id}/report?format=pdf`, null]]) {
    const pdf = await raw(who, path); assert.equal(pdf.status, 200, path); assert.equal(pdf.headers.get('content-type'), 'application/pdf'); assert.match(pdf.headers.get('content-disposition'), /\.pdf"$/);
    const body = pageText(pdf.buf); assert.ok(body.startsWith('%PDF-'), 'starts with %PDF'); assert.match(body.slice(-16), /%%EOF/); assert.ok(pdf.buf.length > 4000, 'non-trivial size');
    assert.match(body, /\/Type \/Page\b/); assert.match(body, /DejaVuSans/); // embedded font, not Helvetica (no Vietnamese glyphs)
  }
  assert.equal((await raw(organizer, `seasons/${s.id}/export/schedule?format=docx`)).status, 422);
  assert.equal((await raw(organizer, `seasons/${s.id}/export/teams?detail=secrets`)).status, 422);
  assert.equal((await raw(organizer, `seasons/${randomUUID()}/export/schedule`)).status, 403);
  // private exports are audited
  assert.ok((await db.query("SELECT count(*)::int AS n FROM audit_logs WHERE action='DATA_EXPORTED' AND object_id=$1", [s.id])).rows[0].n >= 4);
});

test('FR-33: CSV cell rules (quoting, formulas, BOM) are exact', async () => {
  const { renderCsv, csvCell } = require('../dist/exports/render');
  for (const c of ['=1+1', '+7', '-2', '@SUM(A1)', '\tx', '\rx', ' =1+1']) assert.ok(csvCell(c).replace(/^"/, '').startsWith("'"), JSON.stringify(c));
  assert.equal(csvCell(-3), '-3'); assert.equal(csvCell('a,b'), '"a,b"'); assert.equal(csvCell('say "hi"'), '"say ""hi"""'); assert.equal(csvCell('dòng\n2'), '"dòng\n2"'); assert.equal(csvCell(null), '');
  const buf = renderCsv({ title: 'Tiêu đề', meta: [['Mùa', 'Ơ']], sections: [{ columns: ['A'], rows: [['=2+2']] }] });
  assert.deepEqual([...buf.subarray(0, 3)], [0xef, 0xbb, 0xbf]); assert.equal(buf.toString('utf8'), "﻿Tiêu đề\r\nMùa,Ơ\r\n\r\nA\r\n'=2+2\r\n");
});
