// A phone sharing its connection also announces itself through the hotspot, not only over mobile data.
const kit = require('./kit.cjs');
const { check, sleep, load, stubs } = kit;
const net = stubs['@kit.NetworkKit'].socket;
const state = { hotspot: false, mobile: true, open: 0, bound: [], shared: [], wide: [] };
net.constructMulticastSocketInstance = () => ({ setReuseAddress() { }, on() { }, off() { }, addMembership: async () => { }, setMulticastTTL: async () => { }, close: async () => { },
  send: async o => { if (!state.mobile) throw Error('no route'); state.wide.push(JSON.parse(Buffer.from(o.data).toString())); } });
net.constructUDPSocketInstance = () => {
  state.open++;
  let closed = false;
  return { bind: async a => { await sleep(5); if (!state.hotspot) throw Error('address not available'); state.bound.push(a.address); },
    send: async o => { if (closed || !state.hotspot) throw Error('gone'); state.shared.push({ to: o.address.address + ':' + o.address.port, info: JSON.parse(Buffer.from(o.data).toString()) }); },
    close: async () => { if (!closed) { closed = true; state.open--; } } };
};
(async () => {
  const { Discovery } = load('network/Discovery');
  const me = { alias: 'Mate', version: '2.0', deviceModel: 'phone', deviceType: 'mobile', fingerprint: 'A'.repeat(64), port: 53317, protocol: 'http', download: false, arcusChat: true };
  const d = new Discovery(() => ({ ...me }), () => { });
  await d.start();
  check(state.wide.length === 1 && state.shared.length === 0 && state.open === 0, 'on Wi-Fi: one ordinary announcement and nothing left open');
  state.hotspot = true;
  await d.announce();
  check(state.bound.join() === '192.168.43.1' && state.shared.length === 1 && state.shared[0].to === '224.0.0.167:53317', 'hotspot on: announced through it');
  check(state.shared[0]?.info.announce === true && state.shared[0]?.info.arcusChat === true && state.wide.length === 2, 'the same announcement also goes out as before');
  await d.announce();
  check(state.bound.length === 1 && state.open === 1, 'the hotspot socket is kept');
  state.mobile = false;
  check(await d.announce().then(() => true, () => false), 'hotspot without mobile data still works');
  state.hotspot = false;
  check(!await d.announce().then(() => true, () => false) && state.open === 0, 'no network at all is still reported, and the socket is closed');
  state.mobile = state.hotspot = true;
  await Promise.all([d.announce(), d.announce(), d.announce()]);
  check(state.open === 1, 'announcements at the same time leave one socket');
  await d.stop();
  check(state.open === 0, 'stopping closes it');
  const late = new Discovery(() => ({ ...me }), () => { });
  const starting = late.start().catch(() => { });
  await sleep(1);
  await late.stop();
  await starting;
  check(state.open === 0, 'stopping while it opens leaves nothing behind');
})().then(kit.report, kit.crash);
