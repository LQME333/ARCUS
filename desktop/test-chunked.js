const { Lan } = require('./lan.js');
const fs = require('fs'), path = require('path'), crypto = require('crypto');
const dir = fs.mkdtempSync(path.join(require('os').tmpdir(), 'arcus-chunk-'));
const sha = f => crypto.createHash('sha256').update(fs.readFileSync(f)).digest('hex');
(async () => {
  const a = new Lan({ alias: 'A', fingerprint: crypto.randomUUID(), port: 53401, saveDir: dir + '/a' });
  const b = new Lan({ alias: 'B', fingerprint: crypto.randomUUID(), port: 53402, saveDir: dir + '/b', approve: async () => true });
  await a.start(); await b.start();
  for (let i = 0; i < 50 && !a.peers.has(b.fingerprint); i++) await new Promise(r => setTimeout(r, 200));
  // Lose the reply to the 3rd chunk: the bytes are stored, the sender gets a socket error.
  const orig = b.upload.bind(b); let n = 0, chunks = 0;
  b.upload = async (req, res, url, host) => {
    if (url.searchParams.has('arcusOffset')) chunks++;
    if (++n === 3) { const end = res.end.bind(res); res.end = () => { req.socket.destroy(); }; }
    return orig(req, res, url, host);
  };
  const file = (() => { const f = path.join(dir, 'big.bin'); fs.writeFileSync(f, crypto.randomBytes(30 * 1024 * 1024)); return f; })();
  const t0 = Date.now();
  await a.send(b.fingerprint, [file, (() => { const f = path.join(dir, 'empty.txt'); fs.writeFileSync(f, ''); return f; })()], () => {});
  const got = fs.readdirSync(dir + '/b');
  console.log('sent in', Date.now() - t0, 'ms; chunks', chunks, '; files', got.join(','),
    '; hash ok', sha(path.join(dir, 'b', 'big.bin')) === sha(file), '; no .part left', !got.some(f => f.endsWith('.part')));
  a.stop(); b.stop(); process.exit(0);
})().catch(e => { console.log('FAIL', e.message); process.exit(1); });
