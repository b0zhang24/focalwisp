// FocalWisp managed observer: OpenCode
// FOCALWISP_OBSERVER

import { Plugin } from "@opencode/plugin"

export default Plugin.define({
  id: "focalwisp",
  async setup(ctx) {
    const controller = new AbortController()
    const roots = new Map()
    const prompts = new Map()
    const actions = {
      "session.execution.started": "running", "session.execution.succeeded": "done",
      "session.execution.failed": "done", "session.execution.interrupted": "done",
      "permission.asked": "approval", "permission.replied": "resolve",
      "form.created": "input", "form.replied": "resolve", "form.cancelled": "resolve"
    }
    void (async () => {
      for await (const event of ctx.event.subscribe({ signal: controller.signal, types: [...Object.keys(actions), "session.inbox.enqueued", "session.deleted"] })) {
        try {
          if (ctx.location?.directory && event.location?.directory &&
              ctx.location.directory !== event.location.directory) continue
          const data = event.data
          const id = data.sessionID || data.request?.sessionID || data.form?.sessionID || event.metadata?.sessionID
          if (!id) continue
          if (event.type === "session.deleted") {
            prompts.delete(id)
            roots.delete(id)
            continue
          }
          if (event.type === "session.inbox.enqueued") {
            if (data.item?.type === "user") prompts.set(id, data.item.payload?.text?.slice(0, 2048))
            continue
          }
          if (!roots.has(id)) {
            const info = await ctx.session.get({ sessionID: id })
            if (!info) continue
            roots.set(id, { root: !info.parentID, cwd: info.location?.directory || info.directory || event.location?.directory || "" })
          }
          const { root, cwd } = roots.get(id)
          const action = actions[event.type]
          if (root) report("OpenCode", id, cwd, action, prompts.get(id),
            data.requestID || data.formID || data.id || data.request?.id || data.form?.id || "", true)
          if (action === "done") {
            roots.delete(id)
            prompts.delete(id)
          }
        } catch {}
      }
    })().catch(() => {})
    return () => controller.abort()
  }
})
