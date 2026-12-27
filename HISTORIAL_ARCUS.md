# ARCUS · historial y contexto para continuar

Estado comprobado el 4 de diciembre de 2026. Este documento reúne el contexto necesario para retomar el proyecto en otro chat.

## Estado actual

- **Repositorio y descargas.** El código está en [LQME333/ARCUS](https://github.com/LQME333/ARCUS). La versión 1.0.0 tiene paquetes para macOS (DMG y ZIP), Windows x64 y ARM64 (ZIP), Linux x64 y ARM64 (tar.gz con instalador) y Android (APK). HarmonyOS espera la firma de AppGallery. Las pruebas de la publicación están en [docs/测试结果-2026-12-03.md](docs/测试结果-2026-12-03.md). El Mac usa firma ad hoc, Windows no está firmado y el APK usa la clave de depuración hasta que haya una clave de publicación.

## Qué hace ARCUS y qué se acordó

ARCUS conecta un Mac y un móvil Huawei en la misma red Wi‑Fi. Descubre dispositivos automáticamente, transfiere archivos en ambos sentidos y permite activar por separado la sincronización del portapapeles de texto. La interfaz está disponible en español, inglés y chino simplificado.

- Mantener el máximo de **30 archivos por lote** y admitir **al menos 1 GiB por archivo**, es decir, 1024 MiB. Se verificó ese tamaño con SHA‑256.
- De forma predeterminada, el receptor confirma el lote una vez y los archivos se envían secuencialmente. Al cancelar, se conserva lo ya recibido y se limpia el archivo incompleto.
- La conexión manual mediante IP queda fuera del alcance actual. Se retiró de ambos clientes en 0.2.0.
- El envío usa HTTP en el puerto `53317`. El descubrimiento usa UDP en el mismo puerto y el grupo multicast `224.0.0.167`. El portapapeles usa TCP en el puerto `53318`.
- ARCUS anuncia su presencia cada 5 segundos mientras realiza el descubrimiento. A los 15 segundos sin avisos, el dispositivo figura sin conexión. La oferta de recepción tiene su propio plazo de 60 segundos.
- macOS usa Swift, SwiftUI y AppKit, con una aplicación de barra de menús y un selector nativo de archivos. Huawei usa ArkTS, ArkUI y Share Kit. El proyecto de macOS apunta a macOS 26 o posterior. El cliente móvil apunta al SDK 26.0.0 y declara como mínimo HarmonyOS 6.0, API 20. La validación en el teléfono físico se hizo con API 26.

## Historial de versiones

| Versión | Implementación y correcciones |
| --- | --- |
| **0.1.0** | Primera compilación local. Se empaquetó la app de macOS, se probó su arranque, el descubrimiento con un dispositivo simulado, la recepción de hasta 100 MB, la cancelación y el portapapeles Unicode. El cliente móvil compiló con el SDK público de OpenHarmony y un sustituto de Share Kit. Se simularon transferencias en ambos sentidos. |
| **0.2.0** | Se añadió el envío de hasta 30 archivos por lote. Para Huawei, el receptor confirma tramos de 4 MiB después de escribirlos, lo que evita llenar el búfer cuando el disco va más lento que la red. Se verificó 1 GiB por archivo y se corrigieron el bloqueo del receptor al cancelar mientras esperaba confirmación y el conflicto con temporales preexistentes en macOS. Se retiró **Añadir por IP**. |
| **0.3.0** | Los archivos recibidos de Huawei volvieron a aparecer al reabrir la app, incluidos archivos de versiones anteriores. El remitente pasó a consultar al receptor antes de dar por fallido un envío tras perderse una confirmación, evitando duplicados. Se añadió limpieza en el arranque de temporales reconocidos como propios tras un cierre forzado. Los `.part` antiguos de origen indeterminado se conservan. |
| **0.4.0** | Se conservó el contenido recibido por Share Kit cuando había otra transferencia activa, fallaba el envío o el portapapeles estaba desactivado. Se liberaron las escrituras pendientes al cancelar y las sesiones de Mac cuando el remitente se desconecta justo después de aceptar. El portapapeles cierra el enlace anterior si cambia la IP del dispositivo y el Huawei reintenta el descubrimiento tras un fallo de red. Fue la primera versión publicada en GitHub, con el commit base `36228db`. |
| **Correcciones posteriores a v0.4.0** | Se compiló y firmó con el SDK de Huawei, se probó en el móvil físico y se solucionaron los fallos de descubrimiento por Wi‑Fi y del selector del Mac. El código se publicó en `main` como `ddf5bff`. Las copias instaladas conservan el número de versión 0.4.0. |
| **0.5.0** | Se añadió el guardado automático y se rediseñó la interfaz de ambos clientes. El Mac muestra las ofertas bajo el dispositivo, cambia el idioma en el momento y aplica una transición radial al cambiar de tema. Huawei usa una lista de archivos más compacta, permite descartar archivos pendientes con un gesto y extiende el degradado hasta la barra de estado. Ambos clientes comparten la paleta naranja y violeta y el icono de Arcus. |
| **0.6.0** | Se añadieron el cliente web con servicio en Cloudflare, el cliente de Android y la gestión de dispositivos: alias, contactos sin conexión y conversaciones por dispositivo. |
| **1.0.0** | Cliente de escritorio para Windows y Linux (x64 y ARM64) con arranque al iniciar sesión y ventana fija. Transferencias por tramos con reanudación y acuses entre todas las plataformas. Acceso al servicio web desde redes que secuestran las IP de Cloudflare, con verificación del certificado. Búsqueda y filtros del chat en escritorio y Android. Errores del servicio web traducidos. Se probaron todas las parejas de plataformas y se corrigieron los fallos B01–B23. |
| **1.0.1** | El servicio web se abre a todo el mundo: sin credencial de registro, con un grupo aislado por persona, unión de dispositivos con el código de 8 cifras, retención de 7 días y cuotas para no salir del plan gratuito. Consultas adaptativas (3 s tras actividad, 30 s o 10 min en reposo). Nueva interfaz web con iconos por tipo, estado en línea, miniaturas, varios archivos, arrastrar y pegar, progreso y diseño móvil. Política de privacidad actualizada. |
| **1.0.2** | Menú de archivo en todas las plataformas (abrir, copiar, guardar, compartir o guardar en la galería, y «Detalles del archivo» con nombre, tipo, tamaño exacto, dimensiones, fecha y dispositivo). Bandeja de envío de hasta 30 archivos (elegidos, pegados o arrastrados) que se desliza a los lados, con aviso al pasar del límite; se pueden pegar capturas y archivos sin perder calidad. Seis o más archivos seguidos se agrupan en una tarjeta con cuatro miniaturas y «+N» que se despliega en una lista (Mac, Windows, Linux, Android, HarmonyOS y web). Las fotos .jpe, .heif y similares se ven como imágenes: los emisores envían el tipo MIME real y los receptores también reconocen la extensión, incluso en registros antiguos. Un archivo se abre también la segunda vez (Mac y HarmonyOS). Los navegadores cerrados aparecen como «Web · sin conexión» (antes siempre en línea); una consulta fallida al servicio web se reintenta a los 5–60 s en vez de 10 min y Android recuerda la lista. Android y HarmonyOS ya no muestran los dispositivos sin conexión al volver a la app y preguntan por HTTP a los conocidos cuando se pierde la multidifusión (OPPO veía el Mac desconectado). 120 Hz al desplazarse y en animaciones en Android y HarmonyOS. HarmonyOS: aviso de privacidad en el primer inicio (política alojada en AppGallery Connect) y edición de AppGallery solo para la red local, enviada a revisión el 14 de diciembre. |
| **1.0.3** | Aviso de actualización en Mac, Windows, Linux y Android: una vez al día (desactivable) se consulta la última versión en GitHub y se ofrece actualizar, recordar más tarde u omitir esa versión. Android descarga el APK y lo instala con una sesión de `PackageInstaller` (abrirlo con `ACTION_VIEW` fallaba en ColorOS); Windows descomprime y sustituye los archivos al salir; Mac descarga y abre el DMG (el sandbox impide reemplazarse a sí mismo); Linux deja el paquete en Descargas. Todo se verifica con `SHA256SUMS` y conserva los datos (probado en el OPPO: base de datos, archivos y ajustes idénticos tras actualizar). |
| **1.0.4** | Todas las apps marcan 1.0.4 y tienen **Buscar actualizaciones** y **Buscar ahora** en el mismo sitio de Ajustes; HarmonyOS lo estrena (GitHub en el HAP publicado, AppGallery en la edición de la tienda). Windows: el cambio de archivos al actualizar ya no se queda en una ventana de consola, vuelve a abrir Arcus y reintenta si Windows aún retiene la carpeta. El resultado de **Buscar ahora** se ve aunque Ajustes esté abierto. Android: compartir desde la galería o el gestor de archivos a Arcus, Intro envía (Mayús+Intro, salto de línea) y el foco sigue en el campo tras enviar. Fotos del chat con su propia forma en Mac y HarmonyOS. El chat ya no salta al final mientras se leen mensajes anteriores (HarmonyOS y Android). HarmonyOS: compartir documentos a Arcus y la tarjeta para elegir dispositivo aparece aunque haya un chat abierto. |
| **1.0.5** | Vincular la web con un código QR: Mac, Windows, Linux, Android y HarmonyOS (HAP de GitHub) muestran, junto al código de 8 cifras, un QR que abre Arcus Web con el código y vincula el navegador sin escribir nada. Android genera el QR con un codificador propio, sin bibliotecas. Primera versión para probar la actualización desde 1.0.4 (botón, comprobación automática y datos conservados). Revisión previa a la publicación (12-20, ver `RELEASE_AUDIT_1.0.5.md`): correcciones de seguridad (nombres de archivo, difusión del instalador en Android, archivos propios compartidos, límite de códigos por /64 en IPv6), transferencias LAN que quedaban bloqueadas, actualizaciones y peticiones web con tiempo máximo y mensajes claros donde GitHub o workers.dev están bloqueados, menos memoria y redibujados, y web que ya no se queda en blanco sin conexión. |

Las versiones 0.1.0 a 0.3.0 fueron compilaciones locales. Para las confirmaciones intermedias y finales, la recuperación del envío requiere ARCUS 0.3.0 o posterior en ambos extremos y que se restablezca el contacto durante los reintentos.

## Correcciones de la sesión con los dispositivos reales

1. **Compilación en Huawei.** El SDK de Huawei detectó incompatibilidades de ArkTS en `Tcp.ets` y `FileTransfer.ets`. Se corrigió el tipo de error para ajustarlo a `HttpError` y conservar los estados de transferencia. La app compiló con Share Kit real, se firmó para el teléfono y se verificó su arranque.
2. **Descubrimiento en el Mac.** Tras cambiar de red, el grupo multicast podía seguir intentando anunciarse desde una dirección anterior. Ahora ARCUS recrea el grupo con un reintento si falla el envío del anuncio, además de recuperarlo si falla el grupo.
3. **Descubrimiento en Huawei.** El cliente abría el puerto antes de llamar a `addMembership`. En el teléfono, `addMembership` volvía a abrirlo y fallaba con «Invalid argument». Se eliminó la apertura previa. Después se observaron anuncios de los dos clientes en la red y se confirmó que el Huawei mostraba el Mac y ambos se registraban.
4. **Envío desde Descargas y Documentos.** El selector podía usar una referencia vieja del Huawei y descartar el envío tras 15 segundos. El selector pasó a abrirse de forma asíncrona y ARCUS consulta el estado actual del destinatario al pulsar **Enviar archivos**. También se pidió a macOS que active la ventana del selector y se añadió una indicación de selección múltiple.
5. **Copias duplicadas del Mac.** Se movieron a la Papelera seis copias antiguas, de prueba o de respaldo que sobraban. La copia actual está en `/Applications/Arcus.app`; el 4 de diciembre de 2026 se volvieron a retirar cinco copias duplicadas y `scripts/build-macos.py` pasó a actualizar esa misma copia. El icono verde de la cremallera que aparecía en la búsqueda era la Utilidad de Compresión de macOS.

## Qué se comprobó

| Prueba | Evidencia |
| --- | --- |
| Instalación y apertura de ARCUS en el Huawei | Confirmadas en el dispositivo físico con el HAP firmado. |
| Descubrimiento Mac ↔ Huawei | Confirmado en la misma red Wi‑Fi con el Huawei en primer plano. |
| Envío del Huawei al Mac | El usuario confirmó que ya le funciona. |
| Envío del Mac al Huawei físico desde Descargas | Se comprobó que la solicitud llega al Huawei. La app del móvil pasó a segundo plano durante esa prueba y quedó por verificar la recepción final del archivo. |
| Acceso a Documentos y selección múltiple en el Mac | Se abrió el selector real, se marcaron varios archivos, se probó `⌘ A` y se comprobó que se activaba **Enviar archivos**. En otra prueba, un archivo de Descargas llegó íntegro a un receptor local tras dejar abierto el selector casi un minuto. |
| 1 GiB por archivo y 30 por lote | Verificado con SHA‑256 en las pruebas de macOS y en una simulación Swift ↔ Huawei en ambos sentidos. También se comprobó el rechazo de un lote de 31. Queda por repetir la prueba de 1 GiB entre los dos dispositivos físicos. |
| Rechazo, cancelación, temporales y reinicios | Pasaron las pruebas de desconexión antes y después de confirmar, cancelación, conservación de un temporal ajeno, limpieza al reiniciar y confirmación perdida sin duplicados. En Huawei simulado reaparecieron 33 archivos recibidos. |
| Portapapeles | Se probó el transporte de Unicode, tramas fragmentadas, truncamiento a 1 MB y cierre del enlace al cambiar de IP. Queda por completar la revisión de portapapeles en el par físico. |

Tras las últimas correcciones, se volvió a ejecutar la prueba de regresión de macOS y se verificó que las fuentes del cliente móvil en GitHub coinciden con las usadas para compilar e instalar el HAP corregido. La revisión visual completa en los tres idiomas, en más tamaños de ventana y en otras versiones de los sistemas queda pendiente. El README recoge las comprobaciones realizadas durante el desarrollo.

## Cómo compilar y probar

### Mac

Las pruebas se hicieron en un MacBook Air M4 con macOS 27.2.1. Desde la carpeta principal del proyecto, usa Xcode con el esquema `Arcus` o ejecuta los comandos de abajo.

```sh
python3 scripts/build-macos.py
python3 scripts/test-macos-receiver.py
python3 scripts/test-macos-receiver.py --large --check-timeout
```

La compilación local actualiza la copia de uso diario en `/Applications/Arcus.app`. El 29 de noviembre de 2026 se comprobó que, tras reemplazarla, seguían disponibles la identidad del dispositivo, el historial y el ajuste de guardado automático. Consulta las [reglas de conservación de datos](README.es.md#actualizaciones-y-datos-locales). Para probar 1 GiB, reserva espacio para el original, la copia y los temporales. Si macOS muestra un aviso de red local, autoriza ARCUS para que pueda descubrir dispositivos.

### Huawei

El teléfono de pruebas usa HarmonyOS 7.0, API 26 y compilación de sistema `7.0.0.111`. El Mac tenía instalado DevEco Studio `26.0.1.290` para ARM64, que incluye el SDK 26.0.1 Beta1. Con ese entorno se compiló, firmó y ejecutó en el teléfono. Para preparar una distribución, retomar con un SDK **Release** compatible.

1. Abre `harmonyOS` en DevEco Studio. Puedes usar una copia de trabajo fuera del repositorio para la configuración de firma.
2. Desbloquea el Huawei y conéctalo por USB‑C. En el móvil, activa **Ajustes → Sistema → Opciones de desarrollador → Depuración USB** y acepta la autorización del Mac. Si faltan las opciones de desarrollador, toca siete veces la versión del software en **Acerca del dispositivo**.
3. En DevEco Studio, abre **Project Structure → Signing Configs** y usa la firma automática con el HUAWEI ID. Comprueba que el Huawei aparece como conectado. El perfil de prueba se genera para los dispositivos autorizados.
4. Construye y ejecuta el módulo `entry`. El HAP firmado suele quedar en `entry/build/default/outputs/default/entry-default-signed.hap`. Si ya tienes ese paquete, los siguientes comandos comprueban la conexión, actualizan la instalación y abren la app.

```sh
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
"$HDC" list targets
"$HDC" install -r entry/build/default/outputs/default/entry-default-signed.hap
"$HDC" shell aa start -b app.arcus.transfer -m entry -a EntryAbility
```

Para probar el Wi‑Fi, deja ARCUS abierto y visible en el Huawei y usa el icono del Mac. Si Huawei pasa a segundo plano, ARCUS pausa el descubrimiento y puede cerrar una oferta pendiente. En el Mac puedes seleccionar varios archivos con **⌘ + clic** o usar **⌘ A** en la carpeta abierta. Conserva las claves y perfiles de firma fuera de Git. [Guía de Huawei para probar en un dispositivo real](https://developer.huawei.com/consumer/en/doc/doccenter-deveco-studio/ide-run-device/)

## Pendientes

Consulta [PENDIENTES.md](PENDIENTES.md) para ver las mejoras previstas.
