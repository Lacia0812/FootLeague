const { Client } = require('pg');
const { resolve } = require('node:path');
const assert = require('node:assert/strict');
process.loadEnvFile(resolve(__dirname, '../../../../.env'));

async function transaction(run) {
  const client = new Client({ connectionString: process.env.DATABASE_URL });
  await client.connect();
  await client.query('BEGIN');
  try { await run(client); } finally { await client.query('ROLLBACK'); await client.end(); }
}
async function rejects(client, sql, params, code) {
  await client.query('SAVEPOINT negative_case');
  try { await assert.rejects(client.query(sql, params), error => error.code === code); }
  finally { await client.query('ROLLBACK TO SAVEPOINT negative_case'); }
}
async function fixture(c) {
  const one = async (sql, values=[]) => (await c.query(sql, values)).rows[0].id;
  const user = await one("INSERT INTO users(email_normalized,display_name) VALUES(gen_random_uuid()::text||'@example.invalid','Synthetic fixture') RETURNING id");
  const org = await one("INSERT INTO organizations(name) VALUES('Synthetic fixture') RETURNING id");
  const competition = await one("INSERT INTO competitions(organization_id,name,slug) VALUES($1,'Fixture',gen_random_uuid()::text) RETURNING id",[org]);
  const season = await one("INSERT INTO seasons(competition_id,organization_id,name,slug,format,start_at,end_at,registration_deadline) VALUES($1,$2,'Fixture',gen_random_uuid()::text,'LEAGUE','2027-01-01Z','2027-12-01Z','2026-12-01Z') RETURNING id",[competition,org]);
  const team = await one("INSERT INTO teams(name,search_name) VALUES('Fixture','fixture') RETURNING id");
  const st = await one("INSERT INTO season_teams(season_id,team_id,snapshot) VALUES($1,$2,'{}') RETURNING id",[season,team]);
  const player = await one("INSERT INTO players(display_name,search_name) VALUES('Fixture','fixture') RETURNING id");
  const sp = await one("INSERT INTO season_players(season_id,season_team_id,player_id,shirt_no,snapshot) VALUES($1,$2,$3,1,'{}') RETURNING id",[season,st,player]);
  return { user,org,competition,season,team,st,player,sp,one };
}
module.exports = { transaction,rejects,fixture };
