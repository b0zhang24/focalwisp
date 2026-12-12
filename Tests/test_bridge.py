import contextlib
import json
import os
from pathlib import Path
import sqlite3
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Resources"))
import bridge as b
import discovery as d


class SessionTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        for name, folder in (
            ("ROOT", "support"),
            ("CODEX", "codex"),
            ("CLAUDE", "claude"),
            ("GEMINI", "gemini"),
        ):
            p = patch.object(b, name, self.root / folder)
            p.start()
            self.addCleanup(p.stop)
        self.db = b.database()
        self.addCleanup(self.db.close)

    def put(self, name, tool="", args=None, **extra):
        payload = dict(tool_name=tool, tool_input=args or {}, **extra)
        spec = b.event_spec(name, payload)
        if spec:
            b.record(self.db, "Claude Code", "one", "/work/demo", b.route("cmux", "pane"), spec)
        return b.stored(self.db, time.time()).get("Claude Code/one")

    def test_parallel_approvals_resolve_independently(self):
        one = {"command": "test one"}
        two = {"command": "test two"}
        first = self.put("PermissionRequest", "Bash", one)
        again = self.put("PermissionRequest", "Bash", one)
        self.assertEqual(first["since"], again["since"])
        self.put("Notification", notification_type="permission_prompt")
        self.put("PermissionRequest", "Bash", two)
        self.assertEqual(self.put("PostToolUse", "Read", {"file": "other"})["state"], "approval")
        self.assertIn("test two", self.put("PostToolUse", "Bash", one)["detail"])
        result = self.put("PermissionDenied", "Bash", two)
        self.assertEqual("running", result["state"])
        self.assertEqual(self.put("Stop")["state"], "done")
        self.assertEqual(self.put("PostToolUse", "Read")["state"], "done")

    def test_question_is_not_an_idle_notification(self):
        self.assertIsNone(self.put("Notification", notification_type="idle_prompt"))
        args = {"questions": [{"question": "Which branch?"}]}
        self.assertEqual("input", self.put("PreToolUse", "AskUserQuestion", args)["state"])
        self.assertEqual("running", self.put("PostToolUse", "AskUserQuestion", args)["state"])
        self.assertIsNone(self.put("SessionEnd"))

    def test_generic_notice_stays_until_a_confirmed_transition(self):
        self.put("Notification", notification_type="permission_prompt")
        self.assertEqual(self.put("PostToolUse", "Read")["state"], "approval")
        self.assertEqual(self.put("UserPromptSubmit")["state"], "running")

    def test_notice_before_permission_request_does_not_leave_a_second_wait(self):
        self.put("Notification", notification_type="permission_prompt")
        args = {"command": "test"}
        request = self.put("PermissionRequest", "Bash", args, tool_use_id="call-1")
        self.assertIn("test", request["detail"])
        self.assertEqual(len(request["pendingRequests"]), 1)
        self.assertEqual(self.put("PostToolUse", "Bash", args, tool_use_id="call-1")["state"], "running")

    def test_permission_notice_with_id_resolves_only_on_matching_result(self):
        self.put("Notification", notification_type="permission_prompt", tool_use_id="first")
        self.assertEqual(self.put("PostToolUse", "Bash", tool_use_id="other")["state"], "approval")
        self.assertEqual(self.put("PermissionDenied", "Bash", tool_use_id="first")["state"], "running")

    def test_new_notification_is_distinct_from_polling_a_stale_notice(self):
        with patch.object(b.time, "time", return_value=100):
            first = self.put("Notification", notification_type="permission_prompt")
        self.assertEqual(b.stored(self.db, 200)["Claude Code/one"]["since"], first["since"])
        with patch.object(b.time, "time", return_value=300):
            new = self.put("Notification", notification_type="permission_prompt")
        self.assertEqual(new["since"], 300)
        self.assertEqual(len(new["pendingRequests"]), 1)

    def test_pending_requests_reported_in_order_without_exposing_tool_ids(self):
        first = self.put("PermissionRequest", "Bash", tool_use_id="first")
        args = {"questions": [{"question": "Continue?"}]}
        second = self.put("PreToolUse", "AskUserQuestion", args, tool_use_id="second")
        self.assertEqual(first["since"], second["since"])
        remaining = self.put("PostToolUse", "Bash", tool_use_id="first")
        self.assertEqual(second["pendingRequests"], first["pendingRequests"] + remaining["pendingRequests"])
        self.assertEqual(remaining["pendingRequests"][0]["detail"], "Continue?")
        self.assertNotIn("second", remaining["pendingRequests"][0]["requestID"])

    def test_task_notifications_do_not_replace_user_titles_or_leak_from_storage(self):
        notice = "<task-notification>\n<task-id>abc</task-id>\n</task-notification>"
        self.assertEqual(b.user_prompt(notice), "")
        b.record(self.db, "Claude Code", "one", "/work/demo", b.EMPTY,
                 ("running", "work", ""), title=notice)
        self.assertEqual(self.put("Notification", notification_type="permission_prompt")["title"], "demo")

    def test_hook_installer_preserves_existing_json_and_is_idempotent(self):
        path = b.hook_file("Claude Code")
        path.parent.mkdir()
        prior = {
            "theme": "dark",
            "hooks": {"Stop": [{"hooks": [{"type": "command", "command": "existing"}]}]},
        }
        path.write_text(json.dumps(prior))
        b.install("Claude Code")
        first = path.read_bytes()
        self.assertEqual(json.loads(first)["hooks"]["Stop"][0], prior["hooks"]["Stop"][0])
        self.assertTrue(b.configured("Claude Code"))
        b.install("Claude Code")
        self.assertEqual(first, path.read_bytes())
        self.assertEqual(len(list(b.ROOT.glob("backup-*.json"))), 1)

    def test_uninstall_preserves_other_settings_records_and_file_mode(self):
        b.record(self.db, "Codex", "keep", "/work", b.EMPTY, ("running", "working", ""))
        for agent in b.HOOKS:
            with self.subTest(agent=agent):
                path = b.hook_file(agent)
                path.parent.mkdir(parents=True, exist_ok=True)
                original = {"theme": "dark", "cmux": {"enabled": True}} if agent == "Antigravity" else {
                    "theme": "dark", "hooks": {"Stop": [{"matcher": "*", "hooks": [
                        {"type": "command", "command": "other-tool"}]}]}}
                path.write_text(json.dumps(original))
                path.chmod(0o640)
                b.install(agent)
                installed = path.read_bytes()
                self.assertTrue(b.uninstall(agent))
                self.assertEqual(json.loads(path.read_text()), original)
                self.assertEqual(path.stat().st_mode & 0o777, 0o640)
                self.assertTrue(any(p.read_bytes() == installed for p in b.ROOT.glob("backup-*.json")))
                before = path.read_bytes(), sorted(b.ROOT.glob("backup-*.json"))
                self.assertFalse(b.uninstall(agent))
                self.assertEqual(before, (path.read_bytes(), sorted(b.ROOT.glob("backup-*.json"))))
        self.assertIsNotNone(self.db.execute("SELECT * FROM sessions WHERE id='Codex/keep'").fetchone())

    def test_uninstall_prunes_only_owned_handlers_inside_mixed_groups(self):
        import shlex
        path = b.hook_file("Codex")
        path.parent.mkdir(parents=True)
        legacy = "/old folder/FocalWisp.app/Contents/Resources/bridge.py"
        ours = {"type": "command", "command": shlex.join(["/opt/homebrew/bin/python3", "-B", legacy, "hook", "Codex"])}
        foreign = {"type": "command", "command": "/Other.app/Contents/Resources/bridge.py hook Codex"}
        shell = {"type": "command", "command": "echo keep && " + b.hook_command("Codex")}
        prompt = {"type": "prompt", "command": b.hook_command("Codex")}
        group = {"matcher": "Bash", "timeout": 20, "hooks": [foreign, ours, shell, prompt]}
        path.write_text(json.dumps({"hooks": {"Stop": [group], "CustomEvent": [{"hooks": [ours]}]}, "keep": 1}))
        b.uninstall("Codex")
        self.assertEqual(json.loads(path.read_text()), {"hooks": {"Stop": [
            dict(group, hooks=[foreign, shell, prompt])]}, "keep": 1})

    def test_uninstall_antigravity_handles_disabled_and_mixed_blocks(self):
        path = b.hook_file("Antigravity")
        path.parent.mkdir(parents=True)
        ours = {"type": "command", "command": b.hook_command("Antigravity")}
        other = {"type": "command", "command": "cmux hook"}
        legacy = dict(ours, command="/old/FocalWisp.app/Contents/Resources/bridge.py hook Antigravity")
        path.write_text(json.dumps({
            "focalwisp": {"enabled": False, "custom": "keep", "Stop": [ours, other],
                          "PostToolUse": [{"matcher": "*", "hooks": [legacy, other]}]},
            "cmux": {"Stop": [other]},
        }))
        b.uninstall("Antigravity")
        self.assertEqual(json.loads(path.read_text()), {
            "focalwisp": {"enabled": False, "custom": "keep", "Stop": [other],
                          "PostToolUse": [{"matcher": "*", "hooks": [other]}]},
            "cmux": {"Stop": [other]},
        })

    def test_uninstall_missing_invalid_symlink_and_concurrent_config(self):
        path = b.hook_file("Codex")
        self.assertFalse(b.uninstall("Codex"))
        self.assertFalse(path.parent.exists())
        path.parent.mkdir()
        actual = self.root / "real-config.json"
        actual.write_text("{")
        path.symlink_to(actual)
        with self.assertRaises(ValueError):
            b.uninstall("Codex")
        self.assertTrue(path.is_symlink())
        self.assertEqual(actual.read_text(), "{")
        actual.write_text("{}")
        b.install("Codex")
        remove = b.remove_hooks
        def external_change(cfg, agent):
            actual.write_text('{"external": true}')
            return remove(cfg, agent)
        with patch.object(b, "remove_hooks", side_effect=external_change):
            with self.assertRaises(ValueError):
                b.uninstall("Codex")
        self.assertEqual(actual.read_text(), '{"external": true}')
        self.assertTrue(path.is_symlink())
        self.assertEqual(list(path.parent.glob(".focalwisp-*")), [])
        b.install("Codex")
        b.uninstall("Codex")
        self.assertTrue(path.is_symlink())
        self.assertEqual(json.loads(actual.read_text()), {"external": True})

    def test_legacy_direct_hooks_migrate_to_launcher_without_duplicate(self):
        for agent in b.HOOKS:
            with self.subTest(agent=agent):
                b.install(agent)
                path = b.hook_file(agent)
                current = b.hook_command(agent)
                legacy = current.replace("/focalwisp ", "/bridge.py ")
                path.write_text(path.read_text().replace(current, legacy))
                b.install(agent)
                self.assertNotIn(legacy, path.read_text())
                self.assertTrue(b.configured(agent))

    def test_malformed_config_is_preserved(self):
        path = b.hook_file("Codex")
        path.parent.mkdir()
        path.write_text("{")
        with self.assertRaises(ValueError):
            b.install("Codex")
        self.assertEqual(path.read_text(), "{")

    def test_relocation_updates_cli_hooks_without_duplicate_callbacks(self):
        for agent in ("Claude Code", "Codex"):
            with self.subTest(agent=agent):
                with patch.object(b, "BRIDGE", self.root / "old/FocalWisp.app/Contents/Resources/bridge.py"):
                    b.install(agent)
                    previous_command = b.hook_command(agent)
                path = b.hook_file(agent)
                cfg = json.loads(path.read_text())
                other = {"hooks": [{"type": "command", "command": "other-hook"}]}
                cfg["hooks"]["Stop"].append(other)
                path.write_text(json.dumps(cfg))
                b.install(agent)
                changed = path.read_bytes()
                self.assertNotIn(previous_command, path.read_text())
                self.assertTrue(b.configured(agent))
                hooks = json.loads(changed)["hooks"]
                self.assertIn(other, hooks["Stop"])
                for event in b.HOOKS[agent]:
                    self.assertEqual(sum(b.matches(entry, b.hook_command(agent)) for entry in hooks[event]), 1)
                b.install(agent)
                self.assertEqual(path.read_bytes(), changed)

    def test_installation_move_updates_hooks_without_duplicates(self):
        for agent in ("Claude Code", "Codex", "Antigravity"):
            with self.subTest(agent=agent):
                with patch.object(b, "BRIDGE", self.root / "build/FocalWisp.app/Contents/Resources/bridge.py"):
                    b.install(agent)
                    previous_command = b.hook_command(agent)
                with patch.object(b, "BRIDGE", Path("/Applications/FocalWisp.app/Contents/Resources/bridge.py")):
                    b.install(agent)
                    path = b.hook_file(agent)
                    installed = path.read_bytes()
                    self.assertNotIn(previous_command, path.read_text())
                    self.assertTrue(b.configured(agent))
                    cfg = json.loads(installed)
                    block = cfg["focalwisp"] if agent == "Antigravity" else cfg["hooks"]
                    for event in b.HOOKS[agent]:
                        if agent == "Antigravity":
                            matches = sum(b.antigravity_matches(entry, b.hook_command(agent),
                                          event in b.ANTIGRAVITY_GROUPED_HOOKS) for entry in block[event])
                        else:
                            matches = sum(b.matches(entry, b.hook_command(agent)) for entry in block[event])
                        self.assertEqual(matches, 1)
                    backups = list(b.ROOT.glob("backup-*.json"))
                    b.install(agent)
                    self.assertEqual(path.read_bytes(), installed)
                    self.assertEqual(list(b.ROOT.glob("backup-*.json")), backups)

    def test_desktop_events_and_exact_target(self):
        b.CODEX.mkdir()
        path = b.CODEX / "thread.jsonl"
        sid = "6e8745e0-463b-4233-aa7e-c2d7aeb3e389"

        def write_event(kind, payload):
            with path.open("a") as f:
                f.write(
                    json.dumps(dict(type=kind, payload=payload, timestamp="2026-11-26T09:00:00Z"))
                    + "\n"
                )

        with contextlib.closing(sqlite3.connect(b.CODEX / "state_5.sqlite")) as db:
            db.execute(
                "create table threads(id,rollout_path,title,cwd,updated_at,originator,source,archived)"
            )
            db.execute(
                "insert into threads values(?,?,?,?,?,?,?,?)",
                (
                    sid,
                    str(path),
                    "测试",
                    "/p",
                    time.time(),
                    "Codex Desktop",
                    "vscode",
                    0,
                ),
            )
            db.commit()
        write_event("event_msg", {"type": "user_message", "message": "First request"})
        write_event("event_msg", {"type": "task_started"})
        write_event(
            "response_item",
            {
                "type": "function_call",
                "name": "functions.request_user_input",
                "call_id": "q",
                "arguments": '{"questions":[{"question":"Which?"}]}',
            },
        )
        r = {}
        b.desktop(r, time.time())
        self.assertEqual(r["Codex/" + sid]["state"], "input")
        self.assertEqual(r["Codex/" + sid]["target"], b.route("codex", sid))
        self.assertEqual(r["Codex/" + sid]["title"], "First request")
        first = r["Codex/" + sid]["pendingRequests"]
        write_event("response_item", {
            "type": "function_call", "name": "functions.request_user_input", "call_id": "q2",
            "arguments": '{"questions":[{"question":"When?"}]}',
        })
        r = {}
        b.desktop(r, time.time())
        pending = r["Codex/" + sid]["pendingRequests"]
        self.assertEqual([p["detail"] for p in pending], ["Which?", "When?"])
        self.assertNotEqual(pending[0]["requestID"], pending[1]["requestID"])
        write_event("response_item", {"type": "function_call_output", "call_id": "q2"})
        r = {}
        b.desktop(r, time.time())
        self.assertEqual(r["Codex/" + sid]["pendingRequests"], first)
        write_event(
            "response_item",
            {
                "type": "message",
                "role": "user",
                "content": [{"type": "input_text", "text": "Review the newest change"}],
            },
        )
        b.desktop(r, time.time())
        self.assertEqual(r["Codex/" + sid]["title"], "Review the newest change")
        self.assertEqual(r["Codex/" + sid]["state"], "input")
        write_event("response_item", {"type": "function_call_output", "call_id": "other"})
        b.desktop(r, time.time())
        self.assertEqual(r["Codex/" + sid]["state"], "input")
        write_event("response_item", {"type": "function_call_output", "call_id": "q"})
        write_event("event_msg", {"type": "task_complete"})
        r = {}
        b.desktop(r, time.time())
        self.assertEqual(r["Codex/" + sid]["state"], "done")
        self.assertEqual(r["Codex/" + sid]["title"], "Review the newest change")

    def test_registration_keeps_distinct_same_project_sessions(self):
        for sid in ("one", "two"):
            b.record(
                self.db, "Codex", sid, "/work/demo", b.route("cmux", sid), ("unknown", "已连接", "")
            )
        self.assertEqual(len(b.stored(self.db, time.time())), 2)

    def test_terminal_identity(self):
        wid = "6e8745e0-463b-4233-aa7e-c2d7aeb3e389"
        self.assertEqual(b.host_route({"ITERM_SESSION_ID": "w0t0p0:" + wid}), b.route("iterm", wid))
        self.assertEqual(
            b.host_route({"CMUX_SURFACE_ID": wid, "ITERM_SESSION_ID": "w0t0p0:" + wid}),
            b.route("cmux", wid),
        )
        self.assertEqual(b.host_route({"TERM_PROGRAM": "WarpTerminal"})["kind"], "warp")
        self.assertEqual(d.tty_path("s001"), "/dev/ttys001")
        nodes = {
            "4": ("1", "", "t", "/Applications/iTerm.app/Contents/MacOS/iTerm2"),
            "5": ("4", "/dev/ttys001", "t", "/bin/zsh"),
            "6": ("5", "/dev/ttys001", "t", "/bin/agy"),
        }
        self.assertEqual(
            d.terminal_inventory(nodes),
            [("6", "/dev/ttys001", "t", "Antigravity CLI", "iterm", False)],
        )

    def test_concurrent_callbacks_preserve_both_requests(self):
        from concurrent.futures import ThreadPoolExecutor

        def send(i):
            with contextlib.closing(b.database()) as db:
                b.record(
                    db, "Claude Code", "shared", "/work", b.EMPTY, ("approval", str(i), str(i))
                )

        with ThreadPoolExecutor(max_workers=4) as workers:
            list(workers.map(send, range(8)))
        pending = self.db.execute(
            "select pending from sessions where id='Claude Code/shared'"
        ).fetchone()[0]
        self.assertEqual(len(json.loads(pending)), 8)

    def test_antigravity_hook_installer_preserves_existing_blocks_and_is_idempotent(self):
        path = b.hook_file("Antigravity")
        path.parent.mkdir(parents=True)
        prior = {
            "cmux": {
                "Stop": [{"type": "command", "command": "cmux stop", "timeout": 10}],
            }
        }
        path.write_text(json.dumps(prior))
        b.install("Antigravity")
        first = path.read_bytes()
        parsed = json.loads(first)
        self.assertEqual(parsed["cmux"], prior["cmux"])
        self.assertTrue(b.configured("Antigravity"))
        self.assertEqual(parsed["focalwisp"]["PostToolUse"][0]["matcher"], "*")
        self.assertEqual(
            parsed["focalwisp"]["PreInvocation"][0]["command"], b.hook_command("Antigravity")
        )
        b.install("Antigravity")
        self.assertEqual(first, path.read_bytes())

    def test_invalid_antigravity_block_is_not_overwritten(self):
        path = b.hook_file("Antigravity")
        path.parent.mkdir(parents=True)
        path.write_text('{"focalwisp": []}')
        with self.assertRaises(ValueError):
            b.install("Antigravity")
        self.assertEqual(path.read_text(), '{"focalwisp": []}')

    def test_antigravity_hook_events_and_stdout_contract(self):
        import io, subprocess

        sid = "ea24f1e7-8682-41f0-ae77-b665ed5e8843"
        old_stdin = sys.stdin
        try:
            sys.stdin = io.StringIO(
                json.dumps(
                    {
                        "conversationId": sid,
                        "hookEventName": "PreInvocation",
                        "lastUserInput": "<USER_REQUEST>\n实现 Antigravity 接入\n</USER_REQUEST>\n<ADDITIONAL_METADATA>x</ADDITIONAL_METADATA>",
                        "workspacePaths": ["/Users/demo/focalwisp"],
                        "transcriptPath": "/Users/demo/.gemini/antigravity/brain/" + sid + "/.system_generated/logs/transcript.jsonl",
                    }
                )
            )
            with patch.object(b, "controlling_tty", return_value=""), patch.object(
                b, "host_route", return_value=b.EMPTY
            ):
                b.hook("Antigravity")
            row = b.stored(self.db, time.time())["Antigravity/" + sid]
            self.assertEqual(row["state"], "running")
            self.assertEqual(row["title"], "实现 Antigravity 接入")
            self.assertEqual(row["project"], "/Users/demo/focalwisp")
            self.assertEqual(row["target"]["kind"], "antigravity")

            # Subagent hook payload must be ignored.
            sys.stdin = io.StringIO(
                json.dumps(
                    {
                        "conversationId": "sub-1",
                        "parentConversationId": sid,
                        "hookEventName": "PreInvocation",
                        "lastUserInput": "subagent work",
                    }
                )
            )
            b.hook("Antigravity")
            self.assertNotIn("Antigravity/sub-1", b.stored(self.db, time.time()))

            sys.stdin = io.StringIO(
                json.dumps(
                    {
                        "conversationId": sid,
                        "hookEventName": "Stop",
                        "terminationReason": "NO_TOOL_CALL",
                        "cwd": "/Users/demo/focalwisp",
                    }
                )
            )
            with patch.object(b, "controlling_tty", return_value=""), patch.object(
                b, "host_route", return_value=b.EMPTY
            ):
                b.hook("Antigravity")
            row = b.stored(self.db, time.time())["Antigravity/" + sid]
            self.assertEqual(row["state"], "done")
            self.assertEqual(row["detail"], "本轮已结束")
        finally:
            sys.stdin = old_stdin

        proc = subprocess.run(
            [sys.executable, "-B", str(b.BRIDGE), "hook", "Antigravity"],
            input=json.dumps(
                {
                    "conversationId": sid,
                    "hookEventName": "Stop",
                    "terminationReason": "USER_CANCELED",
                }
            ),
            text=True,
            capture_output=True,
            env={**os.environ, "FOCALWISP_DATA_DIR": str(b.ROOT)},
            check=True,
        )
        self.assertEqual(proc.stdout.strip(), "{}")

    def test_history_window_live_process_and_hourly_storage_pruning(self):
        now = time.time()
        for sid, state, age, target in [
            ("stale", "running", 70 * 3600, b.EMPTY),
            ("expired", "unknown", 73 * 3600, b.EMPTY),
            ("live", "unknown", 8 * 86400, dict(b.EMPTY, owner="18", owner_started="start")),
            ("waiting", "approval", 8 * 86400, b.EMPTY),
            ("old", "done", 8 * 86400, b.EMPTY),
        ]:
            b.record(self.db, "Test", sid, "/project", target, (state, state, "test"), stamp=now - age)
        with patch.object(d, "inspect_processes", return_value={"18": ("1", "", "start", "/agent")}), \
             patch.object(b, "desktop"), patch.object(b, "antigravity_desktop", return_value=set()), \
             patch.object(b, "cmux_notifications"), patch.object(b.agent_sessions, "READERS", ()):
            rows = {s["id"]: s for s in b.snapshot(self.db)["sessions"]}
        self.assertEqual(rows["Test/stale"]["state"], "unknown")
        self.assertNotIn("Test/expired", rows)
        self.assertTrue(rows["Test/live"]["hasLiveProcess"])
        self.assertEqual(rows["Test/waiting"]["state"], "approval")
        b.prune_storage(self.db, list(rows.values()), now)
        remaining = {r[0] for r in self.db.execute("SELECT id FROM sessions")}
        self.assertNotIn("Test/old", remaining)
        self.assertTrue({"Test/live", "Test/waiting"} <= remaining)
        self.assertFalse(self.db.execute("SELECT 1 FROM activity WHERE session='Test/old'").fetchone())

    def test_transcript_readers_release_unobserved_paths(self):
        import weakref
        readers = [weakref.ref(b.transcript_reader(str(i))) for i in range(240)]
        self.assertLessEqual(sum(ref() is not None for ref in readers), 80)
        b.release_unused()
        keep = b.transcript_reader("239")
        b.release_unused()
        self.assertEqual([ref() for ref in readers if ref() is not None], [keep])

    def test_antigravity_desktop_db_transcript_and_dedup(self):
        root = b.GEMINI / "antigravity"
        sid = "9966a560-9385-470e-a6da-3c40cedbf9d6"
        sub_sid = "11111111-2222-3333-4444-555555555555"
        tpath = root / "brain" / sid / ".system_generated" / "logs" / "transcript.jsonl"
        tpath.parent.mkdir(parents=True)
        now_iso = time.strftime("%Y-%m-%d %H:%M:%S+00:00", time.gmtime())
        with contextlib.closing(sqlite3.connect(root / "conversation_summaries.db")) as db:
            db.execute(
                """CREATE TABLE conversation_summaries(
                    conversation_id TEXT PRIMARY KEY, title TEXT, workspace_uris TEXT,
                    status TEXT, source TEXT, parent_conversation_id TEXT,
                    nesting_depth INTEGER, killed INTEGER, step_count INTEGER,
                    last_modified_time TEXT, last_user_input_time TEXT
                )"""
            )
            db.execute(
                "INSERT INTO conversation_summaries VALUES(?,?,?,?,?,?,?,?,?,?,?)",
                (
                    sid,
                    "Fallback Title",
                    '["file:///Users/demo/focalwisp"]',
                    "CASCADE_RUN_STATUS_RUNNING",
                    "",
                    "",
                    0,
                    0,
                    3,
                    now_iso,
                    now_iso,
                ),
            )
            db.execute(
                "INSERT INTO conversation_summaries VALUES(?,?,?,?,?,?,?,?,?,?,?)",
                (
                    sub_sid,
                    "Subagent",
                    '["file:///Users/demo/focalwisp"]',
                    "CASCADE_RUN_STATUS_RUNNING",
                    "",
                    sid,
                    1,
                    0,
                    2,
                    now_iso,
                    now_iso,
                ),
            )
            db.commit()

        def append(rec):
            with tpath.open("a") as f:
                f.write(json.dumps(rec, ensure_ascii=False) + "\n")

        step_ts = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
        append(
            {
                "step_index": 0,
                "source": "USER_EXPLICIT",
                "type": "USER_INPUT",
                "status": "DONE",
                "created_at": step_ts,
                "content": "<USER_REQUEST>\n检查纯白背景样式\n</USER_REQUEST>",
            }
        )
        append(
            {
                "step_index": 1,
                "source": "MODEL",
                "type": "PLANNER_RESPONSE",
                "status": "DONE",
                "created_at": step_ts,
                "tool_calls": [
                    {
                        "name": "ask_question",
                        "args": {"questions": [{"question": "选择方案 A 还是 B？"}]},
                    }
                ],
            }
        )
        log_child = "11111111-2222-3333-4444-000000000001"
        other_log = b.GEMINI / "antigravity-cli/brain" / log_child / ".system_generated/logs/transcript.jsonl"
        other_log.parent.mkdir(parents=True)
        other_log.write_text(tpath.read_text())
        with contextlib.closing(sqlite3.connect(root / "conversation_summaries.db")) as index:
            older = time.strftime("%Y-%m-%d %H:%M:%S+00:00", time.gmtime(time.time() - 4 * 3600))
            index.execute("UPDATE conversation_summaries SET last_modified_time=? WHERE conversation_id=?", (older, sub_sid))
            index.execute("INSERT INTO conversation_summaries(conversation_id,nesting_depth,last_modified_time) "
                          "VALUES(?,1,?)", (log_child, older))
            index.executemany("INSERT INTO conversation_summaries(conversation_id,last_modified_time) VALUES(?,?)",
                              [(f"00000000-0000-4000-8000-{n:012x}", now_iso) for n in range(60)])
            index.commit()
        b.record(self.db, "Antigravity", sub_sid, "/project", b.route("antigravity", sub_sid),
                 ("running", "started", ""), stamp=time.time() - 4 * 3600)
        result = b.stored(self.db, time.time())
        self.assertIn("Antigravity/" + sub_sid, result)
        excluded = b.antigravity_desktop(result, time.time())
        self.assertEqual(excluded, {"Antigravity/" + sub_sid, "Antigravity/" + log_child})
        self.assertIn("Antigravity/" + sid, result)
        self.assertNotIn("Antigravity/" + sub_sid, result)
        self.assertIn("Antigravity/" + sub_sid, b.stored(self.db, time.time()))
        self.assertNotIn("Antigravity/" + log_child, result)
        row = result["Antigravity/" + sid]
        self.assertEqual(row["state"], "input")
        self.assertEqual(row["detail"], "选择方案 A 还是 B？")
        self.assertEqual(row["title"], "检查纯白背景样式")
        self.assertEqual(row["project"], "/Users/demo/focalwisp")

        # Real Antigravity sessions suppress the generic unknown app placeholder.
        nodes = {
            "9": ("1", "", "Thu Nov 26 11:43:04 2026", "/Applications/Antigravity.app/Contents/MacOS/Antigravity")
        }
        with patch.object(d, "inspect_processes", return_value=nodes):
            d.add_sessions(result, b.item, b.route)
        self.assertFalse(any(k.startswith("process/9/") for k in result))

        append(
            {
                "step_index": 2,
                "source": "MODEL",
                "type": "GENERIC",
                "status": "DONE",
                "created_at": step_ts,
                "content": "方案 A",
            }
        )
        append(
            {
                "step_index": 3,
                "source": "MODEL",
                "type": "PLANNER_RESPONSE",
                "status": "DONE",
                "created_at": step_ts,
                "content": "已完成优化",
            }
        )
        with contextlib.closing(sqlite3.connect(root / "conversation_summaries.db")) as db:
            db.execute(
                "UPDATE conversation_summaries SET status='CASCADE_RUN_STATUS_IDLE' WHERE conversation_id=?",
                (sid,),
            )
            db.commit()
        result = {}
        b.antigravity_desktop(result, time.time())
        self.assertEqual(result["Antigravity/" + sid]["state"], "done")
        self.assertEqual(result["Antigravity/" + sid]["detail"], "本轮已结束")


if __name__ == "__main__":
    unittest.main()
