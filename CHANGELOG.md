# Changelog

All notable changes to **FocalWisp** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## Unreleased

- Check public GitHub Releases for a newer stable version and download its Universal 2 DMG from the update prompt or Settings.

## [0.1.1] - 2026-12-01

### Added

- **Mark all as read** in the Completed · Unread group of Quick Overview and Session Center. It marks completed sessions from all sources as viewed and clears the orb's green unread badge. Read status persists across refreshes and restarts, while new completions continue to notify normally.

## [0.1.0] - 2026-11-28

### Added
- Native macOS 14.0+ Universal 2 (`arm64` + `x86_64`) floating water-droplet orb with soft liquid optics, bottom caustic crescent, expanding touch ripples, hover lean, and 6 fps / 60 fps power-conscious animation scheduling.
- Three session views: resizable and blank-area-draggable Quick Overview floating panel, dedicated `340×384` Menu Bar summary popover, and in-Space Desktop Session Center with search, filtering, and activity timeline.
- Local-only session collection for **Claude Code**, **Codex CLI / App**, and **Antigravity App / CLI** via non-blocking lifecycle hooks and read-only incremental transcript/index readers.
- Precise terminal pane/tab focus support for **cmux**, **iTerm2**, **Terminal.app**, **Ghostty 1.4+**, **WezTerm**, **kitty**, and app activation for **Warp**.
- Per-session unread completion tracking, first-launch baseline filtering, stable running-session ordering, user-prompt summary extraction, project name disambiguation, and dismissible unknown sessions.
- Built-in `Resources/focalwisp` Python 3.9+ launcher (Homebrew & Xcode CLT auto-detection) and one-click hook installation/removal (`Remove Hooks` / `focalwisp disconnect all`).
- Instant **English** and **简体中文** localization, System/Light/Dark themes, high-contrast frosted surfaces over bright white backgrounds, forced overlay scrollbars, optional macOS 26+ Liquid Glass toggle, and Reduce Transparency / Reduce Motion accessibility fallbacks.
- Universal 2 DMG packaging script (`scripts/package-dmg.sh`) with SHA-256 verification and ad hoc signing.
