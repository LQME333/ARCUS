'use strict';
// Web devices: browsers paired through the Arcus service, shown next to nearby devices.
// Same service and API as the Mac and Android apps (enroll once, then 8-digit codes for browsers).
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const https = require('node:https');
const dns = require('node:dns').promises;
const { EventEmitter } = require('node:events');
const { kind, wireName } = require('./chats');

const SERVICE = 'https://arcus-transfer.arcus-lqme.workers.dev';
const FILE_LIMIT = 32 * 1024 * 1024;
// Some home broadband in China hijacks the exact Cloudflare addresses DNS returns for workers.dev (it answers
// with a forged certificate). The rest of Cloudflare's 104.21.0.0/16 and 172.67.0.0/16 ranges serves the same
// hostname, so on such a failure we retry through neighbouring addresses, then a few fixed ones. The
// certificate is still verified against our hostname, so an intercepted connection is never accepted.
const EDGE_FALLBACK = ['104.21.48.1', '172.67.140.1', '104.21.1.1', '172.67.70.9'];
// Trying other addresses is bounded: each one may stay silent for EDGE_IDLE ms, and no new one is tried after EDGE_BUDGET ms.
const EDGE_IDLE = 10000, EDGE_BUDGET = 30000;
// The service refuses invisible format characters; the one that was live before 1.0.6 also the joiners inside emoji.
const webName = name => { const s = wireName(name).replace(/\p{Cf}/gu, ''); return !s.trim() || s === '.' || s === '..' ? 'file' : s; };
const neighbours = ip => { const p = ip.split('.').map(Number); return [1, -1, 2].map(d => [p[0], p[1], p[2], (p[3] - 1 + d + 254) % 254 + 1].join('.')); };

/** Turns a connection failure into a code the interface explains (Node and Chromium word them differently). */
function networkError(e) {
  const text = [e?.message, e?.cause?.code, e?.cause?.message, e?.name].filter(Boolean).join(' ');
  if (/CERT|SELF_SIGNED|UNABLE_TO_VERIFY|ALTNAME/i.test(text)) return 'web_cert';
  if (/ENOTFOUND|NAME_NOT_RESOLVED|EAI_AGAIN/i.test(text)) return 'web_dns';
  if (/TIMEOUT|TIMED_OUT|ETIMEDOUT|AbortError/i.test(text)) return 'web_timeout';
  return 'web_offline';
}

/** Turns a refusal by the service into a code the interface explains in its own language. */
function statusKey(status, route) {
  if (route === 'enroll' && (status === 400 || status === 403)) return 'web_err_code';
  if (route === 'file-json' && status === 404) return 'web_err_expired'; // the service keeps attachments for 7 days
  return { 401: 'web_err_unpaired', 403: 'web_err_rejected', 404: 'web_err_gone',
    409: 'web_err_conflict', 413: 'web_file_limit', 429: 'web_err_too_many', 507: 'web_err_full' }[status] || 'web_err_server';
}

/**
 * POST through one specific address, keeping the hostname for SNI and certificate checks. Fetch-like reply.
 * A connection silent for `idle` ms (an address that swallows packets) fails instead of waiting for the full timeout.
 */
function postVia(ip, url, { headers, body, signal }, idle = EDGE_IDLE) {
  return new Promise((resolve, reject) => {
    const u = new URL(url);
    const req = https.request({
      host: u.hostname, servername: u.hostname, port: u.port || 443, path: u.pathname + u.search, method: 'POST', headers, signal, timeout: idle,
      lookup: (_host, options, done) => options?.all ? done(null, [{ address: ip, family: 4 }]) : done(null, ip, 4)
    }, res => {
      const chunks = [];
      res.on('data', c => chunks.push(c));
      res.on('end', () => {
        const text = Buffer.concat(chunks).toString('utf8');
        resolve({ ok: res.statusCode >= 200 && res.statusCode < 300, status: res.statusCode, text, json: async () => JSON.parse(text) });
      });
      res.on('error', reject);
    });
    req.on('timeout', () => req.destroy(Object.assign(new Error('ETIMEDOUT'), { code: 'ETIMEDOUT' })));
    req.on('error', reject);
    req.end(body);
  });
}

/** Device type shown with this computer's icon on the web devices: Linux laptops have a battery in /sys. */
function deviceType() {
  try { if (process.platform === 'linux' && fs.readdirSync('/sys/class/power_supply').some(n => /^BAT/.test(n))) return 'laptop'; } catch {}
  return 'desktop';
}

class Web extends EventEmitter {
  /** settings: persisted object with webSecret/webCursor; save(): persists it. */
  /** fetch: Electron's net.fetch in the app, so the system proxy applies; plain fetch in tests. */
  constructor({ settings, save, chats, fingerprint, alias, fetch: fetcher = fetch }) {
    super();
    Object.assign(this, { settings, saveSettings: save, chats, fingerprint, alias, fetcher });
    // Tests may point at a local copy of the service; anything else must be HTTPS.
    const local = process.env.ARCUS_WEB_BASE;
    this.base = local && /^http:\/\/(127\.0\.0\.1|localhost):\d+$/.test(local) ? local : SERVICE;
    this.peers = [];
    this.pending = new Map(); // outgoing message id -> local file path
    this.unconfirmed = new Map(); // file whose upload got no answer -> { id, at, failed }: it may have arrived
    this.stored = new Set(); // ids of our latest messages the service returned: they did arrive, so they are not used again
  }

  get enrolled() { return !!this.settings.webSecret; }

  /** Retries through other Cloudflare addresses and remembers the first that answers with a valid certificate. */
  async viaOtherEdge(url, init, idle) {
    const end = Date.now() + EDGE_BUDGET;
    const tried = new Set([this.edge]);
    const candidates = [];
    try { for (const ip of await dns.resolve4(new URL(url).hostname)) { tried.add(ip); candidates.push(...neighbours(ip)); } } catch {}
    candidates.push(...EDGE_FALLBACK);
    for (const ip of candidates) {
      if (tried.has(ip)) continue;
      if (Date.now() > end) break;
      tried.add(ip);
      try {
        const response = await postVia(ip, url, init(), idle);
        if (/^error code: 10\d\d/.test(response.text)) continue; // Cloudflare: address not serving this hostname
        this.edge = ip;
        return response;
      } catch {}
    }
    this.edge = null;
    return null;
  }

  async request(route, body, token = this.settings.webSecret) {
    const url = `${this.base}/api/${route}`;
    const large = route === 'send' || route === 'file-json';
    // AbortSignal.timeout limits the whole exchange: a 32 MiB attachment (about 45 MB of JSON) on a slow uplink
    // needs minutes: 5 minutes, as on the Mac and HarmonyOS. The edge path still gives up after 60 s without data.
    const timeout = large ? 300000 : 20000, idle = large ? 60000 : EDGE_IDLE;
    const init = () => ({ method: 'POST', redirect: 'error', signal: AbortSignal.timeout(timeout),
      headers: { 'Content-Type': 'application/json', Authorization: 'Bearer ' + (token || '') }, body: JSON.stringify(body) });
    let response;
    const started = Date.now();
    try {
      response = this.edge ? await postVia(this.edge, url, init(), idle) : await this.fetcher(url, init());
    } catch (e) {
      const code = networkError(e);
      // A large transfer that ran out of time after a while was slow, not intercepted: sending it all again
      // elsewhere would only double the wait. (A timeout within 30 s is a connection that never started.)
      const slow = large && code === 'web_timeout' && Date.now() - started > 30000;
      response = code === 'web_dns' || slow || !this.base.startsWith('https://') ? null : await this.viaOtherEdge(url, init, idle);
      if (!response) throw Object.assign(new Error(code), { code });
    }
    let data = {};
    try { data = await response.json(); } catch {}
    if (!response.ok) {
      // Only when the service itself says so (its replies carry `error`), not a proxy on the way.
      if (response.status === 401 && data.error && token === this.settings.webSecret) this.unpaired();
      const code = statusKey(response.status, route);
      throw Object.assign(new Error(code), { code, status: response.status });
    }
    return data;
  }

  get site() { return this.base; }

  /**
   * Registers this computer with the service. Without a code it starts its own group; with the 8-digit code
   * shown by another of the user's devices it joins that device's group. The secret is kept so a retry reuses it.
   */
  async enroll(code) {
    code = String(code || '').replace(/\s/g, '');
    this.settings.webRegistrationSecret ||= crypto.randomBytes(32).toString('hex');
    this.saveSettings();
    await this.request('enroll', { id: this.fingerprint, name: this.alias, type: deviceType(), secret: this.settings.webRegistrationSecret }, code);
    this.settings.webSecret = this.settings.webRegistrationSecret;
    delete this.settings.webRegistrationSecret;
    this.settings.webCursor = 0;
    this.saveSettings();
    this.active();
    this.start();
  }

  unpaired() {
    delete this.settings.webSecret;
    this.settings.webCursor = 0;
    this.saveSettings();
    this.setPeers([]);
    this.emit('unpaired');
  }

  async code() { this.active(); const r = await this.request('code', {}); this.codeUntil = Date.now() + 300000; return r; }

  /**
   * How long to wait before asking the service again. Every request counts against the free service limits, so
   * it asks every 3 s only for 2 minutes after web activity (pairing, sending, receiving), every 15 s while a
   * pairing code can still be used, every 30 s while web devices are paired, and every 10 minutes when there are none.
   */
  get delay() {
    if (Date.now() < (this.activeUntil || 0)) return 3000;
    // Until one poll has answered, the web devices are not known yet (they are not saved): never wait 10 minutes.
    const normal = Date.now() < (this.codeUntil || 0) ? 15000 : this.peers.length || !this.polled ? 30000 : 600000;
    // A failed request (no network yet, a slow proxy) is retried after 5, 10, 20, 40 s… but never more often than
    // usual once it keeps failing (a network that blocks the service), and each failure may try several addresses.
    // Before the first answer the usual interval is not known yet: keep retrying, at most every 60 s.
    if (!this.failures) return normal;
    const backoff = 5000 * 2 ** Math.min(this.failures - 1, 7);
    return this.polled ? Math.min(normal, backoff) : Math.min(60000, backoff);
  }

  active() {
    const idle = Date.now() >= (this.activeUntil || 0);
    this.activeUntil = Date.now() + 120000;
    if (idle && this.running) { clearTimeout(this.timer); this.timer = setTimeout(this.loop, 3000); }
  }

  start() {
    if (this.running) return;
    this.running = true;
    this.loop = async () => {
      if (!this.running) return;
      // Not registered: nothing to ask. enroll() starts the loop again.
      if (!this.enrolled) { this.running = false; return; }
      try { await this.poll(); this.failures = 0; } catch { this.failures = (this.failures || 0) + 1; }
      clearTimeout(this.timer);
      if (this.running) this.timer = setTimeout(this.loop, this.delay);
    };
    this.loop();
  }

  stop() { this.running = false; clearTimeout(this.timer); }

  setPeers(peers) {
    if (JSON.stringify(peers) === JSON.stringify(this.peers)) return;
    this.peers = peers;
    this.emit('peers', peers);
  }

  async poll() {
    if (this.polling) return;
    this.polling = true;
    try {
      for (;;) {
        const after = this.settings.webCursor || 0;
        const state = await this.request('state', { after, type: deviceType() });
        this.setPeers((state.peers || []).map(p => ({ id: String(p.id), name: String(p.name), online: p.online === true })));
        this.polled = true;
        const changed = new Set();
        for (const m of state.messages || []) {
          const out = m.sender === this.fingerprint, peer = out ? m.recipient : m.sender;
          const name = this.peers.find(p => p.id === peer)?.name;
          const file = typeof m.file === 'string' ? m.file : null;
          let sentPath = out && this.pending.has(m.id) ? this.pending.get(m.id) : null;
          // A pasted picture lives in the temp folder (…/Arcus-pasted/<id>/name), which the system empties: the
          // conversation keeps its own copy (32 MiB at most for web devices).
          if (sentPath && file && path.basename(path.dirname(path.dirname(sentPath))) === 'Arcus-pasted') {
            try { const copy = this.chats.attachment(peer, 'w' + m.seq, file); fs.copyFileSync(sentPath, copy); sentPath = copy; } catch {}
          }
          const fresh = this.chats.add(peer, name, {
            id: 'w' + m.seq, seq: m.seq, out, date: m.date || Date.now(),
            kind: file ? kind(file) : 'text', body: file || m.body, size: Number(m.size) || 0,
            path: sentPath
          });
          if (out && m.id) this.settle(peer, m.id);
          this.pending.delete(m.id);
          if (fresh) { changed.add(peer); if (!out) { this.active(); this.emit('message', { peer, alias: name || 'Web', text: file || m.body }); } }
          if (Number.isSafeInteger(m.seq)) this.settings.webCursor = Math.max(this.settings.webCursor || 0, m.seq);
        }
        if (changed.size) { this.saveSettings(); this.emit('changed', [...changed]); }
        // A full page means more are waiting; stop if the cursor did not move, so a bad reply cannot loop forever.
        if ((state.messages || []).length < 100 || (this.settings.webCursor || 0) === after) break;
      }
    } finally { this.polling = false; }
  }

  /** The service returned one of our messages: it did arrive. If that was not known, 'delivered' says so. */
  settle(peer, id) {
    this.stored.add(id);
    if (this.stored.size > 500) this.stored.delete(this.stored.values().next().value);
    let lost = false;
    for (const [key, u] of this.unconfirmed) if (u.id === id && u.failed) { this.unconfirmed.delete(key); lost = true; }
    this.emit('delivered', { peer, id, path: lost ? this.pending.get(id) : null });
  }

  async sendText(peer, text, id = crypto.randomUUID()) {
    this.active();
    try { await this.request('send', { to: peer, id, body: text }); }
    catch (e) { if (!this.stored.has(id)) throw e; } // the answer was lost, but a check has already returned it
    await this.poll().catch(() => {});
  }

  async sendFiles(peer, paths) {
    this.active();
    for (const file of paths) {
      const stat = fs.statSync(file);
      if (!stat.isFile()) throw new Error('file');
      if (stat.size > FILE_LIMIT) throw Object.assign(new Error('web_file_limit'), { code: 'web_file_limit' });
    }
    const arrived = [];
    try {
      for (const file of paths) {
        // Sent again after a lost answer, it keeps its id: the service stores it once.
        const { size, mtimeMs } = fs.statSync(file), key = [peer, file, size, mtimeMs].join('\n'), before = this.unconfirmed.get(key);
        const id = before && Date.now() - before.at < 300000 && !this.stored.has(before.id) ? before.id : crypto.randomUUID();
        this.pending.set(id, file);
        this.unconfirmed.set(key, { id, at: Date.now() });
        try { await this.request('send', { to: peer, id, body: '', file: webName(path.basename(file)), data: fs.readFileSync(file).toString('base64') }); }
        catch (e) { if (!this.stored.has(id)) { this.unconfirmed.get(key).failed = true; throw e; } }
        this.unconfirmed.delete(key);
        arrived.push({ path: file });
      }
    } catch (e) { e.sent = arrived; this.poll().catch(() => {}); throw e; }
    await this.poll().catch(() => {});
  }

  /** Downloads an attachment into the conversation folder (once) and returns its path. */
  async download(peer, message) {
    if (message.path && fs.existsSync(message.path)) return message.path;
    const data = await this.request('file-json', { seq: message.seq });
    if (typeof data.data !== 'string') throw Object.assign(new Error('web_err_server'), { code: 'web_err_server' });
    const target = this.chats.attachment(peer, message.id, message.body);
    fs.writeFileSync(target, Buffer.from(data.data, 'base64'));
    this.chats.update(peer, message.id, { path: target });
    return target;
  }

  async rename(peer, name) { await this.request('rename', { peer, name }); await this.poll().catch(() => {}); }
  async remove(peer) { await this.request('remove', { peer }); this.chats.clear(peer, true); await this.poll().catch(() => {}); }
}

module.exports = { Web, SERVICE };
