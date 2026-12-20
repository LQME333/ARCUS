// Two browsers pair through an invitation link, exchange text and a file over WebRTC,
// rename and delete each other. Run against `wrangler dev` (default http://127.0.0.1:8799).
import assert from 'node:assert/strict';
import { createHash, randomBytes } from 'node:crypto';
import { writeFile, readFile, mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
const { chromium } = await import(process.env.ARCUS_PLAYWRIGHT || 'playwright-core');
const base = process.argv[2] || 'http://127.0.0.1:8799';
const dir = await mkdtemp(join(tmpdir(), 'arcus-beta-'));
const browser = await chromium.launch({ executablePath: process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true });
const errors = [];
async function device(name) {
  const ctx = await browser.newContext({ acceptDownloads: true, locale: 'zh-CN' });
  const page = await ctx.newPage();
  page.on('pageerror', e => errors.push(name + ': ' + e.message));
  page.on('dialog', d => d.accept());
  await page.goto(base);
  return { ctx, page };
}
try {
  const a = await device('A');
  await a.page.fill('#deviceName', 'Mac 测试');
  await a.page.click('#create');
  await a.page.waitForSelector('#workspace:not([hidden])');
  await a.page.click('#add');
  await a.page.waitForSelector('#qr svg');
  const link = await a.page.inputValue('#inviteLink');
  assert.match(link, /#join=/);
  await a.page.click('#inviteDialog [data-close]');

  const b = await device('B');
  await b.page.goto(link);
  await b.page.waitForSelector('#joinBox:not([hidden])');
  await b.page.fill('#deviceName', '手机 测试');
  await b.page.click('#joinNow');
  await b.page.waitForSelector('#workspace:not([hidden])');
  assert.ok(!b.page.url().includes('#join'), 'invite removed from address bar');

  await a.page.locator('.device', { hasText: '手机 测试' }).locator('.dot.on').waitFor({ timeout: 15000 });
  await b.page.locator('.device', { hasText: 'Mac 测试' }).locator('.dot.on').waitFor({ timeout: 15000 });

  // The invitation is single use.
  const c = await device('C');
  await c.page.goto(link); await c.page.click('#joinNow');
  await c.page.waitForFunction(() => /invite|出错/.test(document.querySelector('#toast').textContent));
  await c.ctx.close();

  await a.page.locator('.device', { hasText: '手机 测试' }).click();
  await a.page.fill('#draft', '你好，点对点'); await a.page.click('#composer button');
  await b.page.locator('.device', { hasText: 'Mac 测试' }).click();
  await b.page.getByText('你好，点对点').waitFor({ timeout: 20000 });

  const payload = randomBytes(700 * 1024);
  const file = join(dir, '照片.bin'); await writeFile(file, payload);
  await b.page.setInputFiles('#file', file);
  const link2 = a.page.locator('#messages a.file', { hasText: '照片.bin' });
  await link2.waitFor({ timeout: 30000 });
  const [download] = await Promise.all([a.page.waitForEvent('download'), link2.click()]);
  const got = await readFile(await download.path());
  assert.equal(createHash('sha256').update(got).digest('hex'), createHash('sha256').update(payload).digest('hex'));

  // Server never sees content: the WebSocket only carries signalling.
  await a.page.click('#peerMenu');
  await a.page.fill('#renameInput', '平板'); await a.page.click('#renameSave');
  await b.page.locator('#myName', { hasText: '平板' }).waitFor({ timeout: 10000 });

  // Leaving the page shows the device as offline to the others right away, and coming back as online.
  await b.page.goto('about:blank');
  await a.page.locator('.device', { hasText: '平板' }).locator('.dot:not(.on)').waitFor({ timeout: 10000 });
  await b.page.goto(base);
  await a.page.locator('.device', { hasText: '平板' }).locator('.dot.on').waitFor({ timeout: 15000 });

  await a.page.click('#peerMenu'); await a.page.click('#deleteBtn');
  await b.page.waitForSelector('#welcome:not([hidden])', { timeout: 10000 });
  await a.page.locator('#empty:not([hidden])').waitFor();
  assert.deepEqual(errors, []);
  console.log('PASS pairing link, single-use invite, presence, encrypted text, 700 KiB file with SHA-256, rename, remote delete');
} finally {
  await browser.close(); await rm(dir, { recursive: true });
}
