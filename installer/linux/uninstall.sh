#!/bin/sh
# Removes what install.sh put in place; --help lists its options. Asks whether to delete the profiles, logs
# and app data in ~/.config/eve-maj-preview too, and keeps them when it can't ask.
set -eu

APP_ID=eve-maj-preview
APP_NAME="EVE-Maj Preview"

install_dir=$(cd "$(dirname "$0")" && pwd)
data_home=${XDG_DATA_HOME:-$HOME/.local/share}
settings_dir=${XDG_CONFIG_HOME:-$HOME/.config}/$APP_ID
bin_dir=$HOME/.local/bin
deletes_settings=ask

usage() {
    cat <<EOF
Usage: uninstall.sh [--delete-settings | --keep-settings]
  --delete-settings   also delete your profiles, logs and data in $settings_dir
  --keep-settings     keep them, without asking
EOF
}

while [ $# -gt 0 ]; do
    case $1 in
        --delete-settings) deletes_settings=true; shift ;;
        --keep-settings) deletes_settings=false; shift ;;
        -h | --help) usage; exit 0 ;;
        *) echo "Unknown option '$1'." >&2; usage >&2; exit 1 ;;
    esac
done

if command -v pgrep >/dev/null 2>&1 && pgrep -x "$APP_ID" >/dev/null 2>&1; then
    echo "$APP_NAME is running. Quit it from its tray menu, then run this again." >&2
    exit 1
fi

if [ "$deletes_settings" = ask ]; then
    deletes_settings=false
    if [ -d "$settings_dir" ] && [ -t 0 ]; then
        printf 'Also delete your profiles, logs and data in %s? [y/N] ' "$settings_dir"
        read -r answer || answer=
        case $answer in
            [yY] | [yY][eE][sS]) deletes_settings=true ;;
        esac
    fi
fi

rm -f "$data_home/applications/$APP_ID.desktop" "$data_home/applications/$APP_ID-url-handler.desktop"
rm -f "${XDG_CONFIG_HOME:-$HOME/.config}/autostart/$APP_ID.desktop"
rm -f "$data_home/icons/hicolor/scalable/apps/$APP_ID.svg" "$data_home/icons/hicolor/128x128/apps/$APP_ID.png"
if [ "$(readlink "$bin_dir/$APP_ID" 2>/dev/null)" = "$install_dir/$APP_ID" ]; then
    rm -f "$bin_dir/$APP_ID"
fi
# update and the .old program are what the app's updater leaves until the app next starts.
rm -rf "$install_dir/licenses" "$install_dir/sounds" "$install_dir/update"
rm -f "$install_dir/$APP_ID" "$install_dir/$APP_ID.old" "$install_dir/README.md" "$install_dir/PRIVACY.md" "$install_dir/uninstall.sh"
if [ "$deletes_settings" = true ]; then
    rm -rf "${settings_dir:?}"
fi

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
