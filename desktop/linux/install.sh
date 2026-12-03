#!/bin/sh
# Installs Arcus for all users: /opt/Arcus, a menu entry and the `arcus` command.
# Electron's sandbox helper must belong to root with the setuid bit, so this asks for sudo once.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
sudo rm -rf /opt/Arcus
sudo mkdir -p /opt/Arcus
sudo cp -a "$HERE/." /opt/Arcus/
sudo rm -f /opt/Arcus/install.sh
sudo chown -R root:root /opt/Arcus
sudo chmod -R u+rwX,go+rX,go-w /opt/Arcus
sudo chown root:root /opt/Arcus/chrome-sandbox
sudo chmod 4755 /opt/Arcus/chrome-sandbox
sudo install -Dm644 "$HERE/arcus.png" /usr/share/icons/hicolor/512x512/apps/arcus.png
sudo install -Dm644 "$HERE/arcus.desktop" /usr/share/applications/arcus.desktop
sudo ln -sf /opt/Arcus/arcus.sh /usr/local/bin/arcus
command -v update-desktop-database >/dev/null && sudo update-desktop-database -q /usr/share/applications || true
command -v gtk-update-icon-cache >/dev/null && sudo gtk-update-icon-cache -q /usr/share/icons/hicolor || true
echo "Arcus installed. Open it from the app menu or run: arcus"
