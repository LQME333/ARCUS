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
- [x] **LocalSend oficial (https, 2.x).** Envío y recepción en todas las plataformas.
- [ ] **Paquete de transición para la OPPO.** Falta escribir la contraseña de la clave de publicación.
- [ ] **Carpetas de LocalSend** (nombres con `/`): se rechazan con 400.
- [ ] **Portapapeles entre dos Android:** el texto más antiguo puede sustituir al más nuevo (hace falta cambiar el protocolo).
- [ ] **Publicar 1.0.6:** primero el servicio web y el sitio, después las aplicaciones.
