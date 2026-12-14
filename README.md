# FocalWisp

English | [简体中文](README.zh-CN.md)

**A native macOS floating orb and session hub for local AI coding agents.**

FocalWisp gathers your parallel AI sessions across terminals and desktop apps into a single translucent round orb on your desktop—so you can see what needs approval, what just finished, and what is still running at a glance, then jump straight back to the exact pane or conversation in one click.

<p>
  <img src="https://github.com/b0zhang24/focalwisp/actions/workflows/ci.yml/badge.svg" alt="CI" height="20">
  <img src="https://img.shields.io/badge/License-MIT-blue?style=flat" alt="License: MIT" height="20">
  <img src="https://img.shields.io/badge/macOS-14.0%2B-000000?style=flat&amp;logo=apple" alt="macOS 14.0+" height="20">
  <img src="https://img.shields.io/badge/Arch-Apple%20Silicon%20%7C%20Intel-4c8bf5?style=flat" alt="Universal 2" height="20">
  <img src="https://img.shields.io/badge/Sessions-Local-2ea44f?style=flat" alt="Local session data" height="20">
</p>

<p>
  <img src="assets/preview-en.png" alt="FocalWisp Quick Panel, Menu Bar Popover, and Floating Orb" width="860">
</p>

---

## Why FocalWisp?

Running multiple AI coding agents in parallel—**Claude Code**, **Codex**, **Antigravity** across split terminals and desktop windows—turns into constant window-switching just to check whether an agent is waiting for approval, finished a turn, or still working.

**FocalWisp** keeps you in flow with a quiet, local-first ambient indicator:
- **Stay focused**: A small floating orb sits unobtrusively on your desktop with priority badges.
- **Never miss a prompt or completion**: Pending approvals and questions surface first; finished turns stay tracked individually until you actually inspect them.
- **Jump back in one click**: Click any session to focus its exact terminal pane, tab, or desktop app.

---

## Key Features

### 1. Round Floating Orb & Priority Badges
- **At-a-glance status badges**:
  - **Orange**: Sessions waiting for your approval or reply (highest priority).
  - **Green**: Completed sessions you have not viewed yet.
  - **Blue**: Active running sessions (shown on top when nothing needs attention).
- **Round glassy optics with a soft-body feel**: Rests as a perfect circle with internal caustic crescent lighting and parallax specular highlights; responds to hover lean, directional press squish with expanding ripples, viscous drag stretch, and soft jelly rebound.
- **Power-conscious animation**: Idles at ~6 fps, ramps smoothly to 60 fps during interaction, and returns to 6 fps after 650 ms. Automatically pauses when occluded or when macOS **Reduce Motion** is enabled.
- **Multi-display aware**: Drag the orb anywhere across screens (positions are saved proportionally per display); the quick overview automatically opens on the side with ample room.

### 2. Three Purpose-Built Views
- **Quick Overview (click the orb)**: Borderless floating panel resizable from all four corners, draggable from any empty area, and grouped by *Needs Attention → Completed · Unread → Running → Unknown → Viewed* (showing the latest 10 viewed items by default with expand/collapse). Engineered for crisp legibility over both pure-white and pure-dark windows, with forced overlay scrollbars.
- **Menu Bar Summary (left-click menu bar icon)**: Dedicated `340×384` fixed popover displaying up to 3 top-priority sessions and summary counts without disturbing the floating orb panel's position, size, or unread state. Right-click for the quick menu.
- **Desktop Session Center (expand from Quick Overview)**: Full search, source and status filtering, adaptive project column with duplicate-directory disambiguation, and a detailed activity timeline—staying cleanly within your current Space without forcing macOS full-screen mode.

### 3. Calm, Predictable Session Tracking
- **Attention reminders** disappear when you jump to the exact session or right-click **Mark as viewed**. **Mark all as read** under **Needs attention** hides requests and questions for the sessions matching your filters. This never approves a request or sends a reply. Use **Restore reminders** to bring them back. New requests appear automatically.
- **Unread completions** clear when you jump to the exact session or right-click **Mark as viewed**. **Mark all as read** in the completed group covers every source, including older unread completions.
- **Clean first-launch baseline**: On first run, only currently running sessions are ingested—older historical sessions won't flood your unread count. Subsequent completions and resumed rounds appear normally.
- **Stable running order**: Running sessions keep their initial discovery order (newly discovered sessions appear at the top) so cards never jump around while updating.
- **User-prompt summaries**: Cards prioritize the latest real user prompt (filtering out injected system context and assistant replies, while extracting text from oversized image-bearing logs).
- **Dismissible unknown sessions**: Hide individual or all `Unknown` items from the list without closing their underlying apps or terminals, restore them anytime from the footer, or let them reappear automatically when a clear status arrives.

---

## Quick Start

### Requirements
- **macOS 14.0+** (Universal 2 binary supporting both Apple silicon and Intel Macs)
- **Runtime**: Local **Python 3.9+ with `sqlite3`** (FocalWisp does not bundle a standalone Python runtime). The bundled `focalwisp` launcher automatically detects Homebrew Python (`brew install python`, Apple silicon or Intel) and compatible Xcode Command Line Tools Python, and also supports overriding via `FOCALWISP_PYTHON`.
- **Building from source**: Xcode Command Line Tools with a macOS 14+ SDK (`xcode-select --install`)

### Install with Homebrew

```sh
brew install --cask b0zhang24/tap/focalwisp
```

To upgrade later (no need to disconnect hooks):

```sh
brew upgrade --cask focalwisp
```

You can also download the Universal 2 `.dmg` directly from [GitHub Releases](https://github.com/b0zhang24/focalwisp/releases).

### Build & Run from Source

```sh
git clone https://github.com/b0zhang24/focalwisp.git
cd focalwisp
./scripts/build.sh
open build/FocalWisp.app
```

`./scripts/build.sh` builds a signed (ad hoc) Universal 2 app bundle (`arm64` + `x86_64`) at `build/FocalWisp.app`.

### Build a DMG Installer

```sh
./scripts/package-dmg.sh
```

The script builds in an isolated temporary directory, verifies signatures and architectures, and outputs:
- `dist/FocalWisp-<version>-universal.dmg`
- `dist/FocalWisp-<version>-universal.dmg.sha256`

Open the DMG, drag `FocalWisp.app` into **Applications**, and launch it from there.

> **Signing & Notarization**: Local builds use ad hoc signing and are not notarized by Apple. For public distribution that passes standard Gatekeeper checks, sign with a Developer ID Application certificate and notarize via Apple's notary service (see [Notarizing macOS Software](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)).

### Software updates

The version beside **FocalWisp** in Quick Overview is the running version. FocalWisp checks GitHub Releases on launch and then daily. Choose **Update and Restart** to download and verify the Universal 2 DMG, replace the app at its current path, and restart. You can cancel during download. Choose **Later** to install from **Settings → Software Updates**, where you can also check manually or disable automatic checks.

If the new version fails to launch, FocalWisp tries to restore the previous app. For read-only locations or a build without in-place updates (including 0.1.8), install the new version manually once in a writable Applications folder. Keep the same app path to preserve hook connections.

### Uninstalling & Removing Hooks

Upgrading does **not** require removing hooks—your preferences, history, and existing connections are preserved automatically. Before deleting the app completely, click **Remove Hooks** for connected clients in *Manage Connections*, or run:

```sh
/bin/sh /Applications/FocalWisp.app/Contents/Resources/focalwisp disconnect all
```

This removes only FocalWisp's hook entries while preserving all other client hooks and session records.

---

## Supported AI Clients & Terminals

### AI Coding Clients

| Client | Setup | Status & Navigation |
| :--- | :--- | :--- |
| **Claude Code** | Click **Connect** in *Manage Connections* (merges into `~/.claude/settings.json`) | Live approval, reply-needed, running, and completion events; clears unread after precise terminal pane focus |
| **Codex CLI** | Click **Connect** in *Manage Connections* (merges into `~/.codex/hooks.json`) | Live lifecycle hooks; confirm any client trust prompt in Codex if shown |
| **Codex App** | Automatic (zero config) | Read-only discovery of up to 28 recent local chats (past 72 hours) with incremental transcript parsing; opens exact chats via `codex://threads/<id>` |
| **Antigravity App** | Automatic (zero config), plus optional one-click hooks in *Manage Connections* (`~/.gemini/config/hooks.json`) | Read-only local index & incremental transcript parsing (excluding subagents); hooks write only an isolated `"focalwisp"` block while preserving existing tool blocks. Clicking opens the app and keeps the completion unread. Right-click the session and choose **Mark as viewed** to clear its badge. |
| **Pi** | Connect in *Manage Connections* | The local extension reports runs and settled turns (Pi 0.80.4+). Pi 0.84.4+ also reports when an extension dialog needs input. |
| **OpenCode** | Automatic V1 SQLite discovery, plus **Connect** for live events | V1 and V2 plugins report running, completion, permission requests and questions. Reconnect after switching major versions. A shared server does not identify the originating terminal pane. |
| **GitHub Copilot CLI / Gemini CLI / Cursor** | Connect the client in *Manage Connections* | Copilot reports turns, permission prompts and questions. Gemini reports turns and tool-permission prompts. Cursor reports prompt submission and turn completion. |
| **T3 Code** | Automatic local V1/V2 thread discovery | Reads the active local database format. V2 thread links use the local environment ID. A thread opened through T3 can be marked viewed manually. |
| **DeepSeek Harness (dsh)** | Automatic local session discovery | Reads root-session JSONL and Zstandard logs. Tracks turn boundaries and recorded approval/question events. Compressed logs use Python's zstd support, an existing zstd executable, or a compatible Node runtime. |
| **Cline** | Automatic discovery of the CLI session index and local task histories | Shows recorded status. VS Code and Cursor task histories can open their editor. |
| **Aider** | Start with `focalwisp run Aider aider` | Registers the terminal and listens for Aider's ready notification. An existing custom notification command takes precedence. |
| **Antigravity CLI** | Automatic process discovery, global hooks, or `focalwisp run` wrapper | Wrap CLI launch to register its exact terminal pane: |

```sh
/bin/sh /Applications/FocalWisp.app/Contents/Resources/focalwisp run "Antigravity CLI" agy
```

> **Tip**: Move `FocalWisp.app` into `/Applications` before clicking **Connect** so installed hooks point to a permanent path. Reconnecting replaces old hook paths cleanly without creating duplicates, and **Remove Hooks** cleans up only FocalWisp's entries.

### Terminal Focus Support

Terminals require no separate setup—once a CLI client is connected, FocalWisp captures terminal metadata automatically:

| Terminal | Focus Behavior & Notes |
| :--- | :--- |
| **cmux** | Captures surface UUID and focuses via cmux AppleScript (requires macOS Automation permission); also reads unread notifications when socket access is allowed |
| **iTerm2** | Focuses exact tab/pane by session GUID or controlling TTY (requires macOS Automation permission) |
| **Terminal.app** | Selects the matching window and tab by TTY (requires macOS Automation permission) |
| **Ghostty** | Focuses tab/split via AppleScript + TTY on Ghostty 1.4+; falls back to activating the app on older versions |
| **WezTerm** | Verifies TTY via `WEZTERM_PANE` & `WEZTERM_UNIX_SOCKET` and runs `wezterm cli activate-pane` (retains unread badge since multi-window focus is not guaranteed; use right-click **Mark as viewed**) |
| **kitty** | Focuses split via `KITTY_WINDOW_ID` & `KITTY_LISTEN_ON` local Unix socket (requires kitty local remote control enabled) |
| **Warp** | Activates the app window; retains unread badge until manually marked viewed via context menu |

> Navigation clears an unread completion badge only when it successfully focuses the specific session. Sessions running inside `tmux`, `screen`, `zellij`, or SSH focus the enclosing terminal app rather than nested multiplexer panes.

Viewed turns leave the list 72 hours after completion. Unknown sessions expire after 72 hours without activity when their process is gone. Unread completions older than 7 days are stored locally in SQLite. Expand Older unread to read 20 at a time or mark the group as read.

---

## Appearance, Liquid Glass & Accessibility

- **Themes & Languages**: Switch between **System / Light / Dark** themes and **English / 简体中文** instantly (task titles, prompts, and commands stay in their original source language).
- **Flexible Entry Points**: Independently toggle the floating orb or menu bar icon in Settings (at least one entry point remains enabled).
- **Adaptive Materials & Accessibility**:

| Environment | Orb & Panel Rendering |
| :--- | :--- |
| macOS 26+ with Liquid Glass SDK | Orb uses native Liquid Glass; Settings > Appearance exposes an independent **Liquid Glass** toggle (off by default) for panels and the menu bar popover via `glassEffect(.clear.tint(...), in:)` |
| macOS 14 / 15 or earlier SDK builds | Automatically falls back to frosted material and hides the Liquid Glass toggle |
| **Reduce Transparency** enabled | Switches to high-contrast solid surfaces |
| **Reduce Motion** enabled | Freezes orb deformation, ripples, and shimmer; panels use brief fades |

---

## Privacy & Architecture

FocalWisp is built with **zero third-party dependencies** and keeps **all session processing local**:

- **Local session data**: Discovery, parsing, and persistence stay on your Mac. Software update checks send an anonymous request to GitHub for public release metadata.
- **Read-only & non-blocking by design**:
  - External desktop databases are opened strictly read-only (`?mode=ro`);
  - Hook installers acquire a file lock, back up existing configs to `~/Library/Application Support/FocalWisp/`, preserve unrelated hooks, and write atomically;
  - Hook callbacks run through `Resources/focalwisp` (isolated from hostile `PYTHONHOME`/`PYTHONPATH`, bounded probe timeout, always exiting `0` cleanly) so they never block host permission flows.
- **Structure**:
  - `Sources/` (Swift 5, AppKit, SwiftUI): Floating orb, quick overview panel, menu bar popover, session center, settings, terminal navigation, and software update checks.
  - `Resources/` (POSIX shell launcher, Python 3.9+ stdlib, JavaScript/TypeScript observer plugins & AppleScript): `focalwisp` (Python runtime probe & non-blocking hook wrapper), `bridge.py` (5-second diff-only NDJSON watcher, hook install/disconnect/callback, incremental transcript readers), `discovery.py` (process/TTY inspection), `terminals.py` (terminal focus verification), `agent_hooks.py` / `agent_sessions.py` / `session_cache.py` / `zstd_reader.py` (per-client hook installers, local session readers, snapshot cache, and Zstandard decoding), and managed observer plugins (`observer.js`, `opencode.js`, `opencode-v2.js`, `pi.ts`).
  - Local state directory: `~/Library/Application Support/FocalWisp` (override with `FOCALWISP_DATA_DIR`).

---

## Development & Testing

Enable the bundled Git hooks first (blocks direct commits/pushes to `main` and keeps local `docs/` untracked):

```sh
git config --local core.hooksPath .githooks
```

### Run the Full Test Suite

```sh
# 1. Python collector, terminal navigation, regression, and bilingual localization tests
/usr/bin/python3 -B -m unittest discover -s Tests -v

# 2. Swift unit tests
swiftc Sources/OrbPlacement.swift Tests/OrbPlacementTests.swift -o /tmp/focalwisp-orb-tests && /tmp/focalwisp-orb-tests
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/WindowResize.swift Tests/WindowResizeTests.swift -o /tmp/focalwisp-resize-tests && /tmp/focalwisp-resize-tests
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/Localization.swift Sources/Model.swift Sources/CompletionTracker.swift Tests/CompletionTrackerTests.swift -o /tmp/focalwisp-completion-tests && /tmp/focalwisp-completion-tests
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/Localization.swift Sources/Model.swift Sources/CompletionTracker.swift Tests/SessionPresentationTests.swift -o /tmp/focalwisp-presentation-tests && /tmp/focalwisp-presentation-tests
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/OrbMotion.swift Tests/OrbMotionTests.swift -o /tmp/focalwisp-motion-tests && /tmp/focalwisp-motion-tests
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/Localization.swift Sources/Model.swift Sources/CompletionTracker.swift Sources/TerminalNavigation.swift Tests/TerminalTargetTests.swift -o /tmp/focalwisp-terminal-tests && /tmp/focalwisp-terminal-tests
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/UpdateChecker.swift Tests/UpdateCheckerTests.swift -o /tmp/focalwisp-updates-tests && /tmp/focalwisp-updates-tests

# 3. Live window lifecycle, drag/resize, localization, and overlay scrollbar regression
./scripts/test-windows.sh
```

### Verify the Frosted Fallback Build

On macOS 26+, you can verify the non-Liquid-Glass fallback build (re-run regular `./scripts/build.sh` afterward to restore automatic detection):

```sh
FOCALWISP_DISABLE_LIQUID_GLASS=1 ./scripts/test-windows.sh
FOCALWISP_DISABLE_LIQUID_GLASS=1 ./scripts/build.sh
lipo -archs build/FocalWisp.app/Contents/MacOS/FocalWisp
xcrun vtool -show-build build/FocalWisp.app/Contents/MacOS/FocalWisp
```

---

## Contributing

Issues and pull requests are welcome! See [CONTRIBUTING.md](CONTRIBUTING.md) and [AGENTS.md](AGENTS.md) for development workflow, architecture notes, and project invariants. For security concerns or vulnerability reports, see [SECURITY.md](SECURITY.md). Release notes are tracked in [CHANGELOG.md](CHANGELOG.md).

---

## License

Released under the [MIT License](LICENSE). Copyright © 2026 b0zhang24.
