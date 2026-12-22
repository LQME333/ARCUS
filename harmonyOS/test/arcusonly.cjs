// Arcus shares its port and discovery group with LocalSend, and only talks to Arcus devices.
const kit = require('./kit.cjs');
const { check, port, openPorts, load, node } = kit;
(async () => {
  await openPorts('only');
  const { HttpClient } = load('network/Http'), { readDevice } = load('model/Protocol');
  const R = await node('only', port.only);
  const device = (version, protocol, extra) => ({ alias: 'MBA', version, deviceModel: 'macOS', deviceType: 'desktop', fingerprint: 'F'.repeat(64), port: 53317, protocol, download: false, ...extra });
  const post = (route, body) => HttpClient.post(R.peer, route, JSON.stringify(body)).then(() => 200, e => e.status);
  const takes = d => { try { readDevice(d); return true; } catch (_) { return false; } };
  const files = { f: { id: 'f', fileName: 'a.txt', size: 2, fileType: 'text/plain' } };
  for (const other of [device('2.2', 'https'), device('2.0', 'http')]) {
    const name = 'LocalSend ' + other.version + ' ' + other.protocol;
    check(!takes(other), name + ': not listed');
    check(await post('register', other) >= 400, name + ': register is refused');
    check(await post('prepare-upload', { info: other, files }) >= 400 && !R.offer && !R.files.active, name + ': its files are refused without asking');
  }
  // Every published Arcus says this about itself.
  const arcus = device('2.0', 'http', { arcusChat: true });
  check(takes(arcus) && await post('register', arcus) === 200, 'an Arcus device is accepted');
  R.http.stop();
})().then(kit.report, kit.crash);
