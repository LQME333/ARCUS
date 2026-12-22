'use strict';
// Clipboard sync with nearby Arcus devices, same wire format as the Mac and Android apps:
// TCP 53318, frames of a 4-byte big-endian length followed by JSON. The device with the smaller
// fingerprint connects; both sides first send {type:"hello", fingerprint}.
const net = require('node:net');
const crypto = require('node:crypto');

const PORT = 53318;
const LIMIT = 1024 * 1024;
const hash = text => crypto.createHash('sha256').update(text).digest().subarray(0, 8).toString('hex');

class ClipboardSync {
  constructor(lan, onText, port = PORT) {
    this.lan = lan;
    this.port = port; // tests only; devices always use 53318
    this.onText = onText;
    this.links = new Map(); // fingerprint -> socket
    this.pending = new Set();
  }

  setEnabled(on) {
    if (on && !this.server) {
      const server = net.createServer(socket => this.run(socket, null));
      server.on('error', () => { if (this.server === server) this.server = null; });
      server.listen(this.port, '0.0.0.0');
      this.server = server;
      this.timer = setInterval(() => this.connect(), 5000);
      this.connect();
    } else if (!on && this.server) {
      clearInterval(this.timer);
      this.server.close();
      this.server = null;
      for (const s of this.links.values()) s.destroy();
      this.links.clear();
    }
  }

  connect() {
    if (!this.server) return;
    for (const [id, socket] of this.links) {
      const peer = this.lan.peers.get(id);
      if (!peer || peer.host !== socket.remoteAddress?.replace(/^::ffff:/, '')) socket.destroy();
    }
    for (const [id, peer] of this.lan.peers) {
      if (peer.info.arcusChat !== true || !(this.lan.fingerprint < id) || this.links.has(id) || this.pending.has(id)) continue;
      this.pending.add(id);
      const socket = net.connect({ host: peer.host, port: this.port, timeout: 3000 });
      socket.once('connect', () => { socket.setTimeout(0); this.pending.delete(id); this.run(socket, id); });
      socket.once('timeout', () => socket.destroy());
      socket.once('error', () => {});
      socket.once('close', () => this.pending.delete(id));
    }
  }

  run(socket, expected) {
    let buffer = Buffer.alloc(0), id = null;
    socket.setKeepAlive(true);
    socket.on('error', () => {});
    socket.on('close', () => { if (id && this.links.get(id) === socket) this.links.delete(id); });
    const write = frame => { const data = Buffer.from(JSON.stringify(frame)); const head = Buffer.alloc(4); head.writeUInt32BE(data.length); socket.write(Buffer.concat([head, data])); };
    write({ type: 'hello', fingerprint: this.lan.fingerprint, alias: this.lan.alias });
    socket.frame = write;
    const host = socket.remoteAddress?.replace(/^::ffff:/, '');
    socket.on('data', chunk => {
      buffer = Buffer.concat([buffer, chunk]);
      while (buffer.length >= 4) {
        const size = buffer.readUInt32BE(0);
        if (size < 1 || size > LIMIT) return socket.destroy();
        if (buffer.length < 4 + size) return;
        let frame;
        try { frame = JSON.parse(buffer.subarray(4, 4 + size).toString('utf8')); } catch { return socket.destroy(); }
        buffer = buffer.subarray(4 + size);
        if (!id) {
          const peer = this.lan.peers.get(frame.fingerprint);
          const direction = expected ? expected === frame.fingerprint : frame.fingerprint < this.lan.fingerprint;
          if (!this.server || frame.type !== 'hello' || !direction || !peer || peer.host !== host || this.links.has(frame.fingerprint)) return socket.destroy();
          id = frame.fingerprint;
          this.links.set(id, socket);
        } else if (frame.type === 'clipboard' && typeof frame.content === 'string' && frame.hash === hash(frame.content)) {
          this.onText(frame.content);
        }
      }
    });
  }

  /** Sends text to every connected device; false when it exceeds the 1 MiB frame limit. */
  send(text) {
    const frame = { type: 'clipboard', content: text, hash: hash(text), timestamp: Date.now() };
    if (Buffer.byteLength(JSON.stringify(frame)) > LIMIT) return false;
    for (const socket of this.links.values()) socket.frame(frame);
    return true;
  }
}

module.exports = { ClipboardSync };
