// Desktop web devices against a local copy of the web service: enrolling without a credential, pairing a
// browser, messages both ways, a second computer joining with a code, isolation from other people's groups,
// wrong codes, and the polling delays that keep the free service within its limits.
// Run: node test-web.mjs
import { createRequire } from 'node:module';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { randomUUID } from 'node:crypto';
import assert from 'node:assert/strict';

const require = createRequire(import.meta.url);
const dir = await mkdtemp(join(tmpdir(), 'arcus-desktop-web-'));
const server = spawn(process.execPath, [new URL('../web/server.mjs', import.meta.url).pathname],
  { env: { ...process.env, PORT: '0', ARCUS_DATA: join(dir, 'service') }, stdio: ['ignore', 'pipe', 'inherit'] });
const base = 'http://127.0.0.1:' + String((await once(server.stdout, 'data'))[0]).match(/port: (\d+)/)[1];
process.env.ARCUS_WEB_BASE = base;
const { Web } = require('./web.js');
const { Chats } = require('./chats.js');

async function browserApi(route, body = {}, token = '') {
  const r = await fetch(`${base}/api/${route}`, { method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: 'Bearer ' + token }, body: JSON.stringify(body) });
  return { status: r.status, ...await r.json() };
}
function computer(name) {
  const settings = {};
  return new Web({ settings, save() {}, chats: new Chats(join(dir, name)), fingerprint: randomUUID(), alias: name });
}
const until = async (check, ms = 8000) => { const end = Date.now() + ms; while (!check()) { if (Date.now() > end) throw new Error('timeout'); await new Promise(r => setTimeout(r, 50)); } };

const computers = [];
try {
  // A new computer starts without any credential.
  const pc = computer('PC'); computers.push(pc);
  await pc.enroll('');
  assert.ok(pc.enrolled);
  const browser = await browserApi('pair', { code: (await pc.code()).code });
  assert.equal(browser.status, 200);
  await until(() => !pc.polling && pc.peers.length === 1); await pc.poll();
  assert.deepEqual(pc.peers.map(p => p.id), [browser.id]);

  // Messages both ways.
  const received = [];
  pc.on('message', m => received.push(m.text));
  await browserApi('send', { id: randomUUID(), to: pc.fingerprint, body: 'from browser' }, browser.secret);
  await until(() => !pc.polling); await pc.poll();
  assert.deepEqual(received, ['from browser']);
  await pc.sendText(browser.id, 'from pc');
  assert.ok((await browserApi('state', {}, browser.secret)).messages.some(m => m.body === 'from pc'));

  // A second computer joins with a code from the first and sees the same browser.
  const laptop = computer('Laptop'); computers.push(laptop);
  await laptop.enroll((await pc.code()).code);
  await until(() => !laptop.polling && laptop.peers.length === 1);
  assert.deepEqual(laptop.peers.map(p => p.id), [browser.id]);
  assert.equal((await browserApi('state', {}, browser.secret)).peers.length, 2);

  // Someone else's computer is isolated, and a wrong code is refused with a clear reason.
  const stranger = computer('Stranger'); computers.push(stranger);
  await stranger.enroll();
  await until(() => !stranger.polling); await stranger.poll();
  assert.deepEqual(stranger.peers, []);
  const wrong = computer('Wrong'); computers.push(wrong);
  await assert.rejects(wrong.enroll('00000000'), e => e.code === 'web_err_code');
  assert.ok(!wrong.enrolled);

  // Polling delays: fast right after activity, slow when idle, very slow without web devices.
  assert.equal(pc.delay, 3000);
  pc.activeUntil = 0;
  assert.equal(pc.delay, 15000); // a code just asked for can still be used: its browser appears soon
  pc.codeUntil = 0;
  assert.equal(pc.delay, 30000);
  assert.equal(stranger.delay, 3000);
  stranger.activeUntil = 0;
  assert.equal(stranger.delay, 600000);
  // Before any poll has answered (just started) the web devices are unknown, so it never waits 10 minutes.
  const fresh = computer('fresh'); assert.equal(fresh.delay, 30000);
  // Failures back off 5, 10, 20, 40 s…, up to the normal interval; before the first answer at most 60 s.
  stranger.failures = 1; assert.equal(stranger.delay, 5000);
  stranger.failures = 4; assert.equal(stranger.delay, 40000);
  stranger.failures = 8; assert.equal(stranger.delay, 600000);
  stranger.polled = false; assert.equal(stranger.delay, 60000);
  stranger.failures = 0;

  // The answer to a send is lost: sent again, a text (same id) and a file are stored once.
  const messages = async () => (await browserApi('state', {}, browser.secret)).messages;
  const real = pc.fetcher; let lose = true;
  pc.fetcher = async (url, init) => { const r = await real(url, init); if (lose && url.endsWith('/send')) { lose = false; throw new Error('ECONNRESET'); } return r; };
  const id = randomUUID(), file = join(dir, 'nota.txt'); await writeFile(file, 'hola');
  await assert.rejects(pc.sendText(browser.id, 'una vez', id)); await pc.sendText(browser.id, 'una vez', id);
  lose = true;
  const lost = await pc.sendFiles(browser.id, [file]).catch(e => e); assert.deepEqual(lost.sent, []); await pc.sendFiles(browser.id, [file]);
  assert.equal((await messages()).filter(m => m.body === 'una vez').length, 1);
  assert.equal((await messages()).filter(m => m.file === 'nota.txt').length, 1);
  await pc.sendFiles(browser.id, [file]); // confirmed before, so this is a new one
  assert.equal((await messages()).filter(m => m.file === 'nota.txt').length, 2);
  // The answer is lost, but the next check returns the message: the same text or file again is a new one, not swallowed.
  const count = async f => (await messages()).filter(f).length, repeated = join(dir, 'otra.txt'); await writeFile(repeated, 'x');
  const lateNews = []; pc.on('delivered', d => lateNews.push(d));
  lose = true; const first = randomUUID(); await assert.rejects(pc.sendText(browser.id, 'ok', first)); assert.ok(!pc.stored.has(first)); await pc.poll(); assert.ok(pc.stored.has(first));
  lose = true; await assert.rejects(pc.sendFiles(browser.id, [repeated])); await until(() => !pc.polling); await pc.poll(); await pc.sendFiles(browser.id, [repeated]);
  assert.equal(await count(m => m.file === 'otra.txt'), 2);
  assert.ok(lateNews.some(d => d.id === first && d.peer === browser.id)); assert.deepEqual(lateNews.filter(d => d.path).map(d => d.path), [repeated]); // the composer takes back only what had been given up
  // Returned by a check before the failure is known: it did arrive.
  const plainFetch = pc.fetcher; pc.fetcher = async (url, init) => { const r = await real(url, init); if (url.endsWith('/send')) { pc.fetcher = plainFetch; await pc.poll(); throw new Error('ECONNRESET'); } return r; };
  await pc.sendText(browser.id, 'llegó'); assert.equal(await count(m => m.body === 'llegó'), 1);
  // The service refuses invisible format characters (except emoji joiners) in names: they are left out.
  for (const [name, stored] of [['a\u200b\u00ad\ufeff\u200eb 👩‍💻.txt', 'ab 👩💻.txt'], ['\u200b', 'file']]) {
    await writeFile(join(dir, name), 'x'); await pc.sendFiles(browser.id, [join(dir, name)]);
    assert.ok((await messages()).some(m => m.file === stored), stored);
  }
  pc.fetcher = real;

  // Registering again: the answer to `enroll` is lost and the same secret is used next time.
  const again = computer('Again'); computers.push(again); lose = true;
  again.fetcher = async (url, init) => { const r = await fetch(url, init); if (lose) { lose = false; throw new Error('ECONNRESET'); } return r; };
  await assert.rejects(again.enroll()); const kept = again.settings.webRegistrationSecret; assert.ok(kept);
  await again.enroll(); assert.equal(again.settings.webSecret, kept);
  // A 401 from something on the way changes nothing; one from the service frees this computer to register again.
  again.stop(); again.fetcher = async () => new Response('<html>', { status: 401 });
  await assert.rejects(again.request('state', {})); assert.ok(again.enrolled);
  let told = false; again.on('unpaired', () => { told = true; });
  again.fetcher = async () => Response.json({ error: 'x' }, { status: 401 });
  await assert.rejects(again.request('state', {}), e => e.code === 'web_err_unpaired'); assert.ok(!again.enrolled && told);

  // The polling loop picks up a new message within a few seconds after activity.
  pc.start(); pc.active();
  await browserApi('send', { id: randomUUID(), to: pc.fingerprint, body: 'while running' }, browser.secret);
  await until(() => received.includes('while running'));
  console.log('PASS desktop web: no credential, browser pairing, two-way messages, joining with a code, isolation, wrong code, polling delays');
} finally {
  for (const c of computers) c.stop();
  server.kill(); await once(server, 'exit');
  await rm(dir, { recursive: true });
}
