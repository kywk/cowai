#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=${COWWAI_VERSION:-0.1}
if [[ ! "$version" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]]; then
    echo "Expected a numeric app version, got $version" >&2
    exit 1
fi
swift build -c release --product cowwai
bin=$(swift build -c release --show-bin-path)
app="$PWD/.build/cowwai.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 644 Resources/cowwai.icns "$app/Contents/Resources/cowwai.icns"
install -m 755 "$bin/cowwai" "$app/Contents/MacOS/cowwai"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.cowwai.WindowManager</string>
<key>CFBundleExecutable</key><string>cowwai</string>
<key>CFBundleIconFile</key><string>cowwai.icns</string>
<key>CFBundleName</key><string>cowwai</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$app"
printf '%s\n' "$app"
