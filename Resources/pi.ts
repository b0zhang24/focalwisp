// FocalWisp managed observer: Pi
// FOCALWISP_OBSERVER

export default function focalwisp(pi) {
  const send = (ctx, action, title = "", key = "") => {
    const session = ctx.sessionManager?.getSessionId?.()
    if (session) report("Pi", session, ctx.cwd, action, title, key)
  }
  pi.on("before_agent_start", (event, ctx) => { send(ctx, "running", event.messageType === "custom" ? "" : event.prompt) })
  pi.on("ui_prompt_start", (_, ctx) => { send(ctx, "input", "", "ui") })
  pi.on("ui_prompt_end", (_, ctx) => { send(ctx, "resolve", "", "ui") })
  pi.on("agent_settled", (_, ctx) => { send(ctx, "done") })
  pi.on("session_shutdown", (_, ctx) => { send(ctx, "closed") })
}
