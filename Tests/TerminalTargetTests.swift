import Foundation

@main struct TerminalTargetTests {
  @MainActor static func main() async throws {
    let domain = "focalwisp-terminals-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let store = Store(defaults: defaults, now: 0)
    for (kind, host) in [("terminal", "Terminal"), ("ghostty", "Ghostty"), ("wezterm", "WezTerm"), ("kitty", "kitty")] {
      for appOnly in [false, true] {
        let target = Target(kind: kind + (appOnly ? "App" : ""), value: "locator", workspace: "")
        let confirmsSession = !appOnly && kind != "wezterm"
        precondition(target.host == host && target.opensSession == confirmsSession)
        precondition(target.button == (appOnly ? "打开应用" : (kind == "wezterm" ? "切换分屏" : "回到原会话")))
        let session = Session(id: target.kind, agent: "Codex", project: "", title: "Check", state: .done,
          detail: "", target: target, updated: 1, since: 1, history: [])
        store.accept(Feed(sessions: [session], claude: false, codex: false, issues: []))
        precondition(store.isCompletionUnread(session))
        do {
          try await store.reveal(session) { _ in throw NSError(domain: "test", code: 1) }
          preconditionFailure("Navigation must fail")
        } catch {}
        precondition(store.isCompletionUnread(session), "A failed focus must preserve unread status")
        try await store.reveal(session) { _ in }
        precondition(store.isCompletionUnread(session) == !confirmsSession, "App activation cannot confirm a specific session")
      }
    }
    let old = Data(#"{"kind":"iterm","value":"session","workspace":""}"#.utf8)
    let decoded = try JSONDecoder().decode(Target.self, from: old)
    precondition(decoded.opensSession)
    print("Terminal target tests passed")
  }
}
