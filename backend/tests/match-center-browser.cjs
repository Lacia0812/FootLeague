const fs=require('node:fs'),path=require('node:path'),net=require('node:net'),assert=require('node:assert/strict');
const {createRequire}=require('node:module'),{spawn,execFileSync}=require('node:child_process');
const root=path.resolve(__dirname,'../..'),out=path.join(__dirname,'.artifacts'),web=path.join(root,'apps/web-admin');
const req=createRequire(path.join(web,'package.json')),{chromium}=req('playwright');let server,browser,f;
(async()=>{
 const manifest=process.env.FOOTLEAGUE_MC_MANIFEST||path.join(out,'match-center-fixture.json');
 if(!fs.existsSync(manifest))execFileSync(process.execPath,[path.join(__dirname,'match-center.mjs')],{cwd:root,stdio:'pipe',windowsHide:true});
 f=await (await import('./match-center-ui-fixtures.mjs')).provisionUI(JSON.parse(fs.readFileSync(manifest,'utf8')),manifest);
 const socket=net.createServer();await new Promise(r=>socket.listen(0,'127.0.0.1',r));const port=socket.address().port;await new Promise(r=>socket.close(r));const base='http://127.0.0.1:'+port;
 const log=fs.openSync(path.join(out,'mc-web.log'),'a');server=spawn(process.execPath,[req.resolve('next/dist/bin/next'),'start','--hostname','127.0.0.1','--port',String(port)],{cwd:web,windowsHide:true,env:{...process.env,FOOTLEAGUE_API_URL:f.url},stdio:['ignore',log,log]});fs.closeSync(log);
 let ready=false;for(let i=0;i<100;i++){try{const response=await fetch(base+'/api/health');ready=response.ok;await response.arrayBuffer();if(ready)break;}catch{}await new Promise(r=>setTimeout(r,250));}assert.ok(ready,'Web not ready');
 browser=await chromium.launch({headless:true,...(process.env.PLAYWRIGHT_CHANNEL?{channel:process.env.PLAYWRIGHT_CHANNEL}:{})});
 const org=await browser.newPage({viewport:{width:1440,height:1000}}),ref=await browser.newPage({viewport:{width:390,height:844}}),guest=await browser.newPage();
 const errors=[];for(const p of [org,ref,guest])p.on('pageerror',e=>errors.push(e.message));
 async function login(p,role){await p.goto(base+'/tai-khoan');await p.getByLabel('Email',{exact:true}).fill(f.credentials[role]);await p.getByLabel('Mật khẩu',{exact:true}).fill(f.credentials.password);await p.getByRole('button',{name:'Đăng nhập',exact:true}).click();await p.getByRole('button',{name:'Đổi tài khoản',exact:true}).waitFor();}
 await login(org,'btc');const ui=f.webUI,route=`/giai/${ui.leagueId}/bien-ban/${ui.fixtureId}`;
 await org.goto(base+`/giai/${ui.leagueId}/quan-ly`);await org.locator(`a[href="${route}"]`).click();
 await org.getByLabel('Trọng tài',{exact:true}).selectOption(ui.refereeId);await org.getByRole('button',{name:'Phân công',exact:true}).click();
 await org.getByText('Biên bản · Nháp',{exact:true}).waitFor();
 const token=(await (await fetch(f.url+'/auth/login',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({email:f.credentials.btc,password:f.credentials.password})})).json()).accessToken;
 const get=async p=>{const r=await fetch(f.url+p,{headers:{Authorization:'Bearer '+token}});assert.ok(r.ok);return r.json();};
 const centerPath=`/competitions/${ui.leagueId}/schedule/${ui.fixtureId}/center`,d=await get(centerPath);
 const home=d.players.filter(p=>p.teamId===d.homeId),away=d.players.filter(p=>p.teamId===d.awayId);
 await login(ref,'ref');await ref.getByRole('heading',{name:'Trận được phân công',exact:true}).waitFor();await ref.locator(`a[href="${route}"]`).click();
 await ref.getByRole('group',{name:'Danh sách thi đấu · Team A',exact:true}).getByLabel(home[0].fullName,{exact:true}).check();
 for(const p of away.slice(0,2))await ref.getByRole('group',{name:'Danh sách thi đấu · Team B',exact:true}).getByLabel(p.fullName,{exact:true}).check();
 for(const [i,type,player] of [[0,'GOAL',home[0]],[1,'OWN_GOAL',away[0]],[2,'GOAL',away[1]]]){
  await ref.getByRole('button',{name:'Thêm sự kiện',exact:true}).click();const e=ref.getByRole('group',{name:`Sự kiện ${i+1}`,exact:true});
  await e.getByLabel('Loại sự kiện',{exact:true}).selectOption(type);await e.getByLabel('Phút',{exact:true}).fill(String((i+1)*10));await e.getByLabel('Cầu thủ',{exact:true}).selectOption(player.id);
 }
 await ref.getByRole('button',{name:'Lưu nháp',exact:true}).click();await ref.getByText(/Tỷ số từ sự kiện: /).filter({hasText:'2–1'}).waitFor();
 await ref.reload();await ref.getByRole('group',{name:'Sự kiện 3',exact:true}).waitFor();await ref.screenshot({path:path.join(out,'mc-ref-draft.png'),fullPage:true});
 await ref.getByRole('button',{name:'Gửi biên bản',exact:true}).click();await ref.getByText('Biên bản · Chờ BTC xác nhận',{exact:true}).waitFor();
 assert.ok((await get(`/competitions/${ui.leagueId}/standings`)).rows.every(r=>r.played===0));
 await org.reload();await org.getByLabel('Lý do trả lại',{exact:true}).fill('Sửa phút bàn đầu thành 12');await org.getByRole('button',{name:'Trả lại',exact:true}).click();
 await ref.reload();await ref.getByText('Lý do trả lại: Sửa phút bàn đầu thành 12',{exact:true}).waitFor();await ref.getByRole('group',{name:'Sự kiện 1',exact:true}).getByLabel('Phút',{exact:true}).fill('12');
 await ref.getByRole('button',{name:'Gửi biên bản',exact:true}).click();await ref.getByText('Biên bản · Chờ BTC xác nhận',{exact:true}).waitFor();
 await org.reload();await org.getByRole('button',{name:'Xác nhận',exact:true}).click();await org.getByText('Biên bản · Đã xác nhận',{exact:true}).waitFor();
 const done=await get(centerPath);assert.equal(done.report.document.events[0].minute,12);assert.deepEqual(done.officialResult,{home:2,away:1});
 const rows=(await get(`/competitions/${ui.leagueId}/standings`)).rows;assert.deepEqual(rows.map(r=>[r.played,r.points,r.goalDifference]),[[1,3,1],[1,0,-1]]);
 await guest.goto(base+`/tran/${ui.fixtureId}`);await guest.locator('.score:visible').getByText('2 : 1',{exact:true}).waitFor();
 await org.screenshot({path:path.join(out,'mc-confirmed.png'),fullPage:true});assert.deepEqual(errors,[]);
 fs.writeFileSync(path.join(out,'match-center-browser.json'),JSON.stringify({passed:true,checks:['BTC assignment from match','referee assigned list and draft reopen','submitted result not counted','return reason and minute correction','confirmation and standings','guest official result'],pageErrors:errors},null,2));
 console.log('Match Center browser/API PASS');
})().catch(e=>{console.error(f?e.message.replaceAll(f.credentials.password,'[REDACTED]'):e.message);process.exitCode=1;}).finally(async()=>{if(browser)await browser.close();if(server)server.kill();});
