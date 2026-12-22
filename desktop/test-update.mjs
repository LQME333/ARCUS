// The Windows update on the Mac: the swap helper runs in the real Electron (Node mode), with files locked by `chflags uchg`,
// and install() runs with a stand-in for PowerShell. Run: node test-update.mjs (about two minutes)
import fs from 'node:fs'; import path from 'node:path'; import { tmpdir } from 'node:os'; import { spawn, spawnSync, execFileSync } from 'node:child_process'; import { createRequire } from 'node:module';
process.env.ARCUS_UPDATE_PLATFORM = 'win32';
const require = createRequire(import.meta.url); const u = require('./update.js');
const E = new URL('./node_modules/electron/dist/Electron.app/Contents/MacOS/Electron', import.meta.url).pathname;
const base = fs.mkdtempSync(path.join(tmpdir(), 'arcus-swap-测试-')); const ok = (n, c, x = '') => { console.log(c ? 'PASS' : 'FAIL', n, x); if (!c) process.exitCode = 1; };
const sleep = ms => new Promise(r => setTimeout(r, ms));
const helper = path.join(base, 'arcus-update.js'); fs.writeFileSync(helper, u.WINDOWS_HELPER);
const read = f => fs.readFileSync(f, 'utf8');
function make(name) {
  const s = path.join(base, name, 'src'), t = path.join(base, name, 'app');
  for (const [d, v] of [[s, 'new'], [t, 'old']]) { fs.mkdirSync(path.join(d, 'resources'), { recursive: true }); fs.mkdirSync(path.join(d, 'locales'), { recursive: true });
    fs.writeFileSync(path.join(d, 'Arcus.exe'), `#!/bin/sh\n[ -n "$ELECTRON_RUN_AS_NODE" ] && exec "${process.execPath}" "$@"\necho "${v} $@" > "$(dirname "$0")/started"\n`, { mode: 0o755 });
    for (const f of ['a.dll', 'v8_context_snapshot.bin', 'z.pak', 'resources/app.asar', 'locales/zh.pak']) fs.writeFileSync(path.join(d, f), v); }
  fs.writeFileSync(path.join(s, 'added.dll'), 'new'); fs.writeFileSync(path.join(t, 'user.txt'), 'mine'); return [s, t];
}
const run = (s, t, pid) => new Promise(r => spawn(E, [helper, String(pid), s, t, 'Arcus.exe', path.join(base, 'log'), '1.0.0 9.9.9'], { env: { ...process.env, ELECTRON_RUN_AS_NODE: '1', ELECTRON_NO_ASAR: '1' }, stdio: 'inherit' }).on('exit', r));
const started = async t => { for (let i = 0; i < 100 && !fs.existsSync(path.join(t, 'started')); i++) await sleep(100); await sleep(50); return fs.existsSync(path.join(t, 'started')) ? read(path.join(t, 'started')).trim() : ''; };
const state = t => ['Arcus.exe', 'a.dll', 'v8_context_snapshot.bin', 'z.pak', 'resources/app.asar', 'locales/zh.pak'].map(f => read(path.join(t, f)).includes('new') ? 'new' : 'old');
const dead = spawnSync('true').pid;
let [s, t] = make('free'); let t0 = Date.now(); await run(s, t, dead); await started(t);
ok('free folder: replaced and opened', state(t).every(x => x === 'new') && fs.existsSync(path.join(t, 'added.dll')) && read(path.join(t, 'user.txt')) === 'mine' && read(path.join(t, 'started')).trim() === 'new' && !fs.readdirSync(t).some(f => f.startsWith('.arcus')), `${Date.now() - t0} ms ${state(t)} ${fs.readdirSync(t)}`);
[s, t] = make('waits'); const live = spawn('sleep', ['3']); t0 = Date.now(); await run(s, t, live.pid); await started(t);
ok('waits for Arcus to quit', Date.now() - t0 > 2500 && state(t).every(x => x === 'new'), `${Date.now() - t0} ms`);
[s, t] = make('brief'); execFileSync('chflags', ['uchg', path.join(t, 'z.pak')]); setTimeout(() => execFileSync('chflags', ['nouchg', path.join(t, 'z.pak')]), 4000); await run(s, t, dead); await started(t);
ok('locked for a moment: retried', state(t).every(x => x === 'new') && read(path.join(t, 'started')).trim() === 'new', state(t).join());
[s, t] = make('locked'); execFileSync('chflags', ['uchg', path.join(t, 'z.pak')]); t0 = Date.now(); await run(s, t, dead); await started(t); execFileSync('chflags', ['nouchg', path.join(t, 'z.pak')]);
ok('locked for good: old version intact and told', state(t).every(x => x === 'old') && !fs.existsSync(path.join(t, 'added.dll')) && read(path.join(t, 'started')).trim() === 'old --update-failed=busy' && !fs.readdirSync(t).some(f => f === '.arcus-new'), `${Date.now() - t0} ms ${state(t)} ${read(path.join(t, 'started')).trim()} ${fs.readdirSync(t)}`);
ok('the reason is in update.log', /swap \| EPERM/.test(read(path.join(base, 'log'))));

// The computer is switched off at any moment of the swap: there is always an Arcus.exe, and the next start leaves only new or only old files.
const DIE = n => `{ const f = require('fs'); let left = ${n}; for (const k of ['renameSync', 'linkSync', 'copyFileSync', 'writeFileSync', 'rmSync', 'mkdirSync']) { const real = f[k]; f[k] = (...a) => { if (!left--) process.kill(process.pid, 'SIGKILL'); return real(...a); }; } }\n`;
const script = (name, n) => { const f = path.join(base, name); fs.writeFileSync(f, DIE(n) + u.WINDOWS_HELPER); return f; };
const exec = (args, options) => new Promise(r => { let out = ''; const c = spawn(process.execPath, args, options); c.stdout.on('data', d => { out += d; }); c.stderr.on('data', d => { out += d; }); c.on('exit', (code, signal) => r({ code, signal, out })); });
// As main.js does at start, in a process that then quits.
const reopen = (t, dir, ...open) => exec(['-e', `require(${JSON.stringify(new URL('./update.js', import.meta.url).pathname)}).recover(${JSON.stringify(dir)}, ${JSON.stringify({ program: t, exe: 'Arcus.exe', version: '1.0.0', log: path.join(base, 'log'), open })}).then(r => console.log(r))`]);
const leftovers = t => fs.readdirSync(t).filter(f => f.startsWith('.arcus'));
const points = { old: 0, new: 0 }, wrong = []; let n = 0;
for (; ; n++) {
  const [s, t] = make('cut' + n), dir = path.join(base, 'temp' + n);
  const { signal } = await exec([script('die.js', n), String(dead), s, t, 'Arcus.exe', '', '1.0.0 9.9.9']);
  if (!signal) break;
  if (!fs.existsSync(path.join(t, 'Arcus.exe'))) wrong.push(n + ': no Arcus.exe');
  const mixed = new Set(state(t)).size > 1;
  if (n % 3 === 0) fs.rmSync(s, { recursive: true }); // the temp folder was emptied meanwhile
  if (n % 2) await exec([script('again.js', n % 7), String(dead), '', t, 'Arcus.exe', '']); // and it is switched off again while finishing
  fs.rmSync(path.join(t, 'started'), { force: true });
  const r = await reopen(t, dir, '--hidden');
  if (r.out.trim() === 'true') { const how = await started(t); if (how !== 'new --hidden') wrong.push(`${n}: opened as ${how}`); }
  else if (r.out.trim() !== 'false' || (mixed && !(n % 2))) wrong.push(`${n}: ${r.out}`);
  u.cleanup(dir, '1.0.0', t);
  const now = new Set(state(t)); if (now.size > 1 || leftovers(t).length || (now.has('new') && !fs.existsSync(path.join(t, 'added.dll')))) wrong.push(`${n}: ${state(t)} ${leftovers(t)}`);
  points[[...now][0]]++; fs.rmSync(path.dirname(t), { recursive: true });
}
// The same while it is putting everything back because another program holds a file.
const HOLD = `{ const f = require('fs'), real = f.renameSync; f.renameSync = (a, b) => { if (/app.z\\.pak$/.test(b)) throw Object.assign(new Error('EPERM'), { code: 'EPERM' }); return real(a, b); }; }\n`;
let undone = 0;
for (let i = n - 25; i < n + 25; i++) { // n: the steps of a whole swap
  const [s, t] = make('back' + i), f = path.join(base, 'back.js'); fs.writeFileSync(f, HOLD + DIE(i) + u.WINDOWS_HELPER); await exec([f, String(dead), s, t, 'Arcus.exe', '', '1.0.0 9.9.9']);
  if (!fs.existsSync(path.join(t, 'Arcus.exe'))) wrong.push('back ' + i + ': no Arcus.exe');
  if (new Set(state(t)).size > 1) undone++;
  if ((await reopen(t, base + '/tb')).out.trim() === 'true') await started(t); u.cleanup(base + '/tb', '1.0.0', t);
  if (new Set(state(t)).size > 1 || leftovers(t).length) wrong.push(`back ${i}: ${state(t)} ${leftovers(t)}`);
}
ok('switched off at any step: always an Arcus.exe, finished at the next start', !wrong.length && points.new > 5 && points.old > 5 && undone > 5, JSON.stringify({ steps: n, points, undone, wrong }));
{ // While the helper works, a second start steps aside; nothing it needs is cleaned; the journal of a dead one is ignored.
  const [s, t] = make('busy'), journal = path.join(t, '.arcus-swap'), helperNow = spawn('sleep', ['20']); fs.mkdirSync(path.join(t, '.arcus-new')); fs.writeFileSync(path.join(t, '.arcus-new', 'a.dll'), 'new');
  fs.writeFileSync(journal, JSON.stringify({ pid: helperNow.pid, time: Date.now(), source: s }));
  const wait = (await reopen(t, base + '/x')).out.trim(); fs.mkdirSync(base + '/x', { recursive: true }); u.cleanup(base + '/x', '9.0.0', t); const kept = leftovers(t).length === 2 && fs.existsSync(base + '/x'); helperNow.kill();
  fs.writeFileSync(journal, JSON.stringify({ pid: process.pid, time: Date.now() - 3600000, source: s })); const after = (await reopen(t, base + '/x')).out.trim(); u.cleanup(base + '/x', '9.0.0', t);
  ok('helper at work: second start waits for it, cleanup touches nothing', wait === 'true' && kept && after === 'false' && !leftovers(t).length && state(t).every(x => x === 'old'), JSON.stringify({ wait, kept, after }));
}
const CUT = n => `{ const f = require('fs'), real = f.renameSync; let k = 0; f.renameSync = (a, b) => { real(a, b); if (!/\\.arcus-[a-z]+(\\.tmp)?$/.test(b) && ++k === ${n}) process.kill(process.pid, 'SIGKILL'); }; }\n`;
const half = async (name, n) => { const [s, t] = make(name), f = path.join(base, 'cut.js'); fs.writeFileSync(f, CUT(n) + u.WINDOWS_HELPER); await exec([f, String(dead), s, t, 'Arcus.exe', '', '1.0.0 9.9.9']); return [s, t, state(t)]; };
{ // z.pak is in use all the time and the new a.dll is held for 13 s once it is in place: going back fails for a while, and nothing is lost.
  const [s, t] = make('held'), f = path.join(base, 'held.js');
  fs.writeFileSync(f, `{ const f = require('fs'), real = f.renameSync; let since = 0; const no = () => { throw Object.assign(new Error('EPERM'), { code: 'EPERM' }); }; f.renameSync = (a, b) => { if (/app.z\\.pak$/.test(b)) no(); if (/app.a\\.dll$/.test(b)) { if (since && Date.now() - since < 13000) no(); real(a, b); since ||= Date.now(); return; } return real(a, b); }; }\n` + u.WINDOWS_HELPER);
  await exec([f, String(dead), s, t, 'Arcus.exe', path.join(base, 'log'), '1.0.0 9.9.9']); const how = await started(t);
  ok('going back is blocked for 13 s: old version whole', how === 'old --update-failed=busy' && state(t).every(x => x === 'old') && !leftovers(t).length, `${how} ${state(t)} ${leftovers(t)}`);
}
{ // Cut short, then another version is copied over it by hand: that one stays.
  const [, t, was] = await half('byhand', 2); for (const f of ['Arcus.exe', 'a.dll', 'v8_context_snapshot.bin', 'z.pak', 'resources/app.asar', 'locales/zh.pak']) fs.writeFileSync(path.join(t, f), 'by hand');
  const r = await exec(['-e', `require(${JSON.stringify(new URL('./update.js', import.meta.url).pathname)}).recover(${JSON.stringify(base + '/th')}, ${JSON.stringify({ program: t, exe: 'Arcus.exe', version: '2.0.0' })}).then(r => console.log(r))`]); u.cleanup(base + '/th', '2.0.0', t);
  ok('version copied by hand over a half update: kept', new Set(was).size > 1 && r.out.trim() === 'false' && read(path.join(t, 'a.dll')) === 'by hand' && read(path.join(t, 'z.pak')) === 'by hand' && !leftovers(t).length, `${was} ${r.out.trim()} ${leftovers(t)}`);
}
{ // The program and its snapshot are the last two; the helper's copy in the temp folder has no files of the user.
  const steps = []; for (let i = 1; i < 7; i++) { const [, t, was] = await half('order' + i, i); steps.push(was); if (i === 6) {
    fs.rmSync(path.join(t, 'started'), { force: true }); const r = await reopen(t, base + '/to'), how = await started(t);
    ok('finishing copies only program files to temp', r.out.trim() === 'true' && how === 'new' && fs.existsSync(base + '/to/Arcus-helper/Arcus.exe') && !fs.existsSync(base + '/to/Arcus-helper/user.txt') && read(path.join(t, 'user.txt')) === 'mine', `${r.out.trim()} ${how}`); } }
  ok('Arcus.exe last, its snapshot just before', steps.slice(0, 5).every(w => w[0] === 'old' && w[2] === 'old') && steps[5][0] === 'old' && steps[5].slice(1).every(x => x === 'new'), JSON.stringify(steps));
}
{ // The disk fills up while the new files are copied: the old version is intact and the reason is that one.
  const [s, t] = make('full'); const f = path.join(base, 'full.js'); fs.writeFileSync(f, `require('fs').copyFileSync = () => { throw Object.assign(new Error('ENOSPC: no space'), { code: 'ENOSPC' }); };\n` + u.WINDOWS_HELPER);
  await exec([f, String(dead), s, t, 'Arcus.exe', '', '1.0.0 9.9.9']); const how = await started(t);
  ok('full disk: old version intact, says so', how === 'old --update-failed=space' && state(t).every(x => x === 'old') && !leftovers(t).length, how);
}
{ // %TEMP% under another name for the same folder (8.3 names on Windows; a link here): the running copy is not deleted.
  const real = path.join(base, 'Temporary folder', 'Arcus-update'), short = path.join(base, 'TEMPOR~1'), program = path.join(real, 'copy'); fs.mkdirSync(program, { recursive: true }); fs.symlinkSync(path.dirname(real), short);
  u.cleanup(path.join(short, 'Arcus-update'), '1.0.0', program); ok('cleanup knows the running copy by another path', fs.existsSync(program));
}

// install(): unpacks, waits for transfers, starts the helper; every way it can fail leaves this copy as it was.
const bin = path.join(base, 'bin'), mk = path.join(base, 'mk'); fs.mkdirSync(bin); process.env.PATH = bin + ':' + process.env.PATH;
fs.writeFileSync(path.join(bin, 'powershell.exe'), `#!/bin/sh\nfor a in "$@"; do l="$a"; done\nz=$(echo "$l" | sed "s/.*LiteralPath '\\([^']*\\)'.*/\\1/"); d=$(echo "$l" | sed "s/.*DestinationPath '\\([^']*\\)'.*/\\1/")\nexec unzip -qo "$z" -d "$d"\n`, { mode: 0o755 });
async function install(name, { mode = 0o755, exe = 'Arcus.exe', readonly = false, broken = false, options } = {}) {
  const dir = path.join(base, name), program = path.join(dir, 'program'), src = path.join(mk, name, 'Arcus-win32-x64'), marker = path.join(dir, 'helper-started');
  fs.mkdirSync(program, { recursive: true }); fs.mkdirSync(src, { recursive: true });
  fs.writeFileSync(path.join(src, 'Arcus.exe'), `#!/bin/sh\necho "$@" > "${marker}"\n`); fs.chmodSync(path.join(src, 'Arcus.exe'), mode);
  const zip = path.join(dir, 'Arcus-Windows-x64.zip'); if (broken) fs.writeFileSync(zip, 'no zip'); else execFileSync('zip', ['-qr', zip, '.'], { cwd: path.join(mk, name) });
  if (readonly) fs.chmodSync(program, 0o555);
  process.execPath = path.join(program, exe);
  const r = await u.install(zip, '9.9.9', options).then(r => ({ ...r }), e => ({ error: e.code })); // The helper is another program: on a busy computer it takes longer to start.
  for (let i = 0; i < 100 && r.restart && !fs.existsSync(marker); i++) await sleep(100);
  await sleep(400);
  return { ...r, started: fs.existsSync(marker) && read(marker).trim() };
}
const node = process.execPath;
let r = await install('normal'); ok('install: helper started', r.restart && /arcus-update\.js \d+ .*Arcus-win32-x64 .*program Arcus\.exe/.test(r.started), JSON.stringify(r.started));
r = await install('renamed', { exe: 'Arcus nuevo.exe' }); ok('install: Arcus.exe renamed by the user keeps its name', r.restart && r.started.includes('Arcus nuevo.exe'));
r = await install('blocked', { mode: 0o644 }); ok('install: helper refused by the system: error, no restart', r.error === 'update_blocked' && !r.started, r.error);
r = await install('broken', { broken: true }); ok('install: package that cannot be unpacked', r.error === 'update_blocked', r.error);
r = await install('readonly', { readonly: true }); ok('install: read-only program folder: finished by hand', r.manual === 'windows' && r.folder.endsWith('Arcus-win32-x64') && !r.started, r.manual);
const stop = new AbortController();
r = await install('canceled', { options: { signal: stop.signal, ready: async () => stop.abort() } }); ok('install: cancelled while waiting for a transfer', r.error === 'canceled' && !r.started, r.error);
process.execPath = node;
{ // Cancel is obeyed also while the package's server has not answered at all.
  const c = new AbortController(), sums = 'a'.repeat(64) + '  ' + u.assetName('win32') + '\n'; setTimeout(() => c.abort(), 300); const t0 = Date.now();
  const fetcher = async (url, { signal }) => url === 'sums' ? new Response(sums) : new Promise((_, no) => { signal?.addEventListener('abort', () => no(signal.reason)); });
  const ended = await Promise.race([u.download(fetcher, { name: u.assetName('win32'), url: 'pkg', sums: 'sums' }, path.join(base, 'dl'), () => {}, c.signal).then(() => 'done', () => 'stopped'), sleep(3000).then(() => 'ignored')]);
  ok('download: cancelled before the first byte', ended === 'stopped', `${ended} ${Date.now() - t0} ms`);
}
fs.chmodSync(path.join(base, 'readonly', 'program'), 0o755);
fs.rmSync(base, { recursive: true, force: true });
