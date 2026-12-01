// FocalWisp managed observer: OpenCode
// FOCALWISP_OBSERVER

export default async function focalwisp({ client, directory }) {
  const roots = new Map()
  const active = new Set()
  const prompts = new Map()
  let events = Promise.resolve()
  async function handle({ type, properties: p }) {
    if (!p) return
    const id = p.sessionID || p.info?.id
    if (!id) return
    if (type === "session.created" || type === "session.updated") {
      if (active.has(id)) roots.set(id, !p.info.parentID)
      return
    }
    if (type === "session.deleted") {
      if (roots.get(id)) report("OpenCode", id, directory, "closed")
      roots.delete(id)
      active.delete(id)
      prompts.delete(id)
      return
    }
    const actions = { "permission.asked": "approval", "permission.replied": "resolve",
      "question.asked": "input", "question.replied": "resolve", "question.rejected": "resolve" }
    let action = actions[type]
    if (type === "session.status") {
      if (p.status.type === "idle") {
        if (!active.delete(id)) return
        action = "done"
      } else {
        if (active.has(id)) return
        active.add(id)
        action = "running"
      }
    }
    if (!action) return
    if (!roots.has(id)) {
      const { data } = await client.session.get({ path: { id } })
      if (!data) return
      roots.set(id, !data.parentID)
    }
    if (roots.get(id)) report("OpenCode", id, directory, action, prompts.get(id), p.requestID || p.id || "",
      process.argv.some(arg => arg === "serve" || arg === "web"))
    if (action === "done") {
      roots.delete(id)
      prompts.delete(id)
    }
  }
  return {
    "chat.message": ({ sessionID }, output) => {
      const text = output?.parts?.find(part => part?.type === "text" && !part.synthetic)
      if (typeof text?.text === "string") prompts.set(sessionID, text.text.slice(0, 2048))
    },
    event: ({ event }) => {
      if (!/^(session\.(status|created|updated|deleted)|permission\.|question\.)/.test(event.type)) return
      events = events.then(() => handle(event)).catch(() => {})
    }
  }
}
