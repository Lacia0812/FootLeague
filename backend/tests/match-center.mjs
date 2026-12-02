import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import infra from './platform-fixtures.cjs';
const f=await infra.fixtures(),{api,team,league}=f;
const legacy=await league('Legacy '+f.runId,'DOUBLE_ROUND_ROBIN');
await team(legacy,'Legacy A');await team(legacy,'Legacy B');
const old=(await api('btc',legacy+'/schedule',{})).rounds[0].matches[0];
await api('btc',`${legacy}/schedule/${old.id}/result`,{homeScore:0,awayScore:0});
// Exercise this migration over a previous-schema database with real historical data.
f.migrate('PublicCompetitions');f.migrate();
assert.deepEqual((await api('btc',`${legacy}/schedule/${old.id}/result`)).result,{homeScore:0,awayScore:0});
assert.equal((await api('btc',legacy)).name,'Legacy '+f.runId);
const p=await league('MatchCenter '+f.runId,'DOUBLE_ROUND_ROBIN');
await team(p,'Team A');await team(p,'Team B');
const schedule=await api('btc',p+'/schedule',{}),matches=schedule.rounds.flatMap(r=>r.matches);
const m=matches.find(m=>m.homeTeamName==='Team A'),race=matches.find(x=>x.id!==m.id),leagueId=p.split('/').at(-1);
for(const [email,display] of [['ref@smoke.test','Referee'],['unassigned@smoke.test','Unassigned referee']]){
 f.sql(`INSERT INTO users(id,email,display_name,password_hash,status,can_create_competitions) SELECT gen_random_uuid(),'${email}','${display}',password_hash,'ACTIVE',false FROM users LIMIT 1`);
 f.sql(`INSERT INTO role_assignments(id,user_id,competition_id,role_code) SELECT gen_random_uuid(),id,'${leagueId}','REFEREE' FROM users WHERE email='${email}'`);
}
await f.login('ref','ref@smoke.test');await f.login('ref2','unassigned@smoke.test');
const referee=(await api('btc',p+'/referees')).find(r=>r.email==='ref@smoke.test');
const mp=`${p}/schedule/${m.id}`,rp=`${p}/schedule/${race.id}`;
await api('btc',mp+'/referee',{refereeId:referee.id});
assert.equal((await api('ref','/me/matches')).length,1);assert.equal((await api('ref2','/me/matches')).length,0);
await api('a',mp+'/center',undefined,403);
for(const role of [null,'a','ref2','btc'])await api(role,mp+'/center/draft',{version:0,document:{}},role?403:401);
for(const [role,action] of [['a','submit'],['ref2','submit'],['ref','confirm'],['ref','return']])
 await api(role,mp+'/center/'+action,{version:0,document:{}},403);
await api('a',mp+'/referee',{refereeId:referee.id},403);
let center=await api('ref',mp+'/center');
const home=center.players.filter(p=>p.teamId===center.homeId),away=center.players.filter(p=>p.teamId===center.awayId);
const goal=randomUUID(),doc={homeLineup:home.slice(0,3).map(p=>p.id),awayLineup:away.slice(0,2).map(p=>p.id),events:[
 {id:goal,type:'GOAL',minute:10,playerId:home[0].id},
 {id:randomUUID(),type:'OWN_GOAL',minute:20,playerId:away[0].id},
 {id:randomUUID(),type:'GOAL',minute:30,playerId:away[1].id},
 {id:randomUUID(),type:'ASSIST',minute:10,playerId:home[1].id,goalEventId:goal},
 {id:randomUUID(),type:'YELLOW',minute:40,playerId:away[0].id},
 {id:randomUUID(),type:'RED',minute:80,playerId:away[1].id},
 {id:randomUUID(),type:'SUBSTITUTION',minute:60,playerId:home[0].id,relatedPlayerId:home[2].id},
]};
center=await api('ref',mp+'/center/draft',{version:0,document:doc});assert.deepEqual(center.report.score,{home:2,away:1});
assert.deepEqual((await api('ref',mp+'/center')).report.document.events.map(e=>e.minute),doc.events.map(e=>e.minute));
const invalid=structuredClone(doc);invalid.homeLineup.push(randomUUID());
await api('ref',mp+'/center/draft',{version:center.report.version,document:invalid},400);
assert.deepEqual((await api('ref',mp+'/center')).report,center.report);
center=await api('ref',mp+'/center/submit',{version:center.report.version,document:doc});
assert.equal(center.report.status,'PENDING');const pending=center;
assert.equal((await api('ref',mp+'/center/submit',{version:1,document:doc})).report.version,pending.report.version);
await api('ref',mp+'/center/draft',{version:1,document:doc},409);
await api('btc',mp+'/result',{homeScore:9,awayScore:0},400);
assert.equal((await api('btc',mp+'/result')).result,null);
assert.ok((await api('btc',p+'/standings')).rows.every(r=>r.played===0));
assert.deepEqual(await api('btc',p+'/match-statistics'),[]);
await api('other',mp+'/center/confirm',{version:pending.report.version},403);
await api('a',mp+'/center/confirm',{version:pending.report.version},403);
assert.deepEqual((await api('ref',mp+'/center')).report,pending.report);
await api('btc',mp+'/center/return',{version:pending.report.version,reason:''},400);
center=await api('btc',mp+'/center/return',{version:pending.report.version,reason:'Correct goal minute to 12'});
assert.equal(center.report.status,'DRAFT');assert.equal(center.report.returnReason,'Correct goal minute to 12');
doc.events[0].minute=12;doc.events.find(e=>e.type==='ASSIST').minute=12;
center=await api('ref',mp+'/center/submit',{version:center.report.version,document:doc});
const confirmations=await Promise.all([api('btc',mp+'/center/confirm',{version:center.report.version}),api('btc',mp+'/center/confirm',{version:center.report.version})]);
assert.equal(confirmations[0].report.version,confirmations[1].report.version);
center=await api('btc',mp+'/center');assert.equal(center.report.status,'CONFIRMED');
assert.equal(center.history.filter(a=>a.kind==='CONFIRM').length,1);assert.ok(center.report.confirmedBy&&center.report.confirmedAt);
assert.equal(center.report.document.events.find(e=>e.id===goal).minute,12);
const rows=(await api('btc',p+'/standings')).rows,h=rows.find(r=>r.teamId===center.homeId),a=rows.find(r=>r.teamId===center.awayId);
assert.deepEqual([h.played,h.points,h.goalDifference],[1,3,1]);assert.deepEqual([a.played,a.points,a.goalDifference],[1,0,-1]);
const stats=await api('btc',p+'/match-statistics');assert.equal(stats.find(s=>s.playerId===away[0].id).goals,0);assert.equal(stats.find(s=>s.playerId===away[0].id).ownGoals,1);
assert.equal(stats.find(s=>s.playerId===home[1].id).assists,1);assert.equal(stats.find(s=>s.playerId===away[1].id).redCards,1);
await api('btc',mp+'/center/confirm',{version:0});assert.deepEqual(await api('btc',p+'/match-statistics'),stats);
await api('btc',mp+'/result',{homeScore:7,awayScore:7},400);assert.deepEqual((await api('btc',mp+'/result')).result,{homeScore:2,awayScore:1});
// Competing edit and submit cannot change a submitted snapshot.
await api('btc',rp+'/referee',{refereeId:referee.id});
let rd=await api('ref',rp+'/center');const raceDoc={homeLineup:away.slice(0,2).map(p=>p.id),awayLineup:home.slice(0,3).map(p=>p.id),events:[]};
const token=(await api(null,'/auth/login',{email:'ref@smoke.test',password:f.credentials.password})).accessToken;
const raw=async action=>{const r=await fetch(f.url+rp+'/center/'+action,{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify({version:rd.report.version,document:raceDoc})});await r.arrayBuffer();return r.status;};
const raceStatuses=await Promise.all([raw('draft'),raw('submit')]);assert.deepEqual(raceStatuses.sort(),[200,409]);
rd=await api('ref',rp+'/center');assert.equal(rd.report.version,1);assert.equal(rd.report.document.events.length,0);
for(const [i,match] of matches.entries()){const date=new Date();date.setUTCDate(date.getUTCDate()+2+i);await api('btc',`${p}/schedule/${match.id}/assignment`,{venueName:'Report Stadium',localDate:date.toISOString().slice(0,10),localTime:'17:00'});}
await api('btc',p+'/publication',{published:true});assert.deepEqual((await api(null,`/public/matches/${m.id}`)).score,{home:2,away:1,extraHome:null,extraAway:null,penaltyHome:null,penaltyAway:null});
const manifest={url:f.url,apiPort:f.apiPort,db:f.db,pid:f.pid,leagueId,fixtureId:m.id,raceFixtureId:race.id,credentials:{...f.credentials,ref:'ref@smoke.test',ref2:'unassigned@smoke.test'},homePlayers:home,awayPlayers:away,document:doc};
// Existing scores stay official during review, and confirmation replaces rather than adds a match.
f.sql(`INSERT INTO role_assignments(id,user_id,competition_id,role_code) SELECT gen_random_uuid(),id,'${legacy.split('/').at(-1)}','REFEREE' FROM users WHERE email='ref@smoke.test'`);
const lp=`${legacy}/schedule/${old.id}`;let lr=await api('btc',lp+'/referee',{refereeId:referee.id});
assert.deepEqual(lr.officialResult,{home:0,away:0});
const lh=lr.players.find(x=>x.teamId===lr.homeId),la=lr.players.find(x=>x.teamId===lr.awayId);
const ld={homeLineup:[lh.id],awayLineup:[la.id],events:[{id:randomUUID(),type:'GOAL',minute:5,playerId:lh.id}]};
lr=await api('ref',lp+'/center/submit',{version:lr.report.version,document:ld});assert.deepEqual(lr.officialResult,{home:0,away:0});
assert.ok((await api('btc',legacy+'/standings')).rows.every(r=>r.played===1&&r.points===1));
lr=await api('btc',lp+'/center/confirm',{version:lr.report.version});
assert.ok((await api('btc',legacy+'/standings')).rows.every(r=>r.played===1));
assert.equal(lr.history.find(a=>a.kind==='CONFIRM').snapshot.previousResult.homeScore,0);
fs.writeFileSync(process.env.FOOTLEAGUE_MC_MANIFEST||path.join(f.out,'match-center-fixture.json'),JSON.stringify(manifest,null,2));
fs.writeFileSync(path.join(f.out,'match-center-api.json'),JSON.stringify({passed:true,db:f.db,checks:['migration over previous schema and historical result','assignment permissions','draft reopen','submitted snapshot immutable','return reason and corrected minute','own goal excludes individual scoring','concurrent confirmation idempotent','save/submit concurrency','old score API blocked','public official result']},null,2));
console.log('Match Center API/PostgreSQL PASS');
