import functools
import os
from pathlib import Path
import re
import subprocess
import time

from terminals import ghostty_supports_tty, terminal_target


def tty_path(tty):
    if tty.startswith("/dev/"):
        return tty
    if re.fullmatch(r"ttys\d+", tty):
        return "/dev/" + tty
    if re.fullmatch(r"s\d+", tty):
        return "/dev/tty" + tty
    return ""


def controlling_tty():
    try:
        value = subprocess.check_output(
            ["/bin/ps", "-p", str(os.getpid()), "-o", "tty="],
            text=True,
            stderr=subprocess.DEVNULL,
            timeout=1,
        )
        return tty_path(value.strip())
    except (OSError, subprocess.SubprocessError):
        return ""


@functools.lru_cache(maxsize=128)
def directory(pid, started):
    try:
        data = subprocess.run(
            ["/usr/sbin/lsof", "-a", "-p", pid, "-d", "cwd", "-Fn"],
            capture_output=True,
            text=True,
            timeout=1,
        )
        return next((line[1:] for line in data.stdout.splitlines() if line.startswith("n/")), "")
    except (OSError, subprocess.SubprocessError):
        return ""


def agent_name(binary):
    name = Path(binary).name.lower()
    if name in ("claude", "claude-code") or "/share/claude/versions/" in binary:
        return "Claude Code"
    if name in ("codex", "codex-cli"):
        return "Codex"
    if name in ("agy", "antigravity-cli"):
        return "Antigravity CLI"
    return ""


def inspect_processes():
    ps = subprocess.run(
        ["/bin/ps", "-U", str(os.getuid()), "-o", "pid=,ppid=,tty=,lstart=,comm="],
        capture_output=True,
        text=True,
        timeout=2,
        env={**os.environ, "LC_ALL": "C"},
    )
    if ps.returncode:
        raise OSError("无法读取本机终端进程")
    nodes = {}
    for line in ps.stdout.splitlines():
        parts = line.strip().split(None, 8)
        if len(parts) == 9:
            pid, parent, tty = parts[:3]
            nodes[pid] = (parent, tty_path(tty), " ".join(parts[3:8]), parts[8])
    return nodes


def hook_owner(agent):
    nodes = inspect_processes()
    pid = str(os.getpid())
    visited = set()
    while pid in nodes and pid not in visited:
        visited.add(pid)
        parent, tty, started, binary = nodes[pid]
        if tty and agent_name(binary) == agent:
            return {"owner": pid, "owner_started": started, "tty": tty}
        pid = parent
    return {}


def terminal_inventory(nodes):
    hosts = [
        ("iterm.app/", "iterm"),
        ("warp.app/", "warp"),
        ("cmux.app/", "cmuxApp"),
        ("antigravity.app/", "antigravity"),
        ("terminal.app/", "terminalApp"),
        ("ghostty.app/", "ghosttyApp"),
        ("wezterm.app/", "weztermApp"),
        ("kitty.app/", "kittyApp"),
    ]
    sessions = []
    for pid, (parent, tty, started, binary) in nodes.items():
        desktop = binary.lower().endswith("/antigravity.app/contents/macos/antigravity")
        agent = agent_name(binary)
        if not desktop and (not agent or not tty):
            continue
        host = "antigravity" if desktop else "unknown"
        ancestors = set()
        while parent in nodes and parent not in ancestors:
            ancestors.add(parent)
            parent, _, _, executable = nodes[parent]
            match = next((h for needle, h in hosts if needle in executable.lower()), None)
            if match:
                host = match
                if tty and all(nodes[a][1] in ("", tty) for a in ancestors):
                    if host == "terminalApp":
                        host = "terminal"
                    elif host == "ghosttyApp" and ghostty_supports_tty(
                        app=str(Path(executable).parents[2])
                    ):
                        host = "ghostty"
                break
        sessions.append((pid, tty, started, "Antigravity" if desktop else agent, host, desktop))
    return sessions


def add_sessions(result, item, route):
    nodes = inspect_processes()
    inventory = terminal_inventory(nodes)
    bound = {}
    has_antigravity_sessions = any(
        s["agent"] == "Antigravity" and not ident.startswith("process/")
        for ident, s in result.items()
    )
    for ident, s in list(result.items()):
        target = s["target"]
        pid = target.get("owner")
        process = nodes.get(str(pid))
        if pid and (
            not process or (target.get("owner_started") and process[2] != target["owner_started"])
        ):
            del result[ident]
            continue
        tty = target.get("tty", "")
        if tty:
            bound[(s["agent"], tty)] = s
            if s["agent"] == "Antigravity":
                bound[("Antigravity CLI", tty)] = s
    seen = set()
    for pid, tty, started, agent, host, desktop in inventory:
        if desktop and has_antigravity_sessions:
            continue
        key = agent, tty
        if key in seen:
            continue
        seen.add(key)
        native = None
        if host in ("terminal", "ghostty"):
            native = terminal_target(host, tty, pid, started)
        elif host in ("terminalApp", "ghosttyApp", "weztermApp", "kittyApp"):
            native = route(host)
        if key in bound:
            target = bound[key]["target"]
            if native and target["kind"] == "unknown":
                target.update(native)
            continue
        # A host with several tabs may run the same agent. Only exact tty bindings deduplicate rows.
        if desktop:
            cwd = ""
        else:
            cwd = directory(pid, started)
        try:
            stamp = time.mktime(time.strptime(started, "%a %b %d %H:%M:%S %Y"))
        except ValueError:
            stamp = 0
        target = native or route(host, tty if host == "iterm" else "")
        ident = "process/" + pid + "/" + started
        title = "Antigravity 工作区" if desktop else (Path(cwd).name or agent)
        detail = (
            "应用正在运行，当前仅能打开应用窗口。"
            if desktop
            else "已发现终端进程，尚未收到这个会话的状态事件。"
        )
        result[ident] = item(ident, agent, cwd, title, "unknown", detail, target, stamp, stamp, [])
