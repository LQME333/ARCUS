// What the user sees: chats, sharing, web devices, notices and updates, with the real Runtime and page methods.
const fs = require('fs'), crypto = require('crypto');
const kit = require('./kit.cjs');
const { TMP, check, sleep, until, script, source, port, openPorts, stubs, loaded, load, info, node, file, sampleFiles } = kit;
(async () => {
  await openPorts('b', 'runtime', 'nobody');
  const { HttpServer, HttpClient } = load('network/Http'), { Phase } = load('model/Protocol');
  const set = sampleFiles(), b = await node('b', port.b);
  const gone = { info: info('gone', port.nobody), host: '127.0.0.1', online: true };
  fs.mkdirSync(TMP + '/cache'); // exists on a device
  const mem = { privacyAccepted: true, fingerprint: 'me' };
  const realTimeout = setTimeout;
  stubs['@kit.ArkData'] = { preferences: { getPreferencesSync: () => ({ getSync: (k, d) => k in mem ? mem[k] : d, putSync: (k, v) => mem[k] = v, deleteSync: k => delete mem[k], flush: async () => { } }) } };
  stubs['@kit.BasicServicesKit'] = { deviceInfo: { deviceType: 'phone', productModel: 'x', marketName: 'Mate', osFullName: '', sdkApiVersion: 20 }, pasteboard: {} };
  stubs['@kit.BackgroundTasksKit'] = { backgroundTaskManager: { startBackgroundRunning: async () => { }, stopBackgroundRunning: async () => { }, BackgroundMode: {} } };
  stubs['@kit.AbilityKit'] = { bundleManager: { getBundleInfoForSelfSync: () => ({ versionName: '1.0.5' }), BundleFlag: {} }, ConfigurationConstant: { ColorMode: {} }, wantAgent: { getWantAgent: async () => ({}), OperationType: {}, WantAgentFlags: {} }, wantConstant: {} };
  stubs['@kit.StoreKit'] = { updateManager: { UpdateAvailableCode: { LATER_VERSION_EXIST: 1 }, ShowUpdateResultCode: { SHOW_DIALOG_FAILURE: 1 }, checkAppUpdate: async () => ({ updateAvailable: 1 }), showUpdateDialog: async () => 1 } };
  const { Runtime } = load('common/Runtime');
  let opened = [];
  const rt = new Runtime({ filesDir: TMP + '/files', cacheDir: TMP + '/cache', config: {}, abilityInfo: {}, resourceManager: { getStringByNameSync: k => k, getOverrideConfiguration: () => ({}), getOverrideResourceManager() { return this; } }, startAbility: async (w) => {
      if (rt.noBrowser) throw Error();
      opened.push(w.uri);
    } });
  const snaps = [];
  let view;
  rt.observe(v => { view = v; snaps.push(v); });
  rt.desiredForeground = true;
  rt.foreground = true;
  const peerB = { ...b.peer };
  rt.state.peers = [peerB];
  let s = await rt.sendStaged(peerB, [set[2], set[0]]);
  await sleep(100);
  check(s.error === '' && s.unsent.length === 0 && b.chats.length === 2 && (await rt.conversations.records('b')).filter(x => x.outgoing).length === 2, 'chat files: sent and kept in the conversation');
  rt.state.peers = [gone];
  s = await rt.sendStaged(gone, [set[2]]);
  check(s.error === 'transfer_failed' && s.unsent[0] === set[2], 'chat files: peer vanished gives a reason and returns the files');
  rt.state.peers = [peerB];
  b.accept = null;
  rt.files.outgoing = { id: 'z', cancelled: false };
  s = await rt.sendStaged(peerB, [set[2]]);
  check(s.error === 'transfer_busy' && s.unsent.length === 1, 'chat files: busy keeps the files');
  rt.files.outgoing = undefined;
  b.accept = true;
  // web upload
  const web = { info: { ...info('web-1', 0), deviceType: 'web' }, host: '', online: true };
  rt.web.peers = [web];
  let n = 0;
  const sent = [];
  rt.web.request = async (route, body) => {
    if (route === 'send') {
      await sleep(20);
      if (++n === 2) throw Error('web_err_full');
      sent.push(body);
    }
    return '{"peers":[],"messages":[]}';
  };
  const p = rt.sendStaged(web, set.slice(0, 3));
  await sleep(5);
  check(view.transfer?.phase === Phase.Running && view.transfer.id === '', 'web upload: shown while running');
  const second = await rt.sendStaged(web, [set[2]]);
  check(second.error === 'transfer_busy' && second.unsent.length === 1, 'web upload: a second one waits instead of doubling');
  s = await p;
  check(s.error === 'web_err_full' && s.unsent.length === 2 && view.transfer.phase === Phase.Failed, 'web upload: failure names the reason and returns what was not sent');
  n = 10;
  const item = { uris: [set[2]] };
  rt.share(item);
  rt.chooseShared(web);
  await until(() => !view.shared, 1000);
  check(!view.shared && view.notice === 'transfer_complete', 'share to a web device: card closes and says complete');
  // shared text with clipboard sync off (default)
  const chats = [];
  b.http.stop();
  b.http = new HttpServer(async (q, st) => {
    if (q.route.endsWith('arcus-chat')) {
      chats.push(JSON.parse(await st.metadata(q)).text);
      await st.respond(200);
    }
    else {
      await b.files.handle(q, st);
    }
  });
  await b.http.start(port.b);
  rt.share({ text: 'hola 你好' });
  rt.chooseShared(peerB);
  rt.chooseShared(peerB);
  await until(() => !view.shared, 2000);
  await sleep(50);
  check(chats.length === 1 && chats[0] === 'hola 你好' && view.chatPeer?.info.fingerprint === 'b', 'share text: arrives once as a message (double tap) and its conversation opens');
  {
    const ids = [];
    let fail = true;
    rt.web.request = async (route, body) => {
      if (route === 'send') {
        ids.push(body.id);
        if (fail) throw Error('web_err_timeout');
      }
      return '{"peers":[],"messages":[]}';
    };
    rt.web.peers = [web];
    const src = source('pages/ConversationPanel.ets');
    const send = new Function('runtime', 'util', 'utf8', 'CHAT_TEXT_LIMIT', 'return ' + script('(async function(){' + src.match(/private async send\(\): Promise<void> \{([\s\S]*?)\n  \}\n/)[1] + '})'))(() => rt, { generateRandomUUID: () => crypto.randomUUID() }, z => Buffer.from(z), 4096);
    const change = new Function('return ' + script('(function(value){' + src.match(/onChange\(\(value: string\): void => \{([^}]*failedEdited[^}]*\}[^}]*)\}\)/)[1] + '})'))();
    const ui = { staged: [], online: true, peer: web, peerID: 'web-1', draft: '', failedId: '', failedText: '', failedEdited: false, records: [], sending: false, error: '' };
    ui.failedArrived = new Function('return ' + script('(function(){' + src.match(/private failedArrived\(\): void \{([\s\S]*?)\n  \}\n/)[1] + '})'))();
    const type = t => { change.call(ui, t); };
    type('ok');
    await send.call(ui);
    check(ui.error === 'chat_send_error' && ui.draft === 'ok', 'chat: failure keeps the text');
    type('ok');
    fail = false;
    await send.call(ui);
    check(ids[0] === ids[1] && ui.draft === '', 'chat: untouched retry keeps its id');
    type('ok');
    await send.call(ui);
    check(ids[2] !== ids[1], 'chat: the same text again after success is a new message');
    fail = true;
    type('ok');
    await send.call(ui);
    type('');
    type('ok');
    fail = false;
    await send.call(ui);
    check(ids[4] !== ids[3], 'chat: cleared and typed again is a new message');
    fail = true;
    type('ok');
    await send.call(ui);
    type('ok!');
    fail = false;
    await send.call(ui);
    check(ids[6] !== ids[5], 'chat: edited text is a new message');
    // the message arrived, only its answer was lost, and a sync shows it
    const shows = id => { ui.records = [...ui.records, { id, outgoing: true }]; ui.failedArrived(); };
    const failsWith = async text => { fail = true; type(text); await send.call(ui); return ids.at(-1); };
    let lost = await failsWith('ok');
    shows('another');
    check(ui.draft === 'ok' && ui.error === 'chat_send_error', 'chat: another message leaves the failed one waiting');
    shows(lost);
    check(ui.draft === '' && ui.failedId === '' && ui.error === '', 'chat: the failed message arrived after all, field and error cleared');
    lost = await failsWith('ok');
    type('');
    type('ok');
    shows(lost);
    check(ui.draft === '' && ui.error === '', 'chat: … also when the same text was typed again');
    lost = await failsWith('ok');
    type('ok, and more');
    shows(lost);
    check(ui.draft === 'ok, and more' && ui.error === '', 'chat: … but a different text stays');
    const request = rt.web.request;
    rt.web.request = async (route, body) => {
      if (route === 'send') ui.records = [...ui.records, { id: body.id, outgoing: true }];
      return request(route, body);
    };
    await failsWith('ok');
    check(ui.draft === '' && ui.error === '' && ui.failedId === '', 'chat: … and when the sync came before the failure');
    rt.web.request = request;
    ids.length = 0;
    fail = true;
    const it = { text: 'compartido' };
    rt.share(it);
    rt.chooseShared(web);
    await until(() => ids.length === 1 && !rt.sharingText);
    rt.chooseShared(web);
    await until(() => ids.length === 2 && !rt.sharingText);
    rt.share({ text: 'compartido' });
    fail = false;
    rt.chooseShared(web);
    await until(() => ids.length === 3 && !rt.sharingText);
    check(ids[0] === ids[1] && ids[2] !== ids[1], 'shared text: retry keeps its id, a new share does not');
    ids.length = 0;
    fail = true;
    await rt.sendStaged(web, [set[2]]);
    fail = false;
    await rt.sendStaged(web, [set[2]]);
    await rt.sendStaged(web, [set[2]]);
    check(ids[0] === ids[1] && ids[2] !== ids[1], 'web file resent after a lost answer keeps its id');
  }
  // a web attachment that is gone
  for (const [status, lost] of [[404, true], [410, true], [500, false], [429, false], [0, false]]) {
    const w = rt.web;
    delete w.request;
    w.secret = 's';
    w.cursor = 0;
    const me = rt.fingerprint, from = 'web-' + status;
    let acc = [];
    w.accepted = async (s) => { acc.push(s); };
    const U = () => crypto.randomUUID();
    const msgs = [{ seq: 1, id: U(), sender: from, recipient: me, body: '', date: 1, file: 'foto 名.jpg' }, { seq: 2, id: U(), sender: from, recipient: me, body: 'after', date: 2 }];
    w.post = async (base, route) => {
      if (route === 'state')
        return { status: 200, body: JSON.stringify({ peers: [], messages: msgs }) };
      if (!status) throw { code: 2300006 };
      return { status, body: '{}' };
    };
    await rt.syncWeb();
    const rec = await rt.conversations.records(from);
    check(lost ? acc.join() === '1,2' && rec.length === 2 && rec[0].kind === 'text' && rec[0].body.includes('web_file_lost') && rec[1].body === 'after' : acc.length === 0 && rec.length === 0, 'web attachment, answer ' + (status || 'no network') + (lost ? ': noted in the conversation, later messages arrive' : ': kept for another try'));
    w.secret = '';
  }
  // answers that cannot be read
  for (const bad of ['{"data":"abc"}', '<html>', '{}', 'null']) {
    const w = rt.web;
    delete w.request;
    w.secret = 's';
    w.cursor = 0;
    const me = rt.fingerprint, from = 'web-bad' + bad.length;
    let acc = [], seq = 100 + bad.length;
    w.accepted = async (s) => { acc.push(s); };
    const U = () => crypto.randomUUID();
    const msgs = [{ seq, id: U(), sender: from, recipient: me, body: '', date: 1, file: 'f.bin' }, { seq: seq + 1, id: U(), sender: from, recipient: me, body: 'after', date: 2 }];
    w.post = async (base, route) => ({ status: 200, body: route === 'state' ? JSON.stringify({ peers: [], messages: msgs }) : bad });
    await rt.syncWeb();
    await rt.syncWeb();
    const early = acc.length;
    await rt.syncWeb();
    const rec = await rt.conversations.records(from);
    check(early === 0 && acc.length === 2 && rec.length === 2 && rec[0].body.includes('web_file_lost') && rec[1].body === 'after', 'unreadable attachment ' + bad + ': two retries, then noted and later messages arrive');
    w.secret = '';
  }
  {
    const w = rt.web;
    w.secret = 's';
    const me = rt.fingerprint;
    let n = 0;
    w.accepted = async () => { };
    const m = { seq: 300, id: crypto.randomUUID(), sender: 'web-ok', recipient: me, body: '', date: 1, file: 'vacío.txt' };
    w.post = async (b, route) => ({ status: 200, body: route === 'state' ? JSON.stringify({ peers: [], messages: [m] }) : n++ ? '{"data":""}' : '{"da' });
    await rt.syncWeb();
    await rt.syncWeb();
    const rec = await rt.conversations.records('web-ok');
    check(rec.length === 1 && rec[0].body === 'vacío.txt' && rec[0].bytes === 0, 'one cut answer, then an empty file: received normally');
    w.secret = '';
  }
  {
    const { webName } = load('common/Runtime', s => s + '\nexport { webName };');
    const left = [];
    for (let c = 0; c < 0x110000; c++) {
      const z = String.fromCodePoint(c);
      if (/\p{Cf}/u.test(z) && webName('a' + z + '.txt') !== 'a.txt') left.push(c.toString(16));
    }
    check(left.length === 0, 'web file name: every format character is removed, left: ' + left);
    check(webName('\u{1F468}\u200d\u{1F469}.jpg') === '\u{1F468}\u{1F469}.jpg' && webName('照片 é.png') === '照片 é.png' && webName('\u200d') === 'file' && webName('.\u200b.') === 'file', 'web file name: visible characters stay, an empty one becomes "file"');
    const names = [];
    rt.web.request = async (route, body) => {
      if (route === 'send') names.push(body.file);
      return '{"peers":[],"messages":[]}';
    };
    rt.web.peers = [web];
    await rt.sendStaged(web, [file('x\u200dy\u00ad.txt', 1)]);
    check(names[0] === 'xy.txt', 'web upload uses that name: ' + names[0]);
  }
  {
    rt.web.peers = [web];
    let free;
    const gate = () => new Promise(r => { free = r; });
    let hold = gate();
    rt.web.request = async (route) => {
      if (route === 'send') await hold;
      return '{"peers":[],"messages":[]}';
    };
    await rt.http.start(port.runtime);
    const me = { info: info('me', port.runtime), host: '127.0.0.1', online: true };
    let up = rt.sendStaged(web, [set[2]]);
    await until(() => view.transfer?.id === '' && view.transfer.phase === Phase.Running);
    const offer = HttpClient.post(me, 'prepare-upload', JSON.stringify({ info: info('lan', 1), files: { f: { id: 'f', fileName: 'f.txt', size: 1, fileType: 'text/plain' } } })).then(() => 200, z => z.status);
    await until(() => view.offer);
    free();
    await up;
    check(rt.files.active && view.transfer.id === '' && view.transfer.phase === Phase.Complete, 'web upload ends while an offer waits: shown as complete');
    rt.decide(view.offer.id, false);
    check(await offer === 403 && view.transfer?.phase !== Phase.Running, '… and declining the offer leaves nothing running');
    hold = gate();
    up = rt.sendStaged(web, [set[2]]);
    await until(() => view.transfer?.phase === Phase.Running);
    rt.progress({ id: 'lan', peer: 'b', name: 'x', total: 9, bytes: 1, started: Date.now(), phase: Phase.Running });
    free();
    await up;
    check(view.transfer.id === 'lan' && view.transfer.phase === Phase.Running, 'web upload ends during a transfer on the local network: that one stays on screen');
    await rt.http.stop();
    rt.progress({ id: 'lan', peer: 'b', name: 'x', total: 9, bytes: 9, started: Date.now(), phase: Phase.Complete });
  }
  // notices
  const id0 = view.noticeId;
  rt.notice('transfer_failed');
  rt.notice('transfer_failed');
  check(view.noticeId === id0 + 2, 'same notice twice is announced twice');
  globalThis.setTimeout = (f, ms, ...x) => realTimeout(f, ms === 10000 ? 30 : ms, ...x);
  rt.notice('transfer_failed');
  await sleep(60);
  check(view.notice === '', 'a notice expires on screen');
  rt.desiredForeground = false;
  rt.notice('transfer_auto_save_failed');
  await sleep(60);
  check(view.notice !== '', 'a notice from the background waits for the user');
  rt.desiredForeground = true;
  rt.notice('device_network_issue');
  await sleep(60);
  const kept = view.notice;
  rt.networkRecovered();
  check(kept === 'device_network_issue' && view.notice === '', 'network notice stays until the network is back');
  globalThis.setTimeout = realTimeout;
  check(await rt.openUpdate({ version: '9', page: 'https://github.com/x' }) && !await rt.openUpdate({ version: '9', page: 'https://evil.com' }), 'update page: only github.com opens');
  rt.noBrowser = true;
  check(!await rt.openUpdate({ version: '9', page: 'https://github.com/x' }), 'update page: no browser is reported');
  loaded['common/Edition'].LAN_ONLY = true;
  check((await rt.checkUpdates(true)).message === 'update_failed', 'store edition: a dialog that did not show is reported');
  clearInterval(rt.tick);
  {
    const src = source('pages/ConversationPanel.ets');
    const body = src.match(/private recordsChanged\(\): void \{([\s\S]*?)\n  \}\n/)[1];
    const js = script('(function(){' + body + '})');
    let atEnd = true, scrolls = [];
    const f = new Function('Edge', 'return ' + js)({ Bottom: 1 });
    const panel = { peerID: 'p', failedArrived() { }, records: [], shownKey: '', list: { isAtEnd: () => atEnd, scrollEdge: () => scrolls.push(Date.now()) } };
    const t0 = Date.now();
    f.call(panel);
    await sleep(20);
    panel.records = [{ id: '1' }, { id: '2' }];
    f.call(panel);
    await sleep(700);
    check(scrolls.some(t => t - t0 >= 590), 'opening a conversation: follows pictures to the bottom at 600 ms (' + scrolls.map(t => t - t0) + ')');
    scrolls = [];
    atEnd = false;
    panel.records = [...panel.records, { id: '3', outgoing: false }];
    f.call(panel);
    await sleep(700);
    check(scrolls.length === 0, 'reading older messages: a new one does not move the list');
  }
})().then(kit.report, kit.crash);
