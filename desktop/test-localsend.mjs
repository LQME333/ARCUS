// Interoperability with the official LocalSend (protocol 2.x, https with self-signed certificates on both sides), against a small
// server that answers like it. Run: node test-localsend.mjs
import assert from 'node:assert/strict'; import crypto from 'node:crypto'; import fs from 'node:fs'; import https from 'node:https'; import net from 'node:net'; import path from 'node:path';
import { tmpdir } from 'node:os'; import { execFileSync } from 'node:child_process'; import { createRequire } from 'node:module';
const require = createRequire(import.meta.url), { Lan } = require(process.argv[2] || './lan.js');
const dir = fs.mkdtempSync(path.join(tmpdir(), 'arcus-localsend-')), at = n => path.join(dir, n);
execFileSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', at('key'), '-out', at('cert'), '-days', '30', '-subj', '/CN=LocalSend User'], { stdio: 'ignore' });
const cert = fs.readFileSync(at('cert')), pin = crypto.createHash('sha256').update(new crypto.X509Certificate(cert).raw).digest('hex').toUpperCase();
let mode = 'all', registered; const seen = [], got = {};
// Like LocalSend 1.19: a client certificate is required, whoever signed it.
const clients = new Set();
const server = https.createServer({ key: fs.readFileSync(at('key')), cert, requestCert: true, rejectUnauthorized: false }, (q, r) => {
  const client = q.socket.getPeerCertificate(); if (!client.raw) return q.socket.destroy();
  assert.equal(client.subject.CN, 'Arcus'); clients.add(client.fingerprint256);
  const chunks = []; q.on('data', c => chunks.push(c)); q.on('end', () => {
    const body = Buffer.concat(chunks), url = new URL(q.url, 'https://x'), route = url.pathname.split('/').pop(); seen.push(route);
    const json = v => { r.setHeader('Content-Type', 'application/json'); r.end(JSON.stringify(v)); };
    if (route === 'register') { registered = JSON.parse(body).fingerprint; return json({ alias: 'Teléfono', version: '2.1', deviceModel: null, deviceType: null, fingerprint: 'ignored', download: false }); }
    if (route === 'prepare-upload') {
      const { info, files } = JSON.parse(body), ids = Object.values(files);
      if (info.fingerprint.toUpperCase() !== client.fingerprint256.replaceAll(':', '') || info.fingerprint !== info.fingerprint.toUpperCase()) { r.writeHead(403); return r.end('{"message":"Fingerprint does not match the client certificate"}'); }
      got.names = ids.map(f => f.fileName);
      if (mode === 'none') { r.writeHead(204); return r.end(); }
      if (mode === 'pin') { r.writeHead(401); return r.end('{"message":"PIN required"}'); }
      return json({ sessionId: 's', files: Object.fromEntries((mode === 'some' ? ids.slice(1) : ids).map(f => [f.id, 't' + f.id])) });
    }
    if (route === 'upload') got[url.searchParams.get('fileId')] = body;
    r.end();
  });
});
await new Promise(r => server.listen(0, '127.0.0.1', r)); const port = server.address().port;
const lan = new Lan({ alias: 'PC', fingerprint: 'pc-' + crypto.randomUUID(), port: 53471, saveDir: at('in'), identityFile: at('identity.pem'), approve: async () => true });
const announce = (fingerprint, extra = {}) => lan.discovered(Buffer.from(JSON.stringify({ alias: 'Teléfono', version: '2.1', deviceModel: 'Pixel', deviceType: 'mobile', fingerprint, port, protocol: 'https', download: true, announce: true, ...extra })), { address: '127.0.0.1' });
const until = async f => { for (let i = 0; i < 60 && !f(); i++) await new Promise(r => setTimeout(r, 50)); assert.ok(f()); };
try {
  await lan.start();
  // Discovery: https and 2.1 are accepted; a register reply without port, protocol or model changes nothing.
  announce(pin); await until(() => seen.includes('register')); await new Promise(r => setTimeout(r, 200));
  const peer = lan.peers.get(pin); assert.deepEqual([peer.info.protocol, peer.info.port, lan.list().filter(p => p.host === '127.0.0.1').length], ['https', port, 1]);
  assert.ok(!lan.peers.has('ignored')); assert.equal(registered, lan.fingerprint); // the usual id: with the certificate's, LocalSend lists this computer twice
  for (const bad of [{ version: '1.0' }, { version: '3.0' }, { version: '20' }, { protocol: 'ftp' }]) { announce('bad', bad); assert.ok(!lan.peers.has('bad'), JSON.stringify(bad)); }

  const big = crypto.randomBytes(9 * 1048576 + 5); fs.writeFileSync(at('grande.bin'), big); fs.writeFileSync(at('👨‍👩‍👧 ñ.txt'), 'hola'); fs.writeFileSync(at('empty'), '');
  let last; let sent = await lan.send(pin, [at('grande.bin'), at('👨‍👩‍👧 ñ.txt'), at('empty')], p => { last = p; });
  assert.equal(sent.length, 3); assert.ok(last.done && got.f1.equals(big) && got.f2.toString() === 'hola' && got.f3.length === 0);
  mode = 'some'; sent = await lan.send(pin, [at('grande.bin'), at('empty')]); assert.deepEqual(sent.map(f => f.name), ['empty']);
  mode = 'none'; assert.deepEqual(await lan.send(pin, [at('empty')]), []); assert.equal(lan.sending, false);
  mode = 'pin'; await assert.rejects(lan.send(pin, [at('empty')]), e => e.status === 401);
  mode = 'all'; const long = '长'.repeat(80) + '.jpeg'; fs.writeFileSync(at(long), 'x'); await lan.send(pin, [at(long)]);
  assert.ok(Buffer.byteLength(got.names[0]) <= 220 && got.names[0].endsWith('.jpeg'));

  // This computer's certificate: valid, private, the same next time, new if damaged, different on each installation.
  const pem = fs.readFileSync(at('identity.pem'), 'utf8'); assert.equal(fs.statSync(at('identity.pem')).mode & 0o777, 0o600); assert.equal(clients.size, 1);
  const own = new crypto.X509Certificate(pem.slice(pem.indexOf('-----BEGIN CERT'))); assert.ok(own.verify(own.publicKey));
  assert.match(execFileSync('openssl', ['verify', '-CAfile', at('identity.pem'), at('identity.pem')], { encoding: 'utf8' }), /OK/);
  const { identity } = require('./identity.js');
  assert.equal((await identity(at('identity.pem'))).cert, own.toString()); assert.notEqual((await identity()).cert, own.toString());
  fs.writeFileSync(at('identity.pem'), pem.slice(0, 200)); const renewed = await identity(at('identity.pem'));
  assert.notEqual(renewed.cert, own.toString()); assert.equal((await identity(at('identity.pem'))).cert, renewed.cert);

  // Another device answers at that address: nothing at all is sent to it.
  const wrong = 'AB'.repeat(32), before = seen.length; lan.peers.set(wrong, { ...peer, info: { ...peer.info, fingerprint: wrong } });
  await assert.rejects(lan.send(wrong, [at('empty')]), e => e.code === 'secure_failed'); assert.equal(seen.length, before); assert.equal(lan.sending, false);
  // A server that accepts and never completes the handshake, and one that does not speak TLS, both end.
  const plain = (await import('node:http')).createServer((q, r) => r.end()); await new Promise(r => plain.listen(0, '127.0.0.1', r));
  lan.peers.set('plain', { ...peer, info: { ...peer.info, fingerprint: 'plain', port: plain.address().port } });
  await assert.rejects(lan.send('plain', [at('empty')]), e => e.code === 'secure_failed'); plain.close();
  // Nobody listening is an ordinary "cannot reach it"; a refused identity is not "the user declined".
  lan.peers.set('closed', { ...peer, info: { ...peer.info, port: 1 } }); await assert.rejects(lan.send('closed', [at('empty')]), e => e.code === 'unreachable');
  lan.senderIdentity = async () => lan.identity(); await assert.rejects(lan.send(pin, [at('empty')]), e => e.status === 403 && e.code === 'secure_failed'); delete lan.senderIdentity;

  // Its own certificate is this computer itself; over http it keeps its usual id.
  const mine = own.fingerprint256.replaceAll(':', ''); assert.equal(lan.identity().fingerprint, lan.fingerprint); assert.notEqual(mine, lan.fingerprint);
  for (const f of [mine, mine.toLowerCase()]) { announce(f, { announce: false }); assert.ok(!lan.peers.has(f)); }
  // A device known with https is not replaced by one without it, in any letter case, until it has been quiet for a minute.
  const http = { protocol: 'http', port: 9, announce: false };
  announce(pin, http); announce(pin.toLowerCase(), http); assert.equal(lan.peers.get(pin).info.protocol, 'https'); assert.ok(!lan.peers.has(pin.toLowerCase()));
  await fetch(`http://127.0.0.1:${lan.port}/api/localsend/v2/register`, { method: 'POST', body: JSON.stringify({ ...peer.info, ...http }) }); assert.equal(lan.peers.get(pin).info.protocol, 'https');
  lan.peers.delete(pin); announce(pin, http); assert.ok(!lan.peers.has(pin));
  const clock = Date.now; Date.now = () => clock() + 61000; announce(pin, http); Date.now = clock; assert.equal(lan.peers.get(pin).info.protocol, 'http');

  // LocalSend as the sender: its info says 2.1 and https; names with joiners pass, reversed text and paths do not.
  const offer = async name => (await fetch(`http://127.0.0.1:${lan.port}/api/localsend/v2/prepare-upload`, { method: 'POST', body: JSON.stringify({ info: { alias: 'T', version: '2.1', deviceModel: null, deviceType: null, fingerprint: pin, port, protocol: 'https', download: false }, files: { a: { id: 'a', fileName: name, size: 2, fileType: 'text/plain', sha256: null, preview: null } } }) }));
  let r = await offer('👩‍💻️.txt'); assert.equal(r.status, 200); const s = await r.json();
  r = await fetch(`http://127.0.0.1:${lan.port}/api/localsend/v2/upload?sessionId=${s.sessionId}&fileId=a&token=${s.files.a}`, { method: 'POST', body: 'ok' });
  assert.equal(r.status, 200); assert.equal(fs.readFileSync(path.join(at('in'), '👩‍💻️.txt'), 'utf8'), 'ok');
  for (const name of ['a\u202egpj.exe', 'a\u2066b', 'folder/a.txt', '..', 'a\u0085b']) assert.equal((await offer(name)).status, 400, JSON.stringify(name));
  // Its uploads as LocalSend 1.19 writes them: chunked, without a length, several files at the same time.
  lan.offer = null; const inbox = at('in'), parts = () => fs.readdirSync(inbox).filter(f => f.endsWith('.part')), wait = ms => new Promise(r => setTimeout(r, ms));
  const session = async sizes => { const r = await fetch(`http://127.0.0.1:${lan.port}/api/localsend/v2/prepare-upload`, { method: 'POST', body: JSON.stringify({ info: { alias: 'T', version: '2.1', fingerprint: 'sender', port, protocol: 'https' }, files: Object.fromEntries(Object.entries(sizes).map(([n, size]) => [n, { id: n, fileName: n, size, fileType: 'x' }])) }) }); assert.equal(r.status, 200); return r.json(); };
  const raw = (s, id, headers = 'transfer-encoding: chunked') => {
    const c = net.connect(lan.port, '127.0.0.1'); let text = ''; c.on('data', d => { text += d; }); c.on('error', () => {});
    c.write(`POST /api/localsend/v2/upload?sessionId=${s.sessionId}&fileId=${id}&token=${s.files[id]} HTTP/1.1\r\naccept: */*\r\nhost: 127.0.0.1:${lan.port}\r\n${headers}\r\n\r\n`);
    return { c, status: new Promise(r => c.once('close', () => r(Number(text.split(' ')[1]) || 0))) };
  };
  const chunk = b => Buffer.concat([Buffer.from(b.length.toString(16) + '\r\n'), b, Buffer.from('\r\n')]), end = Buffer.from('0\r\n\r\n');
  const large = crypto.randomBytes(1300001), coded = Buffer.concat([chunk(large.subarray(0, 524288)), chunk(large.subarray(524288, 1048576)), chunk(large.subarray(1048576)), end]);
  const finished = []; lan.on('progress', p => { if (p.finished) finished.push(p.completed); });
  let u = await session({ 'large.bin': large.length, 'small.txt': 5, 'none.txt': 0 });
  const first = raw(u, 'large.bin'); let sentTo = 0;
  for (const cut of [1, 3, 9, 524290, 524296, 524297]) { first.c.write(coded.subarray(sentTo, cut)); sentTo = cut; await wait(15); } // split inside sizes and line ends
  const small = raw(u, 'small.txt'), none = raw(u, 'none.txt'); small.c.write(Buffer.concat([chunk(Buffer.from('small')), end])); none.c.write(end);
  assert.deepEqual([await small.status, await none.status], [200, 200]); assert.ok(lan.offer && finished.length === 0 && parts().length === 1);
  const twice = raw(u, 'large.bin'); twice.c.write(end); assert.equal(await twice.status, 409);
  first.c.write(coded.subarray(sentTo)); assert.equal(await first.status, 200);
  assert.ok(fs.readFileSync(path.join(inbox, 'large.bin')).equals(large) && fs.readFileSync(path.join(inbox, 'small.txt'), 'utf8') === 'small' && fs.statSync(path.join(inbox, 'none.txt')).size === 0);
  assert.deepEqual(finished, [true]); assert.equal(lan.offer, null);
  // Too long, too short, two ways to say the length, other codings, bad chunks, a sender that vanishes: never saved, never left behind.
  u = await session({ bad: 5, other: 9 }); const body5 = Buffer.concat([chunk(Buffer.from('12345')), end]);
  for (const [what, headers, data, close] of [
    ['too long', undefined, Buffer.concat([chunk(Buffer.from('123456')), end])], ['too short', undefined, Buffer.concat([chunk(Buffer.from('1234')), end])],
    ['length and chunked', 'content-length: 5\r\ntransfer-encoding: chunked', body5], ['chunked twice', 'transfer-encoding: chunked\r\ntransfer-encoding: chunked', body5],
    ['gzip', 'transfer-encoding: gzip, chunked', body5], ['identity', 'transfer-encoding: identity', body5],
    ['bad size', undefined, Buffer.from('zz\r\n12345\r\n0\r\n\r\n')], ['bad line end', undefined, Buffer.from('5\r\n12345XX0\r\n\r\n')], ['vanishes', undefined, Buffer.from('5\r\n123'), true]]) {
    const x = raw(u, 'bad', headers); x.c.write(data); if (close) { await wait(50); x.c.destroy(); }
    assert.notEqual(await Promise.race([x.status, wait(3000).then(() => 'hang')]), 200, what); await wait(30);
    assert.ok(!fs.existsSync(path.join(inbox, 'bad')) && parts().length === 0 && lan.offer && !lan.offer.files.get('bad').busy, what);
  }
  // Cancelled while two files come in: both partial files go.
  const one = raw(u, 'bad'), two = raw(u, 'other'); one.c.write(Buffer.from('5\r\n12')); two.c.write(Buffer.from('9\r\n12')); await wait(80); assert.equal(parts().length, 2);
  await fetch(`http://127.0.0.1:${lan.port}/api/localsend/v2/cancel?sessionId=${u.sessionId}`, { method: 'POST' }); one.c.destroy(); two.c.destroy(); await wait(80);
  assert.equal(parts().length, 0); assert.deepEqual(finished, [true, false]);
  console.log('PASS LocalSend 2.x over https: client certificate, discovery, files, some/none taken, PIN, long names, wrong certificate, receiving chunked files in parallel');
} finally { lan.stop(); server.closeAllConnections(); server.close(); fs.rmSync(dir, { recursive: true, force: true }); }
process.exit();
