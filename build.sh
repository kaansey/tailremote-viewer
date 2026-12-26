#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
sdk=Vendor/WebRTC.xcframework/macos-x86_64_arm64
archive=Vendor/WebRTC.zip
checksum=dd26ba28fb9c8dbc82f4be3085e8d112a4e2a4e654e1786a9977a748c24c4912
if [[ ! -d "$sdk/WebRTC.framework" ]]; then
    mkdir -p Vendor
    if [[ ! -f "$archive" ]]; then
        curl -q -fsSL --proto '=https' --proto-redir '=https' -o "$archive" https://github.com/stasel/WebRTC/releases/download/158.0.0/WebRTC-M158.xcframework.zip
    fi
    echo "$checksum  $archive" | shasum -a 256 -c -
    unzip -qo "$archive" 'WebRTC.xcframework/macos-*' 'WebRTC.xcframework/Info.plist' -d Vendor
fi
sparkle_version=2.11.1
sparkle_archive="Vendor/Sparkle-$sparkle_version.tar.xz"
sparkle_checksum=d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98
if [[ ! -f "$sparkle_archive" ]]; then
    curl -q -fsSL --proto '=https' --proto-redir '=https' -o "$sparkle_archive" "https://github.com/sparkle-project/Sparkle/releases/download/$sparkle_version/Sparkle-$sparkle_version.tar.xz"
fi
echo "$sparkle_checksum  $sparkle_archive" | shasum -a 256 -c -
sparkle_sdk=$(mktemp -d)
trap 'rm -rf "$sparkle_sdk"' EXIT
tar -xf "$sparkle_archive" -C "$sparkle_sdk"
codesign --verify --deep --strict "$sparkle_sdk/Sparkle.framework"
if [[ "${VIEWER_PREVIEW:-0}" == 1 ]]; then
    update_key=$(swift -e 'import Foundation; import CryptoKit; print(Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString())')
else
    [[ -f Updates/public-key.txt ]] || { echo "Missing owner-pinned Sparkle public key. See Updates/README.md. No unsigned update-enabled release will be built." >&2; exit 1; }
    update_key=$(cat Updates/public-key.txt)
fi
python3 -c 'import base64,sys; k=sys.argv[1]; raw=base64.b64decode(k,validate=True); assert len(raw)==32 and base64.b64encode(raw).decode()==k' "$update_key"
app="${OUTPUT_DIR:-.}/TailRemote Viewer.app"
if [[ "${VIEWER_PREVIEW:-0}" == 1 ]]; then
    app="${OUTPUT_DIR:?Choose an explicit preview output directory}/TailRemote Viewer Preview.app"
fi
dir="$app/Contents"
mkdir -p "$dir"/{MacOS,Resources,Frameworks}
swiftc -swift-version 5 -target arm64-apple-macos14.0 -O -whole-module-optimization -F "$sdk" -F "$sparkle_sdk" -I ThirdParty/AudioDeviceSupport -framework WebRTC -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks Sources/*.swift -o "$dir/MacOS/TailRemoteViewer"
cp Info.plist "$dir/"
/usr/libexec/PlistBuddy -c "Add :SUPublicEDKey string $update_key" "$dir/Info.plist"
cp Resources/Relay.icns "$dir/Resources/"
if [[ "${VIEWER_PREVIEW:-0}" == 1 ]]; then
    /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier local.tailremote.NativeViewer.preview' -c 'Set :CFBundleName TailRemote Viewer Preview' "$dir/Info.plist"
fi
cp LICENSE README.md CHANGELOG.md RELEASE.md THIRD_PARTY_NOTICES.md "$dir/Resources/"
mkdir -p "$dir/Resources/ThirdParty"
find ThirdParty -maxdepth 1 -type f -exec cp {} "$dir/Resources/ThirdParty/" \;
cmp "$sparkle_sdk/LICENSE" ThirdParty/Sparkle-LICENSE.txt
cp ThirdParty/AudioDeviceSupport/LICENSE "$dir/Resources/ThirdParty/AudioDeviceSupport-LICENSE.txt"
ditto "$sdk/WebRTC.framework" "$dir/Frameworks/WebRTC.framework"
ditto "$sparkle_sdk/Sparkle.framework" "$dir/Frameworks/Sparkle.framework"
identity="${VIEWER_SIGN_IDENTITY:--}"
codesign --force --sign "$identity" "$dir/Frameworks/WebRTC.framework"
if [[ "$identity" != '-' ]]; then
    # Sign embedded code inside-out, using the same identity as the app.
    for nested in Autoupdate Updater.app XPCServices/Downloader.xpc XPCServices/Installer.xpc; do
        codesign --force --sign "$identity" "$dir/Frameworks/Sparkle.framework/Versions/B/$nested"
    done
    codesign --force --sign "$identity" "$dir/Frameworks/Sparkle.framework"
fi
codesign --force --sign "$identity" "$app"
codesign -vv --deep --strict "$app"
file "$dir/MacOS/TailRemoteViewer"
