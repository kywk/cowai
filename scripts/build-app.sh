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
app="$PWD/.build/Cowwai.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 644 Resources/cowwai.icns "$app/Contents/Resources/cowwai.icns"
install -m 755 "$bin/cowwai" "$app/Contents/MacOS/cowwai"
icon_name_plist=""
actool_dev_dir="${DEVELOPER_DIR:-}"
if [ -z "$actool_dev_dir" ] && [ -d "/Applications/Xcode.app/Contents/Developer" ]; then
    actool_dev_dir="/Applications/Xcode.app/Contents/Developer"
fi
if DEVELOPER_DIR="$actool_dev_dir" xcrun actool --version >/dev/null 2>&1; then
    if DEVELOPER_DIR="$actool_dev_dir" xcrun actool Resources/cowwai.icon \
        --compile "$app/Contents/Resources" \
        --app-icon cowwai \
        --enable-on-demand-resources NO \
        --minimum-deployment-target 13.0 \
        --platform macosx \
        --output-partial-info-plist /tmp/cowwai-icon-info.plist >/dev/null 2>&1; then
        icon_name_plist="<key>CFBundleIconName</key><string>cowwai</string>"
    fi
fi
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.cowwai.WindowManager</string>
<key>CFBundleExecutable</key><string>cowwai</string>
<key>CFBundleIconFile</key><string>cowwai.icns</string>
$icon_name_plist
<key>CFBundleName</key><string>Cowwai</string>
<key>CFBundleDisplayName</key><string>Cowwai</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$app"
printf '%s\n' "$app"
