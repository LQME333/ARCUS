'use strict';
// Update check against GitHub Releases. Once a day (or when asked) it reads the latest release; when it is newer
// than this copy it offers it. "Update now" downloads this platform's package, checks it against the release's
// SHA256SUMS and installs it:
//   Windows: unpacks in the temp folder, swaps the files after Arcus quits and opens the new copy.
//   Linux:   /opt/Arcus belongs to root, so it unpacks into Downloads and says to run `sudo ./install.sh`.
// Settings and chats live in the user data folder, not in the program folder, so updating keeps them.
const fs = require('fs');
const os = require('os');
const path = require('path');
const crypto = require('crypto');
const { spawn, execFile } = require('child_process');
// Electron's fs treats app.asar as a folder, so a tree that holds one can only be deleted with the plain fs.
const plainFs = process.versions.electron ? require('original-fs') : fs;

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

/** Reads a body chunk by chunk; fails when it stays silent for `stall` ms or `signal` aborts (and drops the connection). */
async function pump(r, onChunk, stall = STALL, signal) {
  const reader = r.body.getReader();
  for (;;) {
    let timer, cancel;
    const silent = new Promise((_, reject) => {
      timer = setTimeout(() => reject(failed('stalled')), stall);
      cancel = () => reject(failed('canceled', 'canceled'));
      if (signal?.aborted) cancel(); else signal?.addEventListener('abort', cancel);
    });
    let step;
    try { step = await Promise.race([reader.read(), silent]); }
    catch (e) { reader.cancel().catch(() => {}); throw e; }
    finally { clearTimeout(timer); signal?.removeEventListener('abort', cancel); }
    if (step.done) return;
    await onChunk(step.value);
  }
}

/** A small text body (release details, checksums), at most 4 MiB. */
async function text(r, signal) {
  if (!r.body) return '';
  const chunks = []; let size = 0;
  await pump(r, chunk => { size += chunk.length; if (size > 4 * 1024 * 1024) throw failed('too large'); chunks.push(chunk); }, HEADERS_TIMEOUT, signal);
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
async function download(fetch, info, dir, progress, signal) {
  const headers = { 'User-Agent': 'Arcus-Updater' };
  if (!info.sums) throw failed('no checksum');
  const listed = await fetch(info.sums, { headers, timeout: HEADERS_TIMEOUT, signal });
  if (!listed.ok) throw failed('checksums ' + listed.status);
  const line = (await text(listed, signal)).split('\n').find(l => l.trim().endsWith(' ' + info.name));
  const expected = line && line.trim().split(/\s+/)[0].toLowerCase();
  if (!expected) throw failed('no checksum');
  const r = await fetch(info.url, { headers, timeout: HEADERS_TIMEOUT, signal });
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
    }, STALL, signal);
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
const run = (cmd, args, signal) => new Promise((resolve, reject) => execFile(cmd, args, { windowsHide: true, timeout: 10 * 60000, signal },
  e => e ? reject(signal?.aborted ? failed('canceled', 'canceled') : failed(`${cmd}: ${e.message}`, 'update_blocked')) : resolve()));

/** The folder inside the unpacked package that holds the program (Arcus-win32-x64, Arcus-linux-arm64…). */
function programFolder(dir) {
  const inner = fs.readdirSync(dir, { withFileTypes: true }).find(d => d.isDirectory() && /^Arcus-/.test(d.name));
  return inner ? path.join(dir, inner.name) : dir;
}

/** The full path as the disk has it: %TEMP% can come in its short form (C:\Users\ZHANGS~1\…), the program's does not. */
function realPath(p) { try { return fs.realpathSync.native(p); } catch { return p; } }

function writable(dir) {
  const probe = path.join(dir, '.arcus-update-' + process.pid);
  try { fs.writeFileSync(probe, ''); fs.rmSync(probe); return true; } catch { return false; }
}

/**
 * The Windows swap, run by the new copy's own Arcus.exe in Node mode (ELECTRON_RUN_AS_NODE): a program without a
 * console, so no window appears, and one that is not in the folder being replaced. It waits until this Arcus has
 * quit (at most a minute) and opens the new copy. A batch file with tasklist/find hung on Windows 11 and showed a
 * console window.
 * All or nothing, also when the computer is switched off half way: first the program folder gets a complete set of the
 * new files (.arcus-new) and of the old ones (.arcus-old, second names for the same files), written down in .arcus-swap.
 * Then each file that differs is replaced in one step, so none is ever missing and there is always an Arcus to open.
 * Both sets stay whole until the end: whoever finds .arcus-swap (recover() below, at the next start) can simply do it
 * again, and going back is the same with the other set.
 * If another program holds a file (a second Arcus, an antivirus), it puts everything back and tries again for a while;
 * if that never works the old version opens with --update-failed=<reason>. Without `source` it only finishes a swap.
 * Electron's fs treats .asar files as folders; noAsar makes it copy resources/app.asar as the plain file it is.
 */
const WINDOWS_HELPER = `'use strict';
process.noAsar = true;
const fs = require('fs'), path = require('path'), { spawn } = require('child_process');
const [pid, source, target, exe, log, versions, ...open] = process.argv.slice(2);
const fresh = path.join(target, '.arcus-new'), old = path.join(target, '.arcus-old'), journal = path.join(target, '.arcus-swap');
const alive = () => { try { process.kill(Number(pid), 0); return true; } catch { return false; } };
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
(async () => {
  const note = e => { try { if (log) fs.appendFileSync(log, new Date().toISOString() + ' swap | ' + (e.message || e) + '\\n'); } catch {} };
  const drop = dir => { try { fs.rmSync(dir, { recursive: true, force: true, maxRetries: 5 }); } catch {} };
  const list = dir => fs.readdirSync(dir, { withFileTypes: true }).flatMap(d => d.isDirectory() ? list(path.join(dir, d.name)).map(f => path.join(d.name, f)) : [d.name]);
  // On the disk for good, not only in memory, before anything relies on it.
  const flush = file => { let fd; try { fd = fs.openSync(file, 'r+'); fs.fsyncSync(fd); } catch {} finally { if (fd !== undefined) fs.closeSync(fd); } };
  const read = () => { try { const j = JSON.parse(fs.readFileSync(journal, 'utf8')); return Array.isArray(j.files) ? j : null; } catch { return null; } };
  const write = data => {
    fs.writeFileSync(journal + '.tmp', JSON.stringify({ ...data, pid: process.pid, time: Date.now() }));
    flush(journal + '.tmp'); fs.renameSync(journal + '.tmp', journal);
  };
  // Without the journal what is left in .arcus-old and .arcus-new is only rubbish; with it, it is still needed.
  const close = async () => {
    for (let i = 0; i < 20; i++) { try { fs.rmSync(journal, { force: true }); drop(old); drop(fresh); return true; } catch { await sleep(250); } }
    return false;
  };
  // A second name for the same file, or a copy where the disk has no such thing.
  const link = (from, to) => {
    fs.mkdirSync(path.dirname(to), { recursive: true }); fs.rmSync(to, { force: true });
    try { fs.linkSync(from, to); } catch { fs.copyFileSync(from, to); flush(to); }
  };
  const same = (a, b) => {
    const open = [];
    try {
      const [x, y] = [a, b].map(f => fs.statSync(f, { bigint: true }));
      if (x.size !== y.size || (x.ino === y.ino && x.dev === y.dev)) return x.size === y.size;
      for (const f of [a, b]) open.push(fs.openSync(f, 'r'));
      const p = Buffer.alloc(1 << 20), q = Buffer.alloc(1 << 20);
      for (;;) { const n = fs.readSync(open[0], p), m = fs.readSync(open[1], q); if (n !== m || !p.subarray(0, n).equals(q.subarray(0, m))) return false; if (!n) return true; }
    } catch { return false; } finally { open.forEach(fd => fs.closeSync(fd)); }
  };
  // Puts the file of one of the two sets in its place, unless it is there already. Files the old version did not have go.
  const put = (set, f) => {
    const from = path.join(set, f), to = path.join(target, f), spare = path.join(fresh, '.tmp');
    if (set === old && !fs.existsSync(from)) return fs.rmSync(to, { force: true });
    if (same(from, to)) return;
    link(from, spare); fs.mkdirSync(path.dirname(to), { recursive: true }); fs.renameSync(spare, to);
  };
  // The program last, and just before it the snapshots, which only work with their own version of it.
  const rank = f => f === exe ? 2 : /^(v8_context_snapshot|snapshot_blob)\\.bin$/.test(f) ? 1 : 0;
  const forward = files => { for (const f of files) put(fresh, f); };
  async function backward(files) {
    const until = Date.now() + 10000;
    let whole = true;
    for (const f of [...files].reverse()) for (;;) {
      try { put(old, f); break; } catch (e) { if (Date.now() > until) { note(e); whole = false; break; } await sleep(250); }
    }
    return whole;
  }
  let failure = null, half = false;
  async function swap(files) {
    const until = Date.now() + 120000;
    for (let attempt = 0; attempt < 45 && Date.now() < until; attempt++) {
      try { forward(files); half = false; return true; }
      catch (e) { failure = e; half = !await backward(files); await sleep(1000); }
    }
    return false;
  }
  async function stage() {
    for (let attempt = 0; ; attempt++) {
      try {
        write({ versions: versions.split(' ') }); // being copied: nothing has been touched yet
        drop(old); drop(fresh);
        const files = list(source).sort((a, b) => rank(a) - rank(b));
        // File by file: some versions of Node crash in cpSync when the path is not plain ASCII (a Chinese user name).
        for (const f of files) {
          const from = path.join(source, f), to = path.join(fresh, f), now = path.join(target, f);
          fs.mkdirSync(path.dirname(to), { recursive: true }); fs.copyFileSync(from, to); flush(to);
          if (fs.existsSync(now)) link(now, path.join(old, f));
        }
        for (const f of files) if (fs.statSync(path.join(fresh, f)).size !== fs.statSync(path.join(source, f)).size) throw new Error('incomplete copy: ' + f);
        write({ versions: versions.split(' '), files });
        return files;
      } catch (e) { failure = e; if (attempt >= 44 || /^(ENOSPC|EDQUOT)$/.test(e.code)) return null; await sleep(1000); }
    }
  }
  const before = read(); // an earlier swap was cut short: that one is finished first
  try { if (before) write(before); } catch {} // this helper has it now
  for (let i = 0; i < 120 && alive(); i++) await sleep(500);
  let done = false;
  if (alive()) failure = new Error('Arcus did not quit');
  else {
    done = !before || await swap(before.files);
    if (source && done) {
      const files = await stage();
      done = !!files && await swap(files);
    }
    if (!half && !await close()) { half = true; done = false; }
  }
  if (!done) note(failure || 'cannot delete .arcus-swap');
  const reason = half ? 'half' : failure && /^(ENOSPC|EDQUOT)$/.test(failure.code) ? 'space' : 'busy';
  // The new Arcus must start as the app, not in Node mode like this helper.
  const env = Object.assign({}, process.env);
  delete env.ELECTRON_RUN_AS_NODE; delete env.ELECTRON_NO_ASAR;
  const app = spawn(path.join(target, exe), done ? open : ['--update-failed=' + reason, ...open], { detached: true, stdio: 'ignore', env });
  app.on('error', note); app.unref();
})();
`;

const JOURNAL = '.arcus-swap';
const HELPER_ENV = { ELECTRON_RUN_AS_NODE: '1', ELECTRON_NO_ASAR: '1' };
/** Starts the swap helper with `program` (an Arcus.exe outside the folder being replaced); resolves once it runs. */
function startHelper(program, script, args) {
  fs.mkdirSync(path.dirname(script), { recursive: true });
  fs.writeFileSync(script, WINDOWS_HELPER);
  // Security software can refuse to start a program from the temp folder.
  return new Promise((resolve, reject) => {
    const child = spawn(program, [script, String(process.pid), ...args], { env: { ...process.env, ...HELPER_ENV }, detached: true, stdio: 'ignore', windowsHide: true });
    child.once('error', e => reject(failed('helper: ' + e.message, 'update_blocked')));
    child.once('spawn', () => { child.unref(); resolve(); });
  });
}

/**
 * At start, before anything else: finishes a Windows swap that was cut short (the computer was switched off), so old
 * and new files are never left mixed. Returns true when this Arcus must quit now: the helper does the rest and opens
 * it again with the arguments in `open`. Also when Arcus was opened by hand while a helper is still working.
 * `version` is the one running.
 */
async function recover(dir, { program = path.dirname(process.execPath), exe = path.basename(process.execPath), version, log = '', open = [] } = {}) {
  const journal = path.join(program, JOURNAL), forget = () => { try { plainFs.rmSync(journal, { force: true }); } catch {} return false; };
  let swap;
  try { swap = JSON.parse(plainFs.readFileSync(journal, 'utf8')); } catch { return forget(); } // none: nothing to do
  // The helper is still there, unless the computer was restarted since (its number may belong to another program now).
  const age = Date.now() - swap.time;
  if (age >= 0 && age < 5 * 60000 && age < os.uptime() * 1000) try { process.kill(swap.pid, 0); return true; } catch {}
  // Nothing had been replaced yet, or the user has copied another version over it since: only cleanup() is needed.
  if (!Array.isArray(swap.files) || !swap.versions?.includes(version)) return forget();
  // The helper must not run from the folder it repairs: a copy of the new version does it.
  const from = path.join(dir, 'Arcus-helper');
  for (const f of swap.files) {
    plainFs.mkdirSync(path.dirname(path.join(from, f)), { recursive: true }); plainFs.copyFileSync(path.join(program, '.arcus-new', f), path.join(from, f));
  }
  await startHelper(path.join(from, exe), path.join(dir, 'arcus-update.js'), ['', program, exe, log, '', ...open]);
  return true;
}

/**
 * Removes what an earlier Windows update left behind: the package and its unpacked copy in the temp folder (about
 * half a gigabyte) and the files set aside in the program folder. A newer copy stays: the user may still be copying
 * it by hand, and so does the one that is running. Nothing is touched while a swap is not finished: it needs it all.
 */
function cleanup(dir, current, program = path.dirname(process.execPath)) {
  const remove = p => { try { plainFs.rmSync(p, { recursive: true, force: true }); } catch {} };
  if (fs.existsSync(path.join(program, JOURNAL))) return;
  remove(path.join(program, '.arcus-old')); remove(path.join(program, '.arcus-new')); remove(path.join(program, JOURNAL + '.tmp'));
  let names = [];
  try { names = fs.readdirSync(dir); } catch { return; }
  const inside = path.relative(realPath(dir), realPath(program)), running = !!inside && !inside.startsWith('..') && !path.isAbsolute(inside);
  if (running || names.some(n => newer((/^Arcus-(\d+(?:\.\d+)*)/.exec(n) || [])[1], current))) return;
  remove(dir);
}

/**
 * Installs a downloaded package. Returns { restart: true } when Arcus must quit now so the swap can finish, or
 * { folder } when the user has to finish it (Linux, or a Windows copy in a folder this user cannot write).
 * `from` is the version running now. `ready` is awaited right before the swap (running transfers end first); `signal` cancels until then.
 */
async function install(file, version, { ready = async () => {}, signal, log = '', from = '' } = {}) {
  // A folder left by an earlier attempt can still be held by Windows for a while (antivirus scan, an old helper);
  // then unpack next to it instead of failing.
  let unpacked = path.join(path.dirname(file), 'Arcus-' + version);
  try { plainFs.rmSync(unpacked, { recursive: true, force: true }); }
  catch { unpacked += '-' + Date.now(); }
  fs.mkdirSync(unpacked, { recursive: true });
  if (PLATFORM === 'win32') {
    await run('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command',
      `Expand-Archive -LiteralPath '${file.replace(/'/g, "''")}' -DestinationPath '${unpacked.replace(/'/g, "''")}' -Force`], signal);
    const source = programFolder(unpacked), target = path.dirname(process.execPath), exe = path.basename(process.execPath);
    if (!writable(target)) return { folder: source, manual: 'windows' };
    // Someone may have renamed Arcus.exe: the new program takes that name, so shortcuts and "open at login" keep working.
    if (!fs.existsSync(path.join(source, exe)) && fs.existsSync(path.join(source, 'Arcus.exe'))) fs.renameSync(path.join(source, 'Arcus.exe'), path.join(source, exe));
    await ready();
    if (signal?.aborted) throw failed('canceled', 'canceled');
    // Quit only once the helper runs.
    await startHelper(path.join(source, exe), path.join(path.dirname(file), 'arcus-update.js'), [source, target, exe, log, from + ' ' + version]);
    return { restart: true };
  }
  await run('tar', ['-xzf', file, '-C', unpacked], signal);
  try { fs.rmSync(file, { force: true }); } catch {} // unpacked: no need for a second copy of 114 MB in Downloads
  return { folder: programFolder(unpacked), manual: 'linux' };
}

module.exports = { DAY, newer, assetName, latest, download, install, recover, cleanup, realPath, trusted, WINDOWS_HELPER };
