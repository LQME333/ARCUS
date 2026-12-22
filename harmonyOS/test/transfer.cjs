// Sending and receiving between two Arcus devices, and replies of other servers.
const http = require('http'), net = require('net'), fs = require('fs'), crypto = require('crypto');
const kit = require('./kit.cjs');
const { TMP, check, until, sha, port, openPorts, load, P, io, info, node, sampleFiles } = kit;
(async () => {
  await openPorts('a', 'b', 'c', 'd', 'nobody');
  const { HttpClient } = load('network/Http'), { Phase } = load('model/Protocol');
  const ok = phase => phase === Phase.Complete, set = sampleFiles();
  const a = await node('a', port.a), b = await node('b', port.b);
  // LAN transfer, end to end over TCP
  check(ok(await a.files.send(set, b.peer)), 'send: 0-byte, 10 MB and odd names complete');
  check(b.received.length === 3 && b.received.every((f, i) => sha(f.path) === sha(P(set[i]))), 'receive: 3 files, identical content');
  check(ok(await a.files.send([set[2]], b.peer)) && b.received[3].name === 'small (1).txt', 'receive: same name gets (1)');
  b.accept = false;
  let r = await a.files.send([set[2]], b.peer);
  check(!ok(r) && a.log.at(-1).phase === Phase.Rejected, 'reject: sender sees Rejected');
  b.accept = null;
  let p = a.files.send([set[2]], b.peer);
  await until(() => b.offer);
  check(a.running.at(-1)?.[0] === true && !a.log.at(-1).bytes && a.log.at(-1).phase === Phase.Waiting, 'background task is on while the other device decides');
  const c = await node('c', port.c);
  r = await c.files.send([set[2]], b.peer);
  check(!ok(r) && c.log.at(-1).phase === Phase.Busy, 'two senders at once: the second sees Busy');
  a.files.cancel(a.log.at(-1).id);
  await p;
  await until(() => !b.files.active);
  check(a.log.at(-1).phase === Phase.Cancelled && !b.offer && !b.files.active && !a.files.active, 'cancel while waiting frees both sides');
  check(a.running.at(-1)[0] === false, 'background task is off after cancelling');
  b.accept = true;
  io.full = true;
  r = await a.files.send([set[1]], b.peer);
  io.full = false;
  check(!ok(r) && !b.files.active && a.log.at(-1).phase === Phase.Failed && fs.readdirSync(TMP + '/b.staging').length === 0, 'disk full: Failed, no partial file, both sides free');
  check(ok(await a.files.send([set[2]], b.peer)), 'next transfer works after the disk-full one');
  const gone = { info: info('gone', port.nobody), host: '127.0.0.1', online: true };
  r = await a.files.send([set[2]], gone);
  check(!ok(r) && a.log.at(-1).phase === Phase.Failed && !a.files.active, 'peer vanished: Failed, not stuck');
  {
    const d = await node('d', port.d);
    const boot = { info: info('x', 1), files: { f1: { id: 'f1', fileName: 'last.txt', size: 3, fileType: 'text/plain' } } };
    const orig = load('network/Http').HttpStream.prototype.respond;
    const pr = JSON.parse(Buffer.from(await HttpClient.post(d.peer, 'prepare-upload', JSON.stringify(boot))));
    load('network/Http').HttpStream.prototype.respond = async () => { throw Error('gone'); };
    await HttpClient.post(d.peer, `upload?sessionId=${pr.sessionId}&fileId=f1&token=${pr.files.f1}`, 'abc', 1000).catch(() => { });
    await until(() => !d.files.active);
    load('network/Http').HttpStream.prototype.respond = orig;
    check(d.received.length === 1 && d.log.at(-1).phase === Phase.Complete, 'all files saved but the last answer lost: shown as complete');
    d.http.stop();
  }
})().then(kit.report, kit.crash);
