import AppKit

@MainActor enum TerminalNavigation {
  static func open(_ target: Target) async throws {
    let bundle: String
    switch target.kind {
    case "terminal", "terminalApp": bundle = "com.apple.Terminal"
    case "ghostty", "ghosttyApp": bundle = "com.mitchellh.ghostty"
    case "wezterm", "weztermApp": bundle = "org.wezfurlong.wezterm"
    case "kitty", "kittyApp": bundle = "net.kovidgoyal.kitty"
    default: throw failure(L10n.text("尚未定位这个会话。"))
    }
    guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else {
      throw failure(L10n.text("本机未找到目标应用。"))
    }
    if ["terminal", "ghostty", "wezterm", "kitty"].contains(target.kind) {
      do {
        _ = try await Task.detached {
          try Bridge.invoke(["focus-terminal", target.kind, target.value, app.path])
        }.value
      } catch {
        if (error as NSError).code == 127 { throw error }
        throw failure(message(for: error.localizedDescription))
      }
    }
    _ = try await NSWorkspace.shared.openApplication(
      at: app, configuration: NSWorkspace.OpenConfiguration())
  }

  private static func message(for code: String) -> String {
    switch code {
    case "terminal-closed":
      return L10n.text("原终端会话已关闭或已迁移，请在终端中确认。")
    case "terminal-automation-denied":
      return L10n.text("请在系统设置的「隐私与安全性 → 自动化」中允许 FocalWisp 控制此终端。")
    case "terminal-kitty-unavailable":
      return L10n.text("kitty 未允许本地远程控制，无法定位分屏。请检查 kitty 的 socket 与授权设置。")
    case "terminal-timeout":
      return L10n.text("终端定位超时，请确认终端正在运行后重试。")
    case "terminal-cli-missing":
      return L10n.text("未找到终端内置的命令行工具，请检查终端安装。")
    case "terminal-unsupported":
      return L10n.text("精确定位需要 Ghostty 1.4 或更新版本。")
    default:
      return L10n.text("无法定位原终端会话，请确认终端仍在运行且已允许控制。")
    }
  }

  private static func failure(_ message: String) -> NSError {
    NSError(domain: "FocalWisp", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
  }
}
