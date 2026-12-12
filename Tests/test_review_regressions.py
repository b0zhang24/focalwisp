import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Resources"))
import bridge as b


class ReviewRegressions(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        p = patch.object(b, "ROOT", self.root / "data")
        p.start()
        self.addCleanup(p.stop)
        self.db = b.database()
        self.addCleanup(self.db.close)
        self.log = self.root / "rollout.jsonl"

    def send(self, event, tool="", data=None, **fields):
        spec = b.event_spec(event, dict(tool_name=tool, tool_input=data or {}, **fields))
        b.record(self.db, "Codex", "s", "/work", b.EMPTY, spec)
        return b.stored(self.db, time.time())["Codex/s"]

    def test_answer_keeps_unrelated_approval(self):
        question = {"questions": [{"question": "choose"}]}
        self.send("PreToolUse", "AskUserQuestion", question)
        self.send("Notification", notification_type="permission_prompt")
        self.assertEqual(self.send("PostToolUse", "AskUserQuestion", question)["state"], "approval")
        self.assertEqual(self.send("Stop")["state"], "done")

    def test_request_ids_disambiguate_equal_arguments_and_retries(self):
        args = {"command": "test"}
        first = self.send("PermissionRequest", "Bash", args, tool_use_id="one")
        again = self.send("PermissionRequest", "Bash", args, tool_use_id="one")
        self.assertEqual(first["since"], again["since"])
        self.send("PermissionRequest", "Bash", args, tool_use_id="two")
        self.assertEqual(
            self.send("PostToolUse", "Bash", args, tool_use_id="one")["state"], "approval"
        )
        self.assertEqual(
            self.send("PostToolUse", "Bash", args, tool_use_id="one")["state"], "approval"
        )
        self.assertEqual(
            self.send("PermissionDenied", "Bash", args, tool_use_id="two")["state"], "running"
        )

    def test_request_id_survives_changed_tool_input(self):
        self.send("PermissionRequest", "Bash", {"command": "before"}, call_id="one")
        self.assertEqual(
            self.send("PostToolUse", "Bash", {"command": "after"}, call_id="one")["state"],
            "running",
        )

    def test_id_retry_with_modified_input_does_not_create_an_extra_request(self):
        self.send("PermissionRequest", "Bash", {"command": "before"}, call_id="one")
        self.send("PermissionRequest", "Bash", {"command": "after"}, call_id="one")
        self.assertEqual(
            self.send("PostToolUse", "Bash", {"command": "after"}, call_id="one")["state"],
            "running",
        )

    def test_idless_completion_cannot_guess_between_two_calls(self):
        for cid in ("one", "two"):
            self.send("PermissionRequest", "Bash", {"command": "test"}, tool_use_id=cid)
        self.assertEqual(self.send("PostToolUse", "Bash", {"command": "test"})["state"], "approval")

    def test_existing_idless_requests_can_still_resolve(self):
        self.send("PermissionRequest", "Bash", {"command": "test"})
        self.assertEqual(
            self.send("PostToolUse", "Bash", {"command": "test"}, call_id="new")["state"], "running"
        )

    def test_known_request_can_resolve_from_single_idless_result(self):
        self.send("PermissionRequest", "Bash", {"command": "test"}, call_id="new")
        self.assertEqual(self.send("PostToolUse", "Bash", {"command": "test"})["state"], "running")

    def test_unresolved_requests_survive_history_limit_and_age(self):
        now = time.time()
        b.record(
            self.db,
            "Codex",
            "waiting",
            "",
            b.EMPTY,
            ("approval", "wait", "key"),
            stamp=now - 86400 * 10,
        )
        for i in range(260):
            b.record(self.db, "Codex", str(i), "", b.EMPTY, ("done", "done", ""), stamp=now - i)
        rows = b.stored(self.db, now)
        self.assertIn("Codex/waiting", rows)
        self.assertEqual(len(rows), 251)

    def append(self, kind, payload, stamp="2026-11-26T09:00:00Z"):
        with self.log.open("ab") as out:
            out.write(
                json.dumps(dict(type=kind, payload=payload, timestamp=stamp)).encode() + b"\n"
            )

    def question(self):
        self.append(
            "response_item",
            dict(
                type="function_call",
                name="functions.request_user_input",
                call_id="q",
                arguments='{"questions":[{"question":"continue?"}]}',
            ),
        )

    def read(self):
        stat = self.log.stat()
        return b.transcript(str(self.log), stat.st_size, stat.st_mtime)

    def test_pending_survives_large_output_and_reader_restart(self):
        self.question()
        self.assertEqual(self.read()[0], "input")
        self.append(
            "response_item", dict(type="function_call_output", call_id="other", output="x" * 800000)
        )
        self.assertEqual(self.read()[0], "input")
        reader = b.transcript_reader(str(self.log))
        self.assertEqual(reader.offset, self.log.stat().st_size)
        self.assertEqual(b.TranscriptReader().read(str(self.log))[0], "input")
        self.append("response_item", dict(type="function_call_output", call_id="q", output="yes"))
        self.assertEqual(self.read()[0], "running")

    def test_latest_user_prompt_ignores_injected_context_and_assistant_messages(self):
        self.append("event_msg", {"type": "user_message", "message": "First request"})
        self.question()
        before = self.read()
        self.append(
            "response_item",
            {
                "type": "message",
                "role": "user",
                "content": [
                    {
                        "type": "input_text",
                        "text": "# Files mentioned by the user:\n## screenshot.png\n\n## My request:\nShow the newest request",
                    },
                    {"type": "input_text", "text": '<image name="screenshot.png">'},
                    {"type": "input_image", "image_url": "data:image/png;base64,eA=="},
                    {"type": "input_text", "text": "</image>"},
                ],
            },
        )
        for role, text in [
            ("assistant", "Assistant reply"),
            ("developer", "Developer instruction"),
            ("user", '<hook_prompt hook_run_id="test">Review comments</hook_prompt>'),
            ("user", "<environment_context><cwd>/work</cwd></environment_context>"),
            ("user", "# AGENTS.md instructions\nRead these rules"),
        ]:
            self.append(
                "response_item",
                {
                    "type": "message",
                    "role": role,
                    "content": [{"type": "input_text", "text": text}],
                },
            )
        self.assertEqual(self.read(), before)
        reader = b.transcript_reader(str(self.log))
        self.assertEqual(reader.title, "Show the newest request")
        self.append(
            "response_item",
            {
                "type": "message",
                "role": "user",
                "content": [
                    {
                        "type": "input_text",
                        "text": '<send_user_message_question_reply>[{"question":"Choose a branch","answer":"Keep develop"}]</send_user_message_question_reply>',
                    }
                ],
            },
        )
        self.read()
        self.assertEqual(reader.title, "Keep develop")

    def test_large_image_preserves_prompt_without_publishing_partial_records(self):
        self.append("event_msg", {"type": "user_message", "message": "Previous request"})
        self.question()
        before = self.read()
        record = (
            json.dumps(
                {
                    "type": "response_item",
                    "payload": {
                        "type": "message",
                        "role": "user",
                        "content": [
                            {
                                "type": "input_text",
                                "text": "Use this screenshot to fix the preview",
                            },
                            {
                                "type": "input_image",
                                "image_url": "data:image/png;base64," + "x" * 1800000,
                            },
                        ],
                    },
                }
            ).encode()
            + b"\n"
        )
        with self.log.open("ab") as out:
            out.write(record[:300000])
        self.assertEqual(self.read(), before)
        reader = b.transcript_reader(str(self.log))
        self.assertEqual(reader.title, "Previous request")
        with self.log.open("ab") as out:
            out.write(record[300000:])
        self.assertEqual(self.read(), before)
        self.assertEqual(reader.title, "Use this screenshot to fix the preview")
        self.append(
            "response_item",
            {
                "type": "function_call_output",
                "call_id": "other",
                "output": "x" * 800000,
            },
        )
        self.assertEqual(self.read(), before)
        restarted = b.TranscriptReader()
        self.assertEqual(restarted.read(str(self.log)), before)
        self.assertEqual(restarted.title, reader.title)
        self.log.write_text("")
        self.append("event_msg", {"type": "task_started"})
        self.read()
        self.assertEqual(reader.title, "")

    def test_hooks_keep_latest_user_prompt_through_completion(self):
        for event, prompt in [
            ("UserPromptSubmit", "First request"),
            ("UserPromptSubmit", "Check the newest task"),
            ("UserPromptSubmit", "<task-notification><task-id>abc</task-id></task-notification>"),
            ("Stop", ""),
        ]:
            payload = {
                "session_id": "latest",
                "hook_event_name": event,
                "prompt": prompt,
            }
            with (
                patch.object(sys, "stdin", io.StringIO(json.dumps(payload))),
                patch.object(b, "hook_owner", return_value=None),
                patch.object(b, "controlling_tty", return_value=""),
            ):
                b.hook("Claude Code")
        result = b.stored(self.db, time.time())["Claude Code/latest"]
        self.assertEqual(result["title"], "Check the newest task")
        self.assertEqual(result["state"], "done")

    def test_split_json_and_split_oversized_line(self):
        self.question()
        self.assertEqual(self.read()[0], "input")
        with self.log.open("ab") as out:
            out.write(b'{"type":"large","data":"' + b"x" * 180000)
        self.assertEqual(self.read()[0], "input")
        with self.log.open("ab") as out:
            out.write(b'x"*}\n')  # A damaged oversized record must not consume the next event.
            out.write(b'{"type":"event_msg","payload":{"type":"task_com')
        self.assertEqual(self.read()[0], "input")
        with self.log.open("ab") as out:
            out.write(b'plete"},"timestamp":"2026-11-26T09:00:02Z"}\n')
        self.assertEqual(self.read()[0], "done")

    def test_rotation_truncation_and_same_size_rewrite(self):
        self.question()
        self.assertEqual(self.read()[0], "input")
        self.log.write_text("")
        self.append("event_msg", {"type": "task_complete"})
        self.assertEqual(self.read()[0], "done")
        replacement = self.root / "replacement"
        replacement.write_text(self.log.read_text().replace("task_complete", "task_started "))
        os.replace(replacement, self.log)
        self.assertEqual(self.read()[0], "unknown")
        self.log.write_text(self.log.read_text().replace("task_started ", "task_complete"))
        self.assertEqual(self.read()[0], "done")

    def test_new_completion_has_new_timestamp(self):
        self.append("event_msg", {"type": "task_complete"})
        first = self.read()
        self.append("response_item", {"type": "message", "content": []}, "2026-11-26T09:00:01Z")
        self.assertEqual(first[2], self.read()[2])
        self.append("event_msg", {"type": "task_started"}, "2026-11-26T09:00:02Z")
        self.append("event_msg", {"type": "task_complete"}, "2026-11-26T09:00:03Z")
        self.assertGreater(self.read()[2], first[2])
        b.record(self.db, "Codex", "s", "", b.EMPTY, ("done", "done", ""), stamp=10)
        b.record(self.db, "Codex", "s", "", b.EMPTY, ("done", "done", ""), stamp=20)
        self.assertEqual(
            self.db.execute("SELECT since FROM sessions WHERE id='Codex/s'").fetchone()[0], 20
        )

    def test_run_preserves_umask_but_keeps_private_storage(self):
        script = str(Path(b.__file__).resolve())
        env = {**os.environ, "FOCALWISP_DATA_DIR": str(self.root / "child-data")}
        command = [
            sys.executable,
            "-B",
            script,
            "run",
            "Test",
            sys.executable,
            "-c",
            'import os; open("created","w").close(); print(oct(os.stat("created").st_mode & 0o777))',
        ]
        result = subprocess.run(
            command, cwd=self.root, env=env, umask=0o022, capture_output=True, text=True, check=True
        )
        self.assertEqual(result.stdout.strip(), "0o644")
        self.assertEqual(
            (self.root / "child-data" / "sessions.sqlite3").stat().st_mode & 0o777, 0o600
        )


if __name__ == "__main__":
    unittest.main()
