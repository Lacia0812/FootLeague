const { test } = require('node:test');
const assert = require('node:assert/strict');
const { transaction,rejects,fixture } = require('./helpers.cjs');
test('DB-01: normalized email, unique roster and scoped foreign keys', () => transaction(async c => {
  const f=await fixture(c);
  await rejects(c,"INSERT INTO users(email_normalized,display_name) VALUES('Upper@EXAMPLE.invalid','Fixture')",[],'23514');
  await rejects(c,'INSERT INTO users(email_normalized,display_name) SELECT email_normalized,display_name FROM users WHERE id=$1',[f.user],'23505');
  await rejects(c,"INSERT INTO season_players(season_id,season_team_id,player_id,shirt_no,snapshot) VALUES($1,$2,$3,2,'{}')",[f.season,f.st,f.player],'23505');
  const other=await f.one("INSERT INTO players(display_name,search_name) VALUES('Second','second') RETURNING id");
  await rejects(c,"INSERT INTO season_players(season_id,season_team_id,player_id,shirt_no,snapshot) VALUES($1,$2,$3,1,'{}')",[f.season,f.st,other],'23505');
  await rejects(c,"INSERT INTO season_players(season_id,season_team_id,player_id,shirt_no,snapshot) VALUES(gen_random_uuid(),$1,$2,3,'{}')",[f.st,other],'23503');
  await c.query("UPDATE users SET display_name='Updated' WHERE id=$1",[f.user]);
  assert.equal((await c.query('SELECT version FROM users WHERE id=$1',[f.user])).rows[0].version,2);
  const cols=(await c.query("SELECT column_name FROM information_schema.columns WHERE table_name='public_players'")).rows.map(r=>r.column_name);
  assert.deepEqual(cols.sort(),['display_name','id','position']);
}));
