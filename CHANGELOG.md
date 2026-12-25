# Changelog

## v0.7.2

- **Guided optional Command–Tab capture:** native permission help sheet displays the exact app path, reads macOS authorization status, offers explicit one-time request, Settings and Reveal in Finder controls, and lets the user enable capture after approval. Basic input still needs no permission. Never automatically grant permission, ask repeatedly on startup, or silently re-arm Control. An ad-hoc signed update may require a new grant. The permission workflow passed synthetic UI/authorization tests; physical Command–Tab capture on this build requires testing after a user grants permission.
- **Display controls:** switch the current remote session's monitor, confirm host-supported Retina mode changes and virtual-display creation/removal. Existing Linux compositor/headless outputs are not resized or deleted by the viewer; only Linux virtual displays added in the current session may be managed. Windows virtual creation requires host support and an enabled driver, and Windows does not expose Retina controls. macOS physical displays use only supported modes. Revalidate host state before a mutation, isolate stale sessions, release Control during display operations and prevent re-arming after an unconfirmed display switch. Native toolbar, popup, confirmation, mocked API payload, cancellation and error paths passed offline tests; no live host display was changed in these tests.
- **Remote sound (experimental):** per-session speaker control starts muted, explicitly requests a receive-only stereo audio offer on first unmute, and mutes local remote playback without opening a microphone. The native output-only audio adapter, actual SDK SDP construction, request serialization, unsupported answer rejection and per-window states passed offline checks. Actual audible host playback and live renegotiation remain unverified.
- **Maxxing and Data Saver:** saved per host, supported by initial offers and the upstream session stream update endpoint. Data Saver requests up to 30 fps and 3 Mbps video; Maxxing restores the saved frame-rate ceiling within the active display's reported limit and requests automatic bitrate. Desktop resolution is unchanged. Mode request construction and settings/UI fixtures passed; live bitrate/refresh changes remain unverified.
- Added mutual exclusion for display/sound/stream operations, refreshed active display's refresh limit before stream changes and verified compact toolbar hit targets in the combined app.
- New versioned drag-to-Applications DMG and ZIP from the same signed app. The installer remains ad-hoc signed, not Apple-notarized.

## v0.7.1

- **Installer packaging:** added a standard drag-to-Applications macOS disk image and separate SHA-256 checksum, using the same byte-identical app and ad-hoc signature as the existing v0.7.1 ZIP. Includes first-launch guidance; no application code/version or permission changes. The ZIP remains available.
- Optional **Start sessions with Control on** setting. Fresh installs remain view-only by default. When enabled explicitly, a deliberately opened, foreground session arms after the first video presentation and ready input acknowledgment. Returning to an existing window never re-arms it.
- Reduce input backpressure by coalescing stale movement and combining compatible scroll deltas; preserve ordered click/key edges, scroll distance and focus isolation.
- Synthetic frozen-channel tests reduced admitted drag payload for 1,000 moves from 10,022 bytes to 32 bytes and scroll payload from 15,001 bytes to 15 bytes. These are queue-pressure tests, not predictions of real network latency.
- Four alternating A/B sessions on a single TailRemote WebRTC host found essentially identical clean-link median software release-completion timing (123.63 ms baseline, 123.71 ms candidate); no meaningful clean-link gain. With a deliberately emulated 960 ms application-side send pause and requested 4 ms drain interval, the measured median fell from 1,506.93 ms to 129.01 ms; staged drag payload fell from 2,411 to 21 bytes (242 to 3 messages) and wheel payload from 3,600 to 15 bytes (240 to 1 message). Recorded final positions and net scroll were preserved. The candidate coalesces stale intermediate positions under backpressure. These are software timing measurements under controlled, simulated queue pressure, **not** physical click-to-display latency or proof of the same speedup on congested Wi-Fi.
- Existing offline window, input, settings, transfer and shortcut tests remain available.

## v0.7.0

- Keep distinct remote devices open in independent native windows, with a persistent Devices hub.
- Focus and explicit Control On status prevent input from leaking between sessions.
- Polished toolbar with visible connection/control status, fullscreen, settings and file sending.
- Includes prior native file/folder upload and shortcut permission improvements.
- Multi-host behavior has been tested with synthetic sessions; simultaneous live host operation is not yet verified.

## Testing and current limits

Offline regression fixtures cover packet routing and input backpressure, the opt-in initial Control safety path, focus isolation, independent session lifetimes and file transfers, settings persistence and toolbar layouts. The previous single-host build was tested with live HEVC video and a synthetic upload to a Linux TailRemote v2.4.0 host. Multi-host operation in this release has been verified with synthetic independent sessions; simultaneous live connections to multiple physical hosts have not yet been verified. Remote audio remains experimental; clipboard synchronization and reverse file downloads are not implemented. The display controls and new permission setup flow have synthetic fixture coverage; actual host monitor changes and physical Command–Tab capture remain unverified for v0.7.2.
