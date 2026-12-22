// LAN failure paths: peers that vanish, unreadable files, an unusable save folder, cancelled and partial transfers.
// Run: node test-failures.js
const path = require('path'), fs = require('fs'), http = require('http'), os = require('os'), crypto = require('crypto');
const { Lan } = require(process.argv[2] || './lan.js'), CHUNK = 4 * 1048576;
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'arcus-failures-'));
const ok = (n, c, x = '') => { console.log(c ? 'PASS' : 'FAIL', n, x); if (!c) process.exitCode = 1; };
const sleep = ms => new Promise(r => setTimeout(r, ms));
let uncaught = null; process.on('uncaughtException', e => { uncaught = e; });
const within = (p, ms) => Promise.race([p.then(v => ({ v }), e => ({ e })), sleep(ms).then(() => ({ hang: true }))]);
const peer = (lan, id, port) => lan.peers.set(id, { info: { alias: id, version: '2.0', fingerprint: id, port, protocol: 'http', deviceType: 'desktop' }, host: '127.0.0.1', lastSeen: Date.now() + 1e7 });
const listen = h => new Promise(r => { const s = http.createServer(h); s.listen(0, '127.0.0.1', () => r(s)); });
const post = (port, route, data) => fetch(`http://127.0.0.1:${port}/api/localsend/v2/${route}`, { method: 'POST', body: JSON.stringify(data) });
const info = { alias: 'S', arcusChat: true, version: '2.0', fingerprint: 'sender', port: 1, protocol: 'http', deviceType: 'mobile' };
(async () => {
  const file = path.join(dir, 'a.bin'); fs.writeFileSync(file, crypto.randomBytes(300000));
  const lan = new Lan({ alias: 'T', fingerprint: 'T-' + crypto.randomUUID(), port: 53431, saveDir: path.join(dir, 'in'), approve: async () => true });
  await lan.start();
  // 1. the peer dies in the middle of its reply
  const dying = await listen((q, r) => { q.resume(); r.writeHead(200, { 'Content-Length': 500 }); r.write('{'); setTimeout(() => r.destroy(), 50); });
  peer(lan, 'dying', dying.address().port);
  let r = await within(lan.send('dying', [file]), 4000);
  ok('1 peer dies mid-reply: send ends', !!r.e && !lan.sending, JSON.stringify({ hang: r.hang, e: r.e?.message, sending: lan.sending }));
  lan.sending = false;
  // 2. a file that cannot be read, to a peer that takes whole files
  const plain = await listen((q, res) => { let b = ''; q.on('data', c => { b += c; }); q.on('end', () => { if (q.url.includes('prepare')) res.end(JSON.stringify({ sessionId: 's', files: Object.fromEntries(Object.keys(JSON.parse(b).files).map(k => [k, 't'])) })); else res.end(); }); });
  peer(lan, 'plain', plain.address().port);
  const locked = path.join(dir, 'locked.bin'); fs.writeFileSync(locked, 'x'.repeat(1000)); fs.chmodSync(locked, 0);
  r = await within(lan.send('plain', [locked]), 4000);
  ok('2 unreadable file: error, no crash', !!r.e && !uncaught, JSON.stringify({ hang: r.hang, e: r.e?.code || r.e?.message, uncaught: uncaught?.code }));
  uncaught = null; lan.sending = false;
  // 3. only some files accepted: only those count as sent
  const some = await listen((q, res) => { q.resume(); q.on('end', () => res.end(q.url.includes('prepare') ? JSON.stringify({ sessionId: 's', files: { f2: 't' } }) : '')); });
  peer(lan, 'some', some.address().port);
  const second = path.join(dir, 'b.bin'); fs.writeFileSync(second, 'b');
  r = await within(lan.send('some', [file, second]), 4000);
  ok('3 partial acceptance reports only accepted files', r.v?.map(f => f.name).join() === 'b.bin', JSON.stringify(r.v?.map(f => f.name)));
  // 4. a failure part way tells which files did arrive
  let ups = 0;
  const half = await listen((q, res) => { let b = ''; q.on('data', c => { b += c; }); q.on('end', () => { if (q.url.includes('prepare')) res.end(JSON.stringify({ sessionId: 's', files: { f1: 't', f2: 't' } })); else if (q.url.includes('upload') && ++ups === 2) { res.writeHead(500); res.end(); } else res.end(); }); });
  peer(lan, 'half', half.address().port);
  r = await within(lan.send('half', [second, file]), 4000);
  ok('4 failure part way lists what arrived', r.e?.sent?.map(f => f.name).join() === 'b.bin', JSON.stringify(r.e?.sent));
  // 5. save folder unusable: the session must end, not stay busy for ever
  fs.writeFileSync(path.join(dir, 'notafolder'), ''); lan.saveDir = path.join(dir, 'notafolder');
  let prog = null; lan.on('progress', p => { prog = p; });
  let o = await (await post(53431, 'prepare-upload', { info, files: { a: { id: 'a', fileName: 'a.txt', size: 3 } } })).json();
  const up = await fetch(`http://127.0.0.1:53431/api/localsend/v2/upload?sessionId=${o.sessionId}&fileId=a&token=${o.files.a}`, { method: 'POST', body: 'abc' });
  ok('5 save folder unusable: file free again', up.status === 400 && ![...lan.offer.files.values()].some(f => f.busy), 'status ' + up.status + ' busy ' + [...lan.offer.files.values()].map(f => f.busy));
  lan.saveDir = path.join(dir, 'in');
  const retry = await fetch(`http://127.0.0.1:53431/api/localsend/v2/upload?sessionId=${o.sessionId}&fileId=a&token=${o.files.a}`, { method: 'POST', body: 'abc' });
  ok('5b folder usable again: the same file is accepted', retry.status === 200 && fs.readFileSync(path.join(dir, 'in', 'a.txt'), 'utf8') === 'abc', 'status ' + retry.status);
  // 5c. the partial file disappears between two pieces: it starts again, never a file without its beginning
  const whole = crypto.randomBytes(9 * 1048576); lan.offer = null;
  o = await (await post(53431, 'prepare-upload', { info, arcusChunked: true, files: { b: { id: 'b', fileName: 'b.bin', size: whole.length } } })).json();
  const at = `sessionId=${o.sessionId}&fileId=b&token=${o.files.b}`; let offset = 0, removed = false; const steps = [];
  for (let i = 0; i < 12 && offset < whole.length; i++) {
    const u = await fetch(`http://127.0.0.1:53431/api/localsend/v2/upload?${at}&arcusOffset=${offset}`, { method: 'POST', body: whole.subarray(offset, offset + (o.arcusChunk || CHUNK)) }); steps.push(u.status);
    if (!removed) { removed = true; for (const f of fs.readdirSync(lan.saveDir)) if (f.endsWith('.part')) fs.unlinkSync(path.join(lan.saveDir, f)); }
    const s = await (await fetch(`http://127.0.0.1:53431/api/localsend/v2/upload-status?${at}`, { method: 'POST' })).json(); offset = s.offset;
  }
  ok('5c partial file deleted meanwhile: complete in the end', fs.existsSync(path.join(dir, 'in', 'b.bin')) && fs.readFileSync(path.join(dir, 'in', 'b.bin')).equals(whole), steps.join());
  await post(53431, 'cancel?sessionId=' + o.sessionId, {}); lan.offer = null;
  // 6. the sender goes away while the user is deciding
  let withdrawn = false; lan.on('withdrawn', () => { withdrawn = true; });
  lan.approve = () => new Promise(() => {});
  const c = new AbortController();
  const waiting = fetch('http://127.0.0.1:53431/api/localsend/v2/prepare-upload', { method: 'POST', signal: c.signal, body: JSON.stringify({ info, files: { a: { id: 'a', fileName: 'a.txt', size: 3 } } }) }).catch(() => {});
  await sleep(300); const had = !!lan.offer; c.abort(); await waiting; await sleep(300);
  ok('6 sender leaves while deciding: offer withdrawn', had && !lan.offer && withdrawn, JSON.stringify({ had, still: !!lan.offer, withdrawn }));
  lan.offer = null; lan.approve = async () => true;
  // 7. cancelled mid-file on Windows (an open file cannot be deleted): no .part is left
  const real = fs.unlinkSync; let openBusy = true;
  fs.unlinkSync = f => { if (openBusy && /\.part$/.test(f)) throw Object.assign(new Error('EBUSY'), { code: 'EBUSY' }); return real(f); };
  o = await (await post(53431, 'prepare-upload', { info, arcusChunked: true, files: { a: { id: 'a', fileName: 'big.bin', size: 9 * 1048576 } } })).json();
  const q = `sessionId=${o.sessionId}&fileId=a&token=${o.files.a}`;
  await fetch(`http://127.0.0.1:53431/api/localsend/v2/upload?${q}&arcusOffset=0`, { method: 'POST', body: Buffer.alloc(4 * 1048576) });
  const req = http.request({ host: '127.0.0.1', port: 53431, method: 'POST', path: `/api/localsend/v2/upload?${q}&arcusOffset=4194304`, headers: { 'Content-Length': 4194304 } }); req.on('error', () => {});
  req.write(Buffer.alloc(1048576)); await sleep(200);
  await post(53431, 'cancel?sessionId=' + o.sessionId, {}); openBusy = false; req.destroy(); await sleep(400);
  const left = fs.readdirSync(path.join(dir, 'in')).filter(f => f.endsWith('.part'));
  ok('7 cancelled mid-file: no .part left', left.length === 0, left.join()); fs.unlinkSync = real; for (const f of left) real(path.join(dir, 'in', f));
  // 8. quitting while receiving leaves no .part, and old ones from a crash are removed at start
  o = await (await post(53431, 'prepare-upload', { info, arcusChunked: true, files: { a: { id: 'a', fileName: 'big.bin', size: 9 * 1048576 } } })).json();
  await fetch(`http://127.0.0.1:53431/api/localsend/v2/upload?sessionId=${o.sessionId}&fileId=a&token=${o.files.a}&arcusOffset=0`, { method: 'POST', body: Buffer.alloc(4 * 1048576) });
  lan.stop(); 
  ok('8 stop while receiving: no .part left', !fs.readdirSync(path.join(dir, 'in')).some(f => f.endsWith('.part')), fs.readdirSync(path.join(dir, 'in')).join());
  // 9. a network card that goes away and comes back joins the discovery group again
  const ni = os.networkInterfaces; const nets = ni();
  const l2 = new Lan({ alias: 'T2', fingerprint: 'T2', port: 53432, saveDir: dir }); await l2.start();
  const before = [...l2.joined]; os.networkInterfaces = () => ({}); l2.joinGroups(); l2.announce(); const gone = [...l2.joined].filter(a => before.includes(a) && a !== 'default');
  os.networkInterfaces = ni; let joins = 0; const am = l2.udp.addMembership.bind(l2.udp); l2.udp.addMembership = (...a) => { joins++; return am(...a); };
  l2.joinGroups(); ok('9 returning network card rejoins', gone.length === 0 && (before[0] === 'default' || joins >= before.length), JSON.stringify({ before: before.length, joins }));
  l2.stop();
  fs.chmodSync(locked, 0o600); fs.rmSync(dir, { recursive: true, force: true }); process.exit();
})().catch(e => { console.log('FAIL stopped by', e); process.exit(1); });
