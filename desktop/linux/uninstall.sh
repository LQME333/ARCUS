#!/bin/sh
# Removes Arcus. Your settings, chats and received files stay in ~/.config/Arcus and your Downloads folder.
set -e
sudo rm -rf /opt/Arcus
sudo rm -f /usr/local/bin/arcus /usr/share/applications/arcus.desktop /usr/share/icons/hicolor/512x512/apps/arcus.png
rm -f "${XDG_CONFIG_HOME:-$HOME/.config}/autostart/arcus.desktop"
# Run as `sudo ./uninstall.sh`, HOME is root's: the "open at login" entry is in the user's own folder.
if [ -n "$SUDO_USER" ]; then
  USER_HOME=$(getent passwd "$SUDO_USER" | cut -d: -f6)
  [ -z "$USER_HOME" ] || rm -f "$USER_HOME/.config/autostart/arcus.desktop"
fi
echo "Arcus removed."
