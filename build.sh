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
app="${OUTPUT_DIR:-.}/TailRemote Viewer.app"
if [[ "${VIEWER_PREVIEW:-0}" == 1 ]]; then
    app="${OUTPUT_DIR:?Choose an explicit preview output directory}/TailRemote Viewer Preview.app"
fi
dir="$app/Contents"
mkdir -p "$dir"/{MacOS,Resources,Frameworks}
swiftc -swift-version 5 -target arm64-apple-macos14.0 -O -whole-module-optimization -F "$sdk" -I ThirdParty/AudioDeviceSupport -framework WebRTC -Xlinker -rpath -Xlinker @executable_path/../Frameworks Sources/*.swift -o "$dir/MacOS/TailRemoteViewer"
cp Info.plist "$dir/"
cp Resources/Relay.icns "$dir/Resources/"
if [[ "${VIEWER_PREVIEW:-0}" == 1 ]]; then
    /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier local.tailremote.NativeViewer.preview' -c 'Set :CFBundleName TailRemote Viewer Preview' "$dir/Info.plist"
fi
cp LICENSE README.md CHANGELOG.md RELEASE.md THIRD_PARTY_NOTICES.md "$dir/Resources/"
mkdir -p "$dir/Resources/ThirdParty"
find ThirdParty -maxdepth 1 -type f -exec cp {} "$dir/Resources/ThirdParty/" \;
cp ThirdParty/AudioDeviceSupport/LICENSE "$dir/Resources/ThirdParty/AudioDeviceSupport-LICENSE.txt"
ditto "$sdk/WebRTC.framework" "$dir/Frameworks/WebRTC.framework"
identity="${VIEWER_SIGN_IDENTITY:--}"
codesign --force --sign "$identity" "$dir/Frameworks/WebRTC.framework"
codesign --force --sign "$identity" "$app"
codesign -vv --deep --strict "$app"
file "$dir/MacOS/TailRemoteViewer"
