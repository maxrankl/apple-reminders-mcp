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

swift build -c release --arch arm64 --arch x86_64
BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"

APP="build/${APP_NAME}.app"
rm -rf "$APP" build/Reminders-MCP.zip
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Library/LaunchAgents" "$APP/Contents/Resources"

cp "$BIN_DIR/reminders-mcp" "$APP/Contents/MacOS/reminders-mcp"
cp Support/Info.plist "$APP/Contents/Info.plist"
cp Support/LaunchAgent.plist "$APP/Contents/Library/LaunchAgents/$AGENT_PLIST"
printf 'APPL????' > "$APP/Contents/PkgInfo"

SIGN_ARGS=(--force --sign "$SIGN_IDENTITY" --identifier "$BUNDLE_ID")
if [ "$SIGN_IDENTITY" != "-" ]; then
    SIGN_ARGS+=(--options runtime --timestamp)
fi
codesign "${SIGN_ARGS[@]}" "$APP"
codesign --verify --strict --verbose=2 "$APP"
plutil -lint "$APP/Contents/Info.plist" "$APP/Contents/Library/LaunchAgents/$AGENT_PLIST"

ditto -c -k --keepParent "$APP" build/Reminders-MCP.zip
echo "Built $APP and build/Reminders-MCP.zip"
