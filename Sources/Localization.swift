import Foundation
import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable {
  case chinese = "zh-Hans"
  case english = "en"
  var id: String { rawValue }
  var name: String { self == .chinese ? L10n.text("简体中文") : "English" }
  static let changeNotification = Notification.Name("FocalWispLanguageChanged")
  static var current: AppLanguage {
    UserDefaults.standard.string(forKey: "language").flatMap(AppLanguage.init(rawValue:))
      ?? .chinese
  }
}

enum L10n {
  private static let bundles: [AppLanguage: Bundle] = Dictionary(
    uniqueKeysWithValues: AppLanguage.allCases.compactMap {
      guard let path = Bundle.main.path(forResource: $0.rawValue, ofType: "lproj"),
        let bundle = Bundle(path: path)
      else { return nil }
      return ($0, bundle)
    })
  private static let english: [String: String] = {
    guard let url = bundles[.english]?.url(forResource: "Localizable", withExtension: "strings"),
      let data = try? Data(contentsOf: url),
      let values = try? PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: String]
    else { return [:] }
    return values
  }()

  static func text(_ key: String, language: AppLanguage = .current) -> String {
    bundles[language]?.localizedString(forKey: key, value: key, table: nil) ?? key
  }

  static func format(_ key: String, _ arguments: CVarArg...) -> String {
    String(
      format: text(key), locale: Locale(identifier: AppLanguage.current.rawValue),
      arguments: arguments)
  }

  static func generated(_ message: String, language: AppLanguage = .current) -> String {
    if english[message] != nil { return text(message, language: language) }
    if let key = english.first(where: { $0.value == message })?.key {
      return text(key, language: language)
    }
    for prefix in [
      "审批 · ", "已拒绝 · ", "已返回 · ", "终端发现 · ", "Codex App · ", "Antigravity · ", "cmux · ",
      "OpenCode · ", "DeepSeek Harness · ", "T3 Code · ", "Cline · ",
    ] {
      for candidate in Set([prefix, text(prefix, language: .english)])
      where message.hasPrefix(candidate) {
        return text(prefix, language: language)
          + generated(String(message.dropFirst(candidate.count)), language: language)
      }
    }
    let feedbackStart = "已写入 "
    let feedbackEnd = " 的本地 hooks。新会话会加载配置；如客户端提示信任，请检查后确认。"
    if message.hasPrefix(feedbackStart), message.hasSuffix(feedbackEnd) {
      let agent = String(message.dropFirst(feedbackStart.count).dropLast(feedbackEnd.count))
      return String(
        format: text("已写入 %@ 的本地 hooks。新会话会加载配置；如客户端提示信任，请检查后确认。", language: language), agent)
    }
    for key in ["原 iTerm2 分屏已经关闭。", "cmux 中已找不到原分屏。"] {
      if message.contains(key) || message.contains(text(key, language: .english)) {
        return text(key, language: language)
      }
    }
    return message
  }
}

struct LanguageRoot<Content: View>: View {
  @AppStorage("language") private var language = AppLanguage.chinese.rawValue
  let content: Content
  var body: some View {
    content.id(language).environment(\.locale, Locale(identifier: language))
  }
}
