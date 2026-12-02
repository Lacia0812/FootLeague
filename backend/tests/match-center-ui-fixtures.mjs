import {execFileSync} from 'node:child_process';
import {randomUUID} from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
export async function provisionUI(f,manifestPath){
 if(!f.db.startsWith('footleague_smoke_'))throw Error('Only isolated smoke databases are allowed');
 const container=process.env.FOOTLEAGUE_POSTGRES_CONTAINER||'footleague-postgres';
 const docker=(...a)=>execFileSync('docker',a,{encoding:'utf8',windowsHide:true}).trim();
 const user=docker('exec',container,'printenv','POSTGRES_USER');
 const sql=q=>docker('exec',container,'psql','-XAt','-v','ON_ERROR_STOP=1','-U',user,'-d',f.db,'-c',q);
 const tokens={};
 async function api(role,p,body,expected=200){const r=await fetch(f.url+p,{method:body===undefined?'GET':'POST',headers:{'Content-Type':'application/json',...(tokens[role]?{Authorization:'Bearer '+tokens[role]}:{})},body:JSON.stringify(body)});if(r.status!==expected)throw Error(`UI fixture ${p}: ${r.status}`);return r.json();}
 for(const role of ['btc','a','ref'])tokens[role]=(await api(null,'/auth/login',{email:f.credentials[role],password:f.credentials.password})).accessToken;
 async function create(prefix,prepared){
  const suffix=randomUUID().slice(0,6),name=`${prefix} ${suffix}`,today=new Date(),end=new Date(today);end.setUTCDate(end.getUTCDate()+30);
  const id=(await api('btc','/competitions',{name,formatCode:'DOUBLE_ROUND_ROBIN',startsOn:today.toISOString().slice(0,10),endsOn:end.toISOString().slice(0,10)},201)).id,p='/competitions/'+id;
  for(const [email,role] of [[f.credentials.a,'TEAM_MANAGER'],[f.credentials.ref,'REFEREE']])
   sql(`INSERT INTO role_assignments(id,user_id,competition_id,role_code) SELECT gen_random_uuid(),id,'${id}','${role}' FROM users WHERE email='${email}'`);
  for(const name of ['Team A','Team B']){const tid=randomUUID(),tp=p+'/teams/'+tid;await api('a',p+'/teams',{id:tid,name});for(let i=1;i<=11;i++)await api('a',tp+'/players/'+randomUUID(),{playerCode:`UI-${tid}-${i}`,fullName:'Player '+i});await api('a',tp+'/submit',{});await api('btc',tp+'/decision',{approve:true});}
  const schedule=await api('btc',p+'/schedule',{}),matches=schedule.rounds.flatMap(r=>r.matches),match=matches.find(m=>m.homeTeamName==='Team A');
  const candidates=await api('btc',p+'/referees'),referee=candidates.find(r=>r.email===f.credentials.ref);
  for(const [i,m] of matches.entries()){const date=new Date();date.setUTCDate(date.getUTCDate()+2+i);await api('btc',p+`/schedule/${m.id}/assignment`,{venueName:'Match Center Stadium',localDate:date.toISOString().slice(0,10),localTime:'17:00'});}
  await api('btc',p+'/publication',{published:true});
  let home=[],away=[];
  if(prepared){let d=await api('btc',p+`/schedule/${match.id}/referee`,{refereeId:referee.id});
   home=d.players.filter(p=>p.teamId===d.homeId);away=d.players.filter(p=>p.teamId===d.awayId);
   const document={homeLineup:[home[0].id],awayLineup:[away[0].id,away[1].id],events:[
    {id:randomUUID(),type:'GOAL',minute:10,playerId:home[0].id},
    {id:randomUUID(),type:'OWN_GOAL',minute:20,playerId:away[0].id},
    {id:randomUUID(),type:'GOAL',minute:30,playerId:away[1].id},
   ]};
   d=await api('ref',p+`/schedule/${match.id}/center/submit`,{version:d.report.version,document});
   await api('btc',p+`/schedule/${match.id}/center/return`,{version:d.report.version,reason:'Correct first goal minute to 12'});
  }
  return {leagueId:id,fixtureId:match.id,name,refereeId:referee.id,homePlayers:home,awayPlayers:away};
 }
 f.webUI=await create('WebMatchCenter',false);f.androidUI=await create('AndroidMatchCenter',true);
 fs.writeFileSync(manifestPath,JSON.stringify(f,null,2));return f;
}
