// Registering with the web service, against the real service code in web/api.mjs.
const path = require('path'), crypto = require('crypto'), { pathToFileURL } = require('url');
const kit = require('./kit.cjs');
const { REPO, check, stubs, load } = kit;
(async () => {
  let e;
  const { DatabaseSync } = require('node:sqlite');
  const { api, tables, migrate } = await import(pathToFileURL(path.join(REPO, 'web/api.mjs')));
  const db = new DatabaseSync(':memory:');
  tables.forEach(t => db.exec(t));
  const run = (s, ...v) => db.prepare(s).run(...v);
  migrate(run);
  const store = { get: (s, ...v) => db.prepare(s).get(...v), all: (s, ...v) => db.prepare(s).all(...v), run, transaction: f => f() };
  let lose = false;
  stubs['@kit.NetworkKit'].connection = { removeCustomDnsRule: async () => { }, addCustomDnsRule: async () => { }, getAddressesByName: async () => [] };
  stubs['@kit.NetworkKit'].http = { RequestMethod: {}, HttpDataType: {}, createHttp: () => ({ destroy() { }, request: async (u, o) => {
        const s = await api(new Request(u.replace(/^https:\/\/[^/]+/, 'https://t'), { method: 'POST', headers: o.header, body: o.extraData }), store, '', '1.2.3.4');
        const body = await s.text();
        if (lose) throw { code: 2300006 };
        return { responseCode: s.status, result: body };
      } }) };
  const mem = {}, prefs = { getSync: (k, d) => k in mem ? mem[k] : d, putSync: (k, v) => mem[k] = v, deleteSync: k => delete mem[k], flush: async () => { } };
  const { WebConnection } = load('common/WebConnection');
  const w = new WebConnection(prefs);
  const id = crypto.randomUUID();
  lose = true;
  await w.enroll('https://t', '', id, 'Mate', 'phone').catch(() => { });
  lose = false;
  e = undefined;
  try {
    await w.enroll('https://t', '', id, 'Mate', 'phone');
  }
  catch (x) {
    e = x;
  }
  check(!e && w.enrolled, 'web pairing: retry after a lost answer works (' + (e ? e.message : 'ok') + ')');
  run('DELETE FROM devices');
  e = undefined;
  try {
    await w.issue();
  }
  catch (x) {
    e = x;
  }
  check(e?.message === 'web_err_unpaired' && !w.enrolled, 'web pairing: a device the service forgot can register again');
  e = undefined;
  try {
    await w.enroll('https://t', '', id, 'Mate', 'phone');
    await w.issue();
  }
  catch (x) {
    e = x;
  }
  check(!e, 'web pairing: … and gets a new code');
})().then(kit.report, kit.crash);
