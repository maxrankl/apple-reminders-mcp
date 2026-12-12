# Releasing

Releases are built and published by GitHub Actions when a `v*` tag is pushed.

1. Pick the new version (for example `0.2.0`) and update it in both places:
   - `Sources/RemindersCore/AppIdentity.swift` (`version`)
   - `Support/Info.plist` (`CFBundleShortVersionString`, and increase `CFBundleVersion`)
2. In `CHANGELOG.md`, rename the *Unreleased* section to `## [0.2.0]`, add a new empty *Unreleased* section above it, and update the compare links at the bottom.
3. Merge these changes to `main` and wait for CI to pass.
4. Tag and push:

   ```sh
   git tag -a v0.2.0 -m "Reminders MCP 0.2.0"
   git push origin v0.2.0
   ```

The CI workflow then runs the Linux and macOS jobs, and the `release` job:

- fails if the tag doesn't match `AppIdentity.version` and `CFBundleShortVersionString`;
- creates the GitHub release with the notes from the matching `CHANGELOG.md` section plus install instructions;
- attaches the installer disk image `Reminders-MCP.dmg` (built by `scripts/build-dmg.sh`), `Reminders-MCP.zip`, and a `.sha256` file for each.

The disk image's background comes from `Support/dmg-background.png` and `@2x.png`; re-render them with `scripts/render-dmg-background.py` if the text or layout changes. Arranging the window uses Finder scripting; if a runner doesn't allow it, the build prints a warning and the image still works, just without the background layout.

Tags with a suffix such as `v0.2.0-beta.1` are published as pre-releases (the version check still compares against the full `0.2.0-beta.1`).

The app is ad-hoc signed and not notarized. To ship a notarized build later, build with `SIGN_IDENTITY="Developer ID Application: …"` (the disk image is then signed too) and notarize the disk image and the zip with `xcrun notarytool`; that needs a paid Apple Developer account.
