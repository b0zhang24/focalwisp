import Foundation

private final class ReleaseProtocol: URLProtocol {
  enum Reply { case http(Int, Data), offline, pending }
  private static let lock = NSLock()
  private static var reply: Reply = .offline
  private static var requests = 0
  static var count: Int { lock.withLock { requests } }
  static func respond(_ value: Reply) { lock.withLock { reply = value } }
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    precondition(request.url?.absoluteString == "https://api.github.com/repos/b0zhang24/focalwisp/releases/latest")
    precondition(request.httpMethod == "GET" && request.httpBody == nil)
    precondition(request.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
    let reply = Self.lock.withLock {
      Self.requests += 1
      return Self.reply
    }
    switch reply {
    case .pending: break
    case .offline: client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    case .http(let code, let bytes):
      let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: bytes)
      client?.urlProtocolDidFinishLoading(self)
    }
  }
  override func stopLoading() {}
}

@main struct UpdateCheckerTests {
  private static let digest = "sha256:" + String(repeating: "ab", count: 32)
  private static func release(_ tag: String, draft: Bool = false, preview: Bool = false, assetState: String = "uploaded",
                              assetName: String? = nil, url: String? = nil, noAsset: Bool = false,
                              digest: String? = digest) throws -> Data {
    let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
    let name = assetName ?? "FocalWisp-\(version)-universal.dmg"
    var asset: [String: Any] = ["name": name, "state": assetState, "size": 2000, "browser_download_url":
                                 url ?? "https://github.com/b0zhang24/focalwisp/releases/download/\(tag)/\(name)"]
    asset["digest"] = digest
    return try JSONSerialization.data(withJSONObject: ["tag_name": tag, "draft": draft, "prerelease": preview,
                                                      "assets": noAsset ? [] : [asset]] as [String: Any])
  }

  @MainActor private static func settled(_ checker: UpdateChecker) async throws {
    for _ in 0..<250 {
      if checker.status != .checking { return }
      try await Task.sleep(nanoseconds: 4_000_000)
    }
    preconditionFailure("Update check timed out")
  }

  @MainActor static func main() async throws {
    for invalid in ["", "1", "1.2.", "1..2", "1.02.3", "1.2.3-beta.1", "1.2.3/other", "1.2.٣"] {
      precondition(ReleaseDownload.components(invalid) == nil)
    }
    let domain = "fw-update-test-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [ReleaseProtocol.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let checker = UpdateChecker(installed: "0.1.4", defaults: defaults, session: session)
    defer { checker.stop() }
    var offers: [ReleaseDownload] = []
    checker.offer = { offers.append($0) }
    let tag = "v0.1.10"
    let expected = ReleaseDownload(tag: tag, newerThan: checker.installed)!
    ReleaseProtocol.respond(.http(200, try release(tag)))
    checker.start()
    checker.check()
    try await settled(checker)
    precondition(checker.status == .available(expected) && offers == [expected] && ReleaseProtocol.count == 1)
    let asset = try await checker.asset(for: expected)
    precondition(asset.size == 2000 && "sha256:" + asset.sha256 == digest)
    for hash in [nil, "sha256:", "sha512:" + asset.sha256, "sha256:" + String(repeating: "z", count: 64)] {
      precondition(UpdateAsset(release: expected, size: 2000, digest: hash) == nil)
    }
    for size: Int64? in [nil, -1, 0, 101 * 1024 * 1024] {
      precondition(UpdateAsset(release: expected, size: size, digest: digest) == nil)
    }
    precondition(expected.url.absoluteString.hasSuffix("/v0.1.10/FocalWisp-0.1.10-universal.dmg"))
    let restored = UpdateChecker(installed: "0.1.4", defaults: defaults, session: session)
    restored.offer = { _ in preconditionFailure("The same version prompted twice") }
    restored.start()
    precondition(restored.status == .available(expected) && ReleaseProtocol.count == 1)
    defaults.set(Date.distantPast, forKey: "nextReleaseCheck")
    restored.check()
    try await settled(restored)
    precondition(restored.status == .available(expected) && ReleaseProtocol.count == 2)
    restored.stop()
    let cached = UpdateChecker(installed: "0.1.4", defaults: defaults, session: session)
    for payload in [try release(tag, digest: nil), try release("0.1.11"), try release(tag, draft: true),
                    try release(tag, url: "https://example.org/bad.dmg")] {
      ReleaseProtocol.respond(.http(200, payload))
      do {
        _ = try await cached.asset(for: expected)
        preconditionFailure("A cached tag cannot authorize a missing, changed or invalid asset")
      } catch {}
    }
    ReleaseProtocol.respond(.http(200, try release(tag)))
    let revalidated = try await cached.asset(for: expected)
    precondition(revalidated.sha256 == asset.sha256)
    cached.installation = .downloading
    let count = ReleaseProtocol.count
    cached.check(manual: true)
    precondition(cached.status == .available(expected) && ReleaseProtocol.count == count)

    func check(_ reply: ReleaseProtocol.Reply, _ status: UpdateChecker.Status) async throws {
      ReleaseProtocol.respond(reply)
      checker.check(manual: true)
      try await settled(checker)
      precondition(checker.status == status, "\(checker.status) != \(status)")
    }
    for tag in ["0.1.4", "v0.1.3", "0.0.99"] { try await check(.http(200, release(tag)), .current) }
    for malformed in [
      try release("0.2.0", draft: true), try release("0.2.0", preview: true), try release("0.2.0-rc.1"),
      try release("0.2.0", assetState: "starter"), try release("0.2.0", noAsset: true),
      try release("0.2.0", assetName: "FocalWisp-0.1.4-universal.dmg"),
      try release("0.2.0", url: "https://example.org/FocalWisp-0.2.0-universal.dmg"),
    ] { try await check(.http(200, malformed), .noRelease) }
    try await check(.http(404, Data()), .noRelease)
    try await check(.http(403, Data()), .failed)
    try await check(.http(200, Data("{}".utf8)), .failed)
    try await check(.offline, .failed)
    precondition(offers == [expected])
    checker.automatic = false
    defaults.set(Date.distantPast, forKey: "nextReleaseCheck")
    let prior = ReleaseProtocol.count
    checker.check()
    precondition(checker.status == .failed && ReleaseProtocol.count == prior)
    let plain = ReleaseDownload(tag: "1.0.0", newerThan: checker.installed)!
    try await check(.http(200, release("1.0.0")), .available(plain))
    precondition(offers.last == plain)
    let upgraded = UpdateChecker(installed: "1.0.0", defaults: defaults, session: session)
    precondition(!upgraded.automatic && upgraded.status == .idle)

    defaults.set(Date.distantPast, forKey: "nextReleaseCheck")
    ReleaseProtocol.respond(.pending)
    checker.automatic = true
    precondition(checker.status == .checking)
    checker.automatic = false
    precondition(checker.status == .available(plain))
    try await check(.http(200, release("1.0.1")), .available(ReleaseDownload(tag: "1.0.1", newerThan: "0.1.4")!))
    print("Release selection, direct DMG links, prompt deduplication, scheduling, offline and cancellation tests passed")
  }
}
