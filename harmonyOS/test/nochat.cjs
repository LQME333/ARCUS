// The AppGallery edition has no chat: nothing shows, sends or receives a conversation, and files still work.
const fs = require('fs');
const kit = require('./kit.cjs');
const { TMP, REPO, check, sleep, until, port, openPorts, stubs, loaded, load, info, node, file } = kit;
(async () => {
  await openPorts('peer', 'store');
  loaded['common/Edition'] = { LAN_ONLY: true, CHAT: false };
  const { HttpClient } = load('network/Http'), { Phase } = load('model/Protocol');
  // Left by an earlier edition with chat: it must stay stored and stay hidden.
  const old = [{ id: 'old', alias: 'Old Mac', deviceType: 'desktop' }];
  const mem = { privacyAccepted: true, fingerprint: 'me', chatContacts: JSON.stringify(old), unreadChats: '["old"]' };
  stubs['@kit.ArkData'] = { preferences: { getPreferencesSync: () => ({ getSync: (k, d) => k in mem ? mem[k] : d, putSync: (k, v) => mem[k] = v, deleteSync: k => delete mem[k], flush: async () => { } }) } };
  stubs['@kit.BasicServicesKit'] = { deviceInfo: { deviceType: 'phone', productModel: 'x', marketName: 'Mate', osFullName: '', sdkApiVersion: 20 }, pasteboard: {} };
  stubs['@kit.BackgroundTasksKit'] = { backgroundTaskManager: { startBackgroundRunning: async () => { }, stopBackgroundRunning: async () => { }, BackgroundMode: {} } };
  stubs['@kit.AbilityKit'] = { bundleManager: { getBundleInfoForSelfSync: () => ({ versionName: '1.0.6' }), BundleFlag: {} }, ConfigurationConstant: { ColorMode: {} }, wantAgent: { getWantAgent: async () => ({}), OperationType: {}, WantAgentFlags: {} }, wantConstant: {} };
  const { Runtime } = load('common/Runtime');
  const rt = new Runtime({ filesDir: TMP + '/files', cacheDir: TMP + '/cache', config: {}, abilityInfo: {}, resourceManager: { getStringByNameSync: k => k, getOverrideConfiguration: () => ({}), getOverrideResourceManager() { return this; } } });
  let view;
  rt.observe(v => { view = v; });
  rt.desiredForeground = rt.foreground = true;
  const peer = await node('peer', port.peer);
  rt.state.peers = [{ ...peer.peer }];
  await rt.http.start(port.store);
  const me = { info: info('me', port.store), host: '127.0.0.1', online: true };
  rt.publish();
  check(view.chatContacts.length === 0 && view.unreadChats.length === 0, 'old conversations are not listed');
  rt.openChat(peer.peer);
  rt.openChatFromNotification('old');
  check(view.chatPeer === undefined, 'no conversation opens');
  const status = await HttpClient.post(me, 'arcus-chat', JSON.stringify({ id: '00000000-0000-4000-8000-000000000001', sender: 'peer', text: 'hola' })).then(() => 200, e => e.status);
  check(status === 404 && (await rt.conversations.records('peer')).length === 0, 'an incoming message is refused and not stored');
  check(!await rt.sendChat('peer', 'hola', '00000000-0000-4000-8000-000000000002'), 'no message is sent');
  check(mem.chatContacts === JSON.stringify(old) && mem.unreadChats === '["old"]', 'what an earlier edition stored is kept');
  // A file sent from a conversation on another device.
  const src = file('foto.bin', 300000);
  const sending = peer.files.send([src], me, undefined, true);
  check(await until(() => view.offer), 'files from a conversation on another device ask first');
  rt.decide(view.offer.id, true);
  check(await sending === Phase.Complete && view.recent.length === 1 && kit.sha(view.recent[0].path) === kit.sha(src.slice(7)), 'and arrive as ordinary files');
  check((await rt.conversations.records('peer')).length === 0, 'without a conversation');
  rt.send([src], rt.state.peers[0]);
  check(await until(() => peer.received.length === 1) && peer.chats.length === 0, 'sending files works, also outside a conversation');
  await until(() => !rt.files.active);
  // Text shared from another app.
  rt.share({ text: 'hola' });
  rt.chooseShared(rt.state.peers[0]);
  check(await until(() => view.notice === 'clipboard_share_text') && view.shared, 'shared text explains that it needs clipboard sync');
  // The clipboard also reaches phones and tablets: without chat there is no other way to send text.
  const reached = async chat => {
    const { ClipboardChannel } = load('network/ClipboardChannel', t => t.replace(/import \{ CHAT \}.*/, `const CHAT = ${chat};`));
    const c = new ClipboardChannel(() => info('me', 1), async () => { }), got = [];
    c.active = c.enabled = true;
    for (const [id, type] of [['pc', 'desktop'], ['tablet', 'mobile']]) {
      c.peers.set(id, { info: { ...info(id, 1), deviceType: type }, host: '127.0.0.1', online: true });
      c.connected.set(id, { send: async () => got.push(id) });
    }
    await c.send('hola');
    return got.join();
  };
  check(await reached(false) === 'pc,tablet', 'clipboard: every connected device');
  check(await reached(true) === 'pc', 'clipboard: only computers in the edition with chat, as before');
  for (const l of ['zh', 'en', 'es']) {
    const text = fs.readFileSync(REPO + `/harmonyOS/entry/src/main/resources/rawfile/privacy/${l}-files.txt`, 'utf8');
    check(text.length > 1000 && !/聊天|消息|对话|LocalSend|messag|mensaj|conversa|chat/i.test(text), 'policy without chat: ' + l);
  }
  for (const d of ['base', 'zh_CN', 'es_ES']) {
    const names = JSON.parse(fs.readFileSync(REPO + `/harmonyOS/entry/src/main/resources/${d}/element/string.json`, 'utf8')).string.map(s => s.name);
    check(['privacy_summary_files', 'timed_receive_help_files', 'clipboard_share_text', 'clipboard_no_device'].every(n => names.includes(n)), 'texts: ' + d);
  }
  await rt.http.stop();
  await sleep(50);
})().then(kit.report, kit.crash);
