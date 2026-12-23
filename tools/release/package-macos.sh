#!/bin/sh
# Builds the macOS app as "EVE-Maj Preview.app" and packages it as dist/eve-maj-preview-vX.Y.Z-macos-<arch>.dmg,
# and as .tar.gz for the app's updater. Run on macOS with Xcode or its command line tools. --arch=arm64 builds for
# Apple silicon and --arch=x86_64 for Intel, on either; the default is this Mac's. docs/BUILDING.md lists the
# environment variables that sign and notarize it; without them it's signed ad-hoc. --require-signature fails
# rather than packaging anything but a notarized Developer ID build. Other arguments go to zig build.
set -eu

require_signature=false
arch=$(uname -m)
argument_count=$#
while [ "$argument_count" -gt 0 ]; do
    argument=$1
    shift
    case $argument in
        --require-signature) require_signature=true ;;
        --arch=*) arch=${argument#--arch=} ;;
        *) set -- "$@" "$argument" ;;
    esac
    argument_count=$((argument_count - 1))
done

fail() {
    echo "ERROR: $*" >&2
    exit 1
}

[ "$(uname -s)" = Darwin ] || fail "package-macos.sh runs on macOS only"
case $arch in
    arm64) zig_arch=aarch64 ;;
    x86_64) zig_arch=x86_64 ;;
    *) fail "--arch must be arm64 or x86_64, not '$arch'" ;;
esac

# Kept out of the environment the build runs in.
identity=${MACOS_SIGN_IDENTITY:-}
[ "$identity" != - ] || identity=
asc_key_id=${ASC_KEY_ID:-}
asc_issuer_id=${ASC_ISSUER_ID:-}
asc_key_path=${ASC_KEY_PATH:-}
asc_key_base64=${ASC_KEY_P8_BASE64:-}
unset MACOS_SIGN_IDENTITY ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_PATH ASC_KEY_P8_BASE64

has_notary_key=false
if [ -n "$asc_key_id$asc_issuer_id$asc_key_path$asc_key_base64" ]; then
    [ -n "$asc_key_id" ] && [ -n "$asc_issuer_id" ] && [ -n "$asc_key_path$asc_key_base64" ] ||
        fail "notarizing needs ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8_BASE64 or ASC_KEY_PATH"
    has_notary_key=true
fi
if [ "$require_signature" = true ]; then
    [ -n "$identity" ] || fail "--require-signature: MACOS_SIGN_IDENTITY isn't set"
    [ "$has_notary_key" = true ] || fail "--require-signature: the App Store Connect key isn't set"
fi
case $identity in
    "Developer ID Application"*)
        [ "$has_notary_key" = true ] || fail "a Developer ID build must be notarized: set ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8_BASE64 or ASC_KEY_PATH"
        ;;
esac

root=$(cd "$(dirname "$0")/../.." && pwd)
version=$(tr -d '[:space:]' < "$root/VERSION")
app_name="EVE-Maj Preview"
package_name=eve-maj-preview-v$version-macos-$arch
dist_dir=$root/dist
# Must match LSMinimumSystemVersion in installer/macos/Info.plist.
MACOS_VERSION=14.0

cd "$root"
work_dir=$(mktemp -d)
trap 'rm -rf "${work_dir:?}"' EXIT
trap 'exit 1' HUP INT TERM
# Start clean so a failed run never leaves an earlier one's files looking like its own.
rm -f "${dist_dir:?}/${package_name:?}.dmg" "${dist_dir:?}/${package_name:?}.tar.gz"

# "native" with a version builds against the system's SDK while keeping that minimum; a "macos" target
# takes Zig's own C headers, which the SDK's frameworks don't compile against.
echo "Building v$version (zig build macos --release=safe, macOS $MACOS_VERSION, $arch)..."
zig build macos --release=safe "-Dtarget=$zig_arch-native.$MACOS_VERSION" --prefix "$work_dir/build" "$@"

app=$work_dir/app/$app_name.app
contents=$app/Contents
resources=$contents/Resources
mkdir -p "$contents/MacOS" "$resources/licenses"
install -m 755 "$work_dir/build/bin/eve-maj-preview" "$contents/MacOS/eve-maj-preview"

sed "s/@BUNDLE_VERSION@/${version%%-*}/g" installer/macos/Info.plist > "$contents/Info.plist"
plutil -lint -s "$contents/Info.plist"

iconset=$work_dir/AppIcon.iconset
mkdir "$iconset"
for size in 16 32 128 256 512; do
    sips -s format png -z "$size" "$size" src/assets/icon.svg --out "$iconset/icon_${size}x$size.png" > /dev/null
    sips -s format png -z $((size * 2)) $((size * 2)) src/assets/icon.svg --out "$iconset/icon_${size}x$size@2x.png" > /dev/null
done
iconutil -c icns -o "$resources/AppIcon.icns" "$iconset"

install -m 644 README.md "$resources/README.md"
install -m 644 PRIVACY.md "$resources/PRIVACY.md"
# The licenses tools/release/release.psm1's PackageItems ships on Windows, and those of what only macOS links.
for license in CascadiaCode-LICENSE.txt FreeType-LICENSE.txt Geist-LICENSE.txt knots-LICENSE.txt wgpu-native-LICENSE.txt zig-objc-LICENSE.txt eve-maj-preview-LICENSE.txt; do
    install -m 644 "licenses/$license" "$resources/licenses/$license"
done
cp -R sounds "$resources/sounds"
# The sound picker opens the folder beside the executable, where only signed code may sit, so link to it.
ln -s ../Resources/sounds "$contents/MacOS/sounds"
# codesign refuses extended attributes such as quarantine flags.
xattr -cr "$app"

# Hardened runtime needs no entitlements here: the app loads only the system's libraries and generates no code.
sign_app() {
    if [ -n "$identity" ]; then
        codesign --force --options runtime --timestamp --sign "$identity" "$app"
    else
        codesign --force --options runtime --timestamp=none --sign - "$app"
    fi
}

# notarytool exits 0 for a rejected submission too, so read its status.
notarize() {
    result=$work_dir/notary.json
    xcrun notarytool submit "$1" --key "$asc_key_path" --key-id "$asc_key_id" --issuer "$asc_issuer_id" \
        --wait --timeout 30m --output-format json > "$result" || true
    cat "$result"
    echo
    status=$(plutil -extract status raw -o - "$result" 2> /dev/null) || status=
    if [ "$status" != Accepted ]; then
        if submission=$(plutil -extract id raw -o - "$result" 2> /dev/null); then
            xcrun notarytool log "$submission" --key "$asc_key_path" --key-id "$asc_key_id" --issuer "$asc_issuer_id" >&2 || true
        fi
        fail "notarizing $(basename "$1") didn't end in Accepted"
    fi
}

sign_app
codesign --verify --deep --strict --verbose=2 "$app"

# Read back from the signature, as the identity may be given as a certificate hash.
is_developer_id=false
if codesign -dvv "$app" 2>&1 | grep -q '^Authority=Developer ID Application:'; then is_developer_id=true; fi
if [ "$is_developer_id" = true ]; then
    [ "$has_notary_key" = true ] || fail "a Developer ID build must be notarized: set ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8_BASE64 or ASC_KEY_PATH"
    if [ -n "$asc_key_base64" ]; then
        asc_key_path=$work_dir/AuthKey.p8
        (umask 077 && printf '%s' "$asc_key_base64" | base64 --decode > "$asc_key_path")
    fi
    ditto -c -k --keepParent "$app" "$work_dir/notarize.zip"
    notarize "$work_dir/notarize.zip"
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
    spctl --assess --type execute -vv "$app"
elif [ "$require_signature" = true ]; then
    fail "--require-signature: MACOS_SIGN_IDENTITY isn't a Developer ID Application identity"
elif [ -n "$identity" ]; then
    echo "Signed with an identity other than Developer ID, so it isn't notarized."
else
    echo "Signed ad-hoc: Gatekeeper blocks a downloaded copy until it's allowed in System Settings."
fi

# The bundle alone, without macOS's metadata files, which the app's updater would unpack as files of their own.
COPYFILE_DISABLE=1 /usr/bin/tar -czf "$work_dir/$package_name.tar.gz" --format ustar --no-xattrs --no-mac-metadata \
    --uid 0 --gid 0 --uname root --gname wheel -C "$work_dir/app" "$app_name.app"

dmg_root=$work_dir/dmg
dmg=$work_dir/$package_name.dmg
mkdir "$dmg_root"
ditto "$app" "$dmg_root/$app_name.app"
ln -s /Applications "$dmg_root/Applications"
# hdiutil now and then finds the folder busy on CI runners.
attempt=1
until hdiutil create -volname "$app_name" -srcfolder "$dmg_root" -fs HFS+ -format UDZO -ov "$dmg" > /dev/null; do
    [ "$attempt" -lt 3 ] || fail "hdiutil couldn't create the disk image"
    attempt=$((attempt + 1))
    sleep 5
done
if [ -n "$identity" ]; then
    codesign --force --timestamp --sign "$identity" "$dmg"
    codesign --verify --strict "$dmg"
fi
if [ "$is_developer_id" = true ]; then
    notarize "$dmg"
    xcrun stapler staple "$dmg"
    xcrun stapler validate "$dmg"
    spctl --assess --type open --context context:primary-signature -vv "$dmg"
fi

mkdir -p "$dist_dir"
mv "$work_dir/$package_name.tar.gz" "$work_dir/$package_name.dmg" "$dist_dir/"
echo "Created $dist_dir/$package_name.dmg"
echo "Created $dist_dir/$package_name.tar.gz"
