import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import infra from './platform-fixtures.cjs';
const f=await infra.fixtures(),{api,league,team,cup}=f;
const get=p=>api('btc',p+'/tournament'),score=(p,m,s,e=200)=>api('btc',`${p}/tournament/matches/${m.id}/result`,s,e);
const publish=p=>api('btc',p+'/publication',{published:true}),pub=p=>api(null,'/public'+p);
const privateKeys=/"(?:password|playerCode|fullName|rejectionReason|decisionReason|decisionHistory|decidedBy|email|players)"/;
const p=await league('League '+f.runId,'DOUBLE_ROUND_ROBIN');
for(let i=0;i<4;i++)await team(p,'League team '+(i+1));
await api(null,'/public'+p,undefined,404);const schedule=await api('btc',p+'/schedule',{});
await api('btc',p+'/publication',{published:true},400);
for(const [i,m] of schedule.rounds.flatMap(r=>r.matches).entries()){
 const date=new Date();date.setUTCDate(date.getUTCDate()+1+Math.floor(i/2));
 await api('btc',`${p}/schedule/${m.id}/assignment`,{venueName:'Smoke Stadium',localDate:date.toISOString().slice(0,10),localTime:i%2?'19:30':'17:30'});
}
const match=schedule.rounds[0].matches[0];await api('btc',`${p}/schedule/${match.id}/result`,{homeScore:2,awayScore:1});
await api('a',p+'/publication',{published:true},403);await api('other',p+'/publication',{published:true},403);
await publish(p);assert.equal((await pub(p)).matches.length,12);assert.ok(!privateKeys.test(JSON.stringify(await pub(p))));
await api('btc',`${p}/schedule/${match.id}/result`,{homeScore:3,awayScore:1});assert.equal((await api(null,'/public/matches/'+match.id)).score.home,3);
await api('btc',p+'/publication',{published:false});await api(null,'/public'+p,undefined,404);await api(null,'/public/matches/'+match.id,undefined,404);await publish(p);

// 1: own drafts stay readable, but no drafts enter the cup projection.
const privacy=await cup('Privacy '+f.runId,2),da=await team(privacy,'Draft A','a',false),db=await team(privacy,'Draft B','b',false);
assert.equal((await api('a',`${privacy}/teams/${da}`)).name,'Draft A');
for(const role of ['a','b','btc']){const data=await api(role,privacy+'/tournament');assert.equal(data.teams.length,2);assert.ok(!JSON.stringify(data).includes(da));assert.ok(!JSON.stringify(data).includes(db));assert.ok(!JSON.stringify(data).includes('Draft B'));}
await api('a',`${privacy}/teams/${db}`,undefined,404);

// 2: explicitly reverse default ordering and check all three consumers.
const groups=await cup('Groups '+f.runId,4,{groupCount:2,qualifyPerGroup:1},'GROUP_KNOCKOUT');
let g=await get(groups);for(const m of g.state.groups.flatMap(g=>g.matches))await score(groups,m,{home:0,away:0});
g=await get(groups);const orders=g.tables.map(rows=>{assert.ok(rows.every(r=>r.rank===1));return rows.map(r=>r.teamId).reverse();});
for(const [i,order] of orders.entries())await api('btc',groups+'/tournament/decision',{group:i,order,reason:'Reverse tied default order for regression'});
g=await get(groups);for(const [i,rows] of g.tables.entries()){assert.deepEqual(rows.map(r=>r.teamId),orders[i]);assert.deepEqual(rows.map(r=>r.rank),[1,2]);}
await api('btc',groups+'/tournament/qualify',{});g=await get(groups);assert.equal(g.state.nodes[0].home,orders[0][0]);assert.equal(g.state.nodes[0].away,orders[1][0]);
await publish(groups);const publicGroups=await pub(groups);for(const [i,group] of publicGroups.groups.entries())assert.deepEqual(group.rows.map(r=>[r.teamId,r.rank]),orders[i].map((id,j)=>[id,j+1]));assert.ok(!privateKeys.test(JSON.stringify(publicGroups)));

// 3: distinct raw 90-minute, extra-time, shootout and two-leg aggregate fields.
const extra=await cup('ExtraTime '+f.runId,2,{extraTime:true}),em=(await get(extra)).state.nodes[0].matches[0];
await score(extra,em,{home:1,away:1,extraHome:1,extraAway:0});await publish(extra);
assert.deepEqual((await api(null,'/public/matches/'+em.id)).score,{home:1,away:1,extraHome:1,extraAway:0,penaltyHome:null,penaltyAway:null});
const penalties=await cup('Penalties '+f.runId,2,{extraTime:true}),pm=(await get(penalties)).state.nodes[0].matches[0];
await score(penalties,pm,{home:1,away:1,extraHome:0,extraAway:0,penaltyHome:5,penaltyAway:4});await publish(penalties);
const aggregate=await cup('Aggregate '+f.runId,2,{legs:2,finalSingle:false}),am=(await get(aggregate)).state.nodes[0].matches;
await score(aggregate,am[0],{home:2,away:0});await score(aggregate,am[1],{home:1,away:0});await publish(aggregate);
assert.deepEqual([(await pub(aggregate)).matches[0].aggregate.home,(await pub(aggregate)).matches[0].aggregate.away],[2,1]);

// 4: clear stale shootout; a scored dependent match rolls the entire correction back.
const correction=await cup('Correction '+f.runId,4,{legs:2,finalSingle:true});let c=await get(correction);
const first=c.state.nodes[0].matches[0],second=c.state.nodes[0].matches[1],other=c.state.nodes[1].matches;
await score(correction,first,{home:1,away:0});await score(correction,second,{home:1,away:0,penaltyHome:5,penaltyAway:4});
await score(correction,other[0],{home:2,away:0});await score(correction,other[1],{home:0,away:1});
await score(correction,first,{home:2,away:0});c=await get(correction);assert.equal(c.state.nodes[0].winner,first.home);assert.equal(c.state.nodes[0].matches[1].score.penaltyHome,null);
await publish(correction);const cp=await pub(correction);assert.equal(cp.matches.find(m=>m.id===second.id).score.penaltyHome,null);assert.deepEqual([cp.matches.find(m=>m.id===first.id).aggregate.home,cp.matches.find(m=>m.id===first.id).aggregate.away],[2,1]);
await score(correction,first,{home:1,away:0});await score(correction,second,{home:1,away:0,penaltyHome:5,penaltyAway:4});
const final=(await get(correction)).state.nodes.at(-1).matches[0];await score(correction,final,{home:1,away:0});
const before=(await get(correction)).state,publicBefore=await pub(correction);await score(correction,first,{home:2,away:0},400);
assert.deepEqual((await get(correction)).state,before);assert.deepEqual(await pub(correction),publicBefore);
const id=p=>p.split('/').at(-1);
const manifest={url:f.url,apiPort:f.apiPort,db:f.db,pid:f.pid,credentials:f.credentials,leagueId:id(p),leagueName:'League '+f.runId,matchId:match.id,
 extraId:id(extra),extraMatch:em.id,penaltyId:id(penalties),penaltyMatch:pm.id,aggregateId:id(aggregate),aggregateMatch:am[1].id,groupId:id(groups),orders};
fs.writeFileSync(path.join(f.out,'fixture.json'),JSON.stringify(manifest,null,2));
fs.writeFileSync(path.join(f.out,'api-verification.json'),JSON.stringify({passed:true,db:f.db,checks:['two-manager draft privacy','reverse official order in three consumers','separate extra time penalties aggregate','old shootout cleared','dependent correction rolled back','public auth publication regression']},null,2));
console.log('API/PostgreSQL regression PASS; fixture: backend/tests/.artifacts/fixture.json');
