#!/bin/bash
# Builds "Reminders MCP.app" (universal: Apple silicon + Intel) and a zip of it.
#
#   scripts/build-app.sh            # ad-hoc signed (fine for your own Mac)
#   SIGN_IDENTITY="Developer ID Application: …" scripts/build-app.sh
#
# Output: build/Reminders MCP.app and build/Reminders-MCP.zip
set -euo pipefail

cd "$(dirname "$0")/.."
APP_NAME="Reminders MCP"
BUNDLE_ID="io.github.maxrankl.reminders-mcp"
AGENT_PLIST="io.github.maxrankl.reminders-mcp.agent.plist"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

# Build each architecture separately and merge with lipo (the multi-arch "--arch a --arch b"
# mode uses a different build system that rejects per-target Swift language modes).
BINARIES=()
for ARCH in arm64 x86_64; do
    TRIPLE="${ARCH}-apple-macosx13.0"
    # shellcheck disable=SC2086  # SWIFT_BUILD_FLAGS is a list of flags (CI: --force-resolved-versions)
    swift build -c release ${SWIFT_BUILD_FLAGS:-} --triple "$TRIPLE"
    BINARIES+=("$(swift build -c release ${SWIFT_BUILD_FLAGS:-} --triple "$TRIPLE" --show-bin-path)/reminders-mcp")
done
mkdir -p build
lipo -create "${BINARIES[@]}" -output build/reminders-mcp
lipo -info build/reminders-mcp

APP="build/${APP_NAME}.app"
rm -rf "$APP" build/Reminders-MCP.zip
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Library/LaunchAgents" "$APP/Contents/Resources"

cp build/reminders-mcp "$APP/Contents/MacOS/reminders-mcp"
cp Support/Info.plist "$APP/Contents/Info.plist"
cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# License texts must ship with the binary (MIT for this project, Apache 2.0/MIT notices for dependencies).
cp LICENSE THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"
cp Support/LaunchAgent.plist "$APP/Contents/Library/LaunchAgents/$AGENT_PLIST"
printf 'APPL????' > "$APP/Contents/PkgInfo"

SIGN_ARGS=(--force --sign "$SIGN_IDENTITY" --identifier "$BUNDLE_ID")
if [ "$SIGN_IDENTITY" != "-" ]; then
    # Developer ID: hardened runtime (required for notarization) plus the one resource-access
    # entitlement EventKit needs under it. See Support/RemindersMCP.entitlements.
    SIGN_ARGS+=(--options runtime --timestamp --entitlements Support/RemindersMCP.entitlements)
fi
codesign "${SIGN_ARGS[@]}" "$APP"
codesign --verify --strict --verbose=2 "$APP"
plutil -lint "$APP/Contents/Info.plist" "$APP/Contents/Library/LaunchAgents/$AGENT_PLIST"

ditto -c -k --keepParent "$APP" build/Reminders-MCP.zip
(cd build && shasum -a 256 Reminders-MCP.zip > Reminders-MCP.zip.sha256)
cat build/Reminders-MCP.zip.sha256
echo "Built $APP and build/Reminders-MCP.zip"
