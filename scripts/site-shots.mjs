// Screenshots of the download page in English and Spanish, drawn by the real desktop and web interfaces with demo data.
// ARCUS_PLAYWRIGHT=/path/to/playwright-core/index.mjs node scripts/site-shots.mjs   → site/public/img/shots/{en,es}/
// The phone and tablet pictures come from a real device and are not made here.
import { mkdirSync, readFileSync } from 'node:fs'; import { fileURLToPath } from 'node:url';
const { chromium } = await import(process.env.ARCUS_PLAYWRIGHT || 'playwright-core');
const root = fileURLToPath(new URL('..', import.meta.url)), shots = root + 'site/public/img/shots/';
const WORDS = {
  en: { pc: 'Home PC', phone: 'My Android phone', mac: 'My MacBook', tablet: 'Android tablet', linux: 'Linux laptop', files: ['Meeting notes.txt', 'Project files.zip', 'Holiday photo.jpg'],
    chat: ['Report draft.docx', 'Can you check page three?', 'On it. I’ll do the cover too', 'Cover.png', 'Looks great, let’s use it!'], web: ['Just took this, look at that sunset!', 'Beautiful! See you there on Saturday'], locale: 'en-US' },
  es: { pc: 'PC de casa', phone: 'Mi móvil Android', mac: 'Mi MacBook', tablet: 'Tableta Android', linux: 'Portátil Linux', files: ['Notas de la reunión.txt', 'Proyecto.zip', 'Foto de vacaciones.jpg'],
    chat: ['Borrador del informe.docx', '¿Puedes revisar la página tres?', 'Voy. También hago la portada', 'Portada.png', '¡Ha quedado genial, usamos esta!'], web: ['Acabo de hacerla, ¡mira qué atardecer!', '¡Preciosa! Nos vemos allí el sábado'], locale: 'es-ES' }
};
const SUNSET = `<svg xmlns="http://www.w3.org/2000/svg" width="640" height="420"><defs><linearGradient id="s" x2="0" y2="1"><stop stop-color="#5a3d8f"/><stop offset=".45" stop-color="#e2688a"/><stop offset="1" stop-color="#ffb26b"/></linearGradient><linearGradient id="w" x2="0" y2="1"><stop stop-color="#7a4a8c"/><stop offset="1" stop-color="#2a1f55"/></linearGradient></defs><rect width="640" height="260" fill="url(#s)"/><circle cx="320" cy="222" r="62" fill="#ffe0a3"/><rect y="250" width="640" height="170" fill="url(#w)"/><g fill="#ffd9a0" opacity=".7"><rect x="262" y="268" width="116" height="7" rx="3"/><rect x="280" y="292" width="80" height="7" rx="3"/><rect x="292" y="316" width="56" height="7" rx="3"/></g></svg>`;
const browser = await chromium.launch({ executablePath: process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true, args: ['--allow-file-access-from-files'] });
const uri = (data, type) => `data:${type};base64,${Buffer.from(data).toString('base64')}`;

/** The desktop interface as a picture of `width`×`height`. */
async function desktop(lang, width, height, scheme, act, crop) {
  const w = WORDS[lang], page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: 2, colorScheme: scheme, locale: w.locale });
  page.on('pageerror', e => { throw e; });
  await page.addInitScript(([w, lang]) => {
    const on = {}, ok = async () => ({ ok: true });
    const devices = [['phone', w.phone, 'mobile'], ['mac', w.mac, 'laptop'], ['tab', w.tablet, 'tablet'], ['linux', w.linux, 'laptop']].map(([id, name, type]) => ({ id, name, type, online: true, chat: true, unread: false }));
    window.fire = (k, v) => on[k]?.(v);
    const known = { language: lang, messages: async () => window.demo || [], webCode: async () => ({ ok: true, code: '47913062' }), webDevices: async () => ({ ok: true, devices: [] }),
      state: async () => ({ alias: w.pc, autoSave: false, background: true, clipboard: false, saveDir: '', language: lang, version: '1.0.6', login: false, updates: true, pinned: false, devices, received: [], web: { enrolled: true, site: 'https://arcus-transfer.arcus-lqme.workers.dev', devices: [] } }) };
    window.arcus = new Proxy(known, { get: (t, k) => k in t ? t[k] : /^on[A-Z]/.test(k) ? cb => { on[k] = cb; return () => {}; } : ok });
  }, [w, lang]);
  await page.goto('file://' + encodeURI(root + 'desktop/ui/index.html')); await page.waitForTimeout(700);
  if (act) { await page.evaluate(act.run, act.with); await page.waitForTimeout(900); }
  await page.evaluate(() => document.activeElement?.blur());
  const image = await (crop ? page.locator(crop) : page).screenshot(); await page.close(); return image;
}
/** One window on a desktop, 1800×1200. */
async function frame(image, { dark, small, width, height }, file) {
  const page = await browser.newPage({ viewport: { width: 900, height: 600 }, deviceScaleFactor: 2 }), bar = dark ? '#201a29' : '#f4eefb', ink = dark ? '#d9cfe6' : '#4b3f5a';
  await page.setContent(`<style>*{box-sizing:border-box}body{margin:0;width:900px;height:600px;display:grid;place-items:center;overflow:hidden;background:radial-gradient(circle at 18% 15%,#ff9a55,transparent 46%),radial-gradient(circle at 88% 24%,#a06bff,transparent 52%),linear-gradient(150deg,#e9785b,#5b35b8 62%,#25155c)}
    .w{width:${width}px;border-radius:${small ? 11 : 0}px;overflow:hidden;box-shadow:0 26px 70px #0007}.b{height:32px;display:flex;align-items:center;gap:8px;padding:0 12px;font:12px system-ui;background:${bar};color:${ink}}.b img{width:16px}.b svg{margin-left:auto;width:96px;height:12px;stroke:${ink};fill:none;stroke-width:1.1}.i{display:block;width:${width}px;height:${height}px}</style>
    <div class="w"><div class="b"><img src="${uri(readFileSync(root + 'site/public/img/arcus.svg'), 'image/svg+xml')}">Arcus<svg viewBox="0 0 96 12"><path d="M4 6h10M43 1.500h9v9h-9zM82 1.500l9 9m0-9l-9 9"/></svg></div><img class="i" src="${uri(image, 'image/png')}"></div>`);
  await page.waitForTimeout(200); await page.screenshot({ path: file, type: 'jpeg', quality: 86 }); await page.close();
}
async function web(lang, name, paired) {
  const w = WORDS[lang], now = Date.now(), page = await (await browser.newContext({ viewport: { width: 800, height: 600 }, deviceScaleFactor: 1.5, locale: w.locale, colorScheme: 'light' })).newPage();
  const peers = [['pc', w.pc, 'desktop'], ['mac', w.mac, 'laptop'], ['phone', w.phone, 'phone']].map(([id, n, type]) => ({ id, name: n, type, online: true, seen: now }));
  const messages = [{ seq: 1, id: 'a', sender: 'phone', recipient: 'me', date: now - 120000, body: w.web[0] }, { seq: 2, id: 'b', sender: 'phone', recipient: 'me', date: now - 110000, file: 'photo.png', size: 512000 }, { seq: 3, id: 'c', sender: 'me', recipient: 'phone', date: now - 60000, body: w.web[1] }];
  await page.route('http://arcus.test/**', async r => {
    const path = new URL(r.request().url()).pathname;
    if (path === '/api/state') return r.fulfill({ json: { name: 'Chrome · Windows', peers, messages: JSON.parse(r.request().postData()).after ? [] : messages } });
    if (path === '/api/file') return r.fulfill({ body: SUNSET, contentType: 'application/octet-stream' });
    if (path.startsWith('/api/')) return r.fulfill({ json: {} });
    const file = path === '/' ? '/index.html' : path, type = { html: 'text/html', js: 'text/javascript', css: 'text/css', png: 'image/png' }[file.split('.').pop()];
    try { return r.fulfill({ body: readFileSync(root + 'web/public' + file), contentType: type }); } catch { return r.fulfill({ status: 404 }); }
  });
  if (paired) await page.addInitScript(() => { localStorage.setItem('arcus.session', JSON.stringify({ id: 'me', secret: 'x' })); const make = URL.createObjectURL; URL.createObjectURL = blob => make.call(URL, new Blob([blob], { type: 'image/svg+xml' })); });
  await page.goto('http://arcus.test/'); await page.waitForTimeout(900);
  if (paired) { await page.getByRole('button', { name: w.phone }).click(); await page.waitForTimeout(900); } else await page.fill('#code', '47913062');
  await page.evaluate(() => document.activeElement?.blur()); await page.screenshot({ path: `${shots}${lang}/${name}.jpg`, type: 'jpeg', quality: 86 }); await page.close();
}
for (const lang of Object.keys(WORDS)) {
  const w = WORDS[lang], at = (h, m) => new Date(2026, 11, 27, h, m).getTime(); mkdirSync(shots + lang, { recursive: true });
  const talk = { run: async demo => { window.demo = demo; await openChat('phone'); }, with: w.chat.map((x, i) => ({ id: i + 1, out: i === 2 || i === 3, kind: i % 3 ? 'text' : 'file', body: x, size: i ? 8612345 : 2412345, date: at(16, 20 + i), available: true })) };
  const received = { run: ([files, from]) => files.forEach((name, i) => fire('onReceived', { name, size: [2048, 18412345, 4812345][i], from, path: 'x' + i })), with: [w.files, w.phone] };
  await frame(await desktop(lang, 640, 440, 'light', received), { small: true, width: 640, height: 440 }, `${shots}${lang}/pc-desktop.jpg`);
  for (const scheme of ['light', 'dark']) await frame(await desktop(lang, 900, 568, scheme, talk), { dark: scheme === 'dark', width: 900, height: 568 }, `${shots}${lang}/pc-${scheme === 'dark' ? 'dark' : 'chat'}.jpg`);
  const code = await desktop(lang, 800, 600, 'light', { run: () => document.querySelector('#webBtn').click() });
  const page = await browser.newPage({ viewport: { width: 800, height: 600 }, deviceScaleFactor: 1.5 }); await page.setContent(`<body style="margin:0"><img style="width:800px;display:block" src="${uri(code, 'image/png')}">`); await page.screenshot({ path: `${shots}${lang}/web-step-code.jpg`, type: 'jpeg', quality: 86 }); await page.close();
  await web(lang, 'web-step-pair', false); await web(lang, 'web-step-chat', true);
}
await browser.close();
