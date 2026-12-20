// Desktop web devices against a local copy of the web service: enrolling without a credential, pairing a
// browser, messages both ways, a second computer joining with a code, isolation from other people's groups,
// wrong codes, and the polling delays that keep the free service within its limits.
// Run: node test-web.mjs
import { createRequire } from 'node:module';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtemp, rm } from 'node:fs/promises';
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
