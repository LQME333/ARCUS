// Uploads over a raw socket: whole files, several at once, in Arcus steps, cut off, cancelled and very fast.
const net = require('net'), fs = require('fs'), crypto = require('crypto');
const kit = require('./kit.cjs');
const { TMP, check, sleep, until, port, openPorts, state, stubs, load, node } = kit;
(async () => {
  await openPorts('receive');
  const { HttpClient } = load('network/Http'), { Phase } = load('model/Protocol');
  const R = await node('recv', port.receive), staging = () => fs.existsSync(TMP + '/recv.staging') ? fs.readdirSync(TMP + '/recv.staging').length : 0;
  const open = async (files, extra = {}) => {
    const m = Object.fromEntries(files.map(([n, d], i) => ['f' + i, { id: 'f' + i, fileName: n, size: d.length, fileType: 'x/y' }]));
    return JSON.parse(Buffer.from(await HttpClient.post(R.peer, 'prepare-upload', JSON.stringify({ info: { alias: 'PC', version: '2.0', deviceType: 'desktop', fingerprint: 'pc', port: 1, protocol: 'http', download: false, arcusChat: true }, files: m, ...extra }))));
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
  const CL = d => `content-length: ${d.length}\r\n\r\n`;
  const same = (f, d) => f && fs.readFileSync(f.path).equals(d), last = () => R.log.at(-1)?.phase, idle = () => until(() => !R.files.active && staging() === 0);
  const big = crypto.randomBytes(3 * 1024 * 1024 + 11), small = Buffer.from('hola\r\n0\r\n\r\n'), none = Buffer.alloc(0);
  // parallel: big starts, small and empty finish first
  let s = await open([['big 名.bin', big], ['small.txt', small], ['empty', none]]);
  const kb = raw(s, 0), body = big;
  kb.write(kb.head + CL(big));
  kb.write(body.subarray(0, 1500003));
  await sleep(60);
  const ks = raw(s, 1);
  ks.write(ks.head + CL(small));
  ks.write(small);
  const c1 = await ks.done;
  const ke = raw(s, 2);
  ke.write(ke.head + CL(none));
  const c2 = await ke.done;
  const dup = raw(s, 0);
  dup.write(dup.head + CL(big));
  const c3 = await dup.done, mid = last();
  kb.write(body.subarray(1500003));
  const c4 = await kb.done;
  await idle();
  check(c1 === 200 && c2 === 200 && c4 === 200 && R.received.length === 3 && same(R.received[0], small) && same(R.received[1], none) && same(R.received[2], big), '3 files at once, small first, all identical: ' + [c1, c2, c4]);
  check(c3 === 409 && mid === Phase.Running && last() === Phase.Complete && R.log.at(-1).bytes === big.length + small.length, 'same file twice: 409 and no harm; progress counts the whole session');
  check(R.running.map(x => x[0]).join() === 'true,false', 'background task on once, off once');
  const D = Buffer.from('abcdef');
  // smuggling: refused before anything is written, the session goes on
  s = await open([['ok.txt', D]]);
  const codes = [];
  for (const h of ['content-length: 6\r\ntransfer-encoding: chunked\r\n\r\n', 'transfer-encoding: chunked\r\n\r\n', 'content-length: 6\r\ncontent-length: 6\r\n\r\n', 'content-length : 6\r\n\r\n', 'content-length: +6\r\n\r\n', 'content-length: 7\r\n\r\n']) {
    const k = raw(s, 0);
    k.write(k.head + h + 'abcdef');
    codes.push(await k.done);
  }
  {
    const k = raw(s, 0);
    k.write(k.head + CL(D) + 'abcdef');
    const c = await k.done;
    await idle();
    check(codes.every(z => z === 400) && c === 200, 'unclear or wrong lengths all 400: ' + codes + ', a correct one still works');
  }
  {
    const had = R.received.length;
    s = await open([['a', big], ['b', big]]);
    const k1 = raw(s, 0), k2 = raw(s, 1);
    for (const k of [k1, k2]) {
      k.write(k.head + CL(big));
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
      k.write(k.head + CL(big));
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
    k1.write(k1.head + CL(big));
    k1.write(body.subarray(0, 900000));
    await until(() => staging() === 1);
    const k = net.connect(port.receive, '127.0.0.1');
    let t = '';
    k.on('data', d => t += d);
    k.write(`POST /api/localsend/v2/cancel?sessionId=${s.sessionId} HTTP/1.1\r\nhost: x\r\n\r\n`);
    await idle();
    await sleep(20);
    check(t.includes('200') && last() === Phase.Cancelled, 'cancel from the sender');
    k1.destroy();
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
    k.write(k.head + CL(d));
    k.write(d);
    const c = await k.done;
    tp.execute = ex;
    await idle();
    check(c === 200 && same(R.received.at(-1), d) && calls <= 80, '60 MB into slow storage arrives, in few large writes: ' + calls);
    check(state.server?.receiveBufferSize === 256 * 1024, 'the system hands over 256 KB at a time, not 8');
  }
  R.http.stop();
})().then(kit.report, kit.crash);
