#!/bin/bash
# Builds build/Sections Probe 3.app (Apple silicon).
#   macOS: needs the Xcode command line tools. Linux: needs clang, lld-18 and rcodesign
#   (cargo install apple-codesign).
set -euo pipefail
cd "$(dirname "$0")"
OUT=build; rm -rf "$OUT"; mkdir -p "$OUT/stubs"
FRAMEWORKS=(CoreFoundation Foundation AppKit EventKit ServiceManagement)
for s in main ProbeCore; do
    clang -target arm64-apple-macos13.0 -nostdlibinc -Wall -Werror -Wno-objc-root-class -fblocks -fno-objc-arc \
        -fobjc-exceptions -O1 -c src/$s.m -o "$OUT/$s.o"
done
if [ "$(uname)" = Darwin ]; then
    LINK=(); for f in "${FRAMEWORKS[@]}"; do LINK+=(-framework "$f"); done
    clang -arch arm64 -mmacosx-version-min=13.0 -o "$OUT/sections-probe" "$OUT"/*.o "${LINK[@]}" -lobjc
else
    stub() { # name, install path: an empty stub, so the library is loaded and symbols are bound by name at launch
        printf -- "--- !tapi-tbd\ntbd-version: 4\ntargets: [ arm64-macos ]\ninstall-name: '%s'\n...\n" "$2" > "$OUT/stubs/$1.tbd"
    }
    stub System /usr/lib/libSystem.B.dylib
    stub objc /usr/lib/libobjc.A.dylib
    for f in "${FRAMEWORKS[@]}"; do
        case $f in Foundation|AppKit) v=C;; *) v=A;; esac
        stub "$f" "/System/Library/Frameworks/$f.framework/Versions/$v/$f"
    done
    ld64.lld-18 -arch arm64 -platform_version macos 13.0 26.0 -undefined dynamic_lookup -fixup_chains \
        -o "$OUT/sections-probe" "$OUT"/*.o "$OUT"/stubs/*.tbd
fi
APP="$OUT/Sections Probe 3.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Library/LaunchAgents"
cp "$OUT/sections-probe" "$APP/Contents/MacOS/"
cp Support/Info.plist "$APP/Contents/"
cp Support/LaunchAgent.plist "$APP/Contents/Library/LaunchAgents/io.github.maxrankl.reminders-sections-probe-3.agent.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
# Ad-hoc signature, no entitlements, like the release builds of Reminders MCP.
if [ "$(uname)" = Darwin ]; then
    codesign --force --sign - --identifier io.github.maxrankl.reminders-sections-probe-3 "$APP"
    codesign --verify --strict --verbose=2 "$APP"
else
    "${RCODESIGN:-rcodesign}" sign "$APP"
fi
