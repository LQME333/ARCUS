# Pendientes de ARCUS

- [x] **Recepción automática.** Disponible en Ajustes de macOS y Huawei.
- [x] **Carpeta de destino en Huawei.** Disponible en Ajustes. El selector se abrió en el teléfono físico. Pendiente verificar la escritura y el acceso tras reiniciar con una carpeta elegida por el usuario.
- [ ] **Animaciones de conexión.** Explorar animaciones para la búsqueda de dispositivos, la conexión y la desconexión.
- [x] **Pruebas de interfaz y compatibilidad.** Probado en máquinas virtuales de Windows ARM y Linux ARM, Android y HarmonyOS físicos y el Mac (ver `docs/测试结果-2026-12-03.md`). Falta la revisión visual de la interfaz del Mac y repetir en el PC con Windows x64.

- [x] **Verificación del cliente web.** Repetir el envío y la recepción desde la interfaz de chat de Huawei; probar la apertura de adjuntos en el cliente Android y el límite de 32 MiB en el servicio público. El chat web de Android muestra actualmente el nombre del archivo.
- [ ] **Distribución.** Notarización de macOS (Developer ID), firma de Windows y firma de AppGallery (la clave de publicación de Android ya existe) para HarmonyOS. El APK ya se probó en hardware Android.

## 1.0.6 (revisión del 2026-12-22, ver `RELEASE_AUDIT_1.0.6.md`)

- [x] **Actualización en Android con firma distinta.** Se explica antes de instalar; paquete de transición con `scripts/build-android.sh --transition`.
- [x] **Actualización en el Mac.** Tarjeta en Ajustes y cierre automático al abrir el DMG.
- [x] **Actualización en Windows con rutas chinas.** Electron 43 y sustitución nueva; probado en el PC x64.
- [x] **Paquete de transición para la OPPO.** Instalado el 22-12 sin perder datos; la versión oficial 1.0.5 de GitHub se instala encima sin conflicto de firma.
- [ ] **Portapapeles entre dos Android:** el texto más antiguo puede sustituir al más nuevo (hace falta cambiar el protocolo).
- [x] **Publicar 1.0.6:** servicio web, sitio y aplicaciones publicados el 22-12.
- [x] **AppGallery 1.0.6:** rechazada el 25-12; los 4 motivos son por el chat (ver `docs/鸿蒙上架.md`). Edición sin chat (versionCode 17) enviada a revisión el 25-12 a las 20:06 (预审中); falta el resultado.

## 1.0.7

- [x] **HarmonyOS como punto de acceso:** el móvil que comparte su conexión no se anunciaba por ella. Corregido en `Discovery.ets` y probado el 25-12 en el Mate 80: el Mac recibe sus anuncios y se encuentran solos en unos 3 s. Se publica con la 1.0.7.
- [ ] **Vincular Arcus Web escaneando un QR de la página** (pedido el 27-12; programado y probado en la Xiaomi ese día, falta publicarlo):
  - La página muestra un QR de un solo uso (2 minutos; al escanearlo, otros 2 para responder) junto al código de 8 cifras, que sigue igual. En un móvil, o si el servicio no da el enlace, queda como antes. Los enlaces solo están en la memoria del servicio: abrir la página no gasta escrituras.
  - La cámara del móvil abre Arcus (`LinkOpen`, App Links), que pregunta «¿Conectar este navegador?» con su nombre. **Sin «Conectar» no entra nadie.** Un móvil que no ha usado la función web se registra al aceptar.
  - Arcus para Android tiene además su propio botón de escanear (`Scan`, `QrReader`), a la izquierda de «Web»: pide la cámara solo al pulsarlo, no guarda ni envía imágenes y no usa ninguna biblioteca. Es el camino más seguro: no depende de la cámara de cada marca.
  - Si el móvil no abre Arcus solo, `/link` ofrece «Abrir Arcus», la descarga, o explica qué hacer en WeChat y en un iPhone.
  - **Orden al publicar:** primero el servicio web (con `/.well-known/assetlinks.json`), después las aplicaciones: Android comprueba ese archivo al instalar o actualizar. Solo vale con la firma de publicación.
  - Probado el 27-12 en la Xiaomi (HyperOS 1) con una aplicación de prueba aparte: el botón de escanear leyó el código de la pantalla del Mac en un segundo y el navegador entró al pulsar «Conectar»; también cancelar, código usado, sin permiso de cámara, sin registrar, y desde Chrome. Falta: la OPPO, y tras publicar el servicio, la cámara del sistema y WeChat.
