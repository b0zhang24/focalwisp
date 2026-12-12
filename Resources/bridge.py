#!/usr/bin/env python3
import argparse
import contextlib
import datetime
import fcntl
import functools
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import sqlite3
import subprocess
import sys
import tempfile
import time
import urllib.parse
import uuid

import agent_hooks
import agent_sessions
from session_cache import RECENT_SECONDS, release_unused, snapshot_cache
from discovery import add_sessions, controlling_tty, hook_owner
from terminals import terminal_route

HOME = Path.home()
ROOT = Path(os.environ.get("FOCALWISP_DATA_DIR") or HOME / "Library/Application Support/FocalWisp")
CODEX = Path(os.environ.get("CODEX_HOME", HOME / ".codex"))
CLAUDE = Path(os.environ.get("CLAUDE_CONFIG_DIR", HOME / ".claude"))
GEMINI = Path(os.environ.get("GEMINI_CONFIG_DIR", HOME / ".gemini"))
BRIDGE = Path(__file__).resolve()
HOOKS = {
    "Claude Code": [
        "SessionStart",
        "UserPromptSubmit",
        "PermissionRequest",
        "PermissionDenied",
        "Notification",
        "PreToolUse",
        "PostToolUse",
        "PostToolUseFailure",
        "Stop",
        "SessionEnd",
    ],
    "Codex": ["SessionStart", "UserPromptSubmit", "PermissionRequest", "PostToolUse", "Stop"],
    "Antigravity": ["SessionStart", "PreInvocation", "PostToolUse", "Stop"],
}
ANTIGRAVITY_GROUPED_HOOKS = {"PreToolUse", "PostToolUse"}
EMPTY = {"kind": "unknown", "value": "", "workspace": ""}
NAMES = {
    "approval": "等待审批",
    "input": "等待回答",
    "running": "正在进行",
    "done": "本轮结束",
    "unknown": "状态待确认",
    "closed": "会话已关闭",
}
UUID = re.compile(r"^[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$")


def clean(value, limit=240):
    return " ".join(value.split())[:limit] if isinstance(value, str) else ""


def user_prompt(value):
    if not isinstance(value, str):
        return ""
    text = value.strip()
    if text.startswith(("<hook_prompt", "<task-notification>", "# AGENTS.md instructions")):
        return ""
    if text.startswith("<send_user_message_question_reply>"):
        try:
            replies = json.loads(text.split(">", 1)[1].rsplit("</", 1)[0])
            return clean(
                " · ".join(r["answer"] for r in replies if isinstance(r.get("answer"), str))
            )
        except (ValueError, TypeError, KeyError, AttributeError):
            return ""
    text = re.sub(r"<environment_context\b[^>]*>.*?</environment_context>", "", text, flags=re.S)
    request = re.search(r"^## My request:\s*$", text, flags=re.M)
    if request and text.lstrip().startswith("# Files mentioned by the user:"):
        text = text[request.end() :]
    text = re.sub(r"</?image\b[^>]*>", "", text)
    return clean(text)


def antigravity_prompt(value):
    if not isinstance(value, str):
        return ""
    match = re.search(r"<USER_REQUEST>\s*(.*?)\s*</USER_REQUEST>", value, flags=re.S)
    if match:
        return user_prompt(match.group(1))
    text = re.sub(r"<ADDITIONAL_METADATA\b[^>]*>.*?</ADDITIONAL_METADATA>", "", value, flags=re.S)
    return user_prompt(text)


def workspace_path(uri):
    if not isinstance(uri, str) or not uri.strip():
        return ""
    text = uri.strip()
    if text.startswith("file://"):
        return urllib.parse.unquote(urllib.parse.urlparse(text).path)
    return text


def first_workspace(value):
    items = value
    if isinstance(value, str):
        if not value.strip():
            return ""
        try:
            items = json.loads(value)
        except ValueError:
            return workspace_path(value)
    if isinstance(items, list):
        for entry in items:
            path = workspace_path(entry)
            if path:
                return path
    return ""


def record_prompt(rec):
    payload = rec.get("payload", {})
    if rec.get("type") == "event_msg" and payload.get("type") == "user_message":
        return user_prompt(payload.get("message"))
    if (
        rec.get("type") == "response_item"
        and payload.get("type") == "message"
        and payload.get("role") == "user"
    ):
        content = payload.get("content", [])
        if isinstance(content, list):
            return clean(
                " ".join(
                    user_prompt(p.get("text"))
                    for p in content
                    if isinstance(p, dict) and p.get("type") in ("input_text", "text")
                )
            )
    return ""


def oversized_prompt(prefix):
    # Desktop messages put text before image data, which can exceed the record limit.
    try:
        text = prefix.decode("utf-8", errors="replace")
        content = re.search(r'"content"\s*:\s*\[', text)
        if not content:
            return ""
        rec = json.loads(text[: content.end()] + "]}}")
        payload = rec.get("payload", {})
        if (
            rec.get("type") != "response_item"
            or payload.get("type") != "message"
            or payload.get("role") != "user"
        ):
            return ""
        decoder = json.JSONDecoder()
        position = content.end()
        while position < len(text):
            position += len(text[position:]) - len(text[position:].lstrip(" \t\r\n,"))
            try:
                part, position = decoder.raw_decode(text, position)
            except ValueError:
                break
            payload["content"].append(part)
        return record_prompt(rec)
    except (ValueError, TypeError, AttributeError):
        return ""


def route(kind, value="", workspace=""):
    return {"kind": kind, "value": value, "workspace": workspace}


def host_route(env, tty="", owner=None, owner_started=""):
    surface = env.get("CMUX_SURFACE_ID", "")
    if UUID.fullmatch(surface):
        workspace = env.get("CMUX_WORKSPACE_ID", "")
        return route("cmux", surface, workspace if UUID.fullmatch(workspace) else "")
    native = terminal_route(env, tty, owner, owner_started)
    if native:
        return native
    session = env.get("ITERM_SESSION_ID", "").split(":")[-1]
    if UUID.fullmatch(session):
        return route("iterm", session)
    if "warp" in env.get("TERM_PROGRAM", "").lower() or env.get("WARP_IS_LOCAL_SHELL_SESSION"):
        return route("warp")
    return EMPTY


def prepare_storage():
    ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)


def database():
    prepare_storage()
    db = sqlite3.connect(ROOT / "sessions.sqlite3", timeout=4)
    db.row_factory = sqlite3.Row
    db.executescript("""
        CREATE TABLE IF NOT EXISTS sessions(
          id TEXT PRIMARY KEY, agent TEXT, project TEXT, state TEXT, detail TEXT,
          target TEXT, updated REAL, since REAL, pending TEXT, title TEXT);
        CREATE TABLE IF NOT EXISTS activity(
          id INTEGER PRIMARY KEY, session TEXT, stamp REAL, detail TEXT);
        CREATE INDEX IF NOT EXISTS by_session ON activity(session, id);
    """)
    if "title" not in {col[1] for col in db.execute("PRAGMA table_info(sessions)")}:
        with db:
            db.execute("BEGIN IMMEDIATE")
            if "title" not in {col[1] for col in db.execute("PRAGMA table_info(sessions)")}:
                db.execute("ALTER TABLE sessions ADD COLUMN title TEXT")
    return db


def event_spec(name, p):
    tool_call = p.get("toolCall") if isinstance(p.get("toolCall"), dict) else {}
    tool = clean(p.get("tool_name") or tool_call.get("name"), 90)
    data = p.get("tool_input") if isinstance(p.get("tool_input"), dict) else tool_call.get("args")
    if not isinstance(data, dict):
        data = {}
    fingerprint = hashlib.sha256(json.dumps(data, sort_keys=True).encode()).hexdigest()[:20]
    key = tool + "/" + fingerprint
    call_id = p.get("tool_use_id") or p.get("call_id") or tool_call.get("id")
    if isinstance(call_id, str) and call_id:
        key += "/id/" + json.dumps(call_id)
    if name == "PermissionRequest":
        detail = clean(data.get("description") or data.get("command")) or tool or "工具调用"
        return "approval", "审批 · " + detail, key
    if name == "PreToolUse" and tool.split("__")[-1] in ("AskUserQuestion", "ask_question"):
        questions = data.get("questions")
        q = questions[0] if isinstance(questions, list) and questions else {}
        return "input", clean(q.get("question") if isinstance(q, dict) else "") or "等待回答", key
    if name == "Notification":
        typ = p.get("notification_type")
        mapping = {
            "permission_prompt": "approval",
            "elicitation_dialog": "input",
            "elicitation_url_dialog": "input",
            "agent_needs_input": "input",
            "elicitation_response": "resolve",
            "elicitation_complete": "resolve",
        }
        if typ in mapping:
            notice = "notice/input"
            if typ == "permission_prompt":
                notice = key if isinstance(call_id, str) and call_id else "notice/approval"
            return (
                mapping[typ],
                clean(p.get("message")) or NAMES.get(mapping[typ], "已收到回答"),
                notice,
            )
    if name in ("PostToolUse", "PostToolUseFailure", "PermissionDenied"):
        return (
            "resolve",
            ("已拒绝 · " if name == "PermissionDenied" else "已返回 · ") + (tool or "工具"),
            key,
        )
    if name == "Stop" and p.get("terminationReason") == "USER_CANCELED":
        return "done", "本轮已中止", ""
    return {
        "SessionStart": ("unknown", "会话已连接", ""),
        "UserPromptSubmit": ("running", "收到新任务", ""),
        "PreInvocation": ("running", "本轮开始", ""),
        "Stop": ("done", "本轮已结束", ""),
        "SessionEnd": ("closed", "会话已关闭", ""),
    }.get(name)


def record(db, agent, sid, cwd, target, spec, stamp=None, title="", preserve_target=True):
    stamp = stamp or time.time()
    ident = agent + "/" + sid
    action, detail, key = spec
    with db:
        db.execute("BEGIN IMMEDIATE")
        old = db.execute("SELECT * FROM sessions WHERE id=?", (ident,)).fetchone()
        if agent == "Aider" and action == "done" and (not old or old["state"] == "closed"):
            return
        if agent in agent_hooks.EXTENSIONS and old and old["updated"] > stamp:
            return
        pending = json.loads(old["pending"]) if old else {}
        if action in ("approval", "input"):
            # A generic notice is a fallback, not a second request for the same prompt.
            if key.startswith("notice/") and any(k != key and v[0] == action for k, v in pending.items()):
                return
            pending.pop("notice/" + action, None)
            _, _, call_id = key.partition("/id/")
            if call_id:
                key = next((k for k in pending if k.endswith("/id/" + call_id)), key)
            if key not in pending:
                pending[key] = [action, detail, stamp]
        elif action == "resolve":
            removed = None
            if key.startswith("notice/"):
                removed = pending.pop(key, None)
            else:
                fallback, _, call_id = key.partition("/id/")
                matches = [k for k in pending if k == fallback or k.startswith(fallback + "/id/")]
                if call_id:
                    candidates = [k for k in pending if k.endswith("/id/" + call_id)]
                    if not candidates and matches == [fallback]:
                        candidates = matches
                else:
                    candidates = matches
                # Missing IDs can be matched only when exactly one compatible request remains.
                if len(candidates) == 1:
                    removed = pending.pop(candidates[0])
                    pending.pop("notice/" + removed[0], None)
            if not removed and (agent in agent_hooks.EVENTS or agent in agent_hooks.EXTENSIONS):
                return
            if old and old["state"] in ("closed", "done") and not removed:
                return
        else:
            pending.clear()
        status, summary, since = (action if action != "resolve" else "running"), detail, stamp
        if pending:
            status, summary, since = min(pending.values(), key=lambda x: x[2])
        elif old and old["state"] == status and status != "done":
            since = old["since"]
        if old and preserve_target and target["kind"] == "unknown":
            target = json.loads(old["target"])
        project = clean(cwd, 1000) or (old["project"] if old else "")
        db.execute(
            "INSERT OR REPLACE INTO sessions VALUES(?,?,?,?,?,?,?,?,?,?)",
            (
                ident,
                agent,
                project,
                status,
                summary,
                json.dumps(target),
                stamp,
                since,
                json.dumps(pending),
                title or (old["title"] if old else ""),
            ),
        )
        last = db.execute(
            "SELECT detail FROM activity WHERE session=? ORDER BY id DESC LIMIT 1", (ident,)
        ).fetchone()
        if not last or last[0] != detail:
            db.execute(
                "INSERT INTO activity(session,stamp,detail) VALUES(?,?,?)", (ident, stamp, detail)
            )
            db.execute(
                "DELETE FROM activity WHERE session=? AND id NOT IN (SELECT id FROM activity WHERE session=? ORDER BY id DESC LIMIT 14)",
                (ident, ident),
            )


def hook(agent, name=None):
    if agent == "Aider":
        sid = os.environ.get("FOCALWISP_AIDER_SESSION")
        if sid and UUID.fullmatch(sid):
            with contextlib.closing(database()) as db:
                record(db, agent, sid, os.getcwd(), EMPTY, ("done", NAMES["done"], ""))
        return
    p = json.load(sys.stdin)
    if (
        not isinstance(p, dict)
        or p.get("agent_id")
        or p.get("subagent_id")
        or p.get("parentConversationId")
    ):
        return
    sid = clean(p.get("session_id") or p.get("conversationId"), 180)
    event = p.get("hook_event_name") or p.get("hookEventName")
    spec = event_spec(event, p)
    title = ""
    observed_at = None
    if agent in agent_hooks.EVENTS or agent in agent_hooks.EXTENSIONS:
        normalized = agent_hooks.normalize(agent, name or event, p)
        if not normalized:
            return
        sid, action, key, prompt = normalized
        sid = clean(sid, 180)
        title = user_prompt(prompt)
        event = name or event
        spec = (action, NAMES.get(action, NAMES["running"]), clean(key, 220))
        if agent in agent_hooks.EXTENSIONS and isinstance(p.get("observed"), (float, int)):
            observed_at = p["observed"]
    if sid and spec:
        with contextlib.closing(database()) as db:
            target = dict(host_route(os.environ))
            prior = db.execute(
                "SELECT target FROM sessions WHERE id=?", (agent + "/" + sid,)
            ).fetchone()
            observed = json.loads(prior[0]) if prior else {}
            if agent == "Antigravity":
                transcript_path = p.get("transcriptPath") or ""
                cli_tty = controlling_tty()
                cli_mode = (
                    "/antigravity-cli/" in transcript_path
                    or target["kind"] != "unknown"
                    or bool(cli_tty)
                )
                if cli_mode:
                    if not observed.get("owner") or event == "SessionStart":
                        with contextlib.suppress(OSError, subprocess.SubprocessError):
                            observed = hook_owner("Antigravity CLI") or observed
                    target.update(
                        {k: observed[k] for k in ("owner", "owner_started", "tty") if k in observed}
                    )
                    if not target.get("tty") and cli_tty:
                        target["tty"] = cli_tty
                elif target["kind"] == "unknown":
                    target = route("antigravity", sid)
            else:
                if not observed.get("owner") or event in ("SessionStart", "sessionStart"):
                    with contextlib.suppress(OSError, subprocess.SubprocessError):
                        observed = hook_owner(agent) or observed
                target.update(
                    {k: observed[k] for k in ("owner", "owner_started", "tty") if k in observed}
                )
                if not target.get("tty"):
                    target["tty"] = controlling_tty()
            native = terminal_route(
                os.environ, target.get("tty", ""), target.get("owner"), target.get("owner_started", "")
            )
            if native and target["kind"] != "cmux":
                target.update(native)
            if agent == "OpenCode" and (p.get("shared_server") or not target.get("owner")):
                # A shared server's inherited terminal may belong to a different client.
                target = EMPTY
            if agent == "Cursor" and target["kind"] == "unknown" and not target.get("tty"):
                target = route("cursorApp")
            if event == "UserPromptSubmit":
                title = user_prompt(p.get("prompt"))
            elif event == "PreInvocation":
                title = antigravity_prompt(p.get("lastUserInput"))
            cwd = p.get("cwd") or first_workspace(p.get("workspacePaths") or p.get("workspace_roots"))
            record(db, agent, sid, cwd, target, spec, stamp=observed_at, title=title,
                   preserve_target=not (agent == "OpenCode" and p.get("shared_server")))


def hook_file(agent):
    if agent in agent_hooks.EVENTS or agent in agent_hooks.EXTENSIONS:
        return agent_hooks.config_path(agent, HOME, GEMINI)
    if agent == "Claude Code":
        return CLAUDE / "settings.json"
    if agent == "Antigravity":
        return GEMINI / "config" / "hooks.json"
    return CODEX / "hooks.json"


def hook_command(agent):
    return shlex.join([str(BRIDGE.with_name("focalwisp")), "hook", agent])


def matches(entry, command):
    return isinstance(entry, dict) and any(
        isinstance(h, dict) and h.get("command") == command for h in entry.get("hooks", [])
    )


def antigravity_matches(entry, command, grouped):
    if grouped:
        return matches(entry, command)
    return isinstance(entry, dict) and entry.get("command") == command


def owns_hook(command, agent, event=None):
    if not isinstance(command, str):
        return False
    try:
        args = shlex.split(command)
    except ValueError:
        return False
    if event is not None:
        if not args or args[-1] != event:
            return False
        args = args[:-1]
    if args and re.fullmatch(r"python3(?:\.[0-9]+)?", Path(args[0]).name):
        args = args[1:]
        while args and args[0] in ("-B", "-E", "-s", "-S"):
            args = args[1:]
    if len(args) != 3 or args[1:] != ["hook", agent]:
        return False
    entry = args[0]
    return entry in (str(BRIDGE), str(BRIDGE.with_name("focalwisp"))) or any(
        entry.endswith("/FocalWisp.app/Contents/Resources/" + name)
        for name in ("bridge.py", "focalwisp")
    )


def remove_hooks(cfg, agent):
    changed = False

    def prune(entries):
        nonlocal changed
        kept = []
        for entry in entries:
            if not isinstance(entry, dict):
                kept.append(entry)
                continue
            handlers = entry.get("hooks")
            if isinstance(handlers, list):
                remaining = [h for h in handlers if not (
                    isinstance(h, dict) and h.get("type", "command") == "command"
                    and owns_hook(h.get("command"), agent)
                )]
                if len(remaining) != len(handlers):
                    changed = True
                    if remaining:
                        kept.append(dict(entry, hooks=remaining))
                    continue
            elif entry.get("type", "command") == "command" and owns_hook(entry.get("command"), agent):
                changed = True
                continue
            kept.append(entry)
        return kept

    for name in (("focalwisp",) if agent == "Antigravity" else ("hooks",)):
        block = cfg.get(name)
        if not isinstance(block, dict):
            continue
        block_changed = False
        for event, entries in list(block.items()):
            if not isinstance(entries, list):
                continue
            kept = prune(entries)
            if kept == entries:
                continue
            block_changed = True
            if kept:
                block[event] = kept
            else:
                del block[event]
        if block_changed and (not block or (agent == "Antigravity" and set(block) <= {"enabled"})):
            del cfg[name]
    return changed


def migrate_legacy_hooks(cfg, agent, command):
    changed = False

    def rewrite(value):
        nonlocal changed
        if isinstance(value, dict):
            previous = value.get("command")
            if isinstance(previous, str):
                if previous != command and owns_hook(previous, agent):
                    value["command"] = command
                    changed = True
            for child in value.values():
                if isinstance(child, (dict, list)):
                    rewrite(child)
        elif isinstance(value, list):
            for child in value:
                rewrite(child)

    rewrite(cfg)
    return changed


def hook_settings(path, agent=""):
    data = json.loads(path.read_text()) if path.exists() else {}
    if not isinstance(data, dict):
        raise ValueError("现有 hooks 配置格式无法识别")
    if agent == "Antigravity":
        if not isinstance(data.get("focalwisp", {}), dict):
            raise ValueError("现有 hooks 配置格式无法识别")
        return data
    if not isinstance(data.get("hooks", {}), dict):
        raise ValueError("现有 hooks 配置格式无法识别")
    return data


def configured(agent):
    try:
        if agent in agent_hooks.EXTENSIONS:
            path = hook_file(agent)
            if not path.is_file():
                return False
            data = path.read_text()
            return any(data == agent_hooks.extension_text(agent, BRIDGE.with_name("focalwisp"), v)
                       for v in ((False, True) if agent == "OpenCode" else (False,)))
        cfg = hook_settings(hook_file(agent), agent)
        if agent in agent_hooks.EVENTS:
            return all(agent_hooks.hook_entry(agent, hook_command(agent), event)
                       in cfg.get("hooks", {}).get(event, []) for event in agent_hooks.EVENTS[agent])
        command = hook_command(agent)
        if agent == "Antigravity":
            block = cfg.get("focalwisp", {})
            if block.get("enabled", True) is False:
                return False
            return all(
                any(
                    antigravity_matches(entry, command, event in ANTIGRAVITY_GROUPED_HOOKS)
                    for entry in block.get(event, [])
                )
                for event in HOOKS[agent]
            )
        hooks = cfg.get("hooks", {})
        return all(
            any(matches(entry, command) for entry in hooks.get(event, []))
            for event in HOOKS[agent]
        )
    except (OSError, ValueError, TypeError):
        return False


def add_hooks(cfg, agent):
    command = hook_command(agent)
    changed = migrate_legacy_hooks(cfg, agent, command)
    if agent == "Antigravity":
        block = cfg.setdefault("focalwisp", {})
        if block.get("enabled") is False:
            block["enabled"] = True
            changed = True
        for event in HOOKS[agent]:
            entries = block.setdefault(event, [])
            if not isinstance(entries, list):
                raise ValueError("现有 hook 列表格式无法识别")
            grouped = event in ANTIGRAVITY_GROUPED_HOOKS
            if not any(antigravity_matches(entry, command, grouped) for entry in entries):
                handler = {"type": "command", "command": command, "timeout": 10}
                entries.append({"matcher": "*", "hooks": [handler]} if grouped else handler)
                changed = True
    else:
        hooks = cfg.setdefault("hooks", {})
        for event in HOOKS[agent]:
            entries = hooks.setdefault(event, [])
            if not isinstance(entries, list):
                raise ValueError("现有 hook 列表格式无法识别")
            if not any(matches(entry, command) for entry in entries):
                item = {"hooks": [{"type": "command", "command": command}]}
                if event == "PreToolUse":
                    item["matcher"] = "AskUserQuestion"
                entries.append(item)
                changed = True
    return changed


def install(agent):
    return update_hooks(agent, remove=False)


def uninstall(agent):
    return update_hooks(agent, remove=True)


def update_hooks(agent, remove):
    path = hook_file(agent)
    if remove and not path.exists():
        return False
    if not remove:
        path.parent.mkdir(parents=True, exist_ok=True)
    prepare_storage()
    with (ROOT / "config.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if agent in agent_hooks.EXTENSIONS:
            return agent_hooks.edit_extension(path, agent, BRIDGE.with_name("focalwisp"), remove)
        if path.is_symlink():
            path = path.resolve()
        before = path.read_bytes() if path.exists() else None
        cfg = hook_settings(path, agent)
        if agent in agent_hooks.EVENTS:
            changed = agent_hooks.edit_hooks(cfg, agent, hook_command(agent), owns_hook, remove)
        else:
            changed = remove_hooks(cfg, agent) if remove else add_hooks(cfg, agent)
        if changed:
            fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=".focalwisp-")
            try:
                with os.fdopen(fd, "w") as out:
                    json.dump(cfg, out, ensure_ascii=False, indent=2)
                    out.write("\n")
                if before is not None:
                    os.chmod(tmp, path.stat().st_mode & 0o777)
                    backup = ROOT / (
                        "backup-" + agent.replace(" ", "") + "-" + uuid.uuid4().hex + ".json"
                    )
                    backup.write_bytes(before)
                if (path.read_bytes() if path.exists() else None) != before:
                    raise ValueError("配置刚被其他程序修改，请重试")
                os.replace(tmp, path)
            finally:
                if os.path.exists(tmp):
                    os.unlink(tmp)

    return changed


def item(ident, agent, project, title, state, detail, target, updated, since, history):
    return dict(
        id=ident,
        agent=agent,
        project=project,
        title=title,
        state=state,
        detail=detail,
        target=target,
        updated=updated,
        since=since,
        history=history,
    )


def waiting_request(key, state, detail, since):
    return dict(state=state, detail=detail, since=since,
                requestID=hashlib.sha256(str(key).encode()).hexdigest()[:20])


def stored(db, now):
    pending_rows = db.execute(
        """SELECT * FROM sessions WHERE state IN ('input','approval') OR
           (state IN ('unknown','running') AND updated<=? AND json_extract(target,'$.owner') IS NOT NULL)
           ORDER BY updated DESC""", (now - RECENT_SECONDS,)
    ).fetchall()
    recent_rows = db.execute(
        "SELECT * FROM sessions WHERE state NOT IN ('closed','input','approval') AND updated>? ORDER BY updated DESC LIMIT 250",
        (now - RECENT_SECONDS,),
    ).fetchall()
    rows = pending_rows + recent_rows
    result = {}
    for r in rows:
        history = [
            dict(stamp=x[0], detail=x[1])
            for x in db.execute(
                "SELECT stamp,detail FROM activity WHERE session=? ORDER BY id DESC LIMIT 14",
                (r["id"],),
            )
        ]
        title = r["title"] or ""
        if title.startswith("<task-notification>"):
            title = ""
        session = item(
            r["id"],
            r["agent"],
            r["project"],
            title or Path(r["project"]).name or r["agent"],
            r["state"],
            r["detail"],
            json.loads(r["target"]),
            r["updated"],
            r["since"],
            history,
        )
        if r["state"] in ("approval", "input"):
            pending = json.loads(r["pending"] or "{}")
            if pending:
                session["pendingRequests"] = [
                    waiting_request(key, *request)
                    for key, request in sorted(pending.items(), key=lambda pair: pair[1][2])
                ]
        result[r["id"]] = session
    return result


def timestamp(text):
    try:
        return datetime.datetime.fromisoformat(text.replace("Z", "+00:00")).timestamp()
    except (ValueError, TypeError, AttributeError):
        return 0.0


class TranscriptReader:
    def __init__(self):
        self.identity = None
        self.offset = 0
        self.modified = 0
        self.observed_size = 0
        self.anchor = b""
        self.skipping = False
        self.skipped_prompt = ""
        self.title = ""
        self.status = "unknown"
        self.detail = "近期本地对话"
        self.since = 0
        self.history = []
        self.pending = {}

    def read(self, path):
        with open(path, "rb") as log:
            stat = os.fstat(log.fileno())
            identity = (stat.st_dev, stat.st_ino)
            log.seek(max(0, self.offset - len(self.anchor)))
            changed = log.read(len(self.anchor)) != self.anchor
            if (
                identity != self.identity
                or stat.st_size < self.observed_size
                or changed
                or (stat.st_size == self.observed_size and stat.st_mtime_ns != self.modified)
            ):
                self.__init__()
                self.identity = identity
                self.since = stat.st_mtime
            log.seek(self.offset)
            while log.tell() < stat.st_size:
                start = log.tell()
                line = log.readline(min(160001, stat.st_size - start))
                if not line:
                    break
                complete = line.endswith(b"\n")
                if self.skipping or len(line) > 160000:
                    if not self.skipping:
                        self.skipped_prompt = oversized_prompt(line)
                    self.skipping = not complete
                    if complete:
                        if self.skipped_prompt:
                            self.title = self.skipped_prompt
                        self.skipped_prompt = ""
                    self.offset = log.tell()
                    continue
                if not complete:
                    break
                self.consume(line, stat.st_mtime)
                self.offset = log.tell()
            log.seek(max(0, self.offset - 64))
            self.anchor = log.read(min(64, self.offset))
            self.modified = stat.st_mtime_ns
            self.observed_size = stat.st_size
        if self.pending:
            detail, since = next(iter(self.pending.values()))
            return "input", detail, since, list(reversed(self.history))
        return self.status, self.detail, self.since, list(reversed(self.history))

    def consume(self, line, modified):
        if b'"type"' not in line:
            return
        try:
            rec = json.loads(line)
        except (ValueError, UnicodeError):
            return
        if not isinstance(rec, dict) or not isinstance(rec.get("payload"), dict):
            return
        payload = rec["payload"]
        prompt = record_prompt(rec)
        if prompt:
            self.title = prompt
        stamp = timestamp(rec.get("timestamp")) or modified
        typ = payload.get("type")
        note = ""
        if rec.get("type") == "event_msg":
            if typ in ("task_started", "turn_started"):
                self.status, note, self.pending = "running", "本轮开始", {}
            if typ in ("turn_aborted", "task_complete", "turn_complete"):
                self.status = "done"
                note = "本轮已中止" if typ == "turn_aborted" else "本轮已结束"
                self.pending.clear()
        if rec.get("type") == "response_item":
            cid = payload.get("call_id")
            if (
                typ == "function_call"
                and cid
                and payload.get("name", "").split(".")[-1] == "request_user_input"
            ):
                try:
                    questions = json.loads(payload.get("arguments", "{}")).get("questions", [])
                    note = clean(questions[0]["question"]) or "等待回答"
                except (ValueError, TypeError, IndexError, KeyError):
                    note = "等待回答"
                self.pending[cid] = (note, stamp)
            elif typ == "function_call_output" and cid in self.pending:
                del self.pending[cid]
                self.status, note = "running", "已收到回答"
        if note:
            self.detail, self.since = note, stamp
            self.history.append(dict(stamp=stamp, detail=note))
            self.history = self.history[-12:]


@snapshot_cache(80)
def transcript_reader(path):
    return TranscriptReader()


def transcript(path, size, modified):
    return transcript_reader(path).read(path)


def pending_questions(reader):
    return [waiting_request(key, "input", *question) for key, question in reader.pending.items()]


def desktop(result, now):
    files = sorted(
        CODEX.glob("state_*.sqlite"),
        key=lambda p: int(p.stem[6:]) if p.stem[6:].isdigit() else -1,
        reverse=True,
    )
    if not files:
        return
    with contextlib.closing(
        sqlite3.connect(files[0].as_uri() + "?mode=ro", uri=True, timeout=0.2)
    ) as db:
        columns = {r[1] for r in db.execute("PRAGMA table_info(threads)")}
        if (
            not {
                "originator",
                "rollout_path",
                "title",
                "cwd",
                "source",
                "archived",
                "updated_at",
                "id",
            }
            <= columns
        ):
            return
        rows = db.execute(
            """SELECT id,rollout_path,title,cwd,updated_at FROM threads
            WHERE archived=0 AND source='vscode' AND originator IN ('Codex Desktop','codex_work_desktop')
            AND updated_at>? ORDER BY updated_at DESC LIMIT 28""",
            (int(now - RECENT_SECONDS),),
        ).fetchall()
    for sid, path, title, cwd, updated in rows:
        if not UUID.fullmatch(sid):
            continue
        status, detail, since, history = "unknown", "近期本地对话", updated, []
        latest_prompt = ""
        pending = []
        if path:
            try:
                log = Path(path)
                info = log.stat()
                status, detail, since, history = transcript(path, info.st_size, info.st_mtime)
                reader = transcript_reader(path)
                latest_prompt = reader.title
                pending = pending_questions(reader)
                updated = max(updated, info.st_mtime)
            except OSError:
                pass
        ident = "Codex/" + sid
        old = result.get(ident)
        if old and old["target"]["kind"] not in ("unknown", "codex"):
            continue
        if old and (old["updated"] >= since or status == "unknown"):
            status, detail, since = old["state"], old["detail"], old["since"]
            pending = old.get("pendingRequests")
        if old:
            history = sorted(old["history"] + history, key=lambda e: e["stamp"], reverse=True)[:14]
            updated = max(updated, old["updated"])
        if status == "running" and now - updated > 1800:
            status, detail = "unknown", "最近 30 分钟没有新的活动记录"
        result[ident] = item(
            ident,
            "Codex",
            cwd,
            latest_prompt or (old["title"] if old else "") or clean(title, 100) or Path(cwd).name,
            status,
            detail,
            route("codex", sid),
            updated,
            since,
            history,
        )
        if pending:
            result[ident]["pendingRequests"] = pending


def oversized_antigravity_prompt(prefix):
    try:
        text = prefix.decode("utf-8", errors="replace")
        if '"USER_INPUT"' not in text:
            return ""
        content = re.search(r'"content"\s*:\s*"', text)
        if not content:
            return ""
        raw = text[content.end() :]
        end = raw.find("</USER_REQUEST>")
        if end != -1:
            snippet = raw[: end + len("</USER_REQUEST>")]
            try:
                decoded = json.loads('"' + snippet + '"')
            except ValueError:
                decoded = snippet.replace("\\n", "\n")
            return antigravity_prompt(decoded)
        return ""
    except (ValueError, TypeError, AttributeError):
        return ""


class AntigravityTranscriptReader:
    def __init__(self):
        self.identity = None
        self.offset = 0
        self.modified = 0
        self.observed_size = 0
        self.anchor = b""
        self.skipping = False
        self.skipped_prompt = ""
        self.title = ""
        self.status = "unknown"
        self.detail = "近期本地对话"
        self.since = 0
        self.history = []
        self.pending = {}

    def read(self, path):
        with open(path, "rb") as log:
            stat = os.fstat(log.fileno())
            identity = (stat.st_dev, stat.st_ino)
            log.seek(max(0, self.offset - len(self.anchor)))
            changed = log.read(len(self.anchor)) != self.anchor
            if (
                identity != self.identity
                or stat.st_size < self.observed_size
                or changed
                or (stat.st_size == self.observed_size and stat.st_mtime_ns != self.modified)
            ):
                self.__init__()
                self.identity = identity
                self.since = stat.st_mtime
            log.seek(self.offset)
            while log.tell() < stat.st_size:
                start = log.tell()
                line = log.readline(min(160001, stat.st_size - start))
                if not line:
                    break
                complete = line.endswith(b"\n")
                if self.skipping or len(line) > 160000:
                    if not self.skipping:
                        self.skipped_prompt = oversized_antigravity_prompt(line)
                    self.skipping = not complete
                    if complete:
                        if self.skipped_prompt:
                            self.title = self.skipped_prompt
                        self.skipped_prompt = ""
                    self.offset = log.tell()
                    continue
                if not complete:
                    break
                self.consume(line, stat.st_mtime)
                self.offset = log.tell()
            log.seek(max(0, self.offset - 64))
            self.anchor = log.read(min(64, self.offset))
            self.modified = stat.st_mtime_ns
            self.observed_size = stat.st_size
        if self.pending:
            detail, since = next(iter(self.pending.values()))
            return "input", detail, since, list(reversed(self.history))
        return self.status, self.detail, self.since, list(reversed(self.history))

    def consume(self, line, modified):
        if b'"type"' not in line:
            return
        try:
            rec = json.loads(line)
        except (ValueError, UnicodeError):
            return
        if not isinstance(rec, dict):
            return
        stamp = timestamp(rec.get("created_at")) or modified
        source = rec.get("source")
        typ = rec.get("type")
        rec_status = rec.get("status")
        note = ""
        if source == "USER_EXPLICIT" and typ == "USER_INPUT":
            prompt = antigravity_prompt(rec.get("content"))
            if prompt:
                self.title = prompt
            self.status, note, self.pending = "running", "本轮开始", {}
        elif source == "MODEL" and typ == "PLANNER_RESPONSE":
            calls = rec.get("tool_calls")
            if isinstance(calls, list) and calls:
                asked = False
                for idx, tc in enumerate(calls):
                    if not isinstance(tc, dict):
                        continue
                    tname = str(tc.get("name", "")).split("__")[-1].split(".")[-1]
                    if tname in ("ask_question", "AskUserQuestion"):
                        args = tc.get("args") or {}
                        if isinstance(args, str):
                            try:
                                args = json.loads(args)
                            except ValueError:
                                args = {}
                        questions = args.get("questions") if isinstance(args, dict) else None
                        if isinstance(questions, str):
                            try:
                                questions = json.loads(questions)
                            except ValueError:
                                questions = None
                        q = questions[0] if isinstance(questions, list) and questions else {}
                        qtext = clean(q.get("question") if isinstance(q, dict) else "") or "等待回答"
                        key = str(tc.get("id") or f"{rec.get('step_index', 0)}:{idx}")
                        self.pending[key] = (qtext, stamp)
                        note = qtext
                        asked = True
                if not asked:
                    self.status = "running"
            elif rec_status == "DONE":
                self.status, note = "done", "本轮已结束"
                self.pending.clear()
            elif rec_status in ("CANCELED", "CANCELLED"):
                self.status, note = "done", "本轮已中止"
                self.pending.clear()
        elif source == "MODEL" and typ == "GENERIC":
            if self.pending:
                self.pending.clear()
                self.status, note = "running", "已收到回答"
            elif rec_status == "RUNNING":
                self.status = "running"
        if note:
            self.detail, self.since = note, stamp
            self.history.append(dict(stamp=stamp, detail=note))
            self.history = self.history[-12:]


@snapshot_cache(80)
def antigravity_transcript_reader(path):
    return AntigravityTranscriptReader()


def antigravity_status(raw, step_count=0):
    if raw in ("CASCADE_RUN_STATUS_RUNNING", "CASCADE_RUN_STATUS_CANCELLING"):
        return "running", "本轮开始"
    if raw == "CASCADE_RUN_STATUS_WAITING_FOR_USER":
        return "input", "等待回答"
    if raw == "CASCADE_RUN_STATUS_IDLE" and step_count > 0:
        return "done", "本轮已结束"
    return "unknown", "近期本地对话"


def antigravity_desktop(result, now):
    cutoff = now - RECENT_SECONDS
    roots = [
        (GEMINI / "antigravity", False),
        (GEMINI / "antigravity-ide", False),
        (GEMINI / "antigravity-cli", True),
    ]
    candidates = {}
    subagents = set()
    source_ids = {ident.split("/", 1)[1] for ident in result if ident.startswith("Antigravity/")}
    transcripts = {}
    for root, _ in roots:
        logs = {}
        for path in (root / "brain").glob("*/.system_generated/logs/transcript.jsonl"):
            sid = path.parents[2].name
            if not UUID.fullmatch(sid):
                continue
            try:
                modified = path.stat().st_mtime
            except OSError:
                continue
            if modified >= cutoff:
                logs[sid] = (path, modified)
        transcripts[root] = logs
        source_ids.update(logs)

    for root, root_is_cli in roots:
        if not root.is_dir():
            continue
        db_path = root / "conversation_summaries.db"
        if db_path.exists():
            with contextlib.closing(
                sqlite3.connect(db_path.as_uri() + "?mode=ro", uri=True, timeout=0.2)
            ) as db:
                columns = {r[1] for r in db.execute("PRAGMA table_info(conversation_summaries)")}
                if {"conversation_id", "last_modified_time"} <= columns:
                    want = [
                        "conversation_id",
                        "title",
                        "workspace_uris",
                        "status",
                        "source",
                        "parent_conversation_id",
                        "nesting_depth",
                        "killed",
                        "step_count",
                        "last_modified_time",
                        "last_user_input_time",
                    ]
                    select = ", ".join(c if c in columns else "'' AS " + c for c in want)
                    rows = db.execute(
                        f"SELECT {select} FROM conversation_summaries ORDER BY last_modified_time DESC LIMIT 60"
                    ).fetchall()
                    # Hooks and transcripts can outlive the recent index window that identifies their parent.
                    missing = sorted(source_ids.difference(row[0] for row in rows))
                    for offset in range(0, len(missing), 500):
                        ids = missing[offset : offset + 500]
                        marks = ",".join("?" for _ in ids)
                        rows.extend(db.execute(
                            f"SELECT {select} FROM conversation_summaries WHERE conversation_id IN ({marks})", ids
                        ))
                    for row in rows:
                        (
                            sid,
                            title,
                            uris,
                            raw_status,
                            source,
                            parent_id,
                            depth,
                            killed,
                            steps,
                            modified_str,
                            user_time_str,
                        ) = row
                        if not UUID.fullmatch(str(sid or "")):
                            continue
                        try:
                            is_sub = bool(parent_id) or int(depth or 0) > 0
                        except (ValueError, TypeError):
                            is_sub = bool(parent_id)
                        if is_sub:
                            subagents.add(sid)
                            continue
                        if killed:
                            continue
                        mod = timestamp(modified_str)
                        if mod < cutoff:
                            continue
                        try:
                            step_count = int(steps or 0)
                        except (ValueError, TypeError):
                            step_count = 0
                        tpath = root / "brain" / sid / ".system_generated" / "logs" / "transcript.jsonl"
                        has_transcript = tpath.exists()
                        if not raw_status and not has_transcript:
                            continue
                        is_cli = root_is_cli or source == "CORTEX_TRAJECTORY_SOURCE_CLI"
                        db_state, db_detail = antigravity_status(raw_status, step_count or (1 if has_transcript else 0))
                        entry = candidates.get(sid)
                        cwd = first_workspace(uris)
                        db_title = clean(title, 100)
                        user_ts = timestamp(user_time_str)
                        rank = (
                            1 if has_transcript else 0,
                            1 if raw_status else 0,
                            0 if root_is_cli else 1,
                            mod,
                        )
                        if not entry or rank > entry["rank"]:
                            prev = entry or {}
                            candidates[sid] = dict(
                                rank=rank,
                                db_title=db_title or prev.get("db_title", ""),
                                cwd=cwd or prev.get("cwd", ""),
                                db_state=db_state,
                                db_detail=db_detail,
                                db_mod=max(mod, prev.get("db_mod", 0)),
                                user_ts=max(user_ts, prev.get("user_ts", 0)),
                                is_cli=is_cli if has_transcript or not prev else prev.get("is_cli", is_cli),
                                transcript=str(tpath) if has_transcript else prev.get("transcript", ""),
                            )
                        else:
                            if not entry["db_title"] and db_title:
                                entry["db_title"] = db_title
                            if not entry["cwd"] and cwd:
                                entry["cwd"] = cwd
                            if not entry["transcript"] and has_transcript:
                                entry["transcript"] = str(tpath)
        for sid, (tpath, modified) in transcripts[root].items():
            if sid not in candidates:
                candidates[sid] = dict(
                    rank=(1, 0, 0 if root_is_cli else 1, modified),
                    db_title="",
                    cwd="",
                    db_state="unknown",
                    db_detail="近期本地对话",
                    db_mod=modified,
                    user_ts=0,
                    is_cli=root_is_cli,
                    transcript=str(tpath),
                )
            elif not candidates[sid]["transcript"]:
                candidates[sid]["transcript"] = str(tpath)

    for sid in subagents:
        result.pop("Antigravity/" + sid, None)
        candidates.pop(sid, None)

    for sid, info in sorted(
        candidates.items(), key=lambda pair: pair[1]["db_mod"], reverse=True
    )[:28]:
        t_status, t_detail, t_since, history, latest_prompt = (
            "unknown",
            "近期本地对话",
            info["db_mod"],
            [],
            "",
        )
        updated = info["db_mod"]
        tpath = info["transcript"]
        pending = []
        if tpath:
            try:
                tstat = Path(tpath).stat()
                reader = antigravity_transcript_reader(tpath)
                t_status, t_detail, t_since, history = reader.read(tpath)
                latest_prompt = reader.title
                pending = pending_questions(reader)
                updated = max(updated, tstat.st_mtime)
            except OSError:
                pass
        status, detail, since = t_status, t_detail, t_since
        db_state = info["db_state"]
        if t_status == "input":
            if db_state == "done" and info["db_mod"] > t_since + 2:
                status, detail, since = "done", "本轮已结束", info["db_mod"]
        elif db_state == "running" and now - updated <= 1800:
            status = "running"
            detail = t_detail if t_status == "running" else info["db_detail"]
            since = t_since if t_status == "running" else (info["user_ts"] or info["db_mod"])
        elif db_state == "input":
            status, detail, since = "input", info["db_detail"], info["db_mod"]
        elif db_state == "done":
            if t_status != "done":
                status, detail = "done", info["db_detail"]
                since = t_since or info["db_mod"]
        elif status == "unknown" and db_state != "unknown":
            status, detail, since = db_state, info["db_detail"], info["db_mod"]

        ident = "Antigravity/" + sid
        old = result.get(ident)
        cwd = info["cwd"] or (old["project"] if old else "")
        target = route("antigravity", sid) if not info["is_cli"] else EMPTY
        if old and old["target"]["kind"] not in ("unknown", "antigravity"):
            target = old["target"]
        if old:
            if (old["updated"] >= since or status == "unknown") and not (
                db_state == "running" and info["db_mod"] > old["updated"] + 1
            ):
                status, detail, since = old["state"], old["detail"], old["since"]
                pending = old.get("pendingRequests")
            history = sorted(old["history"] + history, key=lambda e: e["stamp"], reverse=True)[:14]
            updated = max(updated, old["updated"])
        if status == "running" and now - updated > 1800:
            status, detail = "unknown", "最近 30 分钟没有新的活动记录"
        agent = "Antigravity CLI" if info["is_cli"] else "Antigravity"
        title = (
            latest_prompt
            or (old["title"] if old else "")
            or info["db_title"]
            or Path(cwd).name
            or agent
        )
        result[ident] = item(
            ident,
            agent,
            cwd,
            title,
            status,
            detail,
            target,
            updated,
            since,
            history,
        )
        if status in ("approval", "input") and pending:
            result[ident]["pendingRequests"] = pending
    return {"Antigravity/" + sid for sid in subagents}


def cmux_bin():
    return next(
        (
            p
            for p in (
                "/Applications/cmux.app/Contents/Resources/bin/cmux",
                "/opt/homebrew/bin/cmux",
                "/usr/local/bin/cmux",
            )
            if os.access(p, os.X_OK)
        ),
        None,
    )


def cmux_notifications(result, now):
    paths = [
        HOME / ".local/state/cmux/cmux.sock",
        Path("/tmp/cmux.sock"),
        HOME / (".local/state/cmux/cmux-%d.sock" % os.getuid()),
        Path("/tmp/cmux-%d.sock" % os.getuid()),
    ]
    if os.environ.get("CMUX_SOCKET_PATH"):
        paths.insert(0, Path(os.environ["CMUX_SOCKET_PATH"]))
    if not any(p.exists() for p in paths) or not cmux_bin():
        return
    proc = subprocess.run(
        [cmux_bin(), "--json", "--id-format", "uuids", "list-notifications"],
        capture_output=True,
        timeout=2,
    )
    if proc.returncode:
        message = proc.stderr.decode(errors="replace")
        if "拒绝" in message or "denied" in message.lower():
            raise OSError("通知接口仅允许 cmux 内进程访问")
        return
    data = json.loads(proc.stdout)
    notes = data.get("notifications", []) if isinstance(data, dict) else data
    if not isinstance(notes, list):
        return
    known = {s["target"]["value"] for s in result.values() if s["target"]["kind"] == "cmux"}
    for n in notes[:40]:
        if not isinstance(n, dict) or n.get("is_read", n.get("read", False)):
            continue
        nid = n.get("id", "")
        surface = n.get("surface_id") or n.get("tab_id") or ""
        if not UUID.fullmatch(str(nid)) or surface in known:
            continue
        detail = clean(n.get("body")) or "收到一条 cmux 通知"
        stamp = timestamp(n.get("created_at")) or 0
        ident = "cmux/" + nid
        result[ident] = item(
            ident,
            "cmux",
            "",
            clean(n.get("title")) or "终端通知",
            "unknown",
            detail,
            route("cmuxNotice", nid),
            stamp,
            stamp,
            [dict(stamp=stamp, detail=detail)] if stamp else [],
        )


def track(agent, command, child_umask=-1):
    if not command:
        raise ValueError("请指定启动命令")
    sid = str(uuid.uuid4())
    tty = controlling_tty()
    target = dict(host_route(os.environ, tty, os.getpid()), tty=tty, owner=os.getpid())
    if (
        target["kind"] == "unknown"
        and os.environ.get("TERM_PROGRAM") == "iTerm.app"
        and os.isatty(0)
    ):
        target.update(kind="iterm", value=os.ttyname(0))
    with contextlib.closing(database()) as db:
        record(db, agent, sid, os.getcwd(), target, ("unknown", "已连接终端，等待状态事件", ""))
        try:
            env = None
            if agent == "Aider":
                env = dict(os.environ, FOCALWISP_AIDER_SESSION=sid)
                if Path(command[0]).name == "aider" and not agent_sessions.aider_has_notifier(command, env, HOME):
                    command = [*command, "--notifications", "--notifications-command", hook_command(agent)]
            proc = subprocess.Popen(command, umask=child_umask, env=env)
            while True:
                try:
                    return proc.wait()
                except KeyboardInterrupt:
                    if proc.poll() is not None:
                        return proc.returncode
        finally:
            record(db, agent, sid, os.getcwd(), target, ("closed", "会话已关闭", ""))


def snapshot(db):
    now = time.time()
    sessions = stored(db, now)
    excluded = set()
    stale_hooks = {ident: row for ident, row in sessions.items()
                   if row["state"] == "running" and now - row["updated"] > 1800}
    issues = []
    sources = [(desktop, "Codex App"), (antigravity_desktop, "Antigravity")]
    for label, reader in agent_sessions.READERS:
        sources.append((functools.partial(reader, HOME, item=item, names=NAMES, prompt=user_prompt), label))
    sources.append((cmux_notifications, "cmux"))
    for fn, label in sources:
        try:
            excluded.update(fn(sessions, now) or ())
        except (OSError, ValueError, TypeError, KeyError, AttributeError, sqlite3.Error, subprocess.SubprocessError) as e:
            issues.append(label + " · " + str(e)[:150])
    try:
        add_sessions(sessions, item, route)
    except (OSError, subprocess.SubprocessError) as e:
        issues.append("终端发现 · " + str(e)[:120])
    for ident, row in stale_hooks.items():
        if sessions.get(ident) is row and row["state"] == "running" and not row.get("hasLiveProcess"):
            row.update(state="unknown", detail="最近 30 分钟没有新的活动记录")
    for ident, row in list(sessions.items()):
        if row["state"] == "unknown" and not row.get("hasLiveProcess") and row["updated"] <= now - RECENT_SECONDS:
            del sessions[ident]
    release_unused()
    return dict(
        sessions=sorted(
            sessions.values(),
            key=lambda s: (s["state"] not in ("approval", "input"), -s["updated"]),
        ),
        excludedSessionIDs=sorted(excluded),
        claude=configured("Claude Code"),
        codex=configured("Codex"),
        antigravity=configured("Antigravity"),
        connections={agent: configured(agent) for agent in (*agent_hooks.EVENTS, *agent_hooks.EXTENSIONS)},
        issues=issues,
    )


def prune_storage(db, sessions, now):
    keep = {s["id"] for s in sessions if s.get("hasLiveProcess") or s["state"] in ("running", "approval", "input")}
    with db:
        db.execute("BEGIN IMMEDIATE")
        rows = db.execute("SELECT id FROM sessions WHERE updated<? AND state NOT IN ('input','approval')",
                          (now - 7 * 86400,))
        while True:
            batch = rows.fetchmany(250)
            if not batch:
                break
            expired = [row for row in batch if row[0] not in keep]
            db.executemany("DELETE FROM activity WHERE session=?", expired)
            db.executemany("DELETE FROM sessions WHERE id=?", expired)


def main():
    inherited_umask = os.umask(0o077)
    parser = argparse.ArgumentParser(prog="focalwisp")
    sub = parser.add_subparsers(dest="action", required=True)
    connectable = [*HOOKS, *agent_hooks.EVENTS, *agent_hooks.EXTENSIONS]
    hook_parser = sub.add_parser("hook")
    hook_parser.add_argument("agent", choices=[*connectable, "Aider"])
    hook_parser.add_argument("event", nargs="?")
    sub.add_parser("connect").add_argument("agent", choices=connectable)
    sub.add_parser("disconnect").add_argument("agent", choices=[*connectable, "all"])
    for name in ("snapshot", "watch"):
        sub.add_parser(name)
    run = sub.add_parser("run")
    run.add_argument("agent")
    run.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    if args.action == "hook":
        try:
            hook(args.agent, args.event)
        except (ValueError, OSError, sqlite3.Error, TypeError):
            # Observers must leave the harness approval flow untouched even if local storage is unavailable.
            pass
        if args.agent == "Antigravity":
            print("{}", flush=True)
        return 0
    elif args.action == "connect":
        install(args.agent)
    elif args.action == "disconnect":
        errors = []
        for agent in connectable if args.agent == "all" else [args.agent]:
            try:
                uninstall(agent)
            except (ValueError, OSError) as error:
                errors.append(agent + ": " + str(error))
        if errors:
            raise ValueError("\n".join(errors))
    elif args.action == "run":
        return track(args.agent, args.command, child_umask=inherited_umask)
    else:
        with contextlib.closing(database()) as db:
            previous_digest = None
            next_cleanup = 0
            while True:
                frame = snapshot(db)
                if time.monotonic() >= next_cleanup:
                    prune_storage(db, frame["sessions"], time.time())
                    next_cleanup = time.monotonic() + 3600
                msg = json.dumps(frame, ensure_ascii=False, separators=(",", ":"))
                digest = hashlib.sha256(msg.encode()).digest()
                if digest != previous_digest:
                    print(msg, flush=True)
                    previous_digest = digest
                del frame, msg
                if args.action == "snapshot":
                    break
                time.sleep(5)


if __name__ == "__main__":
    try:
        sys.exit(main() or 0)
    except BrokenPipeError:
        pass
    except (sqlite3.Error, OSError, ValueError) as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
