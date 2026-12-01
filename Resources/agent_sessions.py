import contextlib
import datetime
from session_cache import RECENT_SECONDS, snapshot_cache
import json
import os
from pathlib import Path
import re
import sqlite3

from zstd_reader import open_log


MAX_LOG = 64 * 1024 * 1024


def timestamp(value):
    if isinstance(value, (int, float)):
        return value / 1000 if value > 10**11 else value
    if isinstance(value, str):
        try:
            return datetime.datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp()
        except ValueError:
            pass
    return 0


def recent(paths, now):
    entries = []
    for path in paths:
        try:
            stat = path.stat()
        except OSError:
            continue
        if stat.st_mtime >= now - RECENT_SECONDS:
            entries.append((stat.st_mtime_ns, path, stat.st_size, stat.st_ino))
    return sorted(entries, reverse=True)[:28]


def text_content(parts):
    if isinstance(parts, str):
        return parts
    if isinstance(parts, list):
        return " ".join(p["text"][:2048] for p in parts if isinstance(p, dict)
                        and p.get("type") in ("text", "input_text") and isinstance(p.get("text"), str))
    return ""


def put(result, item, names, agent, sid, cwd, title, state, since, updated, now, target=None, history=()):
    if not isinstance(sid, str) or not sid or not since:
        return
    ident = agent + "/" + sid
    if ident in result:
        return
    if state == "running" and now - updated > 1800:
        state = "unknown"
    detail = names[state]
    result[ident] = item(ident, agent, cwd or "", title or Path(cwd or "").name or agent,
                         state, detail, target or {"kind": "unknown", "value": "", "workspace": ""},
                         updated, since, [{"detail": names[s], "stamp": t} for s, t in history][-14:][::-1])


def aider_has_notifier(command, env, home):
    if env.get("AIDER_NOTIFICATIONS_COMMAND") or any(x.split("=")[0] in ("--notifications-command", "--no-notifications") for x in command):
        return True
    paths = [home / ".aider.conf.yml"]
    paths.extend(p / ".aider.conf.yml" for p in (Path.cwd(), *Path.cwd().parents))
    for i, arg in enumerate(command):
        if arg == "--config" and i + 1 < len(command):
            paths.append(Path(command[i+1]))
        elif arg.startswith("--config="):
            paths.append(Path(arg.split("=", 1)[1]))
    if env.get("AIDER_CONFIG"):
        paths.append(Path(env["AIDER_CONFIG"]))
    return any(p.is_file() and re.search(r"(?m)^\s*['\"]?notifications-command['\"]?\s*:", p.read_text())
               for p in paths)


@snapshot_cache(40)
def dsh_log(path, modified, size, inode):
    sid = cwd = title = ""
    state, since = "unknown", 0
    pending = {}
    history = []
    with open_log(path) as stream:
        consumed = 0
        while True:
            line = stream.readline(1024 * 1024)
            if not line:
                break
            consumed += len(line)
            if consumed > MAX_LOG:
                return None
            if not line.endswith(b"\n"):
                while line and not line.endswith(b"\n"):
                    line = stream.readline(1024 * 1024)
                    consumed += len(line)
                    if consumed > MAX_LOG:
                        return None
                continue
            try:
                record = json.loads(line)
            except (UnicodeError, ValueError):
                continue
            if not isinstance(record, dict):
                continue
            kind = record.get("type")
            if kind == "session":
                if record.get("delegationDepth", 0) or record.get("parentSessionId"):
                    return None
                sid, cwd = record.get("id"), record.get("cwd", "")
                since = timestamp(record.get("createdAt"))
                continue
            data = record.get("data")
            if not isinstance(data, dict):
                continue
            stamp = timestamp(record.get("time"))
            action = None
            if kind == "user/message":
                message = data.get("message", data)
                if isinstance(message, dict) and (message.get("source") or {}).get("kind", "user") == "user":
                    title = text_content(message.get("content")) or title
            elif kind == "session/title" and not title:
                title = data.get("title", "")
            elif kind == "turn/start":
                pending.clear()
                action = "running"
            elif kind == "turn/end":
                pending.clear()
                action = "done"
            elif kind == "approval/asked" and data.get("id"):
                pending[data["id"]] = "approval"
                action = "approval"
            elif kind == "approval/decided":
                if pending.pop(data.get("id"), None):
                    action = "running"
            elif kind == "tool/call" and data.get("name", data.get("toolName")) == "ask_user_question":
                call_id = data.get("callId") or data.get("id")
                if call_id:
                    pending[call_id] = "input"
                    action = "input"
            elif kind == "tool/result":
                message = data.get("message") or {}
                call = data.get("callId") or message.get("callId") or (message.get("source") or {}).get("callId")
                if pending.pop(call, None):
                    action = "running"
            if action and stamp:
                action = next(iter(pending.values()), action)
                if state != action or action == "done":
                    state, since = action, stamp
                    history = (history + [(state, stamp)])[-14:]
    return sid, cwd, title, state, since, history


def dsh(home, result, now, item, names, prompt):
    root = Path(os.environ.get("DSH_HOME") or home / ".dsh") / "sessions"
    paths = (p for p in root.rglob("*.jsonl*") if p.name.endswith((".jsonl.zstd", ".jsonl.zst", ".jsonl")))
    read_error = None
    for modified, path, size, inode in recent(paths, now):
        try:
            entry = dsh_log(path, modified, size, inode)
            if entry:
                sid, cwd, title, state, since, history = entry
                put(result, item, names, "DeepSeek Harness", sid, cwd, prompt(title), state, since,
                    modified / 1e9, now, history=history)
        except (ValueError, EOFError, TypeError, AttributeError):
            continue
        except OSError as error:
            read_error = error
    if read_error:
        raise read_error


@snapshot_cache(40)
def cline_log(path, modified, size, inode):
    if size > 16 * 1024 * 1024:
        return None
    messages = json.loads(path.read_bytes())
    if not isinstance(messages, list):
        return None
    title = ""
    state, since = "unknown", 0
    history = []
    for msg in messages:
        if not isinstance(msg, dict):
            continue
        tag = msg.get("type")
        kind = msg.get(tag) if tag in ("ask", "say") else None
        if not title or kind == "user_feedback":
            if tag == "say" and kind in ("text", "task", "user_feedback") and isinstance(msg.get("text"), str):
                title = msg["text"][:2048]
        if kind == "completion_result" and not msg.get("partial"):
            action = "done"
        elif tag == "ask" and not msg.get("partial") and kind in ("tool", "command", "use_mcp_server", "browser_action_launch"):
            action = "approval"
        elif tag == "ask" and not msg.get("partial") and kind in ("followup", "plan_mode_respond"):
            action = "input"
        elif kind in ("resume_task", "resume_completed_task"):
            action = "unknown" if kind == "resume_task" else "done"
        elif kind in ("api_req_started", "user_feedback"):
            action = "running"
        else:
            continue
        stamp = timestamp(msg.get("ts"))
        if stamp and (action != state or action == "done"):
            state, since = action, stamp
            history = (history + [(state, stamp)])[-14:]
    return title, state, since, history


def cline(home, result, now, item, names, prompt):
    data_root = Path(os.environ.get("CLINE_DATA_DIR") or home / ".cline/data")
    index = data_root / "db/sessions.db"
    if index.is_file():
        with readonly(index) as db:
            columns = {r[1] for r in db.execute("PRAGMA table_info(sessions)")}
            fields = ("session_id", "created_at", "updated_at", "started_at", "ended_at", "status",
                      "cwd", "workspace_root", "prompt", "title", "is_subagent", "parent_session_id")
            selected = [f for f in fields if f in columns]
            clock = next((f for f in ("updated_at", "started_at", "created_at") if f in columns), None)
            if "session_id" in columns and clock:
                for raw in db.execute("SELECT " + ",".join(selected) + " FROM sessions ORDER BY " + clock + " DESC LIMIT 28"):
                    row = dict(raw)
                    if row.get("is_subagent") or row.get("parent_session_id"):
                        continue
                    updated = max(timestamp(row.get(clock)), timestamp(row.get("ended_at")))
                    if updated < now - RECENT_SECONDS:
                        continue
                    status = {"running": "running", "waiting_for_approval": "approval", "waiting_for_input": "input",
                              "completed": "done", "failed": "done", "cancelled": "done"}.get(row.get("status"), "unknown")
                    if row.get("ended_at"):
                        status = "done"
                    put(result, item, names, "Cline", row["session_id"], row.get("cwd") or row.get("workspace_root"),
                        prompt(row.get("prompt")) or row.get("title"), status, updated, updated, now)
    roots = [(data_root / "tasks", None)]
    for host, target in (("Code", "vscodeApp"), ("Cursor", "cursorApp")):
        roots.append((home / "Library/Application Support" / host / "User/globalStorage/saoudrizwan.claude-dev/tasks", target))
    for root, host in roots:
        for modified, path, size, inode in recent(root.glob("*/ui_messages.json"), now):
            try:
                row = cline_log(path, modified, size, inode)
            except (OSError, ValueError, TypeError):
                continue
            if row:
                title, state, since, history = row
                target = {"kind": host, "value": "", "workspace": ""} if host else None
                put(result, item, names, "Cline", path.parent.name, "", prompt(title), state,
                    since or modified / 1e9, modified / 1e9, now, target, history)


def readonly(path):
    db = sqlite3.connect(path.resolve().as_uri() + "?mode=ro", uri=True, timeout=0.2)
    db.row_factory = sqlite3.Row
    db.execute("BEGIN")
    return contextlib.closing(db)


def opencode(home, result, now, item, names, prompt):
    root = Path(os.environ.get("XDG_DATA_HOME") or home / ".local/share") / "opencode"
    path = root / "opencode.db"
    if not path.is_file():
        return
    with readonly(path) as db:
        columns = {r[1] for r in db.execute("PRAGMA table_info(session)")}
        if not {"id", "directory", "title", "time_updated", "parent_id", "time_archived"} <= columns:
            return
        for row in db.execute("""SELECT id, directory, title, time_updated FROM session
                WHERE parent_id IS NULL AND time_archived IS NULL AND time_updated > ?
                ORDER BY time_updated DESC LIMIT 28""", (int(1000*(now-RECENT_SECONDS)),)):
            sid, cwd, title, updated = row
            query = """SELECT id, json_extract(data,'$.role'), json_extract(data,'$.finish'),
                       json_extract(data,'$.time.completed') FROM message
                       WHERE session_id=? ORDER BY time_created DESC, id DESC LIMIT 1"""
            last = db.execute(query, (sid,)).fetchone()
            user = db.execute("""SELECT id FROM message WHERE session_id=? AND json_extract(data,'$.role')='user'
                    ORDER BY time_created DESC, id DESC LIMIT 1""", (sid,)).fetchone()
            if user:
                part = db.execute("""SELECT substr(json_extract(data,'$.text'),1,2048) FROM part
                    WHERE message_id=? AND json_extract(data,'$.type')='text'
                    AND coalesce(json_extract(data,'$.synthetic'),0)=0 ORDER BY id LIMIT 1""", (user[0],)).fetchone()
                if part:
                    title = prompt(part[0]) or title
            ident = "OpenCode/" + sid
            state, since = "unknown", timestamp(updated)
            if last and last[1] == "assistant" and last[2] in ("stop", "length", "content-filter") and last[3]:
                state, since = "done", timestamp(last[3])
            old = result.get(ident)
            if old:
                if user and title:
                    old["title"] = title
                # One-shot clients can exit before the idle callback reaches the observer.
                if state == "done" and old["state"] != "done" and since >= old["updated"]:
                    old.update(state=state, detail=names[state], since=since, updated=max(since, old["updated"]))
                    old["history"] = [{"stamp": since, "detail": names[state]}, *old["history"]][:14]
                continue
            put(result, item, names, "OpenCode", sid, cwd, title, state, since, timestamp(updated), now)


def t3(home, result, now, item, names, prompt):
    root = Path(os.environ.get("T3CODE_HOME") or home / ".t3") / "userdata"
    path = root / "statev2.sqlite"
    v2 = path.is_file()
    if not v2:
        path = root / "state.sqlite"
    if not path.is_file():
        return
    env = (root / "environment-id").read_text().strip() if (root / "environment-id").is_file() else ""
    with readonly(path) as db:
        tables = {r[0] for r in db.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        prefix = "orchestration_v2_projection_" if v2 else "projection_"
        if prefix + "threads" not in tables:
            return
        columns = {r[1] for r in db.execute("PRAGMA table_info(" + prefix + "threads)")}
        visible = [k + " IS NULL" for k in ("deleted_at", "archived_at") if k in columns]
        where = (" WHERE " + " AND ".join(visible)) if visible else ""
        for raw in db.execute("SELECT * FROM " + prefix + "threads" + where + " ORDER BY updated_at DESC LIMIT 28"):
            row = dict(raw)
            meta = json.loads(row.get("payload_json") or "{}")
            if not isinstance(meta, dict):
                continue
            lineage = meta.get("lineage") or {}
            if not isinstance(lineage, dict):
                continue
            if lineage.get("relationshipToParent") == "subagent" or meta.get("delegatedFrom"):
                continue
            sid, title = row["thread_id"], row.get("title")
            since = updated = timestamp(row["updated_at"])
            state = "unknown"
            cwd = meta.get("worktreePath") or row.get("worktree_path") or ""
            if not cwd and "projection_projects" in tables:
                project = db.execute("SELECT * FROM projection_projects WHERE project_id=?", (row.get("project_id"),)).fetchone()
                if project:
                    cwd = dict(project).get("workspace_root") or ""
            if v2 and prefix + "runs" in tables:
                run = db.execute("SELECT status, requested_at, completed_at FROM orchestration_v2_projection_runs "
                                 "WHERE thread_id=? ORDER BY ordinal DESC LIMIT 1", (sid,)).fetchone()
                if run:
                    status, started, ended = run
                    if ended:
                        state, since = "done", timestamp(ended)
                    elif status in ("queued", "preparing", "starting", "running", "waiting"):
                        state, since = "running", timestamp(started)
                if prefix + "runtime_requests" in tables:
                    req = db.execute("""SELECT kind,created_at FROM orchestration_v2_projection_runtime_requests
                            WHERE thread_id=? AND status='pending' AND kind IN
                            ('user_input','mcp-elicitation','command','file-read','file-change','permission','approval')
                            ORDER BY created_at LIMIT 1""", (sid,)).fetchone()
                    if req:
                        state = "input" if req[0] in ("user_input", "mcp-elicitation") else "approval"
                        since = timestamp(req[1])
                if prefix + "messages" in tables:
                    msg = db.execute("SELECT payload_json FROM orchestration_v2_projection_messages WHERE thread_id=? "
                                     "AND role='user' ORDER BY created_at DESC LIMIT 1", (sid,)).fetchone()
                    if msg:
                        data = json.loads(msg[0])
                        title = prompt(data.get("text") or text_content(data.get("content"))) or title
            elif not v2 and "projection_thread_sessions" in tables:
                session = db.execute("SELECT * FROM projection_thread_sessions WHERE thread_id=?", (sid,)).fetchone()
                if session:
                    session = dict(session)
                    if session.get("status") == "running" or session.get("active_turn_id"):
                        state = "running"
                    since = timestamp(session.get("updated_at")) or since
            if not v2:
                if "projection_turns" in tables:
                    turns = {r[1] for r in db.execute("PRAGMA table_info(projection_turns)")}
                    order = next((k for k in ("requested_at", "started_at") if k in turns), "rowid")
                    latest = db.execute("SELECT * FROM projection_turns WHERE thread_id=? ORDER BY " +
                                        order + " DESC LIMIT 1", (sid,)).fetchone()
                    if latest:
                        turn = dict(latest)
                        ended = timestamp(turn.get("completed_at"))
                        if ended:
                            state, since = "done", ended
                        elif turn.get("status") in ("running", "inProgress", "streaming"):
                            state, since = "running", timestamp(turn.get("started_at")) or since
                if "projection_thread_activities" in tables and state != "done":
                    pending = {}
                    for kind, stamp, data in db.execute("""SELECT kind, created_at, payload_json
                            FROM projection_thread_activities WHERE thread_id=? AND kind IN
                            ('user-input.requested','user-input.resolved','approval.requested','approval.resolved')
                            ORDER BY created_at DESC LIMIT 100""", (sid,)).fetchall()[::-1]:
                        key = json.loads(data or "{}").get("requestId")
                        if key:
                            if kind.endswith(".resolved"):
                                pending.pop(key, None)
                            else:
                                pending[key] = ("input" if kind.startswith("user-input") else "approval", timestamp(stamp))
                    if pending:
                        state, since = next(iter(pending.values()))
                if "projection_thread_messages" in tables:
                    msg = db.execute("SELECT substr(text,1,2048) FROM projection_thread_messages WHERE thread_id=? "
                                     "AND role='user' ORDER BY created_at DESC LIMIT 1", (sid,)).fetchone()
                    if msg:
                        title = prompt(msg[0]) or title
            updated = max(updated, since)
            if updated < now - RECENT_SECONDS:
                continue
            target = {"kind": "t3Thread" if v2 and env else "t3App", "value": sid, "workspace": env}
            put(result, item, names, "T3 Code", sid, cwd, title, state, since, updated, now, target)
            if v2 and prefix + "provider_threads" in tables:
                for provider in db.execute("SELECT driver,payload_json FROM orchestration_v2_projection_provider_threads "
                                           "WHERE thread_id=? AND owner_node_id IS NULL", (sid,)):
                    agent = {"codex": "Codex", "claudeAgent": "Claude Code", "claude": "Claude Code",
                             "opencode": "OpenCode", "openCode": "OpenCode", "openCode2": "OpenCode"}.get(provider[0])
                    data = json.loads(provider[1])
                    native = data.get("nativeThreadRef") or data.get("nativeRef")
                    if isinstance(native, dict):
                        native = native.get("nativeId") if native.get("driver") == provider[0] else None
                    if agent and isinstance(native, str):
                        result.pop(agent + "/" + native, None)


READERS = (("OpenCode", opencode), ("DeepSeek Harness", dsh), ("T3 Code", t3), ("Cline", cline))
