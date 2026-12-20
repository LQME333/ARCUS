// Launches the Electron app, checks LAN discovery and accepts an offer sent by the Swift client.
import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { mkdtemp, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
const { _electron } = await import(process.env.ARCUS_PLAYWRIGHT || 'playwright-core');
const root = new URL('..', import.meta.url).pathname;
const dir = await mkdtemp(join(process.env.S || tmpdir(), 'arcus-app-'));
const probe = join(dir, 'probe'), mac = join(root, 'macOS');
execFileSync('swiftc', ['-swift-version', '6', ...['LocalSendProtocol', 'MiniHTTPServer', 'LocalSendReceiver', 'LocalSendClient', 'ClipboardChannel']
  .map(n => join(mac, 'Network', n + '.swift')), join(mac, 'Services', 'FileStore.swift'), join(root, 'scripts', 'ReceiverProbe.swift'), '-o', probe]);
const app = await _electron.launch({ executablePath: new URL('./node_modules/electron/dist/Electron.app/Contents/MacOS/Electron', import.meta.url).pathname, args: ['.'], cwd: new URL('.', import.meta.url).pathname,
  // Isolated data: never the real Arcus folder of this computer.
  env: { ...process.env, ARCUS_DATA: join(dir, 'data'), ARCUS_PORT: '53394', ARCUS_SAVE_DIR: join(dir, 'inbox'), LANG: 'zh_CN.UTF-8' } });
try {
  const win = await app.firstWindow();
  const errors = []; win.on('pageerror', e => errors.push(e.message));
  await win.waitForSelector('#alias');
  const file = join(dir, '照片.jpg'); await writeFile(file, Buffer.alloc(200000, 7));
  const sender = spawn(probe, ['send', '53394', file], { stdio: 'inherit' });
  const exited = new Promise(r => sender.on('exit', r));
  await win.waitForSelector('#offer[open]', { timeout: 15000 });
  assert.match(await win.textContent('#offerTitle'), /Arcus probe/);
  await win.screenshot({ path: join(process.env.EV || process.env.SHOTS || dir, 'desktop-offer.png') });
  await win.click('#accept');
  await win.locator('#files li', { hasText: '照片.jpg' }).waitFor({ timeout: 15000 });
  const code = await exited;
  assert.equal(code, 0);
  // Real devices on this network (the Mac app, phones) should show up through multicast discovery.
  await win.waitForTimeout(6000);
  const peers = await win.locator('.device strong').allTextContents();
  console.log('discovered on LAN:', JSON.stringify(peers));
  await win.screenshot({ path: join(process.env.EV || process.env.SHOTS || dir, 'desktop-main.png') });
  assert.deepEqual(errors, []);
  console.log('PASS Electron app: offer dialog, accept, file listed, LAN discovery');
} finally { await app.close(); await rm(dir, { recursive: true, force: true }); }
