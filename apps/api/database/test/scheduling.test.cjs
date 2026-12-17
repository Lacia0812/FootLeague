const { test } = require('node:test');
const assert = require('node:assert/strict');
const { transaction,rejects,fixture } = require('./helpers.cjs');
test('DB-03/09: two scoped different slots and valid role scope',()=>transaction(async c=>{
  const f=await fixture(c);
  const rules=await f.one("INSERT INTO rule_versions(season_id,version_no,rules_json,checksum) VALUES($1,1,'{}','fixture') RETURNING id",[f.season]);
  const stage=await f.one("INSERT INTO stages(season_id,rule_version_id,name,kind,position) VALUES($1,$2,'Fixture','LEAGUE',1) RETURNING id",[f.season,rules]);
  const match=await f.one('INSERT INTO matches(season_id,stage_id,round_no) VALUES($1,$2,1) RETURNING id',[f.season,stage]);
  assert.equal((await c.query('SELECT count(*) FROM match_slots WHERE match_id=$1',[match])).rows[0].count,'2');
  await c.query("UPDATE match_slots SET resolved_team_id=$2,source_kind='TEAM' WHERE match_id=$1 AND side='HOME'",[match,f.st]);
  await rejects(c,"UPDATE match_slots SET resolved_team_id=$2,source_kind='TEAM' WHERE match_id=$1 AND side='AWAY'",[match,f.st],'23505');
  await c.query('SAVEPOINT slot_removal');
  await c.query("DELETE FROM match_slots WHERE match_id=$1 AND side='AWAY'",[match]);
  await assert.rejects(c.query('SET CONSTRAINTS ALL IMMEDIATE'), e=>e.code==='23514');
  await c.query('ROLLBACK TO SAVEPOINT slot_removal');
  await rejects(c,"INSERT INTO role_bindings(user_id,role,scope_type,team_id) VALUES($1,'TEAM_MANAGER','SEASON',$2)",[f.user,f.team],'23514');
}));
test('DB-05/06: overlap rejected, adjacent intervals allowed, transaction rollback',()=>transaction(async c=>{
  const f=await fixture(c);
  const resource=await f.one("INSERT INTO resources(kind,team_id) VALUES('TEAM',$1) RETURNING id",[f.team]);
  const block=await f.one("INSERT INTO resource_blocks(resource_id,starts_at,ends_at,reason,hardness) VALUES($1,'2027-01-01Z','2027-01-03Z','Fixture','HARD') RETURNING id",[resource]);
  const sql='INSERT INTO resource_reservations(resource_id,block_id,starts_at,ends_at) VALUES($1,$2,$3,$4)';
  await c.query(sql,[resource,block,'2027-01-01T10:00Z','2027-01-01T12:00Z']);
  await rejects(c,sql,[resource,block,'2027-01-01T11:00Z','2027-01-01T13:00Z'],'23P01');
  await c.query(sql,[resource,block,'2027-01-01T12:00Z','2027-01-01T13:00Z']);
  await rejects(c,sql,[resource,block,'2027-01-01T14:00Z','2027-01-01T13:00Z'],'23514');
}));
