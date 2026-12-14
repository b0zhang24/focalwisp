#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d /private/tmp/focalwisp-update.XXXXXX)"
trap 'rm -rf "$work"' EXIT
source scripts/swift-options.sh "$work/cache"
for arch in arm64 x86_64; do
    xcrun swiftc "${focalwisp_swift_options[@]}" -target "$arch-apple-macos$focalwisp_minimum" \
        Sources/UpdateChecker.swift Sources/UpdateInstaller.swift Tests/UpdateInstallerTests.swift \
        -o "$work/$arch"
done
xcrun lipo -create "$work/arm64" "$work/x86_64" -output "$work/FocalWisp"
make_fixture_app() {
    local app="$1/FocalWisp.app"
    mkdir -p "$app/Contents/MacOS"
    cp "$work/FocalWisp" "$app/Contents/MacOS/FocalWisp"
    cp Resources/Info.plist "$app/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $2" "$app/Contents/Info.plist"
    codesign --force --sign - "$app"
}
make_fixture_app "$work" 1.0.0
make_fixture_app "$work/image" 1.0.1
hdiutil create -quiet -volname "Update fixture" -srcfolder "$work/image" "$work/fixture.dmg"
"$work/FocalWisp.app/Contents/MacOS/FocalWisp"
test -f "$work/ready"
