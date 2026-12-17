const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const fs = require('node:fs'); const path = require('node:path');
const { start } = require('./fixture.cjs');
const { FEATURE_SPEC, FEATURE_SPEC_HASH, featuresAt, softmax, basisPoints, exactProbabilities, specHash } = require('../dist/prediction/features');
const { loadHistory } = require('../dist/prediction/history');
const { predictionSettings } = require('../dist/config');
const { exportDataset } = require('../../../scripts/p19-export-dataset.cjs');

const predictor = path.join(__dirname, '../../../workers/predictor');
const fixture = JSON.parse(fs.readFileSync(path.join(predictor, 'fixtures/parity_fixture.json'), 'utf8'));
const specFile = JSON.parse(fs.readFileSync(path.join(predictor, 'feature_spec.json'), 'utf8'));
const near = (a, b, msg) => assert.ok(Math.abs(a - b) < 1e-9, `${msg}: ${a} vs ${b}`);
const ENV = ['PREDICTION_ENABLED', 'PREDICTION_MIN_MATCHES', 'PREDICTION_MIN_PER_CLASS'];

test('EX-08 parity: the TypeScript feature/probability implementation reproduces the Python fixture; the spec is shared; no leakage', () => {
  assert.deepEqual(FEATURE_SPEC, specFile, 'embedded spec must equal workers/predictor/feature_spec.json');
  assert.equal(FEATURE_SPEC_HASH, fixture.featureSpecSha256); assert.equal(specHash(specFile), fixture.featureSpecSha256);
  assert.deepEqual(fixture.featureNames, FEATURE_SPEC.features);
  for (const t of fixture.targets) {
    const x = featuresAt(fixture.history, t.home, t.away, t.kickoffMs, t.homeAdv);
    assert.equal(x.length, t.features.length);
    x.forEach((v, i) => near(v, t.features[i], `${t.home}-${t.away} ${FEATURE_SPEC.features[i]}`));
    const p = softmax(fixture.coefficients, x); p.forEach((v, i) => near(v, t.probabilities[i], 'probability'));
    const bp = basisPoints(p); assert.deepEqual(bp, t.basisPoints); assert.equal(bp.reduce((s, v) => s + v, 0), 10000);
    const e = exactProbabilities(bp); assert.equal(e.home + e.draw + e.away, 1);
    // leakage: any change to matches kicking off at/after t (scores, teams, order) leaves the features untouched
    const future = fixture.history.map(m => m.kickoffMs >= t.kickoffMs ? { ...m, homeGoals: 9, awayGoals: 0, home: m.away, away: m.home } : m).reverse();
    assert.deepEqual(featuresAt(future, t.home, t.away, t.kickoffMs, t.homeAdv), x);
    assert.deepEqual(featuresAt(fixture.history.filter(m => m.kickoffMs < t.kickoffMs), t.home, t.away, t.kickoffMs, t.homeAdv), x);
  }
  assert.equal(fixture.targets[2].homeAdv, 0); assert.equal(featuresAt(fixture.history, 'x', 'y', 9e15, 0)[1], 0);
});

test('EX-08 exact probability sums: every basis-point triple (sampled densely) renders as home+draw+away === 1', () => {
  for (let a = 0; a <= 10000; a += 7) for (let b = 0; a + b <= 10000; b += 11) { const e = exactProbabilities([a, b, 10000 - a - b]); assert.equal(e.home + e.draw + e.away, 1); assert.ok(e.home >= 0 && e.draw >= 0 && e.away >= 0 && Math.abs(e.away - (10000 - a - b) / 1e4) < 1e-12); }
  assert.deepEqual(basisPoints([1 / 3, 1 / 3, 1 / 3]), [3334, 3333, 3333]);
});

test('EX-08 prediction API: flag, insufficient-data UX payload, admin registry authorization, activation guards, parity on real DB history, and zero write-back to official tables (real PostgreSQL)', async () => {
  const saved = Object.fromEntries(ENV.map(k => [k, process.env[k]])); for (const k of ENV) delete process.env[k];
  const f = await start(); const { db, call, ok } = f; let flaggedSeason = null;
  try {
    // ---------- fixture: one public LEAGUE season, 8 confirmed historical matches, 1 upcoming match with a published future kickoff ----------
    const s = await f.season(4); await db.query('UPDATE seasons SET is_public=true WHERE id=$1', [s.id]);
    const all = (await db.query('SELECT id FROM matches WHERE season_id=$1 ORDER BY round_no,id', [s.id])).rows.map(r => r.id); assert.ok(all.length >= 10);
    const confirm = async (matchId, seasonId, rh, ra, startedAt, extra = {}) => {
      const rep = (await db.query("INSERT INTO match_reports(match_id,version_no,submitted_by,body,event_revision_hash,status) VALUES($1,1,$2,'{}','t','APPROVED') RETURNING id", [matchId, f.org.user])).rows[0].id;
      const rev = (await db.query(`INSERT INTO result_revisions(match_id,season_id,version_no,report_id,regular_home,regular_away,extra_home,extra_away,shootout_home,shootout_away,decision_home,decision_away,outcome_type,source_event_revision,approver_id,reason,published_revision)
        VALUES($1,$2,1,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,'t',$13,'test',0) RETURNING id`, [matchId, seasonId, rep, rh, ra, extra.eh ?? 0, extra.ea ?? 0, extra.sh ?? null, extra.sa ?? null, extra.dh ?? null, extra.da ?? null, extra.type ?? 'PLAYED', f.org.user])).rows[0].id;
      await db.query("UPDATE matches SET status='CONFIRMED',actual_started_at=$2,confirmed_revision_id=$3 WHERE id=$1", [matchId, startedAt, rev]);
    };
    const day = n => new Date(Date.now() - n * 86_400_000).toISOString();
    const scores = [[2, 0], [1, 1], [0, 2], [3, 1], [1, 1], [0, 1], [2, 2], [1, 0]];
    for (let i = 0; i < scores.length; i++) await confirm(all[i], s.id, scores[i][0], scores[i][1], day(40 - i * 3));
    const target = all[8]; const later = all[9]; const adminMatch = all[10]; const extraMatch = all[11];
    // a match decided on penalties after a 1-1 draw: the 90-minute label is DRAW, extra time/shootout never reach the dataset
    await confirm(extraMatch, s.id, 1, 1, day(3), { eh: 1, ea: 0, sh: 4, sa: 2 });
    // an administrative decision (forfeit) is not a played match
    await confirm(adminMatch, s.id, 0, 0, day(2), { type: 'ADMINISTRATIVE', dh: 3, da: 0 });
    const pitch = await (async () => { const v = (await db.query("INSERT INTO venues(organization_id,name) VALUES($1,$2) RETURNING id", [f.id('org'), `Sân P19 ${f.tag}`])).rows[0].id; return (await db.query('INSERT INTO pitches(venue_id,name) VALUES($1,$2) RETURNING id', [v, 'S1'])).rows[0].id; })();
    const ref = (await db.query('INSERT INTO referee_teams(organization_id,name) VALUES($1,$2) RETURNING id', [f.id('org'), `Tổ P19 ${f.tag}`])).rows[0].id;
    const ver = (await db.query("INSERT INTO schedule_versions(season_id,version_no,input_hash) VALUES($1,1,'p19') RETURNING id", [s.id])).rows[0].id;
    const kickoff = Date.now() + 3 * 86_400_000;
    const assign = (m, at) => db.query('INSERT INTO schedule_assignments(schedule_version_id,season_id,match_id,starts_at,ends_at,pitch_id,referee_team_id) VALUES($1,$2,$3,$4,$5,$6,$7)', [ver, s.id, m, new Date(at).toISOString(), new Date(at + 6_000_000).toISOString(), pitch, ref]);
    await assign(target, kickoff); await assign(later, kickoff + 3_600_000);
    await db.query("UPDATE schedule_versions SET status='PUBLISHED',published_at=now() WHERE id=$1", [ver]); await db.query('UPDATE seasons SET published_schedule_id=$2 WHERE id=$1', [s.id, ver]);
    await db.query("UPDATE matches SET status='SCHEDULED' WHERE id=ANY($1::uuid[])", [[target, later]]);
    const pred = id => call(null, 'GET', `public/matches/${id}/prediction`);

    // ---------- dataset rules: PLAYED only, 90-minute labels, synthetic seasons excluded ----------
    const hist = await loadHistory(db); const mine = new Map(hist.filter(h => all.includes(h.matchId)).map(h => [h.matchId, h]));
    assert.equal(mine.size, 9); assert.ok(!mine.has(adminMatch), 'administrative decisions are not historical played matches');
    assert.deepEqual([mine.get(extraMatch).homeGoals, mine.get(extraMatch).awayGoals], [1, 1], 'label from the 90-minute score, not extra time/shootout');
    assert.equal(mine.get(all[0]).homeAdv, false, 'league slot alone does not prove venue advantage');
    const s2 = await f.season(4); const synthMatch = (await db.query('SELECT id FROM matches WHERE season_id=$1 LIMIT 1', [s2.id])).rows[0].id; await confirm(synthMatch, s2.id, 1, 0, day(1));
    assert.ok((await loadHistory(db)).some(h => h.matchId === synthMatch)); await db.query('UPDATE seasons SET synthetic=true WHERE id=$1', [s2.id]); flaggedSeason = s2.id;
    assert.ok(!(await loadHistory(db)).some(h => h.matchId === synthMatch), 'matches of synthetic seasons are excluded');
    // the export script returns exactly the matches the API uses
    const exported = await exportDataset(db); const apiIds = (await loadHistory(db)).map(h => h.matchId).sort();
    assert.deepEqual(exported.matches.map(m => m.matchId).sort(), apiIds); assert.equal(exported.provenance.source, 'REAL_OFFICIAL'); assert.ok(exported.provenance.excludedAdministrative >= 1);

    await db.query('UPDATE seasons SET is_public=false WHERE id=$1', [s.id]); assert.equal((await pred(target)).status, 404, 'private seasons are not exposed'); await db.query('UPDATE seasons SET is_public=true WHERE id=$1', [s.id]);

    // ---------- snapshot of every official table touched by results/standings/qualification/schedule (before any prediction) ----------
    const official = async () => (await db.query(`SELECT
      (SELECT md5(coalesce(string_agg(x::text,'|' ORDER BY x::text),'')) FROM matches x WHERE season_id=$1) AS matches,
      (SELECT md5(coalesce(string_agg(x::text,'|' ORDER BY x::text),'')) FROM match_slots x WHERE season_id=$1) AS slots,
      (SELECT md5(coalesce(string_agg(x::text,'|' ORDER BY x::text),'')) FROM result_revisions x WHERE season_id=$1) AS results,
      (SELECT md5(coalesce(string_agg(x::text,'|' ORDER BY x::text),'')) FROM standings_snapshots x WHERE season_id=$1) AS standings,
      (SELECT md5(coalesce(string_agg(x::text,'|' ORDER BY x::text),'')) FROM bracket_edges x WHERE season_id=$1) AS bracket,
      (SELECT md5(coalesce(string_agg(x::text,'|' ORDER BY x::text),'')) FROM schedule_assignments x WHERE season_id=$1) AS schedule,
      (SELECT md5(coalesce(string_agg(x::text,'|' ORDER BY x::text),'')) FROM seasons x WHERE id=$1) AS season`, [s.id])).rows[0];
    const before = await official();

    // ---------- 1) flag OFF (default): never a prediction ----------
    const off = await ok(pred(target)); assert.equal(off.available, false); assert.equal(off.reason, 'FEATURE_DISABLED'); assert.equal(off.message, 'Chưa đủ dữ liệu để dự đoán'); assert.ok(!('probabilities' in off));
    assert.equal(predictionSettings({}).enabled, false); assert.equal(predictionSettings({ NODE_ENV: 'production', PREDICTION_MIN_MATCHES: '2', PREDICTION_MIN_PER_CLASS: '1' }).minMatches, 1000);

    // ---------- 2) flag ON with the SRS thresholds: insufficient-data payload ----------
    process.env.PREDICTION_ENABLED = 'true';
    const ins = await ok(pred(target)); assert.equal(ins.available, false); assert.equal(ins.reason, 'INSUFFICIENT_DATA');
    assert.deepEqual(ins.required, { minMatches: 1000, minPerClass: 100 }); assert.ok(ins.counts.total >= 9 && ins.counts.total < 1000);
    assert.equal(ins.counts.HOME + ins.counts.DRAW + ins.counts.AWAY, ins.counts.total); assert.equal(ins.message, 'Chưa đủ dữ liệu để dự đoán'); assert.equal(ins.disclaimer, 'Chỉ mang tính tham khảo');
    assert.equal((await call(null, 'GET', `public/matches/${randomUUID()}/prediction`)).status, 404);
    assert.ok([400, 422].includes((await call(null, 'GET', 'public/matches/not-a-uuid/prediction')).status));

    // ---------- 3) admin registry: authorization ----------
    const admin = await f.actor(false); await db.query("INSERT INTO role_bindings(user_id,role,scope_type) VALUES($1,'ADMIN','SYSTEM')", [admin.user]);
    const stranger = await f.actor(false); const id1 = randomUUID();
    const body = (version, audit, extra = {}) => ({ version, algorithm: 'LOGISTIC_REGRESSION', trainedAt: new Date(Date.now() - 3600_000).toISOString(), featureSpecHash: FEATURE_SPEC_HASH, coefficients: fixture.coefficients, datasetAudit: audit, ...extra });
    const simAudit = { source: 'SIMULATED', total: 1656, counts: { HOME: 748, DRAW: 419, AWAY: 489 } };
    for (const [m, p, b] of [['GET', 'prediction/models'], ['POST', 'prediction/models', body('anon-' + f.tag, simAudit)], ['POST', `prediction/models/${id1}/activate`, { reason: 'anonymous attempt' }], ['POST', `prediction/models/${id1}/deactivate`, { reason: 'anonymous attempt' }]]) assert.equal((await call(null, m, p, b)).status, 401, `${m} ${p}`);
    for (const who of [stranger, f.org]) { // a stranger and even a season organizer are not system admins
      assert.equal((await call(who, 'GET', 'prediction/models')).status, 403); assert.equal((await call(who, 'POST', 'prediction/models', body('nope-' + f.tag, simAudit))).status, 403);
      assert.equal((await call(who, 'POST', `prediction/models/${id1}/activate`, { reason: 'not an admin' })).status, 403);
    }
    // ---------- 4) registration validation: nothing a client claims is trusted ----------
    const v = n => `${n}-${f.tag}`;
    assert.equal((await call(admin, 'POST', 'prediction/models', { ...body(v('sf'), simAudit), sufficient: true })).status, 400, 'client cannot declare sufficiency');
    assert.equal((await call(admin, 'POST', 'prediction/models', { ...body(v('rf'), simAudit), algorithm: 'RANDOM_FOREST' })).status, 422, 'only the logistic model is served');
    assert.equal((await call(admin, 'POST', 'prediction/models', { ...body(v('hh'), simAudit), featureSpecHash: 'a'.repeat(64) })).status, 422);
    assert.equal((await call(admin, 'POST', 'prediction/models', body(v('bad'), simAudit, { coefficients: { ...fixture.coefficients, weights: [[1]] } }))).status, 422);
    assert.equal((await call(admin, 'POST', 'prediction/models', body(v('cnt'), { source: 'REAL_OFFICIAL', total: 10, counts: { HOME: 1, DRAW: 1, AWAY: 1 } }))).status, 422);
    assert.equal((await call(admin, 'POST', 'prediction/models', body(v('fut'), simAudit, { trainedAt: new Date(Date.now() + 86_400_000).toISOString() }))).status, 422);
    // ---------- 5) simulated / insufficient models can be registered but never activated for real matches ----------
    const sim = await ok(call(admin, 'POST', 'prediction/models', body(v('sim'), simAudit)), 201); assert.equal(sim.sufficient, false); assert.equal(sim.isActive, false);
    assert.equal((await call(admin, 'POST', 'prediction/models', body(v('sim'), simAudit))).status, 409);
    const refused = await call(admin, 'POST', `prediction/models/${sim.id}/activate`, { reason: 'try to enable simulated model' }); assert.equal(refused.status, 409); assert.equal(refused.body.code, 'MODEL_INSUFFICIENT_DATA');
    await assert.rejects(db.query('UPDATE prediction_models SET is_active=true WHERE id=$1', [sim.id]), /prediction_models_check|violates check/, 'the database itself refuses an active insufficient model');
    const claimedReal = await ok(call(admin, 'POST', 'prediction/models', body(v('real-claim'), { source: 'REAL_OFFICIAL', total: 5000, counts: { HOME: 2200, DRAW: 1300, AWAY: 1500 } })), 201); assert.equal(claimedReal.sufficient, false);
    const live = await call(admin, 'POST', `prediction/models/${claimedReal.id}/activate`, { reason: 'audit claims enough data' });
    assert.equal(live.status, 409); assert.equal(live.body.code, 'MODEL_INSUFFICIENT_DATA', 'an unverified source claim cannot activate a model');
    await assert.rejects(db.query('UPDATE prediction_models SET coefficients=$2 WHERE id=$1', [sim.id, '{}']), /IMMUTABLE_RECORD/); await assert.rejects(db.query('DELETE FROM prediction_models WHERE id=$1', [sim.id]), /IMMUTABLE_RECORD/);
    assert.equal((await ok(pred(target))).reason, 'INSUFFICIENT_DATA', 'still unavailable to the public');
    const listing = await ok(call(admin, 'GET', 'prediction/models')); assert.equal(listing.enabled, true); assert.equal(listing.featureSpecHash, FEATURE_SPEC_HASH); assert.ok(listing.models.some(m => m.id === sim.id && !m.isActive));

    // ---------- 6) enough (test-only lowered) thresholds + an activated sufficient model: available prediction ----------
    process.env.PREDICTION_MIN_MATCHES = '6'; process.env.PREDICTION_MIN_PER_CLASS = '1';
    const good = await ok(call(admin, 'POST', 'prediction/models', body(v('real-ok'), { provenance: { verified: true, containsTestData: false, reviewReference: 'isolated API test fixture; not deployment evidence' }, source: 'REAL_OFFICIAL', total: 9, counts: { HOME: 3, DRAW: 4, AWAY: 2 } })), 201); assert.equal(good.sufficient, true);
    let activated = false;
    try {
      assert.equal((await ok(pred(target))).reason, 'NO_ACTIVE_MODEL');
      await ok(call(admin, 'POST', `prediction/models/${good.id}/activate`, { reason: 'unit test activation' })); activated = true;
      assert.equal((await ok(call(admin, 'POST', `prediction/models/${good.id}/activate`, { reason: 'idempotent repeat' }))).isActive, true);
      const p = await ok(pred(target)); assert.equal(p.available, true); assert.equal(p.modelVersion, v('real-ok')); assert.equal(p.disclaimer, 'Chỉ mang tính tham khảo'); assert.ok(Date.parse(p.trainedAt) > 0);
      assert.equal(p.probabilities.home + p.probabilities.draw + p.probabilities.away, 1, 'three probabilities sum to exactly 1');
      assert.equal(p.basisPoints.home + p.basisPoints.draw + p.basisPoints.away, 10000); assert.ok(Object.values(p.probabilities).every(x => x > 0 && x < 1)); assert.ok(!('features' in p) && !('coefficients' in p));
      // same definition as the pipeline: recompute independently from the DB history strictly before kickoff
      const kickoffMs = Math.floor(Date.parse(p.kickoffAt)); const teamOf = async side => (await db.query('SELECT st.team_id FROM match_slots ms JOIN season_teams st ON st.id=ms.resolved_team_id WHERE ms.match_id=$1 AND ms.side=$2', [target, side])).rows[0].team_id;
      const expected = exactProbabilities(basisPoints(softmax(fixture.coefficients, featuresAt(await loadHistory(db, kickoffMs), await teamOf('HOME'), await teamOf('AWAY'), kickoffMs, false))));
      assert.deepEqual(p.probabilities, expected);
      // every prediction/registry call so far was read-only on official data (the test's own fixture writes come only afterwards)
      assert.deepEqual(await official(), before, 'no official table changed');
      // leakage through the API: a result that "arrives" AFTER the target kickoff (even for the same teams) does not move the prediction
      await confirm(later, s.id, 5, 0, new Date(kickoff + 3_600_000).toISOString()); const again = await ok(pred(target)); assert.deepEqual(again.probabilities, p.probabilities);
      // the second match shows its own prediction, and once a match has started the endpoint stops predicting
      assert.equal((await ok(pred(later))).available, false, 'a finished/confirmed match shows no prediction'); assert.equal((await ok(pred(later))).reason, 'MATCH_STARTED');
      await db.query("UPDATE matches SET status='LIVE',actual_started_at=now() WHERE id=$1", [target]); const live2 = await ok(pred(target)); assert.equal(live2.available, false); assert.equal(live2.reason, 'MATCH_STARTED');
      await db.query("UPDATE matches SET status='SCHEDULED',actual_started_at=NULL WHERE id=$1", [target]);
      assert.equal((await call(admin, 'POST', `prediction/models/${good.id}/deactivate`, { reason: 'test finished' })).status, 200); activated = false;
      assert.equal((await ok(pred(target))).reason, 'NO_ACTIVE_MODEL');
    } finally { if (activated) await call(admin, 'POST', `prediction/models/${good.id}/deactivate`, { reason: 'test cleanup' }); }

    // ---------- 7) no write-back: official tables are byte-identical after predictions and registry operations ----------
    const after = await official(); // results/matches differ only by the fixture's own later confirm() above
    assert.deepEqual(after.standings, before.standings); assert.deepEqual(after.bracket, before.bracket); assert.deepEqual(after.slots, before.slots); assert.deepEqual(after.schedule, before.schedule); assert.deepEqual(after.season, before.season);
    const fks = (await db.query("SELECT confrelid::regclass::text AS to_table FROM pg_constraint WHERE contype='f' AND conrelid='prediction_models'::regclass")).rows.map(r => r.to_table).sort();
    assert.deepEqual(fks, ['users', 'users'], 'prediction_models references no official competition table');
  } finally { if (flaggedSeason) await db.query('UPDATE seasons SET synthetic=false WHERE id=$1', [flaggedSeason]); // keep database/test/seed.test.cjs (counts synthetic seasons) independent
    for (const k of ENV) { if (saved[k] === undefined) delete process.env[k]; else process.env[k] = saved[k]; } await f.stop(); }
});
