#!/bin/sh
# Removes Arcus. Your settings, chats and received files stay in ~/.config/Arcus and your Downloads folder.
set -e
sudo rm -rf /opt/Arcus
sudo rm -f /usr/local/bin/arcus /usr/share/applications/arcus.desktop /usr/share/icons/hicolor/512x512/apps/arcus.png
rm -f "${XDG_CONFIG_HOME:-$HOME/.config}/autostart/arcus.desktop"
echo "Arcus removed."
