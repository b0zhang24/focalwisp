# Security Policy

## Local-Only Design

FocalWisp processes session data locally and uses no third-party runtime dependencies or telemetry.

- **Local session processing**: Session discovery, transcript parsing, hook storage, and terminal focus run entirely on your Mac.
- **Software updates**: Checks request public GitHub release metadata without sending session or project data. Installation requires a user action. The updater downloads the official Universal 2 DMG over HTTPS and checks its size and SHA-256 against GitHub metadata before mounting it read-only. It verifies the bundle identity, version, architectures and code signature before swapping the app in place. Current releases are ad hoc signed. Publisher trust relies on the official GitHub repository and HTTPS. The updater does not request elevated privileges or remove quarantine attributes.
- **Read-only external access**: External client databases (Codex and Antigravity local indexes) are opened read-only (`?mode=ro`).
- **Safe hook management**: Installing or removing hooks acquires a file lock, backs up the existing configuration file into `~/Library/Application Support/FocalWisp/`, preserves unrelated tool hooks, and writes atomically.
- **Non-blocking observer contract**: Hook callbacks execute through `Resources/focalwisp`, isolate `PYTHONHOME`/`PYTHONPATH`, enforce bounded interpreter probe timeouts, and always exit cleanly without interrupting host approval prompts.
- **Clean removal**: Removing hooks via **Manage Connections → Remove Hooks** or `/bin/sh /Applications/FocalWisp.app/Contents/Resources/focalwisp disconnect all` strips only FocalWisp's own entries.

## Supported Versions

Security fixes are applied to the latest release on `main`.

| Version | Supported |
| :--- | :--- |
| `0.1.x` | Yes |

## Reporting a Vulnerability

Please **do not** open a public GitHub issue for security vulnerabilities (such as command injection in hook/terminal scripts, unsafe file/symlink handling, or privilege/sandbox escapes).

Instead, report privately via one of:
1. [GitHub Security Advisories](https://github.com/b0zhang24/focalwisp/security/advisories/new) (preferred)
2. Email: `zhangbo0899@gmail.com`

Please include a clear description, affected version, reproduction steps, and potential impact. You can expect an initial acknowledgment within 72 hours.
