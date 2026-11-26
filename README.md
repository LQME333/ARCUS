# Arcus 0.5.0

Arcus conecta un Mac y un móvil Huawei en la misma red Wi-Fi mediante descubrimiento automático. Envía hasta 30 archivos por lote y sincroniza texto del portapapeles. Por defecto, el receptor confirma el lote una vez y los archivos se envían secuencialmente. Puedes activar el guardado automático en Ajustes. Si el lote se cancela, se elimina el archivo incompleto y se conservan los archivos ya recibidos. El portapapeles se activa por separado en cada dispositivo.

## Descargas

La [última versión en GitHub](https://github.com/LQME333/ARCUS/releases/latest) incluye el DMG y el ZIP para Mac con Apple Silicon, y un HAP de depuración para el Huawei registrado.

## macOS

Abre `Arcus.app` desde el Finder. Busca el icono de dos flechas en la barra de menús. Si macOS pide permiso para la red local o para enviar notificaciones, puedes concederlo desde el aviso del sistema. Los archivos aceptados se guardan en Descargas, salvo que elijas otra carpeta en Ajustes. El tema y el idioma se pueden cambiar desde Arcus. El cambio de idioma se aplica en el momento.

El proyecto de Xcode está en `macOS/Arcus.xcodeproj` y apunta a macOS 26 o posterior. El esquema compartido se llama `Arcus`. También se puede construir desde la raíz del proyecto con las herramientas de línea de comandos de Apple y Python 3.

```sh
python3 scripts/build-macos.py /tmp/Arcus.app
open /tmp/Arcus.app
```

El script requiere que el destino esté libre. La aplicación local usa firma ad hoc y los permisos del sandbox de macOS. Para un uso continuo, coloca la app en una ubicación estable antes de configurar el inicio de sesión automático.

## HarmonyOS

Abre la carpeta `harmonyOS` como proyecto en DevEco Studio 26 para Apple Silicon. El perfil usa HarmonyOS con SDK objetivo 26.0.0 y un mínimo declarado de HarmonyOS 6.0, API 20. El código usa Share Kit de Huawei y comprueba la disponibilidad de material inmersivo antes de aplicarlo.

Para probar en el teléfono, activa la depuración USB, conéctalo al Mac y selecciona el dispositivo en DevEco Studio. Configura **File → Project Structure → Signing Configs → Automatically generate signature**, inicia sesión con tu HUAWEI ID cuando Huawei lo pida y ejecuta el módulo `entry`. La firma registra el dispositivo para la instalación de depuración. [Guía oficial de instalación](https://developer.huawei.com/consumer/en/doc/harmonyos-guides/ide-software-install/).

En el móvil, mantén Arcus abierto para descubrir equipos, aceptar archivos y recibir texto. El botón de seguridad de HarmonyOS autoriza la lectura del portapapeles al tocarlo. La opción de compartir del sistema permite elegir un destinatario dentro de Arcus. Los archivos recibidos aparecen en **Archivos recibidos** aunque cierres Arcus o recibas más de 30. Toca el icono de descarga para mover un archivo a Archivos, o usa la acción de Galería para imágenes y vídeos compatibles. Tras guardarlo, desaparece de la lista. También puedes deslizar un archivo pendiente hacia la derecha más de la mitad de la fila y soltar para descartarlo. Con guardado automático, los nuevos archivos se guardan directamente en Descargas, dentro de la carpeta `app.arcus.transfer`.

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
