import AppKit
import CryptoKit

@main struct UpdateInstallerTests {
  @MainActor static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
      do {
        let target = Bundle.main.bundleURL
        let root = target.deletingLastPathComponent()
        let ready = root.appendingPathComponent("ready")
        if Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == "1.0.1" {
          try Data("ready".utf8).write(to: ready)
          try await Task.sleep(nanoseconds: 1_000_000_000)
        } else {
          try await exercise(target, image: root.appendingPathComponent("fixture.dmg"))
          for _ in 0..<50 where !FileManager.default.fileExists(atPath: ready.path) {
            try await Task.sleep(nanoseconds: 20_000_000)
          }
          precondition(FileManager.default.fileExists(atPath: ready.path))
          print("In-place update and relaunch passed")
        }
        app.terminate(nil)
      } catch {
        print("Update test failed:", error)
        exit(1)
      }
    }
    app.run()
  }

  @MainActor static func exercise(_ app: URL, image: URL) async throws {
    for url in ["http://release-assets.githubusercontent.com/file", "https://objects.githubusercontent.com.example.org/",
                "https://example.org", "https://user@objects.githubusercontent.com/file"] {
      precondition(!UpdateInstaller.allowsRedirect(URL(string: url)))
    }
    precondition(UpdateInstaller.allowsRedirect(URL(string: "https://release-assets.githubusercontent.com/file")))
    let bytes = try Data(contentsOf: image)
    let digest = "sha256:" + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    func stage(_ version: String, checksum: String, size: Int) throws -> PreparedUpdate {
      let next = ReleaseDownload(tag: version, newerThan: "1.0.0")!
      let asset = UpdateAsset(release: next, size: Int64(size), digest: checksum)!
      return try UpdateInstaller.stage(image, asset: asset, app: app, installed: "1.0.0")
    }
    for (version, hash, size) in [("1.0.1", digest, bytes.count - 1),
                                  ("1.0.1", "sha256:" + String(repeating: "0", count: 64), bytes.count),
                                  ("1.0.2", digest, bytes.count)] {
      do {
        _ = try stage(version, checksum: hash, size: size)
        preconditionFailure("Invalid package accepted")
      } catch UpdateError.invalidPackage {}
      try UpdateInstaller.checkLocation(app, installed: "1.0.0")
    }
    let first = try stage("1.0.1", checksum: digest, size: bytes.count)
    do {
      try await first.install { url in
        try UpdateInstaller.checkLocation(url, installed: "1.0.1")
        throw UpdateError.launch
      }
      preconditionFailure("Launch failure did not propagate")
    } catch UpdateError.launch {}
    try UpdateInstaller.checkLocation(app, installed: "1.0.0")
    let cancelled = try stage("1.0.1", checksum: digest, size: bytes.count)
    let task = Task { @MainActor in
      try await cancelled.install { _ in preconditionFailure("Cancelled update relaunched") }
    }
    task.cancel()
    do {
      try await task.value
      preconditionFailure("Cancelled update succeeded")
    } catch is CancellationError {}
    try UpdateInstaller.checkLocation(app, installed: "1.0.0")
    let second = try stage("1.0.1", checksum: digest, size: bytes.count)
    try await second.install(relaunch: PreparedUpdate.relaunch)
    try UpdateInstaller.checkLocation(app, installed: "1.0.1")
    for update in [first, cancelled, second] {
      precondition(!FileManager.default.fileExists(atPath: update.staged.deletingLastPathComponent().path))
    }
  }
}
