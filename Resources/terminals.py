import json
import os
from pathlib import Path
import plistlib
import re
import stat
import subprocess
import sys


PROGRAMS = {
    "apple_terminal": "terminal", "ghostty": "ghostty",
    "wezterm": "wezterm", "kitty": "kitty",
}
KINDS = frozenset(PROGRAMS.values())
TTY = re.compile(r"/dev/ttys[0-9]+")


def ghostty_supports_tty(version="", app=None):
    if not version:
        candidates = [Path(app)] if app else [
            Path("/Applications/Ghostty.app"), Path.home() / "Applications/Ghostty.app",
        ]
        for candidate in candidates:
            try:
                with (candidate / "Contents/Info.plist").open("rb") as stream:
                    version = plistlib.load(stream).get("CFBundleShortVersionString", "")
                break
            except (OSError, ValueError):
                continue
    match = re.match(r"^(\d+)\.(\d+)(?:\.|$|-)", str(version))
    return bool(match and tuple(map(int, match.groups())) >= (1, 4))


def socket_identity(endpoint, kind):
    path = endpoint[5:] if kind == "kitty" and endpoint.startswith("unix:") else endpoint
    if not path.startswith("/") or (kind == "kitty" and not endpoint.startswith("unix:/")):
        return None
    try:
        info = os.stat(path)
        if stat.S_ISSOCK(info.st_mode) and info.st_uid == os.getuid():
            return [info.st_dev, info.st_ino]
    except OSError:
        pass
    return None


def terminal_target(kind, tty, owner=None, owner_started="", **identity):
    locator = dict(identity, tty=tty)
    if owner:
        locator.update(owner=str(owner), owner_started=owner_started)
    return {"kind": kind, "value": json.dumps(locator, separators=(",", ":")), "workspace": ""}


def terminal_route(env, tty="", owner=None, owner_started=""):
    program = env.get("TERM_PROGRAM", "").lower()
    kind = PROGRAMS.get(program)
    if env.get("TERM") == "xterm-kitty" and env.get("KITTY_WINDOW_ID"):
        kind = "kitty"
    if not kind and program in ("", "tmux"):
        if env.get("KITTY_WINDOW_ID"):
            kind = "kitty"
        elif env.get("WEZTERM_PANE"):
            kind = "wezterm"
        elif env.get("GHOSTTY_RESOURCES_DIR"):
            kind = "ghostty"
    if not kind:
        return None
    target = {"kind": kind + "App", "value": "", "workspace": ""}
    nested = any(env.get(k) for k in ("TMUX", "STY", "ZELLIJ", "SSH_CONNECTION", "SSH_TTY"))
    if not TTY.fullmatch(tty) or nested or program == "tmux":
        return target
    locator = {}
    if kind == "ghostty":
        resources = env.get("GHOSTTY_RESOURCES_DIR", "")
        app = next((p for p in Path(resources).parents if p.suffix == ".app"), None) if resources else None
        if not ghostty_supports_tty(env.get("TERM_PROGRAM_VERSION", ""), app):
            return target
    if kind in ("wezterm", "kitty"):
        pane = env.get("WEZTERM_PANE" if kind == "wezterm" else "KITTY_WINDOW_ID", "")
        endpoint = env.get("WEZTERM_UNIX_SOCKET" if kind == "wezterm" else "KITTY_LISTEN_ON", "")
        identity = socket_identity(endpoint, kind)
        if not re.fullmatch(r"[0-9]+", pane) or not identity:
            return target
        locator.update(id=pane, socket=endpoint, socket_identity=identity)
    return terminal_target(kind, tty, owner, owner_started, **locator)


class FocusError(Exception):
    pass


def run_command(args, env=None):
    try:
        result = subprocess.run(args, capture_output=True, text=True, timeout=8, env=env)
    except subprocess.TimeoutExpired:
        raise FocusError("terminal-timeout")
    except OSError:
        raise FocusError("terminal-cli-missing")
    if result.returncode:
        if "-1743" in result.stderr:
            raise FocusError("terminal-automation-denied")
        if "terminal-closed" in result.stderr:
            raise FocusError("terminal-closed")
        raise FocusError("terminal-command-failed")
    return result.stdout


def process_identity(pid):
    if not re.fullmatch(r"[0-9]+", str(pid)):
        return None
    parts = run_command(
        ["/bin/ps", "-p", str(pid), "-o", "lstart=,tty="], dict(os.environ, LC_ALL="C"),
    ).strip().split()
    if len(parts) != 6:
        return None
    tty = parts[-1]
    if re.fullmatch(r"s[0-9]+", tty):
        tty = "tty" + tty
    return " ".join(parts[:5]), "/dev/" + tty


def focus(kind, value, app):
    if kind not in KINDS:
        raise FocusError("terminal-invalid-target")
    try:
        locator = json.loads(value)
        tty = locator["tty"]
        if not isinstance(tty, str) or not TTY.fullmatch(tty):
            raise ValueError()
    except (ValueError, TypeError, KeyError):
        raise FocusError("terminal-invalid-target")
    if locator.get("owner"):
        try:
            current = process_identity(locator["owner"])
        except FocusError:
            current = None
        if (
            not current or current[1] != tty
            or (locator.get("owner_started") and current[0] != locator["owner_started"])
        ):
            raise FocusError("terminal-closed")
    if kind in ("terminal", "ghostty"):
        if kind == "ghostty" and not ghostty_supports_tty(app=app):
            raise FocusError("terminal-unsupported")
        script = Path(__file__).with_name("focus-" + kind + ".applescript")
        run_command(["/usr/bin/osascript", str(script), tty])
        return
    pane, endpoint = locator.get("id", ""), locator.get("socket", "")
    if not isinstance(pane, str) or not re.fullmatch(r"[0-9]+", pane) or not isinstance(endpoint, str):
        raise FocusError("terminal-invalid-target")
    identity = socket_identity(endpoint, kind)
    # A restarted instance can reuse pane IDs and the same socket path.
    if not identity or identity != locator.get("socket_identity"):
        raise FocusError("terminal-closed")
    binaries = Path(app) / "Contents/MacOS"
    if kind == "wezterm":
        command = [str(binaries / "wezterm"), "cli", "--no-auto-start"]
        env = dict(os.environ, WEZTERM_UNIX_SOCKET=endpoint)
        panes = json.loads(run_command(command + ["list", "--format", "json"], env))
        if not isinstance(panes, list) or not any(
            isinstance(p, dict) and str(p.get("pane_id")) == pane and p.get("tty_name") == tty for p in panes
        ):
            raise FocusError("terminal-closed")
        run_command(command + ["activate-pane", "--pane-id", pane], env)
    else:
        executable = binaries / "kitten"
        if not executable.is_file():
            executable = binaries / "kitty"
        command = [str(executable), "@", "--to", endpoint]
        try:
            windows = json.loads(run_command(command + ["ls"]))
            candidates = [
                p for w in windows for tab in w.get("tabs", []) for p in tab.get("windows", [])
                if str(p.get("id")) == pane
            ]
            if len(candidates) != 1 or not candidates[0].get("pid"):
                raise FocusError("terminal-closed")
            current = process_identity(candidates[0]["pid"])
            if not current or current[1] != tty:
                raise FocusError("terminal-closed")
            run_command(command + ["focus-window", "--match", "id:" + pane])
        except FocusError as error:
            if str(error) == "terminal-command-failed":
                raise FocusError("terminal-kitty-unavailable")
            raise


if __name__ == "__main__":
    try:
        if len(sys.argv) != 4:
            raise FocusError("terminal-invalid-target")
        focus(*sys.argv[1:])
    except (FocusError, ValueError, TypeError, KeyError, AttributeError) as error:
        print(str(error) if isinstance(error, FocusError) else "terminal-invalid-target", file=sys.stderr)
        sys.exit(1)
