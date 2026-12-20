'use strict';
// Update check against GitHub Releases. Once a day (or when asked) it reads the latest release; when it is newer
// than this copy it offers it. "Update now" downloads this platform's package, checks it against the release's
// SHA256SUMS and installs it:
//   Windows: unpacks next to the app, swaps the files after Arcus quits and opens the new copy.
//   Linux:   /opt/Arcus belongs to root, so it unpacks into Downloads and says to run `sudo ./install.sh`.
// Settings and chats live in the user data folder, not in the program folder, so updating keeps them.
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { spawn, execFile } = require('child_process');

const API = process.env.ARCUS_UPDATE_URL || 'https://api.github.com/repos/LQME333/ARCUS/releases/latest';
const PLATFORM = process.env.ARCUS_UPDATE_PLATFORM || process.platform; // tests: pretend to be Linux on a Mac
const DAY = 86400000;
// Every step is bounded, so a blocked or very slow GitHub (common in mainland China) ends in a clear "failed"
// instead of a check or download that never finishes: `timeout` is how long fetch may wait for the reply headers
// (the caller's fetch enforces it), STALL how long a body may send nothing.
const HEADERS_TIMEOUT = 20000, STALL = 60000;
const failed = (message, code = 'update_failed') => Object.assign(new Error(message), { code });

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

/** Reads a body chunk by chunk; fails when it stays silent for `stall` ms (and drops the connection). */
async function pump(r, onChunk, stall = STALL) {
  const reader = r.body.getReader();
  for (;;) {
    let timer;
    const silent = new Promise((_, reject) => { timer = setTimeout(() => reject(failed('stalled')), stall); });
    let step;
    try { step = await Promise.race([reader.read(), silent]); }
    catch (e) { reader.cancel().catch(() => {}); throw e; }
    finally { clearTimeout(timer); }
    if (step.done) return;
    await onChunk(step.value);
  }
}

/** A small text body (release details, checksums), at most 4 MiB. */
async function text(r) {
  if (!r.body) return '';
  const chunks = []; let size = 0;
  await pump(r, chunk => { size += chunk.length; if (size > 4 * 1024 * 1024) throw failed('too large'); chunks.push(chunk); }, HEADERS_TIMEOUT);
  return Buffer.concat(chunks).toString('utf8');
}

async function latest(fetch) {
  const r = await fetch(API, { headers: { 'User-Agent': 'Arcus-Updater', Accept: 'application/vnd.github+json' }, timeout: HEADERS_TIMEOUT });
  if (!r.ok) throw failed('update_http_' + r.status);
  const release = JSON.parse(await text(r));
  const name = assetName();
  const find = n => (Array.isArray(release.assets) ? release.assets : []).find(a => a?.name === n);
  const asset = name && find(name), sums = find('SHA256SUMS');
  // The version names a folder (Arcus-<version>), so only plain version characters are accepted.
  const version = String(release.tag_name || '').replace(/^v/i, '');
  const valid = /^[0-9][0-9A-Za-z.+-]{0,31}$/.test(version);
  return {
    version, page: release.html_url || '', name,
    url: valid && asset && trusted(asset.browser_download_url) ? asset.browser_download_url : null,
    sums: sums && trusted(sums.browser_download_url) ? sums.browser_download_url : null
  };
}

/**
 * Streams the package to <name>.part while hashing it; progress(0..1). Only a complete file that matches SHA256SUMS
 * gets its real name; a failed or interrupted download leaves nothing behind (Linux downloads into Downloads).
 */
async function download(fetch, info, dir, progress) {
  const headers = { 'User-Agent': 'Arcus-Updater' };
  if (!info.sums) throw failed('no checksum');
  const listed = await fetch(info.sums, { headers, timeout: HEADERS_TIMEOUT });
  if (!listed.ok) throw failed('checksums ' + listed.status);
  const line = (await text(listed)).split('\n').find(l => l.trim().endsWith(' ' + info.name));
  const expected = line && line.trim().split(/\s+/)[0].toLowerCase();
  if (!expected) throw failed('no checksum');
  const r = await fetch(info.url, { headers, timeout: HEADERS_TIMEOUT });
  if (!r.ok || !r.body) throw failed('download ' + r.status);
  const total = Number(r.headers.get('content-length')) || 0;
  fs.mkdirSync(dir, { recursive: true });
  const file = path.join(dir, info.name), part = file + '.part', hash = crypto.createHash('sha256');
  const out = fs.createWriteStream(part);
  let done = 0, broken = null;
  out.on('error', e => { broken ||= e; });
  try {
    await pump(r, async value => {
      if (broken) throw broken;
      hash.update(value); done += value.length;
      if (!out.write(value)) await new Promise(resolve => {
        const go = () => { out.off('drain', go); out.off('error', go); resolve(); };
        out.on('drain', go); out.on('error', go);
      });
      if (total) progress(Math.min(1, done / total));
    });
    await new Promise((resolve, reject) => out.end(e => e ? reject(e) : resolve()));
    if (broken) throw broken;
    if (hash.digest('hex') !== expected) throw failed('checksum mismatch', 'update_corrupt');
    fs.renameSync(part, file);
  } catch (e) {
    // Close the file before deleting it: Windows refuses to delete an open file.
    if (!out.closed) await new Promise(resolve => { out.once('close', resolve); out.destroy(); });
    try { fs.rmSync(part, { force: true }); } catch {}
    throw e;
  }
  return file;
}

// Unpacking a large package can be slow (antivirus scans every file on Windows), but never endless.
const run = (cmd, args) => new Promise((resolve, reject) => execFile(cmd, args, { windowsHide: true, timeout: 10 * 60000 }, e => e ? reject(e) : resolve()));

/** The folder inside the unpacked package that holds the program (Arcus-win32-x64, Arcus-linux-arm64…). */
function programFolder(dir) {
  const inner = fs.readdirSync(dir, { withFileTypes: true }).find(d => d.isDirectory() && /^Arcus-/.test(d.name));
  return inner ? path.join(dir, inner.name) : dir;
}

function writable(dir) {
  const probe = path.join(dir, '.arcus-update-' + process.pid);
  try { fs.writeFileSync(probe, ''); fs.rmSync(probe); return true; } catch { return false; }
}

/**
 * The Windows swap, run by the new copy's own Arcus.exe in Node mode (ELECTRON_RUN_AS_NODE): a program without a
 * console, so no window appears, and one that is not in the folder being replaced. It waits until this Arcus has
 * quit (at most a minute), copies the new files over the old ones (retrying while Windows still holds them) and
 * opens the new copy. A batch file with tasklist/find hung on Windows 11 and showed a console window.
 * Electron's fs treats .asar files as folders; noAsar makes it copy resources/app.asar as the plain file it is.
 */
const WINDOWS_HELPER = `'use strict';
process.noAsar = true;
const fs = require('fs'), path = require('path'), { spawn } = require('child_process');
const [pid, source, target, exe] = process.argv.slice(2);
const alive = () => { try { process.kill(Number(pid), 0); return true; } catch { return false; } };
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
(async () => {
  for (let i = 0; i < 120 && alive(); i++) await sleep(500);
  for (let attempt = 0; attempt < 30; attempt++) {
    try { fs.cpSync(source, target, { recursive: true, force: true }); break; } catch { await sleep(1000); }
  }
  // The new Arcus must start as the app, not in Node mode like this helper.
  const env = Object.assign({}, process.env);
  delete env.ELECTRON_RUN_AS_NODE; delete env.ELECTRON_NO_ASAR;
  spawn(path.join(target, exe), [], { detached: true, stdio: 'ignore', env }).unref();
})();
`;

/**
 * Installs a downloaded package. Returns { restart: true } when Arcus must quit now so the swap can finish, or
 * { folder } when the user has to finish it (Linux, or a Windows copy in a folder this user cannot write).
 */
async function install(file, version) {
  // A folder left by an earlier attempt can still be held by Windows for a while (antivirus scan, an old helper);
  // then unpack next to it instead of failing.
  let unpacked = path.join(path.dirname(file), 'Arcus-' + version);
  try { fs.rmSync(unpacked, { recursive: true, force: true }); }
  catch { unpacked += '-' + Date.now(); }
  fs.mkdirSync(unpacked, { recursive: true });
  if (PLATFORM === 'win32') {
    await run('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command',
      `Expand-Archive -LiteralPath '${file.replace(/'/g, "''")}' -DestinationPath '${unpacked.replace(/'/g, "''")}' -Force`]);
    const source = programFolder(unpacked), target = path.dirname(process.execPath), exe = path.basename(process.execPath);
    if (!writable(target)) return { folder: source, manual: 'windows' };
    const helper = path.join(path.dirname(file), 'arcus-update.js');
    fs.writeFileSync(helper, WINDOWS_HELPER);
    spawn(path.join(source, exe), [helper, String(process.pid), source, target, exe],
      { env: { ...process.env, ELECTRON_RUN_AS_NODE: '1', ELECTRON_NO_ASAR: '1' }, detached: true, stdio: 'ignore', windowsHide: true }).unref();
    return { restart: true };
  }
  await run('tar', ['-xzf', file, '-C', unpacked]);
  return { folder: programFolder(unpacked), manual: 'linux' };
}

module.exports = { DAY, newer, assetName, latest, download, install, trusted, WINDOWS_HELPER };
