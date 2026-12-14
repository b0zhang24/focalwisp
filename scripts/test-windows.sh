#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
test_dir="$(mktemp -d /private/tmp/focalwisp-windows.XXXXXX)"
trap 'rm -rf "$test_dir"' EXIT
app="$test_dir/FocalWispWindowTests.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$test_dir/cache"
cat > "$app/Contents/Resources/bridge.py" <<'PYTHON'
import json
import sys
import time
if sys.argv[1:] == ["watch"]:
    print(json.dumps({"sessions": [], "claude": False, "codex": False, "issues": []}), flush=True)
    time.sleep(30)
PYTHON
cp Resources/focalwisp "$app/Contents/Resources/"
cp -R Resources/en.lproj Resources/zh-Hans.lproj "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.focalwisp.window-tests</string>
<key>CFBundleExecutable</key><string>FocalWispWindowTests</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
/usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string $version" "$app/Contents/Info.plist"
sed '/^MainActor.assumeIsolated/,$d' Sources/main.swift > "$test_dir/Controller.swift"
source scripts/swift-options.sh "$test_dir/cache"
xcrun swiftc "${focalwisp_swift_options[@]}" -target "$(uname -m)-apple-macos$focalwisp_minimum" \
    Sources/[[:upper:]]*.swift "$test_dir/Controller.swift" Tests/WindowLifecycleTests.swift \
    -o "$app/Contents/MacOS/FocalWispWindowTests"
FOCALWISP_DATA_DIR="$test_dir/state" "$app/Contents/MacOS/FocalWispWindowTests"
