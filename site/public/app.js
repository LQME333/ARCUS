'use strict';
// Download page: language switch, suggested platform and reveal-on-scroll.
const strings = {
  zh: {
    nav_download: '下载', nav_screens: '截图', nav_features: '功能', nav_faq: '常见问题',
    hero_title: '在你的设备之间，<br>直接传文件。', hero_text: '同一个 Wi-Fi 下自动发现彼此，不用账号、不用数据线，也不经过云端。', cta_download: '免费下载', cta_web: '打开网页版',
    hero_meta: '版本 1.0.7，支持 macOS、Windows、Linux、Android、HarmonyOS 和网页版。', alt_pc: '电脑上的 Arcus：附近的设备和已接收的文件', alt_tablet: '平板上的 Arcus', alt_phone: '手机上的 Arcus：Mac、Windows、Linux 和安卓设备都在线',
    shots_title: '每台设备上都是同一个 Arcus', shots_lead: '手机、平板和电脑用同一套界面，换设备不用重新学。', tab_phone: '手机', tab_tablet: '平板',
    tab_pc: '电脑', cap_phone_devices: '同一个 Wi‑Fi 里的 Mac、Windows、Linux 和安卓设备自动出现。', cap_phone_chat: '给自己的电脑发消息，照片和文件一起发。', cap_tablet_home: '左边是附近的设备，右边是收到的文件。',
    cap_tablet_chat: '大屏上聊天，图片直接预览。', cap_dark: '跟随系统切换深色模式。', cap_pc_desktop: '在电脑上以小窗运行，可以固定在最前面。', cap_pc_chat: '收发消息和附件，记录保存在本机。',
    tab_web: '网页版', step_web_code: '在电脑或手机的 Arcus 里点「远程」，拿到 8 位配对码。', step_web_pair: '在 Chrome、Safari 等浏览器打开网页版，输入配对码。安卓版也可以直接点「扫一扫」，扫网页上的二维码。', step_web_chat: '配对后，浏览器和你的设备就能互发消息、照片和文件。',
    alt_phone_devices: '手机上的 Arcus 设备列表：Linux 笔记本、MacBook Air、Windows 台式机和安卓手机都在线', alt_phone_chat: '手机上的 Arcus 聊天：收到一张海边日落的照片和一个文件', alt_tablet_home: '平板上的 Arcus：左边是附近的设备，右边是已接收的文件', alt_tablet_chat: '平板上的 Arcus 聊天，图片直接显示预览',
    alt_tablet_dark: '平板上深色模式的 Arcus', alt_pc_desktop: '电脑桌面上的 Arcus 小窗：附近的设备和已接收的文件', alt_pc_chat: '电脑上的 Arcus 聊天，包含照片和文件', alt_pc_dark: '电脑上深色模式的 Arcus',
    alt_web_code: 'Arcus 的「远程」窗口，显示网页版网址和 8 位配对码 4791 3062', alt_web_pair: '浏览器里的 Arcus 网页版配对页，已输入配对码', alt_web_chat: '浏览器里的 Arcus 网页版，正在和手机聊天并收到一张照片', dl_title: '下载 Arcus',
    privacy: '隐私政策', dl_github: '也可以在 <a href="https://github.com/LQME333/ARCUS/releases/latest">GitHub</a> 下载所有安装包，或查看源代码。', dl_lead: '1.0.7 正式版，免费使用。所有平台之间都能互传文件和聊天。', req_mac: 'Apple 芯片 · macOS 26 或更高',
    note_mac: '首次打开如被拦截：系统设置 → 隐私与安全性 → 仍要打开。', req_android: 'Android 10 或更高', note_android: '安装时允许「来自此来源的应用」。装过 0.6.0 测试版的需先卸载。', req_harmony: 'HarmonyOS 6.0 或更高',
    soon_appgallery: '即将上架华为应用市场', note_harmony: '应用市场版使用局域网功能。HarmonyOS 4 及更早的华为手机请用安卓版。', req_windows: 'Windows 10 或更高 · x64 / ARM64', note_windows: '解压后运行 Arcus.exe。如出现「Windows 已保护你的电脑」，点「更多信息 → 仍要运行」。',
    req_linux: 'Ubuntu、Debian、Fedora 等 · x64 / ARM64', note_linux: '解压后在文件夹里运行 sudo ./install.sh，之后从应用菜单打开 Arcus。', web: '网页版', req_web: 'Chrome、Edge、Safari 及国内主流浏览器',
    open: '打开', note_web: '用电脑或手机上的 Arcus 配对后使用。', ft_title: '简单、快速、留在本地', f1_t: '自动发现',
    f1_d: '打开 Arcus，同一网络里的设备会自动出现。', f2_t: '大文件、多文件', f2_d: '一次最多 30 个文件，单个文件至少支持 1 GiB。', f3_t: '剪贴板同步',
    f3_d: '在一台设备上复制，在另一台上粘贴。可随时关闭。', f4_t: '设备聊天', f4_d: '给自己的设备发文字和附件，历史记录保存在本机。', f5_t: '离线也能排队',
    f5_d: '对方不在线时先排队，重新连上后自动发送。', f6_t: '数据不出局域网', f6_d: '设备之间直接传输，不需要注册账号。', faq_title: '常见问题',
    q1: 'Arcus 免费吗？', a1: '免费，所有功能都可以使用，也不需要注册账号。', q2: '需要连接互联网吗？', a2: '不需要。设备在同一个 Wi-Fi 下就能互相发现和传输。只有网页版需要联网。',
    q3: 'Mac 提示「无法打开」怎么办？', a3: 'Arcus 还没有经过 Apple 公证。打开「系统设置 → 隐私与安全性」，在下方点「仍要打开」即可。', q4: '网页版的数据安全吗？', a4: '网页版的消息会经过 Arcus 服务转发，只有你配对过的设备能收到。局域网内的传输始终不经过服务器。'
  },
  es: {
    nav_download: 'Descargar', nav_screens: 'Capturas', nav_features: 'Funciones', nav_faq: 'Preguntas',
    hero_title: 'Pasa archivos entre<br>tus dispositivos, directo.',
    hero_text: 'Se encuentran solos en la misma Wi‑Fi. Sin cuentas, sin cables y sin pasar por la nube.',
    cta_download: 'Descargar gratis', cta_web: 'Abrir la versión web',
    hero_meta: 'Versión 1.0.7 para macOS, Windows, Linux, Android, HarmonyOS y la web.',
    alt_pc: 'Arcus en un ordenador, con un móvil, un portátil y una tableta cerca', alt_tablet: 'Arcus en una tableta',
    alt_phone: 'Arcus en un teléfono: dispositivos Mac, Windows, Linux y Android conectados',
    shots_title: 'El mismo Arcus en cada dispositivo', shots_lead: 'Teléfono, tableta y ordenador comparten la misma interfaz: no hay nada nuevo que aprender.',
    tab_phone: 'Teléfono', tab_tablet: 'Tableta', tab_pc: 'Ordenador',
    cap_phone_devices: 'Los dispositivos Mac, Windows, Linux y Android de tu Wi‑Fi aparecen solos.',
    cap_phone_chat: 'Escribe a tu propio ordenador y envía fotos y archivos en el mismo chat.',
    cap_tablet_home: 'A la izquierda, los dispositivos cercanos; a la derecha, los archivos recibidos.',
    cap_tablet_chat: 'Chatea en pantalla grande con vista previa de imágenes.',
    cap_dark: 'Modo oscuro según el sistema.',
    cap_pc_desktop: 'En el ordenador funciona en una ventana pequeña que puedes fijar encima.',
    cap_pc_chat: 'Mensajes y adjuntos, con el historial guardado en el equipo.',
    tab_web: 'Web', step_web_code: 'En Arcus, en el ordenador o el teléfono, pulsa «Web» para obtener un código de 8 cifras.',
    step_web_pair: 'Abre la versión web en Chrome, Safari u otro navegador e introduce el código. Con Arcus para Android también puedes escanear el código QR de la página.',
    step_web_chat: 'Ya vinculados, el navegador y tus dispositivos se envían mensajes, fotos y archivos.',
    alt_phone_devices: 'Lista de dispositivos de Arcus en un teléfono: un portátil Linux, un MacBook Air, un PC con Windows y un móvil Android conectados',
    alt_phone_chat: 'Chat de Arcus en un teléfono: una foto de una puesta de sol y un archivo recibidos',
    alt_tablet_home: 'Arcus en una tableta: dispositivos cercanos a la izquierda y archivos recibidos a la derecha',
    alt_tablet_chat: 'Chat de Arcus en una tableta con la vista previa de una imagen',
    alt_tablet_dark: 'Arcus en modo oscuro en una tableta',
    alt_pc_desktop: 'Ventana pequeña de Arcus en el escritorio de un ordenador, con los dispositivos cercanos',
    alt_pc_chat: 'Chat de Arcus en un ordenador con mensajes y archivos',
    alt_pc_dark: 'Arcus en modo oscuro en un ordenador',
    alt_web_code: 'Ventana «Web» de Arcus con la dirección de la versión web y el código de vinculación 4791 3062',
    alt_web_pair: 'Página de vinculación de la versión web de Arcus en el navegador, con el código escrito',
    alt_web_chat: 'Versión web de Arcus en el navegador, chateando con un teléfono que ha enviado una foto',
    dl_title: 'Descarga Arcus', privacy: 'Privacidad', dl_github: 'También puedes descargar todos los paquetes o ver el código fuente en <a href="https://github.com/LQME333/ARCUS/releases/latest">GitHub</a>.', dl_lead: 'Versión 1.0.7, gratis. Todas las plataformas se envían archivos y chatean entre sí.',
    req_mac: 'Chip de Apple · macOS 26 o posterior', note_mac: 'Si macOS la bloquea: Ajustes del Sistema → Privacidad y seguridad → Abrir igualmente.',
    req_android: 'Android 10 o posterior', note_android: 'Permite instalar apps de esta fuente cuando Android lo pida. Si tenías la beta 0.6.0, desinstálala antes.',
    req_harmony: 'HarmonyOS 6.0 o posterior', soon_appgallery: 'Pronto en AppGallery', note_harmony: 'La versión de AppGallery usa la red local. En móviles Huawei con HarmonyOS 4 o anterior, usa la versión de Android.',
    req_windows: 'Windows 10 o posterior · x64 / ARM64', note_windows: 'Descomprime y abre Arcus.exe. Si aparece «Windows protegió tu PC», pulsa «Más información → Ejecutar de todas formas».',
    req_linux: 'Ubuntu, Debian, Fedora y otras · x64 / ARM64', note_linux: 'Descomprime y ejecuta sudo ./install.sh en la carpeta; después abre Arcus desde el menú de aplicaciones.',
    web: 'Versión web', req_web: 'Chrome, Edge, Safari y navegadores habituales', open: 'Abrir', note_web: 'Vincúlala desde Arcus en tu ordenador o teléfono.',
    ft_title: 'Simple, rápido y en local',
    f1_t: 'Descubrimiento automático', f1_d: 'Abre Arcus y los dispositivos de tu red aparecen solos.',
    f2_t: 'Archivos grandes y muchos', f2_d: 'Hasta 30 archivos por envío y al menos 1 GiB por archivo.',
    f3_t: 'Portapapeles compartido', f3_d: 'Copia en un dispositivo y pega en otro. Se desactiva cuando quieras.',
    f4_t: 'Chat entre dispositivos', f4_d: 'Envíate texto y adjuntos; el historial se queda en cada equipo.',
    f5_t: 'Cola sin conexión', f5_d: 'Si el otro equipo no está, el envío espera y sale al reconectar.',
    f6_t: 'Tus datos, en tu red', f6_d: 'Los dispositivos se conectan directamente y no necesitas cuenta.',
    faq_title: 'Preguntas frecuentes',
    q1: '¿Arcus es gratis?', a1: 'Sí. Todas las funciones están disponibles y no necesitas cuenta.',
    q2: '¿Necesito internet?', a2: 'No. Basta con que los dispositivos estén en la misma Wi‑Fi. Solo la versión web necesita conexión.',
    q3: 'macOS dice que no puede abrir Arcus', a3: 'Arcus aún no está notarizada por Apple. Abre Ajustes del Sistema → Privacidad y seguridad y pulsa «Abrir igualmente».',
    q4: '¿Es segura la versión web?', a4: 'Los mensajes de la versión web pasan por el servicio de Arcus y solo los reciben los dispositivos que vinculaste. Las transferencias en la red local nunca pasan por un servidor.'
  },
  en: {
    nav_download: 'Download', nav_screens: 'Screenshots', nav_features: 'Features', nav_faq: 'FAQ',
    hero_title: 'Send files between<br>your devices, directly.',
    hero_text: 'Devices on the same Wi‑Fi find each other. No accounts, no cables, no cloud in between.',
    cta_download: 'Download free', cta_web: 'Open web version',
    hero_meta: 'Version 1.0.7 for macOS, Windows, Linux, Android, HarmonyOS and the web.',
    alt_pc: 'Arcus on a computer, with a phone, a laptop and a tablet nearby', alt_tablet: 'Arcus on a tablet',
    alt_phone: 'Arcus on a phone: Mac, Windows, Linux and Android devices online',
    shots_title: 'The same Arcus on every device', shots_lead: 'Phone, tablet and computer share one interface, so there is nothing new to learn.',
    tab_phone: 'Phone', tab_tablet: 'Tablet', tab_pc: 'Computer',
    cap_phone_devices: 'Mac, Windows, Linux and Android devices on your Wi‑Fi show up on their own.',
    cap_phone_chat: 'Message your own computer and send photos and files in the same chat.',
    cap_tablet_home: 'Nearby devices on the left, received files on the right.',
    cap_tablet_chat: 'Chat on the big screen with image previews.',
    cap_dark: 'Dark mode follows your system.',
    cap_pc_desktop: 'On a computer it runs in a small window you can pin on top.',
    cap_pc_chat: 'Messages and attachments, with history kept on the device.',
    tab_web: 'Web', step_web_code: 'In Arcus on your computer or phone, tap “Web” to get an 8-digit code.',
    step_web_pair: 'Open the web version in Chrome, Safari or any browser and enter the code. With Arcus on Android you can scan the QR code of the page instead.',
    step_web_chat: 'Once paired, the browser and your devices send each other messages, photos and files.',
    alt_phone_devices: 'Arcus device list on a phone: a Linux laptop, a MacBook Air, a Windows PC and an Android phone online',
    alt_phone_chat: 'Arcus chat on a phone: a sunset photo and a file received',
    alt_tablet_home: 'Arcus on a tablet: nearby devices on the left and received files on the right',
    alt_tablet_chat: 'Arcus chat on a tablet with an image preview',
    alt_tablet_dark: 'Arcus in dark mode on a tablet',
    alt_pc_desktop: 'Small Arcus window on a computer desktop, with the nearby devices',
    alt_pc_chat: 'Arcus chat on a computer with messages and files',
    alt_pc_dark: 'Arcus in dark mode on a computer',
    alt_web_code: 'The Arcus “Web” window showing the web version address and the pairing code 4791 3062',
    alt_web_pair: 'The Arcus web pairing page in a browser with the code entered',
    alt_web_chat: 'Arcus web version in a browser, chatting with a phone that sent a photo',
    dl_title: 'Download Arcus', privacy: 'Privacy', dl_github: 'You can also download every package or browse the source code on <a href="https://github.com/LQME333/ARCUS/releases/latest">GitHub</a>.', dl_lead: 'Version 1.0.7, free. Every platform can send files and chat with every other.',
    req_mac: 'Apple silicon · macOS 26 or later', note_mac: 'If macOS blocks it: System Settings → Privacy & Security → Open Anyway.',
    req_android: 'Android 10 or later', note_android: 'Allow apps from this source when Android asks. If you had the 0.6.0 beta, uninstall it first.',
    req_harmony: 'HarmonyOS 6.0 or later', soon_appgallery: 'Coming to AppGallery', note_harmony: 'The AppGallery version uses your local network. Huawei phones on HarmonyOS 4 or earlier use the Android version.',
    req_windows: 'Windows 10 or later · x64 / ARM64', note_windows: 'Unzip and run Arcus.exe. If “Windows protected your PC” appears, choose “More info → Run anyway”.',
    req_linux: 'Ubuntu, Debian, Fedora and others · x64 / ARM64', note_linux: 'Unpack and run sudo ./install.sh in the folder, then open Arcus from the app menu.',
    web: 'Web version', req_web: 'Chrome, Edge, Safari and other common browsers', open: 'Open', note_web: 'Pair it from Arcus on your computer or phone.',
    ft_title: 'Simple, fast and local',
    f1_t: 'Automatic discovery', f1_d: 'Open Arcus and devices on your network show up on their own.',
    f2_t: 'Big files, many files', f2_d: 'Up to 30 files per send and at least 1 GiB per file.',
    f3_t: 'Shared clipboard', f3_d: 'Copy on one device, paste on another. Turn it off any time.',
    f4_t: 'Device chat', f4_d: 'Send yourself text and attachments; history stays on each device.',
    f5_t: 'Offline queue', f5_d: 'If the other device is away, the send waits and goes out when it is back.',
    f6_t: 'Your data stays home', f6_d: 'Devices connect directly and no account is needed.',
    faq_title: 'Questions',
    q1: 'Is Arcus free?', a1: 'Yes. Every feature is available and no account is needed.',
    q2: 'Do I need internet?', a2: 'No. Devices only need the same Wi‑Fi. Only the web version needs a connection.',
    q3: 'macOS says Arcus can’t be opened', a3: 'Arcus is not notarized by Apple yet. Open System Settings → Privacy & Security and choose “Open Anyway”.',
    q4: 'Is the web version secure?', a4: 'Web messages go through the Arcus service and only devices you paired receive them. Transfers on your local network never touch a server.'
  }
};
// Pictures made for every language (scripts/site-shots.mjs). The Chinese ones are directly in /img/shots/, and the
// phone and tablet have only those for now.
const LOCAL = /\/img\/shots\/(?:en\/|es\/)?((?:pc|web)-[\w-]+\.jpg)/g;

function apply(lang) {
  const table = strings[lang], folder = '/img/shots/' + (lang === 'zh' ? '' : lang + '/');
  document.querySelectorAll('[data-i18n]').forEach(el => {
    el.innerHTML = table[el.dataset.i18n];
  });
  document.querySelectorAll('[data-i18n-alt]').forEach(el => {
    el.alt = table[el.dataset.i18nAlt];
    for (const name of ['srcset', 'src']) {
      const now = el.getAttribute(name);
      if (!now) continue;
      const next = now.replace(LOCAL, (_, file) => folder + file);
      if (next !== now) el.setAttribute(name, next);
    }
  });
  // The privacy policy starts in Chinese; its English part has its own address.
  document.querySelectorAll('a[href^="/privacy"]').forEach(a => { a.href = lang === 'zh' ? '/privacy' : '/privacy#en'; });
  document.documentElement.lang = lang === 'zh' ? 'zh-CN' : lang;
  document.querySelector('.switch').setAttribute('aria-label', lang === 'es' ? 'Tipo de dispositivo' : lang === 'en' ? 'Device type' : '设备类型');
  document.title = lang === 'es' ? 'Arcus · Archivos entre tus dispositivos' :
    lang === 'en' ? 'Arcus · Send files and chat between Android, Windows, Mac and Linux' : 'Arcus · 在设备之间直接传文件';
}

const select = document.getElementById('lang');
// Some in-app browsers block site storage: the page then still works, it just does not remember the language.
const store = { get(key) { try { return localStorage.getItem(key); } catch { return null; } }, set(key, value) { try { localStorage.setItem(key, value); } catch {} } };
const saved = store.get('arcus.site.lang');
const known = [saved, ...(navigator.languages || [navigator.language])].map(l => String(l).slice(0, 2).toLowerCase());
const lang = known.find(l => strings[l]) || 'en';
select.value = lang;
apply(lang);
select.addEventListener('change', () => { store.set('arcus.site.lang', select.value); apply(select.value); });

// Highlight the download that matches this device.
const ua = navigator.userAgent;
// An iPad presents itself as a Mac, but no Mac has a touch screen.
const os = /HarmonyOS|OpenHarmony/i.test(ua) ? 'harmony' : /Android/i.test(ua) ? 'android' :
  /Windows/i.test(ua) ? 'windows' : /Linux|X11|CrOS/i.test(ua) && !/Android/i.test(ua) ? 'linux' : /Mac OS X|Macintosh/i.test(ua) && !/iPhone|iPad/i.test(ua) && !(navigator.maxTouchPoints > 1) ? 'mac' : '';
const card = os && document.querySelector(`.card[data-os="${os}"]`);
if (card) {
  card.classList.add('suggested');
  const direct = card.querySelector('a.primary[download]');
  if (direct) document.getElementById('smart').href = direct.getAttribute('href');
}

// Screenshot tour: phone / tablet / computer tabs, with arrow keys between tabs.
const tabs = [...document.querySelectorAll('.switch [role="tab"]')];
function show(tab) {
  for (const t of tabs) {
    const on = t === tab;
    t.setAttribute('aria-selected', on);
    t.tabIndex = on ? 0 : -1;
    document.getElementById(t.getAttribute('aria-controls')).hidden = !on;
  }
}
tabs.forEach((tab, i) => {
  tab.addEventListener('click', () => show(tab));
  tab.addEventListener('keydown', e => {
    const step = e.key === 'ArrowRight' ? 1 : e.key === 'ArrowLeft' ? -1 : 0;
    if (!step) return;
    const next = tabs[(i + step + tabs.length) % tabs.length];
    show(next); next.focus();
  });
});
// Open the tab for the visitor's own kind of device.
const kind = /iPad|Tablet|MatePad/i.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1) ? 'tablet' : /Mobile|Android|HarmonyOS/i.test(ua) ? 'phone' : 'pc';
show(document.getElementById('tab-' + kind));
