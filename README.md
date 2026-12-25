<div align="center">

<img src="Resources/Relay-1024.png" width="104" alt="TailRemote Viewer icon">

# TailRemote Viewer for macOS

**A native Apple Silicon remote desktop client for [TailRemote](https://github.com/LewisOrton/tailremote).**

Connect to your own TailRemote hosts over Tailscale, without opening a browser.

**Latest downloadable version: v0.7.1 · macOS / Apple Silicon (arm64)**

[**Download for macOS (Apple Silicon)**](https://github.com/kaansey/tailremote-viewer/releases/download/v0.7.1/TailRemote-Viewer-0.7.1-macOS-arm64.zip) · [SHA-256 checksum](https://github.com/kaansey/tailremote-viewer/releases/download/v0.7.1/TailRemote-Viewer-0.7.1-macOS-arm64.sha256) · [Releases](https://github.com/kaansey/tailremote-viewer/releases) · [Build from source](#build-from-source)

</div>

![TailRemote Viewer with example devices](docs/screenshot.png)

*Synthetic interface demonstration, rendered by the native app. No live desktops or private devices were captured.*

<details><summary>More interface screenshots</summary>

![Devices hub](docs/devices.png)

![Compact control toolbar in light mode](docs/compact-light.png)

</details>

> This is an independent, unofficial viewer, not the TailRemote host or an official distribution from the TailRemote project. This early release is under active development.

## Features

- Native SwiftUI/AppKit interface, saved devices and independent windows for different remote hosts.
- WebRTC HEVC/H.264 video, hardware decoding on supported streams, Metal rendering and per-device stream settings.
- Keyboard/mouse control with focus isolation; optional **Start sessions with Control on** (off by default).
- Optional Command–Tab remapping, a permission-free menu command, and input-backpressure handling.
- Native file/folder sending with destination confirmation, progress and cancellation.
- Compact connection/control status, fullscreen, settings and performance details.

See [CHANGELOG.md](CHANGELOG.md) for release history, benchmark results and testing limits.

## Installation

**Requirements:** an Apple Silicon Mac (macOS 14 or newer), Tailscale on your Mac, and a reachable [TailRemote](https://github.com/LewisOrton/tailremote) host. The viewer was tested against TailRemote v2.4.0; other hosts and versions may vary. Intel Macs are not included in this release.

1. Download the [Apple Silicon ZIP](https://github.com/kaansey/tailremote-viewer/releases/download/v0.7.1/TailRemote-Viewer-0.7.1-macOS-arm64.zip) from this repository's release.
2. Extract it and drag **TailRemote Viewer.app** into Applications (or your preferred local folder).
3. Open it. On a first launch, the device library is empty.
4. Paste the host's private HTTPS Tailscale address, for example `https://workstation.example.ts.net:7443`.

**Signing:** the downloadable build is ad-hoc signed, not Developer ID signed or notarized by Apple. macOS may decline to open the download. If so, review the matching source tag and consider [building it locally](#build-from-source). See [Apple's advice on opening apps safely](https://support.apple.com/en-ie/102445). Do not disable Gatekeeper or remove your Mac's security protections. The released SHA-256 checksum lets you verify download integrity, not the publisher's identity.

## Quick start

1. Save a host and select its display, resolution, refresh limit and preferred codec.
2. Connect. Viewing begins with remote input disabled by default. The Devices hub stays available, so you can select a different saved host and open its own session window.
3. Enable **Control** when you're ready to send keyboard and mouse events. To opt in for all future connections, choose **Settings → Start sessions with Control on**. It applies only once when a deliberately opened session receives video and the input channel is ready, if its window remains focused. Press **Control–Option–Escape** to release control or cancel a pending initial arm. Switching windows/apps, opening a sheet, or disconnecting releases held keys and cancels pending initial control. Returning to an existing window never silently re-arms it.
4. Use **Files…** to select files and folders, review the destination and send. The viewer does not mount remote filesystems. It never silently sends a folder or clipboard contents.

### Controls and limitations

Focused mouse and keyboard forwarding needs no device-control grant. Global Command–Tab capture is optional: configure **Settings → Capture ⌘Tab** and approve the app in macOS Privacy & Security → Device Control and Data Access (Accessibility on older macOS). If unavailable, normal focused input and **Send App Switch to Remote** still work. macOS may require new approval after an ad-hoc signed update.

File/folder sending is Mac-to-host only; nested folders and empty directories are retained. Hidden descendants, symlinks and special entries are excluded. Cancel stops further sends; accepted files may remain. Remote audio, clipboard sync, reverse downloads and live monitor switching are not implemented. Multi-host windows have passed synthetic tests, not simultaneous live physical-host testing.

## Build from source

The source for this release, including build scripts, is the [matching source tag](https://github.com/kaansey/tailremote-viewer/tree/v0.7.1).

Install Apple's Command Line Tools if needed:

```sh
xcode-select --install
```

Clone the repo and build the native arm64 app:

```sh
git clone https://github.com/kaansey/tailremote-viewer.git
cd tailremote-viewer
git checkout v0.7.1
bash build.sh
open "TailRemote Viewer.app"
```

The build pins the WebRTC M158 framework (release 158.0.0) by SHA-256 and downloads it from the official stasel/WebRTC release. The compiler targets arm64 macOS 14.0. You can use an existing Apple-issued code signing identity with `VIEWER_SIGN_IDENTITY`; by default the build is signed ad hoc. The script does not add certificates or grant permissions.

To run offline regression fixtures (no remote session, no user files):

```sh
bash Tests/check.sh
```

## Privacy and security

- Only user-selected, full Tailscale HTTPS hostnames are supported; no public relay server is provided.
- Uses ordinary macOS HTTPS certificate validation, refuses HTTP redirects and verifies remote ICE candidate routes against the selected host's resolved Tailscale addresses.
- Saved devices and settings remain on your Mac in Application Support and preferences. No configured devices are included in the download.
- No local screen capture is required for basic viewing; remote screens are supplied by your TailRemote host. Global shortcut capture is optional.
- No telemetry service or cloud account is introduced by this viewer.

This is a prototype; test with non-sensitive sessions before depending on it. If you discover a security issue, report it privately to the maintainer; do not include sensitive session details or credentials in a public issue.

For maintainers: [release instructions](RELEASE.md).

## Credits and license

Released under the [GNU Affero General Public License v3.0](LICENSE). The viewer uses and adapts code/protocol references from [LewisOrton/tailremote v2.4.0](https://github.com/LewisOrton/tailremote/tree/v2.4.0) and bundles the BSD-licensed [stasel/WebRTC M158 framework](https://github.com/stasel/WebRTC/releases/tag/158.0.0). See [third-party notices and corresponding source](THIRD_PARTY_NOTICES.md).

Thanks to the TailRemote and WebRTC contributors. This project is unofficial and has no affiliation with TailRemote or Tailscale.
