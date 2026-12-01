import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
LAUNCHER = ROOT / "Resources/focalwisp"


class PythonRuntimeTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="focalwisp-runtime-test-")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.env = dict(os.environ, HOME=str(self.root), FOCALWISP_PYTHON=sys.executable,
                        PI_CODING_AGENT_DIR=str(self.root/'pi'), OPENCODE_CONFIG_DIR=str(self.root/'opencode'),
                        COPILOT_HOME=str(self.root/'copilot'),
                        FOCALWISP_DATA_DIR=str(self.root / "state"),
                        CODEX_HOME=str(self.root / "codex"),
                        CLAUDE_CONFIG_DIR=str(self.root / "claude"),
                        GEMINI_CONFIG_DIR=str(self.root / "gemini"))

    def invoke(self, *args, input="", launcher=LAUNCHER, env=None):
        return subprocess.run(["/bin/sh", str(launcher), *args], input=input,
                              capture_output=True, text=True, env=env or self.env, timeout=10)

    def test_explicit_python_and_launcher_symlink_with_spaces(self):
        folder = self.root / "custom python"
        folder.mkdir()
        python = folder / "python3"
        python.symlink_to(sys.executable)
        self.env.update(FOCALWISP_PYTHON=str(python), PATH="/usr/bin:/bin")
        link = self.root / "focalwisp link"
        link.symlink_to(LAUNCHER)
        result = self.invoke("python-info", launcher=link)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertGreaterEqual(tuple(map(int, json.loads(result.stdout)["version"].split(".")[:2])), (3, 9))

    def test_default_runtime_works_without_shell_configuration(self):
        env = dict(self.env, PATH="/usr/bin:/bin")
        env.pop("FOCALWISP_PYTHON")
        result = self.invoke("python-info", env=env)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(Path(json.loads(result.stdout)["path"]).is_absolute())

    def test_missing_or_unusable_python_preserves_hook_exit_contract(self):
        broken = self.root / "broken-python"
        broken.write_text("#!/bin/sh\nexit 1\n")
        broken.chmod(0o700)
        for path in (str(self.root / "missing"), str(broken), "python3"):
            self.env["FOCALWISP_PYTHON"] = path
            result = self.invoke("connect", "Codex")
            self.assertEqual(result.returncode, 127)
            self.assertIn("brew install python", result.stderr)
            for agent in ("Claude Code", "Codex", "Antigravity"):
                result = self.invoke("hook", agent, input="{}")
                self.assertEqual(result.returncode, 0)
                self.assertEqual(result.stdout, "{}\n" if agent == "Antigravity" else "")
                self.assertEqual(result.stderr, "")
        self.assertFalse((self.root / "codex").exists())

    def test_hung_interpreter_probe_does_not_block_hook(self):
        hung = self.root / "hung-python"
        hung.write_text("#!/bin/sh\nexec /bin/sleep 60\n")
        hung.chmod(0o700)
        self.env["FOCALWISP_PYTHON"] = str(hung)
        result = self.invoke("hook", "Antigravity", input="{}")
        self.assertEqual((result.returncode, result.stdout, result.stderr), (0, "{}\n", ""))

    def test_hook_reads_stdin_and_ignores_python_environment_overrides(self):
        poison = self.root / "poison"
        poison.mkdir()
        (poison / "sqlite3.py").write_text("raise RuntimeError('wrong import')\n")
        self.env.update(PYTHONHOME=str(poison), PYTHONPATH=str(poison))
        payload = {"session_id": "runtime-test", "hook_event_name": "UserPromptSubmit",
                   "prompt": "Check runtime", "cwd": str(self.root)}
        result = self.invoke("hook", "Claude Code", input=json.dumps(payload))
        self.assertEqual((result.returncode, result.stdout, result.stderr), (0, "", ""))
        with sqlite3.connect(self.root / "state/sessions.sqlite3") as db:
            self.assertEqual(db.execute("SELECT id,title FROM sessions").fetchall(),
                             [("Claude Code/runtime-test", "Check runtime")])

    def test_broken_bridge_is_still_nonblocking(self):
        resources = self.root / "broken Resources"
        resources.mkdir()
        launcher = resources / "focalwisp"
        shutil.copy2(LAUNCHER, launcher)
        (resources / "bridge.py").write_text("raise RuntimeError('broken collector')\n")
        for agent in ("Codex", "Antigravity"):
            result = self.invoke("hook", agent, launcher=launcher, input="{}")
            self.assertEqual(result.returncode, 0)
            self.assertEqual(result.stdout, "{}\n" if agent == "Antigravity" else "")
            self.assertEqual(result.stderr, "")

    def test_disconnect_all_cli_is_idempotent_and_attempts_each_client(self):
        for agent in ("Claude Code", "Codex", "Antigravity"):
            result = self.invoke("connect", agent)
            self.assertEqual(result.returncode, 0, result.stderr)
        codex = self.root / "codex/hooks.json"
        codex.write_text("{")
        result = self.invoke("disconnect", "all")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Codex", result.stderr)
        self.assertEqual(codex.read_text(), "{")
        for file in ("claude/settings.json", "gemini/config/hooks.json"):
            self.assertEqual(json.loads((self.root / file).read_text()), {})
        codex.write_text("{}")
        self.assertEqual(self.invoke("disconnect", "all").returncode, 0)
        before = sorted(p.name for p in (self.root / "state").glob("backup-*.json"))
        self.assertEqual(self.invoke("disconnect", "all").returncode, 0)
        self.assertEqual(before, sorted(p.name for p in (self.root / "state").glob("backup-*.json")))


if __name__ == "__main__":
    unittest.main()
