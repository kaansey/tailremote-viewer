#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0
# Runs on the owner's signing Mac. No upload or private-key export.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 2 ]] || { echo 'Usage: bash Updates/sign-release.sh /absolute/path/to/verified-release.zip /absolute/output/directory' >&2; exit 2; }
archive="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"; mkdir -p "$2"; out="$(cd "$2" && pwd)"
[[ -f "$archive" && -f Updates/public-key.txt && ! -e "$out/appcast.xml" ]]
account=tailremote-viewer-production
sdk_archive=Vendor/Sparkle-2.11.1.tar.xz
[[ -f "$sdk_archive" ]] || { echo 'Run the hash-pinned SDK download in build.sh first.' >&2; exit 1; }
echo 'd1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98  Vendor/Sparkle-2.11.1.tar.xz' | shasum -a 256 -c -
scratch=$(mktemp -d); trap 'rm -rf "$scratch"' EXIT
mkdir "$scratch/sdk" "$scratch/app"
tar -xf "$sdk_archive" -C "$scratch/sdk"
bin="$scratch/sdk/bin"
# Reject archive-level paths outside the one authorized bundle before extracting.
python3 - "$archive" <<'PY'
import sys, zipfile, pathlib
with zipfile.ZipFile(sys.argv[1]) as z:
 for n in z.namelist():
  p=pathlib.PurePosixPath(n)
  assert not p.is_absolute() and '..' not in p.parts and p.parts[0] in ('TailRemote Viewer.app','__MACOSX'), 'Unexpected archive path'
PY
ditto -x -k "$archive" "$scratch/app"
read -r version build <<< "$(python3 Updates/verify-release.py "$scratch/app/TailRemote Viewer.app" "$archive" Info.plist Updates/public-key.txt)"
[[ -n "$version" && -n "$build" ]]
# A missing, different, or unapproved key stops the release. Never generate here.
public_key=$(cat Updates/public-key.txt)
keychain_public=$("$bin/generate_keys" --account "$account" -p)
[[ "$keychain_public" == "$public_key" ]] || { echo 'Pinned public key does not match the owner Keychain signing account.' >&2; exit 1; }
# Use a dedicated Sparkle account, let its normal Keychain permission prompt apply.
sig=$("$bin/sign_update" --account "$account" -p "$archive")
"$bin/sign_update" --account "$account" --verify "$archive" "$sig"
python3 Updates/create-appcast.py "$version" "$build" "$archive" "$sig" "$scratch/appcast.xml"
"$bin/sign_update" --account "$account" "$scratch/appcast.xml"
"$bin/sign_update" --account "$account" --verify "$scratch/appcast.xml"
cp "$scratch/appcast.xml" "$out/appcast.xml"
(cd "$out" && shasum -a 256 appcast.xml > appcast.xml.sha256)
echo "Signed update feed ready for v$version (build $build), exact archive $(basename "$archive"). No files published."
