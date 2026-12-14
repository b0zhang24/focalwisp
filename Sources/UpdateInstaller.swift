import AppKit
import CryptoKit
import Darwin

enum UpdateError: Error {
  case location, invalidPackage, launch, recovery(URL)
}

private final class AssetTransfer: NSObject, URLSessionDownloadDelegate {
  let expectedSize: Int64
  init(size: Int64) { expectedSize = size }

  func urlSession(_ session: URLSession, task: URLSessionTask,
                  willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                  completionHandler: @escaping (URLRequest?) -> Void) {
    completionHandler(UpdateInstaller.allowsRedirect(request.url) ? request : nil)
  }

  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                  didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
    if totalBytesWritten > expectedSize || totalBytesExpectedToWrite > expectedSize { downloadTask.cancel() }
  }

  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                  didFinishDownloadingTo location: URL) {}
}

enum UpdateInstaller {
  static func allowsRedirect(_ url: URL?) -> Bool {
    guard let url, url.scheme == "https", url.user == nil, url.password == nil,
          url.port == nil || url.port == 443 else { return false }
    return ["release-assets.githubusercontent.com", "objects.githubusercontent.com"].contains(url.host ?? "")
  }

  static func prepare(_ asset: UpdateAsset, installed: String, app: URL = Bundle.main.bundleURL,
                      verifying: @MainActor @Sendable () -> Void) async throws -> PreparedUpdate {
    try checkLocation(app, installed: installed)
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.urlCache = nil
    config.timeoutIntervalForRequest = 30
    config.timeoutIntervalForResource = 180
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let (file, response) = try await session.download(
      from: asset.release.url, delegate: AssetTransfer(size: asset.size))
    defer { try? FileManager.default.removeItem(at: file) }
    guard let http = response as? HTTPURLResponse, http.statusCode == 200,
          http.url == asset.release.url || allowsRedirect(http.url) else { throw UpdateError.invalidPackage }
    await verifying()
    try Task.checkCancellation()
    return try stage(file, asset: asset, app: app, installed: installed)
  }

  static func stage(_ file: URL, asset: UpdateAsset, app: URL, installed: String) throws -> PreparedUpdate {
    guard let current = ReleaseDownload.components(installed),
          let next = ReleaseDownload.components(asset.release.version),
          current.lexicographicallyPrecedes(next),
          try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == Int(asset.size)
    else { throw UpdateError.invalidPackage }
    let data = try Data(contentsOf: file, options: .mappedIfSafe)
    let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    guard hash == asset.sha256 else { throw UpdateError.invalidPackage }
    try checkLocation(app, installed: installed)
    let manager = FileManager.default
    let folder = app.deletingLastPathComponent().appendingPathComponent(".focalwisp-\(UUID())", isDirectory: true)
    do {
      try manager.createDirectory(at: folder, withIntermediateDirectories: false,
                                  attributes: [.posixPermissions: 0o700])
    } catch { throw UpdateError.location }
    let staged = folder.appendingPathComponent("FocalWisp.app", isDirectory: true)
    do {
      try extract(file, to: staged)
      try validate(staged, version: asset.release.version)
      return PreparedUpdate(app: app, staged: staged, installed: installed)
    } catch {
      try? manager.removeItem(at: folder)
      throw error
    }
  }

  static func checkLocation(_ app: URL, installed: String) throws {
    guard app.pathExtension == "app", !app.path.contains("/AppTranslocation/"),
          FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path),
          matches(app, version: installed) else { throw UpdateError.location }
  }

  private static func matches(_ app: URL, version: String) -> Bool {
    let plist = app.appendingPathComponent("Contents/Info.plist")
    guard (try? app.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
          let data = try? Data(contentsOf: plist),
          let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    else { return false }
    return info["CFBundleIdentifier"] as? String == "io.github.b0zhang24.focalwisp"
      && info["CFBundleExecutable"] as? String == "FocalWisp"
      && info["CFBundleShortVersionString"] as? String == version
  }

  private static func validate(_ app: URL, version: String) throws {
    let executable = app.appendingPathComponent("Contents/MacOS/FocalWisp")
    guard matches(app, version: version),
          FileManager.default.isExecutableFile(atPath: executable.path),
          executable.resolvingSymlinksInPath().path == app.resolvingSymlinksInPath()
            .appendingPathComponent("Contents/MacOS/FocalWisp").path,
          let architectures = Bundle(url: app)?.executableArchitectures?.map(\.intValue),
          architectures.contains(Int(CPU_TYPE_ARM64)), architectures.contains(Int(CPU_TYPE_X86_64))
    else { throw UpdateError.invalidPackage }
    try run("/usr/bin/codesign", ["--verify", "--strict", "--deep", "--all-architectures", app.path])
  }

  private static func extract(_ image: URL, to staged: URL) throws {
    let manager = FileManager.default
    let mount = manager.temporaryDirectory.appendingPathComponent("fw-mount-\(UUID())", isDirectory: true)
    try manager.createDirectory(at: mount, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { _ = rmdir(mount.path) }
    try run("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noautoopen",
                                "-mountpoint", mount.path, image.path])
    defer {
      do { try run("/usr/bin/hdiutil", ["detach", mount.path]) }
      catch { try? run("/usr/bin/hdiutil", ["detach", "-force", mount.path]) }
    }
    let source = mount.appendingPathComponent("FocalWisp.app", isDirectory: true)
    guard try source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false
    else { throw UpdateError.invalidPackage }
    do { try manager.copyItem(at: source, to: staged) }
    catch { throw UpdateError.location }
  }

  private static func run(_ path: String, _ arguments: [String]) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    let finished = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in finished.signal() }
    try process.run()
    guard finished.wait(timeout: .now() + 60) == .success else {
      if process.isRunning { process.terminate() }
      throw UpdateError.invalidPackage
    }
    guard process.terminationStatus == 0 else { throw UpdateError.invalidPackage }
  }
}

struct PreparedUpdate {
  let app, staged: URL
  fileprivate let installed: String

  private func swap() throws {
    guard renamex_np(app.path, staged.path, UInt32(RENAME_SWAP)) == 0 else { throw UpdateError.location }
  }

  @MainActor func install(relaunch: (URL) async throws -> Void) async throws {
    var keepBackup = false
    defer {
      if !keepBackup { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) }
    }
    try Task.checkCancellation()
    try UpdateInstaller.checkLocation(app, installed: installed)
    try swap()
    do {
      try await relaunch(app)
    } catch {
      do { try swap() }
      catch {
        keepBackup = true
        throw UpdateError.recovery(staged)
      }
      throw UpdateError.launch
    }
  }

  @MainActor static func relaunch(_ url: URL) async throws {
    let config = NSWorkspace.OpenConfiguration()
    config.createsNewApplicationInstance = true
    config.activates = false
    let next = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
    guard next.processIdentifier != ProcessInfo.processInfo.processIdentifier,
          next.bundleURL?.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path
    else { throw UpdateError.launch }
    // Keep the old process and bundle available until the new app finishes launching.
    for _ in 0..<200 {
      if next.isTerminated { throw UpdateError.launch }
      if next.isFinishedLaunching { return }
      try await Task.sleep(nanoseconds: 100_000_000)
    }
    next.terminate()
    throw UpdateError.launch
  }
}
