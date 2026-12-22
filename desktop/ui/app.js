'use strict';
const $ = s => document.querySelector(s);
const el = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text !== undefined) e.textContent = text; return e; };

// ---- Text in three languages, same wording as the Mac and Android apps ----
const TEXT = {
  zh: {
    took_none: '对方没有接收任何文件', took_some: '对方只接收了部分文件', pin_required: '对方设备要求输入 PIN 码，请在那台设备的 LocalSend 设置中关闭 PIN 码后重试',
    secure_failed: '无法与对方设备建立安全连接，请在那台设备上重新打开 LocalSend 后重试', unreachable: '连不上对方设备，请确认它在同一 Wi-Fi 中并打开着 Arcus', file_unreadable: '无法读取文件，它可能已被移动、没有权限或正被其他程序占用', no_folders: '不能直接发送文件夹，请先压缩成 ZIP', too_long: '消息太长，请分段发送', save_failed: '无法保存，请检查磁盘空间和文件夹权限',
    folder_missing: '无法打开保存位置，请在设置中重新选择', receive_partial: '没有收完 %s 发来的文件（%s/%s）', receive_disk: '无法保存 %s 发来的文件，请检查保存位置和磁盘空间', web_err_expired: '附件已过期，服务器只保留 7 天。',
    update_unpacking: '下载完成，正在解压…', update_waiting: '下载完成。正在传输文件，传输结束后 Arcus 会自动更新并重新打开。', update_space: '磁盘空间不足，无法下载更新。请清理后重试',
    update_blocked: '更新已下载，但无法解压或启动，可能被安全软件拦截或磁盘空间不足。当前版本没有改动，可以稍后重试，或点「查看更新内容」手动下载。',
    update_incomplete: '更新没有完成，当前版本没有改动',
    update_incomplete_space: '更新时磁盘空间不足，所以没有替换文件。你的数据都在。请清理一些空间，然后再次更新。',
    update_incomplete_half: '更新中途被打断，还没有完成。你的数据都在。请重启电脑，再打开 Arcus，它会自动完成更新。',
    update_incomplete_text: 'Arcus 所在的文件夹正被其他程序占用（例如另一个 Arcus 或杀毒软件），所以没有替换文件。你的数据都在。请关闭那些程序或重启电脑，然后再次更新。',
    chat_filters: '查找与筛选', chat_search: '搜索消息或文件名', chat_all: '全部', chat_week: '最近 7 天', chat_month: '最近 30 天', chat_type: '文件类型', chat_storage: '本机占用：%s', chat_empty: '没有符合条件的记录', kind_text: '文字', kind_image: '图片', kind_video: '视频', kind_audio: '音频', kind_pdf: 'PDF', kind_document: '文档', kind_spreadsheet: '表格', kind_archive: '压缩包', kind_other: '其他',
    pin: '固定窗口', unpin: '取消固定窗口', login: '开机启动', login_error: '无法更改开机启动设置', web: '远程', settings: '设置', theme: '切换主题', dismiss: '关闭', close: '关闭', back: '返回', more: '更多', attach: '发送文件',
    nearby: '附近的设备', searching: '正在同一 Wi-Fi 中寻找设备…', received: '收到的文件', open_folder: '打开文件夹', no_files: '收到的文件会保存在这里。',
    clipboard: '同步剪贴板', clipboard_title: '同步剪贴板', clipboard_explain: '开启后，你在这台电脑上复制的文字会发送给附近同样开启了同步的 Arcus 设备，它们复制的文字也会出现在这里的剪贴板中。只同步文字，单次最多 1 MiB。', turn_on: '开启',
    clipboard_large: '剪贴板文本超过 1 MiB，未同步',
    send_short: '发送', send_files: '发送文件', chat: '聊天', online: '在线', offline: '离线', web_device: '网页', web_away: '网页 · 离线',
    choose_device: '选择一台设备，查看文件和聊天', no_messages: '还没有消息，可以发送文字或文件', message: '输入消息', device_offline: '设备不在线',
    no_chat: '这台设备不支持聊天，可以发送文件', clear_chat: '清空记录', clear_confirm: '删除本机上与它的消息和附件副本？', clear: '清空',
    delete_device: '删除设备', delete_title: '删除这台设备？', delete_local: '将删除本机上与这台设备的聊天记录和附件副本。如果它就在附近并打开着 Arcus，被重新发现后会再次出现。',
    delete_web: '这个网页设备会从所有电脑和手机的 Arcus 中移除，Arcus 服务器上它的消息和附件也会一并删除。本机上与它的聊天记录同样会删除。该浏览器需要重新配对才能再次使用。',
    delete_final_title: '确定永久删除？', delete_final: '此操作无法撤销。', rename: '改名', enter_name: '请输入名称', cancel: '取消',
    decline: '拒绝', accept: '接收', wants: '%s 想发送 %s 个文件给你', show_in_folder: '在文件夹中显示', missing: '文件已不存在', open_file: '打开',
    copy: '复制', copied: '已复制', save_as: '另存为…', saved: '已保存', remove: '移除', file_details: '文件详情', ok: '好', updates: '自动检查更新', updates_hint: '每天在 GitHub 上查看一次有没有新版本。', check_update: '检查更新', checking: '正在检查…', update_title: '有新版本 %s', update_text: '当前版本 %s。更新后聊天记录、设置和收到的文件都会保留。', update_notes: '查看更新内容', update_skip: '跳过这个版本', update_later: '稍后提醒', update_now: '立即更新', update_downloading: '正在下载…', update_restart: '下载完成，Arcus 将重新打开。', update_linux: '新版本已下载并解压到 %s。在这个文件夹里运行 sudo ./install.sh 完成更新，安装时会关闭 Arcus，聊天记录和设置会保留。', update_manual: '新版本已下载到 %s。请完全退出 Arcus（如果开着后台接收，请在系统托盘图标的菜单里点「退出」），再把这个文件夹里的文件复制到 Arcus 所在的文件夹。', up_to_date: '已是最新版本', update_failed: '检查或下载更新失败，请稍后再试', update_corrupt: '下载的文件不完整，请重试', group_summary: '%s 个文件 · %s', d_name: '名称：%s', d_kind: '类型：%s', d_size: '大小：%s（%s 字节）', d_size_short: '大小：%s', d_dims: '尺寸：%s × %s 像素', d_sent: '发送时间：%s', d_received: '接收时间：%s', d_to: '发给：%s', d_from: '来自：%s', d_where: '位置：%s', tray_count: '已选 %s 个文件（最多 30 个）· 左右滑动查看', file_limit: '每次最多发送 30 个文件，已保留前 30 个', paste_failed: '无法粘贴这个文件',
    device_name: '设备名称', save: '保存', saved: '已保存', auto_save: '自动接收文件（不再询问）', save_folder: '保存位置', change: '更改',
    background: '关闭窗口后在后台接收', background_hint: '在系统托盘保留 Arcus，继续接收文件和消息。', language: '语言', language_system: '跟随系统', version: 'Arcus %s',
    web_title: '远程 · 网页设备', web_intro: '在任何浏览器里打开 Arcus 网页版并完成配对，它就会像附近的设备一样出现在列表里，可以互发消息和文件（单个文件最大 32 MB，服务器保留 7 天）。',
    web_ticket: '加入你的另一台设备（可选）', web_register: '开始', web_ticket_hint: '直接点「开始」即可。如果你已在另一台设备上用过远程，可以输入那台设备显示的 8 位配对码，两台设备就会共用同一组网页设备。',
    web_step: '用手机扫二维码就能直接配对；也可以在浏览器打开下面的网址，输入配对码。你的另一台设备也可以输入这个码加入：', copy: '复制', copied: '已复制', open: '打开', web_new_code: '换一个码',
    web_expires: '%s 后失效，仅可使用一次', web_expired: '配对码已过期，请换一个码', web_paired: '已配对的网页设备', web_none: '还没有配对的网页设备。',
    web_cert: '无法安全连接到 Arcus 服务：收到的证书不受信任。这台电脑的网络可能被拦截（代理、抓包或安全软件）。',
    web_dns: '找不到 Arcus 服务，请检查网络或 DNS。', web_timeout: '连接 Arcus 服务超时，请稍后重试或检查代理。', web_offline: '无法连接 Arcus 服务，请检查网络或代理。',
    web_err_unpaired: '这台电脑已解除注册，请重新注册。', web_err_rejected: 'Arcus 服务拒绝了请求。', web_err_gone: '该网页设备已被移除。', web_err_conflict: '设备身份冲突，已被注册。', web_err_too_many: '尝试过多，请在 5 分钟后重试。', web_err_server: 'Arcus 服务暂时不可用，请稍后重试。', web_err_code: '配对码不正确或已过期，请在另一台设备上换一个码。', web_err_full: '服务器存储空间已满，请稍后再试。',
    web_file_limit: '附件太大：单个文件限 32 MB，每台设备 7 天内最多发送 256 MB。',
    sent: '已发送', failed: '发送失败（%s）', busy: '有其他传输正在进行', declined: '对方拒绝了', offline_toast: '设备已离线',
    sending: '正在发送 %s', receiving: '正在接收 %s · %s/%s',
    port_moved: '端口 53317 已被其他应用（例如 LocalSend）占用，Arcus 已改用 %s 端口。', network_issue: '局域网功能不可用（%s）。请检查防火墙或关闭占用端口的应用。'
  },
  es: {
    took_none: 'El otro dispositivo no aceptó ningún archivo', took_some: 'El otro dispositivo solo aceptó algunos archivos', pin_required: 'El otro dispositivo pide un PIN; desactívalo en los ajustes de LocalSend de ese dispositivo e inténtalo de nuevo',
    secure_failed: 'No se pudo establecer una conexión segura con el otro dispositivo; vuelve a abrir LocalSend en él e inténtalo de nuevo', unreachable: 'No se pudo conectar con el otro dispositivo; comprueba que está en la misma Wi‑Fi con Arcus abierto', file_unreadable: 'No se pudo leer el archivo: quizá se movió, no tienes permiso o lo usa otro programa', no_folders: 'No se pueden enviar carpetas; comprímelas antes en un ZIP', too_long: 'El mensaje es demasiado largo; envíalo en partes', save_failed: 'No se pudo guardar; revisa el espacio en disco y los permisos de la carpeta',
    folder_missing: 'No se pudo abrir la carpeta de destino; elige otra en Ajustes', receive_partial: 'No llegaron todos los archivos de %s (%s de %s)', receive_disk: 'No se pudieron guardar los archivos de %s; revisa la carpeta de destino y el espacio en disco', web_err_expired: 'El archivo ha caducado: el servicio los guarda 7 días.',
    update_unpacking: 'Descarga completa. Descomprimiendo…', update_waiting: 'Descarga completa. Hay una transferencia en curso: cuando termine, Arcus se actualizará y se abrirá de nuevo.', update_space: 'No hay espacio en disco para descargar la actualización; libera espacio e inténtalo de nuevo',
    update_blocked: 'La actualización se descargó, pero no se pudo descomprimir o iniciar: quizá la bloqueó un programa de seguridad o falta espacio en disco. La versión actual no ha cambiado; inténtalo más tarde o descárgala desde «Ver novedades».',
    update_incomplete: 'La actualización no terminó; la versión actual no ha cambiado',
    update_incomplete_space: 'El disco se llenó durante la actualización, así que no se sustituyó ningún archivo. Tus datos siguen aquí. Libera espacio y vuelve a actualizar.',
    update_incomplete_half: 'La actualización se interrumpió y aún no ha terminado. Tus datos siguen aquí. Reinicia el ordenador y abre Arcus: la terminará solo.',
    update_incomplete_text: 'Otro programa está usando la carpeta de Arcus (por ejemplo, otra copia de Arcus o un antivirus), así que no se sustituyó ningún archivo. Tus datos siguen aquí. Cierra ese programa o reinicia el ordenador y vuelve a actualizar.',
    chat_filters: 'Buscar y filtrar', chat_search: 'Buscar mensajes y nombres de archivo', chat_all: 'Todo', chat_week: 'Últimos 7 días', chat_month: 'Últimos 30 días', chat_type: 'Tipo de archivo', chat_storage: 'Espacio local: %s', chat_empty: 'No hay mensajes que coincidan', kind_text: 'Mensajes', kind_image: 'Fotos', kind_video: 'Vídeos', kind_audio: 'Audio', kind_pdf: 'PDF', kind_document: 'Documentos', kind_spreadsheet: 'Hojas de cálculo', kind_archive: 'Archivos comprimidos', kind_other: 'Otros',
    pin: 'Fijar ventana', unpin: 'Desfijar ventana', login: 'Abrir al iniciar sesión', login_error: 'No se pudo cambiar el inicio automático', web: 'Web', settings: 'Ajustes', theme: 'Cambiar tema', dismiss: 'Cerrar', close: 'Cerrar', back: 'Volver', more: 'Más', attach: 'Enviar archivos',
    nearby: 'Dispositivos cercanos', searching: 'Buscando dispositivos en la misma Wi‑Fi…', received: 'Archivos recibidos', open_folder: 'Abrir carpeta', no_files: 'Los archivos recibidos aparecerán aquí.',
    clipboard: 'Sincronizar portapapeles', clipboard_title: 'Sincronizar portapapeles', clipboard_explain: 'El texto que copies en este ordenador se enviará a los dispositivos Arcus cercanos que también tengan la sincronización activada, y lo que copien ellos aparecerá en tu portapapeles. Solo texto, hasta 1 MiB.', turn_on: 'Activar',
    clipboard_large: 'El texto del portapapeles supera 1 MiB y no se sincronizó',
    send_short: 'Enviar', send_files: 'Enviar archivos', chat: 'Chat', online: 'En línea', offline: 'Sin conexión', web_device: 'Web', web_away: 'Web · sin conexión',
    choose_device: 'Elige un dispositivo para ver sus archivos y mensajes', no_messages: 'Aún no hay mensajes; envía un texto o un archivo', message: 'Mensaje', device_offline: 'El dispositivo no está conectado',
    no_chat: 'Este dispositivo no admite mensajes; puedes enviarle archivos', clear_chat: 'Borrar conversación', clear_confirm: '¿Borrar los mensajes y las copias de archivos de este dispositivo?', clear: 'Borrar',
    delete_device: 'Eliminar dispositivo', delete_title: '¿Eliminar este dispositivo?', delete_local: 'Se borrarán de este ordenador la conversación y las copias de archivos. Si está cerca con Arcus abierto, volverá a aparecer cuando se detecte.',
    delete_web: 'Este dispositivo web se quitará de Arcus en todos los ordenadores y teléfonos, junto con sus mensajes y archivos en el servicio de Arcus. También se borrará la conversación de este ordenador. El navegador tendrá que vincularse de nuevo para volver.',
    delete_final_title: '¿Eliminar definitivamente?', delete_final: 'Esta acción no se puede deshacer.', rename: 'Cambiar nombre', enter_name: 'Escribe un nombre', cancel: 'Cancelar',
    decline: 'Rechazar', accept: 'Aceptar', wants: '%s quiere enviarte %s archivo(s)', show_in_folder: 'Mostrar en la carpeta', missing: 'El archivo ya no está disponible', open_file: 'Abrir',
    copy: 'Copiar', copied: 'Copiado', save_as: 'Guardar como…', saved: 'Guardado', remove: 'Quitar', file_details: 'Detalles del archivo', ok: 'Aceptar', updates: 'Buscar actualizaciones', updates_hint: 'Una vez al día, comprueba en GitHub si hay una versión nueva.', check_update: 'Buscar ahora', checking: 'Buscando…', update_title: 'Arcus %s disponible', update_text: 'Tienes la versión %s. Al actualizar se conservan los chats, los ajustes y los archivos recibidos.', update_notes: 'Ver novedades', update_skip: 'Omitir esta versión', update_later: 'Más tarde', update_now: 'Actualizar', update_downloading: 'Descargando…', update_restart: 'Descarga completa. Arcus se abrirá de nuevo.', update_linux: 'La versión nueva está descargada y descomprimida en %s. Ejecuta sudo ./install.sh en esa carpeta para terminar; Arcus se cerrará y se conservan los chats y los ajustes.', update_manual: 'La versión nueva está descargada en %s. Cierra Arcus por completo (si recibe en segundo plano, con «Salir» en el icono de la bandeja) y copia esos archivos en la carpeta de Arcus.', up_to_date: 'Arcus está actualizado', update_failed: 'No se pudo buscar o descargar la actualización; inténtalo más tarde', update_corrupt: 'La descarga llegó incompleta; inténtalo de nuevo', group_summary: '%s archivos · %s', d_name: 'Nombre: %s', d_kind: 'Tipo: %s', d_size: 'Tamaño: %s (%s bytes)', d_size_short: 'Tamaño: %s', d_dims: 'Dimensiones: %s × %s', d_sent: 'Enviado: %s', d_received: 'Recibido: %s', d_to: 'Para: %s', d_from: 'De: %s', d_where: 'Ubicación: %s', tray_count: '%s de hasta 30 archivos · desliza a los lados para verlos todos', file_limit: 'Puedes enviar hasta 30 archivos a la vez; se han conservado los 30 primeros', paste_failed: 'No se pudo pegar el archivo',
    device_name: 'Nombre del dispositivo', save: 'Guardar', saved: 'Guardado', auto_save: 'Aceptar archivos automáticamente', save_folder: 'Carpeta de destino', change: 'Cambiar',
    background: 'Seguir recibiendo al cerrar la ventana', background_hint: 'Arcus se queda en la bandeja del sistema y sigue recibiendo archivos y mensajes.', language: 'Idioma', language_system: 'Sistema', version: 'Arcus %s',
    web_title: 'Web · dispositivos web', web_intro: 'Abre Arcus Web en cualquier navegador y vincúlalo: aparecerá en la lista como un dispositivo cercano más y podréis enviaros mensajes y archivos (hasta 32 MB cada uno; el servidor los guarda 7 días).',
    web_ticket: 'Unirse a otro de tus dispositivos (opcional)', web_register: 'Empezar', web_ticket_hint: 'Pulsa «Empezar». Si ya usas la web en otro dispositivo, introduce el código de 8 cifras que muestra para compartir los mismos dispositivos web.',
    web_step: 'Escanea el código QR con el móvil para vincularlo al instante, o abre esta dirección en el navegador e introduce el código. Otro de tus dispositivos también puede unirse con este código:', copy: 'Copiar', copied: 'Copiado', open: 'Abrir', web_new_code: 'Otro código',
    web_expires: 'Caduca en %s · un solo uso', web_expired: 'El código caducó; pide otro', web_paired: 'Dispositivos web vinculados', web_none: 'Aún no hay dispositivos web vinculados.',
    web_cert: 'No se pudo conectar de forma segura al servicio Arcus: el certificado recibido no es de confianza. La red de este ordenador podría estar interceptada (proxy, captura de tráfico o software de seguridad).',
    web_dns: 'No se encuentra el servicio Arcus; revisa la red o el DNS.', web_timeout: 'El servicio Arcus tardó demasiado; reinténtalo o revisa el proxy.', web_offline: 'No se pudo conectar al servicio Arcus; revisa la red o el proxy.',
    web_err_unpaired: 'Este equipo ya no está registrado. Vuelve a registrarlo.', web_err_rejected: 'El servicio Arcus rechazó la solicitud.', web_err_gone: 'Ese dispositivo web se ha eliminado.', web_err_conflict: 'Esta identidad de dispositivo ya está registrada.', web_err_too_many: 'Demasiados intentos. Vuelve a intentarlo en 5 minutos.', web_err_server: 'El servicio Arcus no está disponible ahora. Inténtalo más tarde.', web_err_code: 'El código es incorrecto o ha caducado; pide otro en el otro dispositivo.', web_err_full: 'El almacenamiento del servidor está lleno. Inténtalo más tarde.',
    web_file_limit: 'Adjunto demasiado grande: 32 MB por archivo y 256 MB por dispositivo cada 7 días.',
    sent: 'Enviado', failed: 'No se pudo enviar (%s)', busy: 'Hay otra transferencia en curso', declined: 'El otro dispositivo lo rechazó', offline_toast: 'Dispositivo desconectado',
    sending: 'Enviando %s', receiving: 'Recibiendo de %s · %s/%s',
    port_moved: 'Otra app (por ejemplo LocalSend) usa el puerto 53317; Arcus usa ahora el %s.', network_issue: 'La red local no está disponible (%s). Revisa el cortafuegos o cierra la app que usa el puerto.'
  },
  en: {
    took_none: 'The other device took no files', took_some: 'The other device took only some of the files', pin_required: 'The other device asks for a PIN; turn it off in LocalSend’s settings on that device and try again',
    secure_failed: 'Couldn’t make a secure connection to the other device; reopen LocalSend on it and try again', unreachable: 'Couldn’t reach the other device; check that it is on the same Wi‑Fi with Arcus open', file_unreadable: 'Couldn’t read the file: it may have been moved, need permission or be in use by another program', no_folders: 'Folders can’t be sent; compress them into a ZIP first', too_long: 'The message is too long; send it in parts', save_failed: 'Couldn’t save; check the disk space and the folder’s permissions',
    folder_missing: 'Couldn’t open the save folder; choose another one in Settings', receive_partial: 'Not all files from %s arrived (%s of %s)', receive_disk: 'Couldn’t save the files from %s; check the save folder and the disk space', web_err_expired: 'The attachment has expired: the service keeps files for 7 days.',
    update_unpacking: 'Download complete. Unpacking…', update_waiting: 'Download complete. A transfer is in progress: when it ends, Arcus will update and reopen.', update_space: 'Not enough disk space to download the update; free some space and try again',
    update_blocked: 'The update was downloaded but couldn’t be unpacked or started: security software may have blocked it, or the disk is full. Your current version is unchanged; try again later or download it from “What’s new”.',
    update_incomplete: 'The update didn’t finish; your version is unchanged',
    update_incomplete_space: 'The disk filled up during the update, so no files were replaced. Your data is still here. Free some space, then update again.',
    update_incomplete_half: 'The update was interrupted and hasn’t finished yet. Your data is still here. Restart the computer and open Arcus: it will finish by itself.',
    update_incomplete_text: 'Another program is using the Arcus folder (for example another copy of Arcus or an antivirus), so no files were replaced. Your data is still here. Close that program or restart the computer, then update again.',
    chat_filters: 'Search and filter', chat_search: 'Search messages and filenames', chat_all: 'All', chat_week: 'Last 7 days', chat_month: 'Last 30 days', chat_type: 'File type', chat_storage: 'Local storage: %s', chat_empty: 'No matching messages', kind_text: 'Messages', kind_image: 'Photos', kind_video: 'Videos', kind_audio: 'Audio', kind_pdf: 'PDF', kind_document: 'Documents', kind_spreadsheet: 'Spreadsheets', kind_archive: 'Archives', kind_other: 'Other',
    pin: 'Pin window', unpin: 'Unpin window', login: 'Open at login', login_error: 'Could not change open at login', web: 'Web', settings: 'Settings', theme: 'Change theme', dismiss: 'Dismiss', close: 'Close', back: 'Back', more: 'More', attach: 'Send files',
    nearby: 'Nearby devices', searching: 'Looking for devices on the same Wi‑Fi…', received: 'Received files', open_folder: 'Open folder', no_files: 'Files you receive appear here.',
    clipboard: 'Sync clipboard', clipboard_title: 'Sync clipboard', clipboard_explain: 'Text you copy on this computer is sent to nearby Arcus devices that also sync, and text they copy appears on your clipboard. Text only, up to 1 MiB.', turn_on: 'Turn on',
    clipboard_large: 'Clipboard text exceeds 1 MiB and was not synced',
    send_short: 'Send', send_files: 'Send files', chat: 'Chat', online: 'Online', offline: 'Offline', web_device: 'Web', web_away: 'Web · offline',
    choose_device: 'Choose a device to see its files and messages', no_messages: 'No messages yet — send a text or a file', message: 'Message', device_offline: 'Device is offline',
    no_chat: 'This device can’t chat; you can send it files', clear_chat: 'Clear conversation', clear_confirm: 'Delete the messages and attachment copies on this computer?', clear: 'Clear',
    delete_device: 'Delete device', delete_title: 'Delete this device?', delete_local: 'The conversation and attachment copies for this device are deleted from this computer. If it is nearby with Arcus open, it appears again when it is discovered.',
    delete_web: 'This web device is removed from Arcus on every computer and phone, together with its messages and files on the Arcus service. The conversation on this computer is deleted too. The browser must pair again to return.',
    delete_final_title: 'Delete permanently?', delete_final: 'This can’t be undone.', rename: 'Rename', enter_name: 'Enter a name', cancel: 'Cancel',
    decline: 'Decline', accept: 'Accept', wants: '%s wants to send you %s file(s)', show_in_folder: 'Show in folder', missing: 'File no longer available', open_file: 'Open',
    copy: 'Copy', copied: 'Copied', save_as: 'Save as…', saved: 'Saved', remove: 'Remove', file_details: 'File details', ok: 'OK', updates: 'Check for updates', updates_hint: 'Once a day, look on GitHub for a newer version.', check_update: 'Check now', checking: 'Checking…', update_title: 'Arcus %s is available', update_text: 'You have %s. Updating keeps your chats, settings and received files.', update_notes: 'What’s new', update_skip: 'Skip this version', update_later: 'Remind me later', update_now: 'Update now', update_downloading: 'Downloading…', update_restart: 'Download complete. Arcus will reopen.', update_linux: 'The new version is downloaded and unpacked in %s. Run sudo ./install.sh in that folder to finish; Arcus closes and your chats and settings are kept.', update_manual: 'The new version is downloaded in %s. Quit Arcus completely (if it receives in the background, with “Quit” in its tray icon) and copy those files into the Arcus folder.', up_to_date: 'Arcus is up to date', update_failed: 'Couldn’t check or download the update; try again later', update_corrupt: 'The download was incomplete; try again', group_summary: '%s files · %s', d_name: 'Name: %s', d_kind: 'Kind: %s', d_size: 'Size: %s (%s bytes)', d_size_short: 'Size: %s', d_dims: 'Dimensions: %s × %s', d_sent: 'Sent: %s', d_received: 'Received: %s', d_to: 'To: %s', d_from: 'From: %s', d_where: 'Location: %s', tray_count: '%s of up to 30 files · scroll sideways to see them all', file_limit: 'You can send up to 30 files at a time; the first 30 were kept', paste_failed: 'Couldn’t paste the file',
    device_name: 'Device name', save: 'Save', saved: 'Saved', auto_save: 'Accept files automatically', save_folder: 'Save folder', change: 'Change',
    background: 'Keep receiving after closing the window', background_hint: 'Arcus stays in the system tray and keeps receiving files and messages.', language: 'Language', language_system: 'System', version: 'Arcus %s',
    web_title: 'Web devices', web_intro: 'Open Arcus Web in any browser and pair it: it appears in the list like a nearby device, and you can exchange messages and files (up to 32 MB each; the server keeps them for 7 days).',
    web_ticket: 'Join another of your devices (optional)', web_register: 'Start', web_ticket_hint: 'Just press Start. If you already use the web feature on another device, enter the 8-digit code it shows so both share the same web devices.',
    web_step: 'Scan the QR code with your phone to pair it at once, or open this address in the browser and enter the code. Another of your devices can also join with this code:', copy: 'Copy', copied: 'Copied', open: 'Open', web_new_code: 'New code',
    web_expires: 'Expires in %s · single use', web_expired: 'The code expired; get a new one', web_paired: 'Paired web devices', web_none: 'No web devices paired yet.',
    web_cert: 'Couldn’t connect securely to the Arcus service: the certificate received isn’t trusted. This computer’s network may be intercepted (proxy, traffic capture or security software).',
    web_dns: 'Arcus service not found; check the network or DNS.', web_timeout: 'The Arcus service timed out; try again or check the proxy.', web_offline: 'Couldn’t reach the Arcus service; check the network or proxy.',
    web_err_unpaired: 'This computer is no longer registered. Register it again.', web_err_rejected: 'The Arcus service refused the request.', web_err_gone: 'That web device has been removed.', web_err_conflict: 'This device identity is already registered.', web_err_too_many: 'Too many attempts. Try again in 5 minutes.', web_err_server: 'The Arcus service is not available right now. Try again later.', web_err_code: 'The code is wrong or has expired; get a new one on the other device.', web_err_full: 'The server storage is full. Try again later.',
    web_file_limit: 'Attachment too large: 32 MB per file and 256 MB per device every 7 days.',
    sent: 'Sent', failed: 'Couldn’t send (%s)', busy: 'Another transfer is in progress', declined: 'The other device declined', offline_toast: 'Device is offline',
    sending: 'Sending %s', receiving: 'Receiving from %s · %s/%s',
    port_moved: 'Another app (for example LocalSend) uses port 53317, so Arcus now uses %s.', network_issue: 'Local network unavailable (%s). Check the firewall or close the app using the port.'
  }
};
let lang = 'zh';
const t = (k, ...a) => { const s = TEXT[lang][k] ?? TEXT.zh[k] ?? k; let i = 0; return s.replace(/%s/g, m => i < a.length ? String(a[i++]) : m); }; // file names may hold "$&" or "%s" themselves
function applyLanguage(choice) {
  const code = (choice && choice !== 'system' ? choice : window.arcus.language || 'zh').slice(0, 2);
  lang = TEXT[code] ? code : 'zh';
  document.documentElement.lang = lang === 'zh' ? 'zh-CN' : lang;
  document.querySelectorAll('[data-t]').forEach(e => { e.textContent = t(e.dataset.t); });
  document.querySelectorAll('[data-ph]').forEach(e => { e.placeholder = t(e.dataset.ph); });
  document.querySelectorAll('[data-label]').forEach(e => { e.title = t(e.dataset.label); e.setAttribute('aria-label', t(e.dataset.label)); });
}

// ---- Icons (1.8 stroke line icons, as in the design guide) ----
const ICON = {
  desktop: '<svg viewBox="0 0 24 24"><rect x="3" y="4" width="18" height="12" rx="2"/><path d="M8 20h8M12 16v4"/></svg>',
  laptop: '<svg viewBox="0 0 24 24"><rect x="5" y="5" width="14" height="10" rx="1.5"/><path d="M2 19h20"/></svg>',
  phone: '<svg viewBox="0 0 24 24"><rect x="7" y="2.5" width="10" height="19" rx="2.5"/><path d="M11 18.5h2"/></svg>',
  widephone: '<svg viewBox="0 0 24 24"><rect x="5.5" y="3" width="13" height="18" rx="2.5"/><path d="M10.5 6h3"/></svg>',
  tablet: '<svg viewBox="0 0 24 24"><rect x="2.5" y="5" width="19" height="14" rx="2.5"/><path d="M18 12h.01"/></svg>',
  web: '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c3 3.5 3 14.5 0 18M12 3c-3 3.5-3 14.5 0 18"/></svg>',
  send: '<svg viewBox="0 0 24 24"><path d="M7 17L17 7M8 7h9v9"/></svg>',
  chat: '<svg viewBox="0 0 24 24"><path d="M21 12a8 8 0 0 1-11.6 7.1L4 20.5l1.4-4.9A8 8 0 1 1 21 12z"/></svg>',
  sun: '<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/>',
  moon: '<path d="M20 14.5A8 8 0 0 1 9.5 4a8 8 0 1 0 10.5 10.5z"/>'
};
/** Web devices are reachable while paired; their dot is green only while the browser is open. */
const statusText = d => !d?.online ? t('offline') : d.web ? t(d.away ? 'web_away' : 'web_device') : t('online');
const glyph = type => ICON[{ mobile: 'phone', desktop: 'desktop', pc: 'desktop', laptop: 'laptop', tablet: 'tablet', widephone: 'widephone', web: 'web', phone: 'phone' }[type] || 'phone'];

const toast = text => {
  const e = $('#toast'); e.textContent = text;
  // Re-open the popover so it lands above any dialog opened since (it is in the top layer).
  try { e.hidePopover(); } catch {} try { e.showPopover(); } catch {}
  e.classList.add('show'); clearTimeout(toast.timer);
  toast.timer = setTimeout(() => { e.classList.remove('show'); setTimeout(() => { try { e.hidePopover(); } catch {} }, 250); }, 3200);
};
const size = n => n < 1024 ? n + ' B' : n < 1048576 ? (n / 1024).toFixed(1) + ' KB' : n < 1073741824 ? (n / 1048576).toFixed(1) + ' MB' : (n / 1073741824).toFixed(2) + ' GB';
const explain = e => /^web_/.test(e || '') ? t(e) : e;
const failure = e => /^web_/.test(e || '') ? t(e) : e === 'busy' || e === '409' ? t('busy') : e === '403' ? t('declined') : e === '401' ? t('pin_required') : e === 'offline' ? t('offline_toast')
  : e === 'length' ? t('too_long') : e === 'folder' ? t('no_folders')
  : /^(secure_failed|ERR_SSL|EPROTO)/.test(e || '') ? t('secure_failed')
  : /^(unreachable|ECONN|EHOST|ENET|ETIMEDOUT|EPIPE|timeout|socket hang up|aborted|chat$)/.test(e || '') ? t('unreachable')
  : /^(ENOENT|EACCES|EPERM|EBUSY|EIO|UNKNOWN|file$)/.test(e || '') ? t('file_unreadable') : t('failed', e);
const wide = () => matchMedia('(min-width: 820px)').matches;
const dark = () => matchMedia('(prefers-color-scheme: dark)').matches;

let state = {}, devices = [], current = null, currentName = '', offerId = null;
const shown = new Set(); // cards and bubbles already on screen: only new ones fade in

// ---- Small dialogs: confirm and prompt ----
function ask({ title, text = '', yes, no = null, danger = false, input = null }) {
  const d = $('#ask');
  $('#askNo').textContent = no ?? t('cancel');
  $('#askTitle').textContent = title; $('#askText').textContent = text; $('#askText').hidden = !text;
  $('#askYes').textContent = yes; $('#askYes').classList.toggle('danger-fill', danger);
  $('#askInput').hidden = input === null; $('#askInput').value = input ?? '';
  d.showModal();
  if (input !== null) { $('#askInput').focus(); $('#askInput').select(); }
  return new Promise(resolve => {
    const done = value => { d.close(); $('#askYes').onclick = $('#askNo').onclick = null; d.oncancel = null; resolve(value); };
    $('#askYes').onclick = () => done(input === null ? true : $('#askInput').value.trim());
    $('#askNo').onclick = () => done(null);
    d.oncancel = () => done(null);
  });
}
$('#askInput').addEventListener('keydown', e => { if (e.key === 'Enter') $('#askYes').click(); });

function menu(anchor, items, event) {
  const m = $('#menu');
  m.replaceChildren(...items.map(([label, fn, danger]) => { const b = el('button', danger ? 'danger' : '', label); b.onclick = () => { m.hidden = true; fn(); }; return b; }));
  m.hidden = false;
  const r = anchor.getBoundingClientRect();
  // A right-click opens the menu where the pointer is; buttons open it under themselves.
  const top = event ? event.clientY : r.bottom + 6, left = event ? event.clientX : r.right - m.offsetWidth;
  m.style.top = Math.max(8, Math.min(top, innerHeight - m.offsetHeight - 8)) + 'px';
  m.style.left = Math.max(8, Math.min(left, innerWidth - m.offsetWidth - 8)) + 'px';
}
document.addEventListener('mousedown', e => { if (!$('#menu').contains(e.target)) $('#menu').hidden = true; });
addEventListener('blur', () => { $('#menu').hidden = true; });

// ---- Device list ----
function dropTarget(node, peer, conversation) {
  node.addEventListener('dragover', e => { if (!e.dataTransfer.types.includes('Files')) return; e.preventDefault(); node.classList.add('drop'); });
  node.addEventListener('dragleave', () => node.classList.remove('drop'));
  node.addEventListener('drop', async e => {
    e.preventDefault(); node.classList.remove('drop');
    const id = typeof peer === 'function' ? peer() : peer;
    const d = devices.find(x => x.id === id);
    if (!d?.online) return toast(t('offline_toast'));
    const paths = [...e.dataTransfer.files].map(f => window.arcus.pathOf(f)).filter(Boolean);
    if (paths.length) report(await window.arcus.dropSend(id, paths, conversation || d.web));
  });
}
function report(r) {
  $('#transfer').hidden = true; $('#chatProgress').hidden = true;
  if (r?.ok) toast(t(r.notice || 'sent')); else if (r && !r.canceled) toast(failure(r.error));
}

function drawDevices(list) {
  devices = list;
  const box = $('#devices');
  box.replaceChildren(...list.map(d => {
    const card = el('div', 'card device' + (d.online ? '' : ' offline') + (d.id === current ? ' selected' : '') + (shown.has('d' + d.id) ? '' : ' new'));
    shown.add('d' + d.id);
    const icon = el('span', 'glyph'); icon.innerHTML = glyph(d.type);
    const who = el('div', 'who'); who.append(el('strong', '', d.name),
      el('span', 'status-line' + (d.online && !d.away ? '' : ' off'), statusText(d)));
    const sendBtn = el('button', 'round accent'); sendBtn.innerHTML = ICON.send; sendBtn.title = t('send_files'); sendBtn.setAttribute('aria-label', d.name + ' · ' + t('send_files')); sendBtn.disabled = !d.online;
    sendBtn.onclick = async e => { e.stopPropagation(); report(await window.arcus.pickSend(d.id, d.web)); };
    const chatBtn = el('button', 'round'); chatBtn.innerHTML = ICON.chat; chatBtn.title = t('chat'); chatBtn.setAttribute('aria-label', d.name + ' · ' + t('chat'));
    if (d.unread) chatBtn.append(el('span', 'dot'));
    chatBtn.onclick = e => { e.stopPropagation(); openChat(d.id); };
    card.append(icon, who, sendBtn, chatBtn);
    card.onclick = () => openChat(d.id); // the rest of the card opens the conversation too
    dropTarget(card, d.id, false);
    return card;
  }));
  $('#empty').hidden = list.length > 0;
  if (current) drawChatHead();
  if ($('#webDialog').open) drawWebList();
}

// ---- Conversation ----
async function openChat(id) {
  if (current !== id) { resetFilters(); keepDraft(); current = id; showDraft(); }
  for (const d of devices) if (d.id === id) d.unread = false; // the dot goes away at once, not on the next refresh
  document.body.classList.add('chatting');
  $('#chat').hidden = false;
  await window.arcus.chatOpen(id);
  drawDevices(devices);
  await loadMessages();
  if (!$('#draft').disabled) $('#draft').focus();
}
function closeChat() {
  keepDraft(); current = null;
  document.body.classList.remove('chatting');
  $('#chat').hidden = true;
  window.arcus.chatOpen(null);
  drawDevices(devices);
}
function drawChatHead() {
  const d = devices.find(x => x.id === current);
  if (!d && !currentName) return closeChat();
  if (d) currentName = d.name;
  const online = !!d?.online, canText = online && d.chat;
  $('#chatName').textContent = d?.name || currentName;
  $('#chatStatus').textContent = statusText(d);
  $('#chatStatus').classList.toggle('off', !online || !!d?.away);
  $('#attach').disabled = !online;
  $('#draft').disabled = !online; $('#draft').readOnly = !canText; $('#sendText').disabled = !canText;
  $('#draft').placeholder = canText ? t('message') : !online ? t('device_offline') : t('no_chat');
  drawTray();
}
/** Redraws the open conversation; calls made while one is under way (a burst of files) share a single redraw after it. */
let loadingMessages = null, loadAgain = false;
function loadMessages() {
  if (loadingMessages) { loadAgain = true; return loadingMessages; }
  loadingMessages = (async () => { do { loadAgain = false; await drawMessages(); } while (loadAgain); })()
    .finally(() => { loadingMessages = null; });
  return loadingMessages;
}
async function drawMessages() {
  if (!current) return;
  const peer = current;
  drawChatHead();
  const all = await window.arcus.messages(peer);
  if (peer !== current) return;
  const list = filtered(all);
  drawFilterInfo(all);
  const box = $('#messages');
  const nearBottom = box.scrollHeight - box.scrollTop - box.clientHeight < 80;
  if (!list.length) { box.replaceChildren(el('li', 'none', all.length ? t('chat_empty') : t('no_messages'))); return; }
  box.replaceChildren(...chatItems(list).map(items => items.length > 1 ? groupCard(peer, items) : bubble(peer, items[0])));
  if (nearBottom || drawMessages.peer !== peer) box.scrollTop = box.scrollHeight;
  drawMessages.peer = peer;
}
// ---- Search and filter (same choices as the Mac and HarmonyOS apps) ----
const KINDS = ['text', 'image', 'video', 'audio', 'pdf', 'document', 'spreadsheet', 'archive', 'other'];
function fileKind(m) {
  if (m.kind === 'text') return 'text';
  const ext = (/\.([^.]+)$/.exec(m.body || '') || [])[1]?.toLowerCase() || '';
  if (m.kind === 'image' || /^(jpe?g|png|gif|webp|bmp|heic|heif|tiff?)$/.test(ext)) return 'image';
  if (m.kind === 'video' || /^(mp4|mov|mkv|webm|3gp|avi|m4v)$/.test(ext)) return 'video';
  if (/^(mp3|m4a|aac|wav|flac|ogg|opus)$/.test(ext)) return 'audio';
  if (ext === 'pdf') return 'pdf';
  if (/^(docx?|odt|rtf|txt|md|pages|pptx?|key|odp)$/.test(ext)) return 'document';
  if (/^(xlsx?|ods|csv|numbers|tsv)$/.test(ext)) return 'spreadsheet';
  if (/^(zip|rar|7z|tar|gz|bz2|xz|tgz)$/.test(ext)) return 'archive';
  return 'other';
}
function filtersActive() { return !$('#filters').hidden && ($('#search').value.trim() || $('#filterDays').value !== '0' || $('#filterKind').value); }
function filtered(list) {
  if (!filtersActive()) return list;
  const query = $('#search').value.trim().toLowerCase(), days = Number($('#filterDays').value), kind = $('#filterKind').value;
  const since = days ? Date.now() - days * 86400000 : 0;
  return list.filter(m => m.date >= since && (!kind || fileKind(m) === kind) && (!query || String(m.body).toLowerCase().includes(query)));
}
function drawFilterInfo(all) {
  const chosen = $('#filterKind').value;
  $('#filterKind').replaceChildren(el('option', '', t('chat_type')), ...KINDS.map(k => el('option', '', t('kind_' + k))));
  $('#filterKind').options[0].value = '';
  KINDS.forEach((k, i) => { $('#filterKind').options[i + 1].value = k; });
  $('#filterKind').value = chosen;
  $('#storage').textContent = t('chat_storage', size(all.reduce((n, m) => n + (m.kind === 'text' ? 0 : m.size || 0), 0)));
}
for (const id of ['#search', '#filterDays', '#filterKind']) $(id).addEventListener('input', () => loadMessages());
function resetFilters() { $('#filters').hidden = true; $('#search').value = ''; $('#filterDays').value = '0'; $('#filterKind').value = ''; }

const clock = ms => new Date(ms).toLocaleTimeString(document.documentElement.lang, { hour: '2-digit', minute: '2-digit' });
function bubble(peer, m) {
  const li = el('li', 'bubble' + (m.out ? ' out' : '') + (shown.has('m' + m.id) ? '' : ' new'));
  shown.add('m' + m.id);
  li.title = new Date(m.date).toLocaleString(document.documentElement.lang);
  if (m.kind === 'text') {
    li.append(document.createTextNode(m.body), el('time', '', clock(m.date)));
    li.oncontextmenu = e => {
      const selected = getSelection().toString();
      e.preventDefault();
      menu(li, [[t('copy'), async () => { await window.arcus.copy(selected || m.body); toast(t('copied')); }]], e);
    };
    return li;
  }
  li.classList.add('attachment');
  if (m.url) { const img = el('img'); img.src = m.url; img.alt = ''; li.append(img); }
  li.append(el('strong', '', '📎 ' + m.body), el('span', 'meta', (m.size ? size(m.size) + ' · ' : '') + (m.available ? clock(m.date) : t('missing'))));
  if (!m.available) { li.classList.add('missing'); return li; }
  li.onclick = () => openFile(peer, m);
  li.oncontextmenu = e => fileMenu(peer, m, li, e);
  return li;
}
/** Runs an action on an attachment and says why when it fails: web attachments are downloaded first. */
async function fileAction(peer, m, action) {
  const r = await window.arcus.attachment(peer, m.id, action);
  if (!r.ok && !r.canceled) toast(/^web_/.test(r.error || '') ? t(r.error) : action === 'save' && !/^(missing|ENOENT)$/.test(r.error || '') ? t('save_failed') : t('missing'));
  return r;
}
const openFile = (peer, m) => fileAction(peer, m, 'open');
function fileMenu(peer, m, anchor, e) {
  e.preventDefault();
  menu(anchor, [
    [t('open_file'), () => openFile(peer, m)],
    [t('copy'), async () => { if ((await fileAction(peer, m, 'copy')).ok) toast(t('copied')); }],
    [t('save_as'), async () => { if ((await fileAction(peer, m, 'save')).ok) toast(t('saved')); }],
    [t('show_in_folder'), () => fileAction(peer, m, 'show')],
    [t('file_details'), () => fileDetails(peer, m)]
  ], e);
}
/** Name, kind, exact size, picture size, when, with whom and where the copy is kept. */
async function fileDetails(peer, m) {
  const r = await fileAction(peer, m, 'details');
  if (!r.ok) return;
  const lines = [t('d_name', m.body), t('d_kind', r.kind || '—'), r.size < 1000 ? t('d_size_short', size(r.size)) : t('d_size', size(r.size), r.size.toLocaleString(document.documentElement.lang))];
  if (r.width && r.height) lines.push(t('d_dims', r.width, r.height));
  lines.push(t(m.out ? 'd_sent' : 'd_received', new Date(m.date).toLocaleString(document.documentElement.lang)));
  lines.push(t(m.out ? 'd_to' : 'd_from', currentName || peer));
  if (r.path) lines.push(t('d_where', r.path));
  if (await ask({ title: t('file_details'), text: lines.join('\n'), yes: t('show_in_folder'), no: t('ok') })) fileAction(peer, m, 'show');
}
// ---- Several files sent together: one card (same rule as the Mac, Android and HarmonyOS apps) ----
const GROUP_MIN = 6, expandedGroups = new Set();
/** Files in a row, all sent or all received, each within a minute of the one before, from 6 on. */
function chatItems(list) {
  const items = []; let run = [];
  const flush = () => { if (run.length >= GROUP_MIN) items.push(run); else items.push(...run.map(m => [m])); run = []; };
  for (const m of list) {
    if (m.kind === 'text') { flush(); items.push([m]); continue; }
    const last = run[run.length - 1];
    if (last && (last.out !== m.out || m.date - last.date > 60000)) flush();
    run.push(m);
  }
  flush();
  return items;
}
function tile(m, more = 0) {
  const box = el('span', 'tile kind-' + fileKind(m));
  if (m.url) { const img = el('img'); img.src = m.url; img.alt = ''; img.loading = 'lazy'; box.append(img); }
  else box.append(el('b', '', ((/\.([^.]+)$/.exec(m.body || '') || [])[1] || '?').slice(0, 4).toUpperCase()));
  if (more > 0) box.append(el('i', 'more', '+' + more));
  return box;
}
function groupCard(peer, items) {
  const key = 'g' + items[0].id, last = items[items.length - 1];
  const li = el('li', 'bubble group' + (items[0].out ? ' out' : '') + (shown.has(key) ? '' : ' new') + (expandedGroups.has(key) ? ' open' : ''));
  shown.add(key);
  const head = el('button', 'group-head'); head.type = 'button';
  const tiles = el('span', 'tiles'); items.slice(0, 4).forEach((m, i) => tiles.append(tile(m, i === 3 ? items.length - 4 : 0)));
  const line = el('span', 'line');
  line.append(el('strong', '', t('group_summary', items.length, size(items.reduce((n, m) => n + (m.size || 0), 0)))), el('span', 'chevron'));
  head.append(tiles, line);
  head.onclick = () => {
    if (expandedGroups.has(key)) expandedGroups.delete(key); else expandedGroups.add(key);
    li.classList.toggle('open', expandedGroups.has(key));
  };
  const rows = el('div', 'rows'), list = el('ul'); rows.append(list);
  for (const m of items) {
    const row = el('li', m.available ? '' : 'missing'); row.title = m.body;
    const text = el('span', 'text'); text.append(el('span', 'name', m.body), el('span', 'meta', m.size ? size(m.size) : ''));
    row.append(tile(m), text);
    if (m.available) { row.onclick = () => openFile(peer, m); row.oncontextmenu = e => fileMenu(peer, m, row, e); }
    list.append(row);
  }
  li.append(head, rows, el('time', '', clock(last.date)));
  li.title = new Date(last.date).toLocaleString(document.documentElement.lang);
  return li;
}
// ---- Tray: files waiting to be sent from the conversation (chosen, dropped or pasted) ----
let staged = [];
// What is written or chosen but not sent stays with its own conversation while another one is open.
const drafts = new Map(); // device id -> { text, files }
function keepDraft() {
  if (!current) return;
  const text = $('#draft').value;
  if (text || staged.length) drafts.set(current, { text, files: staged }); else drafts.delete(current);
}
function showDraft() {
  const kept = drafts.get(current); drafts.delete(current);
  $('#draft').value = kept?.text || ''; staged = kept?.files || [];
}
/** What was taken for lost did arrive: it leaves the composer, unless it was changed meanwhile. */
window.arcus.onDelivered(({ peer, text, path }) => {
  const mine = now => text !== null && now.trim() === text ? '' : now, others = list => list.filter(f => f.path !== path);
  if (peer === current) { $('#draft').value = mine($('#draft').value); staged = others(staged); return drawTray(); }
  const kept = drafts.get(peer); if (!kept) return;
  kept.text = mine(kept.text); kept.files = others(kept.files);
  if (!kept.text && !kept.files.length) drafts.delete(peer);
});
const addFiles = (list, files) => {
  const all = [...list]; for (const f of files) if (f && !all.some(x => x.path === f.path)) all.push(f);
  if (all.length > 30) toast(t('file_limit'));
  return all.slice(0, 30);
};
/** Adds files, or puts back a text, to the conversation they belong to, whether it is the open one or not. */
function stage(files, peer = current, text = '') {
  const join = now => [text, now].filter(Boolean).join(' ');
  if (peer === current) { staged = addFiles(staged, files); if (text) $('#draft').value = join($('#draft').value); return drawTray(); }
  const kept = drafts.get(peer) || { text: '', files: [] };
  drafts.set(peer, { text: join(kept.text), files: addFiles(kept.files, files) });
}
function drawTray() {
  const tray = $('#tray');
  tray.hidden = !staged.length;
  $('#trayCount').textContent = t('tray_count', staged.length);
  $('#trayFiles').replaceChildren(...staged.map(f => {
    const li = el('li'); li.title = f.name;
    if (f.url) { const img = el('img'); img.src = f.url; img.alt = ''; li.append(img); }
    else li.append(el('span', 'name', f.name));
    const x = el('button', 'remove', '×'); x.type = 'button'; x.title = t('remove'); x.setAttribute('aria-label', t('remove') + ' ' + f.name);
    x.onclick = () => { staged = staged.filter(s => s !== f); drawTray(); };
    li.append(x);
    return li;
  }));
  const d = devices.find(x => x.id === current);
  $('#sendText').disabled = !(staged.length ? d?.online : d?.online && d.chat);
}
$('#trayFiles').addEventListener('wheel', e => { if (Math.abs(e.deltaY) > Math.abs(e.deltaX)) { $('#trayFiles').scrollLeft += e.deltaY; e.preventDefault(); } }, { passive: false });
$('#draft').addEventListener('paste', async e => {
  const files = [...(e.clipboardData?.files || [])];
  if (!files.length || !current) return;
  e.preventDefault();
  const peer = current, out = [];
  for (const f of files) {
    const p = window.arcus.pathOf(f);
    const described = p ? (await window.arcus.describeFiles([p]))[0] : await window.arcus.pasteFile(f.name, new Uint8Array(await f.arrayBuffer()));
    if (described) out.push(described); else toast(t('paste_failed'));
  }
  stage(out, peer);
});
$('#composer').onsubmit = async e => {
  e.preventDefault();
  // What is sent, and to whom, is what was on screen when Send was pressed: files can take minutes, and meanwhile
  // the user may write something else or open another conversation.
  const peer = current, text = $('#draft').value.trim();
  if (!peer) return;
  const hadFiles = staged.length > 0;
  if (hadFiles) {
    const d = devices.find(x => x.id === peer);
    if (!d?.online) return toast(t('offline_toast'));
    const files = staged; staged = []; $('#draft').value = ''; drawTray();
    const r = await window.arcus.dropSend(peer, files.map(f => f.path), true);
    report(r);
    // Nothing chosen gets lost: what did not arrive goes back to the tray.
    if (!r.ok) stage(files.filter(f => !r.sent?.includes(f.path)), peer);
  }
  if (!text) return;
  if (!hadFiles) $('#draft').value = '';
  $('#sendText').disabled = true;
  const r = await window.arcus.sendText(peer, text);
  if (current) drawChatHead();
  if (!r.ok) {
    stage([], peer, text);
    toast(failure(r.error));
  }
  if (current === peer) $('#draft').focus();
};
$('#attach').onclick = async () => { const peer = current; if (peer) stage(await window.arcus.pickFiles(), peer); };
$('#back').onclick = closeChat;
// Files dropped on the conversation wait in the tray, like chosen and pasted ones.
$('#chat').addEventListener('dragover', e => { if (!e.dataTransfer.types.includes('Files')) return; e.preventDefault(); $('#chat').classList.add('drop'); });
$('#chat').addEventListener('dragleave', () => $('#chat').classList.remove('drop'));
$('#chat').addEventListener('drop', async e => {
  e.preventDefault(); $('#chat').classList.remove('drop');
  const paths = [...e.dataTransfer.files].map(f => window.arcus.pathOf(f)).filter(Boolean);
  const peer = current;
  if (!paths.length || !peer) return;
  const files = await window.arcus.describeFiles(paths);
  if (files.length) stage(files, peer);
  if (files.length < paths.length) toast(t('no_folders'));
});
$('#chatMenuBtn').onclick = () => {
  const d = devices.find(x => x.id === current), peer = current, name = d?.name || currentName;
  const items = [];
  if (d?.web) items.push([t('rename'), async () => {
    const value = await ask({ title: t('rename'), yes: t('save'), input: name });
    if (value === null) return; if (!value) return toast(t('enter_name'));
    const r = await window.arcus.webRename(peer, value); if (!r.ok) toast(explain(r.error));
  }]);
  items.push([t('chat_filters'), () => { $('#filters').hidden = !$('#filters').hidden; if (!$('#filters').hidden) $('#search').focus(); loadMessages(); }]);
  items.push([t('clear_chat'), async () => {
    if (await ask({ title: t('clear_chat'), text: t('clear_confirm'), yes: t('clear'), danger: true })) { await window.arcus.chatClear(peer); loadMessages(); }
  }]);
  items.push([t('delete_device'), () => deleteDevice(peer, name, !!d?.web), true]);
  menu($('#chatMenuBtn'), items);
};
/** Asks twice before deleting, like on the Mac and Android. */
async function deleteDevice(peer, name, isWeb) {
  if (!await ask({ title: t('delete_title'), text: name + '\n\n' + (isWeb ? t('delete_web') : t('delete_local')), yes: t('delete_device'), danger: true })) return;
  if (!await ask({ title: t('delete_final_title'), text: t('delete_final'), yes: t('delete_device'), danger: true })) return;
  const r = await window.arcus.deleteDevice(peer);
  if (!r.ok) return toast(explain(r.error));
  if (current === peer) { currentName = ''; closeChat(); }
  drafts.delete(peer);
}

// ---- Transfers, offers and received files ----
function progress(label, value, peer) {
  const inChat = peer && peer === current;
  $('#transfer').hidden = value >= 1 || inChat;
  $('#transfer .progress div').style.width = (value * 100).toFixed(1) + '%';
  $('#progressLabel').textContent = label;
  $('#chatProgress').hidden = value >= 1 || !inChat;
  $('#chatProgress div').style.width = (value * 100).toFixed(1) + '%';
}
function addFile(f, top = true) {
  const li = el('li'), b = el('button', 'file');
  b.append(el('strong', '', f.name), el('span', 'muted small', `${f.from} · ${size(f.size)}`));
  b.onclick = async () => { if (!(await window.arcus.reveal(f.path)).ok) toast(t('missing')); };
  li.append(b);
  if (top) $('#files').prepend(li); else $('#files').append(li);
  $('#noFiles').hidden = true;
}
window.arcus.onProgress(p => {
  if (p.direction === 'out') progress(t('sending', p.name || ''), p.done ? 1 : p.sent / Math.max(1, p.total), p.peer);
  else progress(t('receiving', p.from, p.done, p.total), p.finished ? 1 : p.done / Math.max(1, p.total));
  if (p.finished && !p.completed) toast(p.problem === 'disk' ? t('receive_disk', p.from) : t('receive_partial', p.from, p.done, p.total));
});
window.arcus.onReceived(f => addFile(f));
window.arcus.onOffer(o => {
  offerId = o.id;
  $('#offerTitle').textContent = t('wants', o.from, o.files.length);
  $('#offerFiles').replaceChildren(...o.files.slice(0, 8).map(f => el('li', '', `${f.name} · ${size(f.size)}`)));
  if (!$('#offer').open) $('#offer').showModal();
});
window.arcus.onOfferClosed(id => { if (id === offerId) $('#offer').close(); });
$('#accept').onclick = () => { window.arcus.answer(offerId, true); $('#offer').close(); };
$('#decline').onclick = () => { window.arcus.answer(offerId, false); $('#offer').close(); };
$('#offer').oncancel = () => window.arcus.answer(offerId, false);
$('#openFolder').onclick = async () => { if (!(await window.arcus.openFolder()).ok) toast(t('folder_missing')); };

function showIssue(code) {
  const port = /^port:(\d+)$/.exec(code);
  $('#issue span').textContent = port ? t('port_moved', port[1]) : t('network_issue', code);
  $('#issue').hidden = false;
}
window.arcus.onIssue(showIssue);
$('#issueClose').onclick = () => { $('#issue').hidden = true; };
window.arcus.onDevices(drawDevices);
window.arcus.onChatChanged(peer => { if (peer === current) loadMessages(); });
window.arcus.onOpenChat(peer => openChat(peer));
window.arcus.onToast(key => toast(t(key)));

// ---- Header: settings, web (globe) and theme ----
function apply(s) {
  state = s;
  $('#alias').textContent = s.alias; $('#alias').title = s.alias;
  $('#nameInput').value = s.alias; $('#autoSave').checked = s.autoSave; $('#background').checked = s.background;
  $('#clipboardToggle').checked = s.clipboard; $('#folder').textContent = s.saveDir; $('#languageSelect').value = s.language;
  $('#version').textContent = t('version', s.version);
  $('#login').checked = s.login; $('#updates').checked = s.updates !== false;
  $('#pinBtn').classList.toggle('on', !!s.pinned); $('#pinBtn').title = t(s.pinned ? 'unpin' : 'pin'); $('#pinBtn').setAttribute('aria-label', $('#pinBtn').title);
  drawTheme();
}
function drawTheme() { $('#themeIcon').innerHTML = dark() ? ICON.sun : ICON.moon; }
matchMedia('(prefers-color-scheme: dark)').addEventListener('change', drawTheme);
$('#themeBtn').onclick = async () => apply(await window.arcus.set('theme', dark() ? 'light' : 'dark'));
$('#settingsBtn').onclick = () => { $('#nameInput').value = state.alias; $('#settings').showModal(); };
$('#closeSettings').onclick = () => $('#settings').close();
$('#saveName').onclick = async () => { if (!$('#nameInput').value.trim()) return toast(t('enter_name')); apply(await window.arcus.rename($('#nameInput').value)); toast(t('saved')); };
$('#nameInput').addEventListener('keydown', e => { if (e.key === 'Enter') $('#saveName').click(); });
$('#autoSave').onchange = async () => apply(await window.arcus.set('autoSave', $('#autoSave').checked));
$('#login').onchange = async () => apply(await window.arcus.set('login', $('#login').checked));
$('#updates').onchange = async () => apply(await window.arcus.set('updates', $('#updates').checked));
$('#checkUpdate').onclick = async () => {
  const b = $('#checkUpdate'); b.disabled = true; b.textContent = t('checking');
  try { await window.arcus.updateCheck(); } finally { b.disabled = false; b.textContent = t('check_update'); }
};
// ---- Update offer: update now, remind later (tomorrow), or skip this version ----
// While it downloads, "later" is "cancel": on a slow network it could take an hour with the window blocked.
function showUpdate(info) {
  if (!info) return;
  $('#updateTitle').textContent = t('update_title', info.version);
  $('#updateText').textContent = t('update_text', state.version || '');
  $('#updateProgress').hidden = true; $('#updateLater').textContent = t('update_later');
  for (const id of ['#updateNow', '#updateLater', '#updateSkip']) $(id).disabled = false;
  if (!$('#update').open) $('#update').showModal();
}
window.arcus.onUpdate(showUpdate);
window.arcus.onUpdateProgress(p => {
  $('#updateProgress').hidden = false;
  if (typeof p === 'number') { $('#updateProgress').value = p; return; }
  $('#updateProgress').removeAttribute('value'); $('#updateText').textContent = t('update_' + p); // unpacking, waiting
});
$('#updateNotes').onclick = () => window.arcus.updateNotes();
$('#updateLater').onclick = async () => { await window.arcus.updateAction('later'); $('#update').close(); };
$('#updateSkip').onclick = async () => { await window.arcus.updateAction('skip'); $('#update').close(); };
$('#update').oncancel = () => { window.arcus.updateAction('later'); };
$('#updateNow').onclick = async () => {
  for (const id of ['#updateNow', '#updateSkip']) $(id).disabled = true;
  $('#updateLater').textContent = t('cancel');
  $('#updateText').textContent = t('update_downloading'); $('#updateProgress').hidden = false; $('#updateProgress').removeAttribute('value');
  const r = await window.arcus.updateAction('install');
  if (r.canceled) return;
  if (r.restart) { $('#updateLater').disabled = true; $('#updateText').textContent = t('update_restart'); return; }
  if (r.folder) { $('#updateText').textContent = t(r.manual === 'linux' ? 'update_linux' : 'update_manual', r.folder); $('#updateProgress').hidden = true; $('#updateLater').disabled = false; $('#updateLater').textContent = t('ok'); return; }
  $('#updateText').textContent = t(r.error || 'update_failed');
  $('#updateProgress').hidden = true; $('#updateLater').textContent = t('update_later');
  for (const id of ['#updateNow', '#updateLater', '#updateSkip']) $(id).disabled = false;
};
$('#pinBtn').onclick = async () => apply(await window.arcus.set('pinned', !state.pinned));
$('#background').onchange = async () => apply(await window.arcus.set('background', $('#background').checked));
$('#chooseFolder').onclick = async () => apply(await window.arcus.chooseFolder());
$('#languageSelect').onchange = async () => { const s = await window.arcus.set('language', $('#languageSelect').value); applyLanguage(s.language); apply(s); drawDevices(devices); loadMessages(); };
$('#clipboardToggle').onchange = async () => {
  const on = $('#clipboardToggle').checked;
  if (on && !localStorage.getItem('clipboardExplained')) {
    $('#clipboardToggle').checked = false;
    if (!await ask({ title: t('clipboard_title'), text: t('clipboard_explain'), yes: t('turn_on') })) return;
    localStorage.setItem('clipboardExplained', '1');
  }
  apply(await window.arcus.set('clipboard', on));
};

// Web devices: pair browsers through the Arcus service (globe button).
let codeTimer = null, codeExpires = 0;
async function openWeb() {
  $('#webError').textContent = '';
  $('#webDialog').showModal();
  drawWeb();
}
function drawWeb() {
  const enrolled = !!state.web?.enrolled;
  $('#enroll').hidden = enrolled; $('#pairing').hidden = !enrolled;
  $('#siteUrl').textContent = state.web?.site || '';
  if (enrolled) { drawWebList(); if (Date.now() >= codeExpires) newCode(); else startCodeTimer(); }
  else setTimeout(() => $('#ticket').focus(), 50);
}
let webCount = -1;
function drawWebList() {
  const list = devices.filter(d => d.web);
  // A new browser just used the code on screen: show a fresh one for the next pairing.
  if (webCount >= 0 && list.length > webCount && $('#webDialog').open && state.web?.enrolled) newCode();
  webCount = list.length;
  $('#webNone').hidden = list.length > 0;
  $('#webList').replaceChildren(...list.map(d => {
    const li = el('li'); li.append(el('span', '', d.name));
    const rename = el('button', 'ghost small', t('rename'));
    rename.onclick = async () => {
      const value = await ask({ title: t('rename'), yes: t('save'), input: d.name });
      if (value === null) return; if (!value) return toast(t('enter_name'));
      const r = await window.arcus.webRename(d.id, value); if (!r.ok) toast(explain(r.error));
    };
    const del = el('button', 'ghost small danger', t('delete_device'));
    del.onclick = () => deleteDevice(d.id, d.name, true);
    li.append(rename, del);
    return li;
  }));
}
// The QR code opens Arcus Web as …/#pair=<code>, which pairs the browser by itself. Drawn as one SVG path (no inline styles).
function drawQr(box, text) {
  if (!text) { box.replaceChildren(); return; }
  const qr = qrcode(0, 'M'); qr.addData(text); qr.make();
  const n = qr.getModuleCount(), m = 2, ns = 'http://www.w3.org/2000/svg';
  let d = '';
  for (let r = 0; r < n; r++) for (let c = 0; c < n; c++) if (qr.isDark(r, c)) d += `M${c + m} ${r + m}h1v1h-1z`;
  const svg = document.createElementNS(ns, 'svg'), path = document.createElementNS(ns, 'path');
  svg.setAttribute('viewBox', `0 0 ${n + 2 * m} ${n + 2 * m}`); svg.setAttribute('shape-rendering', 'crispEdges');
  path.setAttribute('d', d); path.setAttribute('fill', '#000'); svg.append(path); box.replaceChildren(svg);
}
let codeRequest = 0;
async function newCode() {
  const request = ++codeRequest;
  $('#pairCode').textContent = '···· ····'; $('#codeExpiry').textContent = ''; drawQr($('#pairQr'), '');
  const r = await window.arcus.webCode();
  if (request !== codeRequest) return; // another code was asked for meanwhile; the service only honours the last one
  if (!r.ok) { $('#webError').textContent = /^web_/.test(r.error) ? t(r.error) : r.error; return; }
  $('#webError').textContent = '';
  $('#pairCode').textContent = r.code.slice(0, 4) + ' ' + r.code.slice(4);
  drawQr($('#pairQr'), state.web.site + '/#pair=' + r.code);
  // Codes last 5 minutes. The service's clock is not used: on a computer whose clock is wrong (common with two
  // systems on one PC and in virtual machines) every new code would look expired.
  codeExpires = Date.now() + 300000;
  startCodeTimer();
}
/** Counts down the code on screen while the dialog is open (also when it is opened again with the same code). */
function startCodeTimer() {
  clearInterval(codeTimer);
  const tick = () => {
    const left = Math.max(0, codeExpires - Date.now());
    if (!left) { clearInterval(codeTimer); $('#codeExpiry').textContent = t('web_expired'); $('#pairCode').textContent = '···· ····'; drawQr($('#pairQr'), ''); return; }
    const s = Math.ceil(left / 1000);
    $('#codeExpiry').textContent = t('web_expires', `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`);
  };
  tick();
  if ($('#webDialog').open) codeTimer = setInterval(tick, 1000);
}
$('#webBtn').onclick = openWeb;
$('#closeWeb').onclick = () => $('#webDialog').close();
$('#webDialog').addEventListener('close', () => clearInterval(codeTimer));
$('#newCode').onclick = newCode;
$('#copySite').onclick = () => { window.arcus.copy(state.web.site); toast(t('copied')); };
$('#openSite').onclick = () => window.arcus.webSite();
$('#enrollBtn').onclick = async () => {
  $('#enrollBtn').disabled = true; $('#webError').textContent = '';
  const r = await window.arcus.webEnroll($('#ticket').value);
  $('#enrollBtn').disabled = false;
  if (!r.ok) { $('#webError').textContent = /^web_/.test(r.error) ? t(r.error) : r.error; return; }
  $('#ticket').value = ''; state.web.enrolled = true; codeExpires = 0; drawWeb();
};
$('#ticket').addEventListener('keydown', e => { if (e.key === 'Enter') $('#enrollBtn').click(); });
window.arcus.onWebState(w => { state.web = w; if ($('#webDialog').open) drawWeb(); });

// Leaving wide layout with no open conversation shows the list; Escape closes the conversation on narrow windows.
addEventListener('keydown', e => { if (e.key === 'Escape' && current && !wide() && !document.querySelector('dialog[open]')) closeChat(); });

window.arcus.state().then(s => {
  applyLanguage(s.language);
  apply(s);
  drawDevices(s.devices);
  s.received.forEach(f => addFile(f, false));
  if (s.issue) showIssue(s.issue);
  if (s.updateIncomplete) ask({ title: t('update_incomplete'), text: t({ space: 'update_incomplete_space', half: 'update_incomplete_half' }[s.updateIncomplete] || 'update_incomplete_text'), yes: t('check_update'), no: t('ok') }).then(again => again && $('#checkUpdate').click());
});
