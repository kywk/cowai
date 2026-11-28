#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."

build=$(mktemp -d "${TMPDIR:-/tmp}/kawai-menu-tests.XXXXXX")
trap 'rm -rf -- "$build"' EXIT
cache="${SWIFT_MODULE_CACHE_PATH:-$build/module-cache}"
swiftc=(xcrun swiftc -target "$(uname -m)-apple-macosx13.0" -module-cache-path "$cache")

"${swiftc[@]}" -emit-library -static -emit-module -module-name KawaiCore \
    -emit-module-path "$build/KawaiCore.swiftmodule" -o "$build/libKawaiCore.a" Sources/KawaiCore/*.swift
"${swiftc[@]}" -I "$build" -L "$build" -lKawaiCore -o "$build/kawai-menu-tests" \
    Sources/KawaiApp/GroupMenu.swift Tools/Acceptance/KawaiMenu.swift Tools/Acceptance/NativeGUI.swift \
    Tools/Acceptance/Tests/KawaiMenuTests.swift
"$build/kawai-menu-tests"
