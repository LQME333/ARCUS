// Small modules on their own: validation, socket closing, update check and the way around blocked addresses.
const kit = require('./kit.cjs');
const { check, source, stubs, loaded, load } = kit;
(async () => {
  // ---------- Protocol / ConversationStore validation ----------
  const P = load('model/Protocol');
  for (const bad of ['', '.', '..', '../x', 'a/b', 'a\\b', 'x\u0000y', 'x\ny', 'a'.repeat(221)])
    check(!P.validName(bad), 'validName rejects ' + JSON.stringify(bad).slice(0, 20));
  for (const ok of ['photo.jpg', '照片 (1).png', '.hidden', 'a'.repeat(220)])
    check(P.validName(ok), 'validName accepts ' + ok.slice(0, 20));
  const C = load('common/ConversationStore');
  check(C.validRecordId('123e4567-e89b-12d3-a456-426614174000'), 'validRecordId accepts UUID');
  check(!C.validRecordId('../../evil') && !C.validRecordId('x') && !C.validRecordId(undefined), 'validRecordId rejects traversal/garbage');
  const recs = Array.from({ length: 7 }, (_, i) => ({ id: 'id' + i, date: i * 1000, outgoing: true, kind: 'image', body: 'a.jpg', bytes: 1 }));
  check(C.chatItems(recs).length === 1 && C.chatItems(recs.slice(0, 5)).length === 5, 'chatItems groups 6+ files');
  // ---------- Tcp: socket released after the other side closed ----------
  stubs['@kit.NetworkKit'] = { socket: {} };
  const { Tcp } = load('network/Tcp');
  const makeConn = () => {
    const h = {};
    const c = { closes: 0, sent: [], on: (e, f) => { h[e] = f; },
      close: () => { c.closes++; return Promise.resolve(); }, send: (o) => { c.sent.push(o.data); return Promise.resolve(); } };
    c.h = h;
    return c;
  };
  let conn = makeConn();
  let wire = Tcp.accept(conn);
  conn.h.close();
  wire.close();
  wire.close();
  await new Promise(r => setTimeout(r, 5));
  check(conn.closes === 1, 'Tcp.close() closes the socket once after a remote close');
  conn = makeConn();
  wire = Tcp.accept(conn);
  wire.close();
  wire.close();
  check(conn.closes === 1, 'Tcp.close() twice closes once');
  conn = makeConn();
  wire = Tcp.accept(conn);
  const whole = new Uint8Array([1, 2, 3]);
  await wire.send(whole);
  check(conn.sent[0] === whole.buffer, 'Tcp.send passes a whole buffer without copying');
  const big = new Uint8Array([9, 8, 7, 6, 5]);
  await wire.send(big.subarray(1, 3));
  check(conn.sent[1] !== big.buffer && Buffer.from(conn.sent[1]).equals(Buffer.from([8, 7])), 'Tcp.send copies a sub-view with the right bytes');
  conn = makeConn();
  wire = Tcp.accept(conn);
  let err;
  const t0 = Date.now();
  try {
    await wire.chunk(10, 50);
  }
  catch (e) {
    err = e;
  }
  check(err && err.status === 400 && conn.closes === 1 && Date.now() - t0 < 500, 'Tcp.chunk times out and closes');
  // ---------- Updates: bounded, LAN_ONLY never calls GitHub ----------
  let created = 0, destroyed = 0, mode = 'hang';
  stubs['@kit.NetworkKit'] = { http: { RequestMethod: { GET: 'GET', POST: 'POST' }, HttpDataType: { STRING: 0 },
      createHttp: () => {
        created++;
        return { destroy: () => { destroyed++; }, request: () => mode === 'hang' ? new Promise(() => { }) :
            Promise.resolve({ responseCode: 200, result: JSON.stringify({ tag_name: 'v1.0.6', html_url: 'https://github.com/LQME333/ARCUS/releases/tag/v1.0.6' }) }) };
      } } };
  const shorten = (s) => s.replace('const CHECK_TIMEOUT = 20000;', 'const CHECK_TIMEOUT = 150;');
  loaded['common/Edition'] = { LAN_ONLY: true };
  let U = load('common/Updates.ets', shorten);
  err = undefined;
  try {
    await U.latestRelease();
  }
  catch (e) {
    err = e;
  }
  check(err && created === 0, 'Updates: LAN_ONLY throws without creating an HTTP client');
  loaded['common/Edition'] = { LAN_ONLY: false };
  U = load('common/Updates.ets', shorten);
  const t1 = Date.now();
  err = undefined;
  try {
    await U.latestRelease();
  }
  catch (e) {
    err = e;
  }
  const took = Date.now() - t1;
  check(err && err.message === 'update_failed' && took >= 140 && took < 600 && destroyed === 1, 'Updates: hanging GitHub gives up after the deadline and destroys the client (' + took + ' ms)');
  check(source('common/Updates.ets').includes('const CHECK_TIMEOUT = 20000;'), 'Updates: real deadline is 20 s');
  mode = 'ok';
  const rel = await U.latestRelease();
  check(rel.version === '1.0.6' && U.newer('1.0.10', '1.0.9') && !U.newer('1.0.5', '1.0.5'), 'Updates: parses release and compares versions');
  // ---------- WebConnection: LAN_ONLY guard and bounded edge fallback ----------
  let posts = 0, dnsAdds = 0;
  const prefs = { getSync: (k, d) => d, putSync: () => { }, flush: async () => { } };
  const netStub = (failMs) => ({ http: { RequestMethod: { POST: 'POST' }, HttpDataType: { STRING: 0 },
      createHttp: () => ({ destroy: () => { }, request: () => { posts++; return new Promise((_, rej) => setTimeout(() => rej({ code: 2300028 }), failMs)); } }) },
    connection: { removeCustomDnsRule: async () => { }, addCustomDnsRule: async () => { dnsAdds++; },
      getAddressesByName: async () => [{ address: '104.21.10.10' }, { address: '172.67.20.20' }] } });
  stubs['@kit.BasicServicesKit'] = {};
  stubs['@kit.ArkData'] = {};
  loaded['common/Edition'] = { LAN_ONLY: true };
  stubs['@kit.NetworkKit'] = netStub(10);
  let W = load('common/WebConnection', s => s);
  err = undefined;
  try {
    await new W.WebConnection(prefs).request('state', {}, 'k', 'https://example.workers.dev');
  }
  catch (e) {
    err = e;
  }
  check(err && err.message === 'web_err_offline' && posts === 0, 'WebConnection: LAN_ONLY never sends a request');
  check(new W.WebConnection({ getSync: (k, d) => k === 'webSecret' ? 'secret' : d }).enrolled === false, 'WebConnection: never enrolled in LAN_ONLY');
  loaded['common/Edition'] = { LAN_ONLY: false };
  posts = 0;
  stubs['@kit.NetworkKit'] = netStub(100);
  W = load('common/WebConnection.ets', (s) => s.replace('const EDGE_BUDGET: number = 25000;', 'const EDGE_BUDGET: number = 250;'));
  const t2 = Date.now();
  err = undefined;
  try {
    await new W.WebConnection(prefs).request('state', {}, 'k', 'https://example.workers.dev');
  }
  catch (e) {
    err = e;
  }
  const took2 = Date.now() - t2;
  // 1 normal attempt + edge attempts of 100 ms each within a 250 ms budget: at most 1 + 3 attempts (10 candidates exist).
  check(err && err.message === 'web_err_timeout' && posts <= 4 && took2 < 700, 'WebConnection: edge fallback stops at its budget (' + posts + ' requests, ' + took2 + ' ms; 11 without it)');
})().then(kit.report, kit.crash);
