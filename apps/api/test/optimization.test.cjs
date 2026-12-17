const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { spawn } = require('node:child_process');
const path = require('node:path');
const { setTimeout: sleep } = require('node:timers/promises');
const { start } = require('./fixture.cjs');
const { id } = require('../database/seed.cjs');

test('P15 optimisation: CP-SAT proposal is independently validated, never applied without acceptance, stale input and failures keep the old plan (real PostgreSQL + OR-Tools worker)', async () => {
  const port = 18000 + Math.floor(Math.random() * 1000);
  const worker = spawn('python', ['worker.py'], { cwd: path.join(__dirname, '../../../workers/scheduler'), env: { ...process.env, PORT: String(port), REDIS_URL: 'redis://127.0.0.1:1' }, stdio: 'ignore' });
  process.env.SCHEDULER_URL = `http://127.0.0.1:${port}`;
  const f = await start(); const { db, call, ok, org } = f;
  try {
    for (let i = 0; i < 50; i++) { try { if ((await fetch(`http://127.0.0.1:${port}/health`)).ok) break; } catch { /* starting */ } await sleep(200); }
    const ORG = id('org'); const stranger = await f.actor(false);
    const s = await f.season(4); // 12 matches, locked registration
    const venue = await ok(call(org, 'POST', `organizations/${ORG}/venues`, { name: `Sân ${randomUUID().slice(0, 6)}`, pitches: ['A', 'B'] }), 201); const pitchIds = venue.pitches.map(p => p.id);
    const mkRef = async () => { const email = `ref-${randomUUID()}@example.invalid`; const u = (await db.query("INSERT INTO users(email_normalized,display_name,status,email_verified_at) VALUES($1,'Synthetic Referee','ACTIVE',now()) RETURNING id", [email])).rows[0].id; f.users.push(u); return email; };
    const crewA = await ok(call(org, 'POST', `organizations/${ORG}/referee-teams`, { name: `Tổ A ${randomUUID().slice(0, 6)}`, refereeEmails: [await mkRef(), await mkRef()] }), 201);
    const crewB = await ok(call(org, 'POST', `organizations/${ORG}/referee-teams`, { name: `Tổ B ${randomUUID().slice(0, 6)}`, refereeEmails: [await mkRef(), await mkRef()] }), 201);
    const v = await ok(call(org, 'POST', `seasons/${s.id}/schedules`, { reason: 'Draft for optimisation' }), 201);
    const body = { seed: 7, timeLimitSeconds: 15, days: 60, from: '2027-03-01T08:00:00+07:00', pitchIds, refereeTeamIds: [crewA.id, crewB.id] };

    assert.equal((await call(stranger, 'POST', `seasons/${s.id}/schedules/${v.id}/optimize`, body)).status, 403);
    assert.equal((await call(org, 'POST', `seasons/${s.id}/schedules/${v.id}/optimize`, { ...body, timeLimitSeconds: 999 })).status, 422);
    const job = await ok(call(org, 'POST', `seasons/${s.id}/schedules/${v.id}/optimize`, body), 202);
    assert.equal((await call(org, 'POST', `seasons/${s.id}/schedules/${v.id}/optimize`, body)).body.code, 'OPTIMIZATION_RUNNING');
    let res; for (let i = 0; i < 120; i++) { res = await ok(call(org, 'GET', `seasons/${s.id}/optimization/${job.jobId}`)); if (!['QUEUED', 'RUNNING'].includes(res.status)) break; await sleep(500); }
    assert.ok(['OPTIMAL', 'FEASIBLE'].includes(res.status), JSON.stringify(res));
    assert.equal(res.candidate.hardViolations, 0); assert.equal(res.usable, true); assert.equal(res.candidate.matches, 12);
    assert.ok(res.candidate.soft.total <= res.baseline.soft.total, 'CP-SAT must not be worse than the baseline it was hinted with');
    assert.equal((await call(stranger, 'GET', `seasons/${s.id}/optimization/${job.jobId}`)).status, 403);
    // nothing has been written yet: the draft is still empty
    assert.equal((await db.query('SELECT count(*)::int AS n FROM schedule_assignments WHERE schedule_version_id=$1', [v.id])).rows[0].n, 0);
    assert.equal((await call(stranger, 'POST', `seasons/${s.id}/optimization/${job.jobId}/accept`, { reason: 'try' })).status, 403);

    // acceptance writes the plan into the draft; validation and publication remain the existing, independent path
    const acc = await ok(call(org, 'POST', `seasons/${s.id}/optimization/${job.jobId}/accept`, { reason: 'BTC chấp nhận phương án CP-SAT' })); assert.equal(acc.assigned, 12);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM schedule_assignments WHERE schedule_version_id=$1', [v.id])).rows[0].n, 12);
    assert.equal((await call(org, 'POST', `seasons/${s.id}/optimization/${job.jobId}/accept`, { reason: 'again' })).body.code, 'STALE_OPTIMIZATION'); // inputs changed by the first acceptance
    const val = await ok(call(org, 'POST', `seasons/${s.id}/schedules/${v.id}/validate`)); assert.equal(val.valid, true);
    await ok(call(org, 'POST', `seasons/${s.id}/schedules/${v.id}/publish`, { reason: 'Công bố lịch tối ưu' }));
    assert.equal((await db.query("SELECT count(*)::int AS n FROM audit_logs WHERE action='OPTIMIZATION_ACCEPTED' AND object_id=$1", [s.id])).rows[0].n, 1);

    // worker down: the job fails, nothing changes
    const v2 = await ok(call(org, 'POST', `seasons/${s.id}/schedules`, { reason: 'Second draft' }), 201);
    const keep = (await db.query('SELECT count(*)::int AS n FROM schedule_assignments WHERE season_id=$1', [s.id])).rows[0].n;
    process.env.SCHEDULER_URL = 'http://127.0.0.1:1';
    const bad = await ok(call(org, 'POST', `seasons/${s.id}/schedules/${v2.id}/optimize`, { ...body, timeLimitSeconds: 5 }), 202);
    for (let i = 0; i < 60; i++) { res = await ok(call(org, 'GET', `seasons/${s.id}/optimization/${bad.jobId}`)); if (!['QUEUED', 'RUNNING'].includes(res.status)) break; await sleep(300); }
    assert.equal(res.status, 'FAILED'); assert.equal(res.usable, false); assert.equal((await call(org, 'POST', `seasons/${s.id}/optimization/${bad.jobId}/accept`, { reason: 'no plan' })).body.code, 'NO_USABLE_CANDIDATE');
    assert.equal((await db.query('SELECT count(*)::int AS n FROM schedule_assignments WHERE season_id=$1', [s.id])).rows[0].n, keep);

    // TC-12: a solver answering UNKNOWN is never usable; input changing while the solver runs makes the job STALE
    const http = require('node:http'); let mode = 'UNKNOWN'; let release;
    const fake = http.createServer((req, res) => { req.resume(); req.on('end', async () => { if (mode === 'SLOW') await new Promise(r => { release = r; }); res.setHeader('content-type', 'application/json'); res.end(JSON.stringify({ status: mode === 'SLOW' ? 'FEASIBLE' : 'UNKNOWN', assignments: [], objective: 1, bestBound: 0, runtimeMs: 5, terms: {}, modelVersion: 'cpsat-v1', seed: 1, inputHash: 'x' })); }); });
    await new Promise(r => fake.listen(0, '127.0.0.1', r)); process.env.SCHEDULER_URL = `http://127.0.0.1:${fake.address().port}`;
    const unk = await ok(call(org, 'POST', `seasons/${s.id}/schedules/${v2.id}/optimize`, { ...body, timeLimitSeconds: 5 }), 202);
    for (let i = 0; i < 40; i++) { res = await ok(call(org, 'GET', `seasons/${s.id}/optimization/${unk.jobId}`)); if (!['QUEUED', 'RUNNING'].includes(res.status)) break; await sleep(200); }
    assert.equal(res.status, 'UNKNOWN'); assert.equal(res.usable, false);
    mode = 'SLOW';
    const slow = await ok(call(org, 'POST', `seasons/${s.id}/schedules/${v2.id}/optimize`, { ...body, timeLimitSeconds: 5 }), 202);
    for (let i = 0; i < 40 && !release; i++) await sleep(100);
    await ok(call(org, 'POST', `organizations/${ORG}/blocks`, { kind: 'PITCH', targetId: pitchIds[0], startsAt: '2027-03-20T00:00:00Z', endsAt: '2027-03-21T00:00:00Z', reason: 'Bảo trì trong khi bộ giải đang chạy' }), 201);
    release();
    for (let i = 0; i < 60; i++) { res = await ok(call(org, 'GET', `seasons/${s.id}/optimization/${slow.jobId}`)); if (!['QUEUED', 'RUNNING'].includes(res.status)) break; await sleep(200); }
    assert.equal(res.status, 'STALE'); assert.equal(res.usable, false); fake.close();
  } finally { worker.kill(); await f.stop(); }
});
