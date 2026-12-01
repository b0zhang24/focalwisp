#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="${FOCALWISP_BUILD_DIR:-$PWD/build}"
mkdir -p "$build_dir"
build_dir="$(cd "$build_dir" && pwd)"
app="$build_dir/FocalWisp.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
source scripts/swift-options.sh "$build_dir/cache"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/{focalwisp,bridge.py,discovery.py,terminals.py,agent_hooks.py,agent_sessions.py,session_cache.py,zstd_reader.py,observer.js,pi.ts,opencode.js,opencode-v2.js,focus-iterm.applescript,focus-cmux.applescript,focus-terminal.applescript,focus-ghostty.applescript,FocalWisp.icns} "$app/Contents/Resources/"
chmod +x "$app/Contents/Resources/focalwisp" "$app/Contents/Resources/bridge.py"
cp -R Resources/en.lproj Resources/zh-Hans.lproj "$app/Contents/Resources/"
for focalwisp_arch in arm64 x86_64; do
    mkdir -p "$build_dir/$focalwisp_arch"
    xcrun swiftc -O "${focalwisp_swift_options[@]}" \
        -target "$focalwisp_arch-apple-macos$focalwisp_minimum" Sources/*.swift \
        -o "$build_dir/$focalwisp_arch/FocalWisp"
done
xcrun lipo -create "$build_dir/arm64/FocalWisp" "$build_dir/x86_64/FocalWisp" \
    -output "$app/Contents/MacOS/FocalWisp"
xcrun lipo "$app/Contents/MacOS/FocalWisp" -verify_arch arm64 x86_64
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
printf '%s\n' "$app"
