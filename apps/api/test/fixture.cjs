// Shared API+PostgreSQL fixture for P10/P11 tests: organizer, seasons with approved locked teams, squads, lineups.
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { createApp } = require('../dist/app');
const { loadConfig } = require('../dist/config');
const { AuthStore } = require('../dist/auth/store');
const { digest, token } = require('../dist/auth/crypto');
const { id } = require('../database/seed.cjs');
process.loadEnvFile(require('node:path').join(__dirname, '../../../.env'));

async function start() {
  // FIXTURE_BASE=http://localhost:18080 seeds the SAME database but talks to an already running stack (used by browser smokes).
  const external = process.env.FIXTURE_BASE;
  let app = null; let pool = null;
  if (external) { const { Pool } = require('pg'); pool = new Pool({ connectionString: process.env.DATABASE_URL }); } else { ({ app } = await createApp(loadConfig())); await app.listen(0, '127.0.0.1'); }
  const base = external ? external : await app.getUrl(); const db = pool ?? app.get(AuthStore).pool; const users = []; const tag = randomUUID().slice(0, 8);
  async function actor(organizer) {
    const user = (await db.query("INSERT INTO users(email_normalized,display_name,status,email_verified_at) VALUES($1,'Synthetic Match Test','ACTIVE',now()) RETURNING id", [`m-${randomUUID()}@example.invalid`])).rows[0].id; users.push(user);
    const session = (await db.query("INSERT INTO auth_sessions(user_id,refresh_hash,device_label,expires_at) VALUES($1,$2,'TEST',now()+interval '1 day') RETURNING id", [user, digest(token())])).rows[0].id;
    const access = token(); await db.query("INSERT INTO auth_access_tokens(token_hash,session_id,expires_at) VALUES($1,$2,now()+interval '15 minutes')", [digest(access), session]);
    if (organizer) await db.query("INSERT INTO role_bindings(user_id,role,scope_type,organization_id) VALUES($1,'ORGANIZER','ORGANIZATION',$2)", [user, id('org')]);
    return { access, user };
  }
  const call = async (a, method, path, body) => {
    const r = await fetch(base + '/api/v1/' + path, { method, headers: { 'content-type': 'application/json', ...(a ? { authorization: 'Bearer ' + a.access } : {}) }, body: body === undefined ? undefined : JSON.stringify(body) });
    return { status: r.status, body: await r.json() };
  };
  const ok = async (p, status = 200) => { const r = await p; assert.equal(r.status, status, JSON.stringify(r.body)); return r.body; };
  const org = await actor(true);
  const competition = await ok(call(org, 'POST', 'competitions', { organizationId: id('org'), name: `Giải Trận ${tag}` }), 201);
  /** Season with n approved, locked teams (14 players each), draw generated, status REGISTRATION_LOCKED. */
  async function season(n, format = 'LEAGUE', extra = {}) {
    const s = await ok(call(org, 'POST', 'seasons', { competitionId: competition.id, name: `Mùa ${format} ${n} ${randomUUID().slice(0, 6)}`, format, startAt: '2027-03-01T08:00:00+07:00', endAt: '2027-05-01T08:00:00+07:00', registrationDeadline: '2027-02-15T00:00:00+07:00', ...extra }), 201);
    await ok(call(org, 'POST', `seasons/${s.id}/rules/lock`, { reason: 'Lock for match test' }));
    const teams = [];
    for (let i = 1; i <= n; i++) {
      const team = (await db.query('INSERT INTO teams(name,search_name) VALUES($1,$2) RETURNING id', [`Đội ${i} ${tag}`, `doi ${i} ${tag}`])).rows[0].id;
      const st = (await db.query('INSERT INTO season_teams(season_id,team_id,snapshot,locked_at) VALUES($1,$2,$3,now()) RETURNING id', [s.id, team, JSON.stringify({ name: `Đội ${i} ${tag}` })])).rows[0].id;
      const players = [];
      for (let k = 1; k <= 14; k++) {
        const p = (await db.query('INSERT INTO players(display_name,search_name) VALUES($1,$2) RETURNING id', [`Cầu thủ ${i}.${k} ${tag}`, `cau thu ${i} ${k} ${tag}`])).rows[0].id;
        players.push((await db.query('INSERT INTO season_players(season_id,season_team_id,player_id,shirt_no,snapshot) VALUES($1,$2,$3,$4,$5) RETURNING id', [s.id, st, p, k, JSON.stringify({ name: `Cầu thủ ${i}.${k} ${tag}` })])).rows[0].id);
      }
      teams.push({ id: st, teamId: team, players });
    }
    await db.query("UPDATE seasons SET status='REGISTRATION_LOCKED' WHERE id=$1", [s.id]);
    await ok(call(org, 'POST', `seasons/${s.id}/draws`, { seed: 7 }), 201);
    return { ...s, teams, byId: new Map(teams.map(t => [t.id, t])) };
  }
  const lineup = (ids, extra = {}) => ({ starters: ids.slice(0, 11).map((p, i) => ({ seasonPlayerId: p, position: i === 0 ? 'GK' : 'P' + i })), substitutes: ids.slice(11), captainId: ids[1], goalkeeperId: ids[0], formation: '4-4-2', expectedVersion: 0, submit: true, ...extra });
  async function matchOf(s, where = '') {
    return (await db.query(`SELECT m.id,m.status,h.resolved_team_id AS home,a.resolved_team_id AS away FROM matches m JOIN match_slots h ON h.match_id=m.id AND h.side='HOME' JOIN match_slots a ON a.match_id=m.id AND a.side='AWAY'
      WHERE m.season_id=$1 AND h.resolved_team_id IS NOT NULL AND a.resolved_team_id IS NOT NULL ${where} ORDER BY m.round_no,m.id LIMIT 1`, [s.id])).rows[0];
  }
  async function submitBoth(s, m) {
    for (const t of [m.home, m.away]) await ok(call(org, 'PUT', `matches/${m.id}/lineups/${t}`, lineup(s.byId.get(t).players)));
  }
  async function stop() {
    await db.query('UPDATE role_bindings SET revoked_at=now() WHERE user_id=ANY($1::uuid[]) AND revoked_at IS NULL', [users]);
    await db.query("UPDATE users SET status='LOCKED' WHERE id=ANY($1::uuid[])", [users]);
    if (app) await app.close(); else await pool.end();
  }
  return { app, base, db, users, tag, actor, call, ok, org, competition, season, lineup, matchOf, submitBoth, stop, id };
}
module.exports = { start };
