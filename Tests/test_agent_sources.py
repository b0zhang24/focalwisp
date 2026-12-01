import contextlib
import io
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

RESOURCES = Path(__file__).resolve().parents[1] / "Resources"
sys.path.insert(0, str(RESOURCES))
import agent_hooks
import agent_sessions
import bridge
from discovery import interpreter_agent


class AgentCoverageTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.now = time.time()
        env = dict(HOME=temp.name, FOCALWISP_DATA_DIR=temp.name + "/store", FOCALWISP_PYTHON=sys.executable,
                   XDG_CONFIG_HOME=temp.name + "/config", XDG_DATA_HOME=temp.name + "/data",
                   OPENCODE_CONFIG_DIR=temp.name + "/oc", PI_CODING_AGENT_DIR=temp.name + "/pi",
                   COPILOT_HOME=temp.name + "/copilot", T3CODE_HOME=temp.name + "/t3", DSH_HOME=temp.name + "/dsh",
                   CLINE_DATA_DIR=temp.name + "/cline")
        for p in (patch.dict(os.environ, env), patch.object(bridge, "HOME", self.home),
                  patch.object(bridge, "ROOT", self.home / "store"), patch.object(bridge, "GEMINI", self.home / "gemini"),
                  patch.object(bridge, "hook_owner", return_value={}), patch.object(bridge, "controlling_tty", return_value=""),
                  patch.object(bridge, "host_route", return_value=bridge.EMPTY), patch.object(bridge, "terminal_route", return_value=None)):
            p.start()
            self.addCleanup(p.stop)

    def collect(self, fn, items=None):
        items = {} if items is None else items
        fn(self.home, items, self.now, bridge.item, bridge.NAMES, bridge.user_prompt)
        return items

    def send(self, agent, event, fields):
        with patch.object(sys, "stdin", io.StringIO(json.dumps(fields))):
            bridge.hook(agent, event)
        with contextlib.closing(bridge.database()) as db:
            return dict(db.execute("SELECT * FROM sessions WHERE agent=?", (agent,)).fetchone() or {})

    def test_json_install_relocate_disconnect_preserves_foreign_hooks(self):
        for agent, events in agent_hooks.EVENTS.items():
            with self.subTest(agent=agent):
                path = bridge.hook_file(agent)
                path.parent.mkdir(parents=True)
                original = {"version": 1, "other": True, "hooks": {events[0]: [{"command": "other"}]}}
                path.write_text(json.dumps(original))
                bridge.install(agent)
                cfg = json.loads(path.read_bytes())
                self.assertTrue(bridge.configured(agent))
                self.assertEqual(cfg["hooks"][events[0]][0], {"command": "other"})
                before = path.read_bytes()
                bridge.install(agent)
                self.assertEqual(path.read_bytes(), before)
                self.assertFalse(bridge.owns_hook("not-focalwisp hook Cursor", agent, events[0]))
                bridge.uninstall(agent)
                self.assertEqual(json.loads(path.read_bytes()), original)
                self.assertFalse(bridge.configured(agent))

    def test_host_callbacks(self):
        cases = [
            ("GitHub Copilot CLI", {"sessionId": "abc", "cwd": "/project"}, "userPromptSubmitted",
             "notification", {"notification_type": "elicitation_dialog"}, "postToolUse", {"toolName": "ask_user"}, "agentStop", "input"),
            ("Gemini CLI", {"session_id": "abc", "cwd": "/project"}, "BeforeAgent",
             "Notification", {"notification_type": "ToolPermission", "tool_use_id":"tool-a"},
             "AfterTool", {"tool_use_id":"tool-a"}, "AfterAgent", "approval"),
        ]
        for agent, base, start, wait, notice, resolve, reply, done, waiting in cases:
            with self.subTest(agent=agent):
                self.assertEqual(self.send(agent, resolve, {**base, **reply}), {})
                row = self.send(agent, start, {**base, "prompt": "real prompt"})
                self.assertEqual((row["state"], row["title"]), ("running", "real prompt"))
                self.assertEqual(self.send(agent, wait, {**base, **notice})["state"], waiting)
                self.assertEqual(self.send(agent, resolve, {**base, "tool_use_id":"other"})["state"], waiting)
                self.assertEqual(self.send(agent, resolve, {**base, **reply})["state"], "running")
                self.assertEqual(self.send(agent, done, base)["state"], "done")
        payload = {"conversation_id": "c", "workspace_roots": ["/cursor"], "prompt": "cursor prompt"}
        row = self.send("Cursor", "beforeSubmitPrompt", payload)
        self.assertEqual((row["project"], row["title"]), ("/cursor", "cursor prompt"))
        self.assertEqual(self.send("Cursor", "stop", payload)["state"], "done")
        launcher = str(RESOURCES / "focalwisp")
        for agent, event, output in (("Cursor", "beforeSubmitPrompt", {"continue": True}),
                                     ("Gemini CLI", "Notification", {})):
            proc = subprocess.run([launcher, "hook", agent, event], input="{broken",
                                  capture_output=True, text=True, timeout=8)
            self.assertEqual((proc.returncode, json.loads(proc.stdout), proc.stderr), (0, output, ""))

    def test_plugin_order_and_pending_keys(self):
        for agent in agent_hooks.EXTENSIONS:
            with self.subTest(agent=agent):
                payload = {"session_id": "id", "cwd": "/project", "action": "running", "observed": self.now}
                self.send(agent, None, payload)
                self.send(agent, None, dict(payload, action="input", request_id="one", observed=self.now + 1))
                self.send(agent, None, dict(payload, action="approval", request_id="two", observed=self.now + 2))
                self.assertEqual(self.send(agent, None, dict(payload, action="resolve", request_id="one",
                                                            observed=self.now + 3))["state"], "approval")
                self.send(agent, None, dict(payload, action="done", observed=self.now + 4))
                self.assertEqual(self.send(agent, None, payload)["state"], "done")
                with patch("agent_hooks.shutil.which", return_value=None):
                    bridge.install(agent)
                    path = bridge.hook_file(agent)
                    self.assertTrue(bridge.configured(agent))
                    self.assertIn(str(RESOURCES / "focalwisp"), path.read_text())
                    bridge.uninstall(agent)
                    self.assertFalse(path.exists())
                    path.write_text("export default other")
                    with self.assertRaises(ValueError):
                        bridge.install(agent)
                    self.assertEqual(path.read_text(), "export default other")

    def test_dsh_compressed_and_plain_sessions(self):
        root = Path(os.environ["DSH_HOME"]) / "sessions/subdir"
        root.mkdir(parents=True)
        path = root / "a.jsonl"
        def event(kind, data):
            return {"type": kind, "data": data, "time": int(self.now * 1000)}
        rows = [{"type": "session", "id": "a", "cwd": "/dsh", "createdAt": self.now, "delegationDepth": 0},
                event("turn/start", {}), event("user/message", {"content": [{"type": "text", "text": "question"}]}),
                event("tool/call", {"callId": "q", "name": "ask_user_question"}),
                event("approval/asked", {"id": "a1"}),
                event("tool/result", {"message": {"source": {"callId": "q"}}})]
        def write():
            path.write_text("".join(json.dumps(row) + "\n" for row in rows))
            return self.collect(agent_sessions.dsh)
        key = "DeepSeek Harness/a"
        self.assertEqual(write()[key]["state"], "approval")
        rows += [event("approval/decided", {"id": "a1"}), event("turn/end", {})]
        self.assertEqual((write()[key]["title"], write()[key]["state"]), ("question", "done"))
        if shutil.which("zstd"):
            packed = path.with_suffix(".jsonl.zstd")
            packed.write_bytes(subprocess.check_output(["zstd", "-cq", str(path)]))
            path.unlink()
            self.assertEqual(self.collect(agent_sessions.dsh)[key]["state"], "done")
            packed.unlink()
        rows[0]["delegationDepth"] = 1
        self.assertFalse(write())

    def test_t3_priority_and_provider_identity(self):
        root = Path(os.environ["T3CODE_HOME"]) / "userdata"
        root.mkdir(parents=True)
        (root / "environment-id").write_text("local-env")
        stamp = self.now
        with contextlib.closing(sqlite3.connect(root / "statev2.sqlite")) as db:
            db.executescript("""
                CREATE TABLE orchestration_v2_projection_threads(thread_id, title, updated_at, payload_json);
                CREATE TABLE orchestration_v2_projection_runs(thread_id, ordinal, status, requested_at, completed_at);
                CREATE TABLE orchestration_v2_projection_runtime_requests(thread_id, status, kind, created_at);
                CREATE TABLE orchestration_v2_projection_provider_threads(thread_id, owner_node_id, driver, payload_json);
            """)
            db.execute("INSERT INTO orchestration_v2_projection_threads VALUES('t','task',?,?)",
                       (stamp, json.dumps({"worktreePath": "/t3"})))
            db.execute("INSERT INTO orchestration_v2_projection_runs VALUES('t',1,'running',?,NULL)", (stamp,))
            db.execute("INSERT INTO orchestration_v2_projection_runtime_requests VALUES('t','pending','permission',?)", (stamp,))
            db.execute("INSERT INTO orchestration_v2_projection_provider_threads VALUES('t',NULL,'codex',?)",
                       (json.dumps({"nativeThreadRef": {"driver": "codex", "nativeId": "exact"}}),))
            db.commit()
            items = self.collect(agent_sessions.t3, {"Codex/exact": {}, "Codex/other": {}})
            row = items["T3 Code/t"]
            self.assertEqual((row["project"], row["state"], row["target"]["kind"]), ("/t3", "approval", "t3Thread"))
            self.assertEqual(set(items), {"Codex/other", "T3 Code/t"})
            db.execute("UPDATE orchestration_v2_projection_runtime_requests SET kind='user_input'")
            db.commit()
            self.assertEqual(self.collect(agent_sessions.t3)["T3 Code/t"]["state"], "input")
            db.execute("UPDATE orchestration_v2_projection_runtime_requests SET status='resolved'")
            db.execute("UPDATE orchestration_v2_projection_runs SET status='completed', completed_at=?", (stamp+1,))
            db.commit()
            self.assertEqual(self.collect(agent_sessions.t3)["T3 Code/t"]["since"], stamp+1)

    def test_opencode_and_cline_storage(self):
        root = Path(os.environ["XDG_DATA_HOME"]) / "opencode"
        root.mkdir(parents=True)
        ms = int(self.now * 1000)
        with contextlib.closing(sqlite3.connect(root / "opencode.db")) as db:
            db.executescript("""CREATE TABLE session(id, directory, title, time_updated, parent_id, time_archived);
                CREATE TABLE message(id,session_id,time_created,data);
                CREATE TABLE part(id,message_id,data);""")
            db.executemany("INSERT INTO session VALUES(?, '/repo', 'generated', ?, ?, NULL)",
                           [("s", ms, None), ("child", ms, "s")])
            db.execute("INSERT INTO message VALUES('u','s',?,?)", (ms-1, json.dumps({"role":"user"})))
            db.execute("INSERT INTO part VALUES('p','u',?)", (json.dumps({"type":"text","text":"real prompt"}),))
            db.execute("INSERT INTO message VALUES('a','s',?,?)",
                       (ms, json.dumps({"role":"assistant","finish":"stop","time":{"completed":ms}})))
            db.commit()
        rows = self.collect(agent_sessions.opencode)
        self.assertEqual(list(rows), ["OpenCode/s"])
        self.assertEqual((rows["OpenCode/s"]["title"], rows["OpenCode/s"]["state"]), ("real prompt","done"))
        cached = dict(rows["OpenCode/s"], state="running", updated=(ms-3)/1000, history=[])
        corrected = self.collect(agent_sessions.opencode, {"OpenCode/s": cached})["OpenCode/s"]
        self.assertEqual((corrected["state"], corrected["since"]), ("done", ms/1000))
        newer = dict(cached, state="input", updated=(ms+1)/1000)
        self.assertEqual(self.collect(agent_sessions.opencode, {"OpenCode/s": newer})["OpenCode/s"]["state"], "input")
        root = Path(os.environ["CLINE_DATA_DIR"]) / "tasks/c"
        root.mkdir(parents=True)
        (root / "ui_messages.json").write_text(json.dumps([
            {"type":"say","say":"text","text":"initial task","ts":ms-2},
            {"type":"say","say":"api_req_started","ts":ms-1},
            {"type":"ask","ask":"followup","ts":ms}]))
        row = self.collect(agent_sessions.cline)["Cline/c"]
        self.assertEqual((row["title"],row["state"]),("initial task","input"))

    def test_aider_callback_and_process_matching(self):
        sid = "60c99fa7-d279-49ff-82ff-7ea58d90eea1"
        with contextlib.closing(bridge.database()) as db:
            bridge.record(db,"Aider",sid,"/repo",bridge.EMPTY,("unknown","connected",""))
        with patch.dict(os.environ, FOCALWISP_AIDER_SESSION=sid):
            self.assertEqual(self.send("Aider", None, {})["state"], "done")
        self.assertTrue(agent_sessions.aider_has_notifier(["aider", "--notifications-command=x"], {}, self.home))
        self.assertEqual(interpreter_agent("/usr/bin/node /opt/lib/node_modules/@google/gemini-cli/dist/index.js"), "gemini")
        self.assertFalse(interpreter_agent("/usr/bin/node -e print('/node_modules/@google/gemini-cli/')"))

    @unittest.skipUnless(shutil.which("node"), "requires Node to exercise host adapters")
    def test_javascript_host_adapters(self):
        node = shutil.which("node")
        for file in ("pi.ts", "opencode.js", "opencode-v2.js"):
            with self.subTest(file=file):
                source = (RESOURCES / file).read_text().replace(
                    "// FOCALWISP_OBSERVER", "const calls = []; const report = (...args) => calls.push(args)")
                source = source.replace('import { Plugin } from "@opencode/plugin"', 'const Plugin = {define: p => p}')
                module = self.home / "plugin.mjs"
                module.write_text(source + "\nexport { calls }\n")
                if file == "pi.ts":
                    scenario = """
                    const handlers = {}
                    const ctx = {sessionManager: {getSessionId: () => "s"}, cwd: "/project"}
                    plugin({on: (name, fn) => handlers[name] = fn})
                    for (const event of ["before_agent_start", "ui_prompt_start", "ui_prompt_end", "agent_settled"])
                      handlers[event]({prompt:"ask"}, ctx)
                    """
                elif file == "opencode.js":
                    scenario = """
                    const h = await plugin({directory:"/project",client:{session:{get:async({path})=>({data:{parentID:path.id==='child'?'s':undefined}})}}})
                    h["chat.message"]({sessionID:"s"},{parts:[{type:"text",text:"ask"}]})
                    for (const [type, properties] of [
                      ["session.status",{status:{type:"busy"}}],["question.asked",{id:"q"}],
                      ["question.replied",{requestID:"q"}],["session.status",{status:{type:"idle"}}]
                    ]) h.event({event:{type, properties:{sessionID:"s", ...properties}}})
                    h.event({event:{type:"session.created",properties:{info:{id:"child",parentID:"s"}}}})
                    h.event({event:{type:"session.status",properties:{sessionID:"child",status:{type:"busy"}}}})
                    """
                else:
                    scenario = """
                    const events = [
                      {type:"session.inbox.enqueued",data:{sessionID:"s",item:{type:"user",payload:{text:"ask"}}}},
                      {type:"session.execution.started",data:{sessionID:"s"}},
                      {type:"form.created",data:{form:{id:"q",sessionID:"s"}}},
                      {type:"form.replied",data:{id:"q",sessionID:"s"}},
                      {type:"session.execution.succeeded",data:{sessionID:"s"}},
                      {type:"session.execution.started",data:{sessionID:"child"}}]
                    await plugin.setup({session:{get:async({sessionID})=>({directory:"/project",
                      parentID:sessionID==="child"?"s":undefined})},
                      event:{subscribe: async function* () {yield* events}}})
                    """
                script = 'import plugin, {calls} from "./plugin.mjs";\n' + scenario + """
                await new Promise(resolve => setTimeout(resolve, 20))
                console.log(JSON.stringify(calls))
                """
                run = subprocess.run([node,"--input-type=module","-e",script],cwd=self.home,
                                     capture_output=True,text=True,check=True,timeout=5)
                calls = json.loads(run.stdout)
                self.assertEqual([c[3] for c in calls], ["running","input","resolve","done"])
                self.assertEqual(calls[0][1:5], ["s","/project","running","ask"])

    def test_cline_index_and_t3_legacy(self):
        root = Path(os.environ["CLINE_DATA_DIR"]) / "db"
        root.mkdir(parents=True)
        with contextlib.closing(sqlite3.connect(root / "sessions.db")) as db:
            db.execute("CREATE TABLE sessions(session_id,started_at,ended_at,prompt,cwd,is_subagent,status)")
            db.executemany("INSERT INTO sessions VALUES(?,?,?,?,?,?,?)",
                           [(sid,self.now-4,self.now,"prompt","/work",sub,"completed")
                            for sid,sub in (("main",0),("child",1))])
            db.commit()
        rows = self.collect(agent_sessions.cline)
        self.assertEqual(list(rows), ["Cline/main"])
        self.assertEqual(rows["Cline/main"]["state"], "done")
        root = Path(os.environ["T3CODE_HOME"]) / "userdata"
        root.mkdir(parents=True)
        with contextlib.closing(sqlite3.connect(root / "state.sqlite")) as db:
            db.executescript("""CREATE TABLE projection_threads(thread_id,title,updated_at);
                CREATE TABLE projection_thread_sessions(thread_id,status,active_turn_id,updated_at);
                CREATE TABLE projection_thread_activities(thread_id,kind,created_at,payload_json);
                CREATE TABLE projection_turns(thread_id,status,requested_at,completed_at);""")
            db.execute("INSERT INTO projection_threads VALUES('s','thread',?)",(self.now,))
            db.execute("INSERT INTO projection_thread_sessions VALUES('s','running','turn',?)",(self.now,))
            db.execute("INSERT INTO projection_thread_activities VALUES('s','user-input.requested',?,?)",
                       (self.now,json.dumps({"requestId":"q"})))
            db.commit()
            self.assertEqual(self.collect(agent_sessions.t3)["T3 Code/s"]["state"],"input")
            db.execute("INSERT INTO projection_turns VALUES('s','completed',?,?)",(self.now-5,self.now))
            db.commit()
            self.assertEqual(self.collect(agent_sessions.t3)["T3 Code/s"]["state"],"done")
