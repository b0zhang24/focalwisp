import Foundation

@main
struct CompletionTrackerTests {
  @MainActor static func main() async throws {
    try testHistoryRetention()
    testPreferenceMigration()
    testBulkAcknowledgement()
    try await testAttentionAcknowledgement()
    let domain = "focalwisp-tests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let store = Store(defaults: defaults, now: 0)
    let a = session("a", .done, 1)
    let b = session("b", .done, 2)
    let c = session("c", .running, 3)
    func feed(_ sessions: [Session]) {
      store.accept(Feed(sessions: sessions, claude: false, codex: false, issues: []))
    }
    feed([a, b, c])
    precondition(store.unreadCompletions == 2 && store.activeCount == 1)
    store.selected = a.id
    precondition(store.unreadCompletions == 2, "仅选择会话不应确认已读")
    feed([a, b, c])
    precondition(store.unreadCompletions == 2, "重复采集保留每个未读任务")

    try await store.reveal(a) { _ in }
    precondition(store.unreadCompletions == 1)
    precondition(!store.isCompletionUnread(a) && store.isCompletionUnread(b))
    precondition(store.activeCount == 1, "逐条确认不改变进行中计数")
    try await store.reveal(a) { _ in }
    precondition(store.unreadCompletions == 1, "重复跳转不能再次减一")
    try await store.reveal(c) { _ in }
    precondition(store.unreadCompletions == 1 && store.activeCount == 1)

    do {
      try await store.reveal(b) { _ in throw TestFailure.navigation }
      preconditionFailure("失败的跳转应向上传播")
    } catch TestFailure.navigation {}
    precondition(store.unreadCompletions == 1 && store.isCompletionUnread(b))

    let cDone = session("c", .done, 4)
    feed([a, b, cDone])
    precondition(store.unreadCompletions == 2, "查看期间完成的任务也必须提醒")
    feed([a])
    precondition(store.unreadCompletions == 2 && store.sessions.count == 3, "采集暂时缺失不能丢失未读任务")

    let reloaded = Store(defaults: defaults, now: 300)
    precondition(reloaded.unreadCompletions == 2, "重启仍应显示尚未逐条确认的任务")
    reloaded.accept(Feed(sessions: [a, b, cDone], claude: false, codex: false, issues: []))
    precondition(!reloaded.isCompletionUnread(a) && reloaded.isCompletionUnread(b))

    let later = session("b", .done, 5)
    try await reloaded.reveal(b) { _ in
      reloaded.accept(Feed(sessions: [a, later, cDone], claude: false, codex: false, issues: []))
    }
    precondition(reloaded.isCompletionUnread(later), "旧跳转结果不能清掉更新一轮的完成")
    try await reloaded.reveal(later) { _ in }
    precondition(reloaded.unreadCompletions == 1 && reloaded.isCompletionUnread(cDone))

    let next = session("a", .done, 8)
    reloaded.accept(Feed(sessions: [next, later, cDone], claude: false, codex: false, issues: []))
    precondition(reloaded.unreadCompletions == 2, "同一会话新一轮完成仍需重新确认")
    let unknown = session("c", .unknown, 9)
    reloaded.accept(
      Feed(sessions: [next, later, unknown], claude: false, codex: false, issues: []))
    precondition(reloaded.isCompletionUnread(cDone), "暂时无法确定状态时保留已知完成任务")

    let activeDuringJump = session("next", .running, 10)
    let finishedDuringJump = session("next", .done, 11)
    reloaded.accept(
      Feed(
        sessions: [next, later, cDone, activeDuringJump], claude: false, codex: false, issues: []))
    try await reloaded.reveal(activeDuringJump) { _ in
      reloaded.accept(
        Feed(
          sessions: [next, later, cDone, finishedDuringJump], claude: false, codex: false,
          issues: []))
    }
    precondition(reloaded.isCompletionUnread(finishedDuringJump), "点击进行中会话不能预先确认后续完成")

    let appOnly = session("warp", .done, 12, kind: "warp")
    reloaded.accept(
      Feed(
        sessions: [next, later, cDone, finishedDuringJump, appOnly], claude: false, codex: false,
        issues: []))
    let before = reloaded.unreadCompletions
    try await reloaded.reveal(appOnly) { _ in }
    precondition(reloaded.unreadCompletions == before, "只激活应用无法确认已经查看具体会话")

    var tracker = CompletionTracker()
    tracker.observe([a, b])
    let encoded = try JSONEncoder().encode(tracker)
    tracker = try JSONDecoder().decode(CompletionTracker.self, from: encoded)
    tracker.markViewed(a)
    tracker.observe([a, b])
    precondition(tracker.count == 1)
    tracker.observe([session("b", .running, 3)])
    precondition(tracker.count == 0, "明确开始新一轮后按进行中状态展示")
    try await testAntigravityAcknowledgement()
    try await testColdStart()
    print("逐条确认、多任务计数、跳转失败、竞态和重启恢复回归通过")
  }

  @MainActor private static func testAttentionAcknowledgement() async throws {
    let domain = "focalwisp-attention-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let store = Store(defaults: defaults, now: 0)
    let approval = session("claude", .approval, 1, kind: "cmux")
    let question = session("question", .input, 2, kind: "warp")
    let hiddenByFilter = session("other", .approval, 3)
    let done = session("done", .done, 4)
    let running = session("active", .running, 5)
    let rows = [approval, question, hiddenByFilter, done, running]
    func feed(_ store: Store, _ items: [Session]) {
      store.accept(Feed(sessions: items, claude: true, codex: false, issues: []))
    }
    feed(store, rows)
    store.selected = approval.id
    do {
      try await store.reveal(approval) { _ in throw TestFailure.navigation }
      preconditionFailure("失败的跳转应向上传播")
    } catch TestFailure.navigation {}
    try await store.reveal(question) { _ in }
    precondition(store.waiting == 3 && !store.hasViewedRequests)
    try await store.reveal(approval) { _ in }
    precondition(store.waiting == 2 && store.selected != approval.id && store.hasViewedRequests)
    precondition(!store.sessions.contains(approval) && !store.menuBarSessions.contains(approval))
    feed(store, [])
    feed(store, rows)
    precondition(store.waiting == 2)
    store.restoreViewedRequests()
    precondition(store.waiting == 3 && !store.hasViewedRequests)
    store.markAttentionViewed([approval, question, done, running])
    store.markAttentionViewed([approval, question])
    precondition(store.waiting == 1 && store.sessions.contains(hiddenByFilter))
    precondition(store.isCompletionUnread(done) && store.runningCount == 1 && store.activeCount == 2)

    let restored = Store(defaults: defaults, now: 10)
    feed(restored, [])
    feed(restored, rows)
    precondition(restored.waiting == 1 && restored.hasViewedRequests)
    var refreshed = session(approval.id, .approval, 10, kind: "cmux")
    refreshed.since = approval.since
    feed(restored, [refreshed, question])
    precondition(restored.waiting == 0, "普通活动刷新不能重置已查看提醒")
    let input = session(approval.id, .input, approval.since)
    feed(restored, [input])
    precondition(restored.waiting == 1, "同一时间的其他提醒类型仍需显示")
    restored.markViewed(input)
    let next = session(approval.id, .approval, 11, kind: "cmux")
    feed(restored, [next])
    precondition(restored.waiting == 1)
    let later = session(approval.id, .approval, 12, kind: "cmux")
    try await restored.reveal(next) { _ in feed(restored, [later]) }
    precondition(restored.waiting == 1 && restored.sessions.contains(later) && !restored.hasViewedRequests)
    let finished = session(approval.id, .done, 13)
    try await restored.reveal(later) { _ in feed(restored, [finished]) }
    precondition(restored.isCompletionUnread(finished) && restored.waiting == 0)

    var parallel = session("parallel", .approval, 14)
    parallel.pendingRequests = [
      WaitingRequest(state: .approval, detail: "", since: 14, requestID: "a"),
      WaitingRequest(state: .input, detail: "Choose", since: 15, requestID: "b")
    ]
    feed(restored, [parallel])
    restored.markViewed(parallel)
    precondition(restored.waiting == 1 && restored.menuBarSessions.first?.detail == "Choose")
    restored.markViewed(restored.menuBarSessions[0])
    precondition(restored.waiting == 0)
    restored.restoreViewedRequests()
    restored.markAttentionViewed([parallel])
    precondition(restored.waiting == 0)
    parallel.pendingRequests?.append(WaitingRequest(state: .approval, detail: "New", since: 14, requestID: "c"))
    feed(restored, [parallel])
    precondition(restored.waiting == 1 && restored.menuBarSessions.first?.detail == "New")
    print("待处理提醒逐条和批量已读、跳转、筛选、恢复、并发与重启回归通过")
  }

  @MainActor private static func testHistoryRetention() throws {
    let domain = "focalwisp-retention-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(domain)
    let url = folder.appendingPathComponent("history.sqlite3")
    defer {
      defaults.removePersistentDomain(forName: domain)
      try? FileManager.default.removeItem(at: folder)
    }
    let start = 1_000_000.0
    var store: Store? = Store(defaults: defaults, now: start, archiveURL: url)
    let wasReleased = { [weak store] in store == nil }
    let stamp = start + 5
    let read = session("read", .done, stamp)
    let disconnected = session("disconnected", .unknown, stamp)
    var live = session("live", .unknown, stamp)
    live.hasLiveProcess = true
    let waiting = session("waiting", .approval, stamp)
    let running = session("running", .running, stamp)
    let active = [running, waiting, live]
    func feed(_ s: Store, _ rows: [Session], _ now: Double) {
      s.accept(Feed(sessions: rows, claude: false, codex: false, issues: []), at: now)
    }
    let total = 1200
    var unread = (0..<total).map { session("cold-\($0)", .done, stamp) }
    feed(store!, unread + [read, disconnected] + active, stamp)
    store!.markViewed(read)
    store!.advanceRetention(to: stamp + Store.recentLifetime - 1)
    precondition(store!.sessions.contains(read) && store!.sessions.contains(disconnected))
    store!.advanceRetention(to: stamp + Store.recentLifetime)
    precondition(!store!.sessions.contains(read) && !store!.sessions.contains(disconnected))
    precondition(active.allSatisfy(store!.sessions.contains))
    precondition(store!.unreadCompletions == total && store!.archivedUnreadCount == 0)
    let week = stamp + Store.unreadLifetime
    store!.advanceRetention(to: week - 1)
    precondition(store!.archivedUnreadCount == 0)
    store!.advanceRetention(to: week)
    unread.removeAll()
    precondition(store!.archivedUnreadCount == total && store!.unreadCompletions == total)
    precondition(Set(store!.sessions.map(\.id)) == Set(active.map(\.id)))
    let saved = try JSONDecoder().decode(CompletionTracker.self, from: defaults.data(forKey: "completionTracking")!)
    precondition(saved.pending.isEmpty)
    precondition(Set(defaults.stringArray(forKey: "sessionDisplayOrder")!) == Set(active.map(\.id)))
    let first = store!.archivedPage(0, scope: .init())
    let second = store!.archivedPage(UnreadArchive.pageSize, scope: .init())
    precondition(first.count == UnreadArchive.pageSize && Set(first.map(\.id)).isDisjoint(with: second.map(\.id)))
    store = nil
    precondition(wasReleased())
    let restored = Store(defaults: defaults, now: week, archiveURL: url)
    precondition(restored.sessions.isEmpty && restored.archivedUnreadCount == total)
    feed(restored, [read, disconnected, first[0]], week)
    precondition(restored.sessions.isEmpty && restored.unreadCompletions == total)
    let resumed = session(first[0].id, .running, week + 1)
    feed(restored, [resumed], week + 1)
    precondition(restored.sessions == [resumed] && restored.archivedUnreadCount == total - 1)
    feed(restored, [first[0]], week + 1)
    precondition(restored.archivedUnreadCount == total - 1 && restored.sessions.isEmpty)
    let next = session(resumed.id, .done, week + 2)
    feed(restored, [next], week + 2)
    restored.markViewed(first[0])
    precondition(restored.isCompletionUnread(next))
    let scope = UnreadArchive.Scope(agent: "Test", search: "cold-11")
    let matches = restored.archivedCount(scope)
    precondition(matches > 0 && matches < total - 1)
    restored.markArchivedViewed(scope)
    precondition(restored.archivedCount(scope) == 0 && restored.isCompletionUnread(next))
    restored.markAllCompletedViewed()
    precondition(restored.archivedUnreadCount == 0 && restored.unreadCompletions == 0)
    feed(restored, first + second + [next], week + 3)
    precondition(restored.unreadCompletions == 0)
    let later = session("read", .done, week + 4)
    feed(restored, [later], week + 4)
    precondition(restored.isCompletionUnread(later))
    print("72 小时回收、7 天磁盘归档、分页、单独及批量确认、重启与旧轮次重放回归通过")
  }

  @MainActor private static func testBulkAcknowledgement() {
    let domain = "focalwisp-bulk-viewed-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let store = Store(defaults: defaults, now: 0)
    store.markAllCompletedViewed()
    precondition(store.unreadCompletions == 0)
    let completed = (0..<32).map {
      session("completed-" + String($0), .done, Double($0 + 1),
        kind: $0.isMultiple(of: 2) ? "codex" : "antigravity")
    }
    let active = [session("running", .running, 100), session("approval", .approval, 101),
                  session("input", .input, 102), session("unknown", .unknown, 103)]
    func feed(_ target: Store, _ records: [Session]) {
      target.accept(Feed(sessions: records, claude: false, codex: false, issues: []))
    }
    feed(store, completed + active)
    precondition(store.unreadCompletions == completed.count)
    let visibleCompleted = Array(completed.dropFirst(4))
    feed(store, visibleCompleted + active)
    precondition(store.unreadCompletions == completed.count, "采集缺失的完成提醒仍计入批量确认")
    store.markAllCompletedViewed()
    precondition(store.unreadCompletions == 0 && !store.sessions.contains(where: store.isCompletionUnread))
    precondition(visibleCompleted.allSatisfy { store.bucket(for: $0) == .viewed })
    precondition(store.sessions.count == visibleCompleted.count + active.count,
                 "缺失的完成提醒确认后应从缓存列表移除")
    precondition(active.allSatisfy { expected in store.sessions.contains(expected) })
    precondition(store.runningCount == 1 && store.waiting == 2)
    precondition(store.menuBarSessions.allSatisfy { $0.state != .done })
    let afterRead = store.sessions
    store.markAllCompletedViewed()
    precondition(store.unreadCompletions == 0 && store.sessions == afterRead, "重复一键已读应保持幂等")
    let restored = Store(defaults: defaults, now: 200)
    precondition(restored.unreadCompletions == 0)
    feed(restored, completed + active)
    precondition(restored.unreadCompletions == 0 && completed.allSatisfy { restored.bucket(for: $0) == .viewed },
                 "刷新、重启和缺失会话恢复不能重新产生已确认的提醒")
    let nextRound = session(completed[0].id, .done, 201)
    let newlyFinished = session("running", .done, 202)
    feed(restored, Array(completed.dropFirst()) + [nextRound, newlyFinished] + Array(active.dropFirst()))
    precondition(restored.unreadCompletions == 2 && restored.isCompletionUnread(nextRound)
      && restored.isCompletionUnread(newlyFinished), "一键已读之后新完成的任务仍需正常提醒")
    print("一键已读、缓存完成、活动状态保留、幂等、重启和新一轮提醒回归通过")
  }

  @MainActor private static func testAntigravityAcknowledgement() async throws {
    let domain = "focalwisp-antigravity-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let store = Store(defaults: defaults, now: 0)
    let first = session("antigravity-a", .done, 1, kind: "antigravity")
    let second = session("antigravity-b", .done, 2, kind: "antigravity")
    func feed(_ records: [Session]) {
      store.accept(Feed(sessions: records, claude: false, codex: false, issues: []))
    }
    let cli = session("antigravity-cli", .done, 2, kind: "iterm")
    feed([first, second, cli])
    precondition(store.isCompletionUnread(cli))
    try await store.reveal(cli) { target in precondition(target.kind == "iterm") }
    precondition(!store.isCompletionUnread(cli))
    do {
      try await store.reveal(first) { _ in throw TestFailure.navigation }
      preconditionFailure("打开 Antigravity 失败时应保留提醒")
    } catch TestFailure.navigation {}
    precondition(store.unreadCompletions == 2)
    try await store.reveal(first) { target in
      precondition(target.kind == "antigravity" && target.value == first.id)
    }
    precondition(store.isCompletionUnread(first) && store.isCompletionUnread(second),
                 "打开 Antigravity 应用应保留两条会话的未读提醒")
    store.markViewed(first)
    precondition(store.bucket(for: first) == .viewed && store.isCompletionUnread(second))
    feed([first, second])
    try await store.reveal(first) { _ in }
    precondition(store.unreadCompletions == 1, "重复采集和点击不能恢复或多减提醒")

    let next = session(first.id, .done, 3, kind: "antigravity")
    try await store.reveal(first) { _ in feed([next, second]) }
    precondition(store.isCompletionUnread(next), "旧一轮的点击不能确认新一轮完成")
    store.markViewed(second)
    let restored = Store(defaults: defaults, now: 300)
    restored.accept(Feed(sessions: [next, second], claude: false, codex: false, issues: []))
    precondition(restored.isCompletionUnread(next) && restored.bucket(for: second) == .viewed)
    restored.accept(Feed(sessions: [], claude: false, codex: false, issues: []))
    try await restored.reveal(next) { _ in }
    precondition(restored.isCompletionUnread(next))
    restored.markViewed(next)
    precondition(restored.unreadCompletions == 0 && restored.sessions.isEmpty,
                 "采集已缺失的提醒确认后应立即移出列表")
    print("Antigravity 打开应用保留未读、精确跳转、手动已读和重启回归通过")
  }

  @MainActor private static func testColdStart() async throws {
    let domain = "focalwisp-cold-start-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let store = Store(defaults: defaults, now: 100)
    let historical = [
      session("old-antigravity", .done, 50, kind: "antigravity"),
      session("old-codex", .done, 60), session("old-unknown", .unknown, 70),
      session("old-approval", .approval, 80), session("old-input", .input, 90),
    ]
    let running = session("active-antigravity", .running, 40, kind: "antigravity")
    func feed(_ target: Store, _ records: [Session]) {
      target.accept(Feed(sessions: records, claude: false, codex: false, issues: []))
    }
    feed(store, historical + [running])
    precondition(store.sessions.map(\.id) == [running.id] && store.unreadCompletions == 0,
                 "首次使用只显示运行中会话，不导入历史完成、待处理和未知状态")
    feed(store, historical + [running])
    precondition(store.sessions.map(\.id) == [running.id], "下一轮采集不能灌入历史会话")

    let completed = session(running.id, .done, 101, kind: "antigravity")
    feed(store, historical + [completed])
    precondition(store.unreadCompletions == 1 && store.isCompletionUnread(completed))
    store.markViewed(completed)
    let resumed = session(historical[0].id, .running, 102, kind: "antigravity")
    feed(store, Array(historical.dropFirst()) + [completed, resumed])
    precondition(store.runningCount == 1, "历史会话开始新一轮后应纳入跟踪")
    let resumedDone = session(resumed.id, .done, 103, kind: "antigravity")
    feed(store, Array(historical.dropFirst()) + [completed, resumedDone])
    precondition(store.unreadCompletions == 1)

    let restored = Store(defaults: defaults, now: 200)
    precondition(restored.isCompletionUnread(resumedDone), "后续启动保留已经产生的未读提醒")
    let delayedOld = session("delayed-history", .done, 95, kind: "antigravity")
    let completedWhileAway = session("new-completion", .done, 150, kind: "antigravity")
    feed(restored, Array(historical.dropFirst()) + [completed, resumedDone, delayedOld, completedWhileAway])
    precondition(restored.sessions.count == 3 && restored.unreadCompletions == 2,
                 "重启沿用首次使用时间，过滤迟到历史但保留之后的新完成")
    precondition(restored.bucket(for: completed) == .viewed)
    precondition(restored.isCompletionUnread(completedWhileAway))
    print("冷启动过滤、重复采集、新一轮接入、迟到历史和重启恢复回归通过")
  }

  enum TestFailure: Error { case navigation }

  @MainActor private static func testPreferenceMigration() {
    let domain = "focalwisp-migration-\(UUID().uuidString)"
    let legacyDomain = domain + "-legacy"
    let defaults = UserDefaults(suiteName: domain)!
    let legacy = UserDefaults(suiteName: legacyDomain)!
    defer {
      defaults.removePersistentDomain(forName: domain)
      defaults.removePersistentDomain(forName: legacyDomain)
    }
    let pending = session("migrated", .done, 1)
    let previous = Store(defaults: legacy, now: 0)
    previous.accept(Feed(sessions: [pending], claude: false, codex: false, issues: []))
    legacy.set("dark", forKey: "theme")
    legacy.set("en", forKey: "language")
    legacy.set("100 200 990 640", forKey: "NSWindow Frame FocalWispMain")
    defaults.set("light", forKey: "theme")
    AppMigration.migratePreferences(defaults, from: legacyDomain)
    let migrated = Store(defaults: defaults, now: 100)
    precondition(migrated.isCompletionUnread(pending), "迁移必须保留未读完成提醒")
    precondition(defaults.double(forKey: "sessionTrackingStartedAt") == 0)
    precondition(defaults.string(forKey: "theme") == "light", "不能覆盖已经存在的新应用设置")
    precondition(defaults.string(forKey: "language") == "en")
    precondition(defaults.string(forKey: "NSWindow Frame FocalWispMain") == "100 200 990 640")
    defaults.removeObject(forKey: "language")
    AppMigration.migratePreferences(defaults, from: legacyDomain)
    precondition(defaults.object(forKey: "language") == nil, "迁移只执行一次，不恢复已重置的偏好")
    precondition(legacy.string(forKey: "theme") == "dark", "旧偏好保留用于兼容和回退")
    print("偏好迁移、未读保留、现有设置保护和幂等回归通过")
  }

  static func session(_ id: String, _ state: Phase, _ stamp: Double, kind: String = "codex")
    -> Session
  {
    Session(
      id: id, agent: "Test", project: "", title: id, state: state, detail: "",
      target: Target(kind: kind, value: id, workspace: ""),
      updated: stamp, since: stamp, history: [])
  }
}
