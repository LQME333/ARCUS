'use strict';
// Web devices: browsers paired through the Arcus service, shown next to nearby devices.
// Same service and API as the Mac and Android apps (enroll once, then 8-digit codes for browsers).
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const { EventEmitter } = require('node:events');
const { kind } = require('./chats');

const SERVICE = 'https://arcus-transfer.arcus-lqme.workers.dev';
const FILE_LIMIT = 32 * 1024 * 1024;

class Web extends EventEmitter {
  /** settings: persisted object with webSecret/webCursor; save(): persists it. */
  constructor({ settings, save, chats, fingerprint, alias }) {
    super();
    Object.assign(this, { settings, saveSettings: save, chats, fingerprint, alias });
    // Tests may point at a local copy of the service; anything else must be HTTPS.
    const local = process.env.ARCUS_WEB_BASE;
    this.base = local && /^http:\/\/(127\.0\.0\.1|localhost):\d+$/.test(local) ? local : SERVICE;
    this.peers = [];
    this.pending = new Map(); // outgoing message id -> local file path
  }

  get enrolled() { return !!this.settings.webSecret; }

  async request(route, body, token = this.settings.webSecret) {
    const response = await fetch(`${this.base}/api/${route}`, {
      method: 'POST', redirect: 'error', signal: AbortSignal.timeout(route === 'send' || route === 'file-json' ? 120000 : 20000),
      headers: { 'Content-Type': 'application/json', Authorization: 'Bearer ' + (token || '') },
      body: JSON.stringify(body)
    });
    let data = {};
    try { data = await response.json(); } catch {}
    if (!response.ok) {
      if (response.status === 401 && token === this.settings.webSecret) this.unpaired();
      throw Object.assign(new Error(data.error || 'HTTP ' + response.status), { status: response.status });
    }
    return data;
  }

  /** Registers this computer with a one-time ticket; the secret is kept so a retry reuses it. */
  get site() { return this.base; }

  async enroll(ticket) {
    ticket = String(ticket || '').trim();
    if (!ticket) throw new Error('ticket');
    this.settings.webRegistrationSecret ||= crypto.randomBytes(32).toString('hex');
    this.saveSettings();
    await this.request('enroll', { id: this.fingerprint, name: this.alias, secret: this.settings.webRegistrationSecret }, ticket);
    this.settings.webSecret = this.settings.webRegistrationSecret;
    delete this.settings.webRegistrationSecret;
    this.settings.webCursor = 0;
    this.saveSettings();
    this.start();
  }

  unpaired() {
    delete this.settings.webSecret;
    this.settings.webCursor = 0;
    this.saveSettings();
    this.setPeers([]);
    this.emit('unpaired');
  }

  code() { return this.request('code', {}); }

  start() {
    if (this.running) return;
    this.running = true;
    const loop = async () => {
      if (!this.running) return;
      if (this.enrolled) { try { await this.poll(); } catch {} }
      this.timer = setTimeout(loop, 3000);
    };
    loop();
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
        const state = await this.request('state', { after: this.settings.webCursor || 0 });
        this.setPeers((state.peers || []).map(p => ({ id: String(p.id), name: String(p.name) })));
        const changed = new Set();
        for (const m of state.messages || []) {
          const out = m.sender === this.fingerprint, peer = out ? m.recipient : m.sender;
          const name = this.peers.find(p => p.id === peer)?.name;
          const file = typeof m.file === 'string' ? m.file : null;
          const fresh = this.chats.add(peer, name, {
            id: 'w' + m.seq, seq: m.seq, out, date: m.date || Date.now(),
            kind: file ? kind(file) : 'text', body: file || m.body, size: Number(m.size) || 0,
            path: out && this.pending.has(m.id) ? this.pending.get(m.id) : null
          });
          this.pending.delete(m.id);
          if (fresh) { changed.add(peer); if (!out) this.emit('message', { peer, alias: name || 'Web', text: file || m.body }); }
          this.settings.webCursor = Math.max(this.settings.webCursor || 0, m.seq);
        }
        if (changed.size) { this.saveSettings(); this.emit('changed', [...changed]); }
        if ((state.messages || []).length < 100) break;
      }
    } finally { this.polling = false; }
  }

  async sendText(peer, text) {
    await this.request('send', { to: peer, id: crypto.randomUUID(), body: text });
    await this.poll().catch(() => {});
  }

  async sendFiles(peer, paths) {
    for (const file of paths) {
      const stat = fs.statSync(file);
      if (!stat.isFile()) throw new Error('file');
      if (stat.size > FILE_LIMIT) throw Object.assign(new Error('web_file_limit'), { code: 'web_file_limit' });
    }
    for (const file of paths) {
      const id = crypto.randomUUID();
      this.pending.set(id, file);
      await this.request('send', { to: peer, id, body: '', file: path.basename(file), data: fs.readFileSync(file).toString('base64') });
    }
    await this.poll().catch(() => {});
  }

  /** Downloads an attachment into the conversation folder (once) and returns its path. */
  async download(peer, message) {
    if (message.path && fs.existsSync(message.path)) return message.path;
    const data = await this.request('file-json', { seq: message.seq });
    const target = this.chats.attachment(peer, message.id, message.body);
    fs.writeFileSync(target, Buffer.from(data.data, 'base64'));
    this.chats.update(peer, message.id, { path: target });
    return target;
  }

  async rename(peer, name) { await this.request('rename', { peer, name }); await this.poll().catch(() => {}); }
  async remove(peer) { await this.request('remove', { peer }); this.chats.clear(peer, true); await this.poll().catch(() => {}); }
}

module.exports = { Web, SERVICE };
