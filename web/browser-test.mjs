import {tmpdir} from 'node:os';
import {join} from 'node:path';
const {chromium}=await import(process.env.ARCUS_PLAYWRIGHT || 'playwright-core');
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {mkdtemp,readFile,rm} from 'node:fs/promises';
import {randomUUID,randomBytes} from 'node:crypto';
import assert from 'node:assert/strict';
const dir=await mkdtemp(join(tmpdir(),'arcus-browser-suite-'));
const child=spawn(process.execPath,[new URL('./server.mjs',import.meta.url).pathname],{env:{...process.env,PORT:'0',ARCUS_DATA:dir}});
const base='http://127.0.0.1:'+String((await once(child.stdout,'data'))[0]).match(/port: (\d+)/)[1];
const admin=(await readFile(dir+'/native-key','utf8')).trim();
async function api(route,body={},token=''){const r=await fetch(base+'/api/'+route,{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify(body)});assert.equal(r.status,200);return await r.json()}
const device={id:randomUUID(),secret:randomBytes(32).toString('hex'),name:'Mac fixture'};
const launch=()=>chromium.launchPersistentContext(dir+'/chrome',{executablePath:process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',headless:true,viewport:{width:1180,height:800},args:['--disable-gpu']});
let ctx;
try{
 await api('enroll',device,admin);
 const {code}=await api('code',{},device.secret);
 ctx=await launch();let page=await ctx.newPage();await page.goto(base);
 assert.equal(await page.locator('header h1').innerText(),'Arcus');
 assert.ok(await page.evaluate(()=>[...document.querySelectorAll('[href],[src]')].every(el=>new URL(el.getAttribute('href')||el.getAttribute('src'),location.href).origin===location.origin)));
 await Promise.all([page.waitForNavigation(),page.getByRole('button',{name:'刷新',exact:true}).click()]);
 await page.locator('#code').fill(code);await page.locator('#pairForm button').click();
 await page.locator('#draft').fill('browser ping');
 await page.getByRole('button',{name:'刷新',exact:true}).click();
 await page.getByText('已刷新',{exact:true}).waitFor();
 assert.equal(await page.locator('#draft').inputValue(),'browser ping');await page.locator('#compose button').click();
 await page.getByText('browser ping',{exact:true}).waitFor();
 let state=await api('state',{},device.secret);
 await api('send',{id:randomUUID(),to:state.peers[0].id,body:'native pong'},device.secret);
 await page.getByText('native pong',{exact:true}).waitFor();
 await page.locator('#settings').click();await page.locator('#alias').fill('Web QA');await page.locator('#names button').click();
 await page.waitForSelector('#workspace:visible');assert.equal((await api('state',{},device.secret)).peers[0].name,'Web QA');
 await page.reload();await page.getByText('native pong',{exact:true}).waitFor();
 await ctx.close();ctx=await launch();page=await ctx.newPage();await page.setViewportSize({width:390,height:844});await page.goto(base);
 await page.getByRole('button',{name:device.name}).click();await page.getByText('browser ping',{exact:true}).waitFor();await page.getByText('native pong',{exact:true}).waitFor();
 assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
 assert.equal(await page.locator('#me').innerText(),'Web QA');
 await api('remove',{peer:state.peers[0].id},device.secret);await page.locator('#pair:visible').waitFor();
 assert.equal(await page.evaluate(()=>new Promise(r=>{const q=indexedDB.open('arcus-chat');q.onsuccess=()=>{const g=q.result.transaction('records').objectStore('records').count();g.onsuccess=()=>r(g.result)}})),0);
 await page.locator('#code').fill((await api('code',{},device.secret)).code);await page.locator('#pairForm button').click();
 await page.locator('#settings:visible').click();
 let dialogs=0;page.on('dialog',d=>{dialogs++;d.accept()});
 await page.locator('#leave').click();await page.locator('#pair:visible').waitFor();
 assert.equal(dialogs,2);assert.equal((await api('state',{},device.secret)).peers.length,0);
 // The QR code in the apps opens …/#pair=<code>: the browser pairs by itself and the code leaves the address bar.
 await page.goto('about:blank');await page.goto(base+'/#pair='+(await api('code',{},device.secret)).code);
 await page.locator('#workspace:visible').waitFor();assert.equal(await page.evaluate(()=>location.hash),'');
 assert.equal((await api('state',{},device.secret)).peers.length,1);
 await page.goto(base+'/#pair='+(await api('code',{},device.secret)).code);
 await page.getByText('这个浏览器已经配对过了。',{exact:true}).waitFor();assert.equal((await api('state',{},device.secret)).peers.length,1);
 // The service cannot be reached: devices and history stay, a plain message shows, and it goes once the service answers.
 await page.setViewportSize({width:1180,height:800});const me=await page.evaluate(()=>JSON.parse(localStorage.getItem('arcus.session')).id);
 await api('send',{id:randomUUID(),to:me,body:'before outage'},device.secret);
 await page.getByText('before outage',{exact:true}).waitFor();
 for(const [fail,message] of [[r=>r.abort('connectionrefused'),'无法连接 Arcus 服务，请检查网络后重试。'],
   [r=>r.fulfill({status:502,contentType:'text/html',body:'<html>Bad gateway</html>'}),'Arcus 服务暂时不可用（502），请稍后重试。']]){
  await page.route('**/api/**',fail);await page.reload();
  await page.getByText(message,{exact:true}).waitFor();
  await page.getByText('before outage',{exact:true}).waitFor();
  assert.equal(await page.locator('nav button').count(),1);assert.equal(await page.locator('#noDevices').isVisible(),false);
  await page.unroute('**/api/**');
  const body='after outage '+message.length;await api('send',{id:randomUUID(),to:me,body},device.secret);
  await page.getByRole('button',{name:'刷新',exact:true}).click();
  await page.getByText(body,{exact:true}).waitFor();assert.equal(await page.locator('#notice').innerText(),'已刷新');
 }
 // The answer to a sent message is lost on the way back: sending again does not make a second copy.
 await page.route('**/api/send',async r=>{await r.fetch();await r.abort('connectionreset')});
 await page.locator('#draft').fill('only once');await page.locator('#compose button').click();
 await page.getByText('无法连接 Arcus 服务，请检查网络后重试。',{exact:true}).waitFor();
 await page.unroute('**/api/send');await page.locator('#compose button').click();
 await page.locator('.bubble',{hasText:'only once'}).waitFor();
 assert.equal((await api('state',{},device.secret)).messages.filter(m=>m.body==='only once').length,1);
 assert.equal(await page.locator('.bubble',{hasText:'only once'}).count(),1);
 console.log('PASS Chrome desktop, phone viewport, two-way messages, rename, reload, browser restart, remote revoke, self delete, QR link pairing, offline start and recovery, resend after a lost answer');
}finally{await ctx?.close();child.kill();await once(child,'exit');await rm(dir,{recursive:true})}
