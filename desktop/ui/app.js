'use strict';
const $ = s => document.querySelector(s);
const L = {
  es: { remote: 'Remoto (Beta)', nearby: 'Dispositivos cercanos', searching: 'Buscando dispositivos en la misma Wi‑Fi…', activity: 'Transferencia',
    received: 'Archivos recibidos', open_folder: 'Abrir carpeta', no_files: 'Los archivos recibidos aparecerán aquí.', decline: 'Rechazar', accept: 'Aceptar',
    settings: 'Ajustes', device_name: 'Nombre del dispositivo', save: 'Guardar', auto_save: 'Aceptar archivos automáticamente', change: 'Cambiar', done: 'Listo',
    send: 'Enviar archivos', wants: '%s quiere enviarte %s archivo(s)', sending: 'Enviando %s', receiving: 'Recibiendo de %s · %s/%s',
    port_moved: 'Otra app (por ejemplo LocalSend) usa el puerto 53317; Arcus usa ahora el %s.', network_issue: 'La red local no está disponible (%s). Revisa el cortafuegos o cierra la app que usa el puerto.',
    sent: 'Enviado', failed: 'No se pudo enviar (%s)', busy: 'Hay otra transferencia en curso', declined: 'El otro dispositivo lo rechazó' },
  en: { remote: 'Remote (Beta)', nearby: 'Nearby devices', searching: 'Looking for devices on the same Wi‑Fi…', activity: 'Transfer',
    received: 'Received files', open_folder: 'Open folder', no_files: 'Files you receive appear here.', decline: 'Decline', accept: 'Accept',
    settings: 'Settings', device_name: 'Device name', save: 'Save', auto_save: 'Accept files automatically', change: 'Change', done: 'Done',
    send: 'Send files', wants: '%s wants to send you %s file(s)', sending: 'Sending %s', receiving: 'Receiving from %s · %s/%s',
    port_moved: 'Another app (for example LocalSend) uses port 53317, so Arcus now uses %s.', network_issue: 'Local network unavailable (%s). Check the firewall or close the app using the port.',
    sent: 'Sent', failed: 'Couldn’t send (%s)', busy: 'Another transfer is in progress', declined: 'The other device declined' }
};
const ZH = { port_moved: '端口 53317 已被其他应用（例如 LocalSend）占用，Arcus 已改用 %s 端口。', network_issue: '局域网功能不可用（%s）。请检查防火墙或关闭占用端口的应用。', send: '发送文件', wants: '%s 想发送 %s 个文件给你', sending: '正在发送 %s', receiving: '正在接收 %s · %s/%s',
  sent: '已发送', failed: '发送失败（%s）', busy: '有其他传输正在进行', declined: '对方拒绝了' };
const lang = (window.arcus.language || 'zh').slice(0, 2);
const table = L[lang] || {};
const t = (k, ...a) => { let s = table[k] ?? ZH[k] ?? k; for (const x of a) s = s.replace('%s', x); return s; };
document.querySelectorAll('[data-t]').forEach(el => { if (table[el.dataset.t]) el.textContent = table[el.dataset.t]; });
document.documentElement.lang = L[lang] ? lang : 'zh-CN';

const ICONS = {
  desktop: '<svg viewBox="0 0 24 24"><rect x="3" y="4" width="18" height="12" rx="2"/><path d="M8 20h8M12 16v4"/></svg>',
  laptop: '<svg viewBox="0 0 24 24"><rect x="5" y="5" width="14" height="10" rx="1.5"/><path d="M2 19h20"/></svg>',
  mobile: '<svg viewBox="0 0 24 24"><rect x="7" y="2.5" width="10" height="19" rx="2.5"/><path d="M11 18.5h2"/></svg>',
  web: '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c3 3.5 3 14.5 0 18M12 3c-3 3.5-3 14.5 0 18"/></svg>'
};
const toast = text => { const el = $('#toast'); el.textContent = text; el.classList.add('show'); clearTimeout(toast.t); toast.t = setTimeout(() => el.classList.remove('show'), 3500); };
let state = {}, offerId = null;

function drawPeers(peers) {
  const box = $('#peers'); box.replaceChildren();
  for (const p of peers) {
    const row = document.createElement('div'); row.className = 'peer';
    row.innerHTML = `<span class="glyph">${ICONS[p.type] || ICONS.desktop}</span><div class="who"><strong></strong><span class="muted small"></span></div>`;
    row.querySelector('strong').textContent = p.alias;
    row.querySelector('.small').textContent = '● ' + p.host;
    const b = document.createElement('button'); b.className = 'primary'; b.textContent = t('send');
    b.onclick = async () => {
      b.disabled = true;
      const r = await window.arcus.send(p.id);
      b.disabled = false;
      if (r.ok) toast(t('sent'));
      else if (!r.canceled) toast(r.error === 'busy' ? t('busy') : r.error === '403' ? t('declined') : t('failed', r.error));
      $('#activity').hidden = true;
    };
    row.append(b); box.append(row);
  }
  $('#searching').hidden = peers.length > 0;
}
const size = n => n < 1024 ? n + ' B' : n < 1048576 ? (n / 1024).toFixed(1) + ' KB' : (n / 1048576).toFixed(1) + ' MB';
function progress(label, value) {
  $('#activity').hidden = value >= 1;
  $('#activity .progress div').style.width = (value * 100).toFixed(1) + '%';
  $('#progressLabel').textContent = label;
}

window.arcus.onPeers(drawPeers);
window.arcus.onProgress(p => {
  if (p.direction === 'out') progress(t('sending', p.name || ''), p.done ? 1 : p.sent / Math.max(1, p.total));
  else progress(t('receiving', p.from, p.done, p.total), p.finished ? 1 : p.done / Math.max(1, p.total));
});
window.arcus.onReceived(f => {
  const li = document.createElement('li');
  li.innerHTML = '<button class="file"><strong></strong><span class="muted small"></span></button>';
  li.querySelector('strong').textContent = f.name;
  li.querySelector('.small').textContent = `${f.from} · ${size(f.size)}`;
  li.querySelector('button').onclick = () => window.arcus.reveal(f.path);
  $('#files').prepend(li); $('#noFiles').hidden = true;
});
window.arcus.onOffer(o => {
  offerId = o.id;
  $('#offerTitle').textContent = t('wants', o.from, o.files.length);
  $('#offerFiles').replaceChildren(...o.files.slice(0, 8).map(f => { const li = document.createElement('li'); li.textContent = `${f.name} · ${size(f.size)}`; return li; }));
  $('#offer').showModal();
});
window.arcus.onOfferClosed(id => { if (id === offerId) $('#offer').close(); });
window.arcus.onIssue(code => {
  $('#issue').hidden = false;
  const port = /^port:(\d+)$/.exec(code);
  $('#issue').textContent = port ? t('port_moved', port[1]) : t('network_issue', code);
});
$('#accept').onclick = () => { window.arcus.answer(offerId, true); $('#offer').close(); };
$('#decline').onclick = () => { window.arcus.answer(offerId, false); $('#offer').close(); };
$('#remote').onclick = () => window.arcus.remote();
$('#openFolder').onclick = () => window.arcus.openFolder();

function apply(s) {
  state = s; $('#alias').textContent = s.alias; $('#nameInput').value = s.alias;
  $('#autoSave').checked = s.autoSave; $('#folder').textContent = s.saveDir;
}
$('#settingsBtn').onclick = () => $('#settings').showModal();
$('#closeSettings').onclick = () => $('#settings').close();
$('#saveName').onclick = async () => apply(await window.arcus.rename($('#nameInput').value));
$('#autoSave').onchange = async () => apply(await window.arcus.autoSave($('#autoSave').checked));
$('#chooseFolder').onclick = async () => apply(await window.arcus.chooseFolder());
window.arcus.state().then(s => { apply(s); drawPeers(s.peers); });
