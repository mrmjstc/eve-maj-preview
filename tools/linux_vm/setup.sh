#!/bin/sh
# Prepares the Kubuntu test VM: SSH from the host, an Xfce X11 session beside Plasma, Zig, Wine and the X11/Wayland headers.
# Run once with sudo from the account that will do the testing.
set -eu

ZIG_VERSION=0.17.1
ZIG_SHA256=3581863e3cbcfd0fce0efc682ce7e9e93da96668a977791d356a26d2a7e9b17a
HOST_KEY='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIeTJtSQFUoy244W5fLy8hibslNM2imXb4DXK0b6G3iQ linux-vm'
TESTER="${SUDO_USER:?run this with sudo from the testing account}"

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends \
    openssh-server git curl xz-utils ca-certificates \
    xserver-xorg xfce4 xfce4-terminal \
    wine \
    pkg-config libx11-dev libxcomposite-dev libxrender-dev libxdamage-dev libxfixes-dev libxrandr-dev \
    libxkbcommon-dev libwayland-dev wayland-protocols \
    x11-utils wmctrl xdotool

home_dir=$(getent passwd "$TESTER" | cut -d: -f6)
install -d -m 700 -o "$TESTER" -g "$TESTER" "$home_dir/.ssh"
grep -qxF "$HOST_KEY" "$home_dir/.ssh/authorized_keys" 2>/dev/null || echo "$HOST_KEY" >> "$home_dir/.ssh/authorized_keys"
chown "$TESTER:$TESTER" "$home_dir/.ssh/authorized_keys"
chmod 600 "$home_dir/.ssh/authorized_keys"
systemctl enable --now ssh

if [ ! -x "/opt/zig-$ZIG_VERSION/zig" ]; then
    tarball=$(mktemp)
    curl -fL -o "$tarball" "https://ziglang.org/download/$ZIG_VERSION/zig-x86_64-linux-$ZIG_VERSION.tar.xz"
    echo "$ZIG_SHA256  $tarball" | sha256sum -c -
    mkdir -p "/opt/zig-$ZIG_VERSION"
    tar -xJf "$tarball" -C "/opt/zig-$ZIG_VERSION" --strip-components=1
    rm "$tarball"
fi
ln -sf "/opt/zig-$ZIG_VERSION/zig" /usr/local/bin/zig

echo
echo "Done. zig $(zig version), wine $(wine --version 2>/dev/null || echo missing)"
echo "This VM's address: $(hostname -I)"
