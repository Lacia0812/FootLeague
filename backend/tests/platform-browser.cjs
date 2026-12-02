const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict');
const {createRequire}=require('node:module'),{spawn,execFileSync}=require('node:child_process'),net=require('node:net');
const root=path.resolve(__dirname,'../..'),out=path.join(__dirname,'.artifacts');
const web=path.join(root,'apps/web-admin'),webRequire=createRequire(path.join(web,'package.json'));
const {chromium}=webRequire('playwright');
let server,browser,fixture;
async function login(page,email,password){
 await page.goto(base+'/tai-khoan');await page.getByLabel('Email',{exact:true}).fill(email);
 await page.getByLabel('Mật khẩu',{exact:true}).fill(password);await page.getByRole('button',{name:'Đăng nhập',exact:true}).click();
 await page.getByRole('button',{name:'Đổi tài khoản',exact:true}).waitFor();
}
let base;
(async()=>{
 if(!process.env.FOOTLEAGUE_FIXTURE_MANIFEST)execFileSync(process.execPath,[path.join(__dirname,'public-platform.mjs')],{cwd:root,windowsHide:true,stdio:'pipe'});
 fixture=JSON.parse(fs.readFileSync(process.env.FOOTLEAGUE_FIXTURE_MANIFEST||path.join(out,'fixture.json'),'utf8'));
 const v=fixture,socket=net.createServer();await new Promise(r=>socket.listen(0,'127.0.0.1',r));const port=socket.address().port;await new Promise(r=>socket.close(r));base='http://127.0.0.1:'+port;
 const log=fs.openSync(path.join(out,'web.log'),'a');
 server=spawn(process.execPath,[webRequire.resolve('next/dist/bin/next'),'start','--hostname','127.0.0.1','--port',String(port)],{cwd:web,windowsHide:true,env:{...process.env,FOOTLEAGUE_API_URL:v.url},stdio:['ignore',log,log]});fs.closeSync(log);
 let ready=false;for(let i=0;i<100;i++){try{const response=await fetch(base+'/api/health');ready=response.ok;await response.arrayBuffer();if(ready)break;}catch{}await new Promise(r=>setTimeout(r,250));}assert.ok(ready,'Web did not start; see .artifacts/web.log');
 browser=await chromium.launch({headless:true,...(process.env.PLAYWRIGHT_CHANNEL?{channel:process.env.PLAYWRIGHT_CHANNEL}:{})});
 const guest=await browser.newContext({viewport:{width:1440,height:1000}}),btc=await browser.newContext({viewport:{width:1440,height:1000}});
 const g=await guest.newPage(),b=await btc.newPage(),errors=[];
 for(const p of [g,b])p.on('pageerror',e=>errors.push(e.message));
 await g.goto(base);await g.getByRole('textbox',{name:'Tìm giải',exact:true}).fill(v.leagueName);
 await g.locator(`a[href="/giai/${v.leagueId}"]`).first().click();await g.waitForURL(`**/giai/${v.leagueId}`);
 await g.getByRole('button',{name:'Bảng xếp hạng',exact:true}).click();assert.equal(await g.locator('tbody tr').count(),4);
 assert.equal(await g.getByRole('link',{name:'Quản lý giải ↗',exact:true}).count(),0);
 await login(b,v.credentials.btc,v.credentials.password);await b.goto(base+`/giai/${v.leagueId}/quan-ly`);
 const target=b.locator(`[data-manage-match="${v.matchId}"]`);await target.getByRole('button',{name:'Sửa kết quả',exact:true}).click();
 const dialog=b.getByRole('dialog');await dialog.locator('input').nth(0).fill('4');await dialog.locator('input').nth(1).fill('2');await dialog.getByRole('button',{name:'Lưu',exact:true}).click();await dialog.waitFor({state:'hidden'});
 await g.goto(base+`/tran/${v.matchId}`);await g.locator('.score:visible').getByText('4 : 2',{exact:true}).waitFor();

 // Real public card and detail must both include extra time while preserving 90 minutes.
 await g.goto(base+`/giai/${v.extraId}`);await g.getByText('2–1 sau hiệp phụ',{exact:true}).waitFor();
 await g.locator(`a[href="/tran/${v.extraMatch}"]`).first().click();await g.getByText('2–1 sau hiệp phụ',{exact:true}).filter({visible:true}).waitFor();
 await g.getByText(/90 phút: 1–1 · Hiệp phụ: 1–0/).filter({visible:true}).waitFor();assert.equal(await g.locator('.score:visible').innerText(),'2 : 1');
 await g.screenshot({path:path.join(out,'web-extra-time.png'),fullPage:true});
 await g.setViewportSize({width:390,height:844});assert.ok(await g.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'extra-time mobile overflow');
 await g.screenshot({path:path.join(out,'web-extra-time-mobile.png'),fullPage:true});
 await b.goto(base+`/giai/${v.extraId}/quan-ly`);await b.getByText('2–1 sau hiệp phụ',{exact:true}).waitFor();await b.getByText(/90 phút: 1–1/).waitFor();
 await g.goto(base+`/tran/${v.penaltyMatch}`);await g.getByText(/Luân lưu: 5–4/).waitFor();assert.equal(await g.locator('.score').innerText(),'1 : 1');
 await g.goto(base+`/tran/${v.aggregateMatch}`);await g.getByText(/Tổng hai lượt: .* 2–1 .*\(2\/2 lượt\)/).waitFor();assert.equal(await g.locator('.score').innerText(),'1 : 0');
 await b.goto(base+`/giai/${v.aggregateId}/quan-ly`);await b.getByText('Tổng hai lượt: 2–1 (2/2 lượt)',{exact:true}).waitFor();

 // The visible management/public tables follow the saved reverse decision, not GUID order.
 const publicGroup=await (await fetch(v.url+`/public/competitions/${v.groupId}`)).json();
 for(const p of [g,b]){
   await p.goto(base+`/giai/${v.groupId}${p===b?'/quan-ly':''}`);
   if(p===g)await p.getByRole('button',{name:'Bảng đấu',exact:true}).click();
   const tables=p.locator('table');await tables.nth(1).waitFor();
   for(let i=0;i<v.orders.length;i++){
     const name=publicGroup.teams.find(t=>t.id===v.orders[i][0]).name;
     assert.ok((await tables.nth(i).locator('tbody tr').first().innerText()).includes(name));
   }
 }
 await b.goto(base+'/tai-khoan');await b.getByRole('button',{name:'Đổi tài khoản',exact:true}).click();await login(b,v.credentials.a,v.credentials.password);
 await b.goto(base+`/giai/${v.leagueId}/quan-ly?tab=teams`);await b.locator('.entry-link').first().click();await b.locator('.roster li').first().waitFor();assert.equal(await b.locator('.roster li').count(),11);
 assert.equal(await b.getByRole('button',{name:'Duyệt hồ sơ',exact:true}).count(),0);assert.deepEqual(errors,[]);
 fs.writeFileSync(path.join(out,'browser-verification.json'),JSON.stringify({passed:true,checks:['public search and standings','BTC edit guest GET refresh','extra-time card detail and mobile','penalties separate','leg score separate from aggregate','official management/public table order','HLV own roster'],pageErrors:errors},null,2));
 console.log('Browser regression PASS; screenshots and reports in backend/tests/.artifacts');
})().catch(e=>{console.error(fixture?e.message.replaceAll(fixture.credentials.password,'[REDACTED]'):e.message);process.exitCode=1;}).finally(async()=>{if(browser)await browser.close();if(server)server.kill();});
