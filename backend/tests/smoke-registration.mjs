// Run from the repository root after dotnet build.
import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { once } from 'node:events';
import { randomUUID } from 'node:crypto';
import net from 'node:net';
import path from 'node:path';

const db='footleague_test_'+randomUUID().replaceAll('-','');
const container='footleague-postgres';
const run=(exe,args,opts={})=>execFileSync(exe,args,{encoding:'utf8',windowsHide:true,...opts}).trim();
const docker=(...args)=>run('docker',args);
const user=docker('exec',container,'printenv','POSTGRES_USER');
const pass=docker('exec',container,'printenv','POSTGRES_PASSWORD');
const port=docker('port',container,'5432/tcp').split(/\r?\n/)[0].split(':').pop();
const sql=q=>docker('exec',container,'psql','-XAt','-v','ON_ERROR_STOP=1','-U',user,'-d',db,'-c',q);
const password=randomUUID();
const env={...process.env,ConnectionStrings__Postgres:`Host=127.0.0.1;Port=${port};Database=${db};Username=${user};Password="${pass.replaceAll('"','""')}"`,ASPNETCORE_ENVIRONMENT:'Development',FOOTLEAGUE_DEMO_PASSWORD:password};
const api='backend/src/FootLeague.Api';
const ef=(...target)=>run('dotnet',['tool','run','dotnet-ef','database','update',...target,'--no-build','--project','backend/src/FootLeague.Infrastructure','--startup-project',api],{env});
const cmd=(...args)=>run('dotnet',[path.resolve(api,'bin/Debug/net10.0/FootLeague.Api.dll'),...args],{env});
let server,url;
async function request(token,route,body,status=200){
  const res=await fetch(url+route,{method:body===undefined?'GET':'POST',headers:{'Content-Type':'application/json',...(token?{Authorization:'Bearer '+token}:{})},body:JSON.stringify(body)});
  const txt=await res.text();
  assert.equal(res.status,status,route+' '+(res.headers.get('content-type')?.includes('json')?txt:txt.split(/[\r\n]/)[0]));
  return txt?JSON.parse(txt):null;
}
const login=async email=>(await request(null,'/auth/login',{email,password})).accessToken;
const league=async(t,name)=>(await request(t,'/competitions',{name,startsOn:'2027-01-01',endsOn:'2027-03-01'},201)).id;
async function draft(token,l,name){
  const {id}=await request(token,`/competitions/${l}/teams`,{name,id:randomUUID()});
  return `/competitions/${l}/teams/${id}`;
}
const add=(t,p,code,status=200)=>request(t,p+'/players/'+randomUUID(),{playerCode:code,fullName:'Nguyễn Minh'},status);
docker('exec',container,'createdb','-U',user,db);
try{
  ef('InitialLeagues');
  cmd('--seed-demo');
  const socket=net.createServer();
  await new Promise(resolve=>socket.listen(0,'127.0.0.1',resolve));
  url='http://127.0.0.1:'+socket.address().port;
  await new Promise(resolve=>socket.close(resolve));
  server=spawn(path.resolve(api,'bin/Debug/net10.0/FootLeague.Api.exe'),['--urls',url],{env,windowsHide:true,stdio:'ignore'});
  for(let i=0;i<60;i++){
    try{if((await fetch(url+'/health')).ok)break;}catch{}
    await new Promise(r=>setTimeout(r,250));
  }
  const btc=await login('btc@footleague.test');
  // Seed the historical schema directly: the current API model contains newer columns.
  const legacyName='Giải từ schema 6.1', l=randomUUID();
  sql(`INSERT INTO competitions(id,name,format_code,status,timezone,starts_on,ends_on,created_by,version)
    SELECT '${l}','${legacyName.replaceAll("'","''")}','DOUBLE_ROUND_ROBIN','DRAFT','Asia/Ho_Chi_Minh','2027-01-01','2027-03-01',id,1 FROM users WHERE email='btc@footleague.test'`);
  sql(`INSERT INTO competition_rules(competition_id,match_duration_minutes,slot_buffer_minutes,minimum_rest_minutes,points_for_win,points_for_draw,points_for_loss,min_players_per_team,max_players_per_team) VALUES ('${l}',105,0,0,3,1,0,11,25)`);
  sql(`INSERT INTO role_assignments(id,user_id,competition_id,role_code) SELECT gen_random_uuid(),id,'${l}','ORGANIZER' FROM users WHERE email='btc@footleague.test'`);
  ef();
  assert.equal((await request(btc,'/competitions/'+l)).name,'Giải từ schema 6.1');
  console.log('PASS migration with existing competition',db);
  sql("INSERT INTO users(id,email,display_name,password_hash,status,can_create_competitions) SELECT gen_random_uuid(),'btc2@test','BTC2',password_hash,'ACTIVE',true FROM users LIMIT 1");
  const other=await login('btc2@test'), l2=await league(other,'Giải khác');
  for(const [email,id] of [['a@test',l],['b@test',l],['b@test',l2]]){
    env.FOOTLEAGUE_MANAGER_EMAIL=email;env.FOOTLEAGUE_LEAGUE_ID=id;cmd('--grant-manager');
  }
  const a=await login('a@test'),b=await login('b@test');
  assert.deepEqual((await request(a,'/competitions')).map(x=>x.id),[l]);
  assert.equal((await request(a,'/competitions/'+l)).canRegister,true);
  assert.equal((await request(a,'/competitions/'+l)).canReview,false);
  const pa=await draft(a,l,'Đại Bàng'),pb=await draft(b,l,'Sư Tử');
  const pa2=await draft(b,l2,'Rồng Đỏ');
  // Different codes with identical names remain distinct; edits survive a fresh GET.
  const temp = await add(b,pa2,'TEMP');
  await request(b,pa2+'/players/'+temp.id,{playerCode:'TEMP2',fullName:'Tên mới'});
  assert.equal((await request(b,pa2)).players[0].playerCode,'TEMP2');
  await request(b,pa2+'/players/'+temp.id+'/remove',{});
  assert.deepEqual((await request(b,pa2)).players,[]);
  const race=await Promise.all([pa,pb].map(async(p,i)=>{
    const resp=await fetch(url+p+'/players/'+randomUUID(),{method:'POST',headers:{Authorization:'Bearer '+[a,b][i],'Content-Type':'application/json'},body:JSON.stringify({playerCode:'shared',fullName:'Nguyễn Minh'})});
    const json=await resp.json();
    if(resp.status===400)assert.ok(json.errors.playerCode);
    return resp.status;
  }));
  assert.deepEqual(race.sort(),[200,400]);
  assert.equal(sql(`select count(*) from competition_team_players m join players p on p.id=m.player_id where m.competition_id='${l}' and p.identity_code='SHARED'`),'1');
  await add(b,pa2,'SHARED');
  console.log('PASS concurrent same code, reuse across leagues');
  async function fill(token,p,total,prefix){
    const n=(await request(token,p)).players.length;
    for(let i=n;i<total;i++)await add(token,p,prefix+i);
  }
  await fill(a,pa,10,'A');await fill(b,pb,26,'B');
  for(const [token,p,n] of [[a,pa,10],[b,pb,26]]){
    const before=await request(token,p);
    assert.equal(before.players.length,n);
    assert.equal(before.registrationStatus,'DRAFT');
    const err=await request(token,p+'/submit',{},400);
    assert.ok(err.errors.count[0].includes(String(n)));
    assert.deepEqual(await request(token,p),before);
  }
  let snap=await request(a,pa);
  await request(null,pa+'/submit',{},401);assert.deepEqual(await request(a,pa),snap);
  await request(null,pa,undefined,401);assert.deepEqual(await request(a,pa),snap);
  await request(btc,pa+'/decision',{approve:true},400);assert.deepEqual(await request(a,pa),snap);
  await request(b,pa+'/submit',{},403);assert.deepEqual(await request(a,pa),snap);
  await add(b,pa,'UNAUTHORIZED',403);assert.deepEqual(await request(a,pa),snap);
  await request(b,pa,undefined,404);assert.deepEqual(await request(a,pa),snap);
  await add(a,pa,'A11');
  const beforeSubmit=await request(a,pa);
  assert.equal(beforeSubmit.players.length,11);
  assert.equal(new Set(beforeSubmit.players.map(p=>p.fullName)).size,1);
  await Promise.all([request(a,pa+'/submit',{}),request(a,pa+'/submit',{})]);
  snap=await request(a,pa);
  assert.equal(snap.registrationStatus,'PENDING');
  assert.deepEqual(snap.players,beforeSubmit.players);
  assert.deepEqual((await request(btc,`/competitions/${l}/teams`)).map(x=>x.id),[pa.split('/').pop()]);
  assert.deepEqual((await request(b,`/competitions/${l}/teams`)).map(x=>x.id),[pb.split('/').pop()]);
  await request(other,pa+'/decision',{approve:true},403);assert.deepEqual(await request(a,pa),snap);
  assert.deepEqual((await request(btc,pa)).players,snap.players);
  await request(btc,pa+'/decision',{approve:true});
  for(const who of [a,btc]){
    const data=await request(who,pa);assert.equal(data.registrationStatus,'APPROVED');assert.deepEqual(data.players,snap.players);
  }
  const roster=(await request(b,pb)).players;
  await request(b,pb+'/players/'+roster[0].id+'/remove',{});
  const member=roster[1];
  const editPath=pb+'/players/'+member.id;
  const edit={playerCode:member.playerCode,fullName:'Tên đã sửa'};
  const editResult=fetch(url+editPath,{method:'POST',headers:{Authorization:'Bearer '+b,'Content-Type':'application/json'},body:JSON.stringify(edit)});
  await request(b,pb+'/submit',{});
  const editStatus=(await editResult).status;
  assert.ok([200,400].includes(editStatus));
  const frozen=(await request(btc,pb)).players;
  assert.equal(frozen.length,25);
  assert.equal(frozen.find(p=>p.id===member.id).fullName,editStatus===200?edit.fullName:member.fullName);
  await request(b,editPath,edit,400);assert.deepEqual((await request(b,pb)).players,frozen);
  await request(btc,pb+'/decision',{approve:false,reason:' '},400);
  assert.equal((await request(b,pb)).registrationStatus,'PENDING');
  await request(btc,pb+'/decision',{approve:false,reason:'Thiếu xác nhận của đội'});
  for(const who of [b,btc]){
    const data=await request(who,pb);assert.equal(data.registrationStatus,'REJECTED');assert.deepEqual(data.players,frozen);assert.equal(data.rejectionReason,'Thiếu xác nhận của đội');
  }
  console.log('PASS 10/11/25/26, same name, permissions, double submit, racing edit, frozen rosters, approval/rejection and fresh GETs');
}finally{
  if(server && server.exitCode===null && server.signalCode===null){const exit=once(server,'exit');server.kill();await exit;}
  docker('exec',container,'dropdb','-U',user,db);
}
