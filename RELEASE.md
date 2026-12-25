# Releasing TailRemote Viewer

## Release checklist

Every published app update must keep this README's **Latest downloadable version**, version-specific download links and changelog in sync with the actual available release.

1. Bump the bundle version and document user-visible changes and any testing limits.
2. Build from the release source, run the regression fixtures, and verify the app signature and archive contents.
3. Produce the versioned Apple Silicon ZIP and SHA-256 checksum. Publish the release from the matching source tag.
4. Verify the public download URL and checksum, then confirm the README points to the exact latest available asset.

Build from a clean checkout of the intended release commit. Keep production bundle identity and the public default of view-only sessions. Publish only source, sanitized assets and the versioned signed ZIP/checksum. Do not include real devices, private endpoints, preferences, or test logs.

See [CHANGELOG.md](CHANGELOG.md) for release behavior, benchmark results and limitations.
