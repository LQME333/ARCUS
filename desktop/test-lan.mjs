// Interop test: the desktop LAN module against the Swift sender and receiver used by the Mac app.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { spawn, execFileSync } from 'node:child_process';
import { mkdtemp, writeFile, readFile, readdir, rm } from 'node:fs/promises';
import { createHash, randomBytes } from 'node:crypto';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
const { Lan } = createRequire(import.meta.url)('./lan.js');
const root = new URL('..', import.meta.url).pathname;
const dir = await mkdtemp(join(tmpdir(), 'arcus-desktop-'));
const hash = b => createHash('sha256').update(b).digest('hex');
const probe = join(dir, 'probe');
const mac = join(root, 'macOS');
execFileSync('swiftc', ['-swift-version', '6', '-strict-concurrency=complete',
  ...['LocalSendProtocol', 'MiniHTTPServer', 'LocalSendReceiver', 'LocalSendClient', 'ClipboardChannel'].map(n => join(mac, 'Network', n + '.swift')),
  join(mac, 'Services', 'FileStore.swift'), join(root, 'scripts', 'ReceiverProbe.swift'), '-o', probe], { stdio: 'inherit' });
const step = m => console.log(new Date().toISOString().slice(11, 19), m);
step('probe built');
const run = (args) => new Promise((resolve) => { const p = spawn(probe, args, { stdio: 'inherit' }); p.on('exit', resolve); });
try {
  // Swift client -> desktop receiver (Chinese name, 3 MiB file).
  const inbox = join(dir, 'inbox');
  const lan = new Lan({ alias: 'Windows test', fingerprint: 'desktop-test', port: 53391, saveDir: inbox });
  await lan.start(); step('lan started');
  const payload = randomBytes(3 * 1024 * 1024 + 7);
  const source = join(dir, '测试 文件.bin'); await writeFile(source, payload);
  const empty = join(dir, 'empty.txt'); await writeFile(empty, '');
  assert.equal(await run(['send', '53391', source, empty]), 0, 'Swift sender completed'); step('swift sent');
  const names = (await readdir(inbox)).sort();
  assert.deepEqual(names, ['empty.txt', '测试 文件.bin']);
  assert.equal(hash(await readFile(join(inbox, '测试 文件.bin'))), hash(payload));

  // Rejection path: the user declines.
  lan.approve = async () => false;
  assert.notEqual(await run(['send', '53391', empty]), 0, 'declined offer fails on the sender'); step('declined ok');

  // Desktop sender -> Swift receiver.
  const received = join(dir, 'received'); await (await import('node:fs/promises')).mkdir(received);
  const receiver = spawn(probe, ['receive', '53392', received], { stdio: 'inherit' });
  await new Promise(r => setTimeout(r, 1500));
  lan.peers.set('arcus-probe', { info: { alias: 'Arcus probe', version: '2.0', fingerprint: 'arcus-probe', port: 53392, protocol: 'http', deviceType: 'desktop' }, host: '127.0.0.1', lastSeen: Date.now() });
  const big = randomBytes(5 * 1024 * 1024); const bigPath = join(dir, 'grande.bin'); await writeFile(bigPath, big);
  let last;
  await lan.send('arcus-probe', [bigPath, empty], p => { last = p; });
  assert.ok(last.done);
  receiver.kill();
  const got = await readdir(received);
  assert.ok(got.includes('grande.bin') && got.includes('empty.txt'), got.join(','));
  assert.equal(hash(await readFile(join(received, 'grande.bin'))), hash(big));
  lan.stop();
  console.log('PASS Swift sender -> desktop (Chinese name, empty file), declined offer, desktop -> Swift receiver (5 MiB)');
} finally { await rm(dir, { recursive: true, force: true }); }
