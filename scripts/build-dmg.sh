#!/bin/bash
# Builds the installer disk image build/Reminders-MCP.dmg from build/Reminders MCP.app
# (run scripts/build-app.sh first). Uses only tools that ship with macOS: hdiutil, tiffutil,
# osascript (Finder) and codesign.
#
# The image shows the app and an Applications shortcut on a background that says to drag
# one onto the other. Arranging the window needs Finder scripting; where that isn't allowed
# (some CI runners), the image is still built, just without the arranged window.
set -euo pipefail

cd "$(dirname "$0")/.."
APP_NAME="Reminders MCP"
VOLUME_NAME="Reminders MCP"
APP="build/${APP_NAME}.app"
DMG="build/Reminders-MCP.dmg"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

[ -d "$APP" ] || { echo "error: $APP not found; run scripts/build-app.sh first" >&2; exit 1; }

STAGING="$(mktemp -d)"
RW_DMG="$(mktemp -u).dmg"
MOUNT_DIR=""
cleanup() {
    if [ -n "$MOUNT_DIR" ] && [ -d "$MOUNT_DIR" ]; then hdiutil detach "$MOUNT_DIR" -force -quiet || true; fi
    rm -rf "$STAGING" "$RW_DMG"
}
trap cleanup EXIT

# 1. Contents: the app, a link to /Applications and the (hidden) background picture.
ditto "$APP" "$STAGING/${APP_NAME}.app"
ln -s /Applications "$STAGING/Applications"
mkdir "$STAGING/.background"
# One TIFF with both resolutions, so the background is sharp on Retina screens.
tiffutil -cathidpicheck Support/dmg-background.png Support/dmg-background@2x.png \
    -out "$STAGING/.background/background.tiff"

# 2. A writable image to arrange the window in.
SIZE_MB=$(( $(du -sm "$STAGING" | cut -f1) + 20 ))
hdiutil create -quiet -srcfolder "$STAGING" -volname "$VOLUME_NAME" -fs HFS+ \
    -format UDRW -size "${SIZE_MB}m" "$RW_DMG"
MOUNT_DIR="$(hdiutil attach "$RW_DMG" -readwrite -noverify -noautoopen -nobrowse \
    | awk -F'\t' '/\/Volumes\// { print $NF; exit }')"
echo "Mounted at $MOUNT_DIR"

# 3. Window layout through Finder, with a time limit (Finder scripting can hang without
#    permission). Icon positions match scripts/render-dmg-background.py.
DISK_NAME="$(basename "$MOUNT_DIR")"
LAYOUT_SCRIPT=$(cat <<APPLESCRIPT
tell application "Finder"
    tell disk "$DISK_NAME"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 120, 840, 548}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 112
        set text size of viewOptions to 13
        set background picture of viewOptions to file ".background:background.tiff"
        set position of item "${APP_NAME}.app" of container window to {160, 190}
        set position of item "Applications" of container window to {480, 190}
        update without registering applications
        delay 1
        close
    end tell
end tell
APPLESCRIPT
)
if perl -e 'alarm shift; exec @ARGV' 60 osascript -e "$LAYOUT_SCRIPT"; then
    echo "Arranged the installer window."
else
    echo "warning: Finder could not arrange the window (no automation permission?)." \
        "The disk image still contains the app and the Applications shortcut." >&2
fi
chmod -Rf go-w "$MOUNT_DIR" || true
sync
hdiutil detach "$MOUNT_DIR" -quiet || hdiutil detach "$MOUNT_DIR" -force -quiet
MOUNT_DIR=""

# 4. Compressed, read-only final image.
rm -f "$DMG"
hdiutil convert -quiet "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$DMG"
if [ "$SIGN_IDENTITY" != "-" ]; then
    codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG"
fi
hdiutil verify -quiet "$DMG"
(cd build && shasum -a 256 Reminders-MCP.dmg > Reminders-MCP.dmg.sha256)
cat build/Reminders-MCP.dmg.sha256
echo "Built $DMG"
