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
- attaches `Reminders-MCP.zip` and `Reminders-MCP.zip.sha256`.

Tags with a suffix such as `v0.2.0-beta.1` are published as pre-releases (the version check still compares against the full `0.2.0-beta.1`).

The app is ad-hoc signed and not notarized. To ship a notarized build later, build with `SIGN_IDENTITY="Developer ID Application: …"` and notarize the zip with `xcrun notarytool`; that needs a paid Apple Developer account.
