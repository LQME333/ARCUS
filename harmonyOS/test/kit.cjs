// Runs the real .ets sources in Node: transpiled with DevEco's TypeScript, with small stand-ins for the HarmonyOS kits
// over real TCP, TLS and files. scripts/test-harmony.mjs starts every suite with ARCUS_TEST_TMP and ARCUS_TYPESCRIPT.
const fs = require('fs'), path = require('path'), net = require('net'), Module = require('module'), crypto = require('crypto');
if (!process.env.ARCUS_TEST_TMP) {
  console.error('Start the tests with: node scripts/test-harmony.mjs');
  process.exit(2);
}
const ts = require(process.env.ARCUS_TYPESCRIPT);
const REPO = path.resolve(__dirname, '../..');
const ETS = path.join(REPO, 'harmonyOS/entry/src/main/ets');
const TMP = process.env.ARCUS_TEST_TMP;
globalThis.canIUse = () => false;
// ---------- results ----------
let passed = 0;
const failed = [];
const check = (condition, name) => {
  if (condition) {
    passed++;
  }
  else {
    failed.push(name);
  }
};
const finish = () => process.send({ passed, failed }, () => process.exit(failed.length ? 1 : 0));
const report = () => finish();
const crash = error => { failed.push('stopped: ' + (error?.stack ?? error)); finish(); };
process.on('unhandledRejection', crash);
// ---------- helpers ----------
const sleep = ms => new Promise(r => setTimeout(r, ms));
const until = async (f, ms = 5000) => {
  const t = Date.now();
  while (!f()) {
    if (Date.now() - t > ms) return false;
    await sleep(10);
  }
  return true;
};
const sha = p => crypto.createHash('sha256').update(fs.readFileSync(p)).digest('hex');
const script = code => ts.transpileModule(code, { compilerOptions: { target: ts.ScriptTarget.ES2020 } }).outputText;
const source = rel => fs.readFileSync(path.join(ETS, rel), 'utf8');
/** Free ports by name, so nothing touches an Arcus or LocalSend running on this computer. */
const port = {};
const openPorts = async (...names) => {
  const servers = [];
  for (const name of names) {
    const v = net.createServer();
    await new Promise(r => v.listen(0, '127.0.0.1', r));
    port[name] = v.address().port;
    servers.push(v);
  }
  await Promise.all(servers.map(v => new Promise(r => v.close(r))));
};
// ---------- loading .ets ----------
const stubs = {}, loaded = { 'common/Edition': { LAN_ONLY: false } };
const anyStub = () => new Proxy(function () { }, { get: (t, k) => k === Symbol.toPrimitive ? () => '' : k === 'then' ? undefined : anyStub(), apply: () => anyStub(), construct: () => anyStub() });
/** A module of the app. With patch it is loaded afresh from the changed source and not kept. */
function load(rel, patch) {
  const key = path.normalize(rel).replace(/\.ets$/, '');
  if (!patch && loaded[key]) return loaded[key];
  const text = source(key + '.ets').replace(/import lazy /g, 'import ').replace(/^@Concurrent$/gm, '');
  const out = ts.transpileModule(patch ? patch(text) : text, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020, useDefineForClassFields: false } }).outputText;
  const m = new Module(key);
  if (!patch) loaded[key] = m.exports;
  new Function('exports', 'require', 'module', out)(m.exports, id => {
    if (stubs[id]) return stubs[id];
    if (id.startsWith('.')) return load(path.join(path.dirname(key), id));
    return anyStub();
  }, m);
  return m.exports;
}
// ---------- HarmonyOS kits ----------
/** What the stand-ins saw or should do: made (keys created), noKeys (key creation fails), full (disk full),
 * server (options of the last server). */
const state = { made: 0, noKeys: false };
const addr = a => ({ address: (a || '').replace('::ffff:', '') });
const wrap = s => {
  const h = {};
  s.on('data', d => h.message && h.message({ message: new Uint8Array(d).buffer }));
  s.on('close', () => h.close && h.close());
  s.on('error', e => h.error && h.error(e));
  return {
    on: (e, f) => h[e] = f, off: e => delete h[e], send: o => new Promise((r, j) => s.write(Buffer.from(o.data), e => e ? j(e) : r())),
    close: async () => { s.end(); setTimeout(() => s.destroy(), 200).unref(); }, getRemoteAddress: async () => addr(s.remoteAddress)
  };
};
stubs['@kit.NetworkKit'] = { http: {}, connection: {}, socket: {
    constructTCPSocketInstance() {
      const s = new net.Socket(), w = wrap(s);
      return Object.assign(w, { bind: async () => { }, setExtraOptions: async () => { },
        connect: o => new Promise((r, j) => { s.once('error', j); s.connect(o.address.port, o.address.address, r); }) });
    },
    Protocol: { TLSv12: 'TLSv1.2', TLSv13: 'TLSv1.3' },
    constructTLSSocketInstance() {
      const h = {};
      let s, bound = false;
      // As on a real device: listeners set before bind() are ignored without an error.
      return { on: (e, f) => { if (bound) { h[e] = f; } }, off: e => delete h[e], bind: async () => { bound = true; },
        connect: o => new Promise((r, j) => {
          s = require('tls').connect({ cert: o.secureOptions.cert, key: o.secureOptions.key, host: o.address.address, port: o.address.port, rejectUnauthorized: !o.skipRemoteValidation }, r);
          s.on('data', d => h.message && h.message({ message: new Uint8Array(d).buffer }));
          s.on('close', () => h.close && h.close());
          s.on('error', e => { h.error && h.error(e); j(e); });
        }),
        getRemoteCertificate: async () => ({ data: new Uint8Array(s.getPeerCertificate(true).raw), encodingFormat: 0 }),
        send: d => new Promise((r, j) => s.write(Buffer.from(d), e => e ? j(e) : r())), close: async () => { s && s.destroy(); } };
    },
    constructTCPSocketServerInstance() {
      const h = {}, v = net.createServer(s => h.connect && h.connect(wrap(s)));
      return { on: (e, f) => h[e] = f, off: e => delete h[e],
        listen: a => new Promise((r, j) => { v.once('error', j); v.listen(a.port, '127.0.0.1', r); }), getLocalAddress: async () => ({ port: v.address().port }),
        getState: async () => ({ isBound: true, isClose: false }), setExtraOptions: async o => { state.server = o; }, close: async () => v.close() };
    }
  } };
stubs['@kit.CryptoArchitectureKit'] = { cryptoFramework: {
    createAsyKeyGenerator: () => ({ generateKeyPair: async () => {
        if (state.noKeys) throw Error('17630001');
        state.made++;
        const k = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' });
        return { pubKey: { k: k.publicKey, getEncodedDer: () => ({ data: new Uint8Array(k.publicKey.export({ type: 'spki', format: 'der' })) }) }, priKey: { k: k.privateKey, getEncodedDer: () => ({ data: new Uint8Array(k.privateKey.export({ type: 'pkcs8', format: 'der' })) }) } };
      } }),
    createSign: () => { let k; return { init: async (p) => { k = p.k; }, sign: async (b) => ({ data: new Uint8Array(crypto.sign('sha256', b.data, k)) }) }; }, createRandom: () => ({ generateRandomSync: n => ({ data: new Uint8Array(crypto.randomBytes(n)) }) }), createMd: () => { const h = crypto.createHash('sha256'); return { updateSync: b => h.update(b.data), digestSync: () => ({ data: new Uint8Array(h.digest()) }) }; }
  } };
stubs['@kit.ArkTS'] = { util: { TextEncoder: class {
      encodeInto(s) { return new Uint8Array(new TextEncoder().encode(s)); }
    }, TextDecoder: { create: (e, o) => { const d = new TextDecoder(e, o); return { decodeToString: b => d.decode(b) }; } },
    generateRandomUUID: () => crypto.randomUUID(), generateRandomBinaryUUID: () => new Uint8Array(crypto.randomBytes(16)), Base64Helper: class {
      encodeToStringSync(b) { return Buffer.from(b).toString('base64'); }
      decodeSync(s) { return new Uint8Array(Buffer.from(s, 'base64')); }
    } },
  taskpool: { execute: async (f, ...a) => {
      // Like the real one: buffers are given away, whoever sent them cannot use them any more.
      const given = structuredClone(a, { transfer: a.flat().filter(x => x instanceof ArrayBuffer) });
      await sleep(0);
      return f(...given);
    } } };
const P = p => String(p).replace(/^file:\/\//, '');
const op = m => (m & 1 ? 'w' : '') || 'r';
const OpenMode = { READ_ONLY: 0, WRITE_ONLY: 1, CREATE: 64, TRUNC: 512, NOFOLLOW: 0x10000 };
const io = { OpenMode, openSync: (p, m = 0) => ({ fd: fs.openSync(P(p), op(m)) }), open: async (p, m = 0) => ({ fd: fs.openSync(P(p), op(m)) }), closeSync: f => fs.closeSync(f.fd ?? f), close: async (f) => fs.closeSync(f.fd ?? f),
  readSync: (fd, b, o = {}) => fs.readSync(fd, new Uint8Array(b), 0, o.length ?? b.byteLength, o.offset ?? null), writeSync: (fd, b, o = {}) => {
    if (io.full) throw Error('ENOSPC');
    return fs.writeSync(fd, new Uint8Array(b), 0, o.length ?? b.byteLength, o.offset ?? null);
  },
  write: async (fd, b) => fs.writeSync(fd, new Uint8Array(b)), statSync: p => wrapStat(typeof p === 'number' ? fs.fstatSync(p) : fs.statSync(P(p))), stat: async (p) => io.statSync(p),
  accessSync: p => fs.existsSync(P(p)), access: async (p) => fs.existsSync(P(p)), mkdirSync: (p, r) => fs.mkdirSync(P(p), { recursive: !!r }), mkdir: async (p, r) => fs.mkdirSync(P(p), { recursive: !!r }),
  unlinkSync: p => fs.unlinkSync(P(p)), unlink: async (p) => fs.unlinkSync(P(p)), renameSync: (a, b) => fs.renameSync(P(a), P(b)), rename: async (a, b) => fs.renameSync(P(a), P(b)),
  listFileSync: p => fs.readdirSync(P(p)), listFile: async (p) => fs.readdirSync(P(p)), rmdir: async (p) => fs.rmSync(P(p), { recursive: true }), readText: async (p) => fs.readFileSync(P(p), 'utf8'),
  copyFile: async (a, b) => { const d = typeof a === 'number' ? fs.readFileSync(a) : fs.readFileSync(P(a)); typeof b === 'number' ? fs.writeSync(b, d) : fs.writeFileSync(P(b), d); } };
const wrapStat = s => ({ size: s.size, isFile: () => s.isFile(), isDirectory: () => s.isDirectory(), mtime: s.mtimeMs });
stubs['@kit.CoreFileKit'] = { fileIo: io, fileUri: { FileUri: class {
      constructor(u) { this.path = P(u); this.name = path.basename(P(u)); }
    }, getUriFromPath: p => 'file://' + p }, fileShare: {}, picker: {} };
// ---------- a device ----------
const info = (n, p) => ({ alias: n, version: '2.0', deviceType: 'mobile', fingerprint: n, port: p, protocol: 'http', download: false, arcusChat: true });
/** FileTransfer and its server on one port. accept: true or false answers offers, null leaves them open. */
const node = async (name, p, extra = {}) => {
  const { FileTransfer } = load('network/FileTransfer'), { HttpServer } = load('network/Http');
  const n = { name, received: [], chats: [], log: [], running: [], accept: true };
  n.files = new FileTransfer(path.join(TMP, name), { identity: () => info(name, p), discovered: () => { }, autoSaveDirectory: () => '', batchName: c => c + ' files', foreground: () => true,
    approval: o => {
      n.offer = o;
      if (o && n.accept !== null) setTimeout(() => n.files.decide(o.id, n.accept), 5);
    }, progress: t => n.log.push({ ...t }), received: f => n.received.push(f),
    chatAttachment: async (_, f) => { n.chats.push(f.fileName); }, running: async (r) => { n.running.push([r, Date.now()]); }, ...extra });
  n.http = new HttpServer((r, s) => n.files.handle(r, s));
  await n.http.start(p);
  n.peer = { info: info(name, p), host: '127.0.0.1', online: true, lastSeen: 0 };
  return n;
};
const file = (n, size) => {
  fs.mkdirSync(TMP + '/src', { recursive: true });
  const p = TMP + '/src/' + n;
  fs.writeFileSync(p, crypto.randomBytes(size));
  return 'file://' + p;
};
const sampleFiles = () => [file('空 文件.txt', 0), file("O'dd #%& 名.bin", 10 * 1024 * 1024 + 7), file('small.txt', 5)];
module.exports = { ts, REPO, TMP, check, report, crash, sleep, until, sha, script, source, port, openPorts, stubs, loaded, load, P, io, state, info, node, file, sampleFiles };
