'use strict';
// The languages of Arcus Web. The first language of the browser that is one of these, or English; the choice made in
// the header goes first and is remembered.
const TEXT={
 en:{
  language:'Language',settings:'Settings',refresh:'Refresh',refreshed:'Up to date',
  pair_title:'Pair this browser',pair_1:'In Arcus on your computer or phone, press “Web” (“远程” in Chinese).',
  pair_2:'Scan the QR code it shows with your phone, or type the 8-digit code here.',
  pair_3:'This browser can then exchange messages and files with your devices.',
  scan:'Press the scan button in Arcus on your Android phone and point it at this code, then press “Connect”. The phone’s camera works too.',scan_done:'Scanned. Now press “Connect” in Arcus on your phone.',
  scan_expired:'This QR code has expired.',scan_refused:'Not connected: “Cancel” was pressed on the phone.',scan_new:'New QR code',scan_label:'QR code to connect this browser',
  or:'or',scan_code:'In Arcus on your computer or phone, press “Web” (“远程” in Chinese) and type the 8-digit code here.',
  link_title:'Connect a browser',link_text:'This QR code connects the browser it is shown in to Arcus on this phone. Open Arcus and press “Connect”.',link_open:'Open Arcus',
  link_need:'It needs Arcus 1.0.7 or later for Android.',link_get:'Download Arcus',
  link_in_app:'This app cannot open Arcus. Open Arcus yourself, press its scan button and scan the code again.',
  link_other:'Only Arcus for Android can read this QR code. To connect the browser, press “Web” in Arcus on any of your devices and type the 8-digit code in the page.',
  link_bad:'This link is not complete. Scan the QR code again.',
  code:'Pairing code',pair:'Pair',already:'This browser is already paired.',
  hint:'Don’t have Arcus? Get it free for Mac, Windows, Linux and Android at arcus-site.arcus-lqme.workers.dev. Files stay on the server for 7 days.',
  this_browser:'This browser',device_name:'Device name',save:'Save',name_saved:'Device name saved',
  leave_text:'Deleting it removes this browser from the list on all your devices, together with its messages and files on the server.',
  leave:'Delete this browser',left:'This browser was deleted',
  leave_1:'Delete this browser?\n\nIt disappears from the list on all your devices, and its messages and files on the server are deleted too.',
  leave_2:'Are you sure? This cannot be undone. This browser will need a new pairing code to be used again.',
  my_devices:'My devices',no_devices:'No devices yet. In Arcus, press “Web” and join with the pairing code.',
  back:'Back to devices',choose:'Choose a device',remove:'Remove this device',
  remove_ask:'Remove “%s”?\n\nStatus: %s. It disappears from the list on all your devices, and the messages with it are deleted.\nIf it is still in use, it can join again by pressing “Web” in its Arcus.',
  removed:'“%s” was removed',never_seen:'never seen online',
  drop:'Drop to send',send_file:'Send files',message:'Message',type_message:'Message',send:'Send',
  online:'Online',just_now:'Online just now',minutes:'Online %s min ago',hours:'Online %s h ago',days:'Online %s d ago',long_ago:'Not online for a long time',
  today:'Today',yesterday:'Yesterday',new_messages:'New messages',empty_chat:'No messages yet. Send one, or drop a file here.',
  downloading:'Downloading %s…',download:'Download',download_file:'Download %s',expired_file:'File expired (the server keeps files for 7 days)',
  in_app:'If the download does not start: the browser inside this app cannot save files. Open Arcus Web in your normal browser and pair it again.',
  files:'%s files',sending:'Sending %s…',sent:'%s files sent',unreadable:'The file could not be read (folders cannot be sent)',
  too_big:'“%s” is larger than 32 MB and cannot be sent from the web',not_sent:'“%s” was not sent: %s',not_sent_rest:' (%s more not sent)',
  unpaired:'This browser was removed by another of your devices. Pair it again.',
  offline:'Could not reach the Arcus service. Check your connection and try again.',slow:'The Arcus service took too long to answer. Check your connection and try again.',
  connecting:'Connecting to the Arcus service…',unavailable:'The Arcus service is not available right now%s. Try again later.',browser:'Browser'
 },
 zh:{
  language:'语言',settings:'设置',refresh:'刷新',refreshed:'已刷新',
  pair_title:'配对网页版',pair_1:'在电脑或手机的 Arcus 里点「远程」。',pair_2:'用手机扫那台设备上的二维码，或在这里输入 8 位配对码。',pair_3:'之后这个浏览器就能和你的设备互发消息和文件。',
  scan:'在安卓手机的 Arcus 里点「扫一扫」，对准这个二维码，再点「连接」。用手机相机扫也可以。',scan_done:'已扫码，请在手机的 Arcus 里点「连接」。',
  scan_expired:'二维码已过期。',scan_refused:'没有连接：手机上点了「取消」。',scan_new:'换一个二维码',scan_label:'用来连接这个浏览器的二维码',
  or:'或者',scan_code:'在电脑或手机的 Arcus 里点「远程」，把 8 位配对码输到这里。',
  link_title:'连接浏览器',link_text:'这个二维码用来把显示它的浏览器连接到这台手机的 Arcus。打开 Arcus，然后点「连接」。',link_open:'打开 Arcus',
  link_need:'需要安卓版 Arcus 1.0.7 或更新的版本。',link_get:'下载 Arcus',
  link_in_app:'当前应用打不开 Arcus。请自己打开 Arcus，点「扫一扫」，再扫一次。',
  link_other:'只有安卓版 Arcus 能识别这个二维码。要连接浏览器，请在你任意一台设备的 Arcus 里点「远程」，把 8 位配对码输到网页里。',
  link_bad:'链接不完整，请重新扫码。',
  code:'配对码',pair:'配对',already:'这个浏览器已经配对过了。',
  hint:'没有 Arcus？在 arcus-site.arcus-lqme.workers.dev 免费下载 Mac、Windows、Linux 和安卓版。附件在服务器上保留 7 天。',
  this_browser:'本浏览器',device_name:'设备名称',save:'保存',name_saved:'设备名称已保存',
  leave_text:'删除后，这个浏览器会从你所有设备的列表中消失，服务器上它的消息和附件也会一并删除。',leave:'删除此浏览器',left:'此浏览器已删除',
  leave_1:'删除此浏览器？\n\n它会从你所有设备的列表中消失，服务器上它的消息和附件也会一并删除。',leave_2:'再次确认：删除后无法恢复。之后这个浏览器需要新的配对码才能再次使用。',
  my_devices:'我的设备',no_devices:'还没有设备。在 Arcus 里点「远程」并用配对码加入。',back:'返回设备列表',choose:'选择设备',remove:'移除此设备',
  remove_ask:'移除「%s」？\n\n状态：%s。移除后它会从你所有设备的列表中消失，和它之间的消息也会删除。\n如果它其实还在用，在它的 Arcus 里点「远程」就能重新加入。',
  removed:'已移除「%s」',never_seen:'没有在线记录',
  drop:'松开即可发送',send_file:'发送文件',message:'输入消息',type_message:'输入消息，回车发送',send:'发送',
  online:'在线',just_now:'刚刚在线',minutes:'%s 分钟前在线',hours:'%s 小时前在线',days:'%s 天前在线',long_ago:'很久没有上线',
  today:'今天',yesterday:'昨天',new_messages:'有新消息',empty_chat:'还没有消息。发一条试试，或者把文件拖到这里。',
  downloading:'正在下载 %s…',download:'点击下载',download_file:'下载 %s',expired_file:'附件已过期（服务器只保留 7 天）',
  in_app:'如果没有开始下载：当前应用的内置浏览器不支持保存附件，请在系统浏览器中打开 Arcus 网页版并重新配对。',
  files:'%s 个文件',sending:'正在发送 %s…',sent:'已发送 %s 个文件',unreadable:'无法读取文件（文件夹不能发送）',
  too_big:'「%s」超过 32 MB，网页版无法发送',not_sent:'「%s」没有发送：%s',not_sent_rest:'（后面的 %s 个文件也没有发送）',
  unpaired:'这个浏览器已被你的另一台设备移除，需要重新配对。',offline:'无法连接 Arcus 服务，请检查网络后重试。',slow:'连接 Arcus 服务超时，请检查网络后重试。',
  connecting:'正在连接 Arcus 服务…',unavailable:'Arcus 服务暂时不可用%s，请稍后重试。',browser:'浏览器'
 },
 es:{
  language:'Idioma',settings:'Ajustes',refresh:'Actualizar',refreshed:'Actualizado',
  pair_title:'Vincular este navegador',pair_1:'En Arcus, en tu ordenador o móvil, pulsa «Web» («远程» en chino).',
  pair_2:'Escanea con el móvil el código QR que aparece, o escribe aquí el código de 8 cifras.',pair_3:'Este navegador podrá intercambiar mensajes y archivos con tus dispositivos.',
  scan:'Pulsa el botón de escanear de Arcus en tu móvil Android, apunta a este código y pulsa «Conectar». También vale la cámara del móvil.',scan_done:'Escaneado. Ahora pulsa «Conectar» en Arcus, en tu móvil.',
  scan_expired:'Este código QR ha caducado.',scan_refused:'No se ha conectado: en el móvil se pulsó «Cancelar».',scan_new:'Otro código QR',scan_label:'Código QR para conectar este navegador',
  or:'o',scan_code:'En Arcus, en tu ordenador o móvil, pulsa «Web» («远程» en chino) y escribe aquí el código de 8 cifras.',
  link_title:'Conectar un navegador',link_text:'Este código QR conecta el navegador que lo muestra con el Arcus de este móvil. Abre Arcus y pulsa «Conectar».',link_open:'Abrir Arcus',
  link_need:'Hace falta Arcus 1.0.7 o posterior para Android.',link_get:'Descargar Arcus',
  link_in_app:'Esta aplicación no puede abrir Arcus. Abre tú Arcus, pulsa su botón de escanear y vuelve a escanear el código.',
  link_other:'Este código QR solo lo lee Arcus para Android. Para conectar el navegador, pulsa «Web» en Arcus, en cualquiera de tus dispositivos, y escribe en la página el código de 8 cifras.',
  link_bad:'El enlace no está completo. Vuelve a escanear el código QR.',
  code:'Código de vinculación',pair:'Vincular',already:'Este navegador ya está vinculado.',
  hint:'¿No tienes Arcus? Descárgalo gratis para Mac, Windows, Linux y Android en arcus-site.arcus-lqme.workers.dev. Los archivos se guardan 7 días en el servidor.',
  this_browser:'Este navegador',device_name:'Nombre del dispositivo',save:'Guardar',name_saved:'Nombre guardado',
  leave_text:'Al eliminarlo, este navegador desaparece de la lista de todos tus dispositivos, junto con sus mensajes y archivos en el servidor.',
  leave:'Eliminar este navegador',left:'Este navegador se ha eliminado',
  leave_1:'¿Eliminar este navegador?\n\nDesaparecerá de la lista de todos tus dispositivos y se borrarán sus mensajes y archivos en el servidor.',
  leave_2:'¿Seguro? No se puede deshacer. Este navegador necesitará un código nuevo para volver a usarse.',
  my_devices:'Mis dispositivos',no_devices:'Aún no hay dispositivos. En Arcus, pulsa «Web» y únete con el código.',back:'Volver a los dispositivos',choose:'Elige un dispositivo',remove:'Quitar este dispositivo',
  remove_ask:'¿Quitar «%s»?\n\nEstado: %s. Desaparecerá de la lista de todos tus dispositivos y se borrarán los mensajes con él.\nSi todavía se usa, puede volver a unirse pulsando «Web» en su Arcus.',
  removed:'Se ha quitado «%s»',never_seen:'sin registro de conexión',
  drop:'Suelta para enviar',send_file:'Enviar archivos',message:'Mensaje',type_message:'Mensaje',send:'Enviar',
  online:'En línea',just_now:'En línea ahora mismo',minutes:'En línea hace %s min',hours:'En línea hace %s h',days:'En línea hace %s d',long_ago:'Sin conexión desde hace mucho',
  today:'Hoy',yesterday:'Ayer',new_messages:'Mensajes nuevos',empty_chat:'Aún no hay mensajes. Envía uno o suelta aquí un archivo.',
  downloading:'Descargando %s…',download:'Descargar',download_file:'Descargar %s',expired_file:'Archivo caducado (el servidor los guarda 7 días)',
  in_app:'Si la descarga no empieza: el navegador de esta aplicación no puede guardar archivos. Abre Arcus Web en tu navegador habitual y vuelve a vincularlo.',
  files:'%s archivos',sending:'Enviando %s…',sent:'%s archivos enviados',unreadable:'No se pudo leer el archivo (las carpetas no se pueden enviar)',
  too_big:'«%s» supera los 32 MB y no se puede enviar desde la web',not_sent:'No se envió «%s»: %s',not_sent_rest:' (tampoco los %s siguientes)',
  unpaired:'Otro de tus dispositivos quitó este navegador. Vuelve a vincularlo.',
  offline:'No se pudo conectar con el servicio de Arcus. Revisa la conexión e inténtalo de nuevo.',slow:'El servicio de Arcus tardó demasiado en responder. Revisa la conexión e inténtalo de nuevo.',
  connecting:'Conectando con el servicio de Arcus…',unavailable:'El servicio de Arcus no está disponible ahora%s. Inténtalo más tarde.',browser:'Navegador'
 }
};
// What the service answers (always in Chinese; the apps rely on it) for the errors a person can run into here: [English, Spanish].
const ANSWERS={
 '设备名称须为 1–64 个字符':['The device name must have 1 to 64 characters.','El nombre debe tener entre 1 y 64 caracteres.'],
 '尝试过多，请在 5 分钟后重试':['Too many attempts. Try again in 5 minutes.','Demasiados intentos. Vuelve a probar en 5 minutos.'],
 '配对码不正确':['The pairing code is not correct.','El código no es correcto.'],
 '配对码已经使用':['This pairing code has already been used. Ask Arcus for a new one.','Este código ya se ha usado. Pide otro en Arcus.'],
 '配对码已过期':['This pairing code has expired. Ask Arcus for a new one.','Este código ha caducado. Pide otro en Arcus.'],
 '设备已移除':['That device has been removed.','Ese dispositivo se ha quitado.'],
 '此设备已解除配对':['That device is no longer paired.','Ese dispositivo ya no está vinculado.'],
 '只能移除网页设备，或 7 天以上没有上线的设备':['Only browsers, or devices not online for 7 days, can be removed.','Solo se pueden quitar navegadores o dispositivos sin conexión desde hace 7 días.'],
 '只能移除 7 天以上没有上线的设备':['Only devices not online for 7 days can be removed.','Solo se pueden quitar dispositivos sin conexión desde hace 7 días.'],
 '消息太长（最多 4096 字节，约 1300 个汉字），请分成几条发送':['The message is too long (4096 bytes at most). Split it into several.','El mensaje es demasiado largo (4096 bytes como máximo). Divídelo en varios.'],
 '文件名包含无效字符':['The file name has characters that are not allowed.','El nombre del archivo tiene caracteres no permitidos.'],
 '文件名过长，请缩短后重试（最多 220 个 UTF-8 字节）':['The file name is too long. Shorten it and try again.','El nombre del archivo es demasiado largo. Acórtalo e inténtalo de nuevo.'],
 '单文件上限为 32 MiB':['Files can be up to 32 MB.','Los archivos pueden ocupar 32 MB como máximo.'],
 '这台设备 7 天内发送的附件已达 256 MiB 上限，请稍后再发':['This device has reached its limit of 256 MB of files in 7 days. Try again later.','Este dispositivo ha llegado al límite de 256 MB de archivos en 7 días. Inténtalo más tarde.'],
 '服务器存储空间已满，请稍后再试':['The server storage is full. Try again later.','El almacenamiento del servidor está lleno. Inténtalo más tarde.'],
 '附件不存在或已过期（服务器只保留 7 天）':['The file does not exist or has expired (the server keeps files for 7 days).','El archivo no existe o ha caducado (el servidor los guarda 7 días).'],
 '内容过大':['That is too large to send.','Es demasiado grande para enviarlo.'],
 '服务暂时不可用':['The Arcus service is not available right now. Try again later.','El servicio de Arcus no está disponible ahora. Inténtalo más tarde.']
};
let language=(navigator.languages||[navigator.language]).map(l=>String(l).slice(0,2).toLowerCase()).find(l=>TEXT[l])||'en';
try{const saved=localStorage.getItem('arcus.language');if(Object.hasOwn?.(TEXT,saved)??TEXT[saved])language=saved}catch{}
/** The text for `key` in the current language, with each %s replaced by the next value. */
const t=(key,...values)=>(TEXT[language][key]??TEXT.en[key]).replace(/%s/g,()=>values.shift()??'');
/** An answer of the service in the current language. One without a translation is shown as it came. */
const answer=message=>language==='zh'?message:ANSWERS[message]?.[language==='es'?1:0]??message;
function translate(){
  document.documentElement.lang=language==='zh'?'zh-CN':language;
  for(const e of document.querySelectorAll('[data-t]'))e.textContent=t(e.dataset.t);
  for(const e of document.querySelectorAll('[data-label]')){const text=t(e.dataset.label);e.setAttribute('aria-label',text);if(e.tagName!=='TEXTAREA'&&e.type!=='file')e.title=text}
  for(const e of document.querySelectorAll('[data-hint]'))e.placeholder=t(e.dataset.hint);
}
