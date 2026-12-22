'use strict';
// Conversation history with nearby and web devices, private to this user account.
// One JSON file in the app's data folder; attachments in files/<sha256(peer)>/<message>/<name>.
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');

const LIMIT = 2000; // messages kept per conversation
const digest = text => crypto.createHash('sha256').update(text).digest('hex');
const kind = name => /\.(jpe?g|jpe|jfif|png|gif|webp|bmp|heic|heif|avif|tiff?)$/i.test(name) ? 'image' : /\.(mp4|mov|m4v|mkv|webm|3gp|avi)$/i.test(name) ? 'video' : 'file';
// MIME type by file name, so receivers (the Mac in particular) show photos and videos as such.
const MIME = { jpg: 'image/jpeg', jpeg: 'image/jpeg', jpe: 'image/jpeg', jfif: 'image/jpeg', png: 'image/png', gif: 'image/gif', webp: 'image/webp',
  bmp: 'image/bmp', heic: 'image/heic', heif: 'image/heif', avif: 'image/avif', tif: 'image/tiff', tiff: 'image/tiff',
  mp4: 'video/mp4', m4v: 'video/x-m4v', mov: 'video/quicktime', mkv: 'video/x-matroska', webm: 'video/webm', '3gp': 'video/3gpp', avi: 'video/x-msvideo',
  mp3: 'audio/mpeg', m4a: 'audio/mp4', aac: 'audio/aac', wav: 'audio/wav', flac: 'audio/flac', ogg: 'audio/ogg', opus: 'audio/opus',
  pdf: 'application/pdf', txt: 'text/plain', zip: 'application/zip' };
const mime = name => MIME[(/\.([^.]+)$/.exec(name) || [])[1]?.toLowerCase()] || 'application/octet-stream';

/**
 * A file name that is safe to create in a folder of this computer: never a path (a name from another device or the
 * web service cannot leave the folder), no control characters, and on Windows none of the characters, endings and
 * device names it refuses (Mac and Android names such as "What?.pdf" or "a:b.txt" are allowed there).
 */
// Controls, and the marks that reverse text direction (they can disguise "exe.jpg"); joiners inside emoji are fine.
const CONTROL = /[\u0000-\u001f\u007f-\u009f\u202a-\u202e\u2066-\u2069]/g;
/** Shortens a name to `limit` UTF-8 bytes, keeping its extension. */
function shorten(s, limit) {
  if (Buffer.byteLength(s) <= limit) return s;
  const ext = /\.[^.]{1,16}$/.exec(s)?.[0] || '';
  const stem = [...s.slice(0, s.length - ext.length)];
  while (stem.length && Buffer.byteLength(stem.join('') + ext) > limit) stem.pop();
  return (stem.join('') || 'file') + ext;
}
/** The name announced to other devices: every Arcus app and the web service accept up to 220 bytes without controls. */
const wireName = name => shorten(name.replace(/[\\/]/g, '_').replace(CONTROL, '_'), 220);
const RESERVED = /^(con|prn|aux|nul|com[0-9¹²³]|lpt[0-9¹²³]|conin\$|conout\$)(\..*)?$/i;
function safeName(name, platform = process.platform) {
  let s = String(name ?? '').replace(/[\\/]/g, '_').replace(CONTROL, '_');
  if (platform === 'win32') {
    s = s.replace(/[<>:"|?*]/g, '_').replace(/[. ]+$/, '');
    if (RESERVED.test(s)) s = '_' + s;
  }
  if (!s.trim() || s === '.' || s === '..') s = 'file';
  // Leave room for " (2)" and similar within the usual 255-byte limit, keeping the extension.
  return shorten(s, 240);
}

class Chats {
  constructor(dir) {
    this.dir = dir;
    this.file = path.join(dir, 'chats.json');
    this.root = path.join(dir, 'files');
    let data = {};
    try { data = JSON.parse(fs.readFileSync(this.file, 'utf8')); } catch {}
    this.contacts = data.contacts && typeof data.contacts === 'object' ? data.contacts : {};
    this.messages = data.messages && typeof data.messages === 'object' ? data.messages : {};
    this.unread = new Set(Array.isArray(data.unread) ? data.unread : []);
    this.types = data.types && typeof data.types === 'object' ? data.types : {}; // device icon for offline contacts
  }

  save() {
    clearTimeout(this.timer);
    this.timer = setTimeout(() => this.flush(), 300);
  }

  flush() {
    clearTimeout(this.timer);
    const tmp = this.file + '.' + process.pid + '.tmp';
    try {
      fs.mkdirSync(this.dir, { recursive: true });
      fs.writeFileSync(tmp, JSON.stringify({ contacts: this.contacts, types: this.types, messages: this.messages, unread: [...this.unread] }));
      fs.renameSync(tmp, this.file);
    } catch {
      // Full disk, or an antivirus holding the file for a moment (Windows): keep the messages and save them later.
      try { fs.unlinkSync(tmp); } catch {}
      this.timer = setTimeout(() => this.flush(), 5000);
    }
  }

  /** Where an attachment of a message is kept. */
  attachment(peer, id, name) {
    const dir = path.join(this.root, digest(peer), safeName(id));
    fs.mkdirSync(dir, { recursive: true });
    return path.join(dir, safeName(name));
  }

  /** Adds a message unless one with the same id and direction exists; returns whether it was new. */
  add(peer, name, message) {
    const list = this.messages[peer] ||= [];
    if (list.some(m => m.id === message.id && m.out === message.out)) return false;
    list.push({ date: Date.now(), ...message });
    if (list.length > LIMIT) list.splice(0, list.length - LIMIT);
    if (name) this.contacts[peer] = name;
    this.save();
    return true;
  }

  update(peer, id, changes) {
    const m = this.messages[peer]?.find(x => x.id === id);
    if (m) { Object.assign(m, changes); this.save(); }
    return m;
  }

  remember(peer, name) { if (name && this.contacts[peer] !== name) { this.contacts[peer] = name; this.save(); } }
  list(peer) { return this.messages[peer] || []; }
  find(peer, id) { return this.list(peer).find(m => m.id === id); }

  markUnread(peer) { if (!this.unread.has(peer)) { this.unread.add(peer); this.save(); } }
  markRead(peer) { if (this.unread.delete(peer)) this.save(); }

  /** Deletes the conversation and the attachment copies kept for it. */
  clear(peer, forget = false) {
    delete this.messages[peer];
    this.unread.delete(peer);
    if (forget) { delete this.contacts[peer]; delete this.types[peer]; }
    fs.rmSync(path.join(this.root, digest(peer)), { recursive: true, force: true });
    this.save();
  }
}

module.exports = { Chats, kind, mime, safeName, wireName, CONTROL };
