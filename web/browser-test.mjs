import {tmpdir} from 'node:os';
import {join} from 'node:path';
const {chromium}=await import(process.env.ARCUS_PLAYWRIGHT || 'playwright-core');
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {mkdtemp,readFile,rm,writeFile} from 'node:fs/promises';
import {randomUUID,randomBytes} from 'node:crypto';
import assert from 'node:assert/strict';
const dir=await mkdtemp(join(tmpdir(),'arcus-browser-suite-'));
const child=spawn(process.execPath,[new URL('./server.mjs',import.meta.url).pathname],{env:{...process.env,PORT:'0',ARCUS_DATA:dir}});
const base='http://127.0.0.1:'+String((await once(child.stdout,'data'))[0]).match(/port: (\d+)/)[1];
const admin=(await readFile(dir+'/native-key','utf8')).trim();
async function api(route,body={},token=''){const r=await fetch(base+'/api/'+route,{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify(body)});assert.equal(r.status,200);return await r.json()}
const device={id:randomUUID(),secret:randomBytes(32).toString('hex'),name:'Mac fixture'};
const launch=()=>chromium.launchPersistentContext(dir+'/chrome',{executablePath:process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',headless:true,locale:'en-US',viewport:{width:1180,height:800},args:['--disable-gpu']});
let ctx;
try{
 await api('enroll',device,admin);
 const {code}=await api('code',{},device.secret);
 ctx=await launch();let page=await ctx.newPage();await page.goto(base);
 assert.equal(await page.locator('header h1').innerText(),'Arcus');
 assert.ok(await page.evaluate(()=>[...document.querySelectorAll('[href],[src]')].every(el=>new URL(el.getAttribute('href')||el.getAttribute('src'),location.href).origin===location.origin)));
 await Promise.all([page.waitForNavigation(),page.getByRole('button',{name:'Refresh',exact:true}).click()]);
 // The language of the browser when it is one of the three, English otherwise.
 for(const [locale,expected] of [['zh-CN','zh'],['zh-TW','zh'],['es-MX','es'],['en-GB','en'],['fr-FR','en'],['ja-JP','en']]){
  const tab=await ctx.newPage();await tab.addInitScript(l=>Object.defineProperty(navigator,'languages',{get:()=>[l]}),locale);
  await tab.goto(base);assert.equal(await tab.locator('#language').inputValue(),expected,locale);await tab.close();
 }
 // The choice in the header changes every text at once and is remembered.
 assert.equal(await page.locator('#language').inputValue(),'en');assert.equal(await page.locator('html').getAttribute('lang'),'en');
 const texts=()=>page.evaluate(()=>[...document.querySelectorAll('[data-t]')].map(e=>e.textContent).join('|')+[...document.querySelectorAll('[data-label]')].map(e=>e.getAttribute('aria-label')).join('|'));
 assert.doesNotMatch((await texts()).replace('远程',''),/[一-龥]/);
 for(const [value,title] of [['zh','配对网页版'],['es','Vincular este navegador']]){
  await page.locator('#language').selectOption(value);await page.getByText(title,{exact:true}).waitFor();
  await page.reload();await page.getByText(title,{exact:true}).waitFor();assert.equal(await page.locator('#language').inputValue(),value);
 }
 await page.locator('#code').fill('00000000');await page.locator('#pairForm button').click();
 await page.getByText('El código no es correcto.',{exact:true}).waitFor();
 await page.locator('#language').selectOption('en');assert.equal(await page.locator('#notice').innerText(),'');
 // Every language has the same texts with the same number of values, and every answer has both translations.
 assert.deepEqual(await page.evaluate(()=>{const n=s=>(s.match(/%s/g)||[]).length,bad=[];
  for(const l of ['zh','es']){for(const k in TEXT.en)if(!TEXT[l][k]||n(TEXT[l][k])!==n(TEXT.en[k]))bad.push(l+':'+k);for(const k in TEXT[l])if(!(k in TEXT.en))bad.push(l+'+'+k)}
  for(const k in ANSWERS)if(ANSWERS[k].length!==2||ANSWERS[k].some(x=>!x))bad.push(k);return bad}),[]);
 await page.locator('#code').fill(code);await page.locator('#pairForm button').click();
 await page.locator('#draft').fill('browser ping');
 await page.getByRole('button',{name:'Refresh',exact:true}).click();
 await page.getByText('Up to date',{exact:true}).waitFor();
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
 // Nothing in the header leaves the screen, also with a long name and on the narrowest phones.
 for(const width of [390,360,320]){await page.setViewportSize({width,height:700});await page.evaluate(()=>{document.querySelector('#me').textContent='Huawei Browser · HarmonyOS'});
  assert.deepEqual(await page.evaluate(()=>[...document.querySelectorAll('header *')].filter(e=>e.offsetParent&&e.getBoundingClientRect().right>innerWidth).map(e=>e.id||e.tagName)),[]);if(width>370)assert.ok(await page.evaluate(()=>document.querySelector('#me').offsetWidth>40))}
 await page.reload();await page.setViewportSize({width:390,height:844});await page.getByRole('button',{name:device.name}).click();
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
 await page.getByText('This browser is already paired.',{exact:true}).waitFor();assert.equal((await api('state',{},device.secret)).peers.length,1);
 // The service cannot be reached: devices and history stay, a plain message shows, and it goes once the service answers.
 await page.setViewportSize({width:1180,height:800});const me=await page.evaluate(()=>JSON.parse(localStorage.getItem('arcus.session')).id);
 await api('send',{id:randomUUID(),to:me,body:'before outage'},device.secret);
 await page.getByText('before outage',{exact:true}).waitFor();
 for(const [fail,message] of [[r=>r.abort('connectionrefused'),'Could not reach the Arcus service. Check your connection and try again.'],
   [r=>r.fulfill({status:502,contentType:'text/html',body:'<html>Bad gateway</html>'}),'The Arcus service is not available right now (502). Try again later.']]){
  await page.route('**/api/**',fail);await page.reload();
  await page.getByText(message,{exact:true}).waitFor();
  await page.getByText('before outage',{exact:true}).waitFor();
  assert.equal(await page.locator('nav button').count(),1);assert.equal(await page.locator('#noDevices').isVisible(),false);
  await page.unroute('**/api/**');
  const body='after outage '+message.length;await api('send',{id:randomUUID(),to:me,body},device.secret);
  await page.getByRole('button',{name:'Refresh',exact:true}).click();
  await page.getByText(body,{exact:true}).waitFor();assert.equal(await page.locator('#notice').innerText(),'Up to date');
 }
 // The answer to a sent message is lost on the way back: sending again does not make a second copy.
 await page.route('**/api/send',async r=>{await r.fetch();await r.abort('connectionreset')});
 await page.locator('#draft').fill('only once');await page.locator('#compose button').click();
 await page.getByText('Could not reach the Arcus service. Check your connection and try again.',{exact:true}).waitFor();
 await page.unroute('**/api/send');await page.locator('#compose button').click();
 await page.locator('.bubble',{hasText:'only once'}).waitFor();
 assert.equal((await api('state',{},device.secret)).messages.filter(m=>m.body==='only once').length,1);
 assert.equal(await page.locator('.bubble',{hasText:'only once'}).count(),1);
 // The same, but the message shows up by itself before sending again: it does not stay in the field.
 await page.route('**/api/send',async r=>{await r.fetch();await r.abort('connectionreset')});
 await page.locator('#draft').fill('arrived anyway');await page.locator('#compose button').click();
 await page.getByText('Could not reach the Arcus service. Check your connection and try again.',{exact:true}).waitFor();await page.unroute('**/api/send');
 await page.locator('#refresh').click();await page.locator('.bubble',{hasText:'arrived anyway'}).waitFor();
 assert.equal(await page.locator('#draft').inputValue(),'');
 // Holds the next request to a route until let go, to act while it is on its way.
 const hold=async route=>{let go,seen;const gate=new Promise(r=>{go=r}),started=new Promise(r=>{seen=r});
  await page.route('**/api/'+route,async r=>{seen();await gate;await r.continue()});
  return {started,release:async()=>{go();await page.waitForTimeout(50)},end:()=>page.unroute('**/api/'+route)}};
 // Files go to the device they were chosen for, also when another conversation is opened while they are being sent,
 // and files chosen meanwhile are sent afterwards.
 const phone={id:randomUUID(),secret:randomBytes(32).toString('hex'),name:'Phone fixture'};
 await api('enroll',phone,(await api('code',{},device.secret)).code);
 await page.locator('nav button',{hasText:phone.name}).waitFor();
 await page.locator('nav button',{hasText:device.name}).click();
 const content=randomBytes(300000),files=[];for(const name of ['一 1.bin','二 2.bin','三 3.bin']){const f=join(dir,name);await writeFile(f,content);files.push(f)}
 let held=await hold('send');
 await page.locator('#file').setInputFiles(files.slice(0,2));await held.started;
 await page.locator('nav button',{hasText:phone.name}).click();await page.locator('#file').setInputFiles(files[2]);
 await held.release();await page.getByText('3 files sent',{exact:true}).waitFor();await held.end();
 const got=async d=>(await api('state',{},d.secret)).messages.filter(m=>m.file&&m.sender===me).map(m=>m.file);
 assert.deepEqual(await got(device),['一 1.bin','二 2.bin']);assert.deepEqual(await got(phone),['三 3.bin']);
 // Files chosen after the last upload, while the list is still being refreshed, are sent as well.
 held=await hold('state');await page.locator('#file').setInputFiles(files[0]);await held.started;
 while((await got(phone)).length<2)await page.waitForTimeout(50);
 await page.waitForTimeout(100);await page.locator('#file').setInputFiles(files[1]);
 for(let i=0;i<40&&(await got(phone)).length<3;i++)await page.waitForTimeout(50);
 assert.deepEqual(await got(phone),['三 3.bin','一 1.bin','二 2.bin']);await held.release();await held.end();
 // Text typed while a message is on its way is kept; the Enter that ends a pinyin word in Safari (key code 229) does not send.
 held=await hold('send');await page.locator('#draft').fill('first');await page.locator('#draft').press('Enter');await held.started;
 await page.locator('#draft').fill('first and more');await held.release();await page.locator('.bubble',{hasText:/^first$/}).waitFor();await held.end();
 await page.waitForFunction(()=>document.querySelector('#draft').value===' and more');
 await page.evaluate(()=>document.querySelector('#draft').dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',keyCode:229,bubbles:true,cancelable:true})));
 await page.waitForTimeout(300);assert.equal(await page.locator('#draft').inputValue(),' and more');
 // A download says so, arrives complete under its own name, and a double click does not start it twice.
 await api('send',{id:randomUUID(),to:me,body:'',file:'报告 (1).bin',data:content.toString('base64')},phone.secret);
 const card=page.locator('.file',{hasText:'报告 (1).bin'});await card.waitFor();
 let downloads=0;page.on('download',()=>downloads++);held=await hold('file');
 const waiting=page.waitForEvent('download');await card.click();await card.click();await held.started;
 assert.match(await page.locator('#notice').innerText(),/Downloading 报告/);await held.release();
 const saved=await waiting;assert.equal(saved.suggestedFilename(),'报告 (1).bin');assert.ok((await readFile(await saved.path())).equals(content));
 await page.waitForTimeout(300);await held.end();assert.equal(downloads,1);assert.equal(await page.locator('#notice').innerText(),'');
 // A name being changed is not undone by a poll; an old browser without crypto.randomUUID still sends.
 await page.locator('#settings').click();await page.locator('#alias').fill('New name');await page.locator('#alias').blur();
 await page.locator('#refresh').click();await page.getByText('Up to date',{exact:true}).waitFor();
 assert.equal(await page.locator('#alias').inputValue(),'New name');await page.locator('#settings').click();
 await page.evaluate(()=>{crypto.randomUUID=undefined});await page.locator('#draft').fill('old browser');await page.locator('#compose button').click();
 await page.locator('.bubble',{hasText:'old browser'}).waitFor();
 // On a phone, the device list marks a new message of every device, also of the one whose conversation comes first.
 await page.setViewportSize({width:390,height:844});await page.reload();await page.locator('nav button').first().waitFor();
 const first=await page.locator('nav button .device-name').first().innerText();
 await api('send',{id:randomUUID(),to:me,body:'seen?'},(first===device.name?device:phone).secret);
 await page.locator('nav button').first().locator('.unread').waitFor({timeout:8000});
 await page.locator('nav button').first().click();await page.getByText('seen?',{exact:true}).waitFor();await page.locator('#back').click();
 assert.equal(await page.locator('.unread').count(),0);
 // Two tabs: the browser is removed and paired again in one of them. The other one does not delete the new identity.
 await page.setViewportSize({width:1180,height:800});const other=await ctx.newPage();await other.goto(base);await other.locator('#workspace:visible').waitFor();
 await other.route('**/api/**',r=>r.abort('connectionrefused'));await page.bringToFront();
 await api('remove',{peer:me},device.secret);await page.locator('#pair:visible').waitFor();
 // The apps show the code as "1234 5678": pasted like that it must work too.
 await page.locator('#code').focus();await page.keyboard.insertText((await api('code',{},device.secret)).code.replace(/^(.{4})/,'$1 '));await page.locator('#pairForm button').click();await page.locator('#workspace:visible').waitFor({timeout:8000});
 const again=await page.evaluate(()=>localStorage.getItem('arcus.session'));
 await other.unroute('**/api/**');await other.bringToFront();await other.locator('#refresh').click();await other.waitForTimeout(1000);
 assert.equal(await other.evaluate(()=>localStorage.getItem('arcus.session')),again);await other.locator('#workspace:visible').waitFor();
 await other.reload();await other.locator('#workspace:visible').waitFor();
 console.log('PASS Chrome desktop, phone viewport, two-way messages, rename, reload, browser restart, remote revoke, self delete, QR link pairing, offline start and recovery, resend after a lost answer, sending to the chosen device, queue, drafts, downloads, unread marks, two tabs');
}finally{await ctx?.close();child.kill();await once(child,'exit');await rm(dir,{recursive:true})}
