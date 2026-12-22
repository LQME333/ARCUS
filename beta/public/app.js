'use strict';
const $ = s => document.querySelector(s);
const T = {
  zh: {},
  es: {
    add: 'Añadir dispositivo', welcome: 'Empieza con Arcus', welcome_text: 'Los dispositivos se conectan directamente, el contenido va cifrado de extremo a extremo y el servidor solo los presenta.',
    this_name: 'Nombre de este dispositivo', invite_found: 'Tienes una invitación. Puedes unirte ahora.', join: 'Unirse', create: 'Crear mi grupo de dispositivos',
    have_link: 'Tengo un enlace de invitación', devices: 'Mis dispositivos', empty: 'Aún no hay otros dispositivos. Pulsa «Añadir dispositivo» y escanea o abre el enlace en el otro.',
    pick: 'Elige un dispositivo', attach: 'Enviar archivos', type: 'Escribe un mensaje', send: 'Enviar', add_title: 'Añadir dispositivo',
    add_text: 'Escanea el código con Arcus en otro dispositivo o abre este enlace en su navegador.', copy: 'Copiar', done: 'Listo',
    this_device: 'Este dispositivo', name: 'Nombre', save: 'Guardar', delete_device: 'Eliminar dispositivo', online: 'En línea', offline: 'Sin conexión',
    rename: 'Cambiar nombre', copied: 'Enlace copiado', expires: 'Caduca en %s · un solo uso', expired: 'Enlace caducado. Cierra y vuelve a abrir.',
    del_self_help: 'Este navegador saldrá del grupo y se borrarán sus mensajes guardados aquí.', del_peer_help: 'El dispositivo saldrá del grupo y se borrará esta conversación en este navegador.',
    confirm1: '¿Eliminar «%s»?', confirm2: 'Esta acción no se puede deshacer. ¿Eliminar definitivamente?', removed: 'Dispositivo eliminado', saved: 'Guardado',
    direct_fail: 'No se pudo conectar directamente. Comprueba que ambos estén en línea.', invalid_link: 'El enlace no es válido.', error: 'Algo salió mal: %s', sending: 'Enviando %s', receiving: 'Recibiendo %s'
  },
  en: {
    add: 'Add device', welcome: 'Get started with Arcus', welcome_text: 'Devices connect directly, content is end-to-end encrypted and the server only introduces them.',
    this_name: 'Name for this device', invite_found: 'You have an invitation. You can join now.', join: 'Join', create: 'Create my device group',
    have_link: 'I have an invitation link', devices: 'My devices', empty: 'No other devices yet. Tap “Add device” and scan or open the link on the other one.',
    pick: 'Choose a device', attach: 'Send files', type: 'Type a message', send: 'Send', add_title: 'Add device',
    add_text: 'Scan the code with Arcus on another device, or open this link in its browser.', copy: 'Copy', done: 'Done',
    this_device: 'This device', name: 'Name', save: 'Save', delete_device: 'Delete device', online: 'Online', offline: 'Offline',
    rename: 'Rename', copied: 'Link copied', expires: 'Expires in %s · single use', expired: 'Link expired. Close and open again.',
    del_self_help: 'This browser leaves the group and its messages stored here are deleted.', del_peer_help: 'The device leaves the group and this conversation is deleted from this browser.',
    confirm1: 'Delete “%s”?', confirm2: 'This can’t be undone. Delete permanently?', removed: 'Device deleted', saved: 'Saved',
    direct_fail: 'Couldn’t connect directly. Check that both are online.', invalid_link: 'That link isn’t valid.', error: 'Something went wrong: %s', sending: 'Sending %s', receiving: 'Receiving %s'
  }
};
const ZH = {
  online: '在线', offline: '离线', rename: '改名', copied: '链接已复制', expires: '%s 后过期 · 只能使用一次', expired: '链接已过期，请关闭后重新打开。',
  del_self_help: '这个浏览器会退出设备组，保存在这里的消息也会删除。', del_peer_help: '这台设备会退出设备组，这个浏览器里与它的聊天记录也会删除。',
  confirm1: '删除「%s」？', confirm2: '此操作无法撤销。确定永久删除？', removed: '设备已删除', saved: '已保存',
  direct_fail: '无法直接连接，请确认两台设备都在线。', invalid_link: '链接无效。', error: '出错了：%s', sending: '正在发送 %s', receiving: '正在接收 %s'
};
const lang = (navigator.language || 'zh').slice(0, 2);
const table = T[lang] || T.zh;
const t = (key, ...args) => {
  let text = table[key] ?? ZH[key] ?? document.querySelector(`[data-t="${key}"]`)?.dataset.zh ?? key;
  for (const arg of args) text = text.replace('%s', arg);
  return text;
};
document.querySelectorAll('[data-t]').forEach(el => { el.dataset.zh = el.textContent; if (table[el.dataset.t]) el.textContent = table[el.dataset.t]; });
document.querySelectorAll('[data-t-placeholder]').forEach(el => { if (table[el.dataset.tPlaceholder]) el.placeholder = table[el.dataset.tPlaceholder]; });
document.querySelectorAll('[data-t-title]').forEach(el => { if (table[el.dataset.tTitle]) el.title = table[el.dataset.tTitle]; });
document.documentElement.lang = T[lang] ? lang : 'zh-CN';

const arcus = new ArcusP2P.Arcus();
let current = null, inviteTimer = 0, settingsTarget = null;
const toast = text => { const el = $('#toast'); el.textContent = text; el.classList.add('show'); clearTimeout(toast.timer); toast.timer = setTimeout(() => el.classList.remove('show'), 3200); };
const fail = e => toast(e.message === 'direct' ? t('direct_fail') : t('error', e.message));
const defaultName = () => {
  const ua = navigator.userAgent;
  const browser = /Edg\//.test(ua) ? 'Edge' : /Chrome\//.test(ua) ? 'Chrome' : /Firefox\//.test(ua) ? 'Firefox' : /Safari\//.test(ua) ? 'Safari' : 'Web';
  const os = /Android/.test(ua) ? 'Android' : /iPhone|iPad/.test(ua) ? 'iOS' : /Mac/.test(ua) ? 'Mac' : /Windows/.test(ua) ? 'Windows' : /HarmonyOS/.test(ua) ? 'HarmonyOS' : '';
  return os ? `${browser} · ${os}` : browser;
};

function show() {
  const ready = !!arcus.space;
  $('#welcome').hidden = ready; $('#workspace').hidden = !ready; $('#me').hidden = !ready;
  if (ready) { $('#myName').textContent = arcus.me.name || defaultName(); drawList(); drawChat(); }
}

function drawList() {
  const list = $('#list'); list.replaceChildren();
  for (const m of arcus.members) {
    const b = document.createElement('button'); b.type = 'button'; b.className = 'device' + (current === m.id ? ' active' : '');
    b.innerHTML = '<span class="dot"></span><span class="label"></span>';
    b.querySelector('.dot').classList.toggle('on', m.online);
    b.querySelector('.label').textContent = m.name;
    b.onclick = () => { current = m.id; $('#workspace').classList.add('opened'); drawList(); drawChat(); };
    list.append(b);
  }
  $('#empty').hidden = arcus.members.length > 0;
}

let drawSeq = 0, urls = [];
const shown = new Map(); // peer -> message keys already on screen, so only new bubbles animate
// Object URLs of the files on screen; each redraw lets go of the previous set instead of leaking one per file per redraw.
const blobUrl = blob => { const url = URL.createObjectURL(blob); urls.push(url); return url; };
async function drawChat() {
  const seq = ++drawSeq;
  const peer = arcus.members.find(m => m.id === current);
  $('#peerName').textContent = peer?.name || t('pick');
  $('#peerState').textContent = peer ? (peer.online ? t('online') : t('offline')) : '';
  $('#peerMenu').hidden = !peer; $('#composer').hidden = !peer;
  const list = $('#messages');
  if (!peer) { list.replaceChildren(); urls.forEach(URL.revokeObjectURL); urls = []; return; }
  const rows = await arcus.conversation(peer.id);
  if (seq !== drawSeq) return; // a newer redraw started while this one read storage
  const old = urls; urls = [];
  const seen = shown.get(peer.id) || new Set();
  list.replaceChildren(...rows.map(row => {
    const li = document.createElement('li'); li.className = row.out ? 'out' : 'in';
    if (shown.has(peer.id) && !seen.has(row.key)) li.classList.add('new');
    seen.add(row.key);
    if (row.kind === 'file') {
      const a = document.createElement('a'); a.className = 'file';
      a.textContent = row.body; a.download = row.body;
      const meta = document.createElement('small'); meta.textContent = size(row.size);
      if (row.blob) a.href = blobUrl(row.blob);
      if (row.blob && /^image\//.test(row.mime || '')) {
        const img = document.createElement('img'); img.src = a.href; img.alt = ''; li.append(img);
      }
      li.append(a, meta);
    } else li.textContent = row.body;
    return li;
  }));
  shown.set(peer.id, seen);
  old.forEach(URL.revokeObjectURL);
  list.scrollTop = list.scrollHeight;
}
const size = n => n < 1024 ? n + ' B' : n < 1048576 ? (n / 1024).toFixed(1) + ' KB' : (n / 1048576).toFixed(1) + ' MB';

function progress(label, value) {
  const bar = $('#progress');
  bar.hidden = value >= 1;
  bar.querySelector('div').style.width = (value * 100).toFixed(1) + '%';
  bar.querySelector('span').textContent = label;
}

arcus.addEventListener('members', () => { if (!arcus.members.some(m => m.id === current)) current = null; show(); });
arcus.addEventListener('message', e => { if (e.detail.peer === current) drawChat(); else toast(arcus.members.find(m => m.id === e.detail.peer)?.name + ': ' + e.detail.body); });
arcus.addEventListener('progress', e => { if (e.detail.peer === current) progress(t('receiving', e.detail.name), e.detail.value); });
arcus.addEventListener('status', e => { $('#status').className = 'status ' + e.detail; });
arcus.addEventListener('reset', () => { current = null; show(); });

$('#create').onclick = async () => {
  try { await arcus.create(location.origin, $('#deviceName').value.trim() || defaultName()); arcus.me.name = $('#deviceName').value.trim() || defaultName(); show(); arcus.connect(); }
  catch (e) { fail(e); }
};
async function joinWith(text) {
  const invite = ArcusP2P.parseInvite(text);
  if (!invite) { toast(t('invalid_link')); return; }
  try {
    await arcus.join(invite, $('#deviceName').value.trim() || defaultName());
    arcus.me.name = $('#deviceName').value.trim() || defaultName();
    history.replaceState(null, '', location.pathname); show(); arcus.connect();
  } catch (e) { fail(e); }
}
$('#joinNow').onclick = () => joinWith(location.href);
$('#joinLink').onclick = () => joinWith($('#linkInput').value);

$('#add').onclick = async () => {
  try {
    const { link, expires } = await arcus.invite(location.origin);
    const qr = qrcode(0, 'M'); qr.addData(link); qr.make();
    $('#qr').innerHTML = qr.createSvgTag({ cellSize: 5, margin: 2, scalable: true });
    $('#inviteLink').value = link;
    clearInterval(inviteTimer);
    const tick = () => {
      const left = Math.max(0, expires - Date.now());
      $('#inviteExpiry').textContent = left ? t('expires', `${Math.floor(left / 60000)}:${String(Math.floor(left / 1000) % 60).padStart(2, '0')}`) : t('expired');
      $('#qr').classList.toggle('stale', !left);
    };
    tick(); inviteTimer = setInterval(tick, 1000);
    $('#inviteDialog').showModal();
  } catch (e) { fail(e); }
};
$('#copy').onclick = async () => { await navigator.clipboard?.writeText($('#inviteLink').value).catch(() => {}); $('#inviteLink').select(); toast(t('copied')); };
document.querySelectorAll('[data-close]').forEach(b => { b.onclick = () => { clearInterval(inviteTimer); b.closest('dialog').close(); }; });

function openSettings(target) {
  settingsTarget = target;
  const peer = arcus.members.find(m => m.id === target);
  $('#settingsTitle').textContent = peer ? peer.name : t('this_device');
  $('#renameInput').value = peer ? peer.name : $('#myName').textContent;
  $('#deleteHelp').textContent = peer ? t('del_peer_help') : t('del_self_help');
  $('#settingsDialog').showModal();
}
$('#myName').onclick = () => openSettings(null);
$('#peerMenu').onclick = () => current && openSettings(current);
$('#renameSave').onclick = async () => {
  const name = $('#renameInput').value.trim();
  if (!name) return;
  try { await arcus.rename(name, settingsTarget || undefined); if (!settingsTarget) { arcus.me.name = name; $('#myName').textContent = name; } toast(t('saved')); $('#settingsDialog').close(); }
  catch (e) { fail(e); }
};
$('#deleteBtn').onclick = async () => {
  const label = settingsTarget ? arcus.members.find(m => m.id === settingsTarget)?.name : $('#myName').textContent;
  if (!confirm(t('confirm1', label))) return;
  if (!confirm(t('confirm2'))) return;
  try { await arcus.remove(settingsTarget || undefined); $('#settingsDialog').close(); toast(t('removed')); if (settingsTarget === current) current = null; show(); }
  catch (e) { fail(e); }
};

$('#back').onclick = () => $('#workspace').classList.remove('opened');
$('#composer').onsubmit = async e => {
  e.preventDefault();
  const text = $('#draft').value.trim();
  if (!text || !current) return;
  // What was typed while the message was on its way stays.
  try { await arcus.sendText(current, text); if ($('#draft').value.trim() === text) $('#draft').value = ''; drawChat(); } catch (err) { fail(err); }
};
$('#file').onchange = async () => {
  // Every file goes to the device it was chosen for, also when another conversation is opened meanwhile.
  const files = [...$('#file').files], to = current; $('#file').value = '';
  if (!to) return;
  for (const file of files) {
    try { await arcus.sendFile(to, file, v => progress(t('sending', file.name), v)); drawChat(); }
    catch (err) { progress('', 1); fail(err); break; }
  }
};

(async () => {
  $('#deviceName').value = defaultName();
  const ready = await arcus.load();
  const invite = ArcusP2P.parseInvite(location.href);
  if (!ready && invite) { $('#joinBox').hidden = false; $('#startBox').hidden = true; }
  show();
  if (ready) arcus.connect();
})();
