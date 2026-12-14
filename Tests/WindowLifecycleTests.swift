import AppKit

private final class TestStatusButton: NSButton {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@main
struct WindowLifecycleTests {
  @MainActor static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
      await runTests()
      app.stop(nil)
      let wake = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
        subtype: 0, data1: 0, data2: 0)!
      app.postEvent(wake, atStart: true)
    }
    app.run()
  }

  @MainActor static func checkPythonDependencyRecovery() async {
    let previous = ProcessInfo.processInfo.environment["FOCALWISP_PYTHON"]
    let domain = "focalwisp-runtime-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: domain)!
    let store = Store(defaults: defaults, now: 0)
    defer {
      store.stop()
      defaults.removePersistentDomain(forName: domain)
      if let previous { setenv("FOCALWISP_PYTHON", previous, 1) }
      else { unsetenv("FOCALWISP_PYTHON") }
    }
    setenv("FOCALWISP_PYTHON", "/nonexistent/focalwisp-python", 1)
    store.watch()
    for _ in 0..<40 where !store.issue.contains("brew install python") {
      try? await Task.sleep(nanoseconds: 50_000_000)
    }
    precondition(store.issue.contains("brew install python"), "缺少 Python 时应显示安装指引")
    precondition(!store.loaded)
    unsetenv("FOCALWISP_PYTHON")
    for _ in 0..<100 where !store.loaded {
      try? await Task.sleep(nanoseconds: 50_000_000)
    }
    precondition(store.loaded && store.issue.isEmpty, "Python 恢复后应自动重新采集")
    print("Python 缺失提示和自动恢复回归通过")
  }

  @MainActor static func checkUpdatePrompt(_ controller: Controller) async {
    let update = ReleaseDownload(tag: "v0.2.0", newerThan: "0.1.4")!
    var installs: [ReleaseDownload] = []
    let original = controller.prepareUpdate
    controller.prepareUpdate = { checker, release in
      precondition(checker.installation == .downloading)
      installs.append(release)
      throw CancellationError()
    }
    defer {
      controller.prepareUpdate = original
      controller.settings.close()
    }
    controller.openSettings()
    for response in [NSApplication.ModalResponse.alertSecondButtonReturn, .alertFirstButtonReturn] {
      precondition(controller.settings.isVisible)
      controller.updates.offer?(update)
      for _ in 0..<100 where controller.settings.attachedSheet == nil {
        try? await Task.sleep(nanoseconds: 20_000_000)
      }
      guard let sheet = controller.settings.attachedSheet else { preconditionFailure("Missing update prompt") }
      precondition(!controller.handleEscape() && controller.settings.isVisible)
      controller.settings.endSheet(sheet, returnCode: response)
      for _ in 0..<100 where controller.settings.attachedSheet != nil {
        try? await Task.sleep(nanoseconds: 20_000_000)
      }
      if response == .alertFirstButtonReturn {
        for _ in 0..<100 where installs.isEmpty { try? await Task.sleep(nanoseconds: 20_000_000) }
      }
      precondition(installs == (response == .alertFirstButtonReturn ? [update] : []))
    }
    precondition(controller.updates.installation == nil && controller.settings.attachedSheet == nil)
    print("Only Update and Restart starts installation, and cancellation restores Settings")
  }

  @MainActor static func checkSettingsAboveDashboard(_ controller: Controller) async {
    controller.openDashboard()
    try? await Task.sleep(nanoseconds: 120_000_000)
    precondition(controller.dashboard.isVisible)
    controller.openSettings()
    try? await Task.sleep(nanoseconds: 120_000_000)
    precondition(controller.settings.isVisible && controller.dashboard.isVisible)
    precondition(controller.settings.level == controller.dashboard.level,
                 "设置窗口必须与会话中心处于同一层级，否则会被压在下面")
    let ordered = NSApp.orderedWindows
    guard let settingsIndex = ordered.firstIndex(of: controller.settings),
      let dashboardIndex = ordered.firstIndex(of: controller.dashboard)
    else { preconditionFailure("设置与会话中心都应在窗口列表中") }
    precondition(settingsIndex < dashboardIndex, "从会话中心打开设置时，设置窗口应位于其上方")
    controller.settings.close()
    controller.dashboard.close()
    try? await Task.sleep(nanoseconds: 120_000_000)
    print("设置窗口层级回归通过")
  }

  @MainActor static func runTests() async {
    let domain = Bundle.main.bundleIdentifier!
    UserDefaults.standard.removePersistentDomain(forName: domain)
    UserDefaults.standard.set(false, forKey: "automaticallyCheckUpdates")
    UserDefaults.standard.set("0.2.0", forKey: "availableReleaseTag")
    defer { UserDefaults.standard.removePersistentDomain(forName: domain) }
    let app = NSApplication.shared
    await checkPythonDependencyRecovery()
    let controller = Controller()
    controller.windowState.showMenuBar = false
    controller.windowState.showOrb = true
    controller.applicationDidFinishLaunching(
      Notification(name: NSApplication.didFinishLaunchingNotification))
    controller.store.stop()
    // External clicks must not race synthetic events in this test process.
    if let monitor = controller.globalClick {
      NSEvent.removeMonitor(monitor)
      controller.globalClick = nil
    }
    defer {
      controller.orb.orderOut(nil)
      controller.quick.orderOut(nil)
      controller.settings.orderOut(nil)
      controller.closeMenuPanel()
    }
    await checkUpdatePrompt(controller)
    await checkSettingsAboveDashboard(controller)
    precondition(controller.quick.delegate === controller)
    let preferred = NSSize(width: 580, height: 500)
    controller.quick.setContentSize(preferred)
    precondition(controller.quickSize == preferred)
    for screen in NSScreen.screens {
      let bounds = screen.visibleFrame
      let frame = NSRect(x: bounds.minX + 12.35, y: bounds.minY + 10.65, width: 340, height: 320)
      controller.positionQuick(frame, on: screen)
      let pixels = screen.convertRectToBacking(controller.quick.frame)
      for edge in [pixels.minX, pixels.minY, pixels.maxX, pixels.maxY] {
        precondition(abs(edge - edge.rounded()) < 0.001, "速览面板边缘应对齐目标屏幕的像素")
      }
      precondition(abs(controller.quick.frame.minX - frame.minX) <= 1 / screen.backingScaleFactor)
    }
    precondition(controller.quickSize == preferred, "适配小屏不能覆盖手动尺寸")
    controller.position()
    precondition(controller.quick.frame.size == preferred)
    precondition(NSSizeFromString(UserDefaults.standard.string(forKey: "quickSize")!) == preferred)

    controller.openQuick()
    try? await Task.sleep(nanoseconds: 360_000_000)
    func dragArea(in view: NSView) -> WindowDragView? {
      if let drag = view as? WindowDragView { return drag }
      return view.subviews.lazy.compactMap { dragArea(in: $0) }.first
    }
    func hit(_ drag: WindowDragView, _ point: CGPoint) -> NSView? {
      let content = drag.window!.contentView!
      return content.hitTest(drag.convert(point, to: content.superview))
    }
    func checkQuickDragRegions() {
      let drag = dragArea(in: controller.quick.contentView!)!
      let bounds = drag.bounds
      for point in [
        CGPoint(x: bounds.midX, y: 6), CGPoint(x: 6, y: bounds.midY),
        CGPoint(x: bounds.maxX - 6, y: bounds.midY), CGPoint(x: bounds.midX, y: bounds.maxY - 6),
        CGPoint(x: bounds.midX, y: 50), CGPoint(x: bounds.midX, y: 62),
        CGPoint(x: bounds.midX, y: bounds.maxY - 20),
      ] {
        let target = hit(drag, point)
        precondition(drag.canDrag(at: point) && target !== drag,
                     "顶部、统计栏、两侧和底部空白必须可拖动：\(point)，实际命中：\(String(describing: target))")
      }
      precondition(!drag.canDrag(at: CGPoint(x: bounds.midX, y: bounds.midY)),
                   "内容展示区不能被拖动层覆盖")
      precondition(!drag.canDrag(at: CGPoint(x: bounds.maxX - 30, y: 30)),
                   "标题栏按钮不能被拖动层覆盖")
      for rect in drag.excludedRects where bounds.contains(CGPoint(x: rect.midX, y: rect.midY)) {
        precondition(!drag.canDrag(at: CGPoint(x: rect.midX, y: rect.midY)))
      }
      for point in [CGPoint(x: 8, y: 8), CGPoint(x: bounds.maxX - 8, y: 8),
                    CGPoint(x: 8, y: bounds.maxY - 8), CGPoint(x: bounds.maxX - 8, y: bounds.maxY - 8)] {
        precondition(hit(drag, point) is ResizeCornerView, "四角缩放必须优先于背景拖动：\(point)")
      }
    }
    let drag = dragArea(in: controller.quick.contentView!)!
    precondition(drag.bounds.size == preferred, "拖动层应覆盖整个面板")
    checkQuickDragRegions()
    let area = NSScreen.main!.visibleFrame
    controller.quick.setFrameOrigin(CGPoint(x: area.midX - preferred.width / 2, y: area.midY - preferred.height / 2))
    let panelOrigin = controller.quick.frame.origin
    let panelStart = controller.quick.convertPoint(toScreen: drag.convert(CGPoint(x: drag.bounds.midX, y: 6), to: nil))
    func panelMouse(_ type: NSEvent.EventType, _ point: CGPoint) {
      let event = NSEvent.mouseEvent(
        with: type, location: controller.quick.convertPoint(fromScreen: point), modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: controller.quick.windowNumber,
        context: nil, eventNumber: 1, clickCount: 1, pressure: 0.5)!
      app.sendEvent(event)
    }
    panelMouse(.leftMouseDown, panelStart)
    let panelEnd = CGPoint(x: panelStart.x + 44, y: panelStart.y - 40)
    panelMouse(.leftMouseDragged, panelEnd)
    panelMouse(.leftMouseUp, panelEnd)
    precondition(abs(controller.quick.frame.minX - panelOrigin.x - 44) < 0.01)
    precondition(abs(controller.quick.frame.minY - panelOrigin.y + 40) < 0.01)
    for point in [CGPoint(x: 6, y: drag.bounds.midY), CGPoint(x: drag.bounds.maxX - 6, y: drag.bounds.midY),
                  CGPoint(x: drag.bounds.midX, y: 62), CGPoint(x: drag.bounds.midX, y: drag.bounds.maxY - 20)] {
      precondition(drag.canDrag(at: point))
      let origin = controller.quick.frame.origin
      let start = controller.quick.convertPoint(toScreen: drag.convert(point, to: nil))
      let end = CGPoint(x: start.x - 8, y: start.y + 8)
      panelMouse(.leftMouseDown, start)
      panelMouse(.leftMouseDragged, end)
      panelMouse(.leftMouseUp, end)
      precondition(abs(controller.quick.frame.minX - origin.x + 8) < 0.01)
      precondition(abs(controller.quick.frame.minY - origin.y - 8) < 0.01)
    }
    let movedFrame = controller.quick.frame
    precondition(controller.quickSize == preferred && controller.quickPlacement != nil)
    let savedPlacement = try! JSONDecoder().decode(OrbPlacement.self, from: UserDefaults.standard.data(forKey: "quickPlacement")!)
    precondition(savedPlacement == controller.quickPlacement)
    controller.position()
    precondition(controller.quick.frame == movedFrame, "重新定位应保留拖动后的面板位置")
    controller.openDashboard()
    try? await Task.sleep(nanoseconds: 200_000_000)
    precondition(controller.dashboard.isVisible && !controller.dashboard.styleMask.contains(.fullScreen))
    precondition(area.contains(controller.dashboard.frame) && !controller.quick.isVisible)
    let dashboardDrag = dragArea(in: controller.dashboard.contentView!)!
    precondition(dashboardDrag.canDrag(at: CGPoint(x: dashboardDrag.bounds.midX, y: 6)))
    precondition(dashboardDrag.canDrag(at: CGPoint(x: 8, y: 100)),
                 "放大面板搜索栏外侧空白应可拖动")
    precondition(!dashboardDrag.canDrag(at: CGPoint(x: dashboardDrag.bounds.midX, y: dashboardDrag.bounds.midY)))
    precondition(dashboardDrag.excludedRects.count >= 10, "输入框、菜单、筛选和工具按钮都需保留交互")
    for rect in dashboardDrag.excludedRects {
      precondition(!dashboardDrag.canDrag(at: CGPoint(x: rect.midX, y: rect.midY)))
    }
    controller.openQuick()
    try? await Task.sleep(nanoseconds: 360_000_000)
    precondition(!controller.dashboard.isVisible && controller.quick.isVisible)
    precondition(controller.quick.frame == movedFrame, "缩小面板应恢复速览的位置和尺寸")
    controller.collapse()
    try? await Task.sleep(nanoseconds: 300_000_000)

    let store = controller.store
    func feed(_ phase: Phase, _ stamp: Double) {
      let session = Session(
        id: "one", agent: "Test", project: "", title: "Test", state: phase, detail: "",
        target: Target(kind: "unknown", value: "", workspace: ""),
        updated: stamp, since: stamp, history: [])
      store.accept(Feed(sessions: [session], claude: false, codex: false, issues: []))
    }
    feed(.running, 1)
    feed(.done, 2)
    precondition(store.unreadCompletions == 1)
    controller.openSettings()
    precondition(store.unreadCompletions == 1, "直接打开设置应保留未读")
    controller.settings.close()
    controller.openQuick()
    controller.openSettings()
    precondition(store.unreadCompletions == 1, "查看速览后进入设置仍需保留未读")
    controller.openQuick()
    controller.collapse()
    precondition(store.unreadCompletions == 1, "收起速览不能批量确认已读")
    controller.openQuick()
    feed(.done, 3)
    precondition(store.unreadCompletions == 1, "速览可见时完成的新任务仍需提醒")
    controller.collapse()
    controller.settings.close()
    controller.quick.orderOut(nil)
    controller.orb.orderOut(nil)
    controller.dashboard.setFrameOrigin(NSPoint(x: -16000, y: -16000))
    controller.dashboard.orderBack(nil)
    try? await Task.sleep(nanoseconds: 50_000_000)
    precondition(controller.dashboard.isVisible)
    controller.dashboard.close()
    try? await Task.sleep(nanoseconds: 50_000_000)
    precondition(!controller.dashboard.isVisible && controller.orb.isVisible, "关闭会话中心必须恢复入口")
    precondition(store.unreadCompletions == 1, "关闭会话中心也不能确认已读")
    controller.openQuick()
    try? await Task.sleep(nanoseconds: 50_000_000)
    precondition(controller.quickPresented && controller.quickMotion.expanded)
    controller.collapse()
    try? await Task.sleep(nanoseconds: 50_000_000)
    controller.openQuick()
    for _ in 0..<40 {
      if controller.quickTransition == nil { break }
      try? await Task.sleep(nanoseconds: 50_000_000)
    }
    precondition(
      controller.quick.isVisible && controller.quickPresented && controller.quickMotion.expanded,
      "收起过程中重新展开，应保留最后一次打开状态")
    precondition(!controller.orb.isVisible, "重新展开速览后，浮球应隐藏")
    precondition(store.unreadCompletions == 1, "重新展开速览不能改变未查看计数")
    controller.collapse()
    try? await Task.sleep(nanoseconds: 300_000_000)
    precondition(
      !controller.quick.isVisible && controller.orb.isVisible
        && controller.orbMotion.visibility == 1)
    controller.openQuick()
    controller.openSettings()
    try? await Task.sleep(nanoseconds: 360_000_000)
    precondition(
      !controller.quick.isVisible && !controller.quickPresented && controller.settings.isVisible)
    controller.settings.close()
    controller.openQuick()
    controller.openDashboard(connections: true)
    try? await Task.sleep(nanoseconds: 360_000_000)
    precondition(
      !controller.quick.isVisible && controller.dashboard.isVisible && !controller.orb.isVisible)
    controller.windowState.connections = false
    controller.dashboard.close()
    try? await Task.sleep(nanoseconds: 120_000_000)
    precondition(controller.orb.isVisible && store.unreadCompletions == 1)

    let button = controller.orb.contentView!.subviews.compactMap { $0 as? OrbButton }.first!
    let hoverEvent = NSEvent.enterExitEvent(
      with: .mouseEntered, location: .zero, modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: controller.orb.windowNumber,
      context: nil, eventNumber: 1, trackingNumber: 0, userData: nil)!
    button.mouseEntered(with: hoverEvent)
    precondition(controller.orbMotion.reflectionInterval == 1.0 / 60)
    button.mouseExited(with: hoverEvent)
    try? await Task.sleep(nanoseconds: 750_000_000)
    precondition(controller.orbMotion.reflectionInterval == 1.0 / 6)
    let screen = NSScreen.main!.visibleFrame
    let origin = CGPoint(x: screen.midX - 140, y: screen.midY)
    controller.orb.setFrameOrigin(origin)
    let grip = CGPoint(x: 13, y: 31)
    let start = CGPoint(x: origin.x + grip.x, y: origin.y + grip.y)
    func mouse(_ kind: NSEvent.EventType, _ point: CGPoint) {
      let event = NSEvent.mouseEvent(
        with: kind, location: controller.orb.convertPoint(fromScreen: point), modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: controller.orb.windowNumber,
        context: nil, eventNumber: 1, clickCount: 1, pressure: 0.5)!
      switch kind {
      case .leftMouseDown: button.mouseDown(with: event)
      case .leftMouseDragged: button.mouseDragged(with: event)
      default: button.mouseUp(with: event)
      }
    }
    mouse(.leftMouseDown, start)
    precondition(controller.orbMotion.contact == 1)
    let end = CGPoint(x: start.x + 87, y: start.y - 54)
    mouse(.leftMouseDragged, end)
    mouse(.leftMouseUp, end)
    precondition(controller.quickPlacement == nil, "拖动悬浮球后下次展开应重新跟随悬浮球")
    let expected = CGPoint(x: origin.x + 87, y: origin.y - 54)
    precondition(
      hypot(controller.orb.frame.minX - expected.x, controller.orb.frame.minY - expected.y) < 0.01)
    precondition(
      !controller.quickPresented && controller.orbMotion.scale == CGSize(width: 1, height: 1))
    mouse(.leftMouseDown, end)
    mouse(.leftMouseUp, CGPoint(x: end.x + 1, y: end.y))
    try? await Task.sleep(nanoseconds: 360_000_000)
    precondition(controller.quickPresented && controller.quick.isVisible, "轻点展开不能被识别成拖动")
    controller.collapse()
    try? await Task.sleep(nanoseconds: 300_000_000)
    precondition(controller.orb.isVisible && store.unreadCompletions == 1)
    controller.windowState.language = .english
    try? await Task.sleep(nanoseconds: 150_000_000)
    precondition(AppLanguage.current == .english && WindowState().language == .english)
    precondition(controller.settings.title == "FocalWisp Settings")
    precondition(controller.menu.items.map(\.title).contains("Quit FocalWisp"))
    precondition(
      controller.menu.items.first(where: { $0.keyEquivalent == "q" })?.title == "Quit FocalWisp")
    precondition(Phase.done.displayLabel(unread: true) == "Done · Unread")
    precondition(age(1, now: Date(timeIntervalSince1970: 121)) == "2 min")
    precondition(L10n.generated("本轮已结束") == "Round completed")
    precondition(L10n.generated("审批 · echo '你好'") == "Approval · echo '你好'")
    precondition(L10n.generated("cmux · 通知接口仅允许 cmux 内进程访问").contains("only accepts"))
    precondition(L10n.generated("诊断用户原始问题") == "诊断用户原始问题")
    precondition(L10n.generated("/Applications/FocalWisp.app/Contents/Resources/focus-cmux.applescript:314:330: execution error: cmux 中已找不到原分屏。 (-2700)") ==
      L10n.text("cmux 中已找不到原分屏。"))
    precondition(
      L10n.generated("已写入 Claude Code 的本地 hooks。新会话会加载配置；如客户端提示信任，请检查后确认。").hasPrefix(
        "Hooks configured for Claude Code."))
    precondition(store.unreadCompletions == 1)
    precondition(controller.orb.contentView!.subviews.contains { $0 is OrbButton })
    controller.windowState.language = .chinese
    try? await Task.sleep(nanoseconds: 150_000_000)
    precondition(controller.settings.title == "FocalWisp 设置" && store.unreadCompletions == 1)
    precondition(L10n.generated("Round completed") == "本轮已结束")

    let overflow = (1...14).map { index in
      Session(
        id: "scroll-\(index)", agent: "Codex", project: "/tmp/demo", title: "Task \(index)",
        state: .done, detail: "",
        target: Target(kind: "unknown", value: "", workspace: ""),
        updated: Double(100 + index), since: Double(100 + index), history: [])
    }
    store.accept(Feed(sessions: overflow, claude: true, codex: true, issues: []))
    controller.windowState.theme = .dark
    controller.applyPreferences()
    controller.openQuick()
    try? await Task.sleep(nanoseconds: 360_000_000)
    func scrollView(in view: NSView) -> NSScrollView? {
      if let scroll = view as? NSScrollView { return scroll }
      return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }
    let quickScroll = scrollView(in: controller.quick.contentView!)!
    checkQuickDragRegions()
    controller.quick.setContentSize(NSSize(width: 640, height: 560))
    try? await Task.sleep(nanoseconds: 150_000_000)
    checkQuickDragRegions()
    controller.quick.setContentSize(preferred)
    try? await Task.sleep(nanoseconds: 150_000_000)
    precondition(quickScroll.scrollerStyle == .overlay, "速览面板应始终使用 overlay 滚动条")
    precondition(quickScroll.scrollerKnobStyle == .light, "深色模式速览面板应使用浅色滚动滑块")
    precondition(
      abs(quickScroll.contentView.frame.width - quickScroll.frame.width) < 1,
      "overlay 滚动条不应占用传统滚动条轨道宽度")
    controller.windowState.theme = .light
    controller.applyPreferences()
    try? await Task.sleep(nanoseconds: 150_000_000)
    precondition(quickScroll.scrollerStyle == .overlay, "切换浅色后仍应保持 overlay 滚动条")
    precondition(quickScroll.scrollerKnobStyle == .dark, "浅色模式速览面板应使用深色滚动滑块")
    controller.collapse()
    try? await Task.sleep(nanoseconds: 300_000_000)
    controller.windowState.theme = .system
    controller.applyPreferences()

    precondition(!controller.windowState.liquidGlassEnabled)
    controller.windowState.theme = .light
    controller.windowState.liquidGlassEnabled = true
    controller.applyPreferences()
    precondition(controller.windowState.theme == .light)
    controller.windowState.theme = .dark
    controller.applyPreferences()
    precondition(controller.windowState.liquidGlassEnabled && WindowState().liquidGlassEnabled,
                 "玻璃偏好必须独立于主题并持久化")
    precondition(controller.windowState.usesLiquidGlass == LiquidGlassSupport.available)
    controller.openSettings()
    try? await Task.sleep(nanoseconds: 250_000_000)
    precondition(controller.settings.contentView!.frame.height == SettingsView.height)
    func capturePreview(_ window: NSWindow, name: String, composited: Bool = false) {
      guard let directory = ProcessInfo.processInfo.environment["FOCALWISP_UI_PREVIEW_DIR"] else { return }
      try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
      let capture = Process()
      capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
      let output = directory + "/" + name + ".png"
      if composited, let primary = NSScreen.screens.first {
        let frame = window.frame
        let rect = [frame.minX, primary.frame.maxY - frame.maxY, frame.width, frame.height]
          .map { String(Int($0.rounded())) }.joined(separator: ",")
        capture.arguments = ["-x", "-R", rect, output]
      } else {
        capture.arguments = ["-x", "-o", "-l", String(window.windowNumber), output]
      }
      do {
        try capture.run()
        capture.waitUntilExit()
      } catch { print("UI preview unavailable: " + error.localizedDescription) }
    }
    capturePreview(controller.settings, name: "settings")
    controller.updates.installation = .downloading
    precondition(controller.applicationShouldTerminate(NSApp) == .terminateNow)
    try? await Task.sleep(nanoseconds: 150_000_000)
    capturePreview(controller.settings, name: "settings-downloading")
    controller.updates.installation = .restarting
    precondition(controller.applicationShouldTerminate(NSApp) == .terminateCancel)
    controller.updates.installation = nil
    controller.settings.close()
    for session in store.sessions { store.markViewed(session) }
    let stamp = Date().timeIntervalSince1970
    let important = [Phase.input, .approval, .done, .running].enumerated().map { index, phase in
      Session(id: "menu-" + String(index), agent: index == 1 ? "Antigravity" : "Codex",
        project: ["/work/focalwisp", "/work/das-ai-agent", "/work/fe-mws-das", "/work/inspection"][index],
        title: ["确认菜单栏弹层的展示内容", "审批本地构建命令", "项目名称展示优化已完成", "正在检查窗口交互"][index],
        state: phase, detail: "", target: Target(kind: "codex", value: "menu-" + String(index), workspace: ""),
        updated: stamp + Double(index), since: stamp + Double(index), history: [])
    }
    store.accept(Feed(sessions: important, claude: true, codex: true, issues: []))
    controller.windowState.showMenuBar = true
    controller.applyPreferences()
    try? await Task.sleep(nanoseconds: 200_000_000)
    while let event = app.nextEvent(matching: .any, until: Date(), inMode: .default, dequeue: true) {
      app.sendEvent(event)
    }
    let anchorWindow = NSWindow(
      contentRect: NSRect(x: area.maxX - 60, y: area.maxY - 28, width: 38, height: 28),
      styleMask: .borderless, backing: .buffered, defer: false)
    anchorWindow.isReleasedWhenClosed = false
    anchorWindow.level = .statusBar
    let anchorButton = TestStatusButton(frame: NSRect(x: 0, y: 0, width: 38, height: 28))
    anchorButton.isBordered = false
    anchorButton.target = controller
    anchorButton.action = #selector(Controller.statusClick)
    anchorButton.image = NSImage(systemSymbolName: "wind", accessibilityDescription: nil)
    anchorWindow.contentView!.addSubview(anchorButton)
    anchorWindow.orderFront(nil)
    defer { anchorWindow.orderOut(nil) }
    func openMenu() { controller.showMenuPanel(relativeTo: anchorButton) }
    let savedQuickFrame = controller.quick.frame
    let savedQuickSize = controller.quickSize
    let savedQuickPlacement = controller.quickPlacement
    let unreadBeforeMenu = store.unreadCompletions
    openMenu()
    try? await Task.sleep(nanoseconds: 150_000_000)
    precondition(controller.menuPanel.isVisible && !controller.quick.isVisible && !controller.quickPresented,
                 "菜单栏弹层应独立显示，不能复用速览")
    precondition(controller.menuPanel.frame.size == Controller.menuPanelSize)
    precondition(controller.menuPanel.styleMask.contains(.nonactivatingPanel))
    precondition(!controller.menuPanel.styleMask.contains(.resizable) && !controller.menuPanel.isMovable)
    precondition(dragArea(in: controller.menuPanel.contentView!) == nil)
    precondition(scrollView(in: controller.menuPanel.contentView!) == nil, "菜单栏弹层只展示重点，不嵌套完整列表")
    precondition(controller.quick.frame == savedQuickFrame && controller.quickSize == savedQuickSize)
    precondition(controller.quickPlacement == savedQuickPlacement && store.unreadCompletions == unreadBeforeMenu)
    let statusButton = anchorButton
    capturePreview(controller.menuPanel, name: "menu-initial")
    let anchorFrame = anchorWindow.convertToScreen(statusButton.convert(statusButton.bounds, to: nil))
    precondition(controller.menuPanel.frame == OrbPlacement.panelFrame(below: anchorFrame,
      size: Controller.menuPanelSize, in: anchorWindow.screen!.visibleFrame))
    controller.handleClickOutside(window: controller.menuPanel)
    precondition(controller.menuPanel.isVisible)
    controller.handleClickOutside(window: nil)
    precondition(!controller.menuPanel.isVisible)
    openMenu()
    precondition(controller.menuPanel.isVisible)
    precondition(controller.handleEscape() && !controller.menuPanel.isVisible)
    for _ in 0..<3 {
      openMenu()
      let point = anchorButton.convert(CGPoint(x: 19, y: 14), to: nil)
      controller.handleClickOutside(window: nil, screenPoint: anchorWindow.convertPoint(toScreen: point))
      precondition(controller.menuPanel.isVisible)
      let up = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: anchorWindow.windowNumber,
        context: nil, eventNumber: 2, clickCount: 1, pressure: 0)!
      let down = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: anchorWindow.windowNumber,
        context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
      app.postEvent(up, atStart: true)
      app.sendEvent(down)
      try? await Task.sleep(nanoseconds: 100_000_000)
      precondition(!controller.menuPanel.isVisible, "重复点击菜单栏入口必须收起，不能重新打开")
    }
    controller.openQuick()
    try? await Task.sleep(nanoseconds: 360_000_000)
    openMenu()
    precondition(controller.menuPanel.isVisible && !controller.quick.isVisible && !controller.quickPresented)
    controller.openQuick()
    try? await Task.sleep(nanoseconds: 360_000_000)
    precondition(!controller.menuPanel.isVisible && controller.quick.isVisible)
    precondition(controller.quick.frame == savedQuickFrame && controller.quickSize == savedQuickSize)
    checkQuickDragRegions()
    controller.quick.setContentSize(NSSize(width: 340, height: preferred.height))
    try? await Task.sleep(nanoseconds: 150_000_000)
    capturePreview(controller.quick, name: "quick-narrow")
    controller.quick.setContentSize(preferred)
    try? await Task.sleep(nanoseconds: 150_000_000)
    func clickQuickButton(at center: CGPoint) {
      let overlay = dragArea(in: controller.quick.contentView!)!
      precondition(!overlay.canDrag(at: center))
      let point = controller.quick.convertPoint(toScreen: overlay.convert(center, to: nil))
      panelMouse(.leftMouseDown, point)
      panelMouse(.leftMouseUp, point)
    }
    clickQuickButton(at: CGPoint(x: preferred.width - 64, y: 109))
    try? await Task.sleep(nanoseconds: 150_000_000)
    precondition(store.waiting == 0 && store.unreadCompletions == unreadBeforeMenu && store.runningCount == 1)
    capturePreview(controller.quick, name: "quick-attention-read")
    clickQuickButton(at: CGPoint(x: preferred.width - 108, y: preferred.height - 22))
    try? await Task.sleep(nanoseconds: 150_000_000)
    precondition(store.waiting == 2)
    controller.handleClickOutside(window: nil)
    try? await Task.sleep(nanoseconds: 250_000_000)
    precondition(!controller.quickPresented && !controller.quick.isVisible,
                 "菜单栏弹层关闭后，浮球速览仍应响应外部点击收起")

    if let directory = ProcessInfo.processInfo.environment["FOCALWISP_UI_PREVIEW_DIR"] {
      try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
      let backdrop = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
      backdrop.level = .floating
      backdrop.isReleasedWhenClosed = false
      defer { backdrop.orderOut(nil) }
      for theme in [ThemePreference.dark, .light] {
        for glass in [false, true] {
          controller.windowState.theme = theme
          controller.windowState.liquidGlassEnabled = glass
          controller.applyPreferences()
          openMenu()
          backdrop.backgroundColor = .white
          backdrop.setFrame(controller.menuPanel.frame.insetBy(dx: -24, dy: -24), display: false)
          backdrop.orderFront(nil)
          openMenu()
          try? await Task.sleep(nanoseconds: 350_000_000)
          let name = "menu-" + theme.rawValue + "-" + (glass ? "glass" : "standard")
          capturePreview(controller.menuPanel, name: name, composited: true)
          backdrop.backgroundColor = .black
          try? await Task.sleep(nanoseconds: 200_000_000)
          capturePreview(controller.menuPanel, name: name + "-black", composited: true)
          controller.closeMenuPanel()
          controller.openQuick()
          backdrop.backgroundColor = theme == .dark ? .white : .black
          backdrop.setFrame(controller.quick.frame.insetBy(dx: -24, dy: -24), display: false)
          backdrop.order(.below, relativeTo: controller.quick.windowNumber)
          try? await Task.sleep(nanoseconds: 450_000_000)
          capturePreview(controller.quick,
            name: "quick-" + theme.rawValue + "-" + (glass ? "glass" : "standard"), composited: true)
          controller.dismissQuickImmediately()
        }
      }
    }
    openMenu()
    controller.windowState.showMenuBar = false
    controller.applyPreferences()
    precondition(!controller.menuPanel.isVisible && controller.status == nil)
    precondition(store.unreadCompletions == unreadBeforeMenu)
    controller.windowState.liquidGlassEnabled = false
    controller.windowState.theme = .system
    controller.applyPreferences()
    print("独立菜单栏弹层、重点会话、固定尺寸、关闭行为和玻璃开关隐藏/持久化回归通过")

    print("中英文即时切换、菜单、活动说明和未读保留回归通过")
    print("水珠按压、拖动、开关反转、窗口切换和未读保留回归通过")
    print("悬停帧率切换、面板拖动保存、桌面内放大和缩小回归通过")
    print("深浅色速览面板 overlay 滚动条与滑块配色回归通过")
    print("速览及放大面板空白拖动、内容与控件避让、连续拖动和缩放命中回归通过")
  }
}
