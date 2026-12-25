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
- [x] **AppGallery 1.0.6:** rechazada el 25-12; los 4 motivos son por el chat (ver `docs/鸿蒙上架.md`). Propuesta: edición de la tienda sin chat, pendiente de decisión.

## 1.0.7

- [ ] **HarmonyOS como punto de acceso:** con el móvil compartiendo su conexión, los demás dispositivos no encuentran Arcus porque su anuncio no sale por el punto de acceso (visto el 25-12 en el Mate 80; la transferencia sí funciona). Corrección escrita en `Discovery.ets` con pruebas simuladas (`harmonyOS/test/hotspot.cjs`). **Falta probarla en el teléfono:** USB conectado, punto de acceso activo y el Mac en él; al reiniciar Arcus deben encontrarse solos. Si el sistema no envía el anuncio por esa red, recorrer `192.168.43.2-254` como hace Android.
