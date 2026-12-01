// Real PostgreSQL/API acceptance; --demo only prepares four approved teams on the running demo API.
import assert from 'node:assert/strict';
import {execFileSync, spawn} from 'node:child_process';
import {once} from 'node:events';
import {randomUUID} from 'node:crypto';
import {writeFileSync} from 'node:fs';
import net from 'node:net';
import path from 'node:path';

const demo=process.argv.includes('--demo');
const run=(exe,args,opts={})=>execFileSync(exe,args,{encoding:'utf8',windowsHide:true,...opts}).trim();
const docker=(...args)=>run('docker',args);
const container='footleague-postgres';
const user=docker('exec',container,'printenv','POSTGRES_USER');
const pass=docker('exec',container,'printenv','POSTGRES_PASSWORD');
const port=docker('port',container,'5432/tcp').split(/\r?\n/)[0].split(':').pop();
const db=demo?docker('exec',container,'printenv','POSTGRES_DB'):'footleague_schedule_'+randomUUID().replaceAll('-','');
const password=demo?process.env.FOOTLEAGUE_DEMO_PASSWORD:randomUUID();
if(!password)throw Error('Set FOOTLEAGUE_DEMO_PASSWORD for demo');
const env={...process.env,ConnectionStrings__Postgres:`Host=127.0.0.1;Port=${port};Database=${db};Username=${user};Password="${pass.replaceAll('"','""')}"`,ASPNETCORE_ENVIRONMENT:'Development',FOOTLEAGUE_DEMO_PASSWORD:password};
const api='backend/src/FootLeague.Api';
const cmd=(...args)=>run('dotnet',[path.resolve(api,'bin/Debug/net10.0/FootLeague.Api.dll'),...args],{env});
const ef=(...target)=>run('dotnet',['tool','run','dotnet-ef','database','update',...target,'--no-build','--project','backend/src/FootLeague.Infrastructure','--startup-project',api],{env});
const sql=q=>docker('exec',container,'psql','-XAt','-v','ON_ERROR_STOP=1','-U',user,'-d',db,'-c',q);
let server,url='http://localhost:5080';
async function req(token,route,body,status=200){
 const r=await fetch(url+route,{method:body===undefined?'GET':'POST',headers:{'Content-Type':'application/json',...(token?{Authorization:'Bearer '+token}:{})},body:JSON.stringify(body)});
 const text=await r.text();assert.equal(r.status,status,route+' '+text);return text?JSON.parse(text):null;
}
const login=async email=>(await req(null,'/auth/login',{email,password})).accessToken;
const createLeague=async(t,name)=>(await req(t,'/competitions',{name,startsOn:'2027-01-10',endsOn:'2027-03-14'},201)).id;
async function grant(league,email){env.FOOTLEAGUE_LEAGUE_ID=league;env.FOOTLEAGUE_MANAGER_EMAIL=email;cmd('--grant-manager');return login(email);}
async function team(manager,organizer,league,name,approve=true){
 const id=randomUUID(),route=`/competitions/${league}/teams/${id}`;
 await req(manager,`/competitions/${league}/teams`,{id,name});
 for(let i=1;i<=11;i++)await req(manager,route+'/players/'+randomUUID(),{playerCode:id.slice(0,8)+'-'+i,fullName:`Cầu thủ ${i}`});
 await req(manager,route+'/submit',{});
 if(approve)await req(organizer,route+'/decision',{approve:true});
 return {id,route};
}
function verify(s,n){
 assert.equal(s.generated,true);assert.equal(s.teamCount,n);
 const perLeg=n%2?n:n-1;assert.equal(s.rounds.length,2*perLeg);
 const ids=s.approvedTeams.map(t=>t.id),all=s.rounds.flatMap(r=>r.matches);
 assert.equal(all.length,n*(n-1));assert.equal(new Set(all.map(m=>m.id)).size,all.length);
 for(const a of ids)for(const b of ids.filter(b=>b!==a))assert.equal(all.filter(m=>m.homeTeamId===a&&m.awayTeamId===b).length,1);
 for(const r of s.rounds){
   assert.equal(r.matches.length,Math.floor(n/2));
   const playing=r.matches.flatMap(m=>[m.homeTeamId,m.awayTeamId]);assert.equal(new Set(playing).size,playing.length);
   assert.equal(r.leg,r.number<=perLeg?1:2);
   if(n%2)assert.deepEqual(ids.filter(t=>!playing.includes(t)),[r.byeTeamId]);else assert.equal(r.byeTeamId,null);
 }
 for(const a of ids)for(const leg of [1,2])assert.equal(s.rounds.filter(r=>r.leg===leg&&r.byeTeamId===a).length,n%2);
 for(const r of s.rounds.filter(r=>r.leg===1)){
   const back=s.rounds.find(x=>x.number===r.number+perLeg);
   for(const m of r.matches)assert.ok(back.matches.some(b=>b.homeTeamId===m.awayTeamId&&b.awayTeamId===m.homeTeamId));
 }
}
async function verifyAssignments(btc,manager,other,p,league){
 const initial=await req(btc,p),all=initial.rounds.flatMap(r=>r.matches);
 const a=initial.rounds[0].matches[0],b=initial.rounds[0].matches[1];
 const c=initial.rounds[1].matches.find(m=>[m.homeTeamId,m.awayTeamId].includes(a.homeTeamId));
 const route=m=>`${p}/${m.id}/assignment`;
 const slot=(venueName,localTime)=>({venueName,localDate:'2027-01-10',localTime});
 const read=()=>req(btc,p);
 const find=(s,m)=>s.rounds.flatMap(r=>r.matches).find(x=>x.id===m.id);
 assert.ok(all.every(m=>m.assignment===null));
 await req(btc,route(a),slot('Sân A','00:15'));
 assert.deepEqual(find(await read(),a).assignment,slot('Sân A','00:15'));
 assert.equal(sql(`select to_char(starts_at AT TIME ZONE 'UTC','YYYY-MM-DD HH24:MI') from schedule_assignments where fixture_id='${a.id}'`),'2027-01-09 17:15');
 await req(btc,route(a),slot('Sân A','08:30'));
 await req(btc,route(a),slot('Sân A','08:30')); // Exclude the edited fixture itself.
 let snapshot=await read();
 const venueError=await req(btc,route(b),slot('  sân   a  ','08:30'),400);assert.ok(venueError.errors.venueName);
 assert.deepEqual(await read(),snapshot);
 await req(btc,route(b),slot('Sân B','08:30'));snapshot=await read();
 const teamError=await req(btc,route(c),slot('Sân C','08:30'),400);assert.ok(teamError.errors.localTime);
 assert.deepEqual(await read(),snapshot);
 await req(btc,route(c),slot('Sân C','08:31')); // Different start times are allowed in 6.4.
 snapshot=await read();
 for(const [token,status] of [[manager,403],[other,403],[null,401]]){
  await req(token,route(a),slot('Forbidden','09:00'),status);assert.deepEqual(await read(),snapshot);
 }
 await req(btc,`${p}/${randomUUID()}/assignment`,slot('Sân D','09:00'),404);assert.deepEqual(await read(),snapshot);
 for(const invalid of [{venueName:'',localDate:'2027-01-10',localTime:'09:00'},slot('Sân D','24:00'),{...slot('Sân D','09:00'),localDate:'2027-02-30'}]){
  await req(btc,route(a),invalid,400);assert.deepEqual(await read(),snapshot);
 }
 const responses=await Promise.all([b,c].map(async m=>{
  const r=await fetch(url+route(m),{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+btc},body:JSON.stringify(slot('Sân chung','10:00'))});return r.status;
 }));
 assert.deepEqual([...responses].sort(),[200,400]);
 const after=await read();
 [b,c].forEach((m,i)=>assert.deepEqual(find(after,m).assignment,responses[i]===200?slot('Sân chung','10:00'):find(snapshot,m).assignment));
 const identity=s=>s.rounds.map(r=>({number:r.number,leg:r.leg,matches:r.matches.map(({assignment,...m})=>m)}));
 assert.deepEqual(identity(after),identity(initial));
 assert.deepEqual((await req(manager,p)).rounds,after.rounds);
 assert.equal(sql(`select count(*) from schedule_assignments where competition_id='${league}'`),'3');
 console.log('PASS 6.4 assignment: UTC+7 roundtrip, edit/self-exclusion, normalized venue collision, team collision, rollback, permissions, validation, concurrent writes, unchanged fixtures and manager GET');
}
try{
 if(!demo){
  docker('exec',container,'createdb','-U',user,db);ef('TeamRegistrations');cmd('--seed-demo');
  const socket=net.createServer();await new Promise(r=>socket.listen(0,'127.0.0.1',r));url='http://127.0.0.1:'+socket.address().port;await new Promise(r=>socket.close(r));
  server=spawn(path.resolve(api,'bin/Debug/net10.0/FootLeague.Api.exe'),['--urls',url],{env,windowsHide:true,stdio:'ignore'});
  for(let i=0;i<60;i++){try{if((await fetch(url+'/health')).ok)break;}catch{}await new Promise(r=>setTimeout(r,250));}
 }
 const btc=await login('btc@footleague.test');
 const base=await createLeague(btc,demo?'Demo Android 6.3 - 4 doi':'Migration 6.2 preservation');
 const managerEmail=demo?'hlv.android63@footleague.test':'manager63@test';
 const manager=await grant(base,managerEmail);
 const first=await team(manager,btc,base,demo?'Đại Bàng':'Preserved team');
 const before=await req(btc,first.route),leagueBefore=await req(btc,'/competitions/'+base);
 if(demo){
  for(const name of ['Hổ Vàng','Sư Tử','Rồng Đỏ'])await team(manager,btc,base,name);
  const data={competitionId:base,managerEmail,teams:await req(btc,`/competitions/${base}/teams`)};
  writeFileSync(process.env.FOOTLEAGUE_DEMO_OUTPUT,JSON.stringify(data,null,2));console.log('DEMO prepared',JSON.stringify(data));
 }else{
  ef();assert.deepEqual(await req(btc,first.route),before);assert.deepEqual(await req(btc,'/competitions/'+base),leagueBefore);
  console.log('PASS migration from 6.2 preserves competition, approved registration and 11 players:',db);
  sql("INSERT INTO users(id,email,display_name,password_hash,status,can_create_competitions) SELECT gen_random_uuid(),'other63@test','Other',password_hash,'ACTIVE',true FROM users LIMIT 1");
  const other=await login('other63@test');await createLeague(other,'Other organizer league');
  for(const n of [0,1,2,4,5]){
   const l=await createLeague(btc,'Schedule '+n),m=await grant(l,managerEmail),p=`/competitions/${l}/schedule`;
   for(let i=0;i<n;i++)await team(m,btc,l,'Đội '+i);
   const pending=await team(m,btc,l,'Pending team',false);
   const initial=await req(btc,p);assert.equal(initial.approvedTeams.length,n);
   await req(null,p,undefined,401);await req(null,p,{},401);
   await req(m,p,{},403);await req(other,p,undefined,403);await req(other,p,{},403);
   assert.deepEqual(await req(btc,p),initial);
   if(n<2){
    const err=await req(btc,p,{},400);assert.ok(err.errors.teams[0].includes(`${n} đội`));
    assert.equal(sql(`select count(*) from fixtures where competition_id='${l}'`),'0');assert.deepEqual(await req(btc,p),initial);
   }else{
    const responses=await Promise.all(Array.from({length:4},()=>req(btc,p,{})));
    const saved=await req(btc,p);verify(saved,n);for(const s of responses)assert.deepEqual(s,saved);
    assert.deepEqual(await req(btc,p,{}),saved);assert.equal(sql(`select count(*) from fixtures where competition_id='${l}'`),String(n*(n-1)));
    const seen=await req(m,p);assert.equal(seen.canGenerate,false);assert.deepEqual(seen.rounds,saved.rounds);
    await req(btc,pending.route+'/decision',{approve:true});
    for(const s of [await req(btc,p),await req(btc,p,{})]){assert.deepEqual(s.rounds,saved.rounds);assert.equal(s.teamCount,n);assert.equal(s.approvedTeams.length,n+1);}
    if(n===4)await verifyAssignments(btc,m,other,p,l);
   }
   console.log(`PASS ${n} approved + 1 pending: counts, pairs, reverse legs, byes, permissions, fresh GET${n>=2?', concurrent/repeated creation, additional approval':''}`);
  }
 }
}finally{
 if(server && server.exitCode===null){const ended=once(server,'exit');server.kill();await ended;}
 if(!demo)docker('exec',container,'dropdb','-U',user,db);
}
