#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="${VIEWER_TEST_APP:-$PWD/TailRemote Viewer.app}"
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
grep -q 'Update policy:' "$scratch/fixture"
grep -q 'PASS verified local-device guard:' "$scratch/fixture"
grep -q 'PASS native menu bar:' "$scratch/fixture"
grep -q 'PASS native Displays toolbar/popover' "$scratch/fixture"
grep -q 'PASS display FPS:' "$scratch/fixture"
grep -q 'PASS saved-device sidebar:' "$scratch/fixture"
grep -q 'PASS actual saved-host metadata transport:' "$scratch/fixture"
grep -q 'PASS TailRemote 2.5 discovery retries' "$scratch/fixture"
grep -q 'PASS TailRemote 2.5 lock lifecycle' "$scratch/fixture"
grep -q 'PASS native discovery picker state' "$scratch/fixture"
grep -q 'PASS native receiver ICE route policy:' "$scratch/fixture"
grep -q 'PASS offline:' "$scratch/fixture"
grep -q 'PASS file transfer synthetic' "$scratch/fixture"
grep -q 'PASS URLSession mock transport' "$scratch/fixture"
grep -q 'PASS optional initial Control:' "$scratch/fixture"
grep -q 'PASS guided ⌘Tab setup:' "$scratch/fixture"
grep -q 'PASS SDK stream-mode offer' "$scratch/fixture"
grep -q 'PASS real SDK receive-only audio SDP' "$scratch/fixture"
grep -q 'PASS native independent sound/mode' "$scratch/fixture"
grep -q 'PASS media mutation serialization' "$scratch/fixture"
grep -q 'PASS independent device profiles' "$scratch/fixture"
grep -q 'PASS separate file upload targets' "$scratch/fixture"
run update --update-proof "$scratch/update-proof"
grep -q 'Software Update fixture:' "$scratch/update"
[[ -s "$scratch/update-proof/update-settings.png" ]]
run save --save-test "$profile"
run restore --restore-test "$profile"
grep -q 'PASS restored' "$scratch/restore"
swiftc -swift-version 5 -D CANDIDATE Sources/Input.swift Tests/InputBackpressure.swift -o "$scratch/input-backpressure"
"$scratch/input-backpressure"
swiftc -swift-version 5 Sources/Devices.swift Sources/MediaOptions.swift Tests/FrameRateFixture.swift -o "$scratch/frame-rate"
"$scratch/frame-rate" | tee "$scratch/frame-rate.log"
grep -q 'PASS ambiguous automatic FPS mutation' "$scratch/frame-rate.log"
bash Tests/check-discovery.sh
bash Tests/check-ice.sh
echo "PASS isolated offline regression suites (no remote connects)"
