#!/bin/sh
# Downloads the latest EVE-Maj Preview for Linux, checks it, and installs it for the current user:
#   curl -fsSL https://mrmjstc.github.io/eve-maj-preview/install.sh | sh
# It asks where to install and what to add; pass options after "sh -s --" to skip the questions,
# e.g. curl -fsSL https://mrmjstc.github.io/eve-maj-preview/install.sh | sh -s -- --yes --dir ~/apps/eve-maj
set -eu

APP_ID=eve-maj-preview
APP_NAME="EVE-Maj Preview"
API_URL=https://api.github.com/repos/mrmjstc/eve-maj-preview/releases/latest
# Only this repo's release files are downloaded and run.
DOWNLOAD_PREFIX=https://github.com/mrmjstc/eve-maj-preview/releases/download/

data_home=${XDG_DATA_HOME:-$HOME/.local/share}
bin_dir=$HOME/.local/bin

say() {
    printf '%s\n' "$*"
}

fail() {
    printf '%s\n' "$*" >&2
    exit 1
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
    say ""
    say "$APP_NAME"
    say ""
}

usage() {
    cat <<EOF
Installs $APP_NAME for the current user, asking where and what to add.
Options, given after "sh -s --" when piping this to sh:
  --yes             don't ask; use the defaults and any options given here
  --dir FOLDER      install into FOLDER (default: an existing install, else $data_home/$APP_ID)
  --no-menu         don't add $APP_NAME to the application menu
  --no-command      don't link the $APP_ID command into $bin_dir
  --launch          open $APP_NAME once it's installed (asked about unless --yes)
  --check-updates   check for updates at startup (asked on a fresh install unless --yes)
  --auto-update     install updates automatically, which also checks for them
EOF
}

# Reads from the terminal, since the script itself is on stdin when it's piped to sh.
ask() {
    printf '%s ' "$1" >/dev/tty
    IFS= read -r answer </dev/tty || answer=
    if [ -z "$answer" ]; then
        answer=$2
    fi
}

ask_yes_no() {
    if [ "$2" = y ]; then
        choices="[Y/n]"
    else
        choices="[y/N]"
    fi
    while :; do
        ask "$1 $choices" "$2"
        case $answer in
            [Yy] | [Yy][Ee][Ss]) return 0 ;;
            [Nn] | [Nn][Oo]) return 1 ;;
        esac
        say "Please answer y or n." >/dev/tty
    done
}

# The folder of an earlier install, found through its command link or menu entry, or nothing.
existing_install() {
    link=$(readlink "$bin_dir/$APP_ID" 2>/dev/null || true)
    if [ -n "$link" ] && [ -x "$link" ]; then
        dirname "$link"
        return
    fi
    entry=$data_home/applications/$APP_ID.desktop
    if [ -f "$entry" ]; then
        folder=$(sed -n 's/^Path=//p' "$entry" | head -n 1)
        if [ -n "$folder" ] && [ -x "$folder/$APP_ID" ]; then
            printf '%s\n' "$folder"
            return
        fi
    fi
    if [ -x "$data_home/$APP_ID/$APP_ID" ]; then
        printf '%s\n' "$data_home/$APP_ID"
    fi
}

absolute_folder() {
    case $1 in
        "~") printf '%s\n' "$HOME" ;;
        "~/"*) printf '%s\n' "$HOME/${1#"~/"}" ;;
        /*) printf '%s\n' "$1" ;;
        *) printf '%s\n' "$PWD/$1" ;;
    esac
}

# Sets `problem` when the folder can't take the install.
check_folder() {
    problem=
    nearest=$1
    while [ ! -e "$nearest" ]; do
        nearest=$(dirname "$nearest")
    done
    if [ ! -d "$nearest" ]; then
        problem="$nearest is a file, not a folder."
    elif [ ! -w "$nearest" ]; then
        problem="You can't write to $nearest. Pick a folder you own, since $APP_NAME updates itself there."
    fi
    [ -z "$problem" ]
}

# True when the folder holds other files and no earlier install, so installing would mix them.
holds_other_files() {
    [ -d "$1" ] && [ ! -e "$1/$APP_ID" ] && [ -n "$(ls -A "$1")" ]
}

report_missing_helpers() {
    missing=
    if ! command -v paplay >/dev/null 2>&1; then
        missing="$missing
  paplay (pulseaudio-utils): alert sounds"
    fi
    if ! command -v spd-say >/dev/null 2>&1; then
        missing="$missing
  spd-say (speech-dispatcher): spoken alerts"
    fi
    if ! command -v kdialog >/dev/null 2>&1 && ! command -v zenity >/dev/null 2>&1; then
        missing="$missing
  kdialog or zenity: the Browse buttons in the settings window"
    fi
    if [ -n "$missing" ]; then
        say ""
        say "Optional: install these from your package manager for the features after them:$missing"
    fi
}

launch() {
    say "Opening $APP_NAME."
    cd "$install_dir"
    if command -v setsid >/dev/null 2>&1; then
        setsid "$install_dir/$APP_ID" </dev/null >/dev/null 2>&1 &
    else
        nohup "$install_dir/$APP_ID" </dev/null >/dev/null 2>&1 &
    fi
}

main() {
    assumes_yes=false
    install_dir=
    adds_menu_entry=true
    adds_command=true
    launches=ask
    checks_updates=false
    auto_updates=false
    while [ $# -gt 0 ]; do
        case $1 in
            --yes | -y) assumes_yes=true; shift ;;
            --dir)
                if [ $# -lt 2 ] || [ -z "$2" ]; then
                    fail "--dir needs a folder."
                fi
                install_dir=$(absolute_folder "$2")
                shift 2
                ;;
            --dir=?*) install_dir=$(absolute_folder "${1#--dir=}"); shift ;;
            --no-menu) adds_menu_entry=false; shift ;;
            --no-command) adds_command=false; shift ;;
            --launch) launches=yes; shift ;;
            --check-updates) checks_updates=true; shift ;;
            --auto-update) auto_updates=true; shift ;;
            -h | --help) usage; exit 0 ;;
            *) usage >&2; fail "Unknown option '$1'." ;;
        esac
    done
    if [ -t 1 ]; then
        show_banner
    fi

    if [ "$(id -u)" -eq 0 ]; then
        fail "Run this as yourself, without sudo: $APP_NAME installs for one user and needs no root."
    fi
    if [ "$(uname -s)" != Linux ]; then
        fail "This installs the Linux version. On Windows, download the installer from https://mrmjstc.github.io/eve-maj-preview/"
    fi
    case $(uname -m) in
        x86_64 | amd64) ;;
        *) fail "$APP_NAME is only built for 64-bit x86 PCs, and this one is $(uname -m)." ;;
    esac
    for tool in curl tar sha256sum; do
        if ! command -v "$tool" >/dev/null 2>&1; then
            fail "This needs $tool, which isn't installed."
        fi
    done
    if command -v pgrep >/dev/null 2>&1 && pgrep -x "$APP_ID" >/dev/null 2>&1; then
        fail "$APP_NAME is running. Quit it from its tray menu, then run this again."
    fi

    is_interactive=false
    if [ "$assumes_yes" = false ] && (: </dev/tty) 2>/dev/null; then
        is_interactive=true
    fi

    say "Finding the latest release..."
    release=$(curl -fsSL -H "Accept: application/vnd.github+json" "$API_URL") ||
        fail "Couldn't reach GitHub. Check your connection, then try again."
    tag=$(printf '%s' "$release" | grep -o '"tag_name": *"[^"]*"' | head -n 1 | sed 's/.*"\([^"]*\)"$/\1/')
    urls=$(printf '%s' "$release" | grep -o '"browser_download_url": *"[^"]*"' | sed 's/.*"\([^"]*\)"$/\1/')
    archive_url=$(printf '%s\n' "$urls" | grep -e '-linux-x86_64\.tar\.gz$' | head -n 1 || true)
    sums_url=$(printf '%s\n' "$urls" | grep -e '/SHA256SUMS\.txt$' | head -n 1 || true)
    if [ -z "$archive_url" ]; then
        fail "The latest release, $tag, has no Linux version yet. Check https://github.com/mrmjstc/eve-maj-preview/releases for one."
    fi
    if [ -z "$sums_url" ]; then
        fail "The latest release, $tag, has no checksums to check the download against, so nothing was installed."
    fi
    for url in "$archive_url" "$sums_url"; do
        case $url in
            "$DOWNLOAD_PREFIX"*) ;;
            *) fail "GitHub gave an unexpected download address, so nothing was installed: $url" ;;
        esac
    done

    existing=$(existing_install)
    if [ -z "$install_dir" ]; then
        install_dir=${existing:-$data_home/$APP_ID}
        if [ "$is_interactive" = true ]; then
            say ""
            say "This installs $APP_NAME $tag for you alone; nothing needs root."
            if [ -n "$existing" ]; then
                say "It's already installed in $existing; installing there upgrades it and keeps your settings."
            fi
            while :; do
                ask "Install folder [$install_dir]:" "$install_dir"
                chosen=$(absolute_folder "$answer")
                if ! check_folder "$chosen"; then
                    say "$problem" >/dev/tty
                    continue
                fi
                if holds_other_files "$chosen" && ! ask_yes_no "$chosen already holds other files. Install into it anyway?" n; then
                    continue
                fi
                install_dir=$chosen
                break
            done
        fi
    fi
    if ! check_folder "$install_dir"; then
        fail "$problem"
    fi

    if [ "$is_interactive" = true ]; then
        if [ "$adds_menu_entry" = true ] && ! ask_yes_no "Add it to your application menu?" y; then
            adds_menu_entry=false
        fi
        if [ "$adds_command" = true ] && ! ask_yes_no "Add the $APP_ID command to $bin_dir?" y; then
            adds_command=false
        fi
        if [ "$launches" = ask ] && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
            if ask_yes_no "Open it when it's installed?" y; then
                launches=yes
            fi
        fi
        say ""
    fi

    work_dir=$(mktemp -d)
    trap 'rm -rf "${work_dir:?}"' EXIT
    archive_name=${archive_url##*/}
    say "Downloading $archive_name..."
    curl -fL --progress-bar -o "$work_dir/$archive_name" "$archive_url" ||
        fail "The download failed, so nothing was installed. Try again."
    curl -fsSL -o "$work_dir/SHA256SUMS.txt" "$sums_url" ||
        fail "Downloading the checksums failed, so nothing was installed. Try again."
    expected=$(tr -d '\r' <"$work_dir/SHA256SUMS.txt" | awk -v name="$archive_name" '$2 == name || $2 == "*" name { print $1; exit }')
    actual=$(sha256sum "$work_dir/$archive_name" | cut -d ' ' -f 1)
    if [ -z "$expected" ] || [ "$expected" != "$actual" ]; then
        fail "The download doesn't match its checksum, so nothing was installed. Try again."
    fi

    tar -xzf "$work_dir/$archive_name" -C "$work_dir"
    installer=$(find "$work_dir" -mindepth 2 -maxdepth 2 -name install.sh | head -n 1)
    if [ -z "$installer" ]; then
        fail "The download has no install.sh, so nothing was installed."
    fi
    set -- --dir "$install_dir" --no-banner
    if [ "$adds_menu_entry" = false ]; then
        set -- "$@" --no-menu
    fi
    if [ "$adds_command" = false ]; then
        set -- "$@" --no-command
    fi
    if [ "$assumes_yes" = true ]; then
        set -- "$@" --yes
    fi
    if [ "$checks_updates" = true ]; then
        set -- "$@" --check-updates
    fi
    if [ "$auto_updates" = true ]; then
        set -- "$@" --auto-update
    fi
    sh "$installer" "$@"

    if [ -n "$existing" ] && [ "$existing" != "$install_dir" ]; then
        # Not its uninstall.sh, which would also remove the icons and entries this copy now shares.
        say "The earlier copy in $existing is still there; delete that folder to remove it."
    fi
    report_missing_helpers
    if [ "$launches" = yes ]; then
        launch
    fi
}

main "$@"
