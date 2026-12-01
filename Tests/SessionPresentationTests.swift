import Foundation

@main
struct SessionPresentationTests {
  @MainActor static func main() async throws {
    try await checkAdditionalSources()
    precondition(session(agent: "Codex").agentGroup == "Codex")
    precondition(session(agent: "Codex App").agentGroup == "Codex")
    precondition(session(agent: "Antigravity").agentGroup == "Antigravity")
    precondition(session(agent: "Antigravity CLI").agentGroup == "Antigravity")
    precondition(session(agent: "Claude Code").agentGroup == "Claude Code")
    let domain = "focalwisp-presentation-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let store = Store(defaults: defaults, now: 0)
    let records = [
      task("viewed", .done, 100), task("running", .running, 200),
      task("unread-new", .done, 30), task("approval-new", .approval, 20),
      task("unknown", .unknown, 300), task("unread-old", .done, 10),
      task("input-old", .input, 5),
    ]
    store.accept(Feed(sessions: records, claude: false, codex: false, issues: []))
    try await store.reveal(records[0]) { _ in }
    let ordered = store.ordered(store.sessions)
    precondition(
      ordered.map(\.id) == [
        "input-old", "approval-new", "unread-old", "unread-new", "running", "unknown", "viewed",
      ])
    precondition(store.waiting == 2 && store.unreadCompletions == 2 && store.runningCount == 1)
    precondition(store.bucket(for: records[0]) == .viewed)
    precondition(Phase.done.displayLabel(unread: true) == "完成 · 未查看")
    precondition(Phase.done.displayLabel(unread: false) == "已查看")
    precondition(Phase.approval.displayLabel(unread: false) == "待审批")
    precondition(store.ordered(Array(store.sessions.reversed())).map(\.id) == ordered.map(\.id))
    precondition(store.unreadCompletions == 2, "分组排序和筛选不能确认已读")
    precondition(store.menuBarSessions.map(\.id) == ["input-old", "approval-new", "unread-old"],
                 "菜单栏只展示最重要的三条，待处理先于未读完成，忽略已查看和未知会话")
    try await store.reveal(records[5]) { _ in }
    precondition(store.menuBarSessions.map(\.id) == ["input-old", "approval-new", "unread-new"])
    testUnknownDismissal()
    testStableRunningOrder()
    try await testRecentViewedOrder()
  }

  @MainActor private static func testRecentViewedOrder() async throws {
    let domain = "focalwisp-recent-viewed-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let store = Store(defaults: defaults, now: 0)
    let records = (1...12).map { index in
      Session(id: "\(index)", agent: "Codex", project: "", title: "Task \(index)",
        state: .done, detail: "", target: Target(kind: "codex", value: "\(index)", workspace: ""),
        updated: Double(100 - index), since: Double(index), history: [])
    }
    store.accept(Feed(sessions: records, claude: false, codex: false, issues: []))
    precondition(store.unreadCompletions == 12)
    for record in records { try await store.reveal(record) { _ in } }
    precondition(store.ordered(store.sessions).map(\.id) == (1...12).reversed().map { "\($0)" },
                 "已查看会话应按完成时间倒序，不能被后续活动时间挤到前面")
    precondition(store.unreadCompletions == 0)
  }

  @MainActor private static func testStableRunningOrder() {
    let domain = "focalwisp-order-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let store = Store(defaults: defaults, now: 0)
    func feed(_ target: Store, _ records: [Session]) -> [String] {
      target.accept(Feed(sessions: records, claude: false, codex: false, issues: []))
      return target.ordered(target.sessions.filter { $0.state == .running }).map(\.id)
    }
    precondition(feed(store, [task("a", .running, 1), task("b", .running, 2)]) == ["b", "a"])
    precondition(feed(store, [task("a", .running, 100), task("b", .running, 3)]) == ["b", "a"],
                 "活动时间变化不能让已有会话换位")
    let existing = [task("a", .running, 200), task("b", .running, 4)]
    let withNew = existing + [task("c", .running, 0)]
    precondition(feed(store, withNew) == ["c", "b", "a"], "新增会话置顶，不依赖它的活动时间")
    precondition(feed(store, Array(withNew.reversed())) == ["c", "b", "a"])
    precondition(store.ordered(store.sessions.filter { $0.id != "c" }).map(\.id) == ["b", "a"])
    precondition(feed(store, [task("a", .approval, 300), task("b", .running, 4), task("c", .running, 0)]) == ["c", "b"])
    precondition(feed(store, withNew) == ["c", "b", "a"], "已有会话恢复进行中时保留相对顺序")
    precondition(feed(store, [task("a", .running, 400), task("c", .running, 0)]) == ["c", "a"])
    precondition(feed(store, withNew) == ["c", "b", "a"], "采集暂时缺失不能被当作新增会话")
    let restarted = Store(defaults: defaults, now: 300)
    precondition(feed(restarted, withNew) == ["c", "b", "a"], "重启后保留已有顺序")
    precondition(feed(restarted, withNew + [task("d", .running, 1), task("e", .running, 2)]) == ["e", "d", "c", "b", "a"])
    print("进行中稳定排序、新增置顶、筛选、状态切换、采集恢复和重启回归通过")
  }

  @MainActor private static func testUnknownDismissal() {
    let domain = "focalwisp-dismissal-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let first = task("first", .unknown, 1)
    let second = task("second", .unknown, 2)
    let known = [task("running", .running, 3), task("approval", .approval, 4),
                 task("input", .input, 5), task("done", .done, 6)]
    let all = [first, second] + known
    let store = Store(defaults: defaults, now: 0)
    feed(store, all)
    store.selected = first.id
    store.dismissUnknown([first])
    precondition(!store.sessions.contains { $0.id == first.id })
    precondition(store.selected != first.id && store.dismissedUnknownCount == 1)
    precondition(store.sessions.contains { $0.id == second.id })
    feed(store, all)
    precondition(!store.sessions.contains { $0.id == first.id }, "下一轮采集不能恢复已移除的未知会话")

    let restored = Store(defaults: defaults, now: 300)
    feed(restored, [])
    feed(restored, all)
    precondition(restored.dismissedUnknownCount == 1, "重启或采集暂时缺失不能丢失移除记录")
    restored.restoreDismissedUnknown()
    precondition(restored.sessions.count == all.count && restored.dismissedUnknownCount == 0)
    restored.dismissUnknown(all)
    precondition(restored.sessions.count == known.count)
    precondition(restored.waiting == 2 && restored.runningCount == 1 && restored.unreadCompletions == 1)

    let active = task(first.id, .running, 7)
    let newProcess = task("new-process", .unknown, 8)
    feed(restored, [active, second, newProcess] + known)
    precondition(restored.sessions.contains { $0.id == first.id && $0.state == .running })
    precondition(restored.sessions.contains { $0.id == newProcess.id })
    precondition(restored.dismissedUnknownCount == 1)
    feed(restored, [first, second] + known)
    precondition(restored.sessions.contains { $0.id == first.id }, "明确状态应解除旧的移除记录")
    restored.dismissUnknown([active])
    feed(restored, [task(first.id, .approval, 9), second] + known)
    precondition(restored.waiting == 3 && restored.sessions.contains { $0.id == first.id })

    let uncertainDone = task("done", .unknown, 10)
    feed(restored, [uncertainDone])
    restored.dismissUnknown([uncertainDone])
    precondition(restored.sessions.contains { $0.id == "done" && $0.state == .done })
    precondition(restored.unreadCompletions == 1, "移除未知条目不能清掉已知的未读完成任务")
    print("未知会话单条移除、批量移除、恢复、重启和状态恢复回归通过")
  }

  @MainActor private static func feed(_ store: Store, _ records: [Session]) {
    store.accept(Feed(sessions: records, claude: false, codex: false, issues: []))
  }

  @MainActor private static func checkAdditionalSources() async throws {
    let domain = "focalwisp-agent-upgrade-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    defaults.set(10.0, forKey: "sessionTrackingStartedAt")
    let store = Store(defaults: defaults, now: 100)
    func row(_ phase: Phase, at stamp: Double) -> Session {
      Session(id: "T3 Code/t", agent: "T3 Code", project: "", title: "task", state: phase,
              detail: "", target: Target(kind: "t3App", value: "", workspace: ""),
              updated: stamp, since: stamp, history: [])
    }
    feed(store, [row(.done, at: 80)])
    precondition(store.unreadCompletions == 0)
    feed(store, [row(.running, at: 90)])
    precondition(store.runningCount == 1)
    let done = row(.done, at: 110)
    feed(store, [done])
    try await store.reveal(done) { _ in }
    precondition(store.isCompletionUnread(done))
    let restored = Store(defaults: defaults, now: 200)
    feed(restored, [done])
    precondition(restored.isCompletionUnread(done))
    let child = task("Antigravity/child", .done, 115)
    feed(restored, [child])
    precondition(restored.unreadCompletions == 2)
    restored.accept(Feed(sessions: [], claude: false, codex: false, excludedSessionIDs: [child.id], issues: []))
    let reopened = Store(defaults: defaults, now: 201)
    precondition(reopened.unreadCompletions == 1 && reopened.isCompletionUnread(done))
  }

  private static func task(_ id: String, _ phase: Phase, _ stamp: Double) -> Session {
    Session(
      id: id, agent: "Codex", project: "/projects/demo", title: id, state: phase, detail: "",
      target: Target(kind: "codex", value: id, workspace: ""), updated: stamp, since: stamp,
      history: [])
  }

  private static func session(agent: String) -> Session {
    Session(
      id: agent, agent: agent, project: "", title: agent, state: .running, detail: "",
      target: Target(kind: "unknown", value: "", workspace: ""), updated: 1, since: 1, history: [])
  }
}
