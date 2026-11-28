#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product cowai
bin=$(swift build -c release --show-bin-path)
app="$PWD/.build/cowai.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 644 Resources/cowai.icns "$app/Contents/Resources/cowai.icns"
install -m 755 "$bin/cowai" "$app/Contents/MacOS/cowai"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.kawai.WindowManager</string>
<key>CFBundleExecutable</key><string>cowai</string>
<key>CFBundleIconFile</key><string>cowai.icns</string>
<key>CFBundleName</key><string>cowai</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$app"
printf '%s\n' "$app"
