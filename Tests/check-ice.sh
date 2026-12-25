#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0
set -euo pipefail
cd "$(dirname "$0")/.."
scratch=$(mktemp -d);trap 'rm -rf "$scratch"' EXIT
swiftc -swift-version 5 Sources/PinnedICE.swift Sources/Devices.swift Sources/MediaOptions.swift Tests/PinnedICEFixture.swift -o "$scratch/ice"
"$scratch/ice"
