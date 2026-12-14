import Foundation
import SwiftUI

struct ReleaseDownload: Equatable {
  let version: String
  let url: URL

  init?(tag: String, newerThan installed: String) {
    let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
    guard let latest = Self.components(version), let current = Self.components(installed),
          current.lexicographicallyPrecedes(latest),
          let url = URL(string: "https://github.com/b0zhang24/focalwisp/releases/download/\(tag)/FocalWisp-\(version)-universal.dmg")
    else { return nil }
    self.version = version
    self.url = url
  }

  static func components(_ version: String) -> [Int]? {
    let parts = version.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3 else { return nil }
    let numbers = parts.compactMap { part -> Int? in
      guard !part.isEmpty, part == "0" || part.first != "0",
            part.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
      return Int(part)
    }
    return numbers.count == 3 ? numbers : nil
  }
}

struct UpdateAsset {
  let release: ReleaseDownload
  let size: Int64
  let sha256: String

  init?(release: ReleaseDownload, size: Int64?, digest: String?) {
    guard let size, (1...100 * 1024 * 1024).contains(size),
          let digest, digest.hasPrefix("sha256:") else { return nil }
    let hash = digest.dropFirst(7)
    guard hash.utf8.count == 64, hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
    else { return nil }
    self.release = release
    self.size = size
    sha256 = String(hash)
  }
}

@MainActor final class UpdateChecker: ObservableObject {
  enum Installation { case downloading, verifying, restarting }

  enum Status: Equatable {
    case idle, checking, current, noRelease, failed
    case available(ReleaseDownload)
  }

  private struct Release: Decodable {
    struct Asset: Decodable {
      let name, state, browser_download_url: String
      let size: Int64?
      let digest: String?
    }
    let tag_name: String
    let draft, prerelease: Bool
    let assets: [Asset]

    func asset(for download: ReleaseDownload) -> Asset? {
      assets.first {
        $0.state == "uploaded" && $0.name == download.url.lastPathComponent &&
          $0.browser_download_url == download.url.absoluteString
      }
    }
  }

  private static let endpoint = URL(string: "https://api.github.com/repos/b0zhang24/focalwisp/releases/latest")!
  private static let day: TimeInterval = 24 * 3600
  let installed: String
  @Published var installation: Installation?
  @Published private(set) var status: Status = .idle
  @Published var automatic: Bool {
    didSet {
      guard oldValue != automatic else { return }
      defaults.set(automatic, forKey: "automaticallyCheckUpdates")
      guard started else { return }
      schedule()
      if automatic {
        check()
      } else if !manualRequest {
        cancel()
      }
    }
  }

  var offer: ((ReleaseDownload) -> Void)?
  private let defaults: UserDefaults
  private let session: URLSession
  private var timer: Timer?
  private var request: Task<Void, Never>?
  private var lastRelease: Release?
  private var manualRequest = false
  private var started = false

  init(installed: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
       defaults: UserDefaults = .standard, session: URLSession? = nil) {
    self.installed = installed
    self.defaults = defaults
    automatic = defaults.object(forKey: "automaticallyCheckUpdates") as? Bool ?? true
    if let session { self.session = session }
    else {
      let config = URLSessionConfiguration.ephemeral
      config.httpCookieStorage = nil
      config.urlCredentialStorage = nil
      config.urlCache = nil
      config.timeoutIntervalForRequest = 12
      config.timeoutIntervalForResource = 20
      self.session = URLSession(configuration: config)
    }
    status = cachedStatus
  }

  private var cachedStatus: Status {
    if let tag = defaults.string(forKey: "availableReleaseTag"),
       let download = ReleaseDownload(tag: tag, newerThan: installed) { return .available(download) }
    return .idle
  }

  func start() {
    guard !started else { return }
    started = true
    schedule()
    check()
  }

  private func schedule() {
    timer?.invalidate()
    timer = nil
    guard automatic else { return }
    timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
      Task { @MainActor [weak self] in self?.check() }
    }
    timer?.tolerance = 60
  }

  private static func fetchRelease(using session: URLSession) async throws -> Release? {
    var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData)
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    request.setValue("FocalWisp", forHTTPHeaderField: "User-Agent")
    let (data, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse, http.url == endpoint else { throw URLError(.badServerResponse) }
    if http.statusCode == 404 { return nil }
    guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
    let release = try JSONDecoder().decode(Release.self, from: data)
    guard !release.draft, !release.prerelease else { return nil }
    return release
  }

  func asset(for download: ReleaseDownload) async throws -> UpdateAsset {
    // Only the tag is persisted, so the digest must be fetched again after a restart.
    let release: Release?
    if let lastRelease { release = lastRelease }
    else { release = try await Self.fetchRelease(using: session) }
    guard let release, ReleaseDownload(tag: release.tag_name, newerThan: installed) == download,
          let asset = release.asset(for: download),
          let verified = UpdateAsset(release: download, size: asset.size, digest: asset.digest)
    else { throw URLError(.cannotParseResponse) }
    return verified
  }

  func check(manual: Bool = false) {
    guard installation == nil else { return }
    if !manual {
      guard started, automatic else { return }
      if let next = defaults.object(forKey: "nextReleaseCheck") as? Date,
         (0...Self.day).contains(next.timeIntervalSinceNow) { return }
    }
    guard ReleaseDownload.components(installed) != nil else { status = .failed; return }
    if request != nil {
      if manual { manualRequest = true }
      return
    }
    manualRequest = manual
    status = .checking
    request = Task { [weak self, session, installed] in
      guard !Task.isCancelled else { return }
      let outcome: Status
      var available: Release?
      do {
        if let release = try await Self.fetchRelease(using: session) {
          let tag = release.tag_name
          let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
          if ReleaseDownload.components(version) == nil {
            outcome = .noRelease
          } else if let download = ReleaseDownload(tag: tag, newerThan: installed) {
            let ready = release.asset(for: download) != nil
            outcome = ready ? .available(download) : .noRelease
            if ready { available = release }
          } else { outcome = .current }
        } else { outcome = .noRelease }
      } catch { outcome = .failed }
      guard !Task.isCancelled, let self else { return }
      self.request = nil
      let wasManual = self.manualRequest
      self.manualRequest = false
      self.lastRelease = available
      self.status = outcome
      let retry = outcome == .failed || outcome == .noRelease
      self.defaults.set(Date().addingTimeInterval(retry ? 3600 : Self.day), forKey: "nextReleaseCheck")
      if outcome != .failed { self.defaults.set(available?.tag_name, forKey: "availableReleaseTag") }
      if case .available(let download) = outcome, let offer = self.offer,
         wasManual || (self.automatic && self.defaults.string(forKey: "lastOfferedVersion") != download.version) {
        self.defaults.set(download.version, forKey: "lastOfferedVersion")
        offer(download)
      }
    }
  }

  private func cancel() {
    request?.cancel()
    request = nil
    manualRequest = false
    if status == .checking { status = cachedStatus }
  }

  func stop() {
    started = false
    timer?.invalidate()
    timer = nil
    cancel()
  }

  deinit {
    timer?.invalidate()
    request?.cancel()
  }
}
