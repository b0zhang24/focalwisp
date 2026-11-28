#!/bin/bash
focalwisp_sdk="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
focalwisp_minimum=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Resources/Info.plist)
focalwisp_cache="$1"
mkdir -p "$focalwisp_cache"
focalwisp_swift_options=(-swift-version 5 -sdk "$focalwisp_sdk" -module-cache-path "$focalwisp_cache")

# A newer compiler can still be paired with an SDK that lacks Liquid Glass.
if [[ "${FOCALWISP_DISABLE_LIQUID_GLASS:-0}" != 1 ]] && xcrun swiftc \
    "${focalwisp_swift_options[@]}" -target "$(uname -m)-apple-macos$focalwisp_minimum" \
    -typecheck - > /dev/null 2> "$focalwisp_cache/glass-probe.log" <<'SWIFT'
import SwiftUI
@available(macOS 26.0, *)
func glassProbe() -> some View {
    Circle().fill(.clear).glassEffect(.clear.tint(.cyan.opacity(0.035)), in: .circle)
}
SWIFT
then
    focalwisp_swift_options+=(-D FOCALWISP_LIQUID_GLASS)
    printf '%s\n' 'Liquid Glass: enabled with runtime fallback' >&2
else
    printf '%s\n' 'Liquid Glass: disabled; using frosted material' >&2
fi
