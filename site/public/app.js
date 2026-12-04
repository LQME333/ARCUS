'use strict';
// Download page: language switch, suggested platform and reveal-on-scroll.
const strings = {
  es: {
    nav_download: 'Descargar', nav_features: 'Funciones', nav_faq: 'Preguntas',
    hero_title: 'Pasa archivos entre<br>tus dispositivos, directo.',
    hero_text: 'Se encuentran solos en la misma Wi‑Fi. Sin cuentas, sin cables y sin pasar por la nube.',
    cta_download: 'Descargar gratis', cta_web: 'Abrir la versión web',
    hero_meta: '1.0.1 · macOS · Windows · Linux · Android · HarmonyOS · Web',
    dl_title: 'Descarga Arcus', privacy: 'Privacidad', dl_github: 'También puedes descargar todos los paquetes o ver el código fuente en <a href="https://github.com/LQME333/ARCUS/releases/latest">GitHub</a>.', dl_lead: 'Versión 1.0.1, gratis. Todas las plataformas se envían archivos y chatean entre sí.',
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
    nav_download: 'Download', nav_features: 'Features', nav_faq: 'FAQ',
    hero_title: 'Send files between<br>your devices, directly.',
    hero_text: 'Devices on the same Wi‑Fi find each other. No accounts, no cables, no cloud in between.',
    cta_download: 'Download free', cta_web: 'Open web version',
    hero_meta: '1.0.1 · macOS · Windows · Linux · Android · HarmonyOS · Web',
    dl_title: 'Download Arcus', privacy: 'Privacy', dl_github: 'You can also download every package or browse the source code on <a href="https://github.com/LQME333/ARCUS/releases/latest">GitHub</a>.', dl_lead: 'Version 1.0.1, free. Every platform can send files and chat with every other.',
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
const original = {};
document.querySelectorAll('[data-i18n]').forEach(el => { original[el.dataset.i18n] = el.innerHTML; });

function apply(lang) {
  const table = strings[lang] || {};
  document.querySelectorAll('[data-i18n]').forEach(el => {
    el.innerHTML = table[el.dataset.i18n] ?? original[el.dataset.i18n];
  });
  document.documentElement.lang = lang === 'zh' ? 'zh-CN' : lang;
  document.title = lang === 'es' ? 'Arcus · Archivos entre tus dispositivos' :
    lang === 'en' ? 'Arcus · Files between your devices' : 'Arcus · 在设备之间直接传文件';
}

const select = document.getElementById('lang');
const saved = localStorage.getItem('arcus.site.lang');
const guess = (navigator.language || 'zh').slice(0, 2);
const lang = saved || (['zh', 'es', 'en'].includes(guess) ? guess : 'en');
select.value = lang;
apply(lang);
select.addEventListener('change', () => { localStorage.setItem('arcus.site.lang', select.value); apply(select.value); });

// Highlight the download that matches this device.
const ua = navigator.userAgent;
const os = /HarmonyOS|OpenHarmony/i.test(ua) ? 'harmony' : /Android/i.test(ua) ? 'android' :
  /Windows/i.test(ua) ? 'windows' : /Linux|X11|CrOS/i.test(ua) && !/Android/i.test(ua) ? 'linux' : /Mac OS X|Macintosh/i.test(ua) && !/iPhone|iPad/i.test(ua) ? 'mac' : '';
const card = os && document.querySelector(`.card[data-os="${os}"]`);
if (card) {
  card.classList.add('suggested');
  const direct = card.querySelector('a.primary[download]');
  if (direct) document.getElementById('smart').href = direct.getAttribute('href');
}

const observer = 'IntersectionObserver' in window ? new IntersectionObserver(entries => {
  for (const entry of entries) if (entry.isIntersecting) { entry.target.classList.add('shown'); observer.unobserve(entry.target); }
}, { threshold: 0.12 }) : null;
document.querySelectorAll('.card, .feature, details').forEach(el => {
  if (observer) { el.classList.add('reveal'); observer.observe(el); }
});
