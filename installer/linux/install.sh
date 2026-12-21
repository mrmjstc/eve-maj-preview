#!/bin/sh
# Installs EVE-Maj Preview for the current user from the extracted release archive, or upgrades an
# earlier install in place; --help lists its options. Needs no root. A fresh install shows the privacy
# policy and asks about updates first. The app keeps its profiles, logs and data in
# ~/.config/eve-maj-preview, which an upgrade leaves alone and uninstall.sh asks about.
set -eu

APP_ID=eve-maj-preview
APP_NAME="EVE-Maj Preview"
# Each row: a library the app needs, then its package on Arch, Debian and Ubuntu, Fedora, and openSUSE.
# vulkan-driver is any Vulkan driver, which the settings window draws with; Mesa's include a CPU one.
PACKAGES='libX11.so.6 libx11 libx11-6 libX11 libX11-6
libXcomposite.so.1 libxcomposite libxcomposite1 libXcomposite libXcomposite1
libXrender.so.1 libxrender libxrender1 libXrender libXrender1
libXdamage.so.1 libxdamage libxdamage1 libXdamage libXdamage1
libXfixes.so.3 libxfixes libxfixes3 libXfixes libXfixes3
libXrandr.so.2 libxrandr libxrandr2 libXrandr libXrandr2
libfreetype.so.6 freetype2 libfreetype6 freetype libfreetype6
libcurl.so.4 curl libcurl4 libcurl libcurl4
libdbus-1.so.3 dbus libdbus-1-3 dbus-libs libdbus-1-3
libvulkan.so.1 vulkan-icd-loader libvulkan1 vulkan-loader libvulkan1
vulkan-driver vulkan-swrast mesa-vulkan-drivers mesa-vulkan-drivers libvulkan_lvp'

source_dir=$(cd "$(dirname "$0")" && pwd)
data_home=${XDG_DATA_HOME:-$HOME/.local/share}
install_dir=$data_home/$APP_ID
bin_dir=$HOME/.local/bin
# The app ignores a relative XDG_CONFIG_HOME.
case ${XDG_CONFIG_HOME:-} in
    /*) settings_dir=$XDG_CONFIG_HOME/$APP_ID ;;
    *) settings_dir=$HOME/.config/$APP_ID ;;
esac
adds_menu_entry=true
adds_command=true
assumes_yes=false
shows_banner=true
checks_updates=ask
auto_updates=ask

usage() {
    cat <<EOF
Usage: install.sh [--dir FOLDER] [--no-menu] [--no-command] [--yes] [--check-updates] [--auto-update] [--no-banner]
  --dir FOLDER      install into FOLDER instead of $install_dir
  --no-menu         don't add $APP_NAME to the application menu
  --no-command      don't link the $APP_ID command into $bin_dir
  --yes             don't ask; update checks stay off unless the options below turn them on
  --check-updates   check for updates at startup (asked on a fresh install unless --yes)
  --auto-update     install updates automatically, which also checks for them
  --no-banner       don't show the logo, as the site installer has already
EOF
}

show_banner() {
    cat <<'EOF'
          =+++++++++++++++=
       ==+=+++++++++++++++=+==
      =+%@@@@@@@@@@@@@@@@@@@%+=
   --==================#@@@@@==
 -==#@@@@@@@@@@@@@@@@@#==%@@@==
 -=@@@@@@@@@@@@@@@@@@@@@=-@@@==
 -=@@#===#@@@@@@@#===*@@==@@@==
 -=@@*=====@@@@@=====*@@==@@@==
 -=@@*=======@=======*@@==@@@==
 -=@@*===@-=====-@===*@@==@@@==
 -=@@*===@@@===@@@===*@@==@@@==
 -=@@*===@@@@@@@@@===*@@==@@@+=
 -=@@*===@@@@@@@@@===*@@==@#+=+
 -=@@@===@@@@@@@@@===@@@=====
 -=%@@@@@@@@@@@@@@@@@@@%=-
  -=====================-
     ================-
EOF
    echo ""
    echo "$APP_NAME"
}

ask_yes_no() {
    if [ "$2" = y ]; then
        choices="[Y/n]"
    else
        choices="[y/N]"
    fi
    while :; do
        printf '%s %s ' "$1" "$choices" >/dev/tty
        IFS= read -r answer </dev/tty || answer=
        case ${answer:-$2} in
            [Yy] | [Yy][Ee][Ss]) return 0 ;;
            [Nn] | [Nn][Oo]) return 1 ;;
        esac
        echo "Please answer y or n." >/dev/tty
    done
}

# Shows what the app sends online before anything is installed, as the Windows installer does.
show_privacy_policy() {
    width=$(stty size </dev/tty 2>/dev/null | cut -d ' ' -f 2)
    case $width in
        '' | *[!0-9]* | 0) width=80 ;;
    esac
    echo ""
    fold -s -w "$width" "$source_dir/PRIVACY.md"
    echo ""
    echo "$APP_NAME is free software under the GPL 3.0, in licenses/eve-maj-preview-LICENSE.txt."
    if ! ask_yes_no "Continue installing?" y; then
        echo "Nothing was installed."
        exit 1
    fi
}

# Read by the app in place of its settings until it saves its own, as the Windows installer's are.
save_update_choices() {
    disables_checks=true
    if [ "$checks_updates" = true ]; then
        disables_checks=false
    fi
    (
        umask 077
        mkdir -p "$settings_dir/data"
        printf '{"disableUpdateChecks": %s, "autoUpdate": %s}\n' "$disables_checks" "$auto_updates" >"$settings_dir/data/installer_settings.json"
    )
}

# The libraries the program links that the system lacks, one per line.
missing_libraries() {
    if command -v ldd >/dev/null 2>&1; then
        ldd "$source_dir/$APP_ID" 2>/dev/null | awk '$2 == "=>" && $3 == "not" { print $1 }'
    fi
}

# The app loads Vulkan only once the settings window opens, so ldd can't vouch for it.
has_vulkan_loader() {
    for folder in /usr/lib/x86_64-linux-gnu /usr/lib64 /usr/lib /lib/x86_64-linux-gnu /lib64; do
        if [ -e "$folder/libvulkan.so.1" ]; then
            return 0
        fi
    done
    PATH=$PATH:/sbin:/usr/sbin ldconfig -p 2>/dev/null | grep -q 'libvulkan\.so\.1 '
}

# Searches the Vulkan loader's driver folders, with the system ones always included.
has_vulkan_driver() {
    if [ -n "${VK_DRIVER_FILES:-}${VK_ICD_FILENAMES:-}" ]; then
        return 0
    fi
    folders="${XDG_CONFIG_HOME:-$HOME/.config}:${XDG_CONFIG_DIRS:-/etc/xdg}:/etc:${XDG_DATA_HOME:-$HOME/.local/share}:${XDG_DATA_DIRS:-}:/usr/local/share:/usr/share"
    old_ifs=$IFS
    IFS=:
    for folder in $folders; do
        for driver in "$folder"/vulkan/icd.d/*.json; do
            if [ -e "$driver" ]; then
                IFS=$old_ifs
                return 0
            fi
        done
    done
    IFS=$old_ifs
    return 1
}

# Sets `column` (PACKAGES's for this distribution) and `install_command`, both empty for one not listed there.
find_package_manager() {
    column=
    install_command=
    os_release=/etc/os-release
    if [ ! -r "$os_release" ]; then
        os_release=/usr/lib/os-release
    fi
    ids=$(if [ -r "$os_release" ]; then . "$os_release"; fi; printf '%s %s' "${ID:-}" "${ID_LIKE:-}")
    for id in $ids; do
        case $id in
            arch) column=2; install_command="sudo pacman -S --needed" ;;
            debian | ubuntu) column=3; install_command="sudo apt install" ;;
            fedora | rhel) column=4; install_command="sudo dnf install" ;;
            suse | opensuse*) column=5; install_command="sudo zypper install" ;;
            *) continue ;;
        esac
        return
    done
}

report_missing_packages() {
    missing=$(missing_libraries)
    consequence="it won't start"
    if [ -z "$missing" ]; then
        consequence="its settings window won't open"
    fi
    if ! has_vulkan_loader; then
        missing="$missing libvulkan.so.1"
    fi
    if ! has_vulkan_driver; then
        missing="$missing vulkan-driver"
    fi
    if [ -z "$(printf '%s' "$missing" | tr -d '[:space:]')" ]; then
        return
    fi
    find_package_manager
    packages=
    unlisted=
    for library in $missing; do
        package=
        if [ -n "$column" ]; then
            package=$(printf '%s\n' "$PACKAGES" | awk -v library="$library" -v column="$column" '$1 == library { print $column }')
        fi
        if [ -n "$package" ]; then
            packages="$packages $package"
        elif [ "$library" = vulkan-driver ]; then
            unlisted="$unlisted
  a Vulkan driver, such as Mesa's"
        else
            unlisted="$unlisted
  $library"
        fi
    done
    echo ""
    echo "Warning: $APP_NAME needs packages that aren't installed, and $consequence without them."
    lead="Install"
    if [ -n "$packages" ]; then
        echo "Install them with:"
        echo "  $install_command$packages"
        lead="Also install"
    fi
    if [ -n "$unlisted" ]; then
        echo "$lead the packages that provide these:$unlisted"
    fi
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
        --yes | -y) assumes_yes=true; shift ;;
        --check-updates) checks_updates=true; shift ;;
        --auto-update) checks_updates=true; auto_updates=true; shift ;;
        --no-banner) shows_banner=false; shift ;;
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

# Fresh only without settings in either place the app keeps them, so an upgrade never overrides what was
# chosen in the app; and a data folder made here would stop the app moving in an earlier build's.
is_fresh_install=false
if [ ! -e "$settings_dir/profiles/global.settings.json" ] && [ ! -e "$install_dir/profiles" ]; then
    is_fresh_install=true
fi
is_interactive=false
if [ "$assumes_yes" = false ] && (: </dev/tty) 2>/dev/null; then
    is_interactive=true
fi

if [ "$shows_banner" = true ] && [ -t 1 ]; then
    show_banner
fi
if [ "$is_fresh_install" = true ]; then
    if [ "$is_interactive" = true ]; then
        show_privacy_policy
        echo "Updates (you can change these later in General settings):"
        if [ "$checks_updates" = ask ]; then
            if ask_yes_no "  Check for updates at startup?" n; then
                checks_updates=true
            else
                checks_updates=false
            fi
        fi
        if [ "$auto_updates" = ask ]; then
            auto_updates=false
            if [ "$checks_updates" = true ] && ask_yes_no "  Install updates automatically?" n; then
                auto_updates=true
            fi
        fi
        echo ""
    fi
    if [ "$checks_updates" = ask ]; then
        checks_updates=false
    fi
    if [ "$auto_updates" = ask ]; then
        auto_updates=false
    fi
elif [ "$checks_updates" != ask ]; then
    echo "$APP_NAME is already set up here, so its update settings stay as they are; change them in General settings."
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

if [ "$is_fresh_install" = true ]; then
    save_update_choices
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
echo "What it sends online is in $install_dir/PRIVACY.md"
echo "To uninstall, run $install_dir/uninstall.sh"
report_missing_packages
