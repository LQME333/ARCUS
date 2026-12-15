'use strict';
// Update check against GitHub Releases. Once a day (or when asked) it reads the latest release; when it is newer
// than this copy it offers it. "Update now" downloads this platform's package, checks it against the release's
// SHA256SUMS and installs it:
//   Windows: unpacks next to the app, swaps the files after Arcus quits and opens the new copy.
//   Linux:   /opt/Arcus belongs to root, so it unpacks into Downloads and says to run `sudo ./install.sh`.
// Settings and chats live in the user data folder, not in the program folder, so updating keeps them.
const fs = require('fs');
const path = require('path');
const os = require('os');
const crypto = require('crypto');
const { spawn, execFile } = require('child_process');

const API = process.env.ARCUS_UPDATE_URL || 'https://api.github.com/repos/LQME333/ARCUS/releases/latest';
const PLATFORM = process.env.ARCUS_UPDATE_PLATFORM || process.platform; // tests: pretend to be Linux on a Mac
const DAY = 86400000;

/** True when version a is newer than version b ("1.0.10" > "1.0.9"). */
function newer(a, b) {
  const parts = v => String(v || '').replace(/^v/i, '').split('.').map(n => parseInt(n, 10) || 0);
  const x = parts(a), y = parts(b);
  for (let i = 0; i < Math.max(x.length, y.length, 3); i++) if ((x[i] || 0) !== (y[i] || 0)) return (x[i] || 0) > (y[i] || 0);
  return false;
}

function assetName(platform = PLATFORM, arch = process.arch) {
  if (platform === 'win32') return `Arcus-Windows-${arch === 'arm64' ? 'arm64' : 'x64'}.zip`;
  if (platform === 'linux') return `Arcus-Linux-${arch === 'arm64' ? 'arm64' : 'x64'}.tar.gz`;
  return null;
}

/** Downloads come only from GitHub (or from the test address set in ARCUS_UPDATE_URL). */
function trusted(url) {
  if (process.env.ARCUS_UPDATE_URL) return true;
  try { const u = new URL(url); return u.protocol === 'https:' && u.hostname === 'github.com'; } catch { return false; }
}

async function latest(fetch) {
  const r = await fetch(API, { headers: { 'User-Agent': 'Arcus-Updater', Accept: 'application/vnd.github+json' } });
  if (!r.ok) throw Object.assign(Error('update_http_' + r.status), { code: 'update_failed' });
  const release = await r.json();
  const name = assetName();
  const find = n => (release.assets || []).find(a => a.name === n);
  const asset = name && find(name), sums = find('SHA256SUMS');
  return {
    version: String(release.tag_name || '').replace(/^v/i, ''), page: release.html_url || '', name,
    url: asset && trusted(asset.browser_download_url) ? asset.browser_download_url : null,
    sums: sums && trusted(sums.browser_download_url) ? sums.browser_download_url : null
  };
}

/** Streams the package to disk while hashing it; progress(0..1). Rejects when it does not match SHA256SUMS. */
async function download(fetch, info, dir, progress) {
  const headers = { 'User-Agent': 'Arcus-Updater' };
  const sums = info.sums ? await (await fetch(info.sums, { headers })).text() : '';
  const line = sums.split('\n').find(l => l.trim().endsWith(' ' + info.name));
  const expected = line && line.trim().split(/\s+/)[0].toLowerCase();
  if (!expected) throw Object.assign(Error('no checksum'), { code: 'update_failed' });
  const r = await fetch(info.url, { headers });
  if (!r.ok || !r.body) throw Object.assign(Error('download ' + r.status), { code: 'update_failed' });
  const total = Number(r.headers.get('content-length')) || 0;
  fs.mkdirSync(dir, { recursive: true });
  const file = path.join(dir, info.name), out = fs.createWriteStream(file), hash = crypto.createHash('sha256');
  let done = 0;
  const reader = r.body.getReader();
  try {
    for (;;) {
      const { value, done: end } = await reader.read();
      if (end) break;
      hash.update(value); done += value.length;
      if (!out.write(value)) await new Promise(resolve => out.once('drain', resolve));
      if (total) progress(done / total);
    }
  } finally { await new Promise(resolve => out.end(resolve)); }
  if (hash.digest('hex') !== expected) { fs.rmSync(file, { force: true }); throw Object.assign(Error('checksum mismatch'), { code: 'update_corrupt' }); }
  return file;
}

const run = (cmd, args) => new Promise((resolve, reject) => execFile(cmd, args, { windowsHide: true }, e => e ? reject(e) : resolve()));

/** The folder inside the unpacked package that holds the program (Arcus-win32-x64, Arcus-linux-arm64…). */
function programFolder(dir) {
  const inner = fs.readdirSync(dir, { withFileTypes: true }).find(d => d.isDirectory() && /^Arcus-/.test(d.name));
  return inner ? path.join(dir, inner.name) : dir;
}

function writable(dir) {
  const probe = path.join(dir, '.arcus-update-' + process.pid);
  try { fs.writeFileSync(probe, ''); fs.rmSync(probe); return true; } catch { return false; }
}

/** The Windows swap: wait until this Arcus has quit, copy the new files over the old ones, open the new copy. */
function windowsScript(source, target, exe) {
  return ['@echo off', 'set PID=%1',
    ':wait', 'tasklist /FI "PID eq %PID%" /NH 2>nul | find " %PID% " >nul && (timeout /t 1 /nobreak >nul & goto wait)',
    `robocopy "${source}" "${target}" /E /IS /IT /R:10 /W:1 >nul`,
    `start "" "${path.join(target, exe)}"`, ''].join('\r\n');
}

/**
 * Installs a downloaded package. Returns { restart: true } when Arcus must quit now so the swap can finish, or
 * { folder } when the user has to finish it (Linux, or a Windows copy in a folder this user cannot write).
 */
async function install(file, version) {
  const unpacked = path.join(path.dirname(file), 'Arcus-' + version);
  fs.rmSync(unpacked, { recursive: true, force: true });
  fs.mkdirSync(unpacked, { recursive: true });
  if (PLATFORM === 'win32') {
    await run('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command',
      `Expand-Archive -LiteralPath '${file.replace(/'/g, "''")}' -DestinationPath '${unpacked.replace(/'/g, "''")}' -Force`]);
    const source = programFolder(unpacked), target = path.dirname(process.execPath), exe = path.basename(process.execPath);
    if (!writable(target)) return { folder: source, manual: 'windows' };
    const script = path.join(os.tmpdir(), `arcus-update-${version}.cmd`);
    fs.writeFileSync(script, windowsScript(source, target, exe));
    spawn('cmd.exe', ['/c', script, String(process.pid)], { detached: true, stdio: 'ignore', windowsHide: true }).unref();
    return { restart: true };
  }
  await run('tar', ['-xzf', file, '-C', unpacked]);
  return { folder: programFolder(unpacked), manual: 'linux' };
}

module.exports = { DAY, newer, assetName, latest, download, install, windowsScript, trusted };
