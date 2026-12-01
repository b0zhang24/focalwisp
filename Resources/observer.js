import { spawn } from "node:child_process"

const launcher = "FOCALWISP_LAUNCHER"
let pending = Promise.resolve()

function report(agent, session, cwd, action, prompt = "", request = "", sharedServer = false) {
  if (!session) return
  const payload = JSON.stringify({
    session_id: session, cwd, action, prompt: typeof prompt === "string" ? prompt.slice(0, 2048) : "",
    request_id: request, shared_server: sharedServer, observed: Date.now() / 1000
  })
  pending = pending.then(() => new Promise(resolve => {
    const child = spawn(launcher, ["hook", agent], { stdio: ["pipe", "ignore", "ignore"], timeout: 5000 })
    child.once("error", resolve)
    child.once("close", resolve)
    child.stdin.on("error", () => {})
    child.stdin.end(payload)
  })).catch(() => {})
}
