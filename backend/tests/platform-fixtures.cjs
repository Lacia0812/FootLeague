// All fixture writes are isolated in a new database; never reuse production/demo data.
const {execFileSync,spawn}=require('node:child_process');
const {randomUUID}=require('node:crypto');
const net=require('node:net'),fs=require('node:fs'),path=require('node:path');
const root=path.resolve(__dirname,'../..'),out=path.join(__dirname,'.artifacts');
const run=(exe,args,env=process.env)=>{
  try{return execFileSync(exe,args,{cwd:root,env,encoding:'utf8',windowsHide:true,stdio:['ignore','pipe','pipe']}).trim();}
  catch(e){throw Error(`${exe} ${args[0]} failed:\n`+(e.stdout||e.stderr||e.message).toString().split(/\r?\n/).filter(l=>/error|failed|exception/i.test(l)).slice(0,8).join('\n'));}
};
async function fixtures(){
  fs.mkdirSync(out,{recursive:true});
  const container=process.env.FOOTLEAGUE_POSTGRES_CONTAINER||'footleague-postgres',docker=(...args)=>run('docker',args);
  const user=docker('exec',container,'printenv','POSTGRES_USER'),pass=docker('exec',container,'printenv','POSTGRES_PASSWORD');
  const port=docker('port',container,'5432/tcp').split(/\r?\n/)[0].split(':').pop(),db='footleague_smoke_'+randomUUID().replaceAll('-',''),password=randomUUID();
  const env={...process.env,ConnectionStrings__Postgres:`Host=127.0.0.1;Port=${port};Database=${db};Username=${user};Password="${pass.replaceAll('"','""')}"`,ASPNETCORE_ENVIRONMENT:'Development',FOOTLEAGUE_DEMO_PASSWORD:password};
  const project='backend/src/FootLeague.Api';
  run('dotnet',['build','backend/FootLeague.sln','--nologo']);run('dotnet',['tool','restore']);
  docker('exec',container,'createdb','-U',user,db);
  run('dotnet',['tool','run','dotnet-ef','database','update','--no-build','--project','backend/src/FootLeague.Infrastructure','--startup-project',project],env);
  const dll=path.join(root,project,'bin/Debug/net10.0/FootLeague.Api.dll');run('dotnet',[dll,'--seed-demo'],env);
  const runtime=path.join(out,'runtime-'+db);fs.cpSync(path.dirname(dll),runtime,{recursive:true});
  const sql=q=>docker('exec',container,'psql','-XAt','-v','ON_ERROR_STOP=1','-U',user,'-d',db,'-c',q);
  for(const email of ['a@smoke.test','b@smoke.test','other@smoke.test'])sql(`INSERT INTO users(id,email,display_name,password_hash,status,can_create_competitions) SELECT gen_random_uuid(),'${email}','Smoke',password_hash,'ACTIVE',true FROM users LIMIT 1`);
  const socket=net.createServer();await new Promise(r=>socket.listen(0,'0.0.0.0',r));const apiPort=socket.address().port;await new Promise(r=>socket.close(r));
  const url='http://127.0.0.1:'+apiPort;
  let pid;
  if(process.platform==='win32'){
    // Start-Process releases inherited PowerShell pipes; a detached grandchild can
    // otherwise keep `powershell -File smoke-public-platform.ps1` waiting forever.
    const quote=x=>"'"+String(x).replaceAll("'","''")+"'";
    const launcher=path.join(runtime,'run-api.cmd');
    fs.writeFileSync(launcher,`@echo off\r\ndotnet "${path.join(runtime,'FootLeague.Api.dll')}" --urls http://0.0.0.0:${apiPort} > "${path.join(runtime,'api.log')}" 2>&1\r\n`);
    const command=`(Start-Process -FilePath cmd.exe -ArgumentList @('/d','/c',${quote('""'+launcher+'""')}) -WorkingDirectory ${quote(root)} -WindowStyle Hidden -PassThru).Id`;
    pid=Number(run('powershell',['-NoProfile','-Command',command],env));
  }else{
    const log=fs.openSync(path.join(runtime,'api.log'),'a');
    const server=spawn('dotnet',[path.join(runtime,'FootLeague.Api.dll'),'--urls','http://0.0.0.0:'+apiPort],{cwd:root,env,detached:true,stdio:['ignore',log,log]});server.unref();fs.closeSync(log);pid=server.pid;
  }
  let healthy=false;for(let i=0;i<100;i++){try{const response=await fetch(url+'/health');healthy=response.ok;await response.arrayBuffer();if(healthy)break;}catch{}await new Promise(r=>setTimeout(r,200));}
  if(!healthy)throw Error('Test API unhealthy; see '+path.join(runtime,'api.log'));
  if(process.platform==='win32'){
    const child=run('powershell',['-NoProfile','-Command',`Get-CimInstance Win32_Process -Filter "ParentProcessId=${pid} AND Name='dotnet.exe'" | Select-Object -First 1 -ExpandProperty ProcessId`]);
    if(child)pid=Number(child);
  }
  const tokens={},credentials={btc:'btc@footleague.test',a:'a@smoke.test',b:'b@smoke.test',other:'other@smoke.test',password};
  async function api(role,route,body,expected=200){
    const res=await fetch(url+route,{method:body===undefined?'GET':'POST',headers:{'Content-Type':'application/json',...(tokens[role]?{Authorization:'Bearer '+tokens[role]}:{})},body:JSON.stringify(body)});
    const text=await res.text();if(res.status!==expected)throw Error(`${route}: expected ${expected}, got ${res.status}: ${res.headers.get('content-type')?.includes('json')?text:text.split(/[\r\n]/)[0]}`);return text?JSON.parse(text):null;
  }
  for(const role of ['btc','a','b','other'])tokens[role]=(await api(null,'/auth/login',{email:credentials[role],password})).accessToken;
  async function league(name,formatCode='KNOCKOUT',cup={}){
    const today=new Date(),end=new Date(today);end.setUTCDate(end.getUTCDate()+30);
    const id=(await api('btc','/competitions',{name,formatCode,cup,startsOn:today.toISOString().slice(0,10),endsOn:end.toISOString().slice(0,10)},201)).id;
    for(const email of [credentials.a,credentials.b])sql(`INSERT INTO role_assignments(id,user_id,competition_id,role_code) SELECT gen_random_uuid(),id,'${id}','TEAM_MANAGER' FROM users WHERE email='${email}'`);
    return '/competitions/'+id;
  }
  async function team(p,name,role='a',approved=true){
    const id=randomUUID(),r=`${p}/teams/${id}`;await api(role,p+'/teams',{id,name});
    if(approved){for(let i=1;i<=11;i++)await api(role,`${r}/players/${randomUUID()}`,{playerCode:`SMOKE-${id}-${i}`,fullName:`Private player ${i}`});await api(role,r+'/submit',{});await api('btc',r+'/decision',{approve:true});}
    return id;
  }
  async function cup(name,count,options={},format='KNOCKOUT'){
    const p=await league(name,format,options),ids=[];for(let i=0;i<count;i++)ids.push(await team(p,'Team '+(i+1)));
    await api('btc',p+'/tournament/generate',{seeds:ids});return p;
  }
  const migrate=target=>run('dotnet',['tool','run','dotnet-ef','database','update',...(target?[target]:[]),'--no-build','--project','backend/src/FootLeague.Infrastructure','--startup-project',project],env);
  const login=async(role,email)=>{tokens[role]=(await api(null,'/auth/login',{email,password})).accessToken;};
  return {api,league,team,cup,credentials,url,db,pid,apiPort,out,runId:db.slice(-8),sql,migrate,login};
}
module.exports={fixtures,root,out};
