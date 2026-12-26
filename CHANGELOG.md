# Changelog

## v0.7.9

- Recognize the host’s verified `sameDevice` flag. This Mac and This Mac · In use are shown separately in saved devices, detail and menu bar; self-view is disabled before any offer. Existing incoming sessions are not interrupted. Discovery identifies the local device rather than proposing a new remote connection.
- Explain official self-view, reverse-control and locked offer conflicts without displaying arbitrary remote error text or switching direction. Newer status supersedes stale busy/locked detail, and resolved availability conflicts no longer remain as old red errors. Manual Refresh clears the previous attempt for that device; unrelated failures remain visible until retry/refresh.
- No changes to host settings, connections, private Tailnet routing, Control preferences or signed updates. Offline native fixtures cover strict same-device metadata, real mocked HTTPS responses, status transitions and action gating.

## v0.7.8

- Native menu bar for saved devices, shared availability badges, explicit quick connection or existing session focus, refresh, main window, updates and Quit. The optional keep-running preference defaults off; closing the hub does not connect to any remote host. The menu and Devices hub share one bounded, validated status monitor; an explicit refresh may finish one round after menu dismissal but idle hidden polling stops. Closing a remote window still disconnects it; switching into the menu releases held Control. A failed menu connection returns to the affected device instead of disappearing into a hidden hub. Native menu actions, close/reopen, stale/locked/busy target gating, update/quit and persistence were tested offline. No live throughput or new host setup was tested.

## v0.7.7

- TailRemote 2.5 compatibility: discovery follows an explicitly incomplete peer-cache reply on the same verified seed up to twice, with short backoff and the existing search deadline, candidate limits, TLS and private-route checks. Results are deduplicated and individually verified; older hosts remain compatible.
- Locked host state is shown in Devices and discovery. Connecting to a known locked host is blocked; an offer conflict or terminal message on the current reliable channel safely releases Control and ends the session. A replaced session or changed connection direction also closes safely. No remote unlock, credentials or automatic reconnect.
- Video settings, native decoding, trusted ICE routes and existing signed-update policy are unchanged. TailRemote 2.5 host scaling and clock improvements require no viewer change. Real throughput and HDR remain unverified.

## v0.7.6

- **Automatic FPS** selects a 30, 60, 90 or 120 fps target using both the Mac screen and the remote display. It follows the session window when you move it between screens. Existing explicit limits are preserved. Devices with no saved limit use Automatic.
- **Display switching** now sends the new monitor's FPS in the switch request and updates the target on confirmation. Data Saver keeps its 30 fps and 3 Mbps limits. Switching back to Maxxing uses the current display and your frame-rate choice.
- Opening Devices no longer requires a Metal device. A session requires available Metal video output (including its command queue).
- An unconfirmed automatic FPS request pauses further automatic FPS mutations until an explicit confirmed mode/display action or reconnect. Audio enable and stream changes are serialized; local mute stays available.
- Regression coverage includes frame-rate selection, preferences, mode changes, display-switch failures and window moves with simulated displays. Actual high-refresh playback and physical monitor switching need live hardware verification.

## v0.7.5

- **Saved Devices status:** compact color-and-text badges for Available, In use, Checking, Unreachable and Not checked, plus locally known session phases. The sidebar refreshes saved private HTTPS hosts while the Devices hub is foreground, focused and visible, with a manual refresh button. At most six saved endpoints per round, three concurrent and an 18-second deadline; rounds repeat roughly 30 seconds after completing and rotate through longer device lists. Active viewer sessions are excluded. Stale, canceled and edited-address results cannot supersede newer rows. A failed verification means Unreachable, not proof the computer is off.
- Read-only metadata uses the existing strict service identity, Tailscale DNS and standard TLS checks. No discovery scans, peer traversal, credentials, redirects or session/control requests are added to polling.
- Current app version is shown from the installed bundle in the Devices footer. Native dark/light/compact layouts, status state transitions, cancellation, timeout, bounded rotation, wrong service/redirect/public-DNS rejection, updater settings and full regression suite tested offline. No live host was contacted during these tests.

## v0.7.4

- Native Sparkle software update menu and settings panel. Separate opt-in automatic checks and verified update installation on normal quit; both default off. No automatic restart, no update check during remote sessions/transfers, and no new connection while an interactive update flow is in progress. Restart is explicit.
- Sparkle 2.11.1 pin and license, signed appcast bound to the exact viewer ID, signed archives verified before extraction, no package or delta updates, strict newer build and repository release-asset policy. The release embeds the owner’s dedicated pinned public key; the archive and feed are signed and checked by the release build.
- Disposable ad-hoc Sparkle v1→v2 installed and relaunched preserving preferences; changed archive, incorrect signature, changed/forged feed, wrong feed/payload bundle ID and downgrade rejected. Automatic update installed only after normal quit without relaunch. Native app offline settings/menu, active-session veto and full regression suite passed. The public end-to-end update route and actual installed viewer update require a later release to exercise; Gatekeeper/Accessibility behavior is not guaranteed by Sparkle signing.

## v0.7.3

- **Native Add Device discovery:** user-started, bounded read-only metadata search using saved/explicitly confirmed TailRemote hosts, their same-tailnet peers, and advertised nearby TailRemote services. Verified results show the host-provided name, independently checked OS, online status and whether already saved. Nearby advertisements outside the known tailnet require explicit HTTPS address confirmation. Manual entry remains available, including offline devices. Nothing is connected, woken, or controlled automatically.
- Security checks reject direct HTTP, IP literals, public or mismatched DNS/URL hints, unrelated peer suffixes, invalid service/OS metadata, redirects, credentials and oversized results. Discovery respects Tailscale DNS and standard TLS verification. The Mac candidate uses the same discovery client and policy previously verified with two TailRemote hosts on the iOS development path. Offline native Mac picker states, synthetic dark/light/compact layouts, policy and the existing full regression suite passed. No live desktop session or remote input was started during this Mac test.

- **Dual-stack pinned ICE correction:** TailRemote may advertise both Tailscale IPv4 and IPv6 host candidates while MagicDNS resolves only one. The viewer now retains only valid UDP host candidates matching the selected host’s exact DNS-resolved route(s), canonicalizes equivalent IPv6 spellings, and rewrites media/RTCP defaults only to a retained pin on the announced port. Malformed, public/LAN, relay/TCP/mDNS, related-address/default/port injection and unmatched-only answers remain rejected; nominated peer verification also uses the canonical pinned address. Native Receiver and standalone synthetic SDP tests passed with dual-stack, single-stack, bundled data/audio and disabled media fixtures. This change has not yet been verified through a live physical-host session.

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
