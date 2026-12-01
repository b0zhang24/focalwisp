import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile


EVENTS = {
    "GitHub Copilot CLI": ("sessionStart", "userPromptSubmitted", "notification", "postToolUse", "postToolUseFailure", "agentStop", "sessionEnd"),
    "Cursor": ("sessionStart", "beforeSubmitPrompt", "stop", "sessionEnd"),
    "Gemini CLI": ("SessionStart", "BeforeAgent", "Notification", "AfterTool", "AfterAgent", "SessionEnd"),
}
EXTENSIONS = {"Pi": "pi.ts", "OpenCode": "opencode.js"}


def config_path(agent, home, gemini):
    if agent == "GitHub Copilot CLI":
        return Path(os.environ.get("COPILOT_HOME") or home / ".copilot") / "hooks/focalwisp.json"
    if agent == "Gemini CLI":
        return gemini / "settings.json"
    if agent == "Cursor":
        return home / ".cursor/hooks.json"
    if agent == "Pi":
        return Path(os.environ.get("PI_CODING_AGENT_DIR") or home / ".pi/agent") / "extensions/focalwisp.ts"
    if agent == "OpenCode":
        base = Path(os.environ.get("XDG_CONFIG_HOME") or home / ".config") / "opencode"
        return Path(os.environ.get("OPENCODE_CONFIG_DIR") or base) / "plugins/focalwisp.js"
    raise ValueError(agent)


def hook_entry(agent, command, event):
    command += " " + shlex.quote(event)
    if agent == "GitHub Copilot CLI":
        return {"type": "command", "bash": command, "timeoutSec": 5}
    if agent == "Cursor":
        return {"command": command}
    return {"hooks": [{"type": "command", "command": command, "timeout": 5000}]}


def edit_hooks(cfg, agent, command, owns, remove):
    previous = json.dumps(cfg)
    if not remove and agent in ("Cursor", "GitHub Copilot CLI"):
        if cfg.setdefault("version", 1) != 1:
            raise ValueError("Unsupported hook configuration version")
    hooks = cfg.get("hooks", {}) if remove else cfg.setdefault("hooks", {})
    for event in EVENTS[agent]:
        entries = hooks.get(event, [])
        if not isinstance(entries, list):
            raise ValueError("Invalid hook list: " + event)
        wanted = hook_entry(agent, command, event)
        kept = []
        for entry in entries:
            if not isinstance(entry, dict):
                kept.append(entry)
                continue
            handlers = entry.get("hooks")
            if agent == "Gemini CLI" and isinstance(handlers, list):
                rest = [h for h in handlers if not (isinstance(h, dict) and owns(h.get("command"), agent, event))]
                if len(rest) == len(handlers):
                    kept.append(entry)
                elif rest:
                    kept.append(dict(entry, hooks=rest))
            elif not owns(entry.get("bash" if agent == "GitHub Copilot CLI" else "command"), agent, event):
                kept.append(entry)
        if not remove:
            kept.append(wanted)
        if kept:
            hooks[event] = kept
        else:
            hooks.pop(event, None)
    if remove and not hooks:
        cfg.pop("hooks", None)
    return json.dumps(cfg) != previous


def extension_text(agent, launcher, version2=False):
    name = "opencode-v2.js" if agent == "OpenCode" and version2 else EXTENSIONS[agent]
    template = Path(__file__).with_name(name).read_text()
    observer = Path(__file__).with_name("observer.js").read_text()
    template = template.replace("// FOCALWISP_OBSERVER", observer)
    return template.replace('"FOCALWISP_LAUNCHER"', json.dumps(str(launcher)))


def edit_extension(path, agent, launcher, remove):
    version2 = False
    if agent == "OpenCode" and not remove:
        binary = shutil.which("opencode", path=os.environ.get("PATH", "") + ":/opt/homebrew/bin:/usr/local/bin")
        if binary:
            try:
                version = subprocess.run([binary, "--version"], capture_output=True, text=True, timeout=4, check=True)
                version2 = int(version.stdout.strip().split(".")[0]) >= 2
            except (subprocess.SubprocessError, ValueError) as error:
                raise ValueError("Cannot determine the installed OpenCode version") from error
    data = extension_text(agent, launcher, version2)
    if path.is_symlink():
        raise ValueError("Existing extension is a symbolic link: " + str(path))
    before = path.read_text() if path.exists() else None
    if before is not None and before != data:
        # A moved app can replace its own adapter, but must preserve an unrelated extension.
        if not before.startswith("// FocalWisp managed observer: " + agent + "\n"):
            raise ValueError("Existing extension is not owned by FocalWisp: " + str(path))
    if remove:
        if before is not None:
            path.unlink()
        return before is not None
    if before == data:
        return False
    with tempfile.NamedTemporaryFile("w", dir=path.parent, prefix=".focalwisp-", delete=False) as out:
        tmp = Path(out.name)
        try:
            out.write(data)
            out.flush()
            os.replace(tmp, path)
        finally:
            tmp.unlink(missing_ok=True)
    return True


def normalize(agent, event, payload):
    if agent in EXTENSIONS:
        action = payload.get("action")
        if action not in ("running", "input", "approval", "resolve", "done", "unknown", "closed"):
            return None
        return payload.get("session_id"), action, payload.get("request_id", ""), payload.get("prompt", "")
    sid = payload.get("sessionId") or payload.get("session_id") or payload.get("conversation_id")
    if event in ("sessionStart", "SessionStart"):
        return sid, "unknown", "", ""
    if event in ("sessionEnd", "SessionEnd"):
        return sid, "closed", "", ""
    if event in ("userPromptSubmitted", "beforeSubmitPrompt", "BeforeAgent"):
        return sid, "running", "", payload.get("prompt", "")
    if event in ("agentStop", "stop", "AfterAgent"):
        return sid, "done", "", ""
    if event in ("Notification", "notification"):
        action = {"ToolPermission": "approval", "permission_prompt": "approval",
                  "elicitation_dialog": "input"}.get(payload.get("notification_type"))
        if action:
            key = "notice/" + action
            call = payload.get("tool_use_id") or payload.get("toolCallId")
            if action == "approval" and isinstance(call, str) and call:
                key = "approval/id/" + call
            return sid, action, key, ""
    if event in ("postToolUse", "postToolUseFailure", "AfterTool"):
        tool = payload.get("toolName") or payload.get("tool_name")
        if agent == "GitHub Copilot CLI" and tool == "ask_user":
            return sid, "resolve", "notice/input", ""
        call = payload.get("tool_use_id") or payload.get("toolCallId")
        if isinstance(call, str) and call:
            return sid, "resolve", "approval/id/" + call, ""
    return None
