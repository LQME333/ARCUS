'use strict';
const { app, BrowserWindow, ipcMain, dialog, shell, Notification, nativeTheme, Tray, Menu, clipboard, net, nativeImage } = require('electron');
const path = require('node:path');
const fs = require('node:fs');
const os = require('node:os');
const crypto = require('node:crypto');
const { pathToFileURL } = require('node:url');
const { Lan } = require('./lan');
const { Chats, kind, mime } = require('./chats');
const updater = require('./update');
const { Web } = require('./web');
const { ClipboardSync } = require('./clipboard');

let win, tray, lan, chats, web, sync, settings, openChat = null, quitting = false, issue = null;
if (process.env.ARCUS_DATA) app.setPath('userData', process.env.ARCUS_DATA); // tests: keep data apart
const pending = new Map();
const settingsFile = () => path.join(app.getPath('userData'), 'settings.json');
let startHidden = process.argv.includes('--hidden'); // started at login: stay in the tray if background receiving is on

// Open at login: the system's login items on Windows, an autostart entry on Linux.
const autostartFile = () => path.join(process.env.XDG_CONFIG_HOME || path.join(os.homedir(), '.config'), 'autostart', 'arcus.desktop');
function loginEnabled() {
  try {
    if (process.platform === 'linux') return fs.existsSync(autostartFile());
    return app.getLoginItemSettings({ args: ['--hidden'] }).openAtLogin;
  } catch { return false; }
}
function setLogin(on) {
  if (process.platform !== 'linux') return app.setLoginItemSettings({ openAtLogin: on, args: ['--hidden'] });
  const file = autostartFile();
  if (!on) return fs.rmSync(file, { force: true });
  // The installed launcher adds the X11 switch the window needs on Wayland desktops (see linux/arcus.sh).
  const launcher = path.join(path.dirname(process.execPath), 'arcus.sh');
  const exec = (process.env.APPIMAGE || (fs.existsSync(launcher) ? launcher : process.execPath)).replace(/(["`$\\])/g, '\\$1');
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, `[Desktop Entry]\nType=Application\nName=Arcus\nExec="${exec}" --hidden\nIcon=arcus\nTerminal=false\nX-GNOME-Autostart-enabled=true\n`);
}

const TEXT = {
  zh: { open: '打开 Arcus', quit: '退出', files: '个文件', background: 'Arcus 仍在后台接收文件和消息。', update_available: '有新版本 %s，打开 Arcus 即可更新。' },
  es: { open: 'Abrir Arcus', quit: 'Salir', files: 'archivo(s)', background: 'Arcus sigue recibiendo archivos y mensajes en segundo plano.', update_available: 'Hay una versión nueva (%s). Abre Arcus para actualizar.' },
  en: { open: 'Open Arcus', quit: 'Quit', files: 'file(s)', background: 'Arcus keeps receiving files and messages in the background.', update_available: 'Arcus %s is available. Open Arcus to update.' }
};
const language = () => {
  const chosen = settings.language && settings.language !== 'system' ? settings.language : app.getLocale();
  return chosen.startsWith('zh') ? 'zh' : chosen.startsWith('es') ? 'es' : chosen.startsWith('en') ? 'en' : 'zh';
};
const tr = key => TEXT[language()][key];

function loadSettings() {
  try { settings = JSON.parse(fs.readFileSync(settingsFile(), 'utf8')); } catch { settings = {}; }
  settings.fingerprint ||= crypto.randomUUID();
  settings.alias ||= os.hostname().replace(/\.local$/, '') || 'Arcus';
  settings.saveDir ||= process.env.ARCUS_SAVE_DIR || path.join(app.getPath('downloads'), 'Arcus');
  settings.autoSave ??= false;
  settings.language ||= 'system';
  settings.theme ||= 'system';
  settings.background ??= false;
  settings.clipboard ??= false;
  settings.pinned ??= false;
  settings.updates ??= true; // check GitHub for a newer Arcus once a day
  if (!Array.isArray(settings.received)) settings.received = [];
  saveSettings();
}
function saveSettings() {
  fs.mkdirSync(path.dirname(settingsFile()), { recursive: true });
  const tmp = settingsFile() + '.tmp';
  fs.writeFileSync(tmp, JSON.stringify(settings, null, 2));
  fs.renameSync(tmp, settingsFile());
}

const send = (channel, data) => { if (win && !win.isDestroyed()) win.webContents.send(channel, data); };

/** Nearby devices, paired web devices and offline devices with a conversation, in one list. */
function devices() {
  const out = [], seen = new Set();
  for (const p of lan?.list() || []) {
    seen.add(p.id);
    if (chats.list(p.id).length && chats.types[p.id] !== p.type) { chats.types[p.id] = p.type; chats.save(); }
    out.push({ id: p.id, name: p.alias, type: p.type, online: true, chat: p.chat, web: false });
  }
  // A web device can always be messaged (the service keeps messages for it); `away` only says its browser is closed.
  for (const p of web?.peers || []) { seen.add(p.id); out.push({ id: p.id, name: p.name, type: 'web', online: true, away: !p.online, chat: true, web: true }); }
  for (const [id, name] of Object.entries(chats.contacts)) {
    if (seen.has(id) || id.startsWith('web-') || !chats.list(id).length) continue;
    out.push({ id, name, type: chats.types[id] || 'phone', online: false, chat: true, web: false });
  }
  for (const d of out) d.unread = chats.unread.has(d.id);
  const live = d => d.online && !d.away ? 1 : 0;
  return out.sort((a, b) => (live(b) - live(a)) || a.name.localeCompare(b.name));
}
let devicesTimer;
const pushDevices = () => { clearTimeout(devicesTimer); devicesTimer = setTimeout(() => send('devices', devices()), 80); };

const received = () => settings.received.filter(f => fs.existsSync(f.path));
const state = () => ({
  alias: settings.alias, autoSave: settings.autoSave, saveDir: settings.saveDir, language: settings.language, theme: settings.theme,
  background: settings.background, clipboard: settings.clipboard, pinned: settings.pinned, login: loginEnabled(), version: app.getVersion(), platform: process.platform,
  updates: settings.updates, update: pendingUpdate,
  web: { enrolled: web.enrolled, site: web.site }, devices: devices(), received: received(), issue
});

function view(peer, m) {
  const exists = !!m.path && fs.existsSync(m.path);
  const k = m.kind === 'file' ? kind(m.body) : m.kind; // older versions kept some photos (.jpe, .heif…) as plain files
  return { id: m.id, out: m.out, kind: k, body: m.body, size: m.size, date: m.date, available: exists || (peer.startsWith('web-') && !m.out),
    url: exists && k === 'image' ? pathToFileURL(m.path).href : null };
}

/** A file waiting in the conversation tray: name, size and a preview address for pictures. */
function describe(p) {
  try {
    const stat = fs.statSync(p);
    if (!stat.isFile()) return null;
    const name = path.basename(p);
    return { path: p, name, size: stat.size, url: kind(name) === 'image' ? pathToFileURL(p).href : null };
  } catch { return null; }
}

/** Puts a file on the system clipboard: pictures as pictures (paste into chats and documents), other files as files. */
function copyFile(file) {
  if (kind(path.basename(file)) === 'image') {
    const image = nativeImage.createFromPath(file);
    if (!image.isEmpty()) { clipboard.writeImage(image); return; }
  }
  const url = pathToFileURL(file).href;
  if (process.platform === 'win32') clipboard.writeBuffer('FileNameW', Buffer.from(file + '\0', 'ucs2'));
  else if (process.platform === 'darwin') clipboard.writeBuffer('public.file-url', Buffer.from(url));
  else clipboard.writeBuffer('x-special/gnome-copied-files', Buffer.from('copy\n' + url));
}

function chatChanged(peer) { send('chat-changed', peer); pushDevices(); }

/** A new incoming message: unread dot unless its conversation is on screen, and a notification when Arcus is not in front. */
function incoming(peer, alias, text) {
  const visible = openChat === peer && win?.isVisible() && win.isFocused();
  if (openChat !== peer || !win?.isVisible()) chats.markUnread(peer);
  if (!visible) notify(alias, text, peer);
  chatChanged(peer);
}

function notify(title, body, peer) {
  if (!Notification.isSupported()) return;
  const n = new Notification({ title, body, icon: path.join(__dirname, 'ui', 'arcus.png') });
  if (peer) lastNotified = peer;
  n.on('click', () => { lastNotified = null; show(); if (peer) openChatWhenReady(peer); });
  // Keep recent notifications alive: once collected, a click from the notification list does nothing (Linux).
  shownNotifications.push(n);
  if (shownNotifications.length > 20) shownNotifications.shift();
  n.show();
}
const shownNotifications = [];

function show() {
  if (!win || win.isDestroyed()) createWindow(); else { win.show(); win.focus(); }
  // Opening Arcus after a message notification goes to that conversation. Clicks on notifications in the
  // GNOME notification list do not always reach the app, so the tray, dock and launcher do the same.
  const peer = lastNotified; lastNotified = null;
  if (peer && chats?.unread.has(peer)) openChatWhenReady(peer);
}
let lastNotified = null;
function openChatWhenReady(peer) {
  if (win.webContents.isLoading()) win.webContents.once('did-finish-load', () => send('open-chat', peer));
  else send('open-chat', peer);
}

function createWindow() {
  win = new BrowserWindow({
    width: 1000, height: 680, minWidth: 380, minHeight: 520, title: 'Arcus', show: false, alwaysOnTop: settings.pinned,
    backgroundColor: nativeTheme.shouldUseDarkColors ? '#120c25' : '#fbf7ff',
    icon: path.join(__dirname, 'ui', 'arcus.png'),
    webPreferences: { preload: path.join(__dirname, 'preload.js'), contextIsolation: true, sandbox: true }
  });
  win.removeMenu?.();
  win.loadFile(path.join(__dirname, 'ui', 'index.html'));
  win.once('ready-to-show', () => { if (!(startHidden && settings.background)) win.show(); startHidden = false; });
  win.webContents.setWindowOpenHandler(({ url }) => { if (/^https:\/\//.test(url)) shell.openExternal(url); return { action: 'deny' }; });
  win.webContents.on('will-navigate', e => e.preventDefault());
  win.on('focus', () => { if (openChat) { chats.markRead(openChat); pushDevices(); } });
  win.on('close', e => {
    if (settings.background && !quitting) {
      e.preventDefault();
      win.hide();
      if (!settings.backgroundTold) { settings.backgroundTold = true; saveSettings(); notify('Arcus', tr('background')); }
    }
  });
}

function updateTray() {
  if (!settings.background) { tray?.destroy(); tray = null; return; }
  if (!tray) {
    tray = new Tray(path.join(__dirname, 'ui', 'arcus.png'));
    tray.setToolTip('Arcus');
    tray.on('click', show);
  }
  tray.setContextMenu(Menu.buildFromTemplate([
    { label: tr('open'), click: show },
    { type: 'separator' },
    { label: tr('quit'), click: () => { quitting = true; app.quit(); } }
  ]));
}

// Clipboard sync: watch the local clipboard while enabled and forward changes to connected devices.
let clipTimer, lastClip = '', appliedClip = null;
function updateClipboard() {
  sync.setEnabled(settings.clipboard);
  clearInterval(clipTimer);
  if (!settings.clipboard) return;
  lastClip = clipboard.readText();
  clipTimer = setInterval(() => {
    const text = clipboard.readText();
    if (text === lastClip) return;
    lastClip = text;
    if (text && text !== appliedClip && !sync.send(text)) send('toast', 'clipboard_large');
  }, 1000);
}

async function startLan() {
  chats = new Chats(app.getPath('userData'));
  lan = new Lan({
    alias: settings.alias, fingerprint: settings.fingerprint, saveDir: settings.saveDir,
    port: Number(process.env.ARCUS_PORT) || undefined,
    attachment: (peer, id, name) => chats.attachment(peer, id, name),
    approve: offer => {
      if (settings.autoSave) return Promise.resolve(true);
      const id = crypto.randomUUID();
      if (!win?.isFocused()) notify('Arcus', `${offer.from} · ${offer.files.length === 1 ? offer.files[0].name : offer.files.length + ' ' + tr('files')}`);
      show();
      send('offer', { id, ...offer });
      return new Promise(resolve => {
        pending.set(id, resolve);
        setTimeout(() => { if (pending.delete(id)) { send('offer-closed', id); resolve(false); } }, 59000);
      });
    }
  });
  lan.on('peers', pushDevices);
  lan.on('progress', p => send('progress', p));
  lan.on('received', file => {
    settings.received.unshift({ ...file, date: Date.now() });
    settings.received = settings.received.slice(0, 50);
    saveSettings();
    send('received', file);
    if (!win?.isFocused()) notify('Arcus', `${file.from}: ${file.name}`);
  });
  lan.on('chat', m => { if (chats.add(m.peer, m.alias, { id: m.id, out: false, kind: 'text', body: m.text, size: m.text.length })) incoming(m.peer, m.alias, m.text); });
  lan.on('chat-file', f => { if (chats.add(f.peer, f.alias, { id: f.id, out: false, kind: kind(f.name), body: f.name, size: f.size, path: f.path })) incoming(f.peer, f.alias, '📎 ' + f.name); });
  // Kept for the window: the port notice can come before the page has loaded.
  lan.on('issue', e => { issue = String(e.code || e.message || e); send('issue', issue); });

  web = new Web({ settings, save: saveSettings, chats, fingerprint: settings.fingerprint, alias: settings.alias, fetch: (url, options) => net.fetch(url, options) });
  web.on('peers', pushDevices);
  web.on('changed', peers => peers.forEach(chatChanged));
  web.on('message', m => incoming(m.peer, m.alias, m.text));
  web.on('unpaired', () => send('web-state', { enrolled: false, site: web.site }));
  web.start();

  sync = new ClipboardSync(lan, text => { appliedClip = text; lastClip = text; clipboard.writeText(text); });
  try { await lan.start(); } catch (e) { issue = String(e.code || e.message); send('issue', issue); }
  updateClipboard();
}

async function sendFiles(peerId, paths, conversation) {
  paths = paths.filter(p => { try { return fs.statSync(p).isFile(); } catch { return false; } }).slice(0, 30);
  if (!paths.length) return { ok: false, canceled: true };
  try {
    if (peerId.startsWith('web-')) { await web.sendFiles(peerId, paths); return { ok: true, count: paths.length }; }
    const peer = lan.list().find(p => p.id === peerId);
    // Progress comes for every piece read (64 KiB to LocalSend apps): the window needs it a few times a second at most.
    let shown = 0;
    const progress = p => { const now = Date.now(); if (p.done || now - shown >= 100) { shown = now; send('progress', { direction: 'out', peer: peerId, ...p }); } };
    const sent = await lan.send(peerId, paths, progress, conversation);
    if (conversation && peer?.chat) {
      const pasted = path.join(app.getPath('temp'), 'Arcus-pasted') + path.sep;
      for (const f of sent) {
        const id = crypto.randomUUID();
        let kept = f.path;
        // A pasted picture lives in the temp folder, which the system empties: the conversation keeps its own copy.
        if (f.path.startsWith(pasted)) {
          try { kept = chats.attachment(peerId, id, f.name); await fs.promises.copyFile(f.path, kept); }
          catch { if (kept !== f.path) await fs.promises.unlink(kept).catch(() => {}); kept = f.path; }
        }
        chats.add(peerId, peer.alias, { id, out: true, kind: kind(f.name), body: f.name, size: f.size, path: kept });
      }
      chatChanged(peerId);
    }
    return { ok: true, count: paths.length };
  } catch (e) { return { ok: false, error: String(e.code || e.status || e.message) }; }
}

ipcMain.handle('state', () => state());
ipcMain.handle('answer', (_e, id, yes) => { const r = pending.get(id); if (r) { pending.delete(id); r(!!yes); } });
ipcMain.handle('pick-send', async (_e, peerId, conversation) => {
  const result = await dialog.showOpenDialog(win, { properties: ['openFile', 'multiSelections'] });
  if (result.canceled || !result.filePaths.length) return { ok: false, canceled: true };
  return sendFiles(String(peerId), result.filePaths, !!conversation);
});
ipcMain.handle('drop-send', (_e, peerId, paths, conversation) => sendFiles(String(peerId), Array.isArray(paths) ? paths.map(String) : [], !!conversation));
// Conversation tray: choose files without sending yet, describe dropped or pasted ones, keep pasted pictures in a temporary file.
ipcMain.handle('pick-files', async () => {
  const result = await dialog.showOpenDialog(win, { properties: ['openFile', 'multiSelections'] });
  return result.canceled ? [] : result.filePaths.map(describe).filter(Boolean);
});
ipcMain.handle('describe-files', (_e, paths) => (Array.isArray(paths) ? paths : []).map(p => describe(String(p))).filter(Boolean));
ipcMain.handle('paste-file', (_e, name, data) => {
  try {
    const bytes = Buffer.from(data);
    if (!bytes.length || bytes.length > 512 * 1024 * 1024) return null;
    let safe = String(name || '').replace(/[\\/:*?"<>|\x00-\x1f]/g, '_').trim().slice(0, 120);
    if (!safe || safe === 'image.png') {
      const d = new Date(), two = n => String(n).padStart(2, '0');
      safe = `Arcus ${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())} ${two(d.getHours())}.${two(d.getMinutes())}.${two(d.getSeconds())}.png`;
    }
    const dir = path.join(app.getPath('temp'), 'Arcus-pasted', crypto.randomUUID());
    fs.mkdirSync(dir, { recursive: true });
    const file = path.join(dir, safe);
    fs.writeFileSync(file, bytes);
    return describe(file);
  } catch { return null; }
});
ipcMain.handle('send-text', async (_e, peerId, text) => {
  peerId = String(peerId);
  text = String(text || '').trim();
  if (!text || Buffer.byteLength(text) > 4096) return { ok: false, error: 'length' };
  try {
    if (peerId.startsWith('web-')) await web.sendText(peerId, text);
    else {
      const peer = lan.list().find(p => p.id === peerId);
      const id = await lan.sendChat(peerId, text);
      chats.add(peerId, peer?.alias, { id, out: true, kind: 'text', body: text, size: text.length });
      chatChanged(peerId);
    }
    return { ok: true };
  } catch (e) { return { ok: false, error: String(e.code || e.status || e.message) }; }
});
ipcMain.handle('messages', (_e, peerId) => chats.list(String(peerId)).map(m => view(String(peerId), m)));
ipcMain.handle('chat-open', (_e, peerId) => {
  openChat = peerId ? String(peerId) : null;
  if (openChat) chats.markRead(openChat);
  pushDevices();
});
ipcMain.handle('chat-clear', (_e, peerId) => { chats.clear(String(peerId)); chatChanged(String(peerId)); });
ipcMain.handle('device-delete', async (_e, peerId) => {
  peerId = String(peerId);
  try {
    if (peerId.startsWith('web-')) await web.remove(peerId); else chats.clear(peerId, true);
    chatChanged(peerId);
    return { ok: true };
  } catch (e) { return { ok: false, error: e.code || e.message }; }
});
ipcMain.handle('attachment', async (_e, peerId, id, action) => {
  peerId = String(peerId);
  const m = chats.find(peerId, String(id));
  if (!m) return { ok: false };
  try {
    const file = peerId.startsWith('web-') && !m.out ? await web.download(peerId, m) : m.path;
    if (!file || !fs.existsSync(file)) return { ok: false, error: 'missing' };
    if (action === 'details') {
      const ext = path.extname(file).slice(1).toUpperCase(), type = mime(path.basename(file));
      const picture = kind(path.basename(file)) === 'image' ? nativeImage.createFromPath(file).getSize() : null;
      return { ok: true, size: (await fs.promises.stat(file)).size, kind: [ext, type !== 'application/octet-stream' ? type : ''].filter(Boolean).join(' · '),
        width: picture?.width || 0, height: picture?.height || 0, path: file };
    }
    if (action === 'open') { const error = await shell.openPath(file); if (error) shell.showItemInFolder(file); }
    else if (action === 'copy') copyFile(file);
    else if (action === 'save') {
      const target = await dialog.showSaveDialog(win, { defaultPath: path.join(app.getPath('downloads'), path.basename(file)) });
      if (target.canceled || !target.filePath) return { ok: false, canceled: true };
      await fs.promises.copyFile(file, target.filePath);
    }
    else shell.showItemInFolder(file);
    return { ok: true };
  } catch (e) { return { ok: false, error: e.code || e.message }; }
});
ipcMain.handle('rename', async (_e, name) => {
  const value = String(name || '').trim().slice(0, 64);
  if (!value) return state();
  settings.alias = value; saveSettings(); lan.alias = value; web.alias = value; lan.announce();
  if (web.enrolled) web.request('rename', { name: value }).catch(() => {});
  return state();
});
ipcMain.handle('set', (_e, key, value) => {
  if (key === 'autoSave') settings.autoSave = !!value;
  else if (key === 'background') { settings.background = !!value; updateTray(); }
  else if (key === 'clipboard') { settings.clipboard = !!value; updateClipboard(); }
  else if (key === 'pinned') { settings.pinned = !!value; win?.setAlwaysOnTop(settings.pinned); }
  else if (key === 'login') { try { setLogin(!!value); } catch { send('toast', 'login_error'); } }
  else if (key === 'language' && ['system', 'zh', 'es', 'en'].includes(value)) { settings.language = value; updateTray(); }
  else if (key === 'theme' && ['system', 'dark', 'light'].includes(value)) { settings.theme = value; nativeTheme.themeSource = value; }
  else if (key === 'updates') settings.updates = !!value;
  saveSettings();
  return state();
});
// ---- Updates: a newer release on GitHub is offered once; "skip" hides that version, "later" asks again tomorrow ----
let pendingUpdate = null, updating = false;
/**
 * Network for the update check and download: Chromium's stack first, then Node's. On some Windows PCs Chromium's TLS
 * handshake with GitHub fails (net_error -184/-202) while Node's and PowerShell's succeed. Each attempt may wait
 * `timeout` ms for the reply to start (GitHub can be blocked or very slow, e.g. in mainland China); update.js bounds
 * the body itself.
 */
async function updateFetch(url, { timeout = 20000, ...options } = {}) {
  const attempt = async fetcher => {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(Object.assign(new Error('timeout ' + timeout + ' ms'), { code: 'ETIMEDOUT' })), timeout);
    try { return await fetcher(url, { ...options, signal: controller.signal }); } finally { clearTimeout(timer); }
  };
  try { return await attempt((u, o) => net.fetch(u, o)); }
  catch (first) {
    try { return await attempt(fetch); }
    catch (second) { updateLog(url, first, second); throw second; }
  }
}
/** Keeps the last update errors in the data folder (update.log), to tell network trouble from other faults. */
function updateLog(...parts) {
  const text = parts.map(p => p instanceof Error ? `${p.message} ${p.cause?.code || p.cause?.message || ''}`.trim() : String(p)).join(' | ');
  try { fs.appendFileSync(path.join(app.getPath('userData'), 'update.log'), `${new Date().toISOString()} ${text}\n`); } catch {}
}

async function checkUpdates(manual = false) {
  if (!updater.assetName()) return manual && send('toast', 'up_to_date');
  if (!manual && (!settings.updates || Date.now() - (settings.updateChecked || 0) < updater.DAY)) return;
  settings.updateChecked = Date.now(); saveSettings();
  try {
    const info = await updater.latest(updateFetch);
    if (info.url && updater.newer(info.version, app.getVersion()) && (manual || info.version !== settings.skipVersion)) {
      pendingUpdate = info;
      send('update', info);
      if (!win?.isVisible()) notify('Arcus', tr('update_available').replace('%s', info.version));
    } else if (manual) send('toast', 'up_to_date');
  } catch (e) { updateLog('check', e); if (manual) send('toast', 'update_failed'); }
}
ipcMain.handle('update-check', () => checkUpdates(true));
ipcMain.handle('update-notes', () => { if (/^https:\/\/github\.com\//.test(pendingUpdate?.page || '')) shell.openExternal(pendingUpdate.page); });
ipcMain.handle('update-action', async (_e, action) => {
  const info = pendingUpdate;
  if (!info) return { ok: false };
  if (action === 'skip') { settings.skipVersion = info.version; saveSettings(); pendingUpdate = null; return { ok: true }; }
  if (action === 'later') { pendingUpdate = null; return { ok: true }; }
  if (action !== 'install' || updating) return { ok: false };
  updating = true;
  try {
    // Windows unpacks in temp and swaps; Linux leaves the package in Downloads for `sudo ./install.sh` (tests: in their data folder).
    const dir = process.platform === 'win32' ? path.join(app.getPath('temp'), 'Arcus-update')
      : process.env.ARCUS_DATA ? path.join(app.getPath('userData'), 'updates') : app.getPath('downloads');
    const file = await updater.download(updateFetch, info, dir, p => send('update-progress', p));
    const result = await updater.install(file, info.version);
    if (result.restart) { quitting = true; setTimeout(() => app.quit(), 300); return { ok: true, restart: true }; }
    shell.openPath(result.folder);
    return { ok: true, folder: result.folder, manual: result.manual };
  } catch (e) {
    // The window explains only these two; the real cause (network, disk full, unpacking) goes to update.log.
    updateLog('install', e);
    return { ok: false, error: e.code === 'update_corrupt' ? 'update_corrupt' : 'update_failed' };
  } finally { updating = false; }
});
ipcMain.handle('folder', async () => {
  const result = await dialog.showOpenDialog(win, { properties: ['openDirectory', 'createDirectory'], defaultPath: settings.saveDir });
  if (!result.canceled && result.filePaths[0]) { settings.saveDir = result.filePaths[0]; lan.saveDir = settings.saveDir; saveSettings(); }
  return state();
});
ipcMain.handle('open-folder', () => { fs.mkdirSync(settings.saveDir, { recursive: true }); shell.openPath(settings.saveDir); });
ipcMain.handle('reveal', (_e, file) => { if (typeof file === 'string' && settings.received.some(f => f.path === file)) shell.showItemInFolder(file); });
ipcMain.handle('web-enroll', async (_e, ticket) => {
  try { await web.enroll(ticket); return { ok: true }; } catch (e) { return { ok: false, error: e.code || e.message }; }
});
ipcMain.handle('web-code', async () => { try { return { ok: true, ...(await web.code()) }; } catch (e) { return { ok: false, error: e.code || e.message }; } });
ipcMain.handle('web-rename', async (_e, peerId, name) => {
  try { await web.rename(String(peerId), String(name || '').trim().slice(0, 64)); return { ok: true }; } catch (e) { return { ok: false, error: e.code || e.message }; }
});
ipcMain.handle('web-site', () => shell.openExternal(web.site));
ipcMain.handle('copy', (_e, text) => clipboard.writeText(String(text)));

if (!app.requestSingleInstanceLock()) app.quit();
else {
  app.on('second-instance', show);
  app.setAppUserModelId?.('app.arcus.desktop');
  app.whenReady().then(() => {
    loadSettings();
    nativeTheme.themeSource = settings.theme;
    startLan().then(pushDevices);
    createWindow();
    updateTray();
    // First check a little after start, then every few hours (each check itself waits a day since the last one).
    setTimeout(() => checkUpdates(), 15000);
    setInterval(() => checkUpdates(), 3 * 3600000);
  });
  app.on('before-quit', () => { quitting = true; chats?.flush(); });
  app.on('window-all-closed', () => { if (!settings.background || quitting) { lan?.stop(); app.quit(); } });
  app.on('activate', show);
}
