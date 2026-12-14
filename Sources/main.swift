import AppKit
import SwiftUI

final class OverlayPanel: NSPanel {
  // Keep transparent padding inside the native window's input region.
  static let inputBackground = NSColor.black.withAlphaComponent(0.01)
  var capturesScrolling = false
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  override func sendEvent(_ event: NSEvent) {
    let scroll = capturesScrolling ? contentView?.firstSubview(of: NSScrollView.self) : nil
    if event.type == .leftMouseDown, let scroller = scroll?.verticalScroller,
      !scroller.isHidden, scroller.isEnabled,
      scroller.bounds.contains(scroller.convert(event.locationInWindow, from: nil))
    {
      scroller.mouseDown(with: event)
      return
    }
    if contentView?.firstSubview(of: WindowDragView.self)?.handle(event) == true { return }
    if event.type == .scrollWheel, capturesScrolling {
      scroll?.scrollWheel(with: event)
      return
    }
    super.sendEvent(event)
  }
}

final class DashboardWindow: NSWindow {
  override func sendEvent(_ event: NSEvent) {
    if contentView?.firstSubview(of: WindowDragView.self)?.handle(event) == true { return }
    super.sendEvent(event)
  }
}

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? {
    super.hitTest(point) ?? (bounds.contains(convert(point, from: superview)) ? self : nil)
  }
}

final class OrbButton: NSButton {
  var onOpen: () -> Void = {}
  var onPress: (CGSize) -> Void = { _ in }
  var onMove: (CGSize) -> Void = { _ in }
  var onRelease: (Bool) -> Void = { _ in }
  var onHover: (Bool) -> Void = { _ in }
  var onHoverMove: (CGSize) -> Void = { _ in }
  var onDrop: (NSPoint, NSPoint) -> Void = { _, _ in }
  private var pressPoint = NSPoint.zero
  private var grabOffset = NSPoint.zero
  private var dragged = false
  private var previousPoint = NSPoint.zero
  private var hoverTracking: NSTrackingArea?

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverTracking { removeTrackingArea(hoverTracking) }
    let area = NSTrackingArea(
      rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
      owner: self)
    addTrackingArea(area)
    hoverTracking = area
  }

  private func normalizedOffset(for event: NSEvent) -> CGSize {
    let local = convert(event.locationInWindow, from: nil)
    guard bounds.width > 0, bounds.height > 0 else { return .zero }
    let nx = ((local.x - bounds.midX) / (bounds.width * 0.42))
    let ny = ((bounds.midY - local.y) / (bounds.height * 0.42))
    return CGSize(width: min(1, max(-1, nx)), height: min(1, max(-1, ny)))
  }

  override func mouseEntered(with event: NSEvent) {
    onHover(true)
    onHoverMove(normalizedOffset(for: event))
  }
  override func mouseMoved(with event: NSEvent) { onHoverMove(normalizedOffset(for: event)) }
  override func mouseExited(with event: NSEvent) { onHover(false) }

  override func mouseDown(with event: NSEvent) {
    guard let window else { return }
    grabOffset = event.locationInWindow
    pressPoint = window.convertPoint(toScreen: grabOffset)
    dragged = false
    previousPoint = pressPoint
    onPress(normalizedOffset(for: event))
  }

  private func track(_ event: NSEvent, released: Bool) {
    guard let window else { return }
    let point = window.convertPoint(toScreen: event.locationInWindow)
    dragged = dragged || hypot(point.x - pressPoint.x, point.y - pressPoint.y) > 4
    if released { onRelease(!dragged) }
    if dragged {
      if !released {
        onMove(CGSize(width: point.x - previousPoint.x, height: point.y - previousPoint.y))
      }
      previousPoint = point
      let origin = NSPoint(x: point.x - grabOffset.x, y: point.y - grabOffset.y)
      if released { onDrop(origin, point) } else { window.setFrameOrigin(origin) }
    } else if released {
      onOpen()
    }
  }

  override func mouseDragged(with event: NSEvent) { track(event, released: false) }
  override func mouseUp(with event: NSEvent) { track(event, released: true) }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func accessibilityPerformPress() -> Bool {
    onRelease(true)
    onOpen()
    return true
  }
  override func draw(_ dirtyRect: NSRect) {}
}

final class WindowState: ObservableObject {
  @Published var connections = false
  @Published var showOrb: Bool {
    didSet { UserDefaults.standard.set(showOrb, forKey: "showOrb") }
  }
  @Published var showMenuBar: Bool {
    didSet { UserDefaults.standard.set(showMenuBar, forKey: "showMenuBar") }
  }
  @Published var language: AppLanguage {
    didSet {
      UserDefaults.standard.set(language.rawValue, forKey: "language")
      NotificationCenter.default.post(name: AppLanguage.changeNotification, object: nil)
    }
  }
  @Published var theme: ThemePreference {
    didSet { UserDefaults.standard.set(theme.rawValue, forKey: "theme") }
  }
  @Published var liquidGlassEnabled: Bool {
    didSet { UserDefaults.standard.set(liquidGlassEnabled, forKey: "liquidGlassEnabled") }
  }
  var usesLiquidGlass: Bool { liquidGlassEnabled && LiquidGlassSupport.available }

  init() {
    let defaults = UserDefaults.standard
    language = .current
    showOrb = defaults.object(forKey: "showOrb") == nil ? true : defaults.bool(forKey: "showOrb")
    showMenuBar =
      defaults.object(forKey: "showMenuBar") == nil ? true : defaults.bool(forKey: "showMenuBar")
    theme = defaults.string(forKey: "theme").flatMap(ThemePreference.init(rawValue:)) ?? .system
    liquidGlassEnabled = defaults.bool(forKey: "liquidGlassEnabled")
    if !showOrb && !showMenuBar { showMenuBar = true }
  }
}
struct MainView: View {
  @ObservedObject var windowState: WindowState
  let store: Store
  let collapse: () -> Void
  let jump: (Session) -> Void
  let settings: () -> Void
  var body: some View {
    Dashboard(
      store: store, liquidGlass: windowState.usesLiquidGlass, collapse: collapse, jump: jump, settings: settings,
      showConnections: $windowState.connections)
  }
}

@MainActor final class Controller: NSObject, NSApplicationDelegate, NSWindowDelegate {
  let store = Store()
  let updates = UpdateChecker()
  private var installation: Task<Void, Never>?
  var prepareUpdate: @MainActor (UpdateChecker, ReleaseDownload) async throws -> PreparedUpdate = { checker, release in
    let asset = try await checker.asset(for: release)
    return try await UpdateInstaller.prepare(asset, installed: checker.installed) {
      checker.installation = .verifying
    }
  }
  let orbMotion = OrbMotion()
  let quickMotion = QuickMotion()
  var quickPresented = false
  var quickTransition: Task<Void, Never>?
  var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
  let windowState = WindowState()
  var orb: OverlayPanel!, quick: OverlayPanel!
  var menuPanel: OverlayPanel!
  private weak var menuAnchor: NSView?
  var dashboard: NSWindow!, settings: NSWindow!
  static let menuPanelSize = NSSize(width: 340, height: 384)
  var status: NSStatusItem?
  var orbButton: OrbButton?
  var menu: NSMenu!
  var positioningQuick = false
  var globalClick: Any?, localClick: Any?, keyMonitor: Any?
  var placement = UserDefaults.standard.data(forKey: "orbPlacement").flatMap {
    try? JSONDecoder().decode(OrbPlacement.self, from: $0)
  }
  var quickPlacement = UserDefaults.standard.data(forKey: "quickPlacement").flatMap {
    try? JSONDecoder().decode(OrbPlacement.self, from: $0)
  }
  var quickSize = NSSizeFromString(UserDefaults.standard.string(forKey: "quickSize") ?? "")
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.accessory)
    applyTheme()
    if quickSize.width < 340 || quickSize.height < 320 {
      quickSize = NSSize(width: 380, height: 420)
    }
    orb = panel(NSSize(width: 72, height: 72), nonactivating: true)
    orb.identifier = NSUserInterfaceItemIdentifier("FocalWispOrb")
    orb.hasShadow = false
    let host = NSHostingView(rootView: LanguageRoot(content: Orb(store: store, motion: orbMotion)))
    let button = OrbButton(frame: NSRect(origin: .zero, size: orb.frame.size))
    orbButton = button
    button.isBordered = false
    button.setAccessibilityLabel(L10n.text("FocalWisp，展开会话速览"))
    button.toolTip = L10n.text("点击查看会话；橙色为待处理，绿色为完成未查看，蓝色为进行中")
    button.onOpen = { [weak self] in self?.openQuick() }
    button.onPress = { [weak self] in self?.orbMotion.press(at: $0) }
    button.onMove = { [weak self] in self?.orbMotion.drag($0) }
    button.onRelease = { [weak self] in self?.orbMotion.release(clicked: $0) }
    button.onHover = { [weak self] in self?.orbMotion.setHovered($0) }
    button.onHoverMove = { [weak self] in self?.orbMotion.setHoverPoint($0) }
    button.onDrop = { [weak self] origin, point in self?.placeOrb(origin: origin, at: point) }
    button.autoresizingMask = [.width, .height]
    host.addSubview(button)
    orb.contentView = host
    quick = panel(quickSize, nonactivating: false)
    quick.backgroundColor = OverlayPanel.inputBackground
    quick.capturesScrolling = true
    quick.contentMinSize = NSSize(width: 340, height: 320)
    quick.delegate = self
    quick.contentView = FirstMouseHostingView(
      rootView: LanguageRoot(
        content: LiquidPanel(
          motion: quickMotion,
          content: QuickPanel(
            store: store, windowState: windowState, version: updates.installed,
            close: { self.collapse() }, expand: { self.openDashboard() },
            connect: { self.openDashboard(connections: true) }, settings: { self.openSettings() },
            jump: { self.jump($0) }, moved: { self.placeQuick($0) }))))
    dashboard = DashboardWindow(
      contentRect: NSRect(x: 0, y: 0, width: 990, height: 640),
      styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false
    )
    dashboard.title = "FocalWisp"
    dashboard.minSize = NSSize(width: 660, height: 410)
    dashboard.titlebarAppearsTransparent = true
    dashboard.backgroundColor = windowState.usesLiquidGlass ? OverlayPanel.inputBackground : .windowBackgroundColor
    dashboard.isOpaque = !windowState.usesLiquidGlass
    dashboard.isReleasedWhenClosed = false
    dashboard.delegate = self
    dashboard.level = .floating
    dashboard.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    dashboard.setFrameAutosaveName("FocalWispMain")
    dashboard.contentView = FirstMouseHostingView(
      rootView: LanguageRoot(
        content: MainView(
          windowState: windowState, store: store, collapse: { self.openQuick() },
          jump: { self.jump($0) }, settings: { self.openSettings() })))
    settings = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 480, height: SettingsView.height),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    settings.title = L10n.text("FocalWisp 设置")
    settings.isReleasedWhenClosed = false
    // 与会话中心同为浮动层级，否则从会话中心打开设置时会被浮动窗口压在下面。
    settings.level = .floating
    settings.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    settings.delegate = self
    settings.contentView = NSHostingView(
      rootView: LanguageRoot(
        content: SettingsView(state: windowState, updates: updates, install: { [weak self] in self?.installUpdate($0) },
                              cancel: { [weak self] in self?.installation?.cancel() },
                              apply: { self.applyPreferences() })))
    menuPanel = panel(Self.menuPanelSize, nonactivating: true)
    menuPanel.isMovable = false
    menuPanel.level = .popUpMenu
    menuPanel.backgroundColor = OverlayPanel.inputBackground
    menuPanel.capturesScrolling = true
    menuPanel.contentView = FirstMouseHostingView(rootView: LanguageRoot(
      content: MenuBarPanel(store: store, windowState: windowState, jump: { self.jump($0) })))
    menu = NSMenu()
    configureMenu()
    button.menu = menu
    updateStatusItem()
    globalClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
      [weak self] event in
      let point: NSPoint
      if let location = event.cgEvent?.location, let primary = NSScreen.screens.first {
        point = NSPoint(x: location.x, y: primary.frame.maxY - location.y)
      } else {
        point = NSEvent.mouseLocation
      }
      DispatchQueue.main.async { self?.handleClickOutside(window: nil, screenPoint: point) }
    }
    localClick = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
      self?.handleClickOutside(window: event.window,
        screenPoint: event.window?.convertPoint(toScreen: event.locationInWindow))
      return event
    }
    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      if event.keyCode == 53, self?.handleEscape() == true { return nil }
      return event
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(relayout),
      name: NSApplication.didChangeScreenParametersNotification, object: nil)
    NotificationCenter.default.addObserver(
      self, selector: #selector(applyLanguage), name: AppLanguage.changeNotification, object: nil)
    position()
    updateOrbVisibility()
    store.watch()
    updates.offer = { [weak self] in self?.offerUpdate($0) }
    updates.start()
  }

  private func offerUpdate(_ update: ReleaseDownload) {
    let alert = NSAlert()
    alert.messageText = L10n.format("FocalWisp %@ 可供更新", update.version)
    alert.informativeText = L10n.format("FocalWisp will update from %@ and restart automatically.", updates.installed)
    alert.addButton(withTitle: L10n.text("Update and Restart"))
    alert.addButton(withTitle: L10n.text("稍后")).keyEquivalent = "\u{1b}"
    let windows = [settings, dashboard].compactMap { $0 }.filter {
      $0.isVisible && !$0.isMiniaturized && $0.attachedSheet == nil
    }
    if let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first {
      alert.beginSheetModal(for: window) { [weak self] response in
        if response == .alertFirstButtonReturn { self?.installUpdate(update) }
      }
    } else {
      NSApp.activate(ignoringOtherApps: true)
      if alert.runModal() == .alertFirstButtonReturn { installUpdate(update) }
    }
  }

  private func installUpdate(_ update: ReleaseDownload) {
    guard installation == nil, updates.status != .checking else { return }
    updates.installation = .downloading
    openSettings()
    installation = Task {
      defer {
        installation = nil
        updates.installation = nil
      }
      do {
        let prepared = try await prepareUpdate(updates, update)
        updates.installation = .restarting
        try await prepared.install(relaunch: PreparedUpdate.relaunch)
        updates.installation = nil
        NSApp.terminate(nil)
      } catch is CancellationError {
        return
      } catch {
        if !Task.isCancelled { showUpdateError(error, update: update) }
      }
    }
  }

  private func showUpdateError(_ error: Error, update: ReleaseDownload) {
    openSettings()
    let alert = NSAlert()
    alert.messageText = L10n.text("Update failed")
    var manual = true
    switch error {
    case UpdateError.location:
      alert.informativeText = L10n.text("FocalWisp cannot be replaced here. Install it in a writable Applications folder.")
    case UpdateError.invalidPackage:
      manual = false
      alert.informativeText = L10n.text("The update could not be verified. Check for updates again later.")
    case let failure as URLError where failure.code == .cannotParseResponse:
      manual = false
      alert.informativeText = L10n.text("The release has changed or is missing verification data. Check for updates again.")
    case UpdateError.launch:
      alert.informativeText = L10n.text("The new version could not start. The previous version was restored.")
    case UpdateError.recovery(let backup):
      alert.informativeText = L10n.format("The previous version is available at %@.", backup.path)
    default:
      alert.informativeText = L10n.text("Could not download the update. Try again or download the installer manually.")
    }
    alert.addButton(withTitle: L10n.text("确定"))
    if manual { alert.addButton(withTitle: L10n.text("Download Manually")) }
    alert.beginSheetModal(for: settings) { response in
      if response == .alertSecondButtonReturn { NSWorkspace.shared.open(update.url) }
    }
  }

  func configureMenu() {
    menu.removeAllItems()
    for (label, sel) in [
      (L10n.text("会话速览"), #selector(menuQuick)), (L10n.text("放大会话面板"), #selector(menuExpand)),
      (L10n.text("管理连接…"), #selector(menuConnections)), (L10n.text("设置…"), #selector(menuSettings)),
      (L10n.text("退出 FocalWisp"), #selector(quit)),
    ] {
      let item = NSMenuItem(title: label, action: sel, keyEquivalent: "")
      if label == L10n.text("设置…") { item.keyEquivalent = "," }
      if label == L10n.text("退出 FocalWisp") { item.keyEquivalent = "q" }
      item.target = self
      menu.addItem(item)
    }
  }
  @objc func applyLanguage() {
    configureMenu()
    settings.title = L10n.text("FocalWisp 设置")
    orbButton?.setAccessibilityLabel(L10n.text("FocalWisp，展开会话速览"))
    orbButton?.toolTip = L10n.text("点击查看会话；橙色为待处理，绿色为完成未查看，蓝色为进行中")
    status?.button?.toolTip = L10n.text("FocalWisp：点击查看会话摘要，右键打开菜单")
    status?.button?.setAccessibilityLabel(L10n.text("FocalWisp 会话"))
  }
  func applyTheme() {
    switch windowState.theme {
    case .system: NSApp.appearance = nil
    case .light: NSApp.appearance = NSAppearance(named: .aqua)
    case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
    }
    menuPanel?.appearance = NSApp.appearance
    dashboard?.isOpaque = !windowState.usesLiquidGlass
    dashboard?.backgroundColor = windowState.usesLiquidGlass ? OverlayPanel.inputBackground : .windowBackgroundColor
  }

  func applyPreferences() {
    applyTheme()
    updateStatusItem()
    updateOrbVisibility()
  }

  func updateStatusItem() {
    guard windowState.showMenuBar else {
      closeMenuPanel()
      menuAnchor = nil
      if let status { NSStatusBar.system.removeStatusItem(status) }
      status = nil
      return
    }
    guard status == nil else { return }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.image = NSImage(systemSymbolName: "wind", accessibilityDescription: "FocalWisp")
    item.button?.image?.isTemplate = true
    item.button?.toolTip = L10n.text("FocalWisp：点击查看会话摘要，右键打开菜单")
    item.button?.target = self
    item.button?.action = #selector(statusClick)
    item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    item.button?.setAccessibilityLabel(L10n.text("FocalWisp 会话"))
    status = item
  }

  @objc func statusClick() {
    if NSApp.currentEvent?.type == .rightMouseUp {
      closeMenuPanel()
      status?.menu = menu
      status?.button?.performClick(nil)
      status?.menu = nil
    } else if menuPanel.isVisible {
      closeMenuPanel()
    } else {
      openMenuPanel()
    }
  }

  func openMenuPanel() {
    guard let button = status?.button else { return }
    showMenuPanel(relativeTo: button)
  }

  func showMenuPanel(relativeTo anchor: NSView) {
    guard let window = anchor.window, let target = window.screen ?? screen else { return }
    dismissQuickImmediately()
    updateOrbVisibility()
    menuAnchor = anchor
    let anchorFrame = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
    menuPanel.setFrame(OrbPlacement.panelFrame(below: anchorFrame, size: Self.menuPanelSize,
      in: target.visibleFrame), display: true)
    menuPanel.makeKeyAndOrderFront(nil)
  }

  func closeMenuPanel() { menuPanel?.orderOut(nil) }

  func handleClickOutside(window: NSWindow?, screenPoint: NSPoint? = nil) {
    let anchor = menuAnchor ?? status?.button
    let clickedStatus: Bool
    if let screenPoint, let anchor, let anchorWindow = anchor.window {
      clickedStatus = anchorWindow.convertToScreen(anchor.convert(anchor.bounds, to: nil)).contains(screenPoint)
    } else {
      clickedStatus = window != nil && window === anchor?.window
    }
    let clickedMenu = menuPanel.isVisible && ((window != nil && window === menuPanel)
      || (screenPoint.map { menuPanel.frame.contains($0) } ?? false))
    if menuPanel.isVisible {
      if !clickedMenu && !clickedStatus { closeMenuPanel() }
      return
    }
    if quick.isVisible, window !== quick, window !== orb, !clickedStatus { collapse() }
  }

  @discardableResult func handleEscape() -> Bool {
    if NSApp.modalWindow != nil || NSApp.keyWindow?.isSheet == true || settings.attachedSheet != nil { return false }
    if menuPanel.isVisible {
      closeMenuPanel()
    } else if settings.isVisible {
      settings.close()
    } else if quick.isVisible {
      collapse()
    } else if dashboard.isVisible && dashboard.attachedSheet == nil
      && !(dashboard.firstResponder is NSTextView)
    {
      afterLeavingFullScreen {
        self.dashboard.orderOut(nil)
        self.openQuick()
      }
    } else {
      return false
    }
    return true
  }

  func updateOrbVisibility(excluding closingWindow: NSWindow? = nil) {
    guard windowState.showOrb,
      quick === closingWindow || !quick.isVisible,
      dashboard === closingWindow || !dashboard.isVisible
    else {
      orb.orderOut(nil)
      return
    }
    orb.orderFrontRegardless()
  }

  func panel(_ size: NSSize, nonactivating: Bool) -> OverlayPanel {
    let style: NSWindow.StyleMask =
      nonactivating ? [.borderless, .nonactivatingPanel] : [.borderless, .resizable]
    let win = OverlayPanel(
      contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered,
      defer: false)
    win.isOpaque = false
    win.backgroundColor = .clear
    win.hasShadow = true
    win.isReleasedWhenClosed = false
    win.hidesOnDeactivate = false
    win.level = .floating
    win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    return win
  }
  func identifier(_ screen: NSScreen) -> String {
    (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue
      ?? ""
  }
  var screen: NSScreen? {
    let savedID = placement?.screenID ?? UserDefaults.standard.string(forKey: "screen")
    return NSScreen.screens.first(where: { identifier($0) == savedID }) ?? NSScreen.main
      ?? NSScreen.screens.first
  }
  @objc func relayout() { position() }
  func position() {
    guard let screen else { return }
    let frame = screen.visibleFrame
    let size = orb.frame.size
    let origin =
      placement?.origin(size: size, in: frame)
      ?? OrbPlacement.legacyOrigin(
        corner: UserDefaults.standard.string(forKey: "corner") ?? "br", size: size, in: frame)
    orb.setFrameOrigin(origin)
    if let quickPlacement {
      let target = NSScreen.screens.first(where: { identifier($0) == quickPlacement.screenID }) ?? screen
      positionQuick(OrbPlacement.panelFrame(
        at: quickPlacement.origin(size: quickSize, in: target.visibleFrame),
        size: quickSize, in: target.visibleFrame), on: target)
      return
    }
    positionQuick(OrbPlacement.panelFrame(near: orb.frame, size: quickSize, in: frame), on: screen)
  }

  func positionQuick(_ frame: NSRect, on screen: NSScreen) {
    positioningQuick = true
    defer { positioningQuick = false }
    quick.setFrame(screen.backingAlignedRect(frame, options: .alignAllEdgesNearest), display: true)
  }
  func placeQuick(_ frame: NSRect) {
    guard let target = quick.screen ?? screen else { return }
    let clamped = OrbPlacement.panelFrame(at: frame.origin, size: frame.size, in: target.visibleFrame)
    positionQuick(clamped, on: target)
    let next = OrbPlacement(
      origin: quick.frame.origin, size: quick.frame.size, bounds: target.visibleFrame,
      screenID: identifier(target))
    quickPlacement = next
    if let data = try? JSONEncoder().encode(next) {
      UserDefaults.standard.set(data, forKey: "quickPlacement")
    }
  }
  func placeOrb(origin: NSPoint, at point: NSPoint) {
    guard
      let target = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }) ?? orb
        .screen ?? screen
    else { return }
    let next = OrbPlacement(
      origin: origin, size: orb.frame.size, bounds: target.visibleFrame,
      screenID: identifier(target))
    placement = next
    quickPlacement = nil
    UserDefaults.standard.removeObject(forKey: "quickPlacement")
    if let data = try? JSONEncoder().encode(next) {
      UserDefaults.standard.set(data, forKey: "orbPlacement")
    }
    position()
  }
  func openQuick() {
    closeMenuPanel()
    if dashboard.isVisible {
      afterLeavingFullScreen {
        self.windowState.connections = false
        self.dashboard.orderOut(nil)
        self.openQuick()
      }
      return
    }
    guard !quickPresented else { return }
    quickTransition?.cancel()
    quickPresented = true
    let wasVisible = quick.isVisible
    position()
    let source = windowState.showOrb ? orb.frame : status?.button?.window?.frame ?? orb.frame
    quickMotion.anchor(at: source, panel: quick.frame)
    if !wasVisible { quickMotion.expanded = false }
    NSApp.activate(ignoringOtherApps: true)
    quick.makeKeyAndOrderFront(nil)
    quick.contentView?.layoutSubtreeIfNeeded()
    quickTransition = Task { [weak self] in
      await Task.yield()
      guard let self, !Task.isCancelled, self.quickPresented else { return }
      withAnimation(
        self.reduceMotion
          ? .easeOut(duration: 0.12) : .spring(response: 0.28, dampingFraction: 0.84)
      ) {
        self.quickMotion.expanded = true
        self.orbMotion.visibility = 0
      }
      try? await Task.sleep(nanoseconds: self.reduceMotion ? 120_000_000 : 280_000_000)
      guard !Task.isCancelled, self.quickPresented else { return }
      self.orb.orderOut(nil)
      self.orbMotion.visibility = 1
      self.quickTransition = nil
    }
  }
  func dismissQuickImmediately() {
    quickTransition?.cancel()
    quickTransition = nil
    quickPresented = false
    quick.orderOut(nil)
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) {
      quickMotion.expanded = false
      orbMotion.visibility = 1
    }
  }
  var afterExitFullScreen: (() -> Void)?
  func afterLeavingFullScreen(_ action: @escaping () -> Void) {
    if dashboard.isVisible && dashboard.styleMask.contains(.fullScreen) {
      let alreadyLeaving = afterExitFullScreen != nil
      afterExitFullScreen = action
      if !alreadyLeaving { dashboard.toggleFullScreen(nil) }
    } else {
      action()
    }
  }
  func windowDidExitFullScreen(_ notification: Notification) {
    let action = afterExitFullScreen
    afterExitFullScreen = nil
    action?()
  }
  func collapse() { afterLeavingFullScreen { self.showOrb() } }
  func showOrb() {
    closeMenuPanel()
    if dashboard.isVisible { dashboard.orderOut(nil) }
    windowState.connections = false
    guard quick.isVisible else {
      dismissQuickImmediately()
      position()
      updateOrbVisibility()
      orbMotion.rebound()
      return
    }
    guard quickPresented else { return }
    quickTransition?.cancel()
    quickPresented = false
    position()
    let destination = windowState.showOrb ? orb.frame : status?.button?.window?.frame ?? orb.frame
    quickMotion.anchor(at: destination, panel: quick.frame)
    if windowState.showOrb {
      orbMotion.visibility = 0
      orb.orderFrontRegardless()
      orbMotion.rebound()
    }
    withAnimation(.easeInOut(duration: reduceMotion ? 0.1 : 0.20)) {
      quickMotion.expanded = false
      orbMotion.visibility = 1
    }
    quickTransition = Task { [weak self] in
      guard let self else { return }
      try? await Task.sleep(nanoseconds: self.reduceMotion ? 100_000_000 : 200_000_000)
      guard !Task.isCancelled, !self.quickPresented else { return }
      self.quick.orderOut(nil)
      self.quickTransition = nil
      self.updateOrbVisibility()
    }
  }
  func openSettings() {
    closeMenuPanel()
    dismissQuickImmediately()
    if !dashboard.isVisible {
      position()
      updateOrbVisibility()
    }
    if !settings.isVisible { settings.center() }
    NSApp.activate(ignoringOtherApps: true)
    settings.makeKeyAndOrderFront(nil)
  }

  func openDashboard(connections: Bool = false) {
    closeMenuPanel()
    let target = quick.isVisible ? (quick.screen ?? screen) : screen
    dismissQuickImmediately()
    orb.orderOut(nil)
    let wasVisible = dashboard.isVisible
    if !wasVisible && !dashboard.styleMask.contains(.fullScreen), let bounds = target?.visibleFrame
    {
      let size = NSSize(width: min(1000, bounds.width - 28), height: min(670, bounds.height - 36))
      dashboard.setFrame(
        NSRect(
          x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width,
          height: size.height), display: false)
    }
    NSApp.activate(ignoringOtherApps: true)
    dashboard.makeKeyAndOrderFront(nil)
    windowState.connections = connections
  }
  func windowDidResize(_ notification: Notification) {
    guard notification.object as? NSWindow === quick, !positioningQuick else { return }
    quickSize = quick.frame.size
    UserDefaults.standard.set(NSStringFromSize(quickSize), forKey: "quickSize")
    if quickPlacement != nil { placeQuick(quick.frame) }
  }

  func windowWillClose(_ notification: Notification) {
    guard let window = notification.object as? NSWindow else { return }
    if window === dashboard {
      windowState.connections = false
    } else if dashboard.isVisible || quick.isVisible {
      return
    }
    position()
    updateOrbVisibility(excluding: window)
  }
  @objc func menuQuick() { openQuick() }
  @objc func menuExpand() { openDashboard() }
  @objc func menuConnections() { openDashboard(connections: true) }
  @objc func menuSettings() { openSettings() }
  @objc func quit() { NSApp.terminate(nil) }
  func jump(_ session: Session) {
    closeMenuPanel()
    if session.target.kind == "unknown" {
      store.selected = session.id
      openDashboard()
      return
    }
    afterLeavingFullScreen { self.reveal(session) }
  }
  func reveal(_ session: Session) {
    store.selected = session.id

    Task {
      do {
        try await store.reveal(session) { try await self.openTarget($0) }
        collapse()
      } catch {
        let alert = NSAlert()
        alert.messageText = L10n.text("未能回到原会话")
        alert.informativeText = L10n.generated(error.localizedDescription)
        alert.addButton(withTitle: L10n.text("确定"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
      }
    }
  }
  func openTarget(_ t: Target) async throws {
    switch t.kind {
    case "codex":
      guard UUID(uuidString: t.value) != nil,
        let link = URL(string: "codex://threads/" + t.value), NSWorkspace.shared.open(link)
      else {
        throw problem(L10n.text("无法打开 Codex 对话。请检查桌面应用是否已安装。"))
      }
    case "cursorApp": try await activate("com.todesktop.230313mzl4w4u92")
    case "vscodeApp": try await activate("com.microsoft.VSCode")
    case "dshApp", "openCodeApp":
      let name = t.kind == "dshApp" ? "DeepSeek Harness.app" : "OpenCode.app"
      guard let app = NSWorkspace.shared.runningApplications.first(where: {
        $0.bundleURL?.lastPathComponent.caseInsensitiveCompare(name) == .orderedSame
      }), let bundle = app.bundleIdentifier else {
        throw problem(L10n.text("本机未找到目标应用。"))
      }
      try await activate(bundle)
    case "t3App", "t3Thread":
      var link = URLComponents()
      link.scheme = "t3code"
      link.host = t.kind == "t3App" ? "app" : "threads"
      if t.kind == "t3Thread" {
        let valid = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-.:"))
        guard [t.workspace, t.value].allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".."
          && $0.rangeOfCharacter(from: valid.inverted) == nil }) else {
          throw problem(L10n.text("尚未定位这个会话。"))
        }
        link.path = "/\(t.workspace)/\(t.value)"
      }
      guard let url = link.url, NSWorkspace.shared.open(url) else {
        throw problem(L10n.text("本机未找到目标应用。"))
      }
    case "cmuxNotice":
      let candidates = [
        "/Applications/cmux.app/Contents/Resources/bin/cmux", "/opt/homebrew/bin/cmux",
        "/usr/local/bin/cmux",
      ]
      guard
        let cli = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) })
      else { throw problem(L10n.text("未找到 cmux CLI。")) }
      _ = try await Task.detached {
        try Bridge.run(cli, ["open-notification", "--id", t.value])
      }.value
      try await activate("com.cmuxterm.app")
    case "iterm", "cmux":
      let name = t.kind == "iterm" ? "focus-iterm" : "focus-cmux"
      guard let script = Bundle.main.url(forResource: name, withExtension: "applescript") else {
        throw problem(L10n.text("缺少终端定位脚本。"))
      }
      _ = try await Task.detached {
        try Bridge.run("/usr/bin/osascript", [script.path, t.value])
      }.value
      try await activate(t.kind == "iterm" ? "com.googlecode.iterm2" : "com.cmuxterm.app")
    case "terminal", "terminalApp", "ghostty", "ghosttyApp", "wezterm", "weztermApp", "kitty", "kittyApp":
      try await TerminalNavigation.open(t)
    case "warp": try await activate("dev.warp.Warp-Stable")
    case "cmuxApp": try await activate("com.cmuxterm.app")
    case "antigravity": try await activate("com.google.antigravity")
    default: throw problem(L10n.text("尚未定位这个会话。"))
    }
  }
  func activate(_ bundle: String) async throws {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else {
      throw problem(L10n.text("本机未找到目标应用。"))
    }
    _ = try await NSWorkspace.shared.openApplication(
      at: url, configuration: NSWorkspace.OpenConfiguration())
  }
  func problem(_ message: String) -> NSError {
    NSError(domain: "FocalWisp", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
  }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    switch updates.installation {
    case .verifying, .restarting: return .terminateCancel
    default: return .terminateNow
    }
  }
  func applicationWillTerminate(_ notification: Notification) {
    installation?.cancel()
    updates.stop()
    quickTransition?.cancel()
    store.stop()
  }
}

MainActor.assumeIsolated {
  AppMigration.migratePreferences()
  let app = NSApplication.shared
  let controller = Controller()
  app.delegate = controller
  withExtendedLifetime(controller) { app.run() }
}
