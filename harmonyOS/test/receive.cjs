// Uploads exactly as LocalSend 1.19 sends them, byte by byte over a raw socket: in pieces and several at once.
const http = require('http'), net = require('net'), fs = require('fs'), crypto = require('crypto');
const kit = require('./kit.cjs');
const { TMP, check, sleep, until, port, openPorts, state, stubs, load, info, node } = kit;
(async () => {
  await openPorts('receive');
  const { HttpClient } = load('network/Http'), { Phase, ROOT } = load('model/Protocol');
  const R = await node('recv', port.receive), staging = () => fs.existsSync(TMP + '/recv.staging') ? fs.readdirSync(TMP + '/recv.staging').length : 0;
  const open = async (files, extra = {}) => {
    const m = Object.fromEntries(files.map(([n, d], i) => ['f' + i, { id: 'f' + i, fileName: n, size: d.length, fileType: 'x/y' }]));
    return JSON.parse(Buffer.from(await HttpClient.post(R.peer, 'prepare-upload', JSON.stringify({ info: { alias: 'LS', version: '2.2', deviceModel: null, deviceType: 'desktop', fingerprint: 'F'.repeat(64), port: 53317, protocol: 'https', download: false }, files: m, ...extra }))));
  };
  const raw = (s, i) => {
    const k = net.connect(port.receive, '127.0.0.1');
    k.setNoDelay(true);
    let t = '';
    k.on('error', () => { });
    k.on('data', d => t += d);
    k.done = new Promise(z => k.on('close', () => z(Number(t.split(' ')[1]) || 0)));
    k.head = `POST /api/localsend/v2/upload?sessionId=${s.sessionId}&fileId=f${i}&token=${s.files['f' + i]} HTTP/1.1\r\naccept: */*\r\nhost: 127.0.0.1:${port.receive}\r\n`;
    return k;
  };
  const TE = 'transfer-encoding: chunked\r\n\r\n', enc = (d, n = 0x80000) => {
    const o = [];
    for (let i = 0; i < d.length; i += n) {
      const c = d.subarray(i, i + n);
      o.push(Buffer.from(c.length.toString(16) + '\r\n'), c, Buffer.from('\r\n'));
    }
    o.push(Buffer.from('0\r\n\r\n'));
    return Buffer.concat(o);
  };
  const same = (f, d) => f && fs.readFileSync(f.path).equals(d), last = () => R.log.at(-1)?.phase, idle = () => until(() => !R.files.active && staging() === 0);
  const big = crypto.randomBytes(3 * 1024 * 1024 + 11), small = Buffer.from('hola\r\n0\r\n\r\n'), none = Buffer.alloc(0);
  // parallel: big starts, small and empty finish first
  let s = await open([['big 名.bin', big], ['small.txt', small], ['empty', none]]);
  const kb = raw(s, 0), body = enc(big);
  kb.write(kb.head + TE);
  kb.write(body.subarray(0, 1500003));
  await sleep(60);
  const ks = raw(s, 1);
  ks.write(ks.head + TE);
  ks.write(enc(small));
  const c1 = await ks.done;
  const ke = raw(s, 2);
  ke.write(ke.head + TE + '0\r\n\r\n');
  const c2 = await ke.done;
  const dup = raw(s, 0);
  dup.write(dup.head + TE + '0\r\n\r\n');
  const c3 = await dup.done, mid = last();
  kb.write(body.subarray(1500003));
  const c4 = await kb.done;
  await idle();
  check(c1 === 200 && c2 === 200 && c4 === 200 && R.received.length === 3 && same(R.received[0], small) && same(R.received[1], none) && same(R.received[2], big), 'LocalSend upload: 3 files at once, small first, all identical: ' + [c1, c2, c4]);
  check(c3 === 409 && mid === Phase.Running && last() === Phase.Complete && R.log.at(-1).bytes === big.length + small.length, 'same file twice: 409 and no harm; progress counts the whole session');
  check(R.running.map(x => x[0]).join() === 'true,false', 'background task on once, off once');
  {
    const d = crypto.randomBytes(1300000);
    s = await open([['split.bin', d]]);
    const k = raw(s, 0), b = Buffer.concat([Buffer.from(k.head + TE), enc(d, 65537)]);
    let i = 0, n = 0;
    while (i < b.length) {
      const z = n < 400 ? 1 + n % 7 : 65530 + n % 9;
      k.write(b.subarray(i, i + z));
      i += z;
      if (++n % 5 === 0) await sleep(0);
    }
    check(await k.done === 200 && same(R.received.at(-1), d), 'over 1 MB split at awkward places');
    await idle();
  }
  {
    const d = Buffer.from('abcdef');
    s = await open([['ext.txt', d]]);
    const k = raw(s, 0);
    k.write(k.head + TE + '3;a=b\r\nabc\r\n003\r\ndef\r\n0\r\nX-T: 1\r\n\r\n');
    check(await k.done === 200 && same(R.received.at(-1), d), 'extension and trailer are skipped');
    await idle();
  }
  // bad bodies: failure, no file, no partial, free again
  const D = Buffer.from('abcdef');
  for (const [n, b] of [['too long', '3\r\nabc\r\n4\r\ndefg\r\n0\r\n\r\n'], ['too short', '3\r\nabc\r\n0\r\n\r\n'], ['bad size', '0x6\r\nabcdef\r\n0\r\n\r\n'], ['negative', '-6\r\nabcdef\r\n'], ['no CRLF after data', '6\r\nabcdefXX0\r\n\r\n'], ['bare LF', '6\nabcdef\n0\n\n'], ['huge size', 'fffffffff\r\nabcdef'], ['long size line', '6;' + 'x'.repeat(3000) + '\r\nabcdef\r\n0\r\n\r\n'], ['endless trailers', '6\r\nabcdef\r\n0\r\n' + 'a: b\r\n'.repeat(60) + '\r\n']]) {
    const had = R.received.length;
    s = await open([['bad.txt', D]]);
    const k = raw(s, 0);
    k.write(k.head + TE + b);
    const c = await k.done;
    await idle();
    check((c === 400 || c === 0) && R.received.length === had && last() === Phase.Failed && !R.files.active, n + ': refused (' + c + '), nothing left');
  }
  // smuggling: refused before anything is written, the session goes on
  s = await open([['ok.txt', D]]);
  const codes = [];
  for (const h of ['content-length: 6\r\n' + TE, 'transfer-encoding: chunked\r\n' + TE, 'transfer-encoding: gzip, chunked\r\n\r\n', 'transfer-encoding: identity\r\n\r\n', 'transfer-encoding: xchunked\r\n\r\n', 'transfer-encoding : chunked\r\n\r\n', 'content-length: 6\r\ncontent-length: 6\r\n\r\n', '\r\n']) {
    const k = raw(s, 0);
    k.write(k.head + h + '6\r\nabcdef\r\n0\r\n\r\n');
    codes.push(await k.done);
  }
  {
    const k = raw(s, 0);
    k.write(k.head + TE + '6\r\nabcdef\r\n0\r\n\r\n');
    const c = await k.done;
    await idle();
    check(codes.every(z => z === 400) && c === 200, 'smuggling variants all 400: ' + codes + ', a correct one still works');
  }
  {
    const had = R.received.length;
    s = await open([['a', big], ['b', big]]);
    const k1 = raw(s, 0), k2 = raw(s, 1);
    for (const k of [k1, k2]) {
      k.write(k.head + TE);
      k.write(body.subarray(0, 900000));
    }
    await until(() => staging() === 2);
    k1.destroy();
    await idle();
    check(R.received.length === had && last() === Phase.Failed && staging() === 0, 'sender vanishes: both partial files deleted, failed once');
    k2.destroy();
  }
  {
    s = await open([['a', big], ['b', big]]);
    const k1 = raw(s, 0), k2 = raw(s, 1);
    for (const k of [k1, k2]) {
      k.write(k.head + TE);
      k.write(body.subarray(0, 900000));
    }
    await until(() => staging() === 2);
    R.files.cancel(s.sessionId);
    await idle();
    check(last() === Phase.Cancelled && staging() === 0, 'cancel here with two uploads: cleaned');
    k1.destroy();
    k2.destroy();
  }
  {
    s = await open([['a', big], ['b', small]]);
    const k1 = raw(s, 0);
    k1.write(k1.head + TE);
    k1.write(body.subarray(0, 900000));
    await until(() => staging() === 1);
    const k = net.connect(port.receive, '127.0.0.1');
    let t = '';
    k.on('data', d => t += d);
    k.write(`POST /api/localsend/v2/cancel?sessionId=${s.sessionId} HTTP/1.1\r\nhost: x\r\n${TE}0\r\n\r\n`);
    await idle();
    await sleep(20);
    check(t.includes('200') && last() === Phase.Cancelled, 'cancel sent in pieces with an empty body');
    k1.destroy();
  }
  {
    const q = http.request({ port: port.receive, host: '127.0.0.1', method: 'POST', path: ROOT + 'register', headers: { 'Transfer-Encoding': 'chunked' } });
    const c = new Promise(z => q.on('response', x => { x.resume(); z(x.statusCode); }));
    q.end(JSON.stringify(info('q', 1)));
    const q2 = http.request({ port: port.receive, host: '127.0.0.1', method: 'POST', path: ROOT + 'register', headers: { 'Transfer-Encoding': 'chunked' } });
    q2.on('error', () => { });
    const c2 = new Promise(z => { q2.on('response', x => { x.resume(); z(x.statusCode); }); q2.on('close', () => z(0)); });
    q2.end('x'.repeat(80000));
    const both = [await c, await c2];
    check(both[0] === 200 && [413, 0].includes(both[1]), 'register in pieces works, over 64 KB refused: ' + both);
  }
  {
    s = await open([['cl1', big], ['cl2', small]]);
    const k1 = raw(s, 0), k2 = raw(s, 1);
    k1.write(k1.head + `content-length: ${big.length}\r\n\r\n`);
    k1.write(big.subarray(0, 100));
    await sleep(20);
    k2.write(k2.head + `content-length: ${small.length}\r\n\r\n`);
    k2.write(small);
    const z2 = await k2.done;
    k1.write(big.subarray(100));
    const z1 = await k1.done;
    await idle();
    check(z1 === 200 && z2 === 200 && same(R.received.at(-1), big) && same(R.received.at(-2), small), 'Content-Length uploads, also at once');
  }
  {
    const d = crypto.randomBytes(5 * 1024 * 1024), C = 4 * 1024 * 1024;
    s = await open([['arc', d], ['arc2', small]], { arcusChunked: true });
    const put = (i, off, part) => HttpClient.post(R.peer, `upload?sessionId=${s.sessionId}&fileId=f${i}&token=${s.files['f' + i]}&arcusOffset=${off}`, undefined).then(() => 200, z => z.status);
    const up = async (i, off, part) => {
      const c = await HttpClient.connect(R.peer, `upload?sessionId=${s.sessionId}&fileId=f${i}&token=${s.files['f' + i]}&arcusOffset=${off}`, part.length);
      await c.wire.send(new Uint8Array(part));
      return c.reply().then(() => 200, z => z.status).finally(() => c.wire.close());
    };
    const u1 = await up(0, 0, d.subarray(0, C)), wrong = await up(1, 0, small), st = JSON.parse(Buffer.from(await HttpClient.post(R.peer, `upload-status?sessionId=${s.sessionId}&fileId=f0&token=${s.files.f0}`))), u2 = await up(0, C, d.subarray(C)), u3 = await up(1, 0, small);
    await idle();
    check(u1 === 200 && wrong === 409 && st.offset === C && !st.complete && u2 === 200 && u3 === 200 && same(R.received.at(-2), d), 'Arcus steps: in order, status, other file 409 meanwhile');
  }
  {
    const d = Buffer.alloc(60 * 1024 * 1024, 'arcus');
    const tp = stubs['@kit.ArkTS'].taskpool, ex = tp.execute;
    let calls = 0;
    tp.execute = async (f, ...a) => {
      calls++;
      await sleep(40);
      return f(...a);
    };
    s = await open([['fast', d]]);
    const k = raw(s, 0);
    k.write(k.head + TE);
    k.write(enc(d));
    const c = await k.done;
    tp.execute = ex;
    await idle();
    check(c === 200 && same(R.received.at(-1), d) && calls <= 80, '60 MB into slow storage arrives, in few large writes: ' + calls);
    check(state.server?.receiveBufferSize === 256 * 1024, 'the system hands over 256 KB at a time, not 8');
  }
  R.http.stop();
})().then(kit.report, kit.crash);
