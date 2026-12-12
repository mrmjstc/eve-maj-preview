#!/bin/sh
# Installs EVE-Maj Preview for the current user from the extracted release archive, or upgrades an
# earlier install in place. Needs no root. The app keeps its profiles, logs and data in
# ~/.config/eve-maj-preview, which an upgrade or uninstall leaves alone.
set -eu

APP_ID=eve-maj-preview
APP_NAME="EVE-Maj Preview"

source_dir=$(cd "$(dirname "$0")" && pwd)
data_home=${XDG_DATA_HOME:-$HOME/.local/share}
install_dir=$data_home/$APP_ID
bin_dir=$HOME/.local/bin

if [ ! -f "$source_dir/$APP_ID" ]; then
    echo "Run this from the extracted $APP_NAME archive: $source_dir/$APP_ID is missing." >&2
    exit 1
fi

# The running app would keep the old program open, and its next save could race the upgrade.
if command -v pgrep >/dev/null 2>&1 && pgrep -x "$APP_ID" >/dev/null 2>&1; then
    echo "$APP_NAME is running. Quit it from its tray menu, then run this again." >&2
    exit 1
fi

echo "Installing $APP_NAME into $install_dir"
mkdir -p "$install_dir"
install -m 755 "$source_dir/$APP_ID" "$install_dir/$APP_ID"
install -m 755 "$source_dir/uninstall.sh" "$install_dir/uninstall.sh"
install -m 644 "$source_dir/README.md" "$install_dir/README.md"
for folder in licenses sounds; do
    rm -rf "$install_dir/$folder"
    cp -R "$source_dir/$folder" "$install_dir/$folder"
done

mkdir -p "$data_home/icons/hicolor/scalable/apps" "$data_home/icons/hicolor/128x128/apps"
install -m 644 "$source_dir/icons/$APP_ID.svg" "$data_home/icons/hicolor/scalable/apps/$APP_ID.svg"
install -m 644 "$source_dir/icons/$APP_ID.png" "$data_home/icons/hicolor/128x128/apps/$APP_ID.png"

mkdir -p "$data_home/applications"
cat > "$data_home/applications/$APP_ID.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=$APP_NAME
Comment=Live thumbnails of your EVE Online clients
Exec="$install_dir/$APP_ID"
Path=$install_dir
Icon=$APP_ID
Terminal=false
Categories=Game;
EOF

mkdir -p "$bin_dir"
ln -sf "$install_dir/$APP_ID" "$bin_dir/$APP_ID"

# Menus pick the entry up without these too, only later; neither is on every desktop.
if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$data_home/applications" >/dev/null 2>&1 || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q -t "$data_home/icons/hicolor" >/dev/null 2>&1 || true
fi

echo "Done. Start $APP_NAME from your application menu, or run $APP_ID."
case ":$PATH:" in
    *":$bin_dir:"*) ;;
    *) echo "($bin_dir isn't on your PATH yet; it usually is after you log in again.)" ;;
esac
echo "To uninstall, run $install_dir/uninstall.sh"
