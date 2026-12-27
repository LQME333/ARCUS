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
- [ ] **Vincular Arcus Web escaneando un QR de la página** (pedido el 27-12): hoy el QR lo muestra la app y lo lee el móvil que hará de navegador; en el navegador de un ordenador hay que escribir las 8 cifras. Propuesta, sin permiso de cámara ni lector propio:
  1. La página pide al servicio un enlace de un solo uso (unos 2 minutos, con límite por dirección) y lo muestra como QR junto al campo del código, que se queda para las versiones anteriores.
  2. La cámara del móvil lo lee y Android abre Arcus directamente (App Links: `intent-filter` con `autoVerify` y `/.well-known/assetlinks.json` con la huella de la firma de publicación). Si Arcus no está instalado o es anterior, se abre una página que lo explica y ofrece la descarga.
  3. Arcus pregunta «¿Conectar este navegador?» con su nombre, por ejemplo «Chrome · Windows», y **no conecta nada sin esa confirmación**: un QR ajeno daría a otra persona acceso a los mensajes web del grupo.
  4. La página pregunta al servicio y entra sola al confirmarse. El enlace deja de servir al usarlo, al caducar o al rechazarlo.
  - Por comprobar: qué hacen las cámaras de ColorOS y HyperOS con los App Links y el lector de WeChat, que abre su propio navegador. Primero el servicio y la página, después Android. La edición de AppGallery no tiene la función web.
