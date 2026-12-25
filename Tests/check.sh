#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/TailRemote Viewer.app"
test -d "$app" || { echo "Run bash build.sh first."; exit 1; }
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
profile="$(uuidgen)"
run() {
    local logfile="$1"; shift
    open -n -g -W --stdout "$scratch/$logfile" --stderr "$scratch/$logfile.err" "$app" --args --fixture "$@"
    cat "$scratch/$logfile"
}
run fixture
grep -q 'PASS offline:' "$scratch/fixture"
grep -q 'PASS file transfer synthetic' "$scratch/fixture"
grep -q 'PASS URLSession mock transport' "$scratch/fixture"
grep -q 'PASS independent device profiles' "$scratch/fixture"
grep -q 'PASS separate file upload targets' "$scratch/fixture"
run save --save-test "$profile"
run restore --restore-test "$profile"
grep -q 'PASS restored' "$scratch/restore"
echo "PASS isolated offline regression suites (no remote connects)"
