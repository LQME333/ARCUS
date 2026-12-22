// LocalSend with encryption on: certificates, discovery, and what it may answer. The server behaves like LocalSend 1.19.
const http = require('http'), https = require('https'), net = require('net'), fs = require('fs'), crypto = require('crypto');
const kit = require('./kit.cjs');
const { TMP, check, sleep, until, sha, port, openPorts, load, P, state, info, node, file, sampleFiles } = kit;
(async () => {
  await openPorts('a', 'b', 'tls', 'plain', 'mute');
  const { HttpClient } = load('network/Http'), { Phase } = load('model/Protocol');
  const set = sampleFiles();
  const a = await node('a', port.a), b = await node('b', port.b);
  // Two server certificates, made by the same code that makes the one of Arcus.
  const { ClientCertificate } = load('network/Certificate'), made = {};
  for (const n of ['good', 'bad', '']) {
    fs.mkdirSync(TMP + '/' + n, { recursive: true });
    ClientCertificate.current = undefined;
    ClientCertificate.setFolder(TMP + '/' + n);
    if (n) made[n] = await ClientCertificate.get();
  }
  ClientCertificate.current = undefined;
  state.made = 0;
  const tls = n => ({ key: made[n].key, cert: made[n].certificate });
  const pin = n => new crypto.X509Certificate(tls(n).cert).fingerprint256.replace(/:/g, '');
  let mode = 'all', hits = [], files = {}, asked;
  const handler = (q, s) => {
    const u = new URL(q.url, 'http://x'), d = [];
    hits.push(u.pathname.split('/').pop());
    q.on('data', x => d.push(x));
    q.on('end', () => {
      const body = Buffer.concat(d);
      if (u.pathname.endsWith('register')) {
        asked = JSON.parse(body);
        s.end(JSON.stringify({ alias: 'LS', version: '2.1', deviceModel: null, deviceType: null, fingerprint: 'ignored', download: false }));
      }
      else if (u.pathname.endsWith('prepare-upload')) {
        asked = JSON.parse(body);
        const cert = q.socket.getPeerX509Certificate?.();
        if (cert && asked.info.fingerprint.toUpperCase() !== cert.fingerprint256.replace(/:/g, '')) {
          s.writeHead(403);
          s.end('{"message":"Fingerprint does not match the client certificate"}');
          return;
        }
        if (typeof mode === 'number') {
          s.writeHead(mode);
          s.end(mode === 204 ? undefined : '{"message":"x"}');
          return;
        }
        const ids = Object.keys(asked.files);
        s.end(JSON.stringify({ sessionId: 's', files: Object.fromEntries((mode === 'all' ? ids : mode === 'none' ? [] : ids.slice(0, 1)).map(k => [k, 't' + k])) }));
      }
      else if (u.pathname.endsWith('/upload')) {
        files[asked.files[u.searchParams.get('fileId')].fileName] = body;
        s.end();
      }
      else {
        s.end();
      }
    });
  };
  // Like LocalSend: any certificate is good, none is refused.
  const clients = [];
  const srv = https.createServer({ ...tls('good'), requestCert: true, rejectUnauthorized: false }, handler).listen(port.tls, '127.0.0.1');
  srv.on('secureConnection', s => {
    const c = s.getPeerX509Certificate();
    if (c) {
      clients.push(c);
    }
    else {
      s.destroy();
    }
  });
  await until(() => srv.listening);
  const ls = (f, p = port.tls) => ({ info: { alias: 'LS', version: '2.1', deviceType: 'desktop', fingerprint: f, port: p, protocol: 'https', download: false }, host: '127.0.0.1', online: true, lastSeen: 0 });
  const go = async (m, f = pin('good'), list = set) => {
    mode = m;
    hits = [];
    files = {};
    const sent = [];
    const phase = await a.files.send(list, ls(f), u => sent.push(u));
    return { phase, sent };
  };
  let x = await go('all');
  check(x.phase === Phase.Complete && Object.keys(files).length === 3 && sha(P(set[1])) === crypto.createHash('sha256').update(files["O'dd #%& 名.bin"]).digest('hex'), 'TLS, right certificate: 3 files arrive identical');
  check(asked.info.protocol === 'http' && asked.info.version === '2.0', 'TLS: what Arcus says about itself is unchanged');
  x = await go('all', pin('good').toLowerCase());
  check(x.phase === Phase.Complete, 'TLS: fingerprint in lower case accepted');
  x = await go('all', pin('bad'));
  check(x.phase === Phase.Insecure && hits.length === 0 && !a.files.active, 'TLS, wrong certificate: fails and no request is sent');
  {
    const own = await ClientCertificate.get(), X = new crypto.X509Certificate(own.certificate), f = TMP + '/client-certificate.json';
    check(X.verify(X.publicKey) && X.subject === 'CN=Arcus' && X.validFrom.startsWith('Jan  1 00:00:00 2020') && X.validTo.startsWith('Dec 31 23:59:59 2049') && X.publicKey.asymmetricKeyDetails.namedCurve === 'prime256v1' && parseInt(X.serialNumber.slice(0, 2), 16) < 128, 'own certificate: self-signature, name, dates, curve, positive serial');
    check(clients.length > 3 && clients.every(c => c.fingerprint256 === X.fingerprint256) && state.made === 1, 'the same certificate is shown on every connection, one key made');
    ClientCertificate.current = undefined;
    check((await ClientCertificate.get()).certificate === own.certificate && state.made === 1, 'after a restart: read again, not made again');
    for (const [n, bad] of [['cut', fs.readFileSync(f, 'utf8').slice(0, 300)], ['changed', fs.readFileSync(f, 'utf8').replace(/M/, 'N')], ['empty', '']]) {
      fs.writeFileSync(f, bad);
      ClientCertificate.current = undefined;
      const m = state.made;
      const c = await ClientCertificate.get();
      check(state.made === m + 1 && c.certificate !== own.certificate, 'file ' + n + ': a new certificate');
    }
    fs.unlinkSync(f);
    ClientCertificate.current = undefined;
    const two = await Promise.all([ClientCertificate.get(), ClientCertificate.get()]);
    check(two[0] === two[1], 'missing file, two at once: one certificate');
    fs.unlinkSync(f);
    ClientCertificate.current = undefined;
    state.noKeys = true;
    x = await go('all');
    const h = hits.length;
    const lan = await a.files.send([set[2]], b.peer);
    state.noKeys = false;
    check(x.phase === Phase.Insecure && h === 0 && lan === Phase.Complete, 'no certificate can be made: https fails, http devices work');
    x = await go('all');
    check(x.phase === Phase.Complete, '… and the next try makes it');
  }
  {
    const CC = load('network/Certificate').ClientCertificate, me = (await CC.get()).fingerprint;
    x = await go('all');
    check(asked.info.fingerprint === me && /^[0-9A-F]{64}$/.test(me), 'https prepare-upload carries the certificate hash, upper case');
    const keep = CC.introduce;
    CC.introduce = async (i) => i;
    x = await go('all');
    CC.introduce = keep;
    check(x.phase === Phase.Insecure, '403 about the certificate is not "declined"');
    let http1;
    const orig = b.files.events.approval;
    b.files.events.approval = o => {
      if (o) http1 = o.info.fingerprint;
      orig(o);
    };
    await a.files.send([set[2]], b.peer);
    b.files.events.approval = orig;
    check(http1 === 'a', 'http peers still get the usual fingerprint');
  }
  x = await go(204);
  check(x.phase === Phase.Nothing && x.sent.length === 0, '204: "took no files"');
  x = await go('none');
  check(x.phase === Phase.Nothing && hits.includes('cancel'), 'empty list: "took no files" and the session is released');
  x = await go('some');
  check(x.phase === Phase.Partial && x.sent.length === 1 && x.sent[0] === set[0] && hits.filter(h => h === 'upload').length === 1, 'some files: only those are sent and reported');
  for (const [m, want] of [[401, 'Pin'], [403, 'Rejected'], [409, 'Busy'], [429, 'TooMany'], [500, 'Failed']]) {
    x = await go(m);
    check(x.phase === Phase[want], m + ': ' + want);
  }
  const plain = http.createServer(handler).listen(port.plain, '127.0.0.1');
  await until(() => plain.listening);
  hits = [];
  mode = 'all';
  const ph = await a.files.send([set[2]], ls(pin('good'), port.plain));
  check(ph === Phase.Failed && hits.length === 0, 'https is never tried again as http');
  const mute = net.createServer(() => { }).listen(port.mute, '127.0.0.1');
  await until(() => mute.listening);
  const { Tcp } = load('network/Tcp');
  const t0 = Date.now();
  let er;
  await Tcp.secure('127.0.0.1', port.mute, 300, 'x').catch(z => er = z);
  check(er && Date.now() - t0 < 1000, 'TLS handshake without an answer times out');
  // discovery
  const { Discovery } = load('network/Discovery');
  let seen = [];
  const me = () => ({ ...info('me', 53317) });
  const disc = new Discovery(me, d => seen = d);
  disc.udp = { send: async () => { } };
  const say = (o, addr = '127.0.0.1') => disc.receive({ message: new Uint8Array(Buffer.from(JSON.stringify({ ...ls(pin('good')).info, announce: true, ...o }))).buffer, remoteInfo: { address: addr } });
  hits = [];
  await say({ deviceType: null, deviceModel: null });
  check(seen.length === 1 && seen[0].info.protocol === 'https' && seen[0].info.version === '2.1' && hits[0] === 'register', 'announcement 2.1/https: listed and answered over TLS');
  check(asked.fingerprint === 'me', 'https register keeps the usual fingerprint');
  {
    const own = (await load('network/Certificate').ClientCertificate.get()).fingerprint;
    for (const f of [own, own.toLowerCase(), 'me'])
      await say({ fingerprint: f, protocol: 'http' });
    check(seen.length === 1, 'an announcement with our own certificate hash is ourselves');
  }
  const probed = seen[0].lastSeen;
  await sleep(5);
  await disc.probe(seen[0]);
  check(seen.length === 1 && seen[0].lastSeen > probed && seen[0].info.port === port.tls && seen[0].info.protocol === 'https' && seen[0].info.fingerprint === pin('good'), 'register reply without port/protocol, null type: completed, stays one device');
  await say({ protocol: 'http', port: port.plain, announce: false });
  check(seen[0].info.protocol === 'https', 'an announcement cannot turn a present TLS device into http');
  disc.peers.get(pin('good')).lastSeen -= 61000;
  disc.tick();
  await say({ protocol: 'http', port: port.plain, announce: false });
  check(seen[0].info.protocol === 'http', '… but it can after a minute of silence');
  for (const o of [{ version: '3.0' }, { version: '1.0' }, { version: '20' }, { protocol: 'ftp' }, { version: 2 }]) {
    let e;
    await say({ fingerprint: 'q', ...o }).catch(z => e = z);
    check(e && seen.length === 1, 'refused: ' + JSON.stringify(o));
  }
  for (const v of ['2', '2.0', '2.2']) {
    await say({ fingerprint: 'v' + v, version: v, protocol: undefined, announce: false });
    check(seen.some(d => d.info.fingerprint === 'v' + v && d.info.protocol === 'http'), 'accepted: version ' + v + ', no protocol = http');
  }
  {
    const Q = load('model/Protocol');
    const s2 = [];
    const d2 = new Discovery(me, d => s2.splice(0, 9, ...d));
    const keep = HttpClient.post;
    HttpClient.post = (p, ...z) => keep.call(HttpClient, Object.assign(p, { info: Object.assign(p.info, { port: p.info.port === 53317 ? port.tls : 1 }) }), ...z);
    await d2.connectHost('127.0.0.1').catch(z => console.log(z));
    HttpClient.post = keep;
    check(s2[0]?.info.fingerprint === pin('good') && s2[0].info.protocol === 'https', 'address typed by hand: identity taken from the certificate');
    // an official sender to us
    b.accept = true;
    const fam = '\u{1F468}\u200d\u{1F469}\u200d\u{1F467}\ufe0f.jpg', prep = (n, o = {}) => HttpClient.post(b.peer, 'prepare-upload', JSON.stringify({ info: { ...ls(pin('good')).info, version: '2.2', ...o }, files: { f: { id: 'f', fileName: n, size: 1, fileType: 'image/jpeg' } } })).then(z => JSON.parse(Buffer.from(z)), z => z.status);
    const p1 = await prep(fam);
    await HttpClient.post(b.peer, `upload?sessionId=${p1.sessionId}&fileId=f&token=${p1.files.f}`, 'x');
    check(b.received.at(-1).name === fam, 'receive from LocalSend 2.2/https sender, emoji family name');
    await until(() => !b.files.active);
    const st = [];
    for (const n of ['a\u202egpj.exe', 'a\u2066b', 'dir/a.txt', '..', 'a\\b', 'a\nb', 'x'.repeat(221)])
      st.push(await prep(n));
    check(st.every(z => z === 400), 'receive refuses bidi controls, folders, dots, controls, 221 bytes: ' + st);
    const long = Q.safeName('文'.repeat(84) + '.jpeg');
    check(Buffer.byteLength(long) <= 220 && long.endsWith('文.jpeg') && Q.validName(long) && Q.safeName('a.b') === 'a.b' && Q.safeName(fam) === fam && Q.safeName('\u{1F600}'.repeat(63)) === '\u{1F600}'.repeat(55), 'long names shortened to 220 bytes, extension kept');
    const lf = file('文'.repeat(82) + '.jpg', 3);
    check(await a.files.send([lf], b.peer) === Phase.Complete && Buffer.byteLength(b.received.at(-1).name) <= 220, 'a 250-byte name can be sent');
  }
  srv.close();
  plain.close();
  mute.close();
})().then(kit.report, kit.crash);
