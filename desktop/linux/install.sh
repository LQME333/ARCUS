#!/bin/sh
# Installs Arcus for all users: /opt/Arcus, a menu entry and the `arcus` command.
# Electron's sandbox helper must belong to root with the setuid bit, so this asks for sudo once.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
# The new copy is prepared next to the old one and takes its place at the end: if this stops half way (full disk),
# the installed version still works.
sudo rm -rf /opt/Arcus.new
sudo mkdir -p /opt/Arcus.new
sudo cp -a "$HERE/." /opt/Arcus.new/
sudo rm -f /opt/Arcus.new/install.sh
sudo chown -R root:root /opt/Arcus.new
sudo chmod -R u+rwX,go+rX,go-w /opt/Arcus.new
sudo chown root:root /opt/Arcus.new/chrome-sandbox
sudo chmod 4755 /opt/Arcus.new/chrome-sandbox
# A running Arcus (often only in the tray) would keep the old version: opening Arcus again just shows its window.
# TERM lets it save and quit; what is still there after 10 seconds is ended.
running() { ps -eo pid=,args= | awk -v all="$1" '$2 == "/opt/Arcus/Arcus" && (all || !/ --type=/) { print $1 }'; }
if [ -n "$(running)" ]; then
  echo "Closing Arcus..."
  sudo kill $(running) 2>/dev/null || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do [ -z "$(running 1)" ] && break; sleep 1; done
  [ -z "$(running 1)" ] || sudo kill -9 $(running 1) 2>/dev/null || true
fi
sudo rm -rf /opt/Arcus
sudo mv /opt/Arcus.new /opt/Arcus
sudo install -Dm644 "$HERE/arcus.png" /usr/share/icons/hicolor/512x512/apps/arcus.png
sudo install -Dm644 "$HERE/arcus.desktop" /usr/share/applications/arcus.desktop
sudo ln -sf /opt/Arcus/arcus.sh /usr/local/bin/arcus
command -v update-desktop-database >/dev/null && sudo update-desktop-database -q /usr/share/applications || true
command -v gtk-update-icon-cache >/dev/null && sudo gtk-update-icon-cache -q /usr/share/icons/hicolor || true
echo "Arcus installed. Open it from the app menu or run: arcus"
