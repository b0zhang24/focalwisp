import AppKit
import SwiftUI

private final class OverlayScrollObserverView: NSView {
  var colorScheme: ColorScheme = .dark { didSet { apply() } }
  private var styleObservation: NSKeyValueObservation?
  private var observers: [NSObjectProtocol] = []
  private weak var observedScrollView: NSScrollView?
  private weak var observedWindow: NSWindow?
  private var applying = false

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    attachObserversIfNeeded()
    apply()
    DispatchQueue.main.async { [weak self] in self?.apply() }
  }

  override func viewDidMoveToSuperview() {
    super.viewDidMoveToSuperview()
    attachObserversIfNeeded()
    apply()
  }

  override func layout() {
    super.layout()
    apply()
  }

  private func attachObserversIfNeeded() {
    let scrollView = enclosingScrollView
    guard scrollView !== observedScrollView || window !== observedWindow else { return }
    clearObservers()
    observedScrollView = scrollView
    observedWindow = window

    let center = NotificationCenter.default
    observers.append(
      center.addObserver(
        forName: NSScroller.preferredScrollerStyleDidChangeNotification,
        object: nil, queue: .main
      ) { [weak self] _ in
        self?.apply()
      })
    if let window {
      observers.append(
        center.addObserver(
          forName: NSWindow.didBecomeKeyNotification,
          object: window, queue: .main
        ) { [weak self] _ in
          self?.apply()
        })
    }
    if let scrollView {
      scrollView.contentView.postsFrameChangedNotifications = true
      styleObservation = scrollView.observe(\.scrollerStyle, options: [.new]) {
        [weak self] scroll, _ in
        guard scroll.scrollerStyle != .overlay else { return }
        DispatchQueue.main.async { self?.apply() }
      }
      observers.append(
        center.addObserver(
          forName: NSView.frameDidChangeNotification,
          object: scrollView.contentView, queue: .main
        ) { [weak self] _ in
          self?.apply()
        })
      observers.append(
        center.addObserver(
          forName: NSScrollView.willStartLiveScrollNotification,
          object: scrollView, queue: .main
        ) { [weak self] _ in
          self?.apply()
        })
    }
  }

  private func clearObservers() {
    styleObservation?.invalidate()
    styleObservation = nil
    observers.forEach(NotificationCenter.default.removeObserver)
    observers.removeAll()
  }

  func apply() {
    guard !applying, let scrollView = enclosingScrollView else { return }
    applying = true
    defer { applying = false }
    if scrollView.scrollerStyle != .overlay {
      scrollView.scrollerStyle = .overlay
    }
    let knob: NSScroller.KnobStyle = colorScheme == .dark ? .light : .dark
    if scrollView.scrollerKnobStyle != knob {
      scrollView.scrollerKnobStyle = knob
    }
    if scrollView.drawsBackground {
      scrollView.drawsBackground = false
    }
    if let vertical = scrollView.verticalScroller {
      if vertical.scrollerStyle != .overlay { vertical.scrollerStyle = .overlay }
      if vertical.knobStyle != knob { vertical.knobStyle = knob }
    }
    if let horizontal = scrollView.horizontalScroller {
      if horizontal.scrollerStyle != .overlay { horizontal.scrollerStyle = .overlay }
      if horizontal.knobStyle != knob { horizontal.knobStyle = knob }
    }
  }

  deinit {
    clearObservers()
  }
}

private struct OverlayScrollStyle: NSViewRepresentable {
  let colorScheme: ColorScheme

  func makeNSView(context: Context) -> OverlayScrollObserverView {
    let view = OverlayScrollObserverView()
    view.colorScheme = colorScheme
    return view
  }

  func updateNSView(_ view: OverlayScrollObserverView, context: Context) {
    view.colorScheme = colorScheme
    view.apply()
  }
}

struct SessionList: View {
  @ObservedObject var store: Store
  let sessions: [Session]
  var selected: String?
  var table = false
  var wide = false
  var searching = false
  var archiveScope: UnreadArchive.Scope? = .init()
  let select: (Session) -> Void
  let jump: (Session) -> Void
  @Environment(\.colorScheme) private var colorScheme
  @State private var viewedExpanded = false
  @State private var olderPage: Int?
  private let viewedLimit = 10

  var body: some View {
    let secondary = Palette.secondary(for: colorScheme)
    let projectsByName = Dictionary(
      grouping: store.sessions.filter { !$0.project.isEmpty }, by: \.projectName)
    let duplicateProjectNames = Set(projectsByName.filter { entry in
      Set(entry.value.map { URL(fileURLWithPath: $0.project).standardizedFileURL.path }).count > 1
    }.keys)
    ScrollView {
      LazyVStack(spacing: 14) {
        ForEach(SessionBucket.allCases) { bucket in
          let rows = store.ordered(sessions.filter { store.bucket(for: $0) == bucket })
          let visibleCount = bucket == .viewed && !viewedExpanded && !searching
            ? min(viewedLimit, rows.count) : rows.count
          let bucketColor =
            (bucket == .unknown || bucket == .viewed) ? secondary : bucket.color
          if !rows.isEmpty {
            VStack(spacing: 5) {
              HStack(spacing: 7) {
                Circle().fill(bucketColor).frame(width: 5, height: 5)
                Text(bucket.title)
                Text("\(rows.count)").monospacedDigit().foregroundStyle(secondary)
                Spacer()
                if bucket == .attention || bucket == .unread {
                  Button(L10n.text("一键已读")) {
                    if bucket == .attention { store.markAttentionViewed(rows) }
                    else { store.markAllCompletedViewed() }
                  }.buttonStyle(.plain).font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.link)
                    .accessibilityLabel(bucket.title + " · " + L10n.text("一键已读"))
                    .help(bucket == .attention
                      ? L10n.text("仅收起当前列表中的待处理提醒，不会批准请求或提交回答。")
                      : L10n.text("将所有来源的已完成会话标记为已查看，清空未查看计数。"))
                    .windowDragExcluded()
                }
                if bucket == .unknown {
                  Button(L10n.text("移除全部")) { store.dismissUnknown(rows) }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.link)
                    .help(L10n.text("仅从列表移除，不会关闭应用或终端。"))
                }
              }.font(.system(size: 12, weight: .semibold)).foregroundStyle(bucketColor)
                .padding(.horizontal, 10).padding(.vertical, 4)
              if bucket == .unknown {
                Text(L10n.text("尚未获取当前状态，无需确认。"))
                  .font(.system(size: 11)).foregroundStyle(secondary)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .padding(.horizontal, 10).padding(.bottom, 4)
              }
              ForEach(rows.prefix(visibleCount)) { session in
                let projectName = session.projectLabel(
                  disambiguate: duplicateProjectNames.contains(session.projectName))
                Group {
                  if table {
                    SessionTableRow(
                      session: session, projectName: projectName, selected: selected == session.id,
                      unread: store.isCompletionUnread(session), wide: wide,
                      select: { select(session) }, jump: { jump(session) })
                  } else {
                    SessionRow(
                      session: session, projectName: projectName, preview: true,
                      unreadCompletion: store.isCompletionUnread(session)
                    ) {
                      jump(session)
                    }
                  }
                }.contextMenu {
                  if session.state.waiting || store.isCompletionUnread(session) {
                    Button(L10n.text("标记已查看")) { store.markViewed(session) }
                  }
                  if session.state == .unknown {
                    Button(L10n.text("从列表移除")) { store.dismissUnknown([session]) }
                  }
                }
              }
              if bucket == .viewed && rows.count > viewedLimit && !searching {
                Button {
                  viewedExpanded.toggle()
                } label: {
                  HStack(spacing: 7) {
                    Image(systemName: viewedExpanded ? "chevron.up" : "chevron.down")
                    Text(viewedExpanded
                      ? L10n.text("收起较早会话")
                      : L10n.format("展开其余 %d 个会话", rows.count - viewedLimit))
                    Spacer()
                  }.font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10).padding(.vertical, 8).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(secondary)
                  .accessibilityValue(viewedExpanded
                    ? L10n.text("已展开") : L10n.format("显示最近 %d 个会话", viewedLimit))
              }
            }
          }
          if bucket == .unread, let scope = archiveScope {
            let count = store.archivedCount(scope)
            if count > 0 { archiveRows(count: count, scope: scope) }
          }
        }
      }.padding(.vertical, 6)
        .padding(.leading, table ? 16 : 2)
        .padding(.trailing, table ? 16 : 18)
        .background {
          if !table {
            OverlayScrollStyle(colorScheme: colorScheme)
          }
        }
    }
  }

  @ViewBuilder private func archiveRows(count: Int, scope: UnreadArchive.Scope) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Button {
          olderPage = olderPage == nil ? 0 : nil
        } label: {
          Label(L10n.format("更早的未读 · %d", count),
                systemImage: olderPage == nil ? "chevron.right" : "chevron.down")
        }
        Spacer()
        Button(L10n.text("本组已读")) { store.markArchivedViewed(scope) }
      }.font(.callout).buttonStyle(.plain).foregroundStyle(Palette.link)
      if let olderPage {
        let size = UnreadArchive.pageSize
        let last = (count - 1) / size
        let index = min(olderPage, last)
        ForEach(store.archivedPage(index * size, scope: scope)) { session in
          Group {
            if table {
              SessionTableRow(session: session, projectName: session.projectName, selected: selected == session.id,
                              unread: true, wide: wide, select: { select(session) }, jump: { jump(session) })
            } else {
              SessionRow(session: session, projectName: session.projectName, preview: true,
                         unreadCompletion: true) { jump(session) }
            }
          }.contextMenu { Button(L10n.text("标记已查看")) { store.markViewed(session) } }
        }
        if last > 0 {
          HStack {
            Button(L10n.text("上一页")) { self.olderPage = index - 1 }.disabled(index == 0)
            Spacer()
            Text("\(index + 1) / \(last + 1)").monospacedDigit()
            Spacer()
            Button(L10n.text("下一页")) { self.olderPage = index + 1 }.disabled(index == last)
          }.font(.caption).buttonStyle(.plain)
        }
      }
    }.padding(.horizontal, 10).windowDragExcluded()
      .onChange(of: scope) { _, _ in olderPage = nil }
      .onDisappear { olderPage = nil }
  }
}

struct DismissedSessionsNotice: View {
  @ObservedObject var store: Store
  @Environment(\.colorScheme) private var colorScheme
  var body: some View {
    HStack(spacing: 8) {
      Text(L10n.format("已移除 %d 个状态未知会话", store.dismissedUnknownCount))
        .foregroundStyle(Palette.secondary(for: colorScheme))
      Spacer(minLength: 0)
      Button(L10n.text("恢复")) { store.restoreDismissedUnknown() }
        .buttonStyle(.plain).fontWeight(.medium).foregroundStyle(Palette.link)
        .windowDragExcluded()
    }.font(.system(size: 11))
  }

}

struct SessionTableRow: View {
  let session: Session
  let projectName: String
  let selected, unread, wide: Bool
  let select, jump: () -> Void
  @State private var hovered = false
  var body: some View {
    HStack(spacing: 0) {
      Button(action: select) {
        HStack(spacing: 16) {
          if wide {
            SessionProjectLabel(name: projectName, path: session.project)
              .frame(width: 190, alignment: .leading)
          }
          VStack(alignment: .leading, spacing: 5) {
            if !wide {
              SessionProjectLabel(name: projectName, path: session.project)
            }
            HStack(spacing: 7) {
              if unread { Circle().fill(Palette.green).frame(width: 6, height: 6) }
              Text(session.localizedTitle).font(.system(size: 14)).lineLimit(1)
            }
            Text(wide && !session.localizedDetail.isEmpty
                 ? session.location + " · " + session.localizedDetail : session.location)
              .font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(1)
          }.frame(maxWidth: .infinity, alignment: .leading)
          PhaseBadge(phase: session.state, unreadCompletion: unread).frame(
            width: 118, alignment: .leading)
          TimelineView(.periodic(from: .now, by: 30)) { context in
            Text(
              age(
                session.state.waiting || session.state == .done ? session.since : session.updated,
                now: context.date)
            )
            .font(.system(size: 12).monospacedDigit()).foregroundStyle(Palette.muted)
          }.frame(width: 65, alignment: .trailing)
        }.padding(.leading, 14).padding(.vertical, 12).padding(.trailing, 12)
          .frame(maxWidth: .infinity).contentShape(Rectangle())
      }.buttonStyle(.plain)
        .help([session.project, L10n.text("查看详情 · ") + session.localizedTitle, session.localizedDetail]
          .filter { !$0.isEmpty }.joined(separator: "\n"))
        .accessibilityHint(L10n.text("显示会话详情"))
      IconButton(icon: "arrow.up.right", label: session.target.button, action: jump)
        .disabled(session.target.kind == "unknown").padding(.trailing, 10)
    }
    .background(
      selected ? Palette.accent.opacity(0.09) : Palette.text.opacity(hovered ? 0.035 : 0.012),
      in: RoundedRectangle(cornerRadius: 12)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 12).strokeBorder(
        selected ? Palette.accent.opacity(0.20) : Palette.line.opacity(0.38))
    )
    .onHover { hovered = $0 }
  }
}

struct SessionSummary: View {
  @ObservedObject var store: Store
  @Environment(\.colorScheme) private var colorScheme
  var body: some View {
    HStack(spacing: 10) {
      summary(store.waiting, L10n.text("待处理"), Palette.amber)
      summary(store.unreadCompletions, L10n.text("未查看"), Palette.green)
      summary(store.runningCount, L10n.text("进行中"), Palette.blue)
    }.accessibilityElement(children: .combine)
  }
  private func summary(_ count: Int, _ label: String, _ color: Color) -> some View {
    let active = count > 0
    let secondary = Palette.secondary(for: colorScheme)
    return HStack(spacing: 5) {
      Text("\(count)").fontWeight(.semibold).monospacedDigit()
        .foregroundStyle(active ? color : secondary)
      Text(label).foregroundStyle(active ? Palette.text.opacity(0.92) : secondary)
    }
    .font(.system(size: 12, weight: active ? .medium : .regular))
    .padding(.horizontal, active ? 7 : 2)
    .padding(.vertical, active ? 2.5 : 0)
    .background(
      active ? color.opacity(colorScheme == .dark ? 0.16 : 0.11) : .clear,
      in: Capsule()
    )
    .overlay(
      Capsule().strokeBorder(
        active ? color.opacity(colorScheme == .dark ? 0.34 : 0.25) : .clear,
        lineWidth: 0.75)
    )
  }
}
