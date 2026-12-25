<div align="center">

<img src="Resources/Relay-1024.png" width="104" alt="TailRemote Viewer icon">

# TailRemote Viewer for macOS

**A native Apple Silicon remote desktop client for [TailRemote](https://github.com/LewisOrton/tailremote).**

Connect to your own TailRemote hosts over Tailscale, without opening a browser.

**Latest downloadable version: v0.7.0 · macOS / Apple Silicon (arm64)**

[**Download for macOS (Apple Silicon)**](https://github.com/kaansey/tailremote-viewer/releases/download/v0.7.0/TailRemote-Viewer-0.7.0-macOS-arm64.zip) · [Releases](https://github.com/kaansey/tailremote-viewer/releases) · [Build from source](#build-from-source)

</div>

![TailRemote Viewer with example devices](docs/screenshot.png)

*Synthetic interface demonstration, rendered by the native app. No live desktops or private devices were captured.*

<details><summary>More interface screenshots</summary>

![Devices hub](docs/devices.png)

![Compact control toolbar in light mode](docs/compact-light.png)

</details>

> This is an independent, unofficial viewer, not the TailRemote host or an official distribution from the TailRemote project. This early release is under active development.

## Features

- Native SwiftUI/AppKit interface with saved remote devices.
- WebRTC HEVC/H.264 video reception, hardware decoding on supported streams, and Metal display rendering.
- Per-device resolution, frame-rate, display and codec settings.
- Keyboard and mouse control enabled only when you choose it; view-only mode on connection.
- Optional per-host Command–Tab remapping for Linux, Windows and macOS, with a permission-free menu command as an alternative.
- Native file/folder sending to the remote Downloads or Desktop folder, with explicit destination confirmation, progress and cancellation.
- Performance details with codec, latency and decoded/displayed frame rates.
- A separate native session window for each distinct saved host, a persistent Devices hub, and one focused, explicitly armed window permitted to send input at a time. Close one session without disconnecting the others.
- Compact/native control indicators, a full-screen button and a settings menu.

## What's new in v0.7.0

- Keep distinct remote devices open in independent native windows, with a persistent Devices hub.
- Focus and explicit Control On status prevent input from leaking between sessions.
- Polished toolbar with visible connection/control status, fullscreen, settings and file sending.
- Includes prior native file/folder upload and shortcut permission improvements.
- Multi-host behavior has been tested with synthetic sessions; simultaneous live host operation is not yet verified.

## Installation

**Requirements:** an Apple Silicon Mac (macOS 14 or newer), Tailscale on your Mac, and a reachable [TailRemote](https://github.com/LewisOrton/tailremote) host. The viewer was tested against TailRemote v2.4.0; other hosts and versions may vary. Intel Macs are not included in this release.

1. Download the [Apple Silicon ZIP](https://github.com/kaansey/tailremote-viewer/releases/download/v0.7.0/TailRemote-Viewer-0.7.0-macOS-arm64.zip) from this repository's release.
2. Extract it and drag **TailRemote Viewer.app** into Applications (or your preferred local folder).
3. Open it. On a first launch, the device library is empty.
4. Paste the host's private HTTPS Tailscale address, for example `https://workstation.example.ts.net:7443`.

**Signing:** the downloadable build is ad-hoc signed, not Developer ID signed or notarized by Apple. macOS may decline to open the download. If so, review the matching source tag and consider [building it locally](#build-from-source). See [Apple's advice on opening apps safely](https://support.apple.com/en-ie/102445). Do not disable Gatekeeper or remove your Mac's security protections. The released SHA-256 checksum lets you verify download integrity, not the publisher's identity.

## Quick start

1. Save a host and select its display, resolution, refresh limit and preferred codec.
2. Connect. Viewing begins with remote input disabled. The Devices hub stays available, so you can select a different saved host and open its own session window.
3. Enable **Control** when you're ready to send keyboard and mouse events. Press **Control–Option–Escape** to release control. Changing focus also releases held keys.
4. Use **Files…** to select files and folders, review the destination and send. The viewer does not mount remote filesystems. It never silently sends a folder or clipboard contents.

### Keyboard shortcuts and permissions

Normal mouse and keyboard forwarding works while the viewer is focused without a device-control permission. To capture the global macOS Command–Tab shortcut, use **Settings → Capture ⌘Tab**. Follow the normal user-controlled permission flow: **System Settings → Privacy & Security → Device Control and Data Access** on macOS 27, or **Accessibility** on earlier supported versions. This is a powerful optional grant. If it is unavailable or revoked, Command–Tab stays local and normal focused input continues working. The permission-free **Send App Switch to Remote** menu command is also available.

The app installs a keyboard event filter only during an armed, focused session. It forwards only the matching app-switch shortcut and stops filtering on focus loss/disconnect. macOS may require you to grant permission again after updating an ad-hoc signed build.

### File/folder sending

Select files or folders using the native file chooser. Review the remote destination and count before sending. Nested folders and empty directories are retained. Multi-file/folder sends are grouped under a unique remote directory. Hidden descendants, symbolic links and special filesystem entries are excluded. Cancel stops further sends, but files the host has already accepted may remain; review the destination if a transfer is interrupted.

On Linux TailRemote v2.4.0, reverse file downloads are not implemented by the host. This release offers Mac-to-host sending only; it is not a two-way browsing/sync solution. No automatic clipboard or arbitrary remote directory access.

## Build from source

The source for this release, including build scripts, is the [matching source tag](https://github.com/kaansey/tailremote-viewer/tree/v0.7.0).

Install Apple's Command Line Tools if needed:

```sh
xcode-select --install
```

Clone the repo and build the native arm64 app:

```sh
git clone https://github.com/kaansey/tailremote-viewer.git
cd tailremote-viewer
git checkout v0.7.0
bash build.sh
open "TailRemote Viewer.app"
```

The build pins the WebRTC M158 framework (release 158.0.0) by SHA-256 and downloads it from the official stasel/WebRTC release. The compiler targets arm64 macOS 14.0. You can use an existing Apple-issued code signing identity with `VIEWER_SIGN_IDENTITY`; by default the build is signed ad hoc. The script does not add certificates or grant permissions.

To run offline regression fixtures (no remote session, no user files):

```sh
bash Tests/check.sh
```

## Testing and current limits

Offline regression fixtures cover packet routing, focus isolation, independent session lifetimes and file transfers, settings persistence and toolbar layouts. The previous single-host build was tested with live HEVC video and a synthetic upload to a Linux TailRemote v2.4.0 host. Multi-host operation in this release has been verified with synthetic independent sessions; simultaneous live connections to multiple physical hosts have not yet been verified. Remote audio, clipboard synchronization, reverse file downloads and live monitor switching are not implemented.

## Privacy and security

- Only user-selected, full Tailscale HTTPS hostnames are supported; no public relay server is provided.
- Uses ordinary macOS HTTPS certificate validation, refuses HTTP redirects and verifies remote ICE candidate routes against the selected host's resolved Tailscale addresses.
- Saved devices and settings remain on your Mac in Application Support and preferences. No configured devices are included in the download.
- No local screen capture is required for basic viewing; remote screens are supplied by your TailRemote host. Global shortcut capture is optional.
- No telemetry service or cloud account is introduced by this viewer.

This is a prototype; test with non-sensitive sessions before depending on it. If you discover a security issue, report it privately to the maintainer; do not include sensitive session details or credentials in a public issue.

## Release checklist

Every published app update must keep this README's **Latest downloadable version**, version-specific download links and changelog in sync with the actual available release.

1. Bump the bundle version and document user-visible changes and any testing limits.
2. Build from the release source, run the regression fixtures, and verify the app signature and archive contents.
3. Produce the versioned Apple Silicon ZIP and SHA-256 checksum. Publish the release from the matching source tag.
4. Verify the public download URL and checksum, then confirm the README points to the exact latest available asset.

## Credits and license

Released under the [GNU Affero General Public License v3.0](LICENSE). The viewer uses and adapts code/protocol references from [LewisOrton/tailremote v2.4.0](https://github.com/LewisOrton/tailremote/tree/v2.4.0) and bundles the BSD-licensed [stasel/WebRTC M158 framework](https://github.com/stasel/WebRTC/releases/tag/158.0.0). See [third-party notices and corresponding source](THIRD_PARTY_NOTICES.md).

Thanks to the TailRemote and WebRTC contributors. This project is unofficial and has no affiliation with TailRemote or Tailscale.
