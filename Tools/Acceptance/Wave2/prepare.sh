#!/bin/bash
set -euo pipefail

usage() { printf 'Usage: %s /path/to/built/Cowwai.app\n' "$0"; }
if [[ $# == 1 && "$1" == --help ]]; then usage; exit 0; fi
if [[ $# != 1 || ! -d "$1" ]]; then usage >&2; exit 64; fi

wave=$(cd "$(dirname "$0")" && pwd -P)
shared=$(dirname "$wave")
spaces="$shared/../../Sources/CowwaiSpaces"
source_app=$(cd "$1" && pwd -P)
app_id=local.cowwai.WindowManager
wave_id="$app_id.Acceptance.Wave2"
if [[ ! -x "$source_app/Contents/MacOS/cowwai" ]] ||
   [[ $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$source_app/Contents/Info.plist") != "$app_id" ]]; then
    printf 'Expected the app built by scripts/build-app.sh\n' >&2
    exit 64
fi

build=$(mktemp -d "${TMPDIR:-/tmp}/cowwai-wave2.XXXXXX")
trap 'rm -rf -- "$build"' EXIT
target="$(uname -m)-apple-macosx13.0"
cache="${SWIFT_MODULE_CACHE_PATH:-$build/module-cache}"
xcrun swiftc -target "$target" -module-cache-path "$cache" -o "$build/cowwai-wave2" \
    "$wave"/{Wave2,Desktops,Drag}.swift "$shared"/{NativeGUI,CowwaiMenu,SafariFixtures}.swift \
    "$spaces"/{SpaceSnapshot,SkyLightSpaceReader,SpaceObserver}.swift

companion="$build/Companion.app"
mkdir -p "$companion/Contents/MacOS"
xcrun swiftc -target "$target" -module-cache-path "$cache" -parse-as-library \
    "$shared/Companion.swift" -o "$companion/Contents/MacOS/Companion"
cat > "$companion/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$wave_id.Companion</string>
<key>CFBundleExecutable</key><string>Companion</string>
<key>CFBundleName</key><string>cowwai Wave 2 Companion</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST

test_app="$build/cowwai Wave 2.app"
ditto "$source_app" "$test_app"
plutil -replace CFBundleIdentifier -string "$wave_id" "$test_app/Contents/Info.plist"
for app in "$test_app" "$companion"; do
    codesign --force --sign - "$app"
    codesign --verify --strict "$app"
done
if [[ "$cache" == "$build/module-cache" ]]; then rm -rf -- "$cache"; fi

trap - EXIT
printf 'Prepared cowwai app: %s\nAfter the GUI lease, run from a trusted terminal:\n' "$test_app"
printf '%q --gui-lease a4\n%q --gui-lease a5\n' "$build/cowwai-wave2" "$build/cowwai-wave2"
