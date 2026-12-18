#!/bin/sh
# Installs EVE-Maj Preview for the current user from the extracted release archive, or upgrades an
# earlier install in place; --help lists its options. Needs no root. The app keeps its profiles, logs
# and data in ~/.config/eve-maj-preview, which an upgrade leaves alone and uninstall.sh asks about.
set -eu

APP_ID=eve-maj-preview
APP_NAME="EVE-Maj Preview"

source_dir=$(cd "$(dirname "$0")" && pwd)
data_home=${XDG_DATA_HOME:-$HOME/.local/share}
install_dir=$data_home/$APP_ID
bin_dir=$HOME/.local/bin
adds_menu_entry=true
adds_command=true

usage() {
    cat <<EOF
Usage: install.sh [--dir FOLDER] [--no-menu] [--no-command]
  --dir FOLDER   install into FOLDER instead of $install_dir
  --no-menu      don't add $APP_NAME to the application menu
  --no-command   don't link the $APP_ID command into $bin_dir
EOF
}

while [ $# -gt 0 ]; do
    case $1 in
        --dir)
            if [ $# -lt 2 ] || [ -z "$2" ]; then
                echo "--dir needs a folder." >&2
                exit 1
            fi
            install_dir=$2
            shift 2
            ;;
        --dir=?*) install_dir=${1#--dir=}; shift ;;
        --no-menu) adds_menu_entry=false; shift ;;
        --no-command) adds_command=false; shift ;;
        -h | --help) usage; exit 0 ;;
        *) echo "Unknown option '$1'." >&2; usage >&2; exit 1 ;;
    esac
done

case $install_dir in
    /*) ;;
    *) install_dir=$PWD/$install_dir ;;
esac

if [ ! -f "$source_dir/$APP_ID" ]; then
    echo "Run this from the extracted $APP_NAME archive: $source_dir/$APP_ID is missing." >&2
    exit 1
fi

if [ "$(cd "$install_dir" 2>/dev/null && pwd)" = "$source_dir" ]; then
    echo "Install into another folder than the extracted archive's." >&2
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
install -m 644 "$source_dir/PRIVACY.md" "$install_dir/PRIVACY.md"
for folder in licenses sounds; do
    rm -rf "${install_dir:?}/${folder:?}"
    cp -R "$source_dir/$folder" "$install_dir/$folder"
done

mkdir -p "$data_home/icons/hicolor/scalable/apps" "$data_home/icons/hicolor/128x128/apps"
install -m 644 "$source_dir/icons/$APP_ID.svg" "$data_home/icons/hicolor/scalable/apps/$APP_ID.svg"
install -m 644 "$source_dir/icons/$APP_ID.png" "$data_home/icons/hicolor/128x128/apps/$APP_ID.png"

menu_entry=$data_home/applications/$APP_ID.desktop
if [ "$adds_menu_entry" = true ]; then
    mkdir -p "$data_home/applications"
    cat > "$menu_entry" <<EOF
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
else
    rm -f "${menu_entry:?}"
fi

if [ "$adds_command" = true ]; then
    mkdir -p "$bin_dir"
    ln -sf "$install_dir/$APP_ID" "$bin_dir/$APP_ID"
elif [ "$(readlink "$bin_dir/$APP_ID" 2>/dev/null)" = "$install_dir/$APP_ID" ]; then
    rm -f "${bin_dir:?}/${APP_ID:?}"
fi

# Menus pick the entry up without these too, only later; neither is on every desktop.
if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$data_home/applications" >/dev/null 2>&1 || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q -t "$data_home/icons/hicolor" >/dev/null 2>&1 || true
fi

if [ "$adds_menu_entry" = true ]; then
    echo "Done. Start $APP_NAME from your application menu."
else
    echo "Done. Start $APP_NAME by running $install_dir/$APP_ID"
fi
if [ "$adds_command" = true ]; then
    case ":$PATH:" in
        *":$bin_dir:"*) echo "You can also run $APP_ID from a terminal." ;;
        *) echo "You can also run $APP_ID from a terminal once $bin_dir is on your PATH, which it usually is after you log in again." ;;
    esac
fi
echo "To uninstall, run $install_dir/uninstall.sh"
