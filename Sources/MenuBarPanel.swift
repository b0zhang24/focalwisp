import SwiftUI

struct MenuBarPanel: View {
  @ObservedObject var store: Store
  @ObservedObject var windowState: WindowState
  let jump: (Session) -> Void
  @Environment(\.colorScheme) private var colorScheme

  private var headline: String {
    if store.waiting > 0 { return L10n.text("需要你处理") }
    if store.unreadCompletions > 0 { return L10n.text("完成待查看") }
    if store.runningCount > 0 { return L10n.text("正在进行") }
    return L10n.text("暂无待办")
  }
  private var primaryCount: Int {
    if store.waiting > 0 { return store.waiting }
    if store.unreadCompletions > 0 { return store.unreadCompletions }
    return store.runningCount
  }
  private var primaryColor: Color {
    if store.waiting > 0 { return Palette.amber }
    return store.unreadCompletions > 0 ? Palette.green : Palette.blue
  }

  var body: some View {
    let rows = store.menuBarSessions
    let remaining = max(0, store.activeCount + store.unreadCompletions - rows.count)
    let secondary = Palette.secondary(for: colorScheme)
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 7) {
        FocalWispMark().frame(width: 20, height: 20)
        FocalWispWordmark()
        Spacer(minLength: 0)
      }.frame(height: 26)
      HStack(alignment: .center) {
        VStack(alignment: .leading, spacing: 0) {
          Text("\(primaryCount)")
            .font(.system(size: 44, weight: .light, design: .rounded)).monospacedDigit()
            .foregroundStyle(primaryCount > 0 ? primaryColor : secondary)
            .contentTransition(.numericText())
          Text(headline).font(.system(size: 12, weight: .medium)).foregroundStyle(secondary)
        }
        Spacer()
        VStack(alignment: .trailing, spacing: 9) {
          metric(store.waiting, L10n.text("待处理"), Palette.amber)
          metric(store.unreadCompletions, L10n.text("未查看"), Palette.green)
          metric(store.runningCount, L10n.text("进行中"), Palette.blue)
        }
      }.frame(height: 76)
      Rectangle().fill(Palette.divider(for: colorScheme)).frame(height: 1)
      if rows.isEmpty {
        VStack(spacing: 9) {
          Image(systemName: store.loaded ? "checkmark.circle" : "dot.radiowaves.left.and.right")
            .font(.system(size: 27, weight: .light)).foregroundStyle(secondary)
          Text(store.archivedUnreadCount > 0 ? L10n.format("更早的未读 · %d", store.archivedUnreadCount)
            : (store.loaded ? L10n.text("暂时没有待关注的会话") : L10n.text("正在连接本机")))
            .font(.system(size: 12)).foregroundStyle(secondary)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        VStack(spacing: 7) {
          ForEach(rows) { session in
            let duplicate = store.sessions.contains {
              $0.projectName == session.projectName && $0.project != session.project
            }
            Button { jump(session) } label: {
              VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                  Text(session.projectLabel(disambiguate: duplicate))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle)
                  Spacer(minLength: 3)
                  Image(systemName: session.state.icon).font(.system(size: 11, weight: .medium))
                    .foregroundStyle(session.state == .done ? Palette.green : session.state.color)
                }
                HStack(spacing: 8) {
                  Text(session.localizedTitle).font(.system(size: 12)).lineLimit(1)
                  Spacer(minLength: 0)
                  Text(session.agentGroup).font(.system(size: 10)).lineLimit(1).fixedSize()
                }.foregroundStyle(secondary)
              }
              .padding(.horizontal, 11).padding(.vertical, 10)
              .frame(maxWidth: .infinity, alignment: .leading)
              .frame(height: 56)
              .background(Palette.text.opacity(colorScheme == .dark ? 0.055 : 0.035),
                          in: RoundedRectangle(cornerRadius: 12, style: .continuous))
              .contentShape(RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain)
              .contextMenu {
                if session.state.waiting || store.isCompletionUnread(session) {
                  Button(L10n.text("标记已查看")) { store.markViewed(session) }
                }
              }
              .help([session.project, session.localizedTitle,
                     session.state.displayLabel(unread: store.isCompletionUnread(session)), session.target.button]
                .filter { !$0.isEmpty }.joined(separator: "\n"))
              .accessibilityLabel(session.projectName + "，" + session.localizedTitle + "，"
                + session.state.displayLabel(unread: store.isCompletionUnread(session)))
          }
        }
        Spacer(minLength: 0)
      }
      HStack(spacing: 5) {
        if !store.issue.isEmpty {
          Image(systemName: "exclamationmark.circle").foregroundStyle(Palette.amber)
          Text(L10n.text("部分来源暂时不可用")).help(L10n.generated(store.issue))
        } else {
          Text(L10n.text("点击会话返回原窗口"))
        }
        Spacer(minLength: 0)
        if remaining > 0 { Text(L10n.format("另有 %d 个会话", remaining)).monospacedDigit() }
      }.font(.system(size: 10)).foregroundStyle(secondary).lineLimit(1)
    }
    .padding(18)
    .frame(width: 340, height: 384)
    .foregroundStyle(Palette.text)
    .background(PanelSurface(liquidGlass: windowState.usesLiquidGlass, cornerRadius: 24))
    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
  }

  private func metric(_ count: Int, _ title: String, _ color: Color) -> some View {
    HStack(spacing: 7) {
      Circle().fill(count > 0 ? color : Palette.muted.opacity(0.5)).frame(width: 4, height: 4)
      Text(title).foregroundStyle(Palette.secondary(for: colorScheme))
      Text("\(count)").fontWeight(.semibold).monospacedDigit().frame(minWidth: 18, alignment: .trailing)
    }.font(.system(size: 11))
  }
}
