<div align="center">

<img src="Resources/Relay-1024.png" width="104" alt="TailRemote Viewer icon">

# TailRemote Viewer for macOS

**A native Apple Silicon remote desktop client for [TailRemote](https://github.com/LewisOrton/tailremote).**

Connect to your own TailRemote hosts over Tailscale, without opening a browser.

**Latest downloadable version: v0.7.9 · macOS / Apple Silicon (arm64)**

[**Download DMG for macOS (Apple Silicon)**](https://github.com/kaansey/tailremote-viewer/releases/download/v0.7.9/TailRemote-Viewer-0.7.9-macOS-arm64.dmg) · [DMG SHA-256](https://github.com/kaansey/tailremote-viewer/releases/download/v0.7.9/TailRemote-Viewer-0.7.9-macOS-arm64.dmg.sha256) · [ZIP alternative](https://github.com/kaansey/tailremote-viewer/releases/download/v0.7.9/TailRemote-Viewer-0.7.9-macOS-arm64.zip) · [ZIP SHA-256](https://github.com/kaansey/tailremote-viewer/releases/download/v0.7.9/TailRemote-Viewer-0.7.9-macOS-arm64.sha256) · [Releases](https://github.com/kaansey/tailremote-viewer/releases) · [Build from source](#build-from-source)

</div>

> **First launch:** this ad-hoc signed app is not Apple-notarized. Verify the download checksum and review the source; only proceed if you trust it. If macOS blocks an unverified developer, after trying to open the app Apple describes the per-app **System Settings → Privacy & Security → Security → Open Anyway** option. [Apple’s official opening-apps guidance](https://support.apple.com/en-ie/102445). Do not disable Gatekeeper or ignore damage/malware warnings.

![TailRemote Viewer with example devices](docs/screenshot.png)

*Synthetic interface demonstration, rendered by the native app. No live desktops or private devices were captured.*

<details><summary>More interface screenshots</summary>

![Devices hub](docs/devices.png)

![Add Device discovery, synthetic results only](docs/add-device.png)

![Compact control toolbar in light mode](docs/compact-light.png)

![Optional Command–Tab permission guide](docs/cmdtab-guide.png)

</details>

> This is an independent, unofficial viewer, not the TailRemote host or an official distribution from the TailRemote project. This early release is under active development.

## Features

- Native SwiftUI/AppKit interface, saved devices and independent windows for different remote hosts.
- Add Device discovers nearby TailRemote advertisements and same-tailnet peers of known hosts; verifies service identity, name, OS and reachability before presenting an Add action. Manual entry remains available.
- WebRTC HEVC/H.264 video, hardware decoding on supported streams, Metal rendering and per-device stream settings.
- Keyboard/mouse control with focus isolation; optional **Start sessions with Control on** (off by default).
- Guided, optional Command–Tab capture with permission status, a permission-free menu command, and input-backpressure handling.
- Native file/folder sending with destination confirmation, progress and cancellation.
- In-session display switching and host-capability-aware Retina/virtual-display controls.
- Per-session remote speaker mute/unmute (receive-only; starts muted, requests audio only after an explicit click). No microphone capture.
- Maxxing and Data Saver stream modes, saved per device. Data Saver requests up to 30 fps and a 3 Mbps video bitrate cap; Maxxing uses Automatic FPS or your saved frame-rate ceiling and requests automatic bitrate. Neither changes the remote desktop resolution.
- Saved-device sidebar and native menu bar reachability badges, quick connect, current viewer version, and optional keep-running preference.
- Compact connection/control status, fullscreen, settings and performance details.

See [CHANGELOG.md](CHANGELOG.md) for release history, benchmark results and testing limits.

## Installation

**Requirements:** an Apple Silicon Mac (macOS 14 or newer), Tailscale on your Mac, and a reachable [TailRemote](https://github.com/LewisOrton/tailremote) host. The viewer was tested against TailRemote v2.4.0; other hosts and versions may vary. Intel Macs are not included in this release.

1. Download the [Apple Silicon DMG](https://github.com/kaansey/tailremote-viewer/releases/download/v0.7.9/TailRemote-Viewer-0.7.9-macOS-arm64.dmg) and open the disk image.
2. Drag **TailRemote Viewer** onto the **Applications** folder shortcut, then eject the disk image. If using the ZIP instead, extract it and copy the app to Applications.
3. Open the installed app from Applications. See the first-launch guidance above and the DMG’s START HERE instructions. On a first launch, the device library is empty.
4. Choose **Add device → Find devices** on first launch, or select **Add device** in the sidebar. If a host is not listed, check one known private HTTPS address (for example `https://workstation.example.ts.net:7443`) or add it manually.

**Signing:** the DMG and ZIP contain the identical ad-hoc signed app; neither is Apple-notarized. A checksum detects download corruption or changes, not publisher identity. If you prefer not to make a per-app exception, review and [build from source](#build-from-source).

## Software updates (v0.7.4 and later)

v0.7.4 is the first updater-enabled release. Manually install it once, then use **TailRemote Viewer → Check for Updates…** or **Settings → Software Update Settings…**. Automatic checks and optional installation on your normal quit are separate, off by default, and never automatically restart the viewer. Update checks defer while remote sessions or transfers are active. Signed archive/authenticated feed validation does not replace Apple notarization; global Command–Tab permission may still need reapproval after an ad-hoc update. See [update security and release notes](Updates/README.md).

![Software Update settings, isolated native preview](docs/update-settings.png)


## Discover computers

With Tailscale connected, choose **Add device**. A first-launch search starts only after clicking **Find devices**; the sidebar Add Device button begins a user-requested search. The picker browses nearby `_tailremote._tcp` Bonjour advertisements and checks a bounded set of saved hosts and their reported peers. Verified online devices display their metadata name and operating system. Previously saved entries are marked **Saved**; choosing **Add** stores the selected connection, but does not open a remote session or enable Control.

If no saved host establishes a tailnet, review an unverified nearby advertisement or type a known private HTTPS address. Confirm **Check private HTTPS address** before the viewer fetches metadata from that host or looks for its same-tailnet peers. The viewer will not accept ordinary LAN HTTP URLs, public addresses or unrelated peer suffixes. You can always add a known address manually, even if the device is offline. If Local Network permission is unavailable, the saved/typed HTTPS path still works. Discovery is not a full inventory of every Tailscale device; a host must run a reachable TailRemote service.

## Saved device status

The sidebar and menu bar list the status of each saved TailRemote computer. Green **Available** means its private HTTPS service and metadata responded; orange **In use** means the host reports another connection, and **Locked** means it reports a locked session. **This Mac** identifies your local computer; you can view it from another device, but cannot open a remote session to it from the same Mac. **This Mac · In use** means an incoming viewer is connected. Locally open sessions show their own connection phase. **Unreachable** means it could not be verified, not necessarily that the computer is powered off. **Not checked** means no recent verified response. Click the refresh icon next to **Saved Devices** to check again. Status checks run while the foreground Devices hub is visible and focused, or while the status menu is open. An explicit menu refresh may finish one bounded round after dismissal; no recurring polling runs while both are hidden. They use read-only metadata for saved computers, skip active sessions and never start a connection or remote control. The footer shows the installed viewer’s version.

![Saved device status and version, synthetic native preview](docs/saved-status.png)

## Menu bar

Click the TailRemote icon in the macOS menu bar to see verified availability of your saved devices. Choose an available host to open its native viewer, or select an already connected one to bring that window forward. Locked, in-use, unreachable and local-device entries cannot be quick-connected. Refresh Status checks only saved private endpoints; the menu and Devices hub use one shared monitor. No status requests run while both are hidden and idle. In Settings or the menu, enable **Keep running in menu bar when closing window** if you want to close Devices without quitting. This is off by default; the Dock icon remains available. Quit explicitly from the menu or with Command–Q. Existing sessions retain their own windows and closing a remote window still disconnects it. Signed updates wait for the usual explicit quit and never interrupt a session.

## Quick start

1. Save a host and select its display, resolution, refresh limit and preferred codec.
2. Connect. Viewing begins with remote input disabled by default. The Devices hub stays available, so you can select a different saved host and open its own session window.
3. Enable **Control** when you're ready to send keyboard and mouse events. To opt in for all future connections, choose **Settings → Start sessions with Control on**. It applies only once when a deliberately opened session receives video and the input channel is ready, if its window remains focused. Press **Control–Option–Escape** to release control or cancel a pending initial arm. Switching windows/apps, opening a sheet, or disconnecting releases held keys and cancels pending initial control. Returning to an existing window never silently re-arms it.
4. Use **Files…** to select files and folders, review the destination and send. The viewer does not mount remote filesystems. It never silently sends a folder or clipboard contents.

### Controls and limitations

Focused mouse and keyboard forwarding needs no device-control grant. Global Command–Tab capture is optional.

1. In a viewer session, open the settings gear and choose **Set Up ⌘Tab Capture…** or **⌘Tab Permission Help…**.
2. Choose **Request macOS Permission**. If no prompt appears, choose **Open System Settings** and go to **Privacy & Security → Device Control and Data Access** (Accessibility on older macOS). Find **TailRemote Viewer**, not the separate TailRemote host. If Viewer is missing, use **+** and select the exact installed app shown in the guide (normally `/Applications/TailRemote Viewer.app`); **Reveal Viewer in Finder** helps locate it. Turn its switch on only if you want optional global shortcut capture. Eject the installer disk image first.
3. Return to the guide, choose **Check Permission**, then **Enable Capture** when macOS reports permission granted. Turn **Control** on in the focused session. If the OS asks to restart the app, follow that prompt.

The guide checks permission without repeatedly prompting; only your explicit request can trigger a system prompt. An ad-hoc signed update may need a fresh grant or removal/re-addition of the exact updated Viewer entry. If you skip this, ordinary Control and **Send App Switch to Remote (no permission needed)** still work.

The **Displays** toolbar button lists monitors reported by the host. Select a different display, or confirm a supported Retina scale / virtual-display change. These controls affect the remote host. Support depends on the platform and advertised host capabilities: Linux allows resize/removal only for a virtual output created in this session, Windows virtual displays require an already-enabled driver, and macOS physical displays can use only reported modes. Switch away before removing a virtual display. Display operations release Control; enable it again after verifying the selected display. If a switch cannot be confirmed, Control remains off until you select a display successfully or reconnect.

File/folder sending is Mac-to-host only; nested folders and empty directories are retained. Hidden descendants, symlinks and special entries are excluded. Cancel stops further sends; accepted files may remain. Remote audio is experimental: receive-only stereo SDP, request safety and native control states were tested offline, but audible playback and live renegotiation have not yet been verified. Unsupported audio is disabled for that session. Clipboard sync and reverse downloads remain unsupported. Multi-host windows and the new display controls have passed synthetic tests, not simultaneous live physical-host or live display-change testing.

## Frame rate

Choose **Devices → Stream settings → Frame rate → Automatic** to match the remote display and the Mac screen showing that session. In Maxxing, the viewer picks a supported tier (30, 60, 90 or 120 fps) using the lower refresh rate. Missing refresh information defaults to 60 Hz. The limit follows the window between Mac screens and updates when you switch remote displays. Data Saver stays capped at 30 fps and 3 Mbps. If the sender does not confirm an automatic rate change, automatic requests pause; choose a mode again, switch displays, or reconnect to retry.

Automatic is the default when you have never saved a limit. Previously saved 30, 60, 90 and 120 fps ceilings stay in place. Manual ceilings use the remote display's supported tier even if the local screen is slower. Select a different setting before connecting. **Settings → Show performance details** shows the requested target, frames encoded by the host, decoded frames and actual presentations. These rates can differ with desktop motion, network conditions and hardware.

## Remote sound and stream mode

Use the speaker button to request sound from the connected host. Every new connection starts muted and has no negotiated audio track. Unmuting requests the upstream receive-only audio endpoint. Muting again silences local playback for that window; it does not stop the host’s negotiated audio transport. No microphone is opened. Use the Mode button to switch between Maxxing and Data Saver while connected; the selection is saved only after the sender acknowledges the update. Data Saver requests up to 30 fps and a 3 Mbps video cap; Maxxing uses your frame-rate choice and requests automatic bitrate. Neither changes the remote desktop resolution. The mode menu releases Control; re-enable Control afterwards. Live monitor changes and sound/stream updates are serialized to avoid conflicting requests.

## Build from source

The source for this release, including build scripts, is the [matching source tag](https://github.com/kaansey/tailremote-viewer/tree/v0.7.9).

Install Apple's Command Line Tools if needed:

```sh
xcode-select --install
```

Clone the repo and build the native arm64 app:

```sh
git clone https://github.com/kaansey/tailremote-viewer.git
cd tailremote-viewer
git checkout v0.7.9
bash build.sh
open "TailRemote Viewer.app"
```

The build pins the WebRTC M158 framework (release 158.0.0) and Sparkle 2.11.1 by SHA-256 from their official releases. It embeds only the pinned public update-verification key; building from source does not require the private signing key. The compiler targets arm64 macOS 14.0. You can use an existing Apple-issued code signing identity with `VIEWER_SIGN_IDENTITY`; by default the build is signed ad hoc. The script does not add certificates or grant permissions.

To run offline regression fixtures (no remote session, no user files):

```sh
bash Tests/check.sh
```

## Privacy and security

- Only user-selected, full Tailscale HTTPS hostnames are supported; no public relay server is provided.
- User-started discovery makes only bounded, read-only `/api/device`, `/api/status` and `/api/peers` requests. Candidates must resolve to Tailscale IPs, pass normal TLS hostname validation, respond as TailRemote, and report a supported OS. New tailnet bootstrap addresses require explicit confirmation. No raw Tailscale inventory, subnet scanning, login credentials, redirects or public endpoints are used.
- Uses ordinary macOS HTTPS certificate validation, refuses HTTP redirects and verifies remote ICE candidate routes against the selected host's resolved Tailscale addresses.
- Saved devices and settings remain on your Mac in Application Support and preferences. No configured devices are included in the download.
- No local screen capture is required for basic viewing; remote screens are supplied by your TailRemote host. Global shortcut capture is optional.
- No telemetry service or cloud account is introduced by this viewer.

This is a prototype; test with non-sensitive sessions before depending on it. If you discover a security issue, report it privately to the maintainer; do not include sensitive session details or credentials in a public issue.

For maintainers: [release instructions](RELEASE.md).

## Credits and license

Released under the [GNU Affero General Public License v3.0](LICENSE). The viewer uses and adapts code/protocol references from [LewisOrton/tailremote v2.4.0](https://github.com/LewisOrton/tailremote/tree/v2.4.0) and bundles the BSD-licensed [stasel/WebRTC M158 framework](https://github.com/stasel/WebRTC/releases/tag/158.0.0). See [third-party notices and corresponding source](THIRD_PARTY_NOTICES.md).

Thanks to the TailRemote and WebRTC contributors. This project is unofficial and has no affiliation with TailRemote or Tailscale.
