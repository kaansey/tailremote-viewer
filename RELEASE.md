# Releasing TailRemote Viewer

## Release checklist

Every published app update must keep the README's **Latest downloadable version**, version-specific download links and changelog in sync with the actual available release.

1. Bump the bundle version and document user-visible changes and any testing limits.
2. Build from the release source, run the regression fixtures (including discovery and strict DNS-pinned ICE policy tests), and verify the app signature and archive contents.
3. Produce the versioned Apple Silicon ZIP and SHA-256 checksum, then package that exact ZIP as a drag-to-Applications DMG and its own checksum. Publish all versioned assets from the matching source tag.
4. For v0.7.4 and later, establish the owner's one-time pinned public key and encrypted backup first (see [Updates/README.md](Updates/README.md)). From the verified full arm64 ZIP, run `bash Updates/sign-release.sh /absolute/path/to/TailRemote-Viewer-<version>-macOS-arm64.zip /absolute/output/directory`. The script validates exact bundle ID, version, architecture, signature, pinned Sparkle and security keys; signs the archive and appcast with the owner’s Keychain key; verifies both signatures. Never sign with a test key, publish a private key, or serve unsigned metadata. Do not modify the signed feed after signing.
5. Upload ZIP, DMG, checksums **and signed `appcast.xml`** to the draft versioned release. Verify all bytes/signatures. Publish as latest only with the verified feed attached. Confirm anonymous HTTPS `https://github.com/kaansey/tailremote-viewer/releases/latest/download/appcast.xml` returns the correct signed XML and archive, then update README version/download links and release changelog. Do not claim Developer ID notarization or guaranteed TCC persistence.

Build from a clean checkout of the intended release commit. Keep production bundle identity and the public default of view-only sessions. Publish only source, sanitized assets and the versioned ZIP and DMG checksums. Do not include real devices, private endpoints, preferences, or test logs.

## Build the DMG installer

From this checkout, supply the already verified release ZIP and its matching published SHA-256 file. This packages the original app without rebuilding or re-signing it.

```sh
bash Packaging/build-dmg.sh \
  /path/to/TailRemote-Viewer-0.7.9-macOS-arm64.zip \
  /path/to/TailRemote-Viewer-0.7.9-macOS-arm64.sha256 \
  /path/to/output
```

Requirements: macOS, Apple Command Line Tools (Swift), Python 3.9+, and network access to PyPI. The script creates an isolated temporary virtual environment and installs hash-pinned build-only dependencies; no background service or global tool installation. It verifies the ZIP checksum and signature, creates a Finder layout with the Applications shortcut and START HERE instructions, mounts read-only, verifies the application file bytes, modes, symlinks, signature and Finder icon positions, and generates the DMG checksum. It does not install or run the viewer or modify Gatekeeper. DMG filesystem metadata (timestamps, identifiers) can make archive bytes differ when repackaging; the app payload must match exactly.

For a packaging-only addition to an existing release, preserve its tag and prior assets. The v0.7.1 DMG packaging source is in main after the original release tag; the app itself is still from the original tag and ZIP. Publish the new DMG and `.dmg.sha256`, verify both by anonymous HTTPS download, and update the README only after the assets are available.

See [CHANGELOG.md](CHANGELOG.md) for release behavior, benchmark results and limitations.
