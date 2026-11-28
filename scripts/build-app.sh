#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product Kawai
bin=$(swift build -c release --show-bin-path)
app="$PWD/.build/Kawai.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 644 Resources/Kawai.icns "$app/Contents/Resources/Kawai.icns"
install -m 755 "$bin/Kawai" "$app/Contents/MacOS/Kawai"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.kawai.WindowManager</string>
<key>CFBundleExecutable</key><string>Kawai</string>
<key>CFBundleIconFile</key><string>Kawai.icns</string>
<key>CFBundleName</key><string>Kawai</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$app"
printf '%s\n' "$app"
