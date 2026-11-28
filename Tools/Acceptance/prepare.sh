#!/bin/bash
set -euo pipefail

if [[ $# != 1 ]]; then
    printf 'Usage: %s /path/to/built/cowai.app\n' "$0" >&2
    exit 64
fi
if [[ "$1" == --help ]]; then
    printf 'Usage: %s /path/to/built/cowai.app\n' "$0"
    exit 0
fi

tool_dir=$(cd "$(dirname "$0")" && pwd -P)
source_app=$(cd "$1" && pwd -P)
source_plist="$source_app/Contents/Info.plist"
cowai_id=local.kawai.WindowManager
acceptance_id="$cowai_id.Acceptance"
if [[ ! -x "$source_app/Contents/MacOS/cowai" ]] ||
   [[ $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$source_plist") != "$cowai_id" ]]; then
    printf 'Expected a cowai.app produced by scripts/build-app.sh\n' >&2
    exit 64
fi

temp_dir=${TMPDIR:-/tmp}
build=$(mktemp -d "${temp_dir%/}/cowai-acceptance-build.XXXXXX")
trap 'rm -rf -- "$build"' EXIT
target="$(uname -m)-apple-macosx13.0"
cache="${SWIFT_MODULE_CACHE_PATH:-$build/module-cache}"
xcrun swiftc -target "$target" -module-cache-path "$cache" -o "$build/cowai-acceptance" \
    "$tool_dir/Acceptance.swift" "$tool_dir/CowaiMenu.swift" "$tool_dir/NativeGUI.swift" "$tool_dir/SafariFixtures.swift"

companion="$build/Companion.app"
mkdir -p "$companion/Contents/MacOS"
xcrun swiftc -target "$target" -module-cache-path "$cache" -parse-as-library \
    "$tool_dir/Companion.swift" -o "$companion/Contents/MacOS/Companion"
cat > "$companion/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$acceptance_id.Companion</string>
<key>CFBundleExecutable</key><string>Companion</string>
<key>CFBundleName</key><string>cowai Acceptance Companion</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST

test_app="$build/cowai Acceptance.app"
ditto "$source_app" "$test_app"
plutil -replace CFBundleIdentifier -string "$acceptance_id" "$test_app/Contents/Info.plist"
codesign --force --sign - "$test_app"
codesign --force --sign - "$companion"
if [[ "$cache" == "$build/module-cache" ]]; then rm -rf -- "$cache"; fi

trap - EXIT
printf 'Prepared cowai app: %s\nRun from the trusted desktop terminal:\n%q\n' "$test_app" "$build/cowai-acceptance"
