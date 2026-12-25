#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d)";trap 'rm -rf "$scratch"' EXIT
swiftc -swift-version 5 Sources/DiscoveryPolicy.swift Sources/Devices.swift Sources/MediaOptions.swift Tests/DiscoveryPolicyFixture.swift -o "$scratch/discovery"
"$scratch/discovery"
