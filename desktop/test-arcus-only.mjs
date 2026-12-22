// Arcus shares port 53317 and the discovery group with LocalSend but only talks to Arcus devices.
import assert from 'node:assert/strict'; import crypto from 'node:crypto'; import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path';
import { createRequire } from 'node:module';
const { Lan } = createRequire(import.meta.url)('./lan.js');
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'arcus-only-')); let asked = 0;
const lan = new Lan({ alias: 'PC', fingerprint: 'pc-' + crypto.randomUUID(), port: 53471, saveDir: dir, approve: async () => { asked++; return true; } });
const device = (version, protocol, extra = {}) => ({ alias: 'MBA', version, deviceModel: 'macOS', deviceType: 'desktop', fingerprint: crypto.randomUUID(), port: 45999, protocol, download: false, ...extra });
const post = async (route, body) => (await fetch('http://127.0.0.1:53471/api/localsend/v2/' + route, { method: 'POST', body: JSON.stringify(body) })).status;
const files = { f: { id: 'f', fileName: 'a.txt', size: 2, fileType: 'text/plain' } };
try {
  await lan.start();
  for (const other of [device('2.2', 'https'), device('2.0', 'http')]) {
    lan.discovered(Buffer.from(JSON.stringify({ ...other, announce: true })), { address: '127.0.0.1' });
    assert.equal(await post('register', other), 403); assert.equal(await post('prepare-upload', { info: other, files }), 400);
    assert.ok(!lan.peers.has(other.fingerprint)); assert.equal(asked, 0);
  }
  // Every published Arcus says this about itself.
  const arcus = device('2.0', 'http', { arcusChat: true });
  assert.equal(await post('register', arcus), 200); assert.ok(lan.peers.has(arcus.fingerprint));
  assert.equal(await post('prepare-upload', { info: arcus, files }), 200); assert.equal(asked, 1);
  console.log('PASS LocalSend is neither listed, answered nor accepted; Arcus is');
} finally { lan.stop(); fs.rmSync(dir, { recursive: true, force: true }); }
process.exit();
