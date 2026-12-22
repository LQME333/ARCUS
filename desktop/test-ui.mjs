// Automated desktop (Windows/Linux UI) checks on the Mac: Electron app + an in-process Arcus test node as the other device.
import { createRequire } from 'node:module'; import { mkdtempSync, readFileSync, readdirSync, writeFileSync, mkdirSync, existsSync } from 'node:fs';
import { join } from 'node:path'; import crypto from 'node:crypto';
const require = createRequire(import.meta.url);
const { _electron } = await import(process.env.ARCUS_PLAYWRIGHT || 'playwright-core');
const { Lan } = require('/Users/lqme/Documents/GitHub/ARCUS/desktop/lan.js');
const D = '/Users/lqme/Documents/GitHub/ARCUS/desktop', DATA = process.env.DATA || process.env.HOME + '/arcus-testdata'; // fixtures: photo.png, 中文 名字 测试.txt, random-3MB.bin, empty.txt, batch-01…30.txt, over31/
const EV = process.env.EV; mkdirSync(EV, { recursive: true });
const dir = mkdtempSync(join(process.env.S, 'suite-'));
const results = []; const rec = (id, ok, note = '') => { results.push({ id, ok, note }); console.log(ok ? '✅' : '❌', id, note); };
const sha = f => crypto.createHash('sha256').update(readFileSync(f)).digest('hex');
const sleep = ms => new Promise(r => setTimeout(r, ms));

const node = new Lan({ alias: 'Arcus 测试节点', fingerprint: 'probe-' + crypto.randomUUID(), port: 53396, saveDir: join(dir, 'node-inbox'),
  attachment: (p, id, n) => { mkdirSync(join(dir, 'node-att'), { recursive: true }); return join(dir, 'node-att', id + '-' + n); }, approve: async () => true });
const nodeChats = []; node.on('chat', m => nodeChats.push(m)); const nodeFiles = []; node.on('received', f => nodeFiles.push(f)); node.on('chat-file', f => nodeFiles.push(f));
await node.start();

const launch = (lang = 'zh_CN.UTF-8') => _electron.launch({ executablePath: D + '/node_modules/electron/dist/Electron.app/Contents/MacOS/Electron', args: ['.'], cwd: D,
  env: { ...process.env, ARCUS_DATA: join(dir, 'data'), ARCUS_PORT: '53395', ARCUS_SAVE_DIR: join(dir, 'inbox'), LANG: lang } });
let app = await launch(); let win = await app.firstWindow(); const errors = []; win.on('pageerror', e => errors.push(e.message));
await win.setViewportSize?.({ width: 1000, height: 680 }).catch(() => {});
await win.waitForSelector('#alias');
const shot = name => win.screenshot({ path: join(EV, name + '.png') });
const card = () => win.locator('.device', { hasText: 'Arcus 测试节点' });
try {
  // Discovery
  let t0 = Date.now(); await card().waitFor({ timeout: 30000 });
  rec('D-01', true, `found in ${Date.now() - t0} ms`);
  const appId = () => [...node.peers.values()].find(p => p.info.alias === (process.env.ALIAS || ''))?.info.fingerprint;
  const status = await card().locator('.status-line').textContent();
  const btns = await card().locator('button').evaluateAll(bs => bs.map(b => b.getAttribute('aria-label') || b.title));
  rec('U-02', status === '在线', 'status=' + status);
  rec('U-03', btns.length === 2 && /发送文件/.test(btns[0]) && /聊天/.test(btns[1]), JSON.stringify(btns));
  await shot('desktop-home-light');
  // Find the app as seen by the node
  t0 = Date.now(); let me; while (!(me = [...node.peers.values()].find(p => p.info.port === 53395)) && Date.now() - t0 < 15000) await sleep(300);
  const id = me.info.fingerprint;
  // Chat in: unread dot
  await node.sendChat(id, '你好，来自测试节点 👋\n第二行');
  await card().locator('.dot').waitFor({ timeout: 5000 }).then(() => rec('U-04 dot', true)).catch(() => rec('U-04 dot', false));
  await card().click();
  await win.locator('.bubble', { hasText: '你好，来自测试节点' }).waitFor({ timeout: 5000 });
  rec('C-02', true);
  rec('U-04 cleared', await card().locator('.dot').count() === 0);
  await win.screenshot({ path: join(EV, 'desktop-chat-open.png') });
  // Chat out
  await win.fill('#draft', '桌面回复 ✅ emoji 🎉'); await win.click('#sendText');
  t0 = Date.now(); while (!nodeChats.find(m => m.text?.includes('桌面回复')) && Date.now() - t0 < 5000) await sleep(200);
  rec('C-01', !!nodeChats.find(m => m.text === '桌面回复 ✅ emoji 🎉'));
  const long = '汉'.repeat(1365); // 4095 bytes
  await win.fill('#draft', long); await win.click('#sendText'); await sleep(1500);
  rec('C-01 4095B', !!nodeChats.find(m => m.text === long));
  await win.fill('#draft', long + 'ab'); await win.click('#sendText'); await sleep(1500);
  const kept = await win.inputValue('#draft');
  rec('C-01 4097B refused', !nodeChats.find(m => m.text === long + 'ab') && kept === long + 'ab', 'draft kept=' + (kept === long + 'ab'));
  await win.fill('#draft', '');
  // Attachment in (conversation)
  await node.send(id, [DATA + '/photo.png'], () => {}, true);
  await win.locator('.bubble.attachment img').waitFor({ timeout: 8000 }).then(() => rec('C-03/U-18', true)).catch(() => rec('C-03/U-18', false));
  rec('C-03 no offer dialog', !(await win.locator('#offer[open]').count()));
  await shot('desktop-chat-light');
  // Bubble colours
  const colours = await win.evaluate(() => { const o = document.querySelector('.bubble.out'), i = document.querySelector('.bubble:not(.out)');
    return { out: getComputedStyle(o).backgroundImage, outColor: getComputedStyle(o).color, in: getComputedStyle(i).backgroundColor, outRadius: getComputedStyle(o).borderBottomRightRadius, inRadius: getComputedStyle(i).borderBottomLeftRadius }; });
  rec('U-05', /255, 138, 61/.test(colours.out) && /139, 92, 246/.test(colours.out) && /255, 255, 255/.test(colours.outColor), JSON.stringify(colours));
  // Attachment out (drag & drop path)
  const nodeId = (await win.evaluate(() => window.arcus.state())).devices.find(d => d.name === 'Arcus 测试节点').id;
  const r1 = await win.evaluate(([p, f]) => window.arcus.dropSend(p, [f], true), [nodeId, DATA + '/中文 名字 测试.txt']);
  await sleep(1500);
  const got = nodeFiles.find(f => /中文 名字 测试/.test(f.name || f.path || ''));
  rec('C-03 out', r1.ok && !!got, JSON.stringify(r1));
  // Normal transfer in: offer, accept, hash
  const p1 = node.send(id, [DATA + '/random-3MB.bin', DATA + '/empty.txt', DATA + '/中文 名字 测试.txt']);
  await win.locator('#offer[open]').waitFor({ timeout: 8000 });
  const title = await win.textContent('#offerTitle'); await shot('desktop-offer');
  await win.click('#accept'); await p1;
  const inbox = join(dir, 'inbox'); const files = readdirSync(inbox);
  const hashOk = ['random-3MB.bin', 'empty.txt', '中文 名字 测试.txt'].every(n => files.includes(n) && sha(join(inbox, n)) === sha(join(DATA, n)));
  rec('T-03/T-07', /Arcus 测试节点/.test(title) && /3/.test(title) && hashOk, title + ' files=' + files.join(','));
  // Decline
  const p2 = node.send(id, [DATA + '/batch-01.txt']).then(() => 'ok', e => e.message);
  await win.locator('#offer[open]').waitFor({ timeout: 8000 });
  // An update notice that arrives meanwhile waits: it must not cover the question, which expires after a minute.
  await app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0].webContents.send('update', { version: '9.9.9' })); await sleep(300);
  const covered = await win.locator('#update[open]').count(); await win.click('#decline'); await win.locator('#update[open]').waitFor({ timeout: 3000 });
  rec('UP-01 notice waits for the offer', covered === 0 && /9\.9\.9/.test(await win.textContent('#updateTitle')));
  await win.evaluate(() => document.querySelector('#update').close());
  rec('T-04', /403/.test(await p2), await p2);
  // 31 files refused by sender-side limit and 30 accepted with auto save
  const over = readdirSync(DATA + '/over31').map(f => DATA + '/over31/' + f);
  rec('T-06 31 refused', await node.send(id, over).then(() => false, e => e.message === 'files'));
  await win.click('#settingsBtn'); await win.evaluate(() => document.querySelector('#autoSave').click()); await sleep(300); await win.click('#closeSettings');
  const batch = readdirSync(DATA).filter(f => /^batch-/.test(f)).map(f => DATA + '/' + f);
  await node.send(id, batch); await sleep(800);
  rec('T-06 30 / A-01', batch.every(f => existsSync(join(inbox, f.split('/').pop()))) && !(await win.locator('#offer[open]').count()));
  // Received list
  rec('T-12 list', (await win.locator('#files li').count()) >= 3);
  // Rename
  await win.click('#settingsBtn'); await win.fill('#nameInput', '测试-改名-✅'); await win.click('#saveName'); await win.click('#closeSettings');
  t0 = Date.now(); while (![...node.peers.values()].find(p => p.info.alias === '测试-改名-✅') && Date.now() - t0 < 12000) await sleep(300);
  rec('R-01', !![...node.peers.values()].find(p => p.info.alias === '测试-改名-✅'), `${Date.now() - t0} ms`);
  // Language switch
  for (const [code, re] of [['es', /Dispositivos cercanos/], ['en', /Nearby devices/], ['zh', /附近的设备/]]) {
    await win.click('#settingsBtn'); await win.selectOption('#languageSelect', code); await win.click('#closeSettings');
    const body = await win.innerText('#home'); // what is on screen (hidden cards keep their last text)
    const rest = body.replace(/Arcus 测试节点|测试-改名-✅|中文 名字 测试\.txt|测试节点/g, '');
    const mixed = code !== 'zh' && /[一-鿿]/.test(rest);
    rec('N-02 ' + code, re.test(body) && !mixed, mixed ? 'mixed Chinese: ' + rest.match(/.{0,20}[一-鿿]+.{0,20}/g).join(' | ') : '');
    if (code === 'es') await shot('desktop-es');
  }
  // Theme
  await win.click('#themeBtn'); await sleep(300); await shot('desktop-dark');
  const dark = await win.evaluate(() => matchMedia('(prefers-color-scheme: dark)').matches);
  // Clear chat
  await card().click(); await win.click('#chatMenuBtn'); await win.locator('#menu button', { hasText: '清空记录' }).click();
  await win.click('#askYes'); await sleep(500);
  rec('C-07', /还没有消息/.test(await win.textContent('#messages')));
  rec('U-07', /还没有消息/.test(await win.textContent('#messages')));
  await win.fill('#draft', '重启后还在吗'); await win.click('#sendText'); await sleep(800);
  // Restart: persistence
  await app.close(); app = await launch(); win = await app.firstWindow(); win.on('pageerror', e => errors.push(e.message));
  await win.waitForSelector('#alias'); await card().waitFor({ timeout: 30000 });
  const darkAfter = await win.evaluate(() => matchMedia('(prefers-color-scheme: dark)').matches);
  rec('U-10', darkAfter === dark, 'dark=' + dark);
  rec('A-02/S-02 settings kept', (await win.textContent('#alias')) === '测试-改名-✅');
  await card().click(); await win.locator('.bubble', { hasText: '重启后还在吗' }).waitFor({ timeout: 5000 }).then(() => rec('C-08', true)).catch(() => rec('C-08', false));
  // Delete device: cancel at second step keeps it, then really delete
  await win.click('#chatMenuBtn'); await win.locator('#menu button', { hasText: '删除设备' }).click();
  const t1 = await win.textContent('#askTitle'); await win.click('#askYes'); const t2 = await win.textContent('#askTitle'); await win.click('#askNo'); await sleep(300);
  const still = await win.locator('.bubble', { hasText: '重启后还在吗' }).count();
  await win.click('#chatMenuBtn'); await win.locator('#menu button', { hasText: '删除设备' }).click(); await win.click('#askYes'); await win.click('#askYes'); await sleep(800);
  const data = JSON.parse(readFileSync(join(dir, 'data', 'chats.json'), 'utf8'));
  rec('X-01', t1 !== t2 && still === 1 && !(data.messages?.[id]?.length), `${t1} → ${t2}`);
  rec('X-03 reappears', await card().count() === 1);
  // Offline: a device is listed while offline only with a conversation (the one above was deleted), so start one.
  await node.sendChat(id, '离线前的消息'); await sleep(500);
  node.stop(); t0 = Date.now();
  await win.locator('.device.offline').waitFor({ timeout: 40000 }).then(() => rec('D-02', true, `${Date.now() - t0} ms`)).catch(async () => rec('D-02', false, 'cards: ' + await win.textContent('#devices')));
  rec('errors', errors.length === 0, errors.join(' | '));
} catch (e) { rec('suite', false, e.stack); await shot('failure'); }
finally { await app.close().catch(() => {}); node.stop(); writeFileSync(join(EV, 'desktop-suite.json'), JSON.stringify(results, null, 1)); process.exit(0); }
