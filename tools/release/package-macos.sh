#!/bin/sh
# Builds the macOS app as "EVE-Maj Preview.app" and packages it as dist/eve-maj-preview-vX.Y.Z-macos-<arch>.dmg,
# and as .tar.gz for the app's updater. Run on macOS with Xcode or its command line tools. --arch=arm64 builds for
# Apple silicon and --arch=x86_64 for Intel, on either; the default is this Mac's. With ZANREAL_SIGNING_KEY set,
# ZanReal's signing service signs and notarizes the app; without it it's signed ad-hoc, or with MACOS_SIGN_IDENTITY.
# --require-signature fails rather than packaging anything but a notarized app. Other arguments go to zig build.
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
identity=${MACOS_SIGN_IDENTITY:--}
signing_key=${ZANREAL_SIGNING_KEY:-}
unset MACOS_SIGN_IDENTITY ZANREAL_SIGNING_KEY
if [ "$require_signature" = true ] && [ -z "$signing_key" ]; then
    fail "--require-signature: ZANREAL_SIGNING_KEY isn't set"
fi

root=$(cd "$(dirname "$0")/../.." && pwd)
version=$(tr -d '[:space:]' < "$root/VERSION")
app_name="EVE-Maj Preview"
package_name=eve-maj-preview-v$version-macos-$arch
dist_dir=$root/dist
# Must match LSMinimumSystemVersion in installer/macos/Info.plist.
MACOS_VERSION=14.0
# The service signs only the bundle ID in installer/macos/Info.plist.
BUNDLE_ID=com.zanreal.evemaj
SIGNING_URL=https://api.zanreal.com/signing/orgs/i1qD4K3SECoQMKx21xEUnY6T1YhVZqZr
# The service itself waits up to about two hours for Apple.
SIGNING_POLLS=260
SIGNING_POLL_SECONDS=30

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

# Calls the service, writing its answer to the file $1; the key is in a file to stay out of the process list.
call_service() {
    answer=$1
    shift
    curl --config "$work_dir/curl.conf" --fail-with-body -sS --connect-timeout 30 -o "$answer" "$@" && return
    if [ -s "$answer" ]; then echo "$(head -c 2000 "$answer")" >&2; fi
    fail "the signing service refused or didn't answer"
}

# Replaces $app with the copy the service signed, notarized and stapled.
sign_with_service() {
    (umask 077 && printf 'header = "Authorization: Bearer %s"\n' "$signing_key" > "$work_dir/curl.conf")
    result=$work_dir/signing.json
    # Without macOS's metadata as ._ files: the service would sign them, and Apple drops them on unpacking, which breaks the signature.
    ditto -c -k --norsrc --noextattr --keepParent "$app" "$work_dir/unsigned.zip"
    # Not retried, as that could sign it twice.
    call_service "$result" -X POST -H "Content-Type: application/zip" --data-binary "@$work_dir/unsigned.zip" "$SIGNING_URL/apps/$BUNDLE_ID"
    signing_id=$(plutil -extract id raw -o - "$result") || fail "the signing service gave no ID"
    echo "Signing and notarizing as $signing_id..."
    status=
    poll=0
    while [ "$status" != done ]; do
        [ "$poll" -lt "$SIGNING_POLLS" ] || fail "signing didn't finish in time (last status: $status)"
        poll=$((poll + 1))
        sleep "$SIGNING_POLL_SECONDS"
        call_service "$result" --retry 5 --retry-connrefused "$SIGNING_URL/signings/$signing_id"
        status=$(plutil -extract status raw -o - "$result") || fail "the signing service gave no status"
        [ "$status" != failed ] || fail "signing failed: $(plutil -extract error raw -o - "$result" || true)"
    done
    call_service "$work_dir/signed.zip" --retry 5 --retry-connrefused "$SIGNING_URL/signings/$signing_id/file"

    mkdir "$work_dir/signed"
    ditto -x -k "$work_dir/signed.zip" "$work_dir/signed"
    signed_app=$work_dir/signed/$app_name.app
    # That it's the app sent, not another build under the same ID.
    cmp "$contents/Info.plist" "$signed_app/Contents/Info.plist" || fail "the signing service returned another app"
    [ "$(lipo -archs "$signed_app/Contents/MacOS/eve-maj-preview")" = "$arch" ] || fail "the signing service returned another processor's app"
    rm -rf "${app:?}"
    mv "$signed_app" "$app"
}

# Hardened runtime needs no entitlements here: the app loads only the system's libraries and generates no code.
codesign --force --options runtime --timestamp=none --sign "$identity" "$app"
if [ -n "$signing_key" ]; then sign_with_service; fi
codesign --verify --deep --strict --verbose=2 "$app"
if [ -n "$signing_key" ]; then
    xcrun stapler validate "$app"
    spctl --assess --type execute -vv "$app"
elif [ "$identity" = - ]; then
    echo "Signed ad-hoc: Gatekeeper blocks a downloaded copy until it's allowed in System Settings."
else
    echo "Signed with '$identity' and not notarized."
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

mkdir -p "$dist_dir"
mv "$work_dir/$package_name.tar.gz" "$work_dir/$package_name.dmg" "$dist_dir/"
echo "Created $dist_dir/$package_name.dmg"
echo "Created $dist_dir/$package_name.tar.gz"
