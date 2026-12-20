// Arcus beta service: pairing and WebRTC signalling only. Message and file content never reaches it.
import { DurableObject } from 'cloudflare:workers';

const b64url = bytes => btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const unb64url = text => Uint8Array.from(atob(text.replace(/-/g, '+').replace(/_/g, '/')), c => c.charCodeAt(0));
const random = n => b64url(crypto.getRandomValues(new Uint8Array(n)));
const sha = async text => b64url(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text)));
const json = (data, status = 200) => Response.json(data, { status, headers: { 'Cache-Control': 'no-store' } });
const fail = (status, error) => { throw Object.assign(new Error(error), { status }); };
const SPACE = /^[A-Za-z0-9_-]{22}$/;
const ID = /^[A-Za-z0-9_-]{22}$/;

function cleanName(value) {
  if (typeof value !== 'string') fail(400, 'name');
  const name = value.trim().slice(0, 64);
  if (!name) fail(400, 'name');
  return name;
}

async function deviceId(pub) {
  let raw;
  try { raw = unb64url(String(pub)); } catch { fail(400, 'key'); }
  if (raw.length !== 65 || raw[0] !== 4) fail(400, 'key');
  return b64url((await crypto.subtle.digest('SHA-256', raw)).slice(0, 16));
}

async function verify(pub, signature, text) {
  try {
    const key = await crypto.subtle.importKey('raw', unb64url(pub), { name: 'ECDSA', namedCurve: 'P-256' }, false, ['verify']);
    return await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, key, unb64url(signature), new TextEncoder().encode(text));
  } catch { return false; }
}

export class Space extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec(`CREATE TABLE IF NOT EXISTS members(id TEXT PRIMARY KEY, pub TEXT NOT NULL, name TEXT NOT NULL, joined INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS invites(hash TEXT PRIMARY KEY, expires INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value INTEGER NOT NULL);`);
  }

  member(id) { return this.sql.exec('SELECT * FROM members WHERE id=?', id).toArray()[0]; }
  // `gone`: a socket that is closing and no longer counts as online.
  members(gone) {
    const online = new Set(this.ctx.getWebSockets().filter(ws => ws !== gone).map(ws => ws.deserializeAttachment()?.id).filter(Boolean));
    return this.sql.exec('SELECT id,name,joined FROM members ORDER BY joined').toArray()
      .map(m => ({ id: m.id, name: m.name, online: online.has(m.id) }));
  }
  broadcast(message, gone) {
    const data = JSON.stringify(message);
    for (const ws of this.ctx.getWebSockets()) {
      if (ws !== gone && ws.deserializeAttachment()?.id) { try { ws.send(data); } catch {} }
    }
  }
  announce(gone) { this.broadcast({ type: 'members', members: this.members(gone) }, gone); }

  async signed(body, route) {
    const m = ID.test(body.id || '') && this.member(body.id);
    if (!m) fail(401, 'member');
    if (typeof body.ts !== 'number' || Math.abs(Date.now() - body.ts) > 120000) fail(401, 'clock');
    const { sig, ...rest } = body;
    if (!await verify(m.pub, sig || '', route + '\n' + JSON.stringify(rest))) fail(401, 'signature');
    return m;
  }

  remove(id) {
    this.sql.exec('DELETE FROM members WHERE id=?', id);
    for (const ws of this.ctx.getWebSockets()) {
      if (ws.deserializeAttachment()?.id === id) { try { ws.send(JSON.stringify({ type: 'removed' })); ws.close(4001, 'removed'); } catch {} }
    }
    this.announce();
  }

  async fetch(request) {
    const url = new URL(request.url);
    try {
      if (url.pathname === '/api/ws') return this.connect(request, url);
      const body = await request.json();
      const now = Date.now();
      switch (url.pathname) {
        case '/api/space': {
          if (this.sql.exec('SELECT count(*) AS n FROM members').one().n > 0) fail(409, 'exists');
          const id = await deviceId(body.pub);
          this.sql.exec('INSERT INTO members VALUES(?,?,?,?)', id, body.pub, cleanName(body.name), now);
          return json({ id });
        }
        case '/api/invite': {
          await this.signed(body, 'invite');
          const invite = random(16);
          this.sql.exec('DELETE FROM invites WHERE expires<?', now);
          this.sql.exec('INSERT INTO invites VALUES(?,?)', await sha(invite), now + 300000);
          return json({ invite, expires: now + 300000 });
        }
        case '/api/join': {
          const failures = this.sql.exec("SELECT value FROM meta WHERE key='failures'").toArray()[0]?.value || 0;
          const until = this.sql.exec("SELECT value FROM meta WHERE key='until'").toArray()[0]?.value || 0;
          if (until > now && failures >= 10) fail(429, 'slow');
          const hash = await sha(String(body.invite || ''));
          const row = this.sql.exec('SELECT * FROM invites WHERE hash=?', hash).toArray()[0];
          if (!row || row.expires <= now) {
            this.sql.exec("INSERT OR REPLACE INTO meta VALUES('failures',?)", until > now ? failures + 1 : 1);
            if (until <= now) this.sql.exec("INSERT OR REPLACE INTO meta VALUES('until',?)", now + 300000);
            fail(403, 'invite');
          }
          const id = await deviceId(body.pub);
          const name = cleanName(body.name);
          this.sql.exec('DELETE FROM invites WHERE hash=?', hash);
          if (!this.member(id)) this.sql.exec('INSERT INTO members VALUES(?,?,?,?)', id, body.pub, name, now);
          this.announce();
          return json({ id, members: this.members() });
        }
        case '/api/rename': {
          const m = await this.signed(body, 'rename');
          const target = body.target ?? m.id;
          if (!this.member(target)) fail(404, 'member');
          this.sql.exec('UPDATE members SET name=? WHERE id=?', cleanName(body.name), target);
          this.announce();
          return json({ ok: true });
        }
        case '/api/remove': {
          const m = await this.signed(body, 'remove');
          const target = body.target ?? m.id;
          if (this.member(target)) this.remove(target);
          return json({ ok: true });
        }
        case '/api/members': {
          await this.signed(body, 'members');
          return json({ members: this.members() });
        }
      }
      fail(404, 'route');
    } catch (e) {
      return json({ error: e.status ? e.message : 'unavailable' }, e.status || 500);
    }
  }

  connect(request, url) {
    if (request.headers.get('Upgrade') !== 'websocket') fail(426, 'websocket');
    const id = url.searchParams.get('id') || '';
    if (!ID.test(id) || !this.member(id)) fail(401, 'member');
    const pair = new WebSocketPair();
    const nonce = random(24);
    this.ctx.acceptWebSocket(pair[1]);
    pair[1].serializeAttachment({ claim: id, nonce });
    pair[1].send(JSON.stringify({ type: 'challenge', nonce }));
    return new Response(null, { status: 101, webSocket: pair[0] });
  }

  async webSocketMessage(ws, raw) {
    let message;
    try { message = JSON.parse(raw); } catch { return; }
    const who = ws.deserializeAttachment() || {};
    if (!who.id) {
      const m = message.type === 'auth' && this.member(who.claim);
      if (!m || !await verify(m.pub, message.sig || '', 'ws\n' + who.nonce)) { ws.close(4001, 'auth'); return; }
      ws.serializeAttachment({ id: m.id });
      ws.send(JSON.stringify({ type: 'ready', id: m.id, members: this.members() }));
      this.announce();
      return;
    }
    if (!this.member(who.id)) { ws.close(4001, 'removed'); return; }
    if (message.type === 'signal' && ID.test(message.to || '') && JSON.stringify(message.data ?? null).length < 65536) {
      for (const peer of this.ctx.getWebSockets()) {
        if (peer.deserializeAttachment()?.id === message.to) {
          try { peer.send(JSON.stringify({ type: 'signal', from: who.id, data: message.data })); } catch {}
        }
      }
    }
  }

  // Finish the closing handshake, then tell the others: the closed socket no longer counts as online.
  webSocketClose(ws, code) { try { ws.close(code === 1005 || code === 1006 ? 1000 : code, 'closed'); } catch {} this.announce(ws); }
  webSocketError(ws) { this.announce(ws); }
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (!url.pathname.startsWith('/api/')) return env.ASSETS.fetch(request);
    const origin = request.headers.get('Origin');
    if (origin && origin !== url.origin && request.method === 'POST') return json({ error: 'origin' }, 403);
    let space = url.searchParams.get('space');
    if (request.method === 'POST') {
      if (!/^application\/json\b/.test(request.headers.get('Content-Type') || '')) return json({ error: 'json' }, 415);
      if (Number(request.headers.get('Content-Length') || 0) > 8192) return json({ error: 'size' }, 413);
      // The length header can be missing (chunked upload): the body itself is held to 8 KiB too.
      const text = await request.text();
      if (text.length > 8192) return json({ error: 'size' }, 413);
      let body = null;
      try { body = JSON.parse(text); } catch {}
      if (!body || typeof body !== 'object') return json({ error: 'json' }, 400);
      request = new Request(request, { body: text });
      if (url.pathname === '/api/space') space = random(16);
      else space = body.space;
    }
    if (!SPACE.test(space || '')) return json({ error: 'space' }, 400);
    const response = await env.SPACES.getByName(space).fetch(request);
    if (url.pathname === '/api/space' && response.ok) {
      const data = await response.json();
      return json({ ...data, space });
    }
    return response;
  }
};
