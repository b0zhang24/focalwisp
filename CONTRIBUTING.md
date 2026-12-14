# Contributing to FocalWisp

Thank you for your interest in contributing to **FocalWisp**!

## Development Workflow

1. Fork the repository and create your branch from `main` (do not commit or push directly to `main`).
2. Enable the repository Git hooks so branch protection and local `docs/` exclusion work automatically:
   ```sh
   git config --local core.hooksPath .githooks
   ```
3. Review [AGENTS.md](AGENTS.md) for the module map, UI/contrast invariants, hook safety contract, and macOS 14 compatibility rules.

## Key Conventions

- **Zero third-party dependencies**: Keep the Swift app (Swift 5, AppKit, SwiftUI) and Python bridge (Python 3.9+ standard library) self-contained.
- **macOS 14.0+ Universal 2**: All Swift changes must compile for both `arm64-apple-macos14.0` and `x86_64-apple-macos14.0`. macOS 26+ APIs (such as `.glassEffect`) must be guarded by both `#if FOCALWISP_LIQUID_GLASS` and `if #available(macOS 26.0, *)`.
- **Bilingual localization parity**: Any `L10n.text(...)` / `L10n.format(...)` key in `Sources/*.swift` and any Chinese string constant in `Resources/bridge.py` or `Resources/discovery.py` must be added to **both** `Resources/zh-Hans.lproj/Localizable.strings` and `Resources/en.lproj/Localizable.strings` (enforced by `Tests/test_localization.py`).
- **Non-blocking hooks**: Hook handlers must never block or fail host agent workflows and must preserve unrelated hooks in user config files.

## Running Tests Locally

Before opening a pull request, run the full verification suite:

```sh
# Python tests (collectors, runtime launcher, terminals, regressions, localization)
/usr/bin/python3 -B -m unittest discover -s Tests -v

# Swift unit tests
swiftc Sources/OrbPlacement.swift Tests/OrbPlacementTests.swift -o /tmp/focalwisp-orb-tests && /tmp/focalwisp-orb-tests
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/WindowResize.swift Tests/WindowResizeTests.swift -o /tmp/focalwisp-resize-tests && /tmp/focalwisp-resize-tests
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/Localization.swift Sources/Model.swift Sources/CompletionTracker.swift Tests/CompletionTrackerTests.swift -o /tmp/focalwisp-completion-tests && /tmp/focalwisp-completion-tests
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/Localization.swift Sources/Model.swift Sources/CompletionTracker.swift Tests/SessionPresentationTests.swift -o /tmp/focalwisp-presentation-tests && /tmp/focalwisp-presentation-tests
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/OrbMotion.swift Tests/OrbMotionTests.swift -o /tmp/focalwisp-motion-tests && /tmp/focalwisp-motion-tests
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/Localization.swift Sources/Model.swift Sources/CompletionTracker.swift Sources/TerminalNavigation.swift Tests/TerminalTargetTests.swift -o /tmp/focalwisp-terminal-tests && /tmp/focalwisp-terminal-tests

# Live window lifecycle & frosted fallback verification
./scripts/test-windows.sh
FOCALWISP_DISABLE_LIQUID_GLASS=1 ./scripts/test-windows.sh
./scripts/test-updates.sh
./scripts/build.sh
```

## Pull Requests

Keep pull requests focused, include unit or regression tests for behavior changes, and verify both Light and Dark appearances over light and dark backgrounds for any UI change.
