'use strict';
// Arcus P2P core: device identity, space pairing, signalling and encrypted WebRTC transfer.
// The same file is meant to run in browsers and inside the native apps' web views.
(() => {
const enc = new TextEncoder(), dec = new TextDecoder();
const b64url = bytes => btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const unb64url = text => Uint8Array.from(atob(text.replace(/-/g, '+').replace(/_/g, '/')), c => c.charCodeAt(0));
const CHUNK = 64 * 1024;
const ICE = [{ urls: 'stun:stun.cloudflare.com:3478' }];

function idb() {
  return new Promise((resolve, reject) => {
    const req = indexedDB.open('arcus-p2p', 1);
    req.onupgradeneeded = () => {
      req.result.createObjectStore('kv');
      const messages = req.result.createObjectStore('messages', { keyPath: 'key' });
      messages.createIndex('peer', 'peer');
    };
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
}
const dbp = idb();
async function tx(store, mode, fn) {
  const db = await dbp;
  return new Promise((resolve, reject) => {
    const t = db.transaction(store, mode); let result;
    Promise.resolve(fn(t.objectStore(store))).then(r => { result = r; });
    t.oncomplete = () => resolve(result); t.onerror = t.onabort = () => reject(t.error);
  });
}
const req = r => new Promise((resolve, reject) => { r.onsuccess = () => resolve(r.result); r.onerror = () => reject(r.error); });
const kvGet = key => tx('kv', 'readonly', s => req(s.get(key)));
const kvSet = (key, value) => tx('kv', 'readwrite', s => { s.put(value, key); });
const kvDel = key => tx('kv', 'readwrite', s => { s.delete(key); });

async function identity() {
  let keys = await kvGet('identity');
  if (!keys) {
    const pair = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign', 'verify']);
    keys = { privateKey: pair.privateKey, pub: b64url(await crypto.subtle.exportKey('raw', pair.publicKey)) };
    await kvSet('identity', keys);
  }
  const id = b64url((await crypto.subtle.digest('SHA-256', unb64url(keys.pub))).slice(0, 16));
  return { ...keys, id };
}
async function sign(key, text) {
  return b64url(await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, enc.encode(text)));
}

// Invitation links carry the space key in the URL fragment, which browsers never send to servers.
function inviteLink(base, payload) {
  return base.replace(/\/$/, '') + '/#join=' + b64url(enc.encode(JSON.stringify(payload)));
}
function parseInvite(text) {
  const match = /#join=([A-Za-z0-9_-]+)/.exec(text || '');
  if (!match) return null;
  try {
    const data = JSON.parse(dec.decode(unb64url(match[1])));
    if (data.v !== 1 || !/^https?:\/\//.test(data.server) || !data.space || !data.invite || !data.key) return null;
    return data;
  } catch { return null; }
}

class Arcus extends EventTarget {
  constructor() { super(); this.peers = new Map(); this.members = []; this.ws = null; this.retry = 3000; }

  emit(type, detail) { this.dispatchEvent(new CustomEvent(type, { detail })); }

  async load() {
    this.me = await identity();
    this.space = await kvGet('space');
    if (this.space) await this.deriveKey();
    return !!this.space;
  }

  async deriveKey() {
    const base = await crypto.subtle.importKey('raw', unb64url(this.space.key), 'HKDF', false, ['deriveKey']);
    this.aes = await crypto.subtle.deriveKey({ name: 'HKDF', hash: 'SHA-256', salt: enc.encode(this.space.space), info: enc.encode('arcus p2p v1') },
      base, { name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt']);
  }

  async call(route, body) {
    // Requests give up after 20 s instead of waiting for as long as the browser does.
    const response = await fetch(this.space.server + '/api/' + route, {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body), signal: AbortSignal.timeout?.(20000)
    });
    const data = await response.json().catch(() => ({}));
    if (!response.ok) throw Object.assign(new Error(data.error || 'network'), { status: response.status });
    return data;
  }
  async signedCall(route, extra = {}) {
    const body = { space: this.space.space, id: this.me.id, ts: Date.now(), ...extra };
    return this.call(route, { ...body, sig: await sign(this.me.privateKey, route + '\n' + JSON.stringify(body)) });
  }

  async create(server, name) {
    this.space = { server: server.replace(/\/$/, ''), key: b64url(crypto.getRandomValues(new Uint8Array(32))) };
    const result = await this.call('space', { pub: this.me.pub, name });
    this.space.space = result.space;
    await kvSet('space', this.space);
    await this.deriveKey();
  }

  async join(invite, name) {
    this.space = { server: invite.server.replace(/\/$/, ''), space: invite.space, key: invite.key };
    await this.call('join', { space: invite.space, invite: invite.invite, pub: this.me.pub, name });
    await kvSet('space', this.space);
    await this.deriveKey();
  }

  async invite(pageBase) {
    const { invite, expires } = await this.signedCall('invite');
    return { link: inviteLink(pageBase, { v: 1, server: this.space.server, space: this.space.space, invite, key: this.space.key }), expires };
  }

  rename(name, target) { return this.signedCall('rename', target ? { name, target } : { name }); }
  async remove(target) {
    await this.signedCall('remove', target ? { target } : {});
    if (!target || target === this.me.id) await this.forget();
    else await this.clearConversation(target);
  }
  async forget() {
    this.closeAll();
    await tx('messages', 'readwrite', s => s.clear());
    await kvDel('space');
    this.space = null; this.members = [];
    this.emit('reset');
  }

  connect() {
    if (!this.space || this.ws) return;
    const url = new URL(this.space.server + '/api/ws');
    url.protocol = url.protocol === 'https:' ? 'wss:' : 'ws:';
    url.searchParams.set('space', this.space.space); url.searchParams.set('id', this.me.id);
    const ws = this.ws = new WebSocket(url);
    ws.onmessage = async event => {
      let m;
      try { m = JSON.parse(event.data); } catch { return; }
      if (m.type === 'challenge') ws.send(JSON.stringify({ type: 'auth', sig: await sign(this.me.privateKey, 'ws\n' + m.nonce) }));
      else if (m.type === 'ready' || m.type === 'members') this.updateMembers(m.members);
      else if (m.type === 'signal') this.onSignal(m.from, m.data).catch(err => console.warn('arcus signal', err));
      else if (m.type === 'removed') this.forget();
    };
    ws.onclose = event => {
      this.ws = null;
      this.emit('status', 'offline');
      if (event.code === 4001) { if (this.space) this.forget(); return; }
      // Retry after 3 s, doubling up to a minute while the service stays unreachable.
      if (this.space) { setTimeout(() => this.connect(), this.retry); this.retry = Math.min(this.retry * 2, 60000); }
    };
    ws.onopen = () => { this.retry = 3000; this.emit('status', 'online'); };
  }

  updateMembers(members) {
    this.members = members.filter(m => m.id !== this.me.id);
    this.me.name = members.find(m => m.id === this.me.id)?.name || this.me.name;
    if (!members.some(m => m.id === this.me.id)) { this.forget(); return; }
    for (const [id] of this.peers) if (!this.members.some(m => m.id === id && m.online)) this.drop(id);
    this.emit('members', this.members);
  }

  signal(to, data) { this.ws?.readyState === 1 && this.ws.send(JSON.stringify({ type: 'signal', to, data })); }

  peer(id) {
    let p = this.peers.get(id);
    if (p) return p;
    const pc = new RTCPeerConnection({ iceServers: ICE });
    p = { id, pc, channel: null, ready: null, incoming: new Map(), polite: this.me.id > id, making: false };
    p.ready = new Promise(resolve => { p.resolve = resolve; });
    this.peers.set(id, p);
    pc.onicecandidate = e => e.candidate && this.signal(id, { candidate: e.candidate });
    pc.onnegotiationneeded = async () => {
      try { p.making = true; await pc.setLocalDescription(); this.signal(id, { description: pc.localDescription }); }
      finally { p.making = false; }
    };
    pc.ondatachannel = e => this.attach(p, e.channel);
    pc.onconnectionstatechange = () => {
      if (['failed', 'closed'].includes(pc.connectionState)) this.drop(id);
      this.emit('link', { id, state: pc.connectionState });
    };
    return p;
  }

  async open(id) {
    const p = this.peer(id);
    if (!p.channel) this.attach(p, p.pc.createDataChannel('arcus', { ordered: true }));
    return Promise.race([p.ready, new Promise((_, reject) => setTimeout(() => reject(new Error('direct')), 20000))]);
  }

  attach(p, channel) {
    p.channel = channel;
    channel.binaryType = 'arraybuffer';
    channel.bufferedAmountLowThreshold = 1 << 20;
    channel.onopen = () => p.resolve(channel);
    // The other side left: start over with a new connection next time.
    channel.onclose = () => { if (this.peers.get(p.id) === p && p.channel === channel) this.drop(p.id); };
    channel.onmessage = e => this.receive(p, e.data).catch(err => console.warn('arcus frame', err));
    if (channel.readyState === 'open') p.resolve(channel);
  }

  async onSignal(from, data) {
    if (!this.members.some(m => m.id === from)) return;
    const p = this.peer(from), pc = p.pc;
    if (data.description) {
      const collision = data.description.type === 'offer' && (p.making || pc.signalingState !== 'stable');
      if (collision && !p.polite) return;
      await pc.setRemoteDescription(data.description);
      if (data.description.type === 'offer') {
        await pc.setLocalDescription();
        this.signal(from, { description: pc.localDescription });
      }
    } else if (data.candidate) {
      try { await pc.addIceCandidate(data.candidate); } catch {}
    }
  }

  drop(id) {
    const p = this.peers.get(id);
    if (!p) return;
    this.peers.delete(id);
    try { p.pc.close(); } catch {}
    // Files that were arriving will not finish: take their progress away.
    for (const { meta } of p.incoming.values()) this.emit('progress', { peer: id, key: meta.key, name: meta.name, value: 1 });
  }
  closeAll() { for (const id of [...this.peers.keys()]) this.drop(id); try { this.ws?.close(); } catch {} this.ws = null; }

  // Frames: 12-byte IV + AES-GCM(type byte + body). Additional data binds sender and receiver.
  async seal(to, type, body) {
    const plain = new Uint8Array(1 + body.byteLength); plain[0] = type; plain.set(new Uint8Array(body), 1);
    const iv = crypto.getRandomValues(new Uint8Array(12));
    const sealed = await crypto.subtle.encrypt({ name: 'AES-GCM', iv, additionalData: enc.encode(this.me.id + '>' + to) }, this.aes, plain);
    const out = new Uint8Array(12 + sealed.byteLength); out.set(iv); out.set(new Uint8Array(sealed), 12);
    return out.buffer;
  }
  async unseal(from, data) {
    const bytes = new Uint8Array(data);
    const plain = new Uint8Array(await crypto.subtle.decrypt({ name: 'AES-GCM', iv: bytes.slice(0, 12), additionalData: enc.encode(from + '>' + this.me.id) },
      this.aes, bytes.slice(12)));
    return { type: plain[0], body: plain.subarray(1) };
  }

  async sendFrame(channel, to, type, body) {
    // Looks again every second too: a channel that closes meanwhile never reports room, and the send would hang.
    while (channel.readyState === 'open' && channel.bufferedAmount > 8 << 20) {
      await new Promise(resolve => { channel.onbufferedamountlow = resolve; setTimeout(resolve, 1000); });
    }
    if (channel.readyState !== 'open') throw new Error('direct');
    channel.send(await this.seal(to, type, body));
  }

  async sendText(to, text) {
    const channel = await this.open(to);
    const message = { key: crypto.randomUUID(), peer: to, out: true, kind: 'text', body: text, date: Date.now() };
    await this.sendFrame(channel, to, 1, enc.encode(JSON.stringify({ t: 'text', key: message.key, body: text, date: message.date })));
    await this.store(message);
    return message;
  }

  async sendFile(to, file, progress) {
    const channel = await this.open(to);
    const key = crypto.randomUUID();
    const id = unb64url(b64url(crypto.getRandomValues(new Uint8Array(16))));
    await this.sendFrame(channel, to, 1, enc.encode(JSON.stringify({ t: 'file', key, fid: b64url(id), name: file.name, size: file.size, mime: file.type, date: Date.now() })));
    for (let offset = 0, index = 0; offset < file.size; offset += CHUNK, index++) {
      const part = new Uint8Array(await file.slice(offset, offset + CHUNK).arrayBuffer());
      const frame = new Uint8Array(20 + part.length);
      frame.set(id); new DataView(frame.buffer).setUint32(16, index); frame.set(part, 20);
      await this.sendFrame(channel, to, 2, frame.buffer);
      progress?.(Math.min(1, (offset + part.length) / file.size));
    }
    if (file.size === 0) progress?.(1);
    const message = { key, peer: to, out: true, kind: 'file', body: file.name, size: file.size, mime: file.type, blob: file, date: Date.now() };
    await this.store(message);
    return message;
  }

  async receive(p, data) {
    const { type, body } = await this.unseal(p.id, data);
    if (type === 1) {
      const m = JSON.parse(dec.decode(body));
      if (m.t === 'text' && typeof m.body === 'string') {
        const message = { key: m.key, peer: p.id, out: false, kind: 'text', body: m.body.slice(0, 20000), date: Date.now() };
        await this.store(message); this.emit('message', message);
      } else if (m.t === 'file' && typeof m.name === 'string' && Number.isSafeInteger(m.size) && m.size >= 0) {
        p.incoming.set(m.fid, { meta: m, parts: [], received: 0 });
        if (m.size === 0) await this.finish(p, m.fid);
        else this.emit('progress', { peer: p.id, key: m.key, name: m.name, value: 0 });
      }
    } else if (type === 2) {
      const fid = b64url(body.slice(0, 16));
      const entry = p.incoming.get(fid);
      if (!entry) return;
      entry.parts.push(body.slice(20)); entry.received += body.length - 20;
      this.emit('progress', { peer: p.id, key: entry.meta.key, name: entry.meta.name, value: entry.received / entry.meta.size });
      if (entry.received >= entry.meta.size) await this.finish(p, fid);
    }
  }

  async finish(p, fid) {
    const { meta, parts } = p.incoming.get(fid);
    p.incoming.delete(fid);
    const name = meta.name.replace(/[\\/\u0000-\u001f]/g, '_').slice(0, 200) || 'file';
    const message = { key: meta.key, peer: p.id, out: false, kind: 'file', body: name, size: meta.size, mime: meta.mime || '',
      blob: new Blob(parts, { type: meta.mime || 'application/octet-stream' }), date: Date.now() };
    await this.store(message); this.emit('message', message);
  }

  store(message) { return tx('messages', 'readwrite', s => { s.put(message); }); }
  conversation(peer) { return tx('messages', 'readonly', s => req(s.index('peer').getAll(peer))).then(rows => rows.sort((a, b) => a.date - b.date)); }
  async clearConversation(peer) {
    const rows = await this.conversation(peer);
    await tx('messages', 'readwrite', s => { for (const r of rows) s.delete(r.key); });
  }
}

window.ArcusP2P = { Arcus, parseInvite, inviteLink };
})();
