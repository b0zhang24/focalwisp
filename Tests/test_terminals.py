import io
import json
import os
from pathlib import Path
import socket
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Resources"))
import bridge as b
import discovery as d
import terminals as t


class TerminalTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory(prefix="fw-term-", dir="/private/tmp")
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.socket_path = str(self.root / "control")
        self.socket = socket.socket(socket.AF_UNIX)
        self.socket.bind(self.socket_path)
        self.addCleanup(self.socket.close)
        self.tty = "/dev/ttys004"

    def env(self, kind):
        return {
            "TERM_PROGRAM": "Apple_Terminal" if kind == "terminal" else kind,
            "TERM_PROGRAM_VERSION": "1.4.0",
            "WEZTERM_PANE": "4",
            "WEZTERM_UNIX_SOCKET": self.socket_path,
            "KITTY_WINDOW_ID": "7",
            "KITTY_LISTEN_ON": "unix:" + self.socket_path,
        }

    def test_native_capture_and_legacy_priority(self):
        for kind in t.KINDS:
            with self.subTest(kind=kind):
                target = b.host_route(self.env(kind), self.tty)
                self.assertEqual(target["kind"], kind)
                self.assertEqual(json.loads(target["value"])["tty"], self.tty)
                self.assertEqual(b.host_route(self.env(kind))["kind"], kind + "App")
        self.assertEqual(b.host_route(dict(self.env("kitty"), TERM="xterm-kitty", TERM_PROGRAM="Apple_Terminal"), self.tty)["kind"], "kitty")
        guid = "6e8745e0-463b-4233-aa7e-c2d7aeb3e389"
        self.assertEqual(b.host_route(dict(self.env("ghostty"), CMUX_SURFACE_ID=guid), self.tty), b.route("cmux", guid))
        self.assertEqual(b.host_route(dict(self.env("terminal"), ITERM_SESSION_ID=guid), self.tty)["kind"], "terminal")
        self.assertEqual(b.host_route({"ITERM_SESSION_ID": guid}), b.route("iterm", guid))
        self.assertEqual(b.host_route({"TERM_PROGRAM": "WarpTerminal"})["kind"], "warp")

    def test_missing_or_remote_capabilities_only_open_app(self):
        for kind in t.KINDS:
            for marker in ("TMUX", "STY", "ZELLIJ", "SSH_TTY", "SSH_CONNECTION"):
                with self.subTest(kind=kind, marker=marker):
                    self.assertEqual(b.host_route(dict(self.env(kind), **{marker: "yes"}), self.tty)["kind"], kind + "App")
        for version in ("1.3.9", "invalid"):
            self.assertEqual(b.host_route(dict(self.env("ghostty"), TERM_PROGRAM_VERSION=version), self.tty)["kind"], "ghosttyApp")
        for kind, name, values in [
            ("wezterm", "WEZTERM_UNIX_SOCKET", ["", "/does/not/exist", "tcp:localhost:123"]),
            ("kitty", "KITTY_LISTEN_ON", ["", "/tmp/kitty", "tcp:localhost:123"]),
            ("wezterm", "WEZTERM_PANE", ["", "-1", "4; echo hello"]),
            ("kitty", "KITTY_WINDOW_ID", ["", "bad"]),
        ]:
            for value in values:
                self.assertEqual(b.host_route(dict(self.env(kind), **{name: value}), self.tty)["kind"], kind + "App")
        self.assertIsNone(t.terminal_route({"TERM_PROGRAM": "iTerm.app", "KITTY_WINDOW_ID": "7"}, self.tty))

    def test_hook_enriches_after_owner_tty_is_known(self):
        owner = {"owner": "31", "owner_started": "Thu Nov 26 11:43:04 2026", "tty": self.tty}
        with patch.object(b, "ROOT", self.root / "state"), patch.object(b, "hook_owner", return_value=owner), patch.object(b, "controlling_tty", return_value=""):
            for kind in t.KINDS:
                payload = {"session_id": kind, "hook_event_name": "UserPromptSubmit", "cwd": "/work", "prompt": "Check this"}
                with patch.dict(os.environ, self.env(kind), clear=True), patch.object(sys, "stdin", io.StringIO(json.dumps(payload))):
                    b.hook("Claude Code")
            with b.database() as db:
                sessions = b.stored(db, time.time())
            self.assertEqual(len(sessions), 4)
            for kind in t.KINDS:
                target = sessions["Claude Code/" + kind]["target"]
                self.assertEqual(target["kind"], kind)
                self.assertEqual(json.loads(target["value"])["owner"], "31")

    def test_discovery_binds_unknown_rows_without_duplicate_or_mux_guess(self):
        started = "Thu Nov 26 11:43:04 2026"
        nodes = {
            "10": ("1", "", started, "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"),
            "11": ("10", self.tty, started, "/bin/zsh"),
            "12": ("11", self.tty, started, "/usr/local/bin/codex"),
        }
        row = b.item("Codex/one", "Codex", "/work", "Review", "running", "", dict(b.EMPTY, tty=self.tty), 0, 0, [])
        result = {row["id"]: row}
        with patch.object(d, "inspect_processes", return_value=nodes):
            d.add_sessions(result, b.item, b.route)
        self.assertEqual(len(result), 1)
        self.assertEqual(row["target"]["kind"], "terminal")
        nodes["11"] = ("10", "/dev/ttys099", started, "/bin/tmux")
        self.assertEqual(d.terminal_inventory(nodes)[0][4], "terminalApp")
        for app, expected in [("WezTerm", "weztermApp"), ("kitty", "kittyApp"), ("Ghostty", "ghostty")]:
            nodes["10"] = ("1", "", started, "/Applications/" + app + ".app/Contents/MacOS/" + app)
            nodes["11"] = ("10", self.tty, started, "/bin/zsh")
            with patch.object(d, "ghostty_supports_tty", return_value=True):
                self.assertEqual(d.terminal_inventory(nodes)[0][4], expected)

    def test_apple_script_targets_tty_and_rejects_dead_owner(self):
        for kind in ("terminal", "ghostty"):
            value = b.host_route(self.env(kind), self.tty)["value"]
            with patch.object(t, "run_command") as run, patch.object(t, "ghostty_supports_tty", return_value=True):
                t.focus(kind, value, "/Applications/test.app")
                self.assertEqual(run.call_args.args[0][-1], self.tty)
                self.assertTrue(run.call_args.args[0][1].endswith("focus-" + kind + ".applescript"))
        value = b.host_route(self.env("terminal"), self.tty, "31", "old start")["value"]
        with patch.object(t, "process_identity", return_value=("new start", self.tty)), patch.object(t, "run_command") as run:
            with self.assertRaisesRegex(t.FocusError, "terminal-closed"):
                t.focus("terminal", value, "/Applications/test.app")
            run.assert_not_called()

    def test_wezterm_checks_tty_and_socket_before_focusing(self):
        value = b.host_route(self.env("wezterm"), self.tty)["value"]
        for panes, succeeds in [([{"pane_id": 4, "tty_name": self.tty}], True), ([{"pane_id": 4, "tty_name": "/dev/ttys099"}], False), ([{"pane_id": 4}], False), ([], False)]:
            with patch.object(t, "run_command", side_effect=[json.dumps(panes), ""]) as run:
                if succeeds:
                    t.focus("wezterm", value, "/Applications/WezTerm.app")
                    self.assertEqual(run.call_args.args[0][-3:], ["activate-pane", "--pane-id", "4"])
                    self.assertEqual(run.call_args.args[1]["WEZTERM_UNIX_SOCKET"], self.socket_path)
                    self.assertIn("--no-auto-start", run.call_args.args[0])
                else:
                    with self.assertRaisesRegex(t.FocusError, "terminal-closed"):
                        t.focus("wezterm", value, "/Applications/WezTerm.app")
                    self.assertEqual(run.call_count, 1)
        with patch.object(t, "socket_identity", return_value=[1, 2]), patch.object(t, "run_command") as run:
            with self.assertRaisesRegex(t.FocusError, "terminal-closed"):
                t.focus("wezterm", value, "/Applications/WezTerm.app")
            run.assert_not_called()

    def test_kitty_checks_child_tty_and_handles_denial(self):
        value = b.host_route(self.env("kitty"), self.tty)["value"]
        windows = [{"tabs": [{"windows": [{"id": 7, "pid": 42}]}]}]
        with patch.object(t, "process_identity", return_value=("start", self.tty)), patch.object(t, "run_command", side_effect=[json.dumps(windows), ""]) as run:
            t.focus("kitty", value, "/Applications/kitty.app")
            self.assertEqual(run.call_args.args[0][-3:], ["focus-window", "--match", "id:7"])
            self.assertIn("unix:" + self.socket_path, run.call_args.args[0])
        with patch.object(t, "process_identity", return_value=("start", "/dev/ttys099")), patch.object(t, "run_command", return_value=json.dumps(windows)) as run:
            with self.assertRaisesRegex(t.FocusError, "terminal-closed"):
                t.focus("kitty", value, "/Applications/kitty.app")
            self.assertEqual(run.call_count, 1)
        with patch.object(t, "run_command", side_effect=t.FocusError("terminal-command-failed")):
            with self.assertRaisesRegex(t.FocusError, "terminal-kitty-unavailable"):
                t.focus("kitty", value, "/Applications/kitty.app")

    def test_subprocess_errors_are_bounded_and_reported(self):
        import subprocess
        for error, code in [(subprocess.TimeoutExpired("test", 8), "terminal-timeout"), (FileNotFoundError(), "terminal-cli-missing")]:
            with patch.object(t.subprocess, "run", side_effect=error):
                with self.assertRaisesRegex(t.FocusError, code):
                    t.run_command(["test"])
        with patch.object(t.subprocess, "run", return_value=subprocess.CompletedProcess([], 1, "", "Not authorized (-1743)")):
            with self.assertRaisesRegex(t.FocusError, "terminal-automation-denied"):
                t.run_command(["test"])


if __name__ == "__main__":
    unittest.main()
