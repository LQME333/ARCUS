'use strict';
const { app, BrowserWindow, ipcMain, dialog, shell, Notification, nativeTheme } = require('electron');
const path = require('node:path');
const fs = require('node:fs');
const os = require('node:os');
const crypto = require('node:crypto');
const { Lan } = require('./lan');

const BETA = 'https://arcus-beta.arcus-lqme.workers.dev';
let win, lan, settings, pending = new Map();
const settingsFile = () => path.join(app.getPath('userData'), 'settings.json');

function loadSettings() {
  try { settings = JSON.parse(fs.readFileSync(settingsFile(), 'utf8')); } catch { settings = {}; }
  settings.fingerprint ||= crypto.randomUUID();
  settings.alias ||= os.hostname().replace(/\.local$/, '') || 'Arcus';
  settings.saveDir ||= process.env.ARCUS_SAVE_DIR || path.join(app.getPath('downloads'), 'Arcus');
  settings.autoSave ??= false;
  saveSettings();
}
function saveSettings() {
  fs.mkdirSync(path.dirname(settingsFile()), { recursive: true });
  fs.writeFileSync(settingsFile(), JSON.stringify(settings, null, 2));
}
const send = (channel, data) => { if (win && !win.isDestroyed()) win.webContents.send(channel, data); };
const state = () => ({ alias: settings.alias, autoSave: settings.autoSave, saveDir: settings.saveDir, peers: lan?.list() || [] });

function createWindow() {
  win = new BrowserWindow({
    width: 960, height: 660, minWidth: 380, minHeight: 520, title: 'Arcus',
    backgroundColor: nativeTheme.shouldUseDarkColors ? '#120c25' : '#fbf7ff',
    icon: path.join(__dirname, 'ui', 'arcus.png'),
    webPreferences: { preload: path.join(__dirname, 'preload.js'), contextIsolation: true, sandbox: true }
  });
  win.removeMenu?.();
  win.loadFile(path.join(__dirname, 'ui', 'index.html'));
  win.webContents.setWindowOpenHandler(({ url }) => { if (/^https:\/\//.test(url)) shell.openExternal(url); return { action: 'deny' }; });
}

function notify(title, body) {
  if (win?.isFocused() || !Notification.isSupported()) return;
  const n = new Notification({ title, body, icon: path.join(__dirname, 'ui', 'arcus.png') });
  n.on('click', () => { win?.show(); win?.focus(); });
  n.show();
}

async function startLan() {
  lan = new Lan({
    alias: settings.alias, fingerprint: settings.fingerprint, saveDir: settings.saveDir,
    port: Number(process.env.ARCUS_PORT) || undefined,
    approve: offer => {
      if (settings.autoSave) return Promise.resolve(true);
      const id = crypto.randomUUID();
      notify('Arcus', `${offer.from} · ${offer.files.length} ${offer.files.length === 1 ? offer.files[0].name : 'files'}`);
      send('offer', { id, ...offer });
      return new Promise(resolve => {
        pending.set(id, resolve);
        setTimeout(() => { if (pending.delete(id)) { send('offer-closed', id); resolve(false); } }, 59000);
      });
    }
  });
  lan.on('peers', peers => send('peers', peers));
  lan.on('progress', p => send('progress', p));
  lan.on('received', file => { send('received', file); notify('Arcus', `${file.from}: ${file.name}`); });
  lan.on('issue', e => send('issue', String(e.code || e.message)));
  try { await lan.start(); } catch (e) { send('issue', String(e.code || e.message)); }
}

ipcMain.handle('state', () => state());
ipcMain.handle('answer', (_e, id, yes) => { const r = pending.get(id); if (r) { pending.delete(id); r(!!yes); } });
ipcMain.handle('send', async (_e, peerId) => {
  const result = await dialog.showOpenDialog(win, { properties: ['openFile', 'multiSelections'] });
  if (result.canceled || !result.filePaths.length) return { ok: false, canceled: true };
  try {
    await lan.send(peerId, result.filePaths.slice(0, 30), p => send('progress', { direction: 'out', ...p }));
    return { ok: true, count: result.filePaths.length };
  } catch (e) { return { ok: false, error: String(e.status || e.message) }; }
});
ipcMain.handle('rename', (_e, name) => {
  const value = String(name || '').trim().slice(0, 64);
  if (!value) return state();
  settings.alias = value; saveSettings(); lan.alias = value; lan.announce();
  return state();
});
ipcMain.handle('autosave', (_e, on) => { settings.autoSave = !!on; saveSettings(); return state(); });
ipcMain.handle('folder', async () => {
  const result = await dialog.showOpenDialog(win, { properties: ['openDirectory', 'createDirectory'], defaultPath: settings.saveDir });
  if (!result.canceled && result.filePaths[0]) { settings.saveDir = result.filePaths[0]; lan.saveDir = settings.saveDir; saveSettings(); }
  return state();
});
ipcMain.handle('open-folder', () => { fs.mkdirSync(settings.saveDir, { recursive: true }); shell.openPath(settings.saveDir); });
ipcMain.handle('reveal', (_e, file) => { if (typeof file === 'string' && file.startsWith(settings.saveDir)) shell.showItemInFolder(file); });
ipcMain.handle('remote', () => {
  const remote = new BrowserWindow({ width: 1000, height: 700, title: 'Arcus Beta', parent: undefined,
    webPreferences: { partition: 'persist:arcus-beta', contextIsolation: true, sandbox: true } });
  remote.removeMenu?.();
  remote.loadURL(BETA);
});

app.setAppUserModelId?.('app.arcus.desktop');
app.whenReady().then(() => { loadSettings(); createWindow(); startLan(); });
app.on('window-all-closed', () => { lan?.stop(); app.quit(); });
