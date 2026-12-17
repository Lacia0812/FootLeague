const { test } = require('node:test');
const assert = require('node:assert/strict');
const { transaction,rejects,fixture } = require('./helpers.cjs');

test('DB-02/04/07/08/09: event scope/dedup, immutable results/audit and published revision',()=>transaction(async c=>{
  const f=await fixture(c);
  const rule=await f.one("INSERT INTO rule_versions(season_id,version_no,rules_json,checksum) VALUES($1,1,'{}','test') RETURNING id",[f.season]);
  const stage=await f.one("INSERT INTO stages(season_id,rule_version_id,name,kind,position) VALUES($1,$2,'Stage','LEAGUE',1) RETURNING id",[f.season,rule]);
  const match=await f.one('INSERT INTO matches(season_id,stage_id,round_no) VALUES($1,$2,1) RETURNING id',[f.season,stage]);
  await c.query("UPDATE match_slots SET resolved_team_id=$2,source_kind='TEAM' WHERE match_id=$1 AND side='HOME'",[match,f.st]);
  const event=await f.one("INSERT INTO match_events(match_id,client_event_id,sequence,type,season_team_id,season_player_id,period,minute,occurred_at,recorded_by) VALUES($1,gen_random_uuid(),1,'GOAL',$2,$3,'FIRST_HALF',3,now(),$4) RETURNING id",[match,f.st,f.sp,f.user]);
  await rejects(c,"INSERT INTO match_events(match_id,client_event_id,sequence,type,season_team_id,season_player_id,period,minute,occurred_at,recorded_by) SELECT match_id,client_event_id,2,type,season_team_id,season_player_id,period,minute,occurred_at,recorded_by FROM match_events WHERE id=$1",[event],'23505');
  await rejects(c,'UPDATE match_events SET season_player_id=gen_random_uuid() WHERE id=$1',[event],'23514');
  const report=await f.one("INSERT INTO match_reports(match_id,version_no,submitted_by,body,event_revision_hash) VALUES($1,1,$2,'{}','hash') RETURNING id",[match,f.user]);
  const sql="INSERT INTO result_revisions(match_id,season_id,version_no,report_id,regular_home,regular_away,outcome_type,winner_id,source_event_revision,approver_id,reason,published_revision) VALUES($1,$2,1,$3,1,0,'PLAYED',$4,'hash',$5,'fixture',0) RETURNING id";
  await rejects(c,sql,[match,f.season,report,f.team,f.user],'23503');
  const result=await f.one(sql,[match,f.season,report,f.st,f.user]);
  await rejects(c,'UPDATE result_revisions SET regular_home=2 WHERE id=$1',[result],'23514');
  await rejects(c,'DELETE FROM result_revisions WHERE id=$1',[result],'23514');
  const audit=await f.one("INSERT INTO audit_logs(actor_id,action,object_type,object_id,reason,request_id) VALUES($1,'TEST','MATCH',$2,'synthetic',gen_random_uuid()) RETURNING id",[f.user,match]);
  await rejects(c,'DELETE FROM audit_logs WHERE id=$1',[audit],'23514');
  await rejects(c,'DELETE FROM seasons WHERE id=$1',[f.season],'23503');
  await c.query('SET CONSTRAINTS published_revision_fk IMMEDIATE');
  await rejects(c,'UPDATE seasons SET published_revision=999 WHERE id=$1',[f.season],'23503');
  await c.query('UPDATE rule_versions SET locked_at=now() WHERE id=$1',[rule]);
  await rejects(c,"UPDATE rule_versions SET rules_json='{\"changed\":true}' WHERE id=$1",[rule],'23514');
  assert.equal((await c.query('SELECT count(*) FROM result_revisions WHERE match_id=$1',[match])).rows[0].count,'1');
}));
