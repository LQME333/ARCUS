#!/bin/sh
# Starts Arcus. On Wayland desktops the window does not appear on some setups (virtual machines, some drivers),
# while XWayland works wherever a desktop runs, so the X11 switch is added when an X display exists.
# Pass --ozone-platform=wayland to override.
case " $* " in *" --ozone-platform"*) ;; *) [ -n "$DISPLAY" ] && set -- --ozone-platform=x11 "$@" ;; esac
exec /opt/Arcus/Arcus "$@"
