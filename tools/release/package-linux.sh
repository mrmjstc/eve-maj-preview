#!/bin/sh
# Builds the Linux app and packages it as dist/eve-maj-preview-vX.Y.Z-linux-x86_64.tar.gz, which holds
# installer/linux/install.sh. Run on Linux with the X11, FreeType and libcurl libraries the build links.
# Extra arguments go to zig build, e.g. --search-prefix ~/linkprefix.
set -eu

root=$(cd "$(dirname "$0")/../.." && pwd)
version=$(tr -d '[:space:]' < "$root/VERSION")
package_name=eve-maj-preview-v$version-linux-x86_64
staging_dir=$root/dist/$package_name
archive=$root/dist/$package_name.tar.gz

# Pinned so the binary runs on distributions older than the one building it.
GLIBC_VERSION=2.31

cd "$root"
# A target other than native stops zig searching the system's library folder, so hand it over as a prefix.
library_prefix=$(mktemp -d)
trap 'rm -rf "$library_prefix"' EXIT
for folder in /usr/lib/x86_64-linux-gnu /usr/lib64 /usr/lib; do
    if [ -e "$folder/libX11.so" ] || [ -e "$folder/libX11.so.6" ]; then
        ln -s "$folder" "$library_prefix/lib"
        break
    fi
done
echo "Building v$version (zig build linux --release=safe, glibc $GLIBC_VERSION)..."
zig build linux --release=safe -Dtarget=x86_64-linux-gnu.$GLIBC_VERSION --search-prefix "$library_prefix" "$@"

# Start clean so stale files never end up in the archive.
rm -rf "$staging_dir"
mkdir -p "$staging_dir/licenses" "$staging_dir/icons"
install -m 755 zig-out/bin/eve-maj-preview "$staging_dir/eve-maj-preview"
install -m 755 installer/linux/install.sh "$staging_dir/install.sh"
install -m 755 installer/linux/uninstall.sh "$staging_dir/uninstall.sh"
install -m 644 README.md "$staging_dir/README.md"
install -m 644 PRIVACY.md "$staging_dir/PRIVACY.md"
# The same licenses as tools/release/release.psm1's PackageItems ship on Windows.
for license in CascadiaCode-LICENSE.txt FreeType-LICENSE.txt Geist-LICENSE.txt knots-LICENSE.txt eve-maj-preview-LICENSE.txt; do
    install -m 644 "licenses/$license" "$staging_dir/licenses/$license"
done
cp -R sounds "$staging_dir/sounds"
install -m 644 src/assets/icon.svg "$staging_dir/icons/eve-maj-preview.svg"
install -m 644 src/assets/icon_128.png "$staging_dir/icons/eve-maj-preview.png"

rm -f "$archive"
tar -czf "$archive" -C "$root/dist" --owner=0 --group=0 "$package_name"
rm -rf "$staging_dir"
echo "Created $archive"
