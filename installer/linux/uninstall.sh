#!/bin/sh
# Removes what install.sh put in place. Profiles, logs and app data in ~/.config/eve-maj-preview are kept,
# so a reinstall picks them up.
set -eu

APP_ID=eve-maj-preview
APP_NAME="EVE-Maj Preview"

install_dir=$(cd "$(dirname "$0")" && pwd)
data_home=${XDG_DATA_HOME:-$HOME/.local/share}
settings_dir=${XDG_CONFIG_HOME:-$HOME/.config}/$APP_ID
bin_dir=$HOME/.local/bin

if command -v pgrep >/dev/null 2>&1 && pgrep -x "$APP_ID" >/dev/null 2>&1; then
    echo "$APP_NAME is running. Quit it from its tray menu, then run this again." >&2
    exit 1
fi

rm -f "$data_home/applications/$APP_ID.desktop" "$data_home/applications/$APP_ID-url-handler.desktop"
rm -f "${XDG_CONFIG_HOME:-$HOME/.config}/autostart/$APP_ID.desktop"
rm -f "$data_home/icons/hicolor/scalable/apps/$APP_ID.svg" "$data_home/icons/hicolor/128x128/apps/$APP_ID.png"
if [ "$(readlink "$bin_dir/$APP_ID" 2>/dev/null)" = "$install_dir/$APP_ID" ]; then
    rm -f "$bin_dir/$APP_ID"
fi
rm -rf "$install_dir/licenses" "$install_dir/sounds"
rm -f "$install_dir/$APP_ID" "$install_dir/README.md" "$install_dir/uninstall.sh"

if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$data_home/applications" >/dev/null 2>&1 || true
fi

# Earlier versions kept profiles, logs and data here, until the app moved them.
if ! rmdir "$install_dir" 2>/dev/null; then
    echo "Files are left in $install_dir; delete that folder to remove them too."
fi
if [ -d "$settings_dir" ]; then
    echo "$APP_NAME is uninstalled. Your profiles, logs and data are still in $settings_dir; delete that folder to remove them too."
else
    echo "$APP_NAME is uninstalled."
fi
