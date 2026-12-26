# Third-party notices and source

TailRemote Viewer is an independent work derived in part from TailRemote v2.4.0, licensed under GNU AGPL v3.0. The viewer is released under the same license. The exact corresponding source for viewer binaries is the matching GitHub release tag of [kaansey/tailremote-viewer](https://github.com/kaansey/tailremote-viewer), including the source files, resources, build and test scripts in that tag.

## TailRemote upstream

- Project: https://github.com/LewisOrton/tailremote
- Release tag: v2.4.0
- Exact source commit: https://github.com/LewisOrton/tailremote/tree/b75aa6816339f813523d1e7cfd919dca2cec2ce3
- The Swift receiver and decoder adapt the upstream MediaTransportTests receiver; input, signaling, and file transfer behavior use the upstream protocol. The new viewer application is maintained separately.
- License: GNU AGPL v3.0. The upstream third-party notice is preserved in [ThirdParty/TailRemote-NOTICES.md](ThirdParty/TailRemote-NOTICES.md), including dependencies that the original host uses but are not necessarily part of this viewer.

## WebRTC

The release includes the macOS framework (arm64 and x86_64 slices) from stasel/WebRTC 158.0.0, unmodified except packaging/signing.
- Package release: https://github.com/stasel/WebRTC/releases/tag/158.0.0
- Build project source (release tag): https://github.com/stasel/WebRTC/tree/158.0.0
- Exact WebRTC source commit: https://webrtc.googlesource.com/src/+/fb1c41a93d92d4188f068f437d80ef2c4b50c3a9/
- Branch and release information are recorded in the upstream package release.
- Package archive SHA-256: `dd26ba28fb9c8dbc82f4be3085e8d112a4e2a4e654e1786a9977a748c24c4912`
- BSD 3-Clause notices: [ThirdParty/WebRTC-LICENSE.md](ThirdParty/WebRTC-LICENSE.md), [ThirdParty/WebRTC-BSD.txt](ThirdParty/WebRTC-BSD.txt).

The viewer does not include TailRemote's host binaries or automatically install any host, Tailscale, or dependencies other than the pinned runtime framework in the app bundle.

### Custom WebRTC audio device declaration
The M158 macOS framework implements the custom audio-device protocol but omits its declaration header. ThirdParty/AudioDeviceSupport/RTCAudioDevice.h is copied from TailRemote v2.4.0 (macos/Sources/RTCAudioDeviceSupport/include/RTCAudioDevice.h), originally copyright WebRTC project authors; its BSD license is alongside the header. The viewer's CoreAudio adapter is output-only and never uses a microphone.

## Sparkle

The embedded Sparkle.framework is the official Sparkle 2.11.1 distribution, unmodified except packaging/signing.
- Release: https://github.com/sparkle-project/Sparkle/releases/tag/2.11.1
- Source: https://github.com/sparkle-project/Sparkle/tree/2.11.1
- Distribution SHA-256: `d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98`
- License and the bundled third-party notices: [ThirdParty/Sparkle-LICENSE.txt](ThirdParty/Sparkle-LICENSE.txt).
