import AppKit
import Foundation
import SwiftUI

enum AppMigration {
  static func migratePreferences(
    _ defaults: UserDefaults = .standard,
    from legacyDomain: String = "local.focalwisp.app"
  ) {
    guard !defaults.bool(forKey: "legacyPreferencesMigrated") else { return }
    let previous = defaults.persistentDomain(forName: legacyDomain) ?? [:]
    for (key, value) in previous where key != "legacyPreferencesMigrated" {
      if defaults.object(forKey: key) == nil { defaults.set(value, forKey: key) }
    }
    defaults.set(true, forKey: "legacyPreferencesMigrated")
  }
}

enum Phase: String, Codable {
  case approval, input, running, done, unknown
  var waiting: Bool { self == .approval || self == .input }
  var label: String {
    switch self {
    case .approval: return L10n.text("待审批")
    case .input: return L10n.text("待回答")
    case .running: return L10n.text("进行中")
    case .done: return L10n.text("本轮结束")
    case .unknown: return L10n.text("状态未知")
    }
  }
  func displayLabel(unread: Bool) -> String {
    self == .done ? (unread ? L10n.text("完成 · 未查看") : L10n.text("已查看")) : label
  }
  var icon: String {
    switch self {
    case .approval: return "hand.raised.fill"
    case .input: return "text.bubble.fill"
    case .running: return "waveform.path.ecg"
    case .done: return "checkmark.circle"
    case .unknown: return "circle.dotted"
    }
  }
  var color: Color {
    switch self {
    case .approval: return Palette.amber
    case .input: return Palette.lilac
    case .running: return Palette.blue
    case .done, .unknown: return Palette.muted
    }
  }
}

struct Target: Codable, Equatable {
  let kind, value, workspace: String
  var host: String {
    switch kind {
    case "cmux", "cmuxNotice", "cmuxApp": return "cmux"
    case "iterm": return "iTerm2"
    case "terminal", "terminalApp": return "Terminal"
    case "ghostty", "ghosttyApp": return "Ghostty"
    case "wezterm", "weztermApp": return "WezTerm"
    case "kitty", "kittyApp": return "kitty"
    case "codex": return "Codex App"
    case "warp": return "Warp"
    case "antigravity": return "Antigravity"
    case "cursorApp": return "Cursor"
    case "vscodeApp": return "Visual Studio Code"
    case "t3App", "t3Thread": return "T3 Code"
    case "dshApp": return "DeepSeek Harness"
    case "openCodeApp": return "OpenCode"
    default: return L10n.text("本地")
    }
  }
  // WezTerm can select a pane without raising its containing OS window.
  var opensSession: Bool {
    ["codex", "cmux", "iterm", "cmuxNotice", "terminal", "ghostty", "kitty"].contains(kind)
  }
  var button: String {
    switch kind {
    case "warp", "antigravity", "cursorApp", "vscodeApp", "t3App", "dshApp", "openCodeApp", "cmuxApp", "terminalApp", "ghosttyApp", "weztermApp", "kittyApp":
      return L10n.text("打开应用")
    case "wezterm": return L10n.text("切换分屏")
    case "unknown": return L10n.text("尚未定位")
    default: return L10n.text("回到原会话")
    }
  }
}
struct Activity: Codable, Equatable {
  let stamp: Double
  let detail: String
  var localizedDetail: String { L10n.generated(detail) }
}
struct Session: Codable, Identifiable, Equatable {
  let id, agent, project, title: String
  let state: Phase
  let detail: String
  let target: Target
  let updated, since: Double
  let history: [Activity]
  var localizedDetail: String { L10n.generated(detail) }
  var localizedTitle: String {
    if id.hasPrefix("process/") && agent == "Antigravity" && title == "Antigravity 工作区" {
      return L10n.text("Antigravity 工作区")
    }
    if id.hasPrefix("cmux/") && title == "终端通知" { return L10n.text("终端通知") }
    return title
  }
  var agentGroup: String {
    let name = agent.lowercased()
    if name.contains("antigravity") { return "Antigravity" }
    if name.contains("codex") { return "Codex" }
    return agent
  }
  var projectName: String {
    project.isEmpty ? L10n.text("无项目") : URL(fileURLWithPath: project).lastPathComponent
  }
  func projectLabel(disambiguate: Bool) -> String {
    guard disambiguate, !project.isEmpty else { return projectName }
    let directory = URL(fileURLWithPath: project).standardizedFileURL
    let parent = directory.deletingLastPathComponent().lastPathComponent
    return parent == "/" || parent.isEmpty ? directory.path : parent + "/" + projectName
  }
  var location: String { agent == target.host ? agent : "\(agent)  /  \(target.host)" }
}
enum SessionBucket: Int, CaseIterable, Identifiable {
  case attention, unread, running, unknown, viewed
  var id: Int { rawValue }
  var title: String {
    switch self {
    case .attention: return L10n.text("需要你处理")
    case .unread: return L10n.text("已完成 · 未查看")
    case .running: return L10n.text("进行中")
    case .unknown: return L10n.text("状态未知")
    case .viewed: return L10n.text("已查看")
    }
  }
  var color: Color {
    switch self {
    case .attention: return Palette.amber
    case .unread: return Palette.green
    case .running: return Palette.blue
    case .unknown, .viewed: return Palette.muted
    }
  }
}

struct Feed: Codable {
  let sessions: [Session]
  let claude, codex, antigravity: Bool
  let connections: [String: Bool]
  let issues: [String]

  init(
    sessions: [Session], claude: Bool, codex: Bool, antigravity: Bool = false, connections: [String: Bool] = [:], issues: [String]
  ) {
    self.sessions = sessions
    self.connections = connections
    self.claude = claude
    self.codex = codex
    self.antigravity = antigravity
    self.issues = issues
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    connections = try container.decodeIfPresent([String: Bool].self, forKey: .connections) ?? [:]
    sessions = try container.decode([Session].self, forKey: .sessions)
    claude = try container.decode(Bool.self, forKey: .claude)
    codex = try container.decode(Bool.self, forKey: .codex)
    antigravity = try container.decodeIfPresent(Bool.self, forKey: .antigravity) ?? false
    issues = try container.decode([String].self, forKey: .issues)
  }
}

enum LiquidGlassSupport {
  static var available: Bool {
    #if FOCALWISP_LIQUID_GLASS
      if #available(macOS 26.0, *) { return true }
    #endif
    return false
  }
}

enum ThemePreference: String, CaseIterable, Identifiable {
  case system, light, dark
  var id: String { rawValue }
  var label: String {
    switch self {
    case .system: return L10n.text("跟随系统")
    case .light: return L10n.text("浅色")
    case .dark: return L10n.text("深色")
    }
  }
  var detail: String {
    switch self {
    case .system: return L10n.text("自动匹配 macOS 的浅色与深色外观。")
    case .light: return L10n.text("始终使用浅色外观。")
    case .dark: return L10n.text("始终使用深色外观。")
    }
  }
}

enum Palette {
  private static func adaptive(dark: NSColor, light: NSColor) -> Color {
    Color(nsColor: NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
    })
  }

  static let deep = Color(nsColor: .underPageBackgroundColor)
  static let base = Color(nsColor: .windowBackgroundColor)
  static let raised = Color(nsColor: .controlBackgroundColor)
  static let text = Color.primary
  static let muted = Color.secondary
  static let accent = Color.accentColor
  static let link = adaptive(
    dark: NSColor(red: 0.40, green: 0.76, blue: 1.0, alpha: 1),
    light: NSColor(red: 0.00, green: 0.40, blue: 0.84, alpha: 1))
  static let blue = adaptive(
    dark: NSColor(red: 0.36, green: 0.73, blue: 1.0, alpha: 1),
    light: NSColor(red: 0.00, green: 0.40, blue: 0.84, alpha: 1))
  static let blueBadge = Color(red: 0.08, green: 0.45, blue: 0.88)
  static let green = adaptive(
    dark: NSColor(red: 0.30, green: 0.85, blue: 0.50, alpha: 1),
    light: NSColor(red: 0.09, green: 0.45, blue: 0.22, alpha: 1))
  static let greenBadge = Color(red: 0.12, green: 0.48, blue: 0.25)
  static let amber = adaptive(
    dark: NSColor(red: 1.0, green: 0.72, blue: 0.30, alpha: 1),
    light: NSColor(red: 0.68, green: 0.30, blue: 0.02, alpha: 1))
  static let lilac = adaptive(
    dark: NSColor(red: 0.80, green: 0.56, blue: 1.0, alpha: 1),
    light: NSColor(red: 0.48, green: 0.18, blue: 0.74, alpha: 1))
  static let line = Color(nsColor: .separatorColor)

  static func secondary(for scheme: ColorScheme) -> Color {
    scheme == .dark ? .white.opacity(0.68) : .black.opacity(0.58)
  }

  static func divider(for scheme: ColorScheme) -> Color {
    scheme == .dark ? .white.opacity(0.11) : .black.opacity(0.09)
  }
}

enum Bridge {
  static var url: URL { Bundle.main.resourceURL!.appendingPathComponent("focalwisp") }
  static func invoke(_ args: [String]) throws -> String {
    try run("/bin/sh", [url.path] + args)
  }
  static func diagnostic(_ output: String) -> String {
    output.hasPrefix("focalwisp-python-unavailable")
      ? L10n.text("未找到可用的 Python 3.9+（需包含 sqlite3）。请运行 brew install python，安装后会自动重试。")
      : output
  }
  static func run(_ path: String, _ args: [String]) throws -> String {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = args
    process.standardError = pipe
    process.standardOutput = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    guard process.terminationStatus == 0 else {
      throw NSError(
        domain: "FocalWisp", code: Int(process.terminationStatus),
        userInfo: [NSLocalizedDescriptionKey: text.isEmpty ? L10n.text("操作没有完成，请重试。") : diagnostic(text)])
    }
    return text
  }
}

@MainActor final class Store: ObservableObject {
  @Published var sessions: [Session] = []
  @Published var connections: [String: Bool] = [:]
  @Published var claude = false
  @Published var codex = false
  @Published var antigravity = false
  @Published var loaded = false
  @Published var issue = ""
  @Published var feedback = ""
  @Published var feedbackIsError = false
  @Published var connecting = false
  @Published var selected: String?
  private var process: Process?
  private var stopping = false
  private var completions: CompletionTracker
  private var observedSessions: [Session] = []
  private var dismissedUnknownIDs: Set<String>
  private var sessionOrder: [String]
  private let trackingStartedAt: Double
  private let additionalHistoryStartedAt: Double
  private let defaults: UserDefaults
  private static let completionsKey = "completionTracking"
  private static let dismissedUnknownKey = "dismissedUnknownSessions"
  private static let sessionOrderKey = "sessionDisplayOrder"
  private static let trackingStartedAtKey = "sessionTrackingStartedAt"

  init(defaults: UserDefaults = .standard, now: Double = Date().timeIntervalSince1970) {
    self.defaults = defaults
    completions = defaults.data(forKey: Self.completionsKey).flatMap {
      try? JSONDecoder().decode(CompletionTracker.self, from: $0)
    } ?? CompletionTracker()
    dismissedUnknownIDs = Set(defaults.stringArray(forKey: Self.dismissedUnknownKey) ?? [])
    sessionOrder = defaults.stringArray(forKey: Self.sessionOrderKey) ?? []
    trackingStartedAt = defaults.object(forKey: Self.trackingStartedAtKey) as? Double ?? now
    defaults.set(trackingStartedAt, forKey: Self.trackingStartedAtKey)
    let historyKey = "additionalAgentHistoryStartedAt"
    additionalHistoryStartedAt = defaults.object(forKey: historyKey) as? Double ?? now
    defaults.set(additionalHistoryStartedAt, forKey: historyKey)
    sessions = completions.includingPending(in: [])
  }

  private func saveCompletions() {
    if let data = try? JSONEncoder().encode(completions) {
      defaults.set(data, forKey: Self.completionsKey)
    }
  }
  var waiting: Int { sessions.filter { $0.state.waiting }.count }
  var activeCount: Int { sessions.filter { $0.state == .running || $0.state.waiting }.count }
  var unreadCompletions: Int { completions.count }
  func isCompletionUnread(_ session: Session) -> Bool {
    session.state == .done && completions.pending[session.id]?.since == session.since
  }
  var runningCount: Int { sessions.filter { $0.state == .running }.count }
  var menuBarSessions: [Session] {
    Array(ordered(sessions.filter {
      $0.state.waiting || $0.state == .running || isCompletionUnread($0)
    }).prefix(3))
  }
  var dismissedUnknownCount: Int {
    observedSessions.filter { $0.state == .unknown && dismissedUnknownIDs.contains($0.id) }.count
  }
  func dismissUnknown(_ items: [Session]) {
    let ids = Set(items.map(\.id))
    dismissedUnknownIDs.formUnion(
      sessions.filter { $0.state == .unknown && ids.contains($0.id) }.map(\.id))
    defaults.set(dismissedUnknownIDs.sorted(), forKey: Self.dismissedUnknownKey)
    updateVisibleSessions()
  }
  func restoreDismissedUnknown() {
    dismissedUnknownIDs.removeAll()
    defaults.removeObject(forKey: Self.dismissedUnknownKey)
    updateVisibleSessions()
  }
  private func updateVisibleSessions() {
    sessions = completions.includingPending(in: observedSessions).filter {
      $0.state != .unknown || !dismissedUnknownIDs.contains($0.id)
    }
    if !sessions.contains(where: { $0.id == selected }) { selected = sessions.first?.id }
  }
  var orbDescription: String {
    L10n.format("等待处理 %d，完成未查看 %d，进行中 %d", waiting, unreadCompletions, runningCount)
  }
  func bucket(for session: Session) -> SessionBucket {
    if session.state.waiting { return .attention }
    if session.state == .done { return isCompletionUnread(session) ? .unread : .viewed }
    return session.state == .running ? .running : .unknown
  }
  func ordered(_ items: [Session]) -> [Session] {
    let positions = Dictionary(
      sessionOrder.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
    return items.sorted {
      let left = bucket(for: $0), right = bucket(for: $1)
      if left != right { return left.rawValue < right.rawValue }
      if left == .running {
        let first = positions[$0.id] ?? Int.max, second = positions[$1.id] ?? Int.max
        return first == second ? $0.id < $1.id : first < second
      }
      if left == .attention || left == .unread {
        if $0.since != $1.since { return $0.since < $1.since }
      } else if left == .viewed {
        if $0.since != $1.since { return $0.since > $1.since }
      } else if $0.updated != $1.updated { return $0.updated > $1.updated }
      return $0.id < $1.id
    }
  }
  func watch() {
    guard !stopping, process == nil else { return }
    let p = Process()
    let output = Pipe()
    let errors = Pipe()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = [Bridge.url.path, "watch"]
    p.standardOutput = output
    p.standardError = errors
    process = p
    do { try p.run() } catch {
      process = nil
      issue = error.localizedDescription
      Task {
        try? await Task.sleep(nanoseconds: 5_000_000_000)
        watch()
      }
      return
    }
    Task.detached { [weak self] in
      do {
        for try await line in output.fileHandleForReading.bytes.lines {
          guard !line.isEmpty else { continue }
          let frame = try JSONDecoder().decode(Feed.self, from: Data(line.utf8))
          await self?.accept(frame)
        }
      } catch { await self?.failed(error.localizedDescription) }
      if p.isRunning { p.terminate() }
      p.waitUntilExit()
      let diagnostic = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      await self?.disconnected(Bridge.diagnostic(diagnostic))
    }
  }
  func accept(_ frame: Feed) {
    let known = Set(sessionOrder).union(completions.pending.keys)
    // Keep the first-use boundary across polls and restarts, including delayed source discovery.
    let tracked = frame.sessions.filter { session in
      let baseline: Double
      switch session.agent {
      case "OpenCode", "T3 Code", "Cline", "DeepSeek Harness": baseline = additionalHistoryStartedAt
      default: baseline = trackingStartedAt
      }
      return known.contains(session.id) || session.state == .running || session.since >= baseline
    }
    let orderedIDs = Set(sessionOrder)
    let added = tracked.filter { !orderedIDs.contains($0.id) }.sorted {
      if $0.updated != $1.updated { return $0.updated > $1.updated }
      return $0.id < $1.id
    }.map(\.id)
    if !added.isEmpty {
      sessionOrder.insert(contentsOf: added, at: 0)
      defaults.set(sessionOrder, forKey: Self.sessionOrderKey)
    }
    observedSessions = tracked
    let dismissedBefore = dismissedUnknownIDs
    dismissedUnknownIDs.subtract(tracked.filter { $0.state != .unknown }.map(\.id))
    if dismissedBefore != dismissedUnknownIDs {
      defaults.set(dismissedUnknownIDs.sorted(), forKey: Self.dismissedUnknownKey)
    }
    let previous = completions
    completions.observe(tracked)
    if previous != completions { saveCompletions() }
    updateVisibleSessions()
    loaded = true
    connections = frame.connections.merging(["Claude Code": frame.claude, "Codex": frame.codex,
                                             "Antigravity": frame.antigravity]) { _, value in value }
    claude = frame.claude
    codex = frame.codex
    antigravity = frame.antigravity
    issue = frame.issues.joined(separator: " · ")
  }
  func markViewed(_ session: Session) {
    guard session.state == .done else { return }
    objectWillChange.send()
    completions.markViewed(session)
    saveCompletions()
    updateVisibleSessions()
  }
  func markAllCompletedViewed() {
    let completed = Array(completions.pending.values)
    guard !completed.isEmpty else { return }
    objectWillChange.send()
    for session in completed { completions.markViewed(session) }
    saveCompletions()
    updateVisibleSessions()
  }
  func reveal(_ session: Session, using open: (Target) async throws -> Void) async throws {
    try await open(session.target)
    guard session.target.opensSession || session.target.kind == "antigravity" else { return }
    markViewed(session)
  }
  private func failed(_ message: String) { issue = message }
  private func disconnected(_ diagnostic: String) {
    process = nil
    guard !stopping else { return }
    issue = diagnostic.isEmpty ? "会话采集暂时中断，正在重新连接…" : diagnostic
    Task {
      try? await Task.sleep(nanoseconds: 3_000_000_000)
      watch()
    }
  }
  func stop() {
    stopping = true
    if process?.isRunning == true { process?.terminate() }
  }
  func connect(_ agent: String) { changeHooks(agent, remove: false) }
  func disconnect(_ agent: String) { changeHooks(agent, remove: true) }
  private func changeHooks(_ agent: String, remove: Bool) {
    guard !connecting else { return }
    connecting = true
    feedback = ""
    feedbackIsError = false
    Task {
      do {
        _ = try await Task.detached {
          try Bridge.invoke([remove ? "disconnect" : "connect", agent])
        }.value
        connections[agent] = !remove
        if agent == "Codex" {
          codex = !remove
        } else if agent == "Antigravity" {
          antigravity = !remove
        } else if agent == "Claude Code" {
          claude = !remove
        }
        feedback = remove
          ? "FocalWisp hooks 已断开；其他配置和会话记录已保留。"
          : "已写入 \(agent) 的本地 hooks。新会话会加载配置；如客户端提示信任，请检查后确认。"
      } catch {
        feedback = error.localizedDescription
        feedbackIsError = true
      }
      connecting = false
    }
  }
}

func age(_ stamp: Double, now: Date = Date()) -> String {
  guard stamp > 0 else { return "—" }
  let seconds = max(0, Int(now.timeIntervalSince1970 - stamp))
  if seconds < 60 { return L10n.text("刚刚") }
  if seconds < 3600 { return L10n.format("%d 分钟", seconds / 60) }
  if seconds < 86400 { return L10n.format("%d 小时", seconds / 3600) }
  return L10n.format("%d 天", seconds / 86400)
}
