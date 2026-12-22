'use strict';
// Arcus local network transfer for the desktop (Windows/Linux/macOS) client.
// Speaks the same LocalSend v2 compatible protocol as the Mac, Android and HarmonyOS apps:
// UDP multicast discovery on 224.0.0.167:53317 and HTTP under /api/localsend/v2/.
const dgram = require('node:dgram');
const http = require('node:http');
const tls = require('node:tls');
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const os = require('node:os');
const { EventEmitter } = require('node:events');
const { identity } = require('./identity');
const { mime, safeName, wireName, CONTROL } = require('./chats');

const PORT = 53317;
const GROUP = '224.0.0.167';
const ROOT = '/api/localsend/v2/';
const MAX_FILES = 30;
const ONLINE_MS = 15000;
const SECURE_MS = 60000; // how long a device that used https may not come back without it
const IDLE_MS = 30000; // an accepted offer with no upload for this long is dropped (the sender left), as on the Mac
const CHUNK = 4 * 1024 * 1024; // chunked uploads (arcusChunked): same size as Android/HarmonyOS, the Mac's maximum
const PART = /^\.arcus-[0-9a-f-]{36}-[0-9a-f]{8}\.part$/; // a file being received, in the save folder
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// Every IPv4 address of a real network card. PCs often have virtual adapters (VPN, Hyper-V, VMware),
// and the system default for multicast can be one of those instead of the Wi-Fi or Ethernet card.
const ipv4Addresses = () => Object.values(os.networkInterfaces()).flat()
  .filter(a => a && a.family === 'IPv4' && !a.internal).map(a => a.address);

const validName = name => typeof name === 'string' && name.length > 0 && Buffer.byteLength(name) <= 255 &&
  name !== '.' && name !== '..' && !/[\\/]/.test(name) && name.search(CONTROL) < 0;
// LocalSend 2.x: official apps say 2.1 and use https by default; Arcus says 2.0 and http.
const validDevice = d => d && typeof d.version === 'string' && /^2(\.\d+)*$/.test(d.version) && ['http', 'https'].includes(d.protocol ?? 'http') && typeof d.alias === 'string' &&
  d.alias.length > 0 && Buffer.byteLength(d.alias) <= 256 && typeof d.fingerprint === 'string' &&
  d.fingerprint.length > 0 && d.fingerprint.length <= 128 && Number.isInteger(d.port ?? PORT) && (d.port ?? PORT) > 0 && (d.port ?? PORT) < 65536;

/**
 * Opens the encrypted connection to an official LocalSend app. Its certificate is self-signed and has no name to check;
 * its SHA-256 is the fingerprint the device announced, so that is what is verified, before anything is sent. LocalSend
 * asks for a certificate from this side too.
 */
function secure(peer, timeout, own) {
  return new Promise((resolve, reject) => {
    const fail = (message, code = 'secure_failed') => { socket.destroy(); reject(Object.assign(new Error(message), { code })); };
    const socket = tls.connect({ host: peer.host, port: peer.info.port || PORT, rejectUnauthorized: false, key: own.key, cert: own.cert });
    const failed = e => fail(e.message, e.syscall === 'connect' ? 'unreachable' : undefined), late = () => fail('timeout', 'unreachable');
    socket.setTimeout(timeout, late);
    socket.once('error', failed);
    socket.once('close', () => fail('closed'));
    socket.once('secureConnect', () => {
      const der = socket.getPeerCertificate()?.raw;
      if (!der || crypto.createHash('sha256').update(der).digest('hex') !== peer.info.fingerprint.toLowerCase()) return fail('certificate does not match the fingerprint');
      socket.setTimeout(0); socket.off('timeout', late);
      resolve(socket);
    });
  });
}

function reply(res, status, body) {
  const data = body === undefined ? '' : JSON.stringify(body);
  res.writeHead(status, { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(data), Connection: 'close' });
  res.end(data);
}
function readBody(req, limit) {
  return new Promise((resolve, reject) => {
    const chunks = []; let size = 0;
    req.on('data', c => { size += c.length; if (size > limit) { reject(new Error('large')); req.destroy(); } else chunks.push(c); });
    req.on('end', () => resolve(Buffer.concat(chunks)));
    req.on('error', reject);
  });
}
/** Moves a finished file into place; across drives (D: downloads, C: app data) rename fails with EXDEV. */
function move(from, to) {
  try { fs.renameSync(from, to); }
  catch (e) {
    if (e.code !== 'EXDEV') throw e;
    fs.copyFileSync(from, to, fs.constants.COPYFILE_EXCL);
    fs.unlinkSync(from);
  }
}
function available(dir, name) {
  name = safeName(name);
  const ext = path.extname(name), stem = name.slice(0, name.length - ext.length);
  let candidate = path.join(dir, name);
  for (let n = 1; fs.existsSync(candidate); n++) candidate = path.join(dir, `${stem} (${n})${ext}`);
  return candidate;
}

class Lan extends EventEmitter {
  constructor(options) {
    super();
    this.alias = options.alias;
    this.fingerprint = options.fingerprint;
    this.port = options.port || PORT;
    this.saveDir = options.saveDir;
    this.approve = options.approve || (async () => true);
    // Where a file sent from a conversation is kept: (peerId, messageId, fileName) => absolute path.
    this.attachment = options.attachment || null;
    this.identityFile = options.identityFile || null; // where this computer's certificate for LocalSend is kept
    this.peers = new Map();
    this.encrypted = new Map(); // fingerprint (lower case) of a device seen with https -> last time
    this.offer = null;
    this.sending = false;
    this.receipts = []; // finished offers, for upload-status after the last reply was lost
  }

  identity(announce) {
    return { alias: this.alias, version: '2.0', deviceModel: process.platform === 'win32' ? 'Windows' : process.platform,
      deviceType: 'desktop', arcusFormFactor: 'desktop', arcusChat: true, fingerprint: this.fingerprint, port: this.port,
      protocol: 'http', download: false, ...(announce === undefined ? {} : { announce }) };
  }

  /**
   * Who this computer says it is when it offers files: over https LocalSend refuses them (403) unless it is the id of
   * the certificate presented. Registering keeps the usual id, or LocalSend would list this computer twice.
   */
  async senderIdentity(peer) {
    return peer.info.protocol === 'https' ? { ...this.identity(), fingerprint: (await this.certificate()).fingerprint } : this.identity();
  }

  isSelf(fingerprint) { return fingerprint === this.fingerprint || fingerprint.toUpperCase() === this.ownId; }

  async start() {
    if (this.identityFile && fs.existsSync(this.identityFile)) this.certificate().catch(() => {}); // to recognise itself by it
    // Another app (often LocalSend) may already use 53317. Peers connect to the port we announce,
    // so fall back to the next free port instead of failing silently. Each attempt uses a fresh
    // server: Node re-emits the earlier EADDRINUSE when the same server listens again.
    const listen = port => new Promise((resolve, reject) => {
      // No limit on a whole request: LocalSend uploads each file in one request, which can take far longer than
      // Node's default 5 minutes. A connection that stays silent is closed instead (the approval waits up to 60 s).
      const server = http.createServer({ requestTimeout: 0 }, (req, res) => this.handle(req, res).catch(() => { if (!res.headersSent) reply(res, 400); else res.destroy(); }));
      server.setTimeout(90000);
      server.once('error', e => { server.close(); reject(e); });
      server.listen(port, '0.0.0.0', () => resolve(server));
    });
    const wanted = this.port;
    for (let port = wanted; ; port = port === wanted ? 53319 : port + 1) {
      try { this.server = await listen(port); this.port = port; break; }
      catch (e) { if (e.code !== 'EADDRINUSE' || (port !== wanted && port >= 53339)) throw e; }
    }
    if (this.port !== wanted) this.emit('issue', 'port:' + this.port);
    // Nothing is being received yet: partial files here were left by a crash or a power cut.
    try { for (const f of fs.readdirSync(this.saveDir)) if (PART.test(f)) try { fs.unlinkSync(path.join(this.saveDir, f)); } catch {} } catch {}
    this.udp = dgram.createSocket({ type: 'udp4', reuseAddr: true });
    this.udp.on('message', (msg, rinfo) => this.discovered(msg, rinfo));
    this.udp.on('error', e => this.emit('issue', e));
    try {
      await new Promise((resolve, reject) => { this.udp.once('error', reject); this.udp.bind(PORT, () => { this.udp.off('error', reject); resolve(); }); });
      this.udp.setMulticastTTL(1); this.udp.setMulticastLoopback(true);
      this.joined = new Set();
      this.joinGroups();
    } catch (e) { this.emit('issue', e); } // transfers still work with peers that find us
    this.senders = new Map();
    this.announce();
    this.timer = setInterval(() => { this.joinGroups(); this.announce(); this.prune(); }, 5000);
  }

  /** Joins the discovery group on every network card, including ones that appear later. */
  joinGroups() {
    if (!this.udp || !this.joined) return;
    const addresses = ipv4Addresses();
    // A card that went away (sleep, Wi-Fi off, cable) loses its membership: join again when it returns.
    for (const address of this.joined) if (address !== 'default' && !addresses.includes(address)) this.joined.delete(address);
    for (const [address, socket] of this.senders ?? []) if (!addresses.includes(address)) { try { socket.close(); } catch {} this.senders.delete(address); }
    for (const address of addresses) {
      if (this.joined.has(address)) continue;
      try { this.udp.addMembership(GROUP, address); this.joined.add(address); } catch {}
    }
    if (this.joined.size === 0) { try { this.udp.addMembership(GROUP); this.joined.add('default'); } catch {} }
  }

  /** A sending socket per network card, so announcements leave through each of them. */
  sender(address) {
    let socket = this.senders.get(address);
    if (socket) return socket;
    socket = dgram.createSocket({ type: 'udp4', reuseAddr: true });
    socket.on('error', () => { try { socket.close(); } catch {} this.senders.delete(address); });
    socket.bind(0, address, () => { try { socket.setMulticastInterface(address); socket.setMulticastTTL(1); } catch {} });
    this.senders.set(address, socket);
    return socket;
  }

  stop() {
    clearInterval(this.timer);
    if (this.offer) this.finish(false);
    for (const socket of this.senders?.values() ?? []) { try { socket.close(); } catch {} }
    try { this.udp?.close(); } catch {}
    this.server?.close();
  }

  announce(request = true) {
    if (!this.senders) return; // not started, or the port could not be opened
    const data = Buffer.from(JSON.stringify(this.identity(request)));
    const addresses = ipv4Addresses();
    if (addresses.length === 0) { this.udp?.send(data, PORT, GROUP, () => {}); return; }
    for (const address of addresses) this.sender(address).send(data, PORT, GROUP, () => {});
  }

  prune() {
    let changed = false;
    for (const [key, seen] of this.encrypted) if (Date.now() - seen > SECURE_MS) this.encrypted.delete(key);
    for (const [id, peer] of this.peers) if (Date.now() - peer.lastSeen > ONLINE_MS) { this.peers.delete(id); changed = true; }
    if (changed) this.emit('peers', this.list());
  }

  list() {
    return [...this.peers.values()].map(p => ({ id: p.info.fingerprint, alias: p.info.alias, host: p.host,
      type: p.info.arcusFormFactor || p.info.deviceType, chat: p.info.arcusChat === true }));
  }

  remember(info, host) {
    if (!validDevice(info) || this.isSelf(info.fingerprint)) return;
    // Never downgraded: without encryption anyone could claim the fingerprint of a device that uses it.
    const key = info.fingerprint.toLowerCase(), now = Date.now();
    if (info.protocol === 'https') this.encrypted.set(key, now);
    else if (now - (this.encrypted.get(key) ?? -Infinity) < SECURE_MS) return;
    const known = this.peers.has(info.fingerprint);
    this.peers.set(info.fingerprint, { info, host, lastSeen: Date.now() });
    if (!known) this.emit('peers', this.list());
  }

  discovered(msg, rinfo) {
    let info; try { info = JSON.parse(msg.toString('utf8')); } catch { return; }
    if (!validDevice(info) || this.isSelf(info.fingerprint)) return;
    this.remember(info, rinfo.address);
    if (info.announce) {
      // Answer over HTTP like LocalSend; fall back to a multicast reply.
      this.post({ info, host: rinfo.address }, 'register', this.identity(), 3000)
        // The reply has no port or protocol: they are the ones just used, and over https the certificate says who it is.
        .then(body => { try {
          const r = JSON.parse(body);
          this.remember({ ...r, port: r.port ?? info.port, protocol: r.protocol ?? info.protocol, ...(info.protocol === 'https' ? { fingerprint: info.fingerprint } : {}) }, rinfo.address);
        } catch {} })
        .catch(() => this.announce(false));
    }
  }

  async handle(req, res) {
    const url = new URL(req.url, 'http://local');
    if (req.method !== 'POST' || !url.pathname.startsWith(ROOT)) return reply(res, 404);
    const route = url.pathname.slice(ROOT.length);
    const host = req.socket.remoteAddress.replace(/^::ffff:/, '');
    if (route === 'upload') return this.upload(req, res, url, host);
    const body = await readBody(req, 1 << 20);
    if (route === 'register') {
      const info = JSON.parse(body.toString('utf8'));
      this.remember(info, host);
      return reply(res, 200, this.identity());
    }
    if (route === 'prepare-upload') return this.prepare(res, JSON.parse(body.toString('utf8')), host);
    if (route === 'arcus-chat') return reply(res, this.receiveChat(JSON.parse(body.toString('utf8')), host));
    if (route === 'upload-status') return reply(res, ...this.receipt(url, host));
    if (route === 'cancel') {
      if (this.offer && this.offer.host === host && this.offer.session === url.searchParams.get('sessionId')) this.finish(false);
      return reply(res, 200);
    }
    return reply(res, 404);
  }

  async prepare(res, data, host) {
    const files = data && data.files && typeof data.files === 'object' ? Object.values(data.files) : [];
    if (!validDevice(data?.info) || files.length === 0 || files.length > MAX_FILES ||
      !files.every(f => f && typeof f.id === 'string' && validName(f.fileName) && Number.isSafeInteger(f.size) && f.size >= 0)) return reply(res, 400);
    if (this.offer || this.sending) return reply(res, 409);
    this.remember(data.info, host);
    // Files sent from a conversation go straight into it, without a prompt, like on the other platforms.
    const conversation = data.arcusChat === true && data.info.arcusChat === true && !!this.attachment;
    const offer = { session: crypto.randomUUID(), host, from: data.info.alias, peer: data.info.fingerprint, conversation,
      files: new Map(), done: 0, total: files.length, chunked: data.arcusChunked === true };
    for (const f of files) offer.files.set(f.id, { ...f, token: crypto.randomBytes(16).toString('hex'), complete: false });
    this.offer = offer;
    let accepted = conversation;
    // A sender that cancels or leaves while the user decides closes the connection: take the question back.
    const gone = new Promise(resolve => res.once('close', () => {
      if (!res.writableEnded && this.offer === offer) { this.offer = null; this.emit('withdrawn'); }
      resolve(false);
    }));
    if (!conversation) try { accepted = await Promise.race([this.approve({ from: offer.from, files: files.map(f => ({ name: f.fileName, size: f.size })) }), gone,
      new Promise(resolve => setTimeout(() => resolve(false), 60000))]); } catch {}
    if (this.offer !== offer || !accepted) { if (this.offer === offer) this.offer = null; return reply(res, 403); }
    this.idle(offer);
    // Chunks let a sender confirm each 4 MiB step; receipts let it check a file that arrived though the reply was lost.
    reply(res, 200, { sessionId: offer.session, files: Object.fromEntries([...offer.files].map(([id, f]) => [id, f.token])),
      arcusReceipts: true, ...(offer.chunked ? { arcusChunkSize: CHUNK } : {}) });
    this.emit('progress', { direction: 'in', from: offer.from, done: 0, total: offer.total });
  }

  /** (Re)starts the idle deadline of an accepted offer; an upload in progress keeps it alive. */
  idle(offer) {
    clearTimeout(offer.idle);
    offer.idle = setTimeout(() => {
      if (this.offer !== offer) return;
      if ([...offer.files.values()].some(f => f.busy)) return this.idle(offer);
      this.finish(false);
    }, IDLE_MS);
    offer.idle.unref?.();
  }

  async upload(req, res, url, host) {
    const offer = this.offer;
    const file = offer?.files.get(url.searchParams.get('fileId') || '');
    if (!offer || offer.host !== host || offer.session !== url.searchParams.get('sessionId') || !file ||
      file.token !== url.searchParams.get('token') || file.complete) { req.resume(); return reply(res, 403); }
    if (file.busy) { req.resume(); return reply(res, 409); } // the same file twice at once; other files of the session come in parallel
    // LocalSend sends no length but chunks, which Node decodes; a body in any other coding would be saved still encoded.
    if ((req.headers['transfer-encoding'] ?? 'chunked').trim().toLowerCase() !== 'chunked') { req.resume(); return reply(res, 400); }
    // Whole file, or (chunked) the next chunk at exactly the offset received so far.
    const given = url.searchParams.get('arcusOffset');
    file.written ||= 0;
    const expected = offer.chunked ? Math.min(CHUNK, file.size - file.written) : file.size;
    const length = Number(req.headers['content-length']);
    if ((offer.chunked ? given !== String(file.written) : given !== null) || (Number.isFinite(length) && length !== expected) ||
      (!offer.chunked && file.partial)) { req.resume(); return reply(res, 400); }
    file.busy = true;
    file.partial ||= path.join(this.saveDir, `.arcus-${offer.session}-${crypto.randomBytes(4).toString('hex')}.part`);
    const partial = file.partial;
    let written = 0, out;
    try {
      fs.mkdirSync(this.saveDir, { recursive: true });
      await new Promise((resolve, reject) => {
        out = fs.createWriteStream(partial, file.written ? { flags: 'r+', start: file.written } : { flags: 'w' }); // r+: never a new file without its beginning
        req.on('data', chunk => { written += chunk.length; if (written > expected) { req.destroy(); reject(new Error('size')); } });
        req.on('error', reject); out.on('error', reject);
        // A sender that disappears mid-file closes the request without an error on some systems.
        req.on('close', () => { if (!req.complete) reject(new Error('aborted')); });
        out.on('finish', resolve);
        req.pipe(out);
      });
      if (written !== expected || this.offer !== offer) throw new Error('incomplete');
      file.written += written;
      this.emit('progress', { direction: 'in', from: offer.from, done: offer.done, total: offer.total });
      if (file.written < file.size) return reply(res, 200); // more chunks to come
      const message = crypto.randomUUID();
      const target = offer.conversation ? this.attachment(offer.peer, message, file.fileName) : available(this.saveDir, file.fileName);
      move(partial, target);
      file.partial = null;
      file.complete = true; offer.done++;
      if (offer.conversation) this.emit('chat-file', { peer: offer.peer, alias: offer.from, id: message, path: target, name: file.fileName, size: file.size });
      else this.emit('received', { from: offer.from, path: target, name: path.basename(target), size: file.size });
      this.emit('progress', { direction: 'in', from: offer.from, done: offer.done, total: offer.total });
      reply(res, 200);
      if (offer.done === offer.total) this.finish(true);
    } catch (e) {
      if (e.path || /^(ENOSPC|EDQUOT|EFBIG|EROFS|EIO)$/.test(e.code)) offer.problem = 'disk'; // the save folder or the disk, not the network
      req.unpipe(); req.resume(); // read the rest, or the sender never gets to the reply
      // Close the file first: Windows refuses to truncate or delete a file that is still open.
      if (out && !out.closed) await new Promise(resolve => { out.once('close', resolve); out.destroy(); });
      // A failed chunk is dropped; the bytes confirmed before it stay, so the sender can check and go on.
      // Once the transfer is over nothing stays (Windows could not delete the open file when it was cancelled).
      try { if (file.written && this.offer === offer) fs.truncateSync(partial, file.written); else { fs.unlinkSync(partial); file.partial = null; } }
      catch (e) { if (e.code === 'ENOENT' || e.code === 'ENOTDIR') { file.partial = null; file.written = 0; } } // never created, or gone: from the start again
      // A small file is still on its way: answering first would close the connection and hide the answer.
      if (!req.complete && !req.destroyed) await new Promise(resolve => { req.once('end', resolve); req.once('close', resolve); setTimeout(resolve, 500); });
      if (!res.headersSent) reply(res, 400);
    } finally { file.busy = false; if (this.offer === offer) this.idle(offer); }
  }

  /** upload-status: how much of a file arrived, also shortly after the transfer ended (the reply may have been lost). */
  receipt(url, host) {
    const session = url.searchParams.get('sessionId');
    const offer = [this.offer, ...this.receipts].find(o => o && o.session === session);
    const file = offer?.files.get(url.searchParams.get('fileId') || '');
    if (!offer || offer.host !== host || !file || file.token !== url.searchParams.get('token')) return [404];
    return [200, { offset: file.complete ? file.size : file.written || 0, complete: !!file.complete }];
  }

  finish(completed) {
    const offer = this.offer;
    this.offer = null;
    if (offer) {
      clearTimeout(offer.idle);
      for (const f of offer.files.values()) if (f.partial && !f.complete) { try { fs.unlinkSync(f.partial); } catch {} f.partial = null; }
      this.receipts = [offer, ...this.receipts].slice(0, 4);
    }
    if (offer) this.emit('progress', { direction: 'in', from: offer.from, done: offer.done, total: offer.total, finished: true, completed, problem: offer.problem });
  }

  /** This computer's certificate, read or created on first use; a failure is not remembered. */
  certificate() {
    return this.own ||= identity(this.identityFile).then(own => { this.ownId = own.fingerprint; return own; }, e => { this.own = null; throw Object.assign(new Error('certificate: ' + e.message), { code: 'secure_failed' }); });
  }

  async request(peer, route, { body, query, timeout = 10000, open, length, data } = {}) {
    const socket = peer.info.protocol === 'https' ? await secure(peer, Math.min(timeout, 10000), await this.certificate()) : null;
    const qs = query ? '?' + new URLSearchParams(query) : '';
    return new Promise((resolve, reject) => {
      const req = http.request({ host: peer.host, port: peer.info.port || PORT, method: 'POST', path: ROOT + route + qs, timeout,
        ...(socket ? { createConnection: () => socket } : {}),
        headers: open || data ? { 'Content-Type': 'application/octet-stream', 'Content-Length': data ? data.length : length } :
          { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(body || '') } }, res => {
        const chunks = [];
        res.on('data', c => chunks.push(c));
        // The other device can vanish in the middle of its reply; without this the transfer would never end.
        res.on('error', reject);
        res.on('end', () => {
          const text = Buffer.concat(chunks).toString('utf8');
          if (res.statusCode === 200) resolve(text); else if (res.statusCode === 204) resolve(''); else reject(Object.assign(new Error('HTTP ' + res.statusCode), { status: res.statusCode },
            res.statusCode === 403 && /client certificate/i.test(text) ? { code: 'secure_failed' } : {})); // not the user declining
        });
      });
      req.on('timeout', () => req.destroy(new Error('timeout')));
      req.on('error', reject);
      if (open) {
        const stream = open(); // only now: a file that is read before the connection is ready loses its beginning
        stream.on('error', e => { reject(e); req.destroy(); }); // the file cannot be read (permissions, in use, deleted)
        req.on('close', () => stream.destroy()); // never keep the user's file open after a failed upload
        stream.pipe(req);
      } else req.end(data || body || '');
    });
  }
  post(peer, route, data, timeout) { return this.request(peer, route, { body: JSON.stringify(data), timeout }); }

  /** Asks the receiver whether `offset` bytes (and completion) arrived; the first check may race its commit. */
  async hasReceipt(peer, query, offset, complete) {
    for (const delay of [0, 250, 750, 1500]) {
      await new Promise(r => setTimeout(r, delay));
      try {
        const r = JSON.parse(await this.request(peer, 'upload-status', { query, timeout: 2000 }));
        if (r.offset === offset && r.complete === complete) return true;
      } catch {}
    }
    return false;
  }

  /** Arcus chat message from a nearby device; returns the HTTP status. */
  receiveChat(m, host) {
    if (!m || typeof m.id !== 'string' || !UUID.test(m.id) || typeof m.text !== 'string' || !m.text.trim() ||
      Buffer.byteLength(m.text) > 4096 || typeof m.sender !== 'string') return 400;
    const peer = this.peers.get(m.sender);
    if (!peer || peer.info.arcusChat !== true || peer.host !== host) return 403;
    this.emit('chat', { peer: m.sender, alias: peer.info.alias, id: m.id.toLowerCase(), text: m.text });
    return 200;
  }

  /** Sends a chat message after confirming the peer is still the same device and speaks Arcus chat. */
  async sendChat(peerId, text, id = crypto.randomUUID()) {
    const peer = this.peers.get(peerId);
    if (!peer) throw new Error('offline');
    const remote = JSON.parse(await this.post(peer, 'register', this.identity(), 5000));
    if (remote.fingerprint !== peerId || remote.arcusChat !== true) throw new Error('chat');
    await this.post(peer, 'arcus-chat', { id, sender: this.fingerprint, text }, 10000);
    return id;
  }

  async send(peerId, paths, onProgress = () => {}, conversation = false) {
    const peer = this.peers.get(peerId);
    if (!peer) throw new Error('offline');
    if (paths.length === 0 || paths.length > MAX_FILES) throw new Error('files');
    if (this.sending || this.offer) throw new Error('busy');
    this.sending = true;
    let session;
    const arrived = [];
    try {
      const entries = paths.map((p, i) => {
        const stat = fs.statSync(p);
        if (!stat.isFile()) throw new Error('file');
        return { id: 'f' + (i + 1), fileName: wireName(path.basename(p)), size: stat.size, fileType: mime(path.basename(p)), path: p };
      });
      const files = Object.fromEntries(entries.map(({ path: _p, ...f }) => [f.id, f]));
      // The receiver may wait up to 60 s for the user to accept.
      const chat = conversation && peer.info.arcusChat === true;
      const answer = await this.post(peer, 'prepare-upload', { info: await this.senderIdentity(peer), files, arcusChunked: true, ...(chat ? { arcusChat: true } : {}) }, 75000);
      if (!answer) return arrived; // 204: the other device needs none of the files
      const prepared = JSON.parse(answer);
      session = prepared.sessionId;
      const chunk = Number.isInteger(prepared.arcusChunkSize) && prepared.arcusChunkSize > 0 && prepared.arcusChunkSize <= CHUNK ? prepared.arcusChunkSize : 0;
      const receipts = prepared.arcusReceipts === true;
      const total = entries.reduce((n, e) => n + e.size, 0);
      let sent = 0;
      for (const entry of entries) {
        const token = prepared.files?.[entry.id];
        if (!token) continue;
        const query = { sessionId: session, fileId: entry.id, token };
        // If a reply is lost, ask the receiver how much arrived before giving up (receipts).
        const confirm = async (step, end) => {
          try { await step(); }
          catch (e) { if (!receipts || !(await this.hasReceipt(peer, query, end, end === entry.size))) throw e; }
        };
        if (chunk) {
          const fd = fs.openSync(entry.path, 'r');
          try {
            let offset = 0;
            do {
              const data = Buffer.alloc(Math.min(chunk, entry.size - offset));
              if (data.length && fs.readSync(fd, data, 0, data.length, offset) !== data.length) throw new Error('file');
              const end = offset + data.length;
              await confirm(() => this.request(peer, 'upload', { query: { ...query, arcusOffset: offset }, data, timeout: 60000 }), end);
              offset = end; sent += data.length;
              onProgress({ sent, total, name: entry.fileName });
            } while (offset < entry.size);
          } finally { fs.closeSync(fd); }
        } else {
          // A file still growing (a log) is sent up to the announced size.
          const open = () => fs.createReadStream(entry.path, entry.size ? { end: entry.size - 1 } : {})
            .on('data', c => { sent += c.length; onProgress({ sent, total, name: entry.fileName }); });
          await confirm(() => this.request(peer, 'upload', { query, open, length: entry.size, timeout: 120000 }), entry.size);
        }
        arrived.push({ name: entry.fileName, size: entry.size, path: entry.path });
      }
      onProgress({ sent: total, total, done: true });
      return arrived; // LocalSend lets its user accept only some of the files
    } catch (e) {
      e.sent = arrived;
      if (session) this.request(peer, 'cancel', { query: { sessionId: session }, timeout: 3000 }).catch(() => {});
      throw e;
    } finally { this.sending = false; }
  }
}

module.exports = { Lan, PORT };
