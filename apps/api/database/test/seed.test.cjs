const { test } = require('node:test');
const assert = require('node:assert/strict');
const { transaction } = require('./helpers.cjs');
const { seed,id } = require('../seed.cjs');
const { migrate } = require('../migrate.cjs');

test('seed rerun and migration rerun preserve populated database; five locked synthetic roles, 8/8/12/9 rosters',async()=>{
  assert.equal(await migrate(),0);
  assert.equal(await seed(),0);
  await transaction(async c=>{
    const sizes=(await c.query("SELECT s.slug,count(st.id)::int AS size FROM seasons s JOIN season_teams st ON st.season_id=s.id WHERE s.synthetic GROUP BY s.slug ORDER BY s.slug")).rows;
    assert.deepEqual(sizes.map(r=>r.size),[12,8,8,9]);
    assert.equal((await c.query('SELECT count(*) FROM users WHERE synthetic AND status=\'LOCKED\' AND password_hash IS NULL')).rows[0].count,'5');
    assert.equal((await c.query('SELECT count(DISTINCT role) FROM role_bindings WHERE user_id=ANY($1::uuid[])', [['ADMIN','ORGANIZER','TEAM_MANAGER','REFEREE','SPECTATOR'].map(id)])).rows[0].count,'5');
    assert.equal((await c.query('SELECT count(*) FROM season_players WHERE season_id=$1',[id('cup12')])).rows[0].count,'132');
  });
});
