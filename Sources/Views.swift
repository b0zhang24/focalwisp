import SwiftUI

struct FocalWispMark: View {
  var body: some View {
    Canvas { ctx, size in
      let unit = min(size.width, size.height) / 40
      ctx.scaleBy(x: unit, y: unit)
      for (index, offset) in [0.0, 7.0, 14.0].enumerated() {
        var p = Path()
        p.move(to: CGPoint(x: 4 + offset * 0.33, y: 27 + offset * 0.32))
        p.addQuadCurve(
          to: CGPoint(x: 33 + offset * 0.15, y: 6 + offset),
          control: CGPoint(x: 21 + offset * 0.4, y: 31 + offset * 0.32))
        ctx.stroke(
          p,
          with: .color(
            [Palette.text, Palette.text.opacity(0.52), Palette.link.opacity(0.92)][index]),
          style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
      }
    }.accessibilityHidden(true)
  }
}

struct FocalWispWordmark: View {
  var body: some View {
    (Text("Focal").font(.system(size: 20, weight: .semibold, design: .serif))
      + Text("Wisp").font(.system(size: 20, weight: .medium, design: .serif).italic()))
      .kerning(-0.35)
      .foregroundStyle(Palette.text)
      .lineLimit(1)
      .fixedSize(horizontal: true, vertical: false)
      .accessibilityLabel("FocalWisp")
  }
}

struct IconButton: View {
  let icon, label: String
  let action: () -> Void
  @Environment(\.colorScheme) private var colorScheme
  @State private var hovered = false
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 13, weight: .medium)).frame(width: 32, height: 32)
        .background(
          colorScheme == .dark
            ? Color.white.opacity(hovered ? 0.16 : 0.08)
            : Color.black.opacity(hovered ? 0.09 : 0.045),
          in: shape
        )
        .overlay(
          shape.strokeBorder(
            colorScheme == .dark
              ? Color.white.opacity(hovered ? 0.22 : 0.10)
              : Color.black.opacity(hovered ? 0.14 : 0.08),
            lineWidth: 0.75)
        )
        .contentShape(shape)
    }.buttonStyle(.plain).foregroundStyle(Palette.text).onHover { hovered = $0 }.help(label)
      .accessibilityLabel(label)
      .windowDragExcluded()
  }
}

struct PhaseBadge: View {
  let phase: Phase
  var unreadCompletion = false
  @Environment(\.colorScheme) private var colorScheme
  private var highlighted: Bool {
    phase.waiting || phase == .running || (phase == .done && unreadCompletion)
  }
  private var color: Color {
    phase == .done && unreadCompletion ? Palette.green : phase.color
  }
  var body: some View {
    let foreground = highlighted ? color : Palette.secondary(for: colorScheme)
    let fill =
      highlighted
      ? color.opacity(colorScheme == .dark ? 0.18 : 0.13)
      : (colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.05))
    let stroke =
      highlighted
      ? color.opacity(colorScheme == .dark ? 0.36 : 0.28)
      : (colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.08))
    Label(phase.displayLabel(unread: unreadCompletion), systemImage: phase.icon).labelStyle(
      .titleAndIcon
    )
    .font(.system(size: 11, weight: highlighted ? .semibold : .medium))
    .foregroundStyle(foreground).fixedSize()
    .padding(.horizontal, 8).padding(.vertical, 4)
    .background(fill, in: Capsule())
    .overlay(Capsule().strokeBorder(stroke, lineWidth: 0.75))
  }
}

struct SessionProjectLabel: View {
  let name, path: String

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: "folder.fill").font(.system(size: 12, weight: .medium))
        .foregroundStyle(path.isEmpty ? Palette.muted : Palette.link)
        .accessibilityHidden(true)
      Text(name).font(.system(size: 14, weight: .semibold))
        .foregroundStyle(path.isEmpty ? Palette.muted : Palette.text)
        .lineLimit(1).truncationMode(.middle)
    }
    .help(path.isEmpty ? name : path)
    .accessibilityElement(children: .combine)
  }
}

struct SessionRow: View {
  let session: Session
  let projectName: String
  var selected = false
  var preview = false
  var unreadCompletion = false
  @Environment(\.colorScheme) private var colorScheme
  private var emphasized: Bool { unreadCompletion || session.state.waiting }
  private var statusColor: Color {
    session.state == .done && unreadCompletion ? Palette.green : session.state.color
  }
  var action: () -> Void
  @State private var hover = false
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    let secondary = Palette.secondary(for: colorScheme)
    let baseFill: Color =
      if selected {
        Palette.link.opacity(colorScheme == .dark ? 0.18 : 0.12)
      } else if colorScheme == .dark {
        Color.white.opacity(hover ? 0.11 : (emphasized ? 0.07 : 0.055))
      } else {
        Color.white.opacity(hover ? 0.96 : (emphasized ? 0.84 : 0.72))
      }
    let borderColor: Color =
      if selected {
        Palette.link.opacity(0.45)
      } else if emphasized {
        statusColor.opacity(colorScheme == .dark ? 0.32 : 0.28)
      } else if colorScheme == .dark {
        Color.white.opacity(hover ? 0.16 : 0.085)
      } else {
        Color.black.opacity(hover ? 0.12 : 0.075)
      }
    Button(action: action) {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 8) {
          SessionProjectLabel(name: projectName, path: session.project)
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
          PhaseBadge(phase: session.state, unreadCompletion: unreadCompletion)
        }
        Text(session.localizedTitle).lineLimit(2).font(.system(size: 14))
          .frame(maxWidth: .infinity, alignment: .leading)
        if preview && session.state.waiting && !session.detail.isEmpty {
          Text(session.localizedDetail).lineLimit(1).font(.system(size: 12)).foregroundStyle(secondary)
        }
        HStack(spacing: 8) {
          Text(session.location)
            .lineLimit(1).font(.system(size: 11)).foregroundStyle(secondary)
          Spacer(minLength: 0)
          TimelineView(.periodic(from: .now, by: 30)) { context in
            Text(
              age(
                session.state.waiting || session.state == .done ? session.since : session.updated,
                now: context.date)
            )
            .font(.system(size: 11).monospacedDigit()).foregroundStyle(secondary).fixedSize()
          }
        }
      }.padding(.horizontal, 12).padding(.vertical, 10).contentShape(Rectangle())
        .background(baseFill, in: shape)
        .background {
          if emphasized && !selected {
            shape.fill(statusColor.opacity(hover ? 0.09 : 0.05))
          }
        }
        .overlay(shape.strokeBorder(borderColor, lineWidth: 0.85))
        .overlay(alignment: .leading) {
          if emphasized {
            Capsule().fill(statusColor).frame(width: 3, height: 24).padding(.leading, 2)
          }
        }
    }.buttonStyle(.plain).onHover { hover = $0 }
      .help([session.project, session.localizedTitle, session.localizedDetail, session.target.button]
        .filter { !$0.isEmpty }.joined(separator: "\n"))
      .accessibilityHint(session.target.kind == "unknown" ? L10n.text("打开会话详情") : session.target.button)
  }
}

struct Empty: View {
  let symbol, title, bodyText: String
  var body: some View {
    VStack(spacing: 10) {
      Image(systemName: symbol).font(.system(size: 20, weight: .medium))
        .foregroundStyle(Palette.accent).frame(width: 46, height: 46)
        .background(Palette.accent.opacity(0.10), in: Circle())
      Text(title).font(.headline)
      Text(bodyText).font(.callout).foregroundStyle(Palette.muted)
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }.frame(maxWidth: 300).padding(20).frame(maxWidth: .infinity)
  }
}

struct QuickPanelBackdrop: View {
  var cornerRadius: CGFloat = 20
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: cornerRadius, style: .continuous) }

  var body: some View {
    ZStack {
      if reduceTransparency {
        shape.fill(
          colorScheme == .dark
            ? Color(red: 0.12, green: 0.13, blue: 0.15)
            : Color(red: 0.95, green: 0.96, blue: 0.98))
      } else {
        shape.fill(.ultraThickMaterial)
        shape.fill(
          colorScheme == .dark
            ? Color(red: 0.08, green: 0.09, blue: 0.11).opacity(0.76)
            : Color(red: 0.96, green: 0.965, blue: 0.98).opacity(0.84))
        shape.fill(
          LinearGradient(
            stops: [
              .init(
                color: .white.opacity(colorScheme == .dark ? 0.06 : 0.48), location: 0),
              .init(color: .clear, location: 0.36),
            ],
            startPoint: .top, endPoint: .bottom))
      }
    }
  }
}

struct QuickPanelBorder: View {
  var cornerRadius: CGFloat = 20
  @Environment(\.colorScheme) private var colorScheme
  private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: cornerRadius, style: .continuous) }

  var body: some View {
    ZStack {
      if colorScheme == .dark {
        shape.strokeBorder(
          LinearGradient(
            colors: [.white.opacity(0.22), .white.opacity(0.09)],
            startPoint: .top, endPoint: .bottom),
          lineWidth: 1)
      } else {
        shape.strokeBorder(Color.black.opacity(0.14), lineWidth: 1)
        shape.inset(by: 1).strokeBorder(Color.white.opacity(0.72), lineWidth: 0.75)
      }
    }.allowsHitTesting(false)
  }
}

struct QuickPanel: View {
  @ObservedObject var store: Store
  @ObservedObject var windowState: WindowState
  let version: String
  let close, expand, connect, settings: () -> Void
  let jump: (Session) -> Void
  var moved: (CGRect) -> Void = { _ in }
  @Environment(\.colorScheme) private var colorScheme
  @State private var selectedAgent: String?
  private var agents: [String] { store.agentGroups }
  private var visibleSessions: [Session] {
    store.sessions.filter { selectedAgent == nil || $0.agentGroup == selectedAgent }
  }
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
    let secondary = Palette.secondary(for: colorScheme)
    let dividerColor = Palette.divider(for: colorScheme)
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 7) {
        HStack(spacing: 8) {
          FocalWispMark().frame(width: 25, height: 25)
          FocalWispWordmark()
          if !version.isEmpty {
            Text("v\(version)")
              .font(.system(size: 12, weight: .medium, design: .rounded)).monospacedDigit()
              .foregroundStyle(secondary).lineLimit(1).minimumScaleFactor(0.8)
              .accessibilityLabel(L10n.format("当前版本 %@", version))
          }
          Spacer(minLength: 0)
        }.frame(height: 28)
        IconButton(icon: "gearshape", label: L10n.text("设置"), action: settings)
        IconButton(icon: "arrow.up.left.and.arrow.down.right", label: L10n.text("放大面板"), action: expand)
        IconButton(icon: "chevron.down", label: L10n.text("收起"), action: close)
      }
      HStack {
        SessionSummary(store: store)
        Spacer(minLength: 0)
        if agents.count > 1 {
          Menu {
            Button(L10n.text("全部来源")) { selectedAgent = nil }
            ForEach(agents, id: \.self) { agent in
              Button(agent) { selectedAgent = agent }
            }
          } label: {
            Image(
              systemName: selectedAgent == nil
                ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill"
            )
            .foregroundStyle(selectedAgent == nil ? secondary : Palette.link)
          }.menuStyle(.borderlessButton).fixedSize().help(L10n.text("筛选来源"))
            .accessibilityLabel(L10n.text("筛选来源，当前") + (selectedAgent ?? L10n.text("全部")))
            .windowDragExcluded()
        }
      }
      if let agent = selectedAgent {
        HStack {
          Text(agent).font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.link)
          Spacer()
          Button(L10n.text("显示全部")) { selectedAgent = nil }.buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium)).foregroundStyle(secondary)
            .windowDragExcluded()
        }
      }
      Rectangle().fill(dividerColor).frame(height: 1)
      VStack(spacing: 10) {
        if store.sessions.isEmpty && store.hasViewedRequests && store.archivedUnreadCount == 0 {
          Spacer(minLength: 0)
          Empty(symbol: "checkmark.circle", title: L10n.text("暂时没有待关注的会话"),
                bodyText: L10n.text("有新的审批或提问时，会再次提醒你。"))
          Spacer(minLength: 0)
        } else if store.sessions.isEmpty && store.archivedCount(.init(agent: selectedAgent)) == 0 {
          Spacer(minLength: 0)
          Empty(
            symbol: "dot.radiowaves.left.and.right",
            title: store.dismissedUnknownCount > 0
              ? L10n.text("已移除状态未知的会话")
              : (store.loaded ? L10n.text("等待会话接入") : L10n.text("正在连接本机")),
            bodyText: store.dismissedUnknownCount > 0
              ? L10n.text("收到明确状态后，会话会自动重新显示。")
              : L10n.text("连接 CLI 后，任务进度和待办会出现在这里。"))
          Spacer(minLength: 0)
        } else {
          SessionList(store: store, sessions: visibleSessions, archiveScope: .init(agent: selectedAgent), select: { _ in }, jump: jump)
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity).windowDragExcluded()
      Rectangle().fill(dividerColor).frame(height: 1)
      if store.dismissedUnknownCount > 0 { DismissedSessionsNotice(store: store) }
      HStack(spacing: 6) {
        Image(systemName: store.issue.isEmpty ? "circle.fill" : "exclamationmark.circle")
          .font(.system(size: store.issue.isEmpty ? 5 : 12))
          .foregroundStyle(store.issue.isEmpty ? Palette.link : Palette.amber)
        if store.issue.isEmpty {
          Text(L10n.format("%d 个本机会话", store.sessions.count)).font(.system(size: 11))
            .foregroundStyle(secondary)
        } else {
          Button(L10n.text("连接提示"), action: connect).buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Palette.amber).help(L10n.generated(store.issue))
            .windowDragExcluded()
        }
        Spacer()
        if store.hasViewedRequests {
          Button(L10n.text("恢复待处理提醒")) { store.restoreViewedRequests() }
            .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.link)
            .windowDragExcluded()
        }
        Button(L10n.text("管理连接"), action: connect).buttonStyle(.plain)
          .font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.link)
          .windowDragExcluded()
      }
    }.padding(14).foregroundStyle(Palette.text)
      .frame(minWidth: 340, maxWidth: .infinity, minHeight: 320, maxHeight: .infinity)
      .background(PanelSurface(liquidGlass: windowState.usesLiquidGlass))
      .clipShape(shape)
      .overlay(WindowResizeHandles())
      .windowDraggable(onDrop: moved)
      .onChange(of: agents) {
        if let selectedAgent, !agents.contains(selectedAgent) { self.selectedAgent = nil }
      }
  }
}

struct ConnectionView: View {
  @ObservedObject var store: Store
  let close: () -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text(L10n.text("本机连接")).font(.title2.bold())
        Spacer()
        IconButton(icon: "xmark", label: L10n.text("关闭"), action: close)
      }
      Text(L10n.text("连接后，新启动的 CLI 会向 FocalWisp 报告进度和待办。已有 hooks 会保留。"))
        .font(.callout).foregroundStyle(Palette.muted)
      ScrollView {
        VStack(spacing: 8) {
          ForEach(["Claude Code", "Codex", "Antigravity", "Pi", "OpenCode", "GitHub Copilot CLI",
                   "Cursor", "Gemini CLI"], id: \.self) { agent in
            HStack(spacing: 11) {
              Image(systemName: "terminal").font(.system(size: 14, weight: .medium))
                .foregroundStyle(Palette.accent).frame(width: 34, height: 34)
                .background(Palette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
              Text(agent).font(.callout.weight(.medium))
              Spacer()
              let on = store.connections[agent] == true
              Button(on ? L10n.text("重新连接") : L10n.text("连接")) { store.connect(agent) }
                .buttonStyle(.bordered).controlSize(.small).disabled(store.connecting)
              Button(L10n.text("移除 hooks")) { store.disconnect(agent) }
                .buttonStyle(.bordered).controlSize(.small).disabled(store.connecting)
            }.padding(11).background(
              Palette.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            ).overlay(
              RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Palette.line.opacity(0.65), lineWidth: 1)
            )
          }
        }
      }.frame(maxHeight: 305).windowDragExcluded()
      Text(L10n.text("移除 hooks 不会关闭客户端或删除会话记录；桌面对话的自动发现仍会继续。"))
        .font(.caption).foregroundStyle(Palette.muted)
      if store.connecting {
        HStack(spacing: 8) {
          ProgressView().controlSize(.small)
          Text(L10n.text("正在写入本机配置…")).font(.caption).foregroundStyle(Palette.muted)
        }
      }
      if !store.issue.isEmpty {
        Label(L10n.generated(store.issue), systemImage: "exclamationmark.circle")
          .font(.callout).foregroundStyle(Palette.amber).textSelection(.enabled)
      }
      Divider().overlay(Palette.line)
      Text(L10n.text("Codex App、Antigravity、OpenCode、T3 Code、Cline 和 DeepSeek Harness 支持本地会话发现。Aider 可通过 focalwisp run 启动。"))
        .font(.callout).foregroundStyle(Palette.muted)
      if !store.feedback.isEmpty {
        Text(L10n.generated(store.feedback)).font(.callout)
          .foregroundStyle(store.feedbackIsError ? Palette.amber : Palette.accent)
          .textSelection(.enabled)
      }
    }.padding(24).frame(width: 450).foregroundStyle(Palette.text).background(Palette.base)
  }
}

struct SettingsView: View {
  static var height: CGFloat { LiquidGlassSupport.available ? 650 : 580 }
  @ObservedObject var state: WindowState
  @ObservedObject var updates: UpdateChecker
  let install: (ReleaseDownload) -> Void
  let cancel: () -> Void
  let apply: () -> Void

  var body: some View {
    Form {
      Section {
        Picker(L10n.text("语言"), selection: $state.language) {
          ForEach(AppLanguage.allCases) { language in
            Text(language.name).tag(language)
          }
        }.pickerStyle(.segmented).labelsHidden()
        Text(L10n.text("切换后立即生效。")).font(.callout).foregroundStyle(Palette.muted)
      } header: {
        Text(L10n.text("语言"))
      }

      Section {
        Toggle(L10n.text("显示桌面悬浮球"), isOn: $state.showOrb)
          .toggleStyle(.switch)
          .disabled(state.showOrb && !state.showMenuBar)
        Toggle(L10n.text("显示菜单栏图标"), isOn: $state.showMenuBar)
          .toggleStyle(.switch)
          .disabled(state.showMenuBar && !state.showOrb)
      } header: {
        Text(L10n.text("显示入口"))
      } footer: {
        Text(L10n.text("至少保留一个入口。菜单栏图标左键查看摘要，右键打开菜单。"))
      }

      Section {
        Picker(L10n.text("主题"), selection: $state.theme) {
          ForEach(ThemePreference.allCases) { theme in
            Text(theme.label).tag(theme)
          }
        }.pickerStyle(.segmented).labelsHidden()
        Text(state.theme.detail).font(.callout).foregroundStyle(Palette.muted)
        if LiquidGlassSupport.available {
          Toggle(L10n.text("液态玻璃"), isOn: $state.liquidGlassEnabled).toggleStyle(.switch)
          Text(L10n.text("独立于深浅色主题，应用于会话面板和菜单栏弹层。"))
            .font(.callout).foregroundStyle(Palette.muted)
        }
      } header: {
        Text(L10n.text("外观"))
      }
      Section {
        Toggle(L10n.text("自动检查更新"), isOn: $updates.automatic).toggleStyle(.switch)
        if let stage = updates.installation {
          HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            switch stage {
            case .downloading:
              Text(L10n.text("Downloading update…"))
              Spacer()
              Button(L10n.text("Cancel"), action: cancel)
            case .verifying: Text(L10n.text("Verifying update…"))
            case .restarting: Text(L10n.text("Restarting FocalWisp…"))
            }
          }
        } else {
          HStack {
            switch updates.status {
            case .idle, .available: Text(L10n.format("当前版本 %@", updates.installed))
            case .checking: Text(L10n.text("正在检查更新…"))
            case .current: Text(L10n.format("Version %@ is up to date.", updates.installed))
            case .noRelease: Text(L10n.text("暂未找到可下载的公开正式版。"))
            case .failed: Text(L10n.text("更新检查失败，请稍后重试。"))
            }
            Spacer()
            if case .available(let update) = updates.status {
              Button(L10n.format("Update to %@ and Restart", update.version)) { install(update) }
                .buttonStyle(.borderedProminent)
              Button { updates.check(manual: true) } label: {
                Image(systemName: "arrow.clockwise")
              }.help(L10n.text("检查更新")).accessibilityLabel(L10n.text("检查更新"))
            } else {
              Button(L10n.text("检查更新")) { updates.check(manual: true) }
                .disabled(updates.status == .checking)
            }
          }
        }
      } header: {
        Text(L10n.text("软件更新"))
      }
    }.formStyle(.grouped).frame(width: 480, height: Self.height)
      .onChange(of: state.showOrb) { apply() }
      .onChange(of: state.showMenuBar) { apply() }
      .onChange(of: state.theme) { apply() }
      .onChange(of: state.liquidGlassEnabled) { apply() }
  }
}

struct Dashboard: View {
  @ObservedObject var store: Store
  var liquidGlass = false
  let collapse: () -> Void
  let jump: (Session) -> Void
  let settings: () -> Void
  @Binding var showConnections: Bool
  @State private var search = ""
  @State private var filter: SessionBucket?
  @State private var agent: String?
  @State private var showsDetails = false

  private var agents: [String] { store.agentGroups }
  private var scoped: [Session] {
    store.sessions.filter { session in
      (agent == nil || agent == session.agentGroup)
        && (search.isEmpty
          || [session.localizedTitle, session.agent, session.target.host, session.project, session.localizedDetail]
            .contains { $0.localizedCaseInsensitiveContains(search) })
    }
  }
  private var filtered: [Session] {
    scoped.filter { filter == nil || store.bucket(for: $0) == filter }
  }
  private var archiveScope: UnreadArchive.Scope { .init(agent: agent, search: search) }
  private var current: Session? { store.selectedSession }

  var body: some View {
    GeometryReader { geometry in
      VStack(spacing: 0) {
        HStack(spacing: 12) {
          HStack(spacing: 12) {
            FocalWispMark().frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 5) {
              Text(L10n.text("会话中心")).font(.system(size: 21, weight: .semibold))
              SessionSummary(store: store)
            }
            Spacer(minLength: 8)
          }
          IconButton(icon: "cable.connector", label: L10n.text("管理连接")) {
            showsDetails = false
            showConnections = true
          }
          IconButton(icon: "gearshape", label: L10n.text("设置"), action: settings)
          IconButton(icon: "arrow.down.right.and.arrow.up.left", label: L10n.text("缩小面板"), action: collapse)
        }.padding(.horizontal, 24).padding(.vertical, 18)
        HStack(spacing: 12) {
          HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted)
            TextField(L10n.text("搜索任务或项目"), text: $search).textFieldStyle(.plain)
            if !search.isEmpty {
              Button {
                search = ""
              } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.muted)
              }
              .buttonStyle(.plain).accessibilityLabel(L10n.text("清除搜索"))
            }
          }.padding(9).background(Palette.text.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
            .frame(maxWidth: .infinity)
            .windowDragExcluded()
          if store.hasViewedRequests {
            Button(L10n.text("恢复待处理提醒")) { store.restoreViewedRequests() }
              .buttonStyle(.plain).foregroundStyle(Palette.link)
              .windowDragExcluded()
          }
          Menu {
            Button(L10n.text("全部来源")) { agent = nil }
            ForEach(agents, id: \.self) { name in Button(name) { agent = name } }
          } label: {
            Label(agent ?? L10n.text("全部来源"), systemImage: "line.3.horizontal.decrease")
          }
          .menuStyle(.borderlessButton).fixedSize()
          .windowDragExcluded()
        }.font(.system(size: 13)).padding(.horizontal, 24).padding(.bottom, 12)
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 7) {
            filterButton(nil, title: L10n.text("全部"), count: scoped.count + store.archivedCount(archiveScope))
            ForEach(SessionBucket.allCases) { bucket in
              filterButton(
                bucket, title: bucket == .unread ? L10n.text("未查看") : bucket.title,
                count: scoped.filter { store.bucket(for: $0) == bucket }.count + (bucket == .unread ? store.archivedCount(archiveScope) : 0))
            }
          }.padding(.horizontal, 24).padding(.bottom, 13)
        }
        Divider()
        HStack(spacing: 0) {
          GeometryReader { listGeometry in
            VStack(spacing: 0) {
              if !filtered.isEmpty || ((filter == nil || filter == .unread) && store.archivedCount(archiveScope) > 0) {
                SessionList(
                  store: store, sessions: filtered,
                  selected: showsDetails ? store.selected : nil, table: true,
                  wide: listGeometry.size.width >= 850,
                  searching: !search.isEmpty || filter == .viewed,
                  archiveScope: filter == nil || filter == .unread ? archiveScope : nil,
                  select: { session in
                    store.selected = session.id
                    showsDetails = true
                  }, jump: jump)
              } else if store.sessions.isEmpty && store.hasViewedRequests && store.archivedUnreadCount == 0 {
                Spacer()
                Empty(symbol: "checkmark.circle", title: L10n.text("暂时没有待关注的会话"),
                      bodyText: L10n.text("有新的审批或提问时，会再次提醒你。"))
                Spacer()
              } else {
                Spacer()
                Empty(
                  symbol: "tray", title: store.sessions.isEmpty
                    ? (store.dismissedUnknownCount > 0 ? L10n.text("已移除状态未知的会话") : L10n.text("等待会话接入"))
                    : L10n.text("没有匹配的会话"),
                  bodyText: store.sessions.isEmpty
                    ? (store.dismissedUnknownCount > 0 ? L10n.text("收到明确状态后，会话会自动重新显示。") : L10n.text("连接本机 CLI，或打开一条 Codex 对话。"))
                    : L10n.text("试试其他来源或状态，也可以修改搜索词。"))
                Button(store.sessions.isEmpty ? L10n.text("管理连接") : L10n.text("清除筛选")) {
                  if store.sessions.isEmpty {
                    showConnections = true
                  } else {
                    search = ""
                    filter = nil
                    agent = nil
                  }
                }.buttonStyle(.bordered).padding(.bottom, 20)
                Spacer()
              }
            }
          }
          if showsDetails && geometry.size.width >= 1000, let session = current {
            Divider()
            SessionInspector(
              store: store, session: session, close: { showsDetails = false },
              jump: { jump(session) }
            )
            .frame(width: min(420, geometry.size.width * 0.37)).background(Palette.raised)
          }
        }.windowDragExcluded()
        if store.dismissedUnknownCount > 0 {
          DismissedSessionsNotice(store: store).padding(.horizontal, 24).padding(.vertical, 10)
        }
        if !store.issue.isEmpty {
          HStack(spacing: 7) {
            Image(systemName: "exclamationmark.circle").foregroundStyle(Palette.amber)
            Text(L10n.generated(store.issue)).lineLimit(1).foregroundStyle(Palette.muted)
            Spacer()
            Button(L10n.text("查看连接")) {
              showsDetails = false
              showConnections = true
            }.buttonStyle(.plain)
              .windowDragExcluded()
          }.font(.system(size: 12)).padding(.horizontal, 24).padding(.vertical, 10)
        }
      }
      .sheet(
        isPresented: Binding(
          get: { showsDetails && geometry.size.width < 1000 },
          set: { if !$0 { showsDetails = false } })
      ) {
        if let session = current {
          SessionInspector(
            store: store, session: session, close: { showsDetails = false }, jump: { jump(session) }
          )
          .frame(width: 480, height: 560)
        }
      }
    }
    .foregroundStyle(Palette.text)
    .background {
      if liquidGlass {
        PanelSurface(liquidGlass: true, cornerRadius: 12)
      } else {
        Palette.base
      }
    }
    .windowDraggable()
    .sheet(isPresented: $showConnections) {
      ConnectionView(store: store, close: { showConnections = false })
    }
    .onChange(of: agents) {
      if let agent, !agents.contains(agent) { self.agent = nil }
    }
    .onChange(of: store.selected) {
      if current == nil { showsDetails = false }
    }
  }

  private func filterButton(_ bucket: SessionBucket?, title: String, count: Int) -> some View {
    Button {
      filter = bucket
    } label: {
      HStack(spacing: 6) {
        Text(title)
        Text("\(count)").monospacedDigit().foregroundStyle(
          filter == bucket ? Palette.text : Palette.muted)
      }.font(.system(size: 12, weight: .medium))
        .foregroundStyle(filter == bucket ? Palette.text : Palette.muted)
        .padding(.horizontal, 11).padding(.vertical, 7)
        .background(filter == bucket ? Palette.text.opacity(0.08) : .clear, in: Capsule())
        .overlay(Capsule().strokeBorder(filter == bucket ? Palette.line : .clear))
    }.buttonStyle(.plain)
      .accessibilityAddTraits(filter == bucket ? [.isSelected] : [])
      .windowDragExcluded()
  }
}

struct SessionInspector: View {
  @ObservedObject var store: Store
  let session: Session
  let close, jump: () -> Void
  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text(L10n.text("会话详情")).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.muted)
        Spacer()
        IconButton(icon: "xmark", label: L10n.text("关闭详情"), action: close)
      }.padding(.horizontal, 18).padding(.vertical, 10)
      Divider()
      DetailView(s: session, unreadCompletion: store.isCompletionUnread(session), jump: jump).id(
        session.id)
    }.background(Palette.base)
  }
}

struct DetailView: View {
  let s: Session
  let unreadCompletion: Bool
  let jump: () -> Void
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        HStack {
          PhaseBadge(phase: s.state, unreadCompletion: unreadCompletion)
          Spacer()
          Text(s.location).font(.callout).foregroundStyle(Palette.muted)
        }
        Text(s.localizedTitle).font(.system(size: 24, weight: .semibold)).textSelection(.enabled)
        if !s.project.isEmpty {
          Label(s.project, systemImage: "folder").font(.caption).foregroundStyle(Palette.muted)
            .textSelection(.enabled)
        }
        Text(s.localizedDetail).font(.system(size: 16)).textSelection(.enabled).frame(
          maxWidth: .infinity, alignment: .leading
        )
        .padding(16).background(
          Palette.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Palette.line.opacity(0.65), lineWidth: 1)
        )
        Button(action: jump) {
          Label(s.target.button, systemImage: "arrow.up.right")
        }.buttonStyle(.borderedProminent).controlSize(.large).tint(Palette.accent)
          .disabled(s.target.kind == "unknown").keyboardShortcut(.defaultAction)
        Divider().overlay(Palette.line)
        Text(L10n.text("最近活动")).font(.headline)
        if s.history.isEmpty { Text(L10n.text("暂无可读取的事件")).foregroundStyle(Palette.muted) }
        VStack(spacing: 0) {
          ForEach(Array(s.history.enumerated()), id: \.offset) { index, event in
            HStack(alignment: .top, spacing: 12) {
              VStack(spacing: 0) {
                Circle().fill(Palette.accent.opacity(0.65)).frame(width: 7, height: 7)
                  .padding(.top, 5)
                if index < s.history.count - 1 {
                  Rectangle().fill(Palette.line).frame(width: 1).frame(maxHeight: .infinity)
                }
              }.frame(width: 7)
              VStack(alignment: .leading, spacing: 4) {
                Text(Date(timeIntervalSince1970: event.stamp), format: .dateTime.hour().minute())
                  .font(.caption.monospacedDigit()).foregroundStyle(Palette.muted)
                Text(event.localizedDetail).font(.callout).textSelection(.enabled)
              }.padding(.bottom, 18)
            }.frame(maxWidth: .infinity, alignment: .leading)
          }
        }
      }.padding(20).frame(maxWidth: 850, alignment: .leading).frame(
        maxWidth: .infinity, alignment: .leading)
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
