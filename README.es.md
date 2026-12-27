# Arcus 1.0.7

[English](README.md) · **Español**

Arcus conecta Mac, Windows, Linux, Android y HarmonyOS en la misma red Wi-Fi mediante descubrimiento automático. Envía hasta 30 archivos por lote, sincroniza texto del portapapeles y ofrece un chat por dispositivo con historial local. Solo se conecta con otros dispositivos con Arcus; LocalSend queda fuera aunque esté en la misma red. Por defecto, el receptor confirma el lote una vez y los archivos se envían secuencialmente. Puedes activar el guardado automático en Ajustes. Si el lote se cancela, se elimina el archivo incompleto y se conservan los archivos ya recibidos. El portapapeles se activa por separado en cada dispositivo.

## Descargas

La [página de descargas](https://arcus-site.arcus-lqme.workers.dev) y [GitHub Releases](https://github.com/LQME333/ARCUS/releases/latest) ofrecen los paquetes de la última versión publicada:

| Plataforma | Paquete | Requisitos |
| --- | --- | --- |
| macOS | `Arcus-macOS.dmg` o `Arcus-macOS.zip` | Apple Silicon, macOS 26 o posterior |
| Windows | `Arcus-Windows-x64.zip` o `Arcus-Windows-arm64.zip` | Windows 10 o posterior |
| Linux | `Arcus-Linux-x64.tar.gz` o `Arcus-Linux-arm64.tar.gz` | Distribuciones de escritorio con X11 o Wayland |
| Android | `Arcus-Android.apk` | Android 10 o posterior |
| HarmonyOS | En revisión en AppGallery; `Arcus-HarmonyOS.hap` de depuración en Releases | HarmonyOS 6.0 o posterior |

Los paquetes de escritorio superan el límite de 25 MiB de los archivos estáticos de Workers. Se guardan en el bucket privado de R2 `arcus-downloads` y los sirve `site/worker.js`, solo para esos cuatro nombres. `SHA256SUMS` contiene las sumas de comprobación de cada paquete. La copia de Mac no está notarizada y los paquetes de Windows no están firmados. La primera vez, macOS pide **Abrir igualmente** en Privacidad y seguridad, y Windows pide **Más información → Ejecutar de todas formas**.

Desde 1.0.3, las apps de Mac, Windows, Linux y Android comprueban una vez al día en GitHub si hay una versión nueva (se puede desactivar en Ajustes) y ofrecen **Actualizar**, **Más tarde** u **Omitir esta versión**. Android descarga el APK y abre el instalador del sistema; Windows sustituye los archivos y vuelve a abrir Arcus; Mac descarga el DMG para arrastrar Arcus a Aplicaciones; Linux deja el paquete en Descargas para `sudo ./install.sh`. Cada descarga se comprueba con `SHA256SUMS` y la actualización conserva los chats, los ajustes y los archivos recibidos. Desde 1.0.4, el HAP de HarmonyOS publicado en GitHub hace la misma comprobación y **Actualizar** abre la página de la versión; la edición de AppGallery no consulta GitHub: **Buscar ahora** pregunta a AppGallery, que muestra su propio aviso e instala la actualización. En todas las apps, **Buscar ahora** muestra el resultado («Arcus está actualizado») aunque Ajustes esté abierto.

### China continental

Las funciones de red local (descubrimiento, envío de archivos, chat y portapapeles) no necesitan Internet y funcionan igual en China continental. Allí suelen estar bloqueados o ser muy lentos `*.workers.dev` (Arcus Web, la página de descargas y el servicio web de las apps) y las descargas de GitHub (actualizaciones). Desde 1.0.5 las apps no se bloquean por ello: la comprobación de actualizaciones y las peticiones al servicio web tienen un tiempo máximo y muestran un mensaje claro, y la red local sigue funcionando. Hacer que esos servicios funcionen en China requiere un dominio o servidor accesible desde allí. La edición de AppGallery no usa ninguno de ellos.

## Cliente web

Abre [Arcus Web](https://arcus-transfer.arcus-lqme.workers.dev). En cualquier Arcus (Mac, Windows, Linux, Android o HarmonyOS de depuración), pulsa «Web» o «远程» y luego «Mostrar código»: el código de ocho dígitos caduca en cinco minutos y sirve una sola vez. Desde 1.0.5 también aparece un código QR: al escanearlo con el móvil se abre Arcus Web con el código (`/#pair=…`, que no llega al servidor como parte de la URL) y el navegador se vincula solo. Desde 1.0.7 también funciona al revés: en un ordenador, la página muestra su propio código QR; pulsa el botón de escanear de Arcus para Android, apunta a la pantalla y confirma con «Conectar». No hace falta cuenta ni credencial. Cada dispositivo que empieza a usar la web crea su propio grupo; otro dispositivo tuyo se une al mismo grupo con el código que muestra el primero. Los grupos están aislados entre sí. La página está en español, inglés y chino: usa el idioma del navegador y se puede cambiar arriba. Los navegadores se nombran solos (por ejemplo «Chrome · macOS»). Un dispositivo sin conexión desde hace 7 días (o sin registro de conexión, como una identidad antigua tras reinstalar) puede retirarse desde la web; los dispositivos de las apps sin conexión durante 30 días se retiran solos y vuelven a unirse pulsando «Mostrar código». El servicio guarda los mensajes y adjuntos web como máximo 7 días (32 MB por archivo, 256 MB por dispositivo cada 7 días) y puede leerlos; el tráfico entre clientes nativos por Wi-Fi sigue siendo local. Los dispositivos registrados antes de 1.0.1 con la clave de la instalación o una credencial siguen en el grupo del propietario. [Política de privacidad](https://arcus-site.arcus-lqme.workers.dev/privacy) · [Configuración y pruebas](web/验收.md).

## macOS

Abre `Arcus.app` desde el Finder. Busca el icono de dos flechas en la barra de menús. Si macOS pide permiso para la red local o para enviar notificaciones, puedes concederlo desde el aviso del sistema. Los archivos aceptados se guardan en Descargas, salvo que elijas otra carpeta en Ajustes. El tema y el idioma se pueden cambiar desde Arcus. El cambio de idioma se aplica en el momento.

El proyecto de Xcode está en `macOS/Arcus.xcodeproj` y apunta a macOS 26 o posterior. El esquema compartido se llama `Arcus`. También se puede construir desde la raíz del proyecto con las herramientas de línea de comandos de Apple y Python 3.

```sh
python3 scripts/build-macos.py
```

El script instala o actualiza `/Applications/Arcus.app` (o `~/Applications/Arcus.app` si solo existe esa copia) y abre la versión recién compilada. Conviene tener una sola copia instalada para que Spotlight no muestre duplicados. Para exportar una copia de distribución, pasa una ruta `.app` que aún esté libre. La aplicación local usa firma ad hoc y los permisos del sandbox de macOS.

### Actualizaciones y datos locales

En macOS, reemplaza la copia de Arcus conservando el identificador `app.arcus.transfer` y el acceso al mismo contenedor. La actualización local reemplaza el paquete `.app`. El historial y los adjuntos del chat, la cola de envío, la identidad del dispositivo, los contactos, los mensajes sin leer y los ajustes se guardan en `~/Library/Containers/app.arcus.transfer/Data/Library/`. Los archivos que ya se guardaron en Descargas o en otra carpeta externa permanecen en sus ubicaciones.

Borrar el contenedor o restablecer los datos puede eliminar el historial y los envíos pendientes. Al actualizar una versión de macOS que tenía guardado automático por tiempo limitado, Arcus vuelve a pedir confirmación para los archivos nuevos. El usuario puede volver a activar el guardado automático en Ajustes.

## Windows y Linux

El cliente de escritorio está en `desktop/` y usa Electron. En Windows, descomprime el ZIP y abre `Arcus.exe`. En Linux, descomprime el paquete y ejecuta `sudo ./install.sh` dentro de la carpeta. El instalador copia Arcus en `/opt/Arcus`, añade la entrada al menú de aplicaciones y el comando `arcus`. `uninstall.sh` lo retira. Los ajustes permiten abrir Arcus al iniciar sesión y mantener la ventana siempre visible.

Para compilar los paquetes desde `desktop/`:

```sh
npm install
npm test
npm run package:win && npm run zip:win
npm run package:linux && npm run tar:linux
```

## Android

El código está en `android/`. `zsh scripts/build-android.sh` compila el APK de depuración con el SDK de Android sin Gradle. Con `--install`, lo instala con `adb install -r`, que conserva los datos. Con `--release`, compila el APK de publicación y lo firma con la clave de `~/.android/arcus-release.jks` (o `$ARCUS_KEYSTORE`); `apksigner` pide la contraseña en la terminal. La clave y su contraseña nunca van al repositorio.

## HarmonyOS

Abre la carpeta `harmonyOS` como proyecto en DevEco Studio 26 para Apple Silicon. El perfil usa HarmonyOS con SDK objetivo 26.0.0 y un mínimo declarado de HarmonyOS 6.0, API 20. El código usa Share Kit de Huawei y comprueba la disponibilidad de material inmersivo antes de aplicarlo.

Para probar en el teléfono, activa la depuración USB, conéctalo al Mac y selecciona el dispositivo en DevEco Studio. Configura **File → Project Structure → Signing Configs → Automatically generate signature**, inicia sesión con tu HUAWEI ID cuando Huawei lo pida y ejecuta el módulo `entry`. La firma registra el dispositivo para la instalación de depuración. [Guía oficial de instalación](https://developer.huawei.com/consumer/en/doc/harmonyos-guides/ide-software-install/).

Para conservar los datos del teléfono, actualiza la instalación existente con el mismo nombre de paquete y una firma compatible. Para un HAP de depuración, usa `hdc install -r <paquete.hap>` o la opción **Keep Application Data** de DevEco Studio. Una desinstalación normal puede eliminar el historial, los archivos pendientes de guardar y las preferencias de la aplicación. [Guía de HDC](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/hdc/) [Guía de instalación y firmas](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/bm-tool/).

En el móvil, mantén Arcus abierto para descubrir equipos, aceptar archivos y recibir texto. El botón de seguridad de HarmonyOS autoriza la lectura del portapapeles al tocarlo. La opción de compartir del sistema permite elegir un destinatario dentro de Arcus. Los archivos recibidos aparecen en **Archivos recibidos** aunque cierres Arcus o recibas más de 30. Toca el icono de descarga para mover un archivo a Archivos, o usa la acción de Galería para imágenes y vídeos compatibles. Tras guardarlo, desaparece de la lista. También puedes deslizar un archivo pendiente hacia la derecha más de la mitad de la fila y soltar para descartarlo. Con guardado automático, los nuevos archivos se guardan en la carpeta indicada en **Ajustes → Carpeta de destino**. Por defecto se usa `Descargas/app.arcus.transfer`.

## Conversaciones y dispositivos sin conexión

**Un dispositivo que Arcus solo ha detectado desaparece de la lista al quedar sin conexión si no tiene historial de conversación.** En macOS y HarmonyOS, los dispositivos con historial se conservan en la lista como **Sin conexión**. Puedes abrir la conversación y consultar los mensajes y archivos guardados en este dispositivo aunque el otro equipo esté apagado.

Desde el menú de la conversación puedes borrar el historial local y sus copias de archivos. Al hacerlo, el dispositivo sin conexión desaparece de la lista. Los archivos que guardaste por separado siguen en su carpeta de destino.

## Cola de envío sin conexión en macOS

Puedes enviar mensajes y archivos a un contacto de Arcus con historial aunque figure como **Sin conexión**. La cola guarda los mensajes y una copia de los archivos en el Mac. La lista de pendientes permite cancelar un elemento antes de que empiece y reintentar un envío de archivos interrumpido. Antes de reintentar, comprueba el último archivo en el equipo receptor. Los archivos ya confirmados se quitan de la cola.

Cuando ambos dispositivos vuelven a conectarse con Arcus en la misma red, la cola se procesa automáticamente. Para una transferencia normal se mantiene la configuración de recepción del otro equipo. Los adjuntos de chat se guardan en la conversación.

### Avisos de transferencias pendientes con Huawei Push Kit

El aviso opcional indica que hay contenido pendiente en el Mac. La vinculación habilita estos avisos. Su aparición en la pantalla bloqueada y el sonido dependen de la categoría autorizada por Huawei y de los ajustes del teléfono. Al tocarlo, HarmonyOS abre Arcus y el Mac procesa la cola cuando ambos equipos se reconocen. El chat y los archivos viajan por la red local.

1. Activa [Push Kit en AppGallery Connect](https://developer.huawei.com/consumer/en/doc/HarmonyOS-Guides/push-gettingstart/) para la aplicación firmada con el identificador `app.arcus.transfer`. Descarga la [clave de cuenta de servicio](https://developer.huawei.com/consumer/en/doc/HarmonyOS-Guides/push-jwt-token/) a una carpeta privada en el Mac.
2. En el Huawei, abre **Ajustes → Copiar código para avisos de transferencias pendientes**. Guarda temporalmente el código copiado como `pairing.json` y transfiérelo al Mac por un canal privado. Vuelve a registrar el dispositivo si reinstalas Arcus o cambia su token.
3. Desde la raíz del proyecto, con Node.js 18 o posterior, registra el código y mantén el servicio en ejecución mientras quieras enviar avisos.

```sh
node scripts/arcus-push-relay.mjs pair /ruta/privada/pairing.json
node scripts/arcus-push-relay.mjs serve ID_DEL_PROYECTO /ruta/privada/service-key.json es MARKETING --test
```

El modo `--test` marca los avisos como mensajes de prueba de Push Kit. Para producción usa `--production` con una categoría autorizada para tu proyecto. Conserva las claves fuera del repositorio. El servicio escucha solo en el Mac (`127.0.0.1:53586`) y lee los dispositivos vinculados en `~/.config/arcus-push/devices.json`. El comando `forget <UUID>` elimina una vinculación. Si el servicio está apagado, la cola local sigue disponible.

## Pruebas

Desde la raíz del proyecto.

```sh
python3 scripts/test-macos-receiver.py
python3 scripts/test-macos-receiver.py --large --check-timeout
```

Las pruebas usan puertos efímeros en loopback y guardan archivos en un directorio temporal. La opción `--check-timeout` verifica el plazo de confirmación de 60 segundos. La opción `--large` envía y verifica el SHA-256 de un archivo de 1 GiB (1.073.741.824 bytes). Ejecútala con espacio para la copia recibida y los demás archivos temporales.

| Verificación | Resultado en este Mac |
| --- | --- |
| Compilación Swift 6, concurrencia estricta y firma de la app | Pasó |
| Lanzamiento de `Arcus.app` y respuesta de `register` | Pasó |
| Arranque de la app de macOS empaquetada, anuncio multicast y respuesta HTTP ante un dispositivo simulado | Pasó en el Mac por Wi-Fi |
| Recepción de 1 KB, 10 MB y 100 MB; SHA-256 y tamaño | Pasó |
| Nombre chino, duplicados, archivo vacío y envío desde el cliente Swift | Pasó |
| Temporal preexistente preservado; recepción completada | Pasó |
| Archivo de 1 GiB y lote de 30 con SHA-256; rechazo de lote de 31 | Pasó |
| Rechazo, caducidad de 60 s y bloqueo de la segunda sesión | Pasó |
| Liberación de la sesión si el remitente se desconecta antes de recibir la aceptación | Pasó en Swift antes y después de confirmar. También pasó en la simulación de Huawei mientras esperaba aprobación |
| Limpieza de temporales por desconexión y cancelación | Pasó |
| Limpieza al reiniciar después de un cierre forzado | Pasó en macOS y en la simulación de Huawei |
| Confirmación intermedia o final perdida | Pasó en macOS y en ambos sentidos con Huawei simulado, sin duplicados |
| Archivos recibidos disponibles tras reiniciar Huawei | Pasó en la simulación con 33 archivos, incluida la recuperación de archivos de 0.2.0 |
| Portapapeles TCP con Unicode, tramas fragmentadas, truncamiento a 1 MB y cierre del enlace anterior al cambiar de IP | Pasó |
| Compartir con una transferencia en curso, error de envío o portapapeles desactivado | Pasó en la simulación de Huawei. El contenido sigue disponible para enviarlo |
| Recuperación del descubrimiento tras un fallo de red, cancelación de una escritura pendiente y fallo de disco en segundo plano | Pasó en la simulación de Huawei |
| Lote de 30 con un archivo de 1 GiB entre Swift y la lógica móvil, en ambas direcciones | Pasó en una simulación TCP con adaptadores de archivos y sockets y escritura más lenta en el receptor de Huawei |
| ArkTS, ArkUI y recursos con el SDK público de OpenHarmony 26 | Pasó en una copia de validación con un sustituto de Share Kit |
| Compilación con Share Kit de Huawei y firma de depuración del HAP | Pasó con DevEco Studio |
| Aspecto claro y oscuro, cambio de idioma y guardado automático | Verificados durante el desarrollo en el Mac y en el Huawei |

Arcus emplea UDP y HTTP en el puerto 53317 y TCP en el 53318 para el portapapeles. Cuando el cliente de Huawei recibe un archivo, confirma cada tramo de 4 MiB después de escribirlo. Así el remitente espera a que el móvil esté listo para el siguiente tramo.

Si se pierde la respuesta, las dos aplicaciones consultan al receptor antes de dar el archivo por fallido. La comprobación requiere actualizar ambos extremos a 0.3.0 o posterior y recuperar el contacto con el receptor dentro de los reintentos automáticos.

Al arrancar, Arcus limpia los archivos incompletos que reconoce en sus directorios de temporales. Los `.part` sueltos de versiones anteriores se conservan porque su nombre no acredita que los creara Arcus.

## Créditos

La transferencia por red local usa el formato del [protocolo abierto de LocalSend](https://github.com/localsend/protocol) (rutas v2, puerto y descubrimiento). Gracias a sus autores por publicarlo. El código de Arcus es propio; el chat, el portapapeles y el cliente web no forman parte de ese protocolo. Arcus es un proyecto independiente, sin relación con LocalSend, y no se conecta con sus aplicaciones.
