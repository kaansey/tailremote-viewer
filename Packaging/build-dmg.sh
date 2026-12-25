#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0
# Package the release ZIP without rebuilding or re-signing its application.
set -euo pipefail
if [[ $# != 3 ]]; then
    echo "Usage: bash Packaging/build-dmg.sh RELEASE.zip RELEASE.sha256 OUTPUT_DIR" >&2
    exit 2
fi
root="$(cd "$(dirname "$0")" && pwd)"
zip="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
sum="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"
mkdir -p "$3"
out="$(cd "$3" && pwd)"
expected="$(awk 'NR==1 {print $1}' "$sum")"
[[ "$expected" =~ ^[a-fA-F0-9]{64}$ ]]
[[ "$(shasum -a 256 "$zip" | awk '{print $1}')" == "$expected" ]]
scratch="$(mktemp -d)"
attached=0
cleanup() {
  if [[ "$attached" == 1 ]]; then hdiutil detach "$scratch/check" >/dev/null 2>&1 || true; fi
  rm -rf "$scratch"
}
trap cleanup EXIT
mkdir "$scratch/extracted" "$scratch/check"
ditto -x -k "$zip" "$scratch/extracted"
app="$scratch/extracted/TailRemote Viewer.app"
[[ -d "$app" ]]
plist="$app/Contents/Info.plist"
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$plist")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$plist")" == local.tailremote.NativeViewer ]]
[[ "$(basename "$zip")" == "TailRemote-Viewer-$version-macOS-arm64.zip" ]]
codesign --verify --deep --strict "$app"
file "$app/Contents/MacOS/TailRemoteViewer" | grep -q arm64
name="TailRemote-Viewer-$version-macOS-arm64.dmg"
[[ ! -e "$out/$name" && ! -e "$out/$name.sha256" ]]

# Pin build-only dependencies in a temporary environment, never system-wide.
python="${PYTHON:-python3}"
"$python" -c 'import sys; assert sys.version_info >= (3,9), "Python 3.9+ required"'
"$python" -m venv "$scratch/venv"
"$scratch/venv/bin/python" -m pip --isolated install --disable-pip-version-check --no-cache-dir --require-hashes --only-binary=:all: --index-url https://pypi.org/simple -r "$root/requirements-dmg.txt"
swift "$root/make-background.swift" "$scratch/background.png"
"$scratch/venv/bin/dmgbuild" -s "$root/settings.py" -D "app=$app" \
    -D "background=$scratch/background.png" -D "instructions=$root/START HERE.txt" \
    "TailRemote Viewer $version" "$scratch/$name"

hdiutil verify "$scratch/$name" >/dev/null
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$scratch/check" "$scratch/$name" >/dev/null
attached=1
mounted="$scratch/check/TailRemote Viewer.app"
[[ "$(readlink "$scratch/check/Applications")" == /Applications ]]
[[ -f "$scratch/check/START HERE.txt" && -f "$scratch/check/.DS_Store" ]]
cmp "$root/START HERE.txt" "$scratch/check/START HERE.txt"
codesign --verify --deep --strict "$mounted"
"$scratch/venv/bin/python" "$root/verify-bundle.py" "$app" "$mounted"
[[ "$(codesign -d -r- "$app" 2>&1 | grep '^# designated')" == "$(codesign -d -r- "$mounted" 2>&1 | grep '^# designated')" ]]
cp "$scratch/check/.DS_Store" "$scratch/layout.DS_Store"
"$scratch/venv/bin/python" -c 'from ds_store import DSStore; import sys
with DSStore.open(sys.argv[1]) as d:
    expected={"TailRemote Viewer.app":(165,165),"Applications":(455,165),"START HERE.txt":(510,325)}
    for f,xy in expected.items(): assert tuple(d[f]["Iloc"]) == xy, (f,d[f]["Iloc"])
print("Verified three Finder icon positions and drag-to-Applications layout.")' "$scratch/layout.DS_Store"
hdiutil detach "$scratch/check" >/dev/null
attached=0
mv "$scratch/$name" "$out/$name"
(cd "$out" && shasum -a 256 "$name" > "$name.sha256")
echo "Created verified drag-to-Applications disk image: $out/$name"
cat "$out/$name.sha256"
