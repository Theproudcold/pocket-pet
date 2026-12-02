import AVFoundation
import Cocoa
import FlutterMacOS
import Security
import UserNotifications

@main
class AppDelegate: FlutterAppDelegate, UNUserNotificationCenterDelegate, NSWindowDelegate {
  private let channelName = "com.pocketpet/native_bridge"
  private let petOverlayChannelName = "com.pocketpet/desktop_pet_overlay"
  private let keychainService = "com.pocketpet.bridge"
  private let keychainTokenAccount = "bridge_bearer_token"
  private let scheduleIdentifierPrefix = "pocketpet.sched."
  private let petOriginXKey = "desktop_pet_origin_x"
  private let petOriginYKey = "desktop_pet_origin_y"

  // 窗口 1：主控制台 / 工作台窗口（运行主 FlutterEngine，持有全部权威状态）
  private weak var mainWindow: NSWindow?
  private weak var flutterViewController: FlutterViewController?
  private var nativeChannel: FlutterMethodChannel?

  // 窗口 2：独立无边框透明自由桌宠窗口（运行副 FlutterEngine，与控制台完全并存）
  private var petWindow: DesktopPetWindow?
  private var petEngine: FlutterEngine?
  private var petViewController: FlutterViewController?
  private var petOverlayChannel: FlutterMethodChannel?
  private var petNativeBridgeChannel: FlutterMethodChannel?
  private var isPetVisible = false
  private var isPetOverlayReady = false
  private var latestOverlayStatePayload: [String: Any]?
  private var pendingTeleportRequest: (anchor: String, arriveOnly: Bool)?

  // macOS 菜单栏状态项
  private var statusItem: NSStatusItem?
  private var toggleWorkbenchMenuItem: NSMenuItem?
  private var togglePetMenuItem: NSMenuItem?
  private var roamingMenuItem: NSMenuItem?
  private var petPinMenuItem: NSMenuItem?
  private var workbenchPinMenuItem: NSMenuItem?

  // 独立窗口行为与外观配置
  private var isWorkbenchAlwaysOnTop = false
  private var isPetAlwaysOnTop = true
  private var followCursorEnabled = true
  private var closeWorkbenchToPet = true
  private var roamingEnabledInMenu = true
  private var petScale: Double = 1.0
  private var savedPetOrigin: NSPoint?
  private var pendingRoute: String?

  // 独立桌宠透明窗：原生像素级穿透热区、30Hz 全局鼠标监控、60Hz 跨屏零抖动拖拽
  private var petHitRects: [CGRect] = []
  private var mouseMonitorTimer: Timer?
  private var dragTimer: Timer?
  private var isDraggingPet = false
  private var isContextMenuOpen = false
  private var dragStartMouse = NSPoint.zero
  private var dragStartOrigin = NSPoint.zero
  private var lastDragMouse = NSPoint.zero
  private var smoothDragVx: Double = 0
  private var smoothDragVy: Double = 0
  private var lastSentDragTilt: Double = 0
  private var lastSentDragVx: Double = 0
  private var lastSentDragVy: Double = 0
  private var lastHoverState = false
  private var lastLookX: Double = 0
  private var lastLookY: Double = 0

  private let speechSynthesizer = AVSpeechSynthesizer()
  private var soundPlayers: [String: AVAudioPlayer] = [:]
  private var lifecycleObservers: [NSObjectProtocol] = []
  private var managedBridgeProcess: Process?
  private let bridgeLaunchQueue = DispatchQueue(label: "com.pocketpet.bridge.launch")
  private let nativeLogQueue = DispatchQueue(label: "com.pocketpet.native-logger")

  override func applicationDidFinishLaunching(_ notification: Notification) {
    loadSavedPetOrigin()
    setupStatusBarItem()
    registerAppLifecycleObservers()
    bridgeLaunchQueue.async { [weak self] in
      _ = self?.syncBundledBridgeToStableRuntime()
    }
    if Bundle.main.bundleIdentifier != nil {
      UNUserNotificationCenter.current().delegate = self
    }
    super.applicationDidFinishLaunching(notification)
  }

  /// 关闭控制台窗口时应用继续常驻菜单栏（若桌宠正在桌面陪伴则完全不受影响）
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  override func applicationShouldHandleReopen(
    _ sender: NSApplication,
    hasVisibleWindows flag: Bool
  ) -> Bool {
    let workbenchVisible = (mainWindow?.isVisible ?? false) && !(mainWindow?.isMiniaturized ?? false)
    if !workbenchVisible || !flag {
      showWorkbenchWindow()
    }
    return true
  }

  override func applicationWillTerminate(_ notification: Notification) {
    unregisterAppLifecycleObservers()
    teardownPetOverlayEngine()
    stopManagedBridgeIfOwned()
    super.applicationWillTerminate(notification)
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  private func registerAppLifecycleObservers() {
    unregisterAppLifecycleObservers()
    let center = NotificationCenter.default
    let names: [Notification.Name] = [
      NSApplication.didBecomeActiveNotification,
      NSApplication.didResignActiveNotification,
      NSApplication.didChangeOcclusionStateNotification,
      NSApplication.didChangeScreenParametersNotification,
    ]
    lifecycleObservers = names.map { name in
      center.addObserver(forName: name, object: NSApp, queue: .main) { [weak self] _ in
        // 延迟一个主队列节拍，确保排在 FlutterAppLifecycleRegistrar 广播之后纠偏，防止可见引擎被误置为 hidden
        DispatchQueue.main.async {
          self?.syncPetEngineLifecycle()
          self?.syncMainEngineLifecycleIfVisible()
        }
      }
    }
  }

  private func unregisterAppLifecycleObservers() {
    let center = NotificationCenter.default
    for observer in lifecycleObservers {
      center.removeObserver(observer)
    }
    lifecycleObservers.removeAll()
  }

  private func pushEngineLifecycleState(_ engine: FlutterEngine, state: String) {
    guard let payload = state.data(using: .utf8) else { return }
    engine.binaryMessenger.send(onChannel: "flutter/lifecycle", message: payload)
  }

  /// 独立桌宠副引擎脱离 NSApp 级生命周期广播，改由桌宠窗口真实可见性唯一驱动，避免延迟创建时内部 _visible 恒为 false 触发永久冻结
  private func syncPetEngineLifecycle() {
    guard let engine = petEngine else { return }
    let visible = isPetVisible && (petWindow?.isVisible ?? false)
    pushEngineLifecycleState(
      engine,
      state: visible ? "AppLifecycleState.resumed" : "AppLifecycleState.hidden"
    )
  }

  /// 兜底修复 Flutter macOS 上游 occlusion 通知缺失导致的偶发主窗口假死（切换空间/重新唤起控制台时刷新 _visible 与生命周期态）
  private func syncMainEngineLifecycleIfVisible() {
    guard let engine = flutterViewController?.engine,
          let win = mainWindow,
          win.isVisible,
          !win.isMiniaturized else {
      return
    }
    if NSApp.occlusionState.contains(.visible) {
      let note = Notification(
        name: NSApplication.didChangeOcclusionStateNotification,
        object: NSApp
      )
      engine.handleDidChangeOcclusionState(note)
    }
    if win.occlusionState.contains(.visible) || NSApp.isActive {
      let targetState = NSApp.isActive
        ? "AppLifecycleState.resumed"
        : "AppLifecycleState.inactive"
      pushEngineLifecycleState(engine, state: targetState)
    }
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if sender === mainWindow {
      // 关闭控制台时，如开启「关闭工作台时化为桌宠」且桌宠尚未放出，则自动放出独立桌宠；
      // 若桌宠已在桌面，则仅隐藏控制台，桌宠不受打扰继续陪伴。
      if closeWorkbenchToPet && !isPetVisible {
        _ = setPetOverlayVisible(true, notifyMain: true)
      }
      hideWorkbenchWindow()
      return false
    }
    if sender === petWindow {
      _ = setPetOverlayVisible(false, notifyMain: true)
      return false
    }
    return true
  }

  func windowDidMove(_ notification: Notification) {
    guard let movedWin = notification.object as? NSWindow,
          movedWin === petWindow,
          isPetVisible,
          !isDraggingPet else {
      return
    }
    savedPetOrigin = movedWin.frame.origin
  }

  func windowDidBecomeKey(_ notification: Notification) {
    guard let win = notification.object as? NSWindow else { return }
    if win === mainWindow {
      syncMainEngineLifecycleIfVisible()
    } else if win === petWindow {
      syncPetEngineLifecycle()
    }
  }

  func windowDidDeminiaturize(_ notification: Notification) {
    guard let win = notification.object as? NSWindow else { return }
    if win === mainWindow {
      syncMainEngineLifecycleIfVisible()
    }
  }

  func windowDidChangeOcclusionState(_ notification: Notification) {
    guard let win = notification.object as? NSWindow else { return }
    if win === mainWindow {
      syncMainEngineLifecycleIfVisible()
    } else if win === petWindow {
      syncPetEngineLifecycle()
    }
  }

  /// 捕获系统打开的 pocketpet:// Deep Link（唤出控制台直达目标页，不关闭自由桌宠）
  override func application(_ application: NSApplication, open urls: [URL]) {
    for url in urls where url.scheme == "pocketpet" {
      let route = url.absoluteString
      showWorkbenchWindow()
      if let channel = nativeChannel {
        channel.invokeMethod("onNotificationTapped", arguments: ["route": route])
      } else {
        pendingRoute = route
      }
    }
  }

  func attachFlutterBridge(window: NSWindow, controller: FlutterViewController) {
    self.mainWindow = window
    self.flutterViewController = controller
    window.delegate = self
    let channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: controller.engine.binaryMessenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handleNativeCall(call: call, result: result)
    }
    self.nativeChannel = channel
    syncStatusBarMenuStates()
  }

  // MARK: - macOS 菜单栏常驻图标与双窗口独立控制菜单

  private func setupStatusBarItem() {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    if let button = item.button {
      if #available(macOS 11.0, *),
         let img = NSImage(systemSymbolName: "bird.fill", accessibilityDescription: "Pocket Pet") {
        img.isTemplate = true
        button.image = img
      } else {
        button.title = "釉"
      }
      button.toolTip = "Pocket Pet · 釉丸桌面伴侣"
    }

    let menu = NSMenu()

    let toggleWorkbenchItem = NSMenuItem(
      title: "显示 / 隐藏控制台工作台",
      action: #selector(handleMenuToggleWorkbench),
      keyEquivalent: "p"
    )
    toggleWorkbenchItem.target = self
    self.toggleWorkbenchMenuItem = toggleWorkbenchItem
    menu.addItem(toggleWorkbenchItem)

    let togglePetItem = NSMenuItem(
      title: "显示桌面自由桌宠",
      action: #selector(handleMenuTogglePetOverlay),
      keyEquivalent: "m"
    )
    togglePetItem.target = self
    self.togglePetMenuItem = togglePetItem
    menu.addItem(togglePetItem)

    let roamItem = NSMenuItem(
      title: "桌宠自主漫步",
      action: #selector(handleMenuToggleRoaming),
      keyEquivalent: ""
    )
    roamItem.target = self
    roamItem.state = roamingEnabledInMenu ? .on : .off
    self.roamingMenuItem = roamItem
    menu.addItem(roamItem)

    let petPinItem = NSMenuItem(
      title: "桌宠始终置顶",
      action: #selector(handleMenuTogglePetAlwaysOnTop),
      keyEquivalent: "t"
    )
    petPinItem.target = self
    petPinItem.state = isPetAlwaysOnTop ? .on : .off
    self.petPinMenuItem = petPinItem
    menu.addItem(petPinItem)

    let workbenchPinItem = NSMenuItem(
      title: "控制台窗口置顶",
      action: #selector(handleMenuToggleWorkbenchAlwaysOnTop),
      keyEquivalent: ""
    )
    workbenchPinItem.target = self
    workbenchPinItem.state = isWorkbenchAlwaysOnTop ? .on : .off
    self.workbenchPinMenuItem = workbenchPinItem
    menu.addItem(workbenchPinItem)

    let summonItem = NSMenuItem(
      title: "唤回桌宠到当前屏幕右下角",
      action: #selector(handleMenuSummonPetHome),
      keyEquivalent: "0"
    )
    summonItem.target = self
    menu.addItem(summonItem)

    menu.addItem(NSMenuItem.separator())

    let quickFeedItem = NSMenuItem(
      title: "快速喂食釉丸",
      action: #selector(handleMenuQuickFeed),
      keyEquivalent: ""
    )
    quickFeedItem.target = self
    menu.addItem(quickFeedItem)

    let inboxItem = NSMenuItem(
      title: "打开决策信箱",
      action: #selector(handleMenuOpenInbox),
      keyEquivalent: "i"
    )
    inboxItem.target = self
    menu.addItem(inboxItem)

    let consoleItem = NSMenuItem(
      title: "打开连接器 Web 控制中心",
      action: #selector(handleMenuOpenConsole),
      keyEquivalent: "k"
    )
    consoleItem.target = self
    menu.addItem(consoleItem)

    let settingsItem = NSMenuItem(
      title: "桌面连接器与设置",
      action: #selector(handleMenuOpenSettings),
      keyEquivalent: ","
    )
    settingsItem.target = self
    menu.addItem(settingsItem)

    menu.addItem(NSMenuItem.separator())

    let quitItem = NSMenuItem(
      title: "退出 Pocket Pet",
      action: #selector(handleMenuQuit),
      keyEquivalent: "q"
    )
    quitItem.target = self
    menu.addItem(quitItem)

    item.menu = menu
    self.statusItem = item
    syncStatusBarMenuStates()
  }

  private func syncStatusBarMenuStates() {
    let workbenchOpen = (mainWindow?.isVisible ?? false) && !(mainWindow?.isMiniaturized ?? false)
    toggleWorkbenchMenuItem?.title = workbenchOpen ? "隐藏控制台工作台" : "打开控制台工作台"
    toggleWorkbenchMenuItem?.state = workbenchOpen ? .on : .off
    togglePetMenuItem?.title = isPetVisible ? "收起桌面自由桌宠" : "放出桌面自由桌宠"
    togglePetMenuItem?.state = isPetVisible ? .on : .off
    roamingMenuItem?.state = roamingEnabledInMenu ? .on : .off
    petPinMenuItem?.state = isPetAlwaysOnTop ? .on : .off
    workbenchPinMenuItem?.state = isWorkbenchAlwaysOnTop ? .on : .off
  }

  private func showWorkbenchWindow() {
    guard let win = mainWindow else { return }
    if win.isMiniaturized {
      win.deminiaturize(nil)
    }
    win.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    syncMainEngineLifecycleIfVisible()
    DispatchQueue.main.async { [weak self] in
      self?.syncMainEngineLifecycleIfVisible()
      self?.syncPetEngineLifecycle()
    }
    syncStatusBarMenuStates()
    nativeChannel?.invokeMethod(
      "onDesktopCommand",
      arguments: ["command": "workbench_shown"]
    )
  }

  private func hideWorkbenchWindow() {
    guard let win = mainWindow else { return }
    win.orderOut(nil)
    syncStatusBarMenuStates()
    nativeChannel?.invokeMethod(
      "onDesktopCommand",
      arguments: ["command": "workbench_hidden"]
    )
  }

  @objc private func handleMenuToggleWorkbench() {
    guard let win = mainWindow else { return }
    if win.isVisible && !win.isMiniaturized {
      hideWorkbenchWindow()
    } else {
      showWorkbenchWindow()
    }
  }

  @objc private func handleMenuTogglePetOverlay() {
    _ = setPetOverlayVisible(!isPetVisible, notifyMain: true)
  }

  @objc private func handleMenuToggleRoaming() {
    roamingEnabledInMenu.toggle()
    roamingMenuItem?.state = roamingEnabledInMenu ? .on : .off
    nativeChannel?.invokeMethod(
      "onDesktopCommand",
      arguments: ["command": roamingEnabledInMenu ? "pet_roam_on" : "pet_roam_off"]
    )
  }

  @objc private func handleMenuTogglePetAlwaysOnTop() {
    let next = !isPetAlwaysOnTop
    applyPetAlwaysOnTop(next)
    nativeChannel?.invokeMethod(
      "onDesktopCommand",
      arguments: [
        "command": next ? "pet_always_on_top_on" : "pet_always_on_top_off",
      ]
    )
  }

  @objc private func handleMenuToggleWorkbenchAlwaysOnTop() {
    let next = !isWorkbenchAlwaysOnTop
    applyWorkbenchAlwaysOnTop(next)
    nativeChannel?.invokeMethod(
      "onDesktopCommand",
      arguments: [
        "command": next ? "workbench_always_on_top_on" : "workbench_always_on_top_off",
      ]
    )
  }

  @objc private func handleMenuSummonPetHome() {
    let wasVisiblePet = isPetVisible && (petWindow?.isVisible ?? false)
    if !wasVisiblePet {
      _ = setPetOverlayVisible(true, notifyMain: true)
      teleportPet(toAnchor: "bottom_right", animated: false)
      dispatchTeleportToPetOverlay(anchor: "bottom_right", arriveOnly: true)
    } else {
      petWindow?.orderFrontRegardless()
      dispatchTeleportToPetOverlay(anchor: "bottom_right", arriveOnly: false)
    }
  }

  @objc private func handleMenuQuickFeed() {
    nativeChannel?.invokeMethod("onDesktopCommand", arguments: ["command": "pet_feed"])
  }

  @objc private func handleMenuOpenInbox() {
    showWorkbenchWindow()
    nativeChannel?.invokeMethod("onDesktopCommand", arguments: ["command": "open_inbox"])
  }

  @objc private func handleMenuOpenSettings() {
    showWorkbenchWindow()
    nativeChannel?.invokeMethod("onDesktopCommand", arguments: ["command": "open_settings"])
  }

  @objc private func handleMenuOpenConsole() {
    let discovered = loadLocalBridgeConfigDict()
    let port = (discovered?["port"] as? Int) ?? 18765
    let urlStr = "http://127.0.0.1:\(port)/console"
    _ = openValidatedUrl(urlStr)
  }

  @objc private func handleMenuQuit() {
    teardownPetOverlayEngine()
    NSApp.terminate(nil)
  }

  // MARK: - 独立桌宠副引擎与透明窗口生命周期

  @discardableResult
  private func ensurePetWindowCreated() -> DesktopPetWindow? {
    if let existing = petWindow {
      return existing
    }

    let engine = FlutterEngine(name: "pocket_pet_desktop_overlay", project: nil)
    guard engine.run(withEntrypoint: "desktopPetOverlayMain") else {
      NSLog("[PocketPet] 无法启动 desktopPetOverlayMain 副引擎")
      return nil
    }
    // 副引擎在应用启动后按需创建，FlutterEngine 默认 _visible=false 且错过首轮 occlusion 通知；
    // 解绑 NSApp 级生命周期转发，改由 AppDelegate 按 petWindow 真实可见性主动驱动 flutter/lifecycle。
    removeApplicationLifecycleDelegate(engine)

    let controller = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
    controller.backgroundColor = .clear
    controller.mouseTrackingMode = .always
    controller.view.wantsLayer = true
    controller.view.layer?.backgroundColor = NSColor.clear.cgColor

    let targetSize = petWindowSize(for: petScale)
    let screen = mainWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first
    let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    let defaultOrigin = NSPoint(
      x: visible.maxX - targetSize.width + targetSize.width * 0.14 - 18,
      y: visible.minY - targetSize.height * 0.11 + 16
    )
    let candidateOrigin = savedPetOrigin ?? defaultOrigin
    let safeOrigin = clampedPetOrigin(candidateOrigin, size: targetSize, acrossAllScreens: false)

    let window = DesktopPetWindow(
      contentRect: NSRect(origin: safeOrigin, size: targetSize),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false
    )
    window.contentViewController = controller
    window.delegate = self
    window.isReleasedWhenClosed = false
    window.minSize = NSSize(width: 220, height: 240)
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = false
    window.isMovableByWindowBackground = false
    window.ignoresMouseEvents = false
    window.setFrame(NSRect(origin: safeOrigin, size: targetSize), display: true, animate: false)
    window.invalidateShadow()

    let overlayChannel = FlutterMethodChannel(
      name: petOverlayChannelName,
      binaryMessenger: engine.binaryMessenger
    )
    overlayChannel.setMethodCallHandler { [weak self] call, result in
      self?.handlePetOverlayCall(call: call, result: result)
    }

    // 副引擎仅挂载音效与触觉通道，确保桌宠内长按蓄力、传送门与拍拍零延迟发声
    let feedbackChannel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: engine.binaryMessenger
    )
    feedbackChannel.setMethodCallHandler { [weak self] call, result in
      self?.handlePetFeedbackCall(call: call, result: result)
    }

    self.petEngine = engine
    self.petViewController = controller
    self.petWindow = window
    self.petOverlayChannel = overlayChannel
    self.petNativeBridgeChannel = feedbackChannel
    self.isPetOverlayReady = false

    applyPetAlwaysOnTop(isPetAlwaysOnTop)
    persistPetOrigin(safeOrigin)
    return window
  }

  private func teardownPetOverlayEngine() {
    endDesktopPetDrag(notifyFlutter: false)
    stopPetMouseMonitor()
    isPetVisible = false
    isPetOverlayReady = false
    pendingTeleportRequest = nil
    petOverlayChannel?.setMethodCallHandler(nil)
    petNativeBridgeChannel?.setMethodCallHandler(nil)
    petOverlayChannel = nil
    petNativeBridgeChannel = nil
    petWindow?.orderOut(nil)
    petWindow?.delegate = nil
    petWindow?.contentViewController = nil
    petViewController = nil
    petEngine?.shutDownEngine()
    petEngine = nil
    petWindow = nil
  }

  @discardableResult
  private func setPetOverlayVisible(_ visible: Bool, notifyMain: Bool) -> Bool {
    if visible {
      guard let win = ensurePetWindowCreated() else { return false }
      isPetVisible = true
      applyPetAlwaysOnTop(isPetAlwaysOnTop)
      applyPetScale(petScale)
      let clamped = clampedPetOrigin(win.frame.origin, size: win.frame.size, acrossAllScreens: false)
      if abs(clamped.x - win.frame.origin.x) > 1 || abs(clamped.y - win.frame.origin.y) > 1 {
        win.setFrameOrigin(clamped)
        persistPetOrigin(clamped)
      }
      win.orderFrontRegardless()
      syncPetEngineLifecycle()
      startPetMouseMonitor()
      if isPetOverlayReady {
        petOverlayChannel?.invokeMethod("onVisibilityChanged", arguments: ["visible": true])
        if let cached = latestOverlayStatePayload {
          petOverlayChannel?.invokeMethod("syncState", arguments: cached)
        }
        flushPendingTeleportIfReady()
      }
    } else {
      isPetVisible = false
      endDesktopPetDrag(notifyFlutter: false)
      stopPetMouseMonitor()
      petWindow?.orderOut(nil)
      syncPetEngineLifecycle()
      if isPetOverlayReady {
        petOverlayChannel?.invokeMethod("onVisibilityChanged", arguments: ["visible": false])
      }
    }
    syncStatusBarMenuStates()
    if notifyMain {
      nativeChannel?.invokeMethod(
        "onDesktopCommand",
        arguments: ["command": visible ? "pet_visible_on" : "pet_visible_off"]
      )
    }
    return true
  }

  private func dispatchTeleportToPetOverlay(anchor: String, arriveOnly: Bool) {
    if isPetOverlayReady, let channel = petOverlayChannel {
      channel.invokeMethod(
        "onTriggerTeleport",
        arguments: ["anchor": anchor, "arriveOnly": arriveOnly]
      )
    } else {
      pendingTeleportRequest = (anchor: anchor, arriveOnly: arriveOnly)
    }
  }

  private func flushPendingTeleportIfReady() {
    guard isPetOverlayReady, let pending = pendingTeleportRequest else { return }
    pendingTeleportRequest = nil
    petOverlayChannel?.invokeMethod(
      "onTriggerTeleport",
      arguments: ["anchor": pending.anchor, "arriveOnly": pending.arriveOnly]
    )
  }

  // MARK: - 独立桌宠副引擎 MethodChannel 路由

  private func handlePetOverlayCall(call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]

    switch call.method {
    case "ready":
      isPetOverlayReady = true
      syncPetEngineLifecycle()
      petOverlayChannel?.invokeMethod("onVisibilityChanged", arguments: ["visible": isPetVisible])
      if let cached = latestOverlayStatePayload {
        petOverlayChannel?.invokeMethod("syncState", arguments: cached)
      }
      flushPendingTeleportIfReady()
      nativeChannel?.invokeMethod(
        "onDesktopPetOverlayEvent",
        arguments: ["event": "ready"]
      )
      result(true)

    case "emitEvent":
      let eventName = (args["event"] as? String) ?? ""
      if eventName == "open_workbench" || eventName == "open_inbox" || eventName == "open_voice" {
        showWorkbenchWindow()
      } else if eventName == "hide_pet" {
        _ = setPetOverlayVisible(false, notifyMain: true)
        result(true)
        return
      }
      nativeChannel?.invokeMethod("onDesktopPetOverlayEvent", arguments: args)
      result(true)

    case "setHitRegions":
      updatePetHitRects(from: args)
      result(nil)

    case "beginDrag":
      result(beginDesktopPetDrag())

    case "endDrag":
      endDesktopPetDrag(notifyFlutter: false)
      result(nil)

    case "moveWindow":
      let x = (args["x"] as? NSNumber)?.doubleValue ?? 0
      let y = (args["y"] as? NSNumber)?.doubleValue ?? 0
      let clamp = (args["clampToScreen"] as? Bool) ?? true
      result(movePetWindowTo(NSPoint(x: x, y: y), clampToScreen: clamp))

    case "getScreenMetrics":
      result(buildDesktopScreenMetrics())

    case "teleportWindow":
      let anchor = (args["anchor"] as? String) ?? "bottom_right"
      let animated = (args["animated"] as? Bool) ?? false
      result(teleportPet(toAnchor: anchor, animated: animated))

    case "setWindowScale":
      let scale = (args["scale"] as? NSNumber)?.doubleValue ?? 1.0
      applyPetScale(scale)
      result(true)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func handlePetFeedbackCall(call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "playLinearHaptic":
      NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
      result(true)
    case "playSoundCue":
      let cueKey = (args["cueKey"] as? String) ?? ""
      let volume = (args["volume"] as? NSNumber)?.floatValue ?? 0.68
      result(playCeramicSound(cueKey: cueKey, volume: volume))
    case "preloadSoundCues":
      let cueKeys = (args["cueKeys"] as? [String]) ?? []
      for key in cueKeys {
        _ = resolveSoundPlayer(for: key)
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - 主工作台 Flutter MethodChannel 路由

  private func handleNativeCall(call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]

    switch call.method {
    case "getDeviceCapabilities":
      let defaults = UserDefaults.standard
      let hasSaved = !(defaults.string(forKey: "bridge_base_url") ?? "").isEmpty
      let hasLocalFile = loadLocalBridgeConfigDict() != nil
      result([
        "platform": "macos",
        "hasShizukuInstalled": false,
        "hasMiFitnessInstalled": false,
        "bandInterconnectSdkAvailable": false,
        "bandConnectionStatus": "unsupported",
        "providerAuthority": "local://~/.pocket-pet/bridge-config.json",
        "iosLiveActivitySupported": false,
        "macBridgeConfigured": hasSaved || hasLocalFile,
        "desktopMultiWindowSupported": true,
      ])

    case "readLocalBridgeConfig":
      result(loadLocalBridgeConfigDict())

    case "ensureLocalBridgeRunning":
      ensureLocalBridgeRunning(result: result)

    case "setDesktopPetVisible":
      let visible = (args["visible"] as? Bool) ?? true
      if let scale = (args["scale"] as? NSNumber)?.doubleValue {
        petScale = scale
      }
      if let pinPet = args["petAlwaysOnTop"] as? Bool {
        isPetAlwaysOnTop = pinPet
      }
      result(setPetOverlayVisible(visible, notifyMain: false))

    case "showDesktopWorkbench":
      showWorkbenchWindow()
      result(true)

    case "hideDesktopWorkbench":
      hideWorkbenchWindow()
      result(true)

    case "pushDesktopPetOverlayState":
      latestOverlayStatePayload = args
      if isPetOverlayReady {
        petOverlayChannel?.invokeMethod("syncState", arguments: args)
      }
      result(true)

    case "triggerDesktopPetTeleport":
      let anchor = (args["anchor"] as? String) ?? "bottom_right"
      let arriveOnly = (args["arriveOnly"] as? Bool) ?? false
      let wasVisible = isPetVisible && (petWindow?.isVisible ?? false)
      if !wasVisible {
        _ = setPetOverlayVisible(true, notifyMain: false)
        teleportPet(toAnchor: anchor, animated: false)
        dispatchTeleportToPetOverlay(anchor: anchor, arriveOnly: true)
      } else {
        petWindow?.orderFrontRegardless()
        dispatchTeleportToPetOverlay(anchor: anchor, arriveOnly: arriveOnly)
      }
      result(true)

    case "setDesktopWindowMode":
      // 兼容旧单窗协议：在双窗并存宿主上转为分别显隐桌宠或唤出工作台，永不互斥销毁
      let mode = (args["mode"] as? String) ?? "standard"
      if let scale = (args["scale"] as? NSNumber)?.doubleValue {
        petScale = scale
      }
      if let pinPet = args["petAlwaysOnTop"] as? Bool {
        isPetAlwaysOnTop = pinPet
      }
      if mode == "pet" || mode == "mini" {
        result(setPetOverlayVisible(true, notifyMain: false))
      } else {
        showWorkbenchWindow()
        result(true)
      }

    case "setDesktopAlwaysOnTop":
      let alwaysOnTop = (args["alwaysOnTop"] as? Bool) ?? false
      let target = (args["target"] as? String) ?? "workbench"
      if target == "pet" {
        applyPetAlwaysOnTop(alwaysOnTop)
      } else {
        applyWorkbenchAlwaysOnTop(alwaysOnTop)
      }
      result(true)

    case "setDesktopPetScale":
      let scale = (args["scale"] as? NSNumber)?.doubleValue ?? 1.0
      applyPetScale(scale)
      result(true)

    case "setDesktopPetHitRegions":
      updatePetHitRects(from: args)
      result(nil)

    case "syncDesktopPetNativeConfig":
      if let follow = args["followCursor"] as? Bool {
        followCursorEnabled = follow
        if !follow {
          lastLookX = 0
          lastLookY = 0
          petOverlayChannel?.invokeMethod("onCursorLook", arguments: ["nx": 0.0, "ny": 0.0])
        }
      }
      if let closeToPet = args["closeWorkbenchToPet"] as? Bool {
        closeWorkbenchToPet = closeToPet
      }
      if let roam = args["roamingEnabled"] as? Bool {
        roamingEnabledInMenu = roam
        roamingMenuItem?.state = roam ? .on : .off
      }
      if let pinPet = args["petAlwaysOnTop"] as? Bool {
        applyPetAlwaysOnTop(pinPet)
      }
      result(nil)

    case "beginDesktopPetDrag":
      result(beginDesktopPetDrag())

    case "endDesktopPetDrag":
      endDesktopPetDrag(notifyFlutter: false)
      result(nil)

    case "moveDesktopWindow":
      let x = (args["x"] as? NSNumber)?.doubleValue ?? 0
      let y = (args["y"] as? NSNumber)?.doubleValue ?? 0
      let clamp = (args["clampToScreen"] as? Bool) ?? true
      result(movePetWindowTo(NSPoint(x: x, y: y), clampToScreen: clamp))

    case "getDesktopScreenMetrics":
      result(buildDesktopScreenMetrics())

    case "teleportDesktopPet":
      let anchor = (args["anchor"] as? String) ?? "bottom_right"
      let animated = (args["animated"] as? Bool) ?? false
      result(teleportPet(toAnchor: anchor, animated: animated))

    case "showDesktopPetContextMenu":
      result(showPetContextMenu(args: args))

    case "openExternalUrl":
      let rawUrl = (args["url"] as? String) ?? ""
      result(openValidatedUrl(rawUrl))

    case "getAppLogDirectory":
      result(resolveDesktopLogDirURL().path)

    case "revealFileInExplorer":
      let rawPath = ((args["path"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      if rawPath.isEmpty || !FileManager.default.fileExists(atPath: rawPath) {
        result(false)
      } else {
        DispatchQueue.main.async {
          NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: rawPath)])
          result(true)
        }
      }

    case "readNativeLogs":
      let limit = (args["limit"] as? NSNumber)?.intValue ?? 200
      nativeLogQueue.async { [weak self] in
        let entries = self?.readMacNativeLogs(limit: limit) ?? []
        DispatchQueue.main.async { result(entries) }
      }

    case "clearNativeLogs":
      nativeLogQueue.async { [weak self] in
        self?.clearMacNativeLogs()
        DispatchQueue.main.async { result(true) }
      }

    case "saveBridgeCredentials":
      let baseUrl = (args["baseUrl"] as? String) ?? ""
      let token = (args["bearerToken"] as? String) ?? ""
      UserDefaults.standard.set(baseUrl, forKey: "bridge_base_url")
      UserDefaults.standard.removeObject(forKey: "bridge_bearer_token")
      saveTokenToKeychain(token)
      result(nil)

    case "playLinearHaptic":
      NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
      result(true)

    case "playSoundCue":
      let cueKey = (args["cueKey"] as? String) ?? ""
      let volume = (args["volume"] as? NSNumber)?.floatValue ?? 0.68
      result(playCeramicSound(cueKey: cueKey, volume: volume))

    case "preloadSoundCues":
      let cueKeys = (args["cueKeys"] as? [String]) ?? []
      for key in cueKeys {
        _ = resolveSoundPlayer(for: key)
      }
      result(nil)

    case "speakText":
      let text = ((args["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      if text.isEmpty {
        result(false)
      } else {
        if speechSynthesizer.isSpeaking {
          speechSynthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        speechSynthesizer.speak(utterance)
        result(true)
      }

    case "notifySnapshotChanged",
         "syncIosLiveActivity":
      result(nil)

    case "drainPendingRearActions":
      result([])

    case "consumeInitialNotificationRoute":
      let route = pendingRoute
      pendingRoute = nil
      result(route)

    case "getNotificationPermissionStatus":
      getNotificationPermissionStatus(result: result)

    case "requestNotificationPermission":
      requestNotificationPermission(result: result)

    case "openNotificationSettings":
      if let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") {
        NSWorkspace.shared.open(url)
        result(true)
      } else {
        result(false)
      }

    case "showLocalNotification":
      showLocalNotification(args: args, result: result)

    case "syncScheduledNotifications":
      let items = (args["items"] as? [[String: Any]]) ?? []
      syncScheduledNotifications(items: items, result: result)

    case "cancelLocalNotification":
      let identifier = (args["id"] as? String) ?? ""
      if !identifier.isEmpty {
        let center = UNUserNotificationCenter.current()
        let ids = [identifier, scheduleIdentifierPrefix + identifier]
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
      }
      result(nil)

    case "cancelAllLocalNotifications":
      let center = UNUserNotificationCenter.current()
      center.removeAllPendingNotificationRequests()
      center.removeAllDeliveredNotifications()
      result(nil)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - 独立桌宠几何、缩放与置顶控制

  private func updatePetHitRects(from args: [String: Any]) {
    let rawRects = (args["rects"] as? [[String: Any]]) ?? []
    petHitRects = rawRects.compactMap { item -> CGRect? in
      guard let x = (item["x"] as? NSNumber)?.doubleValue,
            let y = (item["y"] as? NSNumber)?.doubleValue,
            let w = (item["w"] as? NSNumber)?.doubleValue,
            let h = (item["h"] as? NSNumber)?.doubleValue,
            w > 0, h > 0 else {
        return nil
      }
      return CGRect(x: x, y: y, width: w, height: h)
    }
  }

  private func petWindowSize(for scale: Double) -> NSSize {
    if scale <= 0.90 {
      return NSSize(width: 256, height: 292)
    }
    if scale >= 1.12 {
      return NSSize(width: 336, height: 376)
    }
    return NSSize(width: 296, height: 332)
  }

  private func loadSavedPetOrigin() {
    let defaults = UserDefaults.standard
    guard defaults.object(forKey: petOriginXKey) != nil,
          defaults.object(forKey: petOriginYKey) != nil else {
      return
    }
    savedPetOrigin = NSPoint(
      x: defaults.double(forKey: petOriginXKey),
      y: defaults.double(forKey: petOriginYKey)
    )
  }

  private func persistPetOrigin(_ origin: NSPoint) {
    savedPetOrigin = origin
    let defaults = UserDefaults.standard
    defaults.set(Double(origin.x), forKey: petOriginXKey)
    defaults.set(Double(origin.y), forKey: petOriginYKey)
  }

  private func screenContaining(point: NSPoint) -> NSScreen? {
    if let exact = NSScreen.screens.first(where: { $0.frame.contains(point) }) {
      return exact
    }
    // 跨屏间隙或超界时回落至欧氏距离最近的显示器，保证多屏拔插不丢宠
    return NSScreen.screens.min { a, b in
      distanceSquared(point, to: a.frame) < distanceSquared(point, to: b.frame)
    }
  }

  private func distanceSquared(_ pt: NSPoint, to rect: NSRect) -> CGFloat {
    let dx = max(rect.minX - pt.x, 0, pt.x - rect.maxX)
    let dy = max(rect.minY - pt.y, 0, pt.y - rect.maxY)
    return dx * dx + dy * dy
  }

  private func clampedPetOrigin(
    _ origin: NSPoint,
    size: NSSize,
    acrossAllScreens: Bool
  ) -> NSPoint {
    let probePoint: NSPoint
    if acrossAllScreens {
      probePoint = NSEvent.mouseLocation
    } else {
      probePoint = NSPoint(x: origin.x + size.width * 0.5, y: origin.y + size.height * 0.45)
    }
    let targetScreen =
      screenContaining(point: probePoint) ??
      petWindow?.screen ??
      mainWindow?.screen ??
      NSScreen.main ??
      NSScreen.screens.first
    let visible = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

    let insetX = size.width * 0.14
    let insetBottom = size.height * 0.11
    let insetTop = size.height * 0.12
    let minX = min(visible.minX - insetX, visible.maxX - size.width + insetX)
    let maxX = max(visible.minX - insetX, visible.maxX - size.width + insetX)
    let minY = min(visible.minY - insetBottom, visible.maxY - size.height + insetTop)
    let maxY = max(visible.minY - insetBottom, visible.maxY - size.height + insetTop)

    return NSPoint(
      x: max(minX, min(maxX, origin.x)),
      y: max(minY, min(maxY, origin.y))
    )
  }

  private func applyPetScale(_ scale: Double) {
    petScale = scale
    guard let win = petWindow else { return }
    let oldFrame = win.frame
    let newSize = petWindowSize(for: scale)
    if abs(oldFrame.width - newSize.width) < 0.5 && abs(oldFrame.height - newSize.height) < 0.5 {
      return
    }
    // 缩放时保持底部中心锚点稳定，釉丸双脚原地缩放不乱跳
    let rawOrigin = NSPoint(
      x: oldFrame.midX - newSize.width * 0.5,
      y: oldFrame.minY
    )
    let safeOrigin = clampedPetOrigin(rawOrigin, size: newSize, acrossAllScreens: false)
    win.setFrame(NSRect(origin: safeOrigin, size: newSize), display: true, animate: false)
    win.invalidateShadow()
    persistPetOrigin(safeOrigin)
  }

  private func applyPetAlwaysOnTop(_ enabled: Bool) {
    isPetAlwaysOnTop = enabled
    if let win = petWindow {
      win.level = enabled ? .floating : .normal
      if enabled {
        win.collectionBehavior.insert(.canJoinAllSpaces)
        win.collectionBehavior.insert(.fullScreenAuxiliary)
      } else {
        win.collectionBehavior.remove(.canJoinAllSpaces)
        win.collectionBehavior.remove(.fullScreenAuxiliary)
      }
    }
    syncStatusBarMenuStates()
  }

  private func applyWorkbenchAlwaysOnTop(_ enabled: Bool) {
    isWorkbenchAlwaysOnTop = enabled
    if let win = mainWindow {
      win.level = enabled ? .floating : .normal
      if enabled {
        win.collectionBehavior.insert(.canJoinAllSpaces)
      } else {
        win.collectionBehavior.remove(.canJoinAllSpaces)
      }
    }
    syncStatusBarMenuStates()
  }

  // MARK: - 独立桌宠全局鼠标监控（透明区域穿透 + 光标视线追随 + 悬停态同步）

  private func startPetMouseMonitor() {
    stopPetMouseMonitor()
    let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
      self?.tickPetMouseMonitor()
    }
    RunLoop.main.add(timer, forMode: .common)
    mouseMonitorTimer = timer
  }

  private func stopPetMouseMonitor() {
    mouseMonitorTimer?.invalidate()
    mouseMonitorTimer = nil
    if lastHoverState {
      lastHoverState = false
      petOverlayChannel?.invokeMethod("onHoverChanged", arguments: ["hovering": false])
    }
  }

  private func tickPetMouseMonitor() {
    guard isPetVisible, let win = petWindow, win.isVisible else { return }
    let mouse = NSEvent.mouseLocation
    let frame = win.frame

    if isDraggingPet || isContextMenuOpen {
      if win.ignoresMouseEvents {
        win.ignoresMouseEvents = false
      }
      return
    }

    let localPoint = CGPoint(x: mouse.x - frame.origin.x, y: frame.maxY - mouse.y)
    let isInsideInteractiveRegion: Bool
    if petHitRects.isEmpty {
      let fallbackRect = CGRect(
        x: frame.width * 0.16,
        y: frame.height * 0.22,
        width: frame.width * 0.68,
        height: frame.height * 0.60
      )
      isInsideInteractiveRegion = fallbackRect.contains(localPoint)
    } else {
      isInsideInteractiveRegion = petHitRects.contains(where: { $0.contains(localPoint) })
    }

    let shouldIgnore = !isInsideInteractiveRegion
    if win.ignoresMouseEvents != shouldIgnore {
      win.ignoresMouseEvents = shouldIgnore
    }

    if isInsideInteractiveRegion != lastHoverState {
      lastHoverState = isInsideInteractiveRegion
      petOverlayChannel?.invokeMethod(
        "onHoverChanged",
        arguments: ["hovering": isInsideInteractiveRegion]
      )
    }

    if followCursorEnabled {
      let petCenterX = frame.origin.x + frame.width * 0.5
      let petCenterY = frame.origin.y + frame.height * 0.48
      let dx = Double(mouse.x - petCenterX)
      let dy = Double(petCenterY - mouse.y)
      let nx = max(-1.0, min(1.0, dx / (abs(dx) + 190.0)))
      let ny = max(-1.0, min(1.0, dy / (abs(dy) + 190.0)))
      if abs(nx - lastLookX) > 0.035 || abs(ny - lastLookY) > 0.035 {
        lastLookX = nx
        lastLookY = ny
        petOverlayChannel?.invokeMethod(
          "onCursorLook",
          arguments: ["nx": nx, "ny": ny]
        )
      }
    }
  }

  // MARK: - 独立桌宠原生 60fps 零抖动跨屏拖拽与位置调度

  private func beginDesktopPetDrag() -> Bool {
    guard isPetVisible, let win = petWindow else { return false }
    // 防竞争：若 Flutter 通知到达时左键已松开，立刻回传结束态避免卡死
    if (NSEvent.pressedMouseButtons & 1) == 0 {
      petOverlayChannel?.invokeMethod(
        "onDragState",
        arguments: ["dragging": false, "tilt": 0.0, "vx": 0.0, "vy": 0.0]
      )
      return false
    }
    dragTimer?.invalidate()
    isDraggingPet = true
    win.ignoresMouseEvents = false
    dragStartMouse = NSEvent.mouseLocation
    dragStartOrigin = win.frame.origin
    lastDragMouse = dragStartMouse
    smoothDragVx = 0
    smoothDragVy = 0
    lastSentDragTilt = 0
    lastSentDragVx = 0
    lastSentDragVy = 0

    let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
      self?.tickDesktopPetDrag()
    }
    RunLoop.main.add(timer, forMode: .common)
    dragTimer = timer
    return true
  }

  private func tickDesktopPetDrag() {
    guard isDraggingPet, isPetVisible, let win = petWindow else {
      endDesktopPetDrag(notifyFlutter: true)
      return
    }
    if (NSEvent.pressedMouseButtons & 1) == 0 {
      endDesktopPetDrag(notifyFlutter: true)
      return
    }
    let mouse = NSEvent.mouseLocation
    let rawOrigin = NSPoint(
      x: dragStartOrigin.x + (mouse.x - dragStartMouse.x),
      y: dragStartOrigin.y + (mouse.y - dragStartMouse.y)
    )
    let clamped = clampedPetOrigin(rawOrigin, size: win.frame.size, acrossAllScreens: true)
    win.setFrameOrigin(clamped)
    savedPetOrigin = clamped

    // 将 Cocoa 坐标系（+Y 向上）统一换算为 Flutter 视觉坐标系（+X 向右，+Y 向下）
    let dx = Double(mouse.x - lastDragMouse.x)
    let dy = Double(lastDragMouse.y - mouse.y)
    lastDragMouse = mouse

    smoothDragVx = smoothDragVx * 0.60 + dx * 0.40
    smoothDragVy = smoothDragVy * 0.60 + dy * 0.40
    if abs(smoothDragVx) < 0.08 { smoothDragVx = 0 }
    if abs(smoothDragVy) < 0.08 { smoothDragVy = 0 }

    let rawTilt = max(-0.32, min(0.32, smoothDragVx * 0.017))
    let nextTilt = abs(rawTilt) < 0.004 ? 0.0 : rawTilt

    let tiltChanged = abs(nextTilt - lastSentDragTilt) > 0.01 || (nextTilt == 0 && lastSentDragTilt != 0)
    let vxChanged = abs(smoothDragVx - lastSentDragVx) > 0.45 || (smoothDragVx == 0 && lastSentDragVx != 0)
    let vyChanged = abs(smoothDragVy - lastSentDragVy) > 0.45 || (smoothDragVy == 0 && lastSentDragVy != 0)
    if tiltChanged || vxChanged || vyChanged {
      lastSentDragTilt = nextTilt
      lastSentDragVx = smoothDragVx
      lastSentDragVy = smoothDragVy
      petOverlayChannel?.invokeMethod(
        "onDragState",
        arguments: [
          "dragging": true,
          "tilt": nextTilt,
          "vx": smoothDragVx,
          "vy": smoothDragVy,
        ]
      )
    }
  }

  private func endDesktopPetDrag(notifyFlutter: Bool) {
    let wasDragging = isDraggingPet
    isDraggingPet = false
    dragTimer?.invalidate()
    dragTimer = nil
    smoothDragVx = 0
    smoothDragVy = 0
    lastSentDragTilt = 0
    lastSentDragVx = 0
    lastSentDragVy = 0
    if let win = petWindow, isPetVisible {
      persistPetOrigin(win.frame.origin)
    }
    if notifyFlutter && wasDragging {
      petOverlayChannel?.invokeMethod(
        "onDragState",
        arguments: ["dragging": false, "tilt": 0.0, "vx": 0.0, "vy": 0.0]
      )
    }
  }

  private func movePetWindowTo(_ origin: NSPoint, clampToScreen: Bool) -> Bool {
    guard let win = petWindow, isPetVisible, !isDraggingPet else { return false }
    let next = clampToScreen
      ? clampedPetOrigin(origin, size: win.frame.size, acrossAllScreens: false)
      : origin
    win.setFrameOrigin(next)
    savedPetOrigin = next
    return true
  }

  private func buildDesktopScreenMetrics() -> [String: Any]? {
    guard let win = petWindow ?? mainWindow else { return nil }
    let frame = win.frame
    let center = NSPoint(x: frame.midX, y: frame.midY)
    let activeScreen =
      screenContaining(point: center) ??
      win.screen ??
      NSScreen.main ??
      NSScreen.screens.first
    let visible = activeScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    let allScreens: [[String: Any]] = NSScreen.screens.map { s in
      [
        "x": Double(s.visibleFrame.origin.x),
        "y": Double(s.visibleFrame.origin.y),
        "width": Double(s.visibleFrame.size.width),
        "height": Double(s.visibleFrame.size.height),
      ]
    }
    return [
      "windowX": Double(frame.origin.x),
      "windowY": Double(frame.origin.y),
      "windowW": Double(frame.size.width),
      "windowH": Double(frame.size.height),
      "screenX": Double(visible.origin.x),
      "screenY": Double(visible.origin.y),
      "screenW": Double(visible.size.width),
      "screenH": Double(visible.size.height),
      "screens": allScreens,
    ]
  }

  @discardableResult
  private func teleportPet(toAnchor anchor: String, animated: Bool) -> Bool {
    guard let win = petWindow, isPetVisible else { return false }
    let size = win.frame.size
    let mouseScreen = screenContaining(point: NSEvent.mouseLocation)
    let targetScreen = mouseScreen ?? win.screen ?? NSScreen.main ?? NSScreen.screens.first
    let visible = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

    let insetX = size.width * 0.14
    let insetBottom = size.height * 0.11
    let insetTop = size.height * 0.12
    let minX = min(visible.minX - insetX, visible.maxX - size.width + insetX)
    let maxX = max(visible.minX - insetX, visible.maxX - size.width + insetX)
    let minY = min(visible.minY - insetBottom, visible.maxY - size.height + insetTop)
    let maxY = max(visible.minY - insetBottom, visible.maxY - size.height + insetTop)

    let leftX = min(maxX, minX + 18)
    let rightX = max(minX, maxX - 18)
    let bottomY = min(maxY, minY + 16)
    let topY = max(minY, maxY - 16)

    let origin: NSPoint
    switch anchor {
    case "top_left":
      origin = NSPoint(x: leftX, y: topY)
    case "top_right":
      origin = NSPoint(x: rightX, y: topY)
    case "bottom_left":
      origin = NSPoint(x: leftX, y: bottomY)
    case "center":
      origin = NSPoint(x: (minX + maxX) * 0.5, y: (minY + maxY) * 0.5)
    default:
      origin = NSPoint(x: rightX, y: bottomY)
    }

    if animated {
      win.setFrame(NSRect(origin: origin, size: size), display: true, animate: true)
    } else {
      win.setFrameOrigin(origin)
    }
    persistPetOrigin(origin)
    return true
  }

  // MARK: - 原生 QQ 宠物右键菜单（挂载于独立桌宠窗，打开控制台不再关闭桌宠）

  private func showPetContextMenu(args: [String: Any]) -> Bool {
    guard let win = petWindow, let contentView = win.contentView else { return false }
    let summary = (args["summary"] as? String) ?? "釉丸 · 桌面伴侣"
    let foodCount = (args["foodCount"] as? NSNumber)?.intValue ?? 0
    let snackCount = (args["snackCount"] as? NSNumber)?.intValue ?? 0
    let medicineCount = (args["medicineCount"] as? NSNumber)?.intValue ?? 0
    let poopCount = (args["poopCount"] as? NSNumber)?.intValue ?? 0
    let coinDrop = (args["coinDrop"] as? NSNumber)?.intValue ?? 0
    let isSick = (args["isSick"] as? Bool) ?? false
    let isBusyActivity = (args["isBusyActivity"] as? Bool) ?? false
    let activityLabel = (args["activityLabel"] as? String) ?? ""
    let roamingEnabled = (args["roamingEnabled"] as? Bool) ?? roamingEnabledInMenu
    let roamingStyle = (args["roamingStyle"] as? String) ?? "free_screen"
    let followCursor = (args["followCursorEnabled"] as? Bool) ?? followCursorEnabled
    let alwaysOnTop = (args["alwaysOnTop"] as? Bool) ?? isPetAlwaysOnTop
    let scale = (args["scale"] as? NSNumber)?.doubleValue ?? petScale
    let pendingCount = (args["pendingDecisionCount"] as? NSNumber)?.intValue ?? 0
    let workbenchVisible = mainWindow?.isVisible ?? false

    let menu = NSMenu(title: "Pocket Pet")
    menu.autoenablesItems = false

    let headerItem = NSMenuItem(title: summary, action: nil, keyEquivalent: "")
    headerItem.isEnabled = false
    menu.addItem(headerItem)
    menu.addItem(NSMenuItem.separator())

    if coinDrop > 0 {
      menu.addItem(makeMenuItem("拾取掉落釉币 (+\(coinDrop))", command: "pet_collect_coins"))
    }
    menu.addItem(makeMenuItem("喂一顿正餐（余 \(foodCount)）", command: "pet_feed"))
    menu.addItem(makeMenuItem("递颗小零食（余 \(snackCount)）", command: "pet_snack"))
    let cleanTitle = poopCount > 0 ? "清理打理（待清理 ×\(poopCount)）" : "轻刷打理"
    menu.addItem(makeMenuItem(cleanTitle, command: "pet_clean"))
    let medTitle = isSick ? "轻声用药 · 恢复精神（余 \(medicineCount)）" : "轻声用药（余 \(medicineCount)）"
    menu.addItem(makeMenuItem(medTitle, command: "pet_medicine"))

    menu.addItem(NSMenuItem.separator())

    // 子菜单：互动表演（经典 QQ 宠物全套玩耍与随机动作）
    let tricksMenu = NSMenu(title: "互动表演")
    tricksMenu.addItem(makeMenuItem("随机表演一个", command: "pet_trick:random"))
    tricksMenu.addItem(NSMenuItem.separator())
    tricksMenu.addItem(makeMenuItem("摸摸头", command: "pet_trick:headpat"))
    tricksMenu.addItem(makeMenuItem("伸大懒腰", command: "pet_trick:stretch"))
    tricksMenu.addItem(makeMenuItem("打大哈欠", command: "pet_trick:yawn"))
    tricksMenu.addItem(makeMenuItem("打盹小憩", command: "pet_trick:doze"))
    tricksMenu.addItem(makeMenuItem("小喷嚏", command: "pet_trick:sneeze"))
    tricksMenu.addItem(makeMenuItem("哼着小曲", command: "pet_trick:hum"))
    tricksMenu.addItem(makeMenuItem("扑棱小飞", command: "pet_trick:flutter"))
    tricksMenu.addItem(makeMenuItem("东张西望", command: "pet_trick:look_around"))
    tricksMenu.addItem(makeMenuItem("原地踱步", command: "pet_trick:wander"))
    tricksMenu.addItem(makeMenuItem("歪头沉思", command: "pet_trick:ponder"))
    tricksMenu.addItem(makeMenuItem("暖心撒娇", command: "pet_trick:nuzzle"))
    tricksMenu.addItem(makeMenuItem("跳小舞步", command: "pet_trick:dance"))
    tricksMenu.addItem(makeMenuItem("俏皮打滚", command: "pet_trick:roll"))
    tricksMenu.addItem(makeMenuItem("蓬松抖羽", command: "pet_trick:fluff"))
    tricksMenu.addItem(makeMenuItem("旋风转圈", command: "pet_trick:twirl"))
    tricksMenu.addItem(makeMenuItem("礼貌鞠躬", command: "pet_trick:bow"))
    let tricksRoot = NSMenuItem(title: "互动表演", action: nil, keyEquivalent: "")
    tricksRoot.submenu = tricksMenu
    menu.addItem(tricksRoot)

    // 子菜单：外出日程（经典 QQ 宠物打工/学习/出游）
    let scheduleMenu = NSMenu(title: "外出日程")
    if isBusyActivity {
      let currentTitle = activityLabel.isEmpty ? "当前外出日程进行中" : "进行中：\(activityLabel)"
      let infoItem = NSMenuItem(title: currentTitle, action: nil, keyEquivalent: "")
      infoItem.isEnabled = false
      scheduleMenu.addItem(infoItem)
      scheduleMenu.addItem(NSMenuItem.separator())
      scheduleMenu.addItem(makeMenuItem("提前召回身边", command: "pet_activity_cancel"))
    } else {
      scheduleMenu.addItem(makeMenuItem("咖啡馆打工（2h · 赚釉币）", command: "pet_activity:work"))
      scheduleMenu.addItem(makeMenuItem("窗边安静学习（2h · 涨经验）", command: "pet_activity:study"))
      scheduleMenu.addItem(makeMenuItem("轻装小旅行（3h · 带明信片）", command: "pet_activity:travel"))
    }
    let scheduleRoot = NSMenuItem(title: "外出日程", action: nil, keyEquivalent: "")
    scheduleRoot.submenu = scheduleMenu
    menu.addItem(scheduleRoot)

    menu.addItem(NSMenuItem.separator())

    // 自由桌宠行为控制
    menu.addItem(
      makeMenuItem(
        "桌面自主漫步",
        command: roamingEnabled ? "pet_roam_off" : "pet_roam_on",
        checked: roamingEnabled
      )
    )
    let roamStyleMenu = NSMenu(title: "漫步方式")
    roamStyleMenu.addItem(
      makeMenuItem(
        "全屏自由巡游",
        command: "pet_roam_style:free_screen",
        checked: roamingStyle != "dock_stroll"
      )
    )
    roamStyleMenu.addItem(
      makeMenuItem(
        "贴底 Dock 漫步",
        command: "pet_roam_style:dock_stroll",
        checked: roamingStyle == "dock_stroll"
      )
    )
    let roamStyleRoot = NSMenuItem(title: "漫步方式", action: nil, keyEquivalent: "")
    roamStyleRoot.submenu = roamStyleMenu
    menu.addItem(roamStyleRoot)

    menu.addItem(
      makeMenuItem(
        "目光追随鼠标",
        command: followCursor ? "pet_follow_cursor_off" : "pet_follow_cursor_on",
        checked: followCursor
      )
    )
    menu.addItem(
      makeMenuItem(
        "始终置顶浮于应用之上",
        command: alwaysOnTop ? "pet_always_on_top_off" : "pet_always_on_top_on",
        checked: alwaysOnTop
      )
    )

    // 子菜单：桌宠体型缩放
    let scaleMenu = NSMenu(title: "宠物大小")
    scaleMenu.addItem(makeMenuItem("小巧（82%）", command: "pet_scale:0.82", checked: scale <= 0.90))
    scaleMenu.addItem(
      makeMenuItem("标准（100%）", command: "pet_scale:1.0", checked: scale > 0.90 && scale < 1.12)
    )
    scaleMenu.addItem(makeMenuItem("大只（122%）", command: "pet_scale:1.22", checked: scale >= 1.12))
    let scaleRoot = NSMenuItem(title: "宠物大小", action: nil, keyEquivalent: "")
    scaleRoot.submenu = scaleMenu
    menu.addItem(scaleRoot)

    // 子菜单：瞬移至屏幕任意位置
    let moveMenu = NSMenu(title: "瞬移到…")
    moveMenu.addItem(makeMenuItem("左上角", command: "pet_teleport:top_left"))
    moveMenu.addItem(makeMenuItem("右上角", command: "pet_teleport:top_right"))
    moveMenu.addItem(makeMenuItem("左下角", command: "pet_teleport:bottom_left"))
    moveMenu.addItem(makeMenuItem("右下角（默认）", command: "pet_teleport:bottom_right"))
    moveMenu.addItem(makeMenuItem("屏幕正中", command: "pet_teleport:center"))
    let moveRoot = NSMenuItem(title: "瞬移到…", action: nil, keyEquivalent: "")
    moveRoot.submenu = moveMenu
    menu.addItem(moveRoot)

    menu.addItem(NSMenuItem.separator())

    if pendingCount > 0 {
      menu.addItem(makeMenuItem("打开待拍板决策（\(pendingCount)）", command: "open_inbox"))
    }
    menu.addItem(makeMenuItem("语音对话", command: "open_voice"))
    menu.addItem(makeMenuItem("成长档案与换装", command: "open_archive"))
    menu.addItem(
      makeMenuItem(
        workbenchVisible ? "切到控制台工作台" : "打开控制台工作台",
        command: "open_workbench"
      )
    )
    if workbenchVisible {
      menu.addItem(makeMenuItem("隐藏控制台工作台", command: "hide_workbench"))
    }
    menu.addItem(makeMenuItem("收起桌面自由桌宠", command: "hide_pet"))
    menu.addItem(NSMenuItem.separator())
    menu.addItem(makeMenuItem("退出 Pocket Pet", command: "quit_app"))

    isContextMenuOpen = true
    win.ignoresMouseEvents = false
    let screenPt = NSEvent.mouseLocation
    let winPt = win.convertPoint(fromScreen: screenPt)
    let viewPt = contentView.convert(winPt, from: nil)
    menu.popUp(positioning: nil, at: viewPt, in: contentView)
    isContextMenuOpen = false
    return true
  }

  private func makeMenuItem(
    _ title: String,
    command: String,
    checked: Bool = false
  ) -> NSMenuItem {
    let item = NSMenuItem(
      title: title,
      action: #selector(handleContextMenuCommand(_:)),
      keyEquivalent: ""
    )
    item.target = self
    item.representedObject = command
    item.state = checked ? .on : .off
    return item
  }

  @objc private func handleContextMenuCommand(_ sender: NSMenuItem) {
    guard let command = sender.representedObject as? String else { return }
    switch command {
    case "open_workbench":
      showWorkbenchWindow()
    case "hide_workbench":
      hideWorkbenchWindow()
    case "hide_pet":
      _ = setPetOverlayVisible(false, notifyMain: true)
    case "pet_always_on_top_on":
      applyPetAlwaysOnTop(true)
      nativeChannel?.invokeMethod("onDesktopCommand", arguments: ["command": command])
    case "pet_always_on_top_off":
      applyPetAlwaysOnTop(false)
      nativeChannel?.invokeMethod("onDesktopCommand", arguments: ["command": command])
    case "quit_app":
      handleMenuQuit()
    case "open_inbox", "open_voice", "open_archive", "open_settings":
      showWorkbenchWindow()
      nativeChannel?.invokeMethod("onDesktopCommand", arguments: ["command": command])
    default:
      if command.hasPrefix("pet_teleport:") {
        let anchor = String(command.dropFirst("pet_teleport:".count))
        dispatchTeleportToPetOverlay(anchor: anchor, arriveOnly: false)
        return
      }
      nativeChannel?.invokeMethod("onDesktopCommand", arguments: ["command": command])
    }
  }

  private func openValidatedUrl(_ rawUrl: String) -> Bool {
    guard let url = URL(string: rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)),
          let scheme = url.scheme?.lowercased(),
          scheme == "http" || scheme == "https" else {
      return false
    }
    return NSWorkspace.shared.open(url)
  }

  // MARK: - 本地连接器自动探测与 Keychain 安全存储

  /// 读取本机 `~/.pocket-pet/bridge-config.json`（由桌面连接器生成，权限 0600）
  private func loadLocalBridgeConfigDict() -> [String: Any]? {
    let configUrl = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".pocket-pet")
      .appendingPathComponent("bridge-config.json")
    guard let data = try? Data(contentsOf: configUrl),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let token = root["bearerToken"] as? String,
          !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return nil
    }
    let port = (root["port"] as? NSNumber)?.intValue ?? 18765
    let bridgeId = (root["bridgeId"] as? String) ?? ""
    return [
      "baseUrl": "http://127.0.0.1:\(port)",
      "bearerToken": token,
      "bridgeId": bridgeId,
      "port": port,
    ]
  }

  /// 若连接器是由本 App 静默拉起托管的，退出时优雅关闭；用户独立运行或 launchd 守护的不受影响
  private func stopManagedBridgeIfOwned() {
    if let proc = managedBridgeProcess, proc.isRunning {
      proc.terminate()
    }
    managedBridgeProcess = nil
  }

  /// 快速同步探测本机连接器 /health（仅限 127.0.0.1，超时 0.6s，仅在后台队列调用）
  private func probeLocalBridgeHealth(port: Int) -> Bool {
    guard let url = URL(string: "http://127.0.0.1:\(port)/health") else { return false }
    let sem = DispatchSemaphore(value: 0)
    var healthy = false
    var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 0.65)
    req.httpMethod = "GET"
    let cfg = URLSessionConfiguration.ephemeral
    cfg.timeoutIntervalForRequest = 0.65
    cfg.timeoutIntervalForResource = 0.85
    let session = URLSession(configuration: cfg)
    let task = session.dataTask(with: req) { _, response, error in
      if error == nil, let http = response as? HTTPURLResponse, http.statusCode == 200 {
        healthy = true
      }
      sem.signal()
    }
    task.resume()
    _ = sem.wait(timeout: .now() + 0.9)
    session.invalidateAndCancel()
    return healthy
  }

  /// 读取已安装的 launchd plist 中的 node 与 cli.js 路径（若用户曾启用过开机自启）
  private func readLaunchdProgramArgs() -> (node: String, cli: String)? {
    let plistUrl = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/LaunchAgents/com.pocketpet.mac-bridge.plist")
    guard let data = try? Data(contentsOf: plistUrl),
          let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
          let args = dict["ProgramArguments"] as? [String],
          args.count >= 2 else {
      return nil
    }
    return (node: args[0], cli: args[1])
  }

  /// 返回用户主目录下的稳定连接器运行目录：`~/.pocket-pet/runtime/mac-bridge`
  private func stableBridgeRuntimeURL() -> URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".pocket-pet/runtime/mac-bridge", isDirectory: true)
  }

  /// 将 `.app/Contents/Resources/mac-bridge/` 按 `.bundle-stamp` 增量同步到 `~/.pocket-pet/runtime/mac-bridge`，
  /// 避免跨版本升级后外部 AI 工具的 MCP / Hook 路径随安装包变更而失效
  private func syncBundledBridgeToStableRuntime() -> URL? {
    let fm = FileManager.default
    guard let bundledRoot = Bundle.main.resourceURL?.appendingPathComponent("mac-bridge", isDirectory: true),
          fm.fileExists(atPath: bundledRoot.appendingPathComponent("dist/cli.js").path) else {
      return nil
    }

    let targetUrl = stableBridgeRuntimeURL()
    let sourceStamp = (try? String(contentsOf: bundledRoot.appendingPathComponent(".bundle-stamp"), encoding: .utf8))?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let targetStamp = (try? String(contentsOf: targetUrl.appendingPathComponent(".bundle-stamp"), encoding: .utf8))?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let sourceHasNode = fm.fileExists(atPath: bundledRoot.appendingPathComponent("runtime/node").path)
    let targetCliReady = fm.fileExists(atPath: targetUrl.appendingPathComponent("dist/cli.js").path)
    let targetNodeReady = !sourceHasNode || fm.fileExists(atPath: targetUrl.appendingPathComponent("runtime/node").path)

    if let stamp = sourceStamp, !stamp.isEmpty, stamp == targetStamp, targetCliReady, targetNodeReady {
      return targetUrl
    }

    let parentDir = targetUrl.deletingLastPathComponent()
    let stagingUrl = parentDir.appendingPathComponent(".mac-bridge-staging-\(UUID().uuidString)", isDirectory: true)
    do {
      try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
      if fm.fileExists(atPath: stagingUrl.path) {
        try fm.removeItem(at: stagingUrl)
      }
      try fm.copyItem(at: bundledRoot, to: stagingUrl)

      let execRelPaths = [
        "dist/cli.js",
        "bin/mcp-server.mjs",
        "bin/claude-code-hook.mjs",
        "runtime/node",
      ]
      for rel in execRelPaths {
        let execPath = stagingUrl.appendingPathComponent(rel).path
        if fm.fileExists(atPath: execPath) {
          try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execPath)
        }
      }

      if fm.fileExists(atPath: targetUrl.path) {
        _ = try fm.replaceItemAt(targetUrl, withItemAt: stagingUrl)
      } else {
        try fm.moveItem(at: stagingUrl, to: targetUrl)
      }
      return targetUrl
    } catch {
      try? fm.removeItem(at: stagingUrl)
      return nil
    }
  }

  /// 自动解析本机 mac-bridge 编译产物 `dist/cli.js`（支持环境变量、稳定运行目录同步、App 内嵌资源、工作区回溯与 launchd 配置）
  private func resolveBridgeCliPath(launchdArgs: (node: String, cli: String)?) -> String? {
    let fm = FileManager.default
    var candidates: [String] = []
    let env = ProcessInfo.processInfo.environment
    if let explicitCli = env["POCKET_PET_BRIDGE_CLI"]?.trimmingCharacters(in: .whitespacesAndNewlines),
       !explicitCli.isEmpty {
      candidates.append(explicitCli)
    }
    if let root = env["POCKET_PET_BRIDGE_ROOT"]?.trimmingCharacters(in: .whitespacesAndNewlines),
       !root.isEmpty {
      candidates.append((root as NSString).appendingPathComponent("dist/cli.js"))
    }
    if let syncedRoot = syncBundledBridgeToStableRuntime() {
      candidates.append(syncedRoot.appendingPathComponent("dist/cli.js").path)
    }
    if let resourceUrl = Bundle.main.resourceURL {
      candidates.append(resourceUrl.appendingPathComponent("mac-bridge/dist/cli.js").path)
    }
    candidates.append(stableBridgeRuntimeURL().appendingPathComponent("dist/cli.js").path)
    if let fromPlist = launchdArgs?.cli, !fromPlist.isEmpty {
      candidates.append(fromPlist)
    }

    // 从应用包路径与当前工作目录向上回溯最多 8 层，定位 monorepo 内的 apps/mac-bridge/dist/cli.js
    let searchRoots = [
      Bundle.main.bundleURL.deletingLastPathComponent(),
      URL(fileURLWithPath: fm.currentDirectoryPath),
    ]
    for baseRoot in searchRoots {
      var cursor = baseRoot.standardizedFileURL
      for _ in 0..<8 {
        candidates.append(cursor.appendingPathComponent("apps/mac-bridge/dist/cli.js").path)
        let parent = cursor.deletingLastPathComponent()
        if parent.path == cursor.path { break }
        cursor = parent
      }
    }

    for candidate in candidates where fm.fileExists(atPath: candidate) {
      return candidate
    }
    return nil
  }

  /// 自动解析本机 Node.js 可执行文件（优先连接器内嵌 runtime/node，再探测 Homebrew / nvm / volta / fnm / launchd）
  private func resolveNodeExecutable(
    launchdArgs: (node: String, cli: String)?,
    bridgeCliPath: String? = nil
  ) -> String? {
    let fm = FileManager.default
    let home = fm.homeDirectoryForCurrentUser.path
    let env = ProcessInfo.processInfo.environment
    var candidates: [String] = []
    if let explicitNode = env["POCKET_PET_NODE_BIN"]?.trimmingCharacters(in: .whitespacesAndNewlines),
       !explicitNode.isEmpty {
      candidates.append(explicitNode)
    }
    if let cliPath = bridgeCliPath, !cliPath.isEmpty {
      let bridgeRoot = URL(fileURLWithPath: cliPath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
      candidates.append(bridgeRoot.appendingPathComponent("runtime/node").path)
    }
    candidates.append(stableBridgeRuntimeURL().appendingPathComponent("runtime/node").path)
    if let fromPlist = launchdArgs?.node, !fromPlist.isEmpty {
      candidates.append(fromPlist)
    }
    candidates.append(contentsOf: [
      "/opt/homebrew/bin/node",
      "/usr/local/bin/node",
      "/usr/bin/node",
      "\(home)/.volta/bin/node",
      "\(home)/.fnm/current/bin/node",
      "\(home)/.asdf/shims/node",
    ])
    // 扫描 nvm 安装的 Node 版本目录（倒序优先较新版本）
    let nvmDir = "\(home)/.nvm/versions/node"
    if let versions = try? fm.contentsOfDirectory(atPath: nvmDir) {
      for ver in versions.sorted().reversed() {
        candidates.append("\(nvmDir)/\(ver)/bin/node")
      }
    }
    for candidate in candidates where fm.isExecutableFile(atPath: candidate) {
      return candidate
    }

    // 兜底查询 PATH
    let whichProc = Process()
    whichProc.executableURL = URL(fileURLWithPath: "/usr/bin/which")
    whichProc.arguments = ["node"]
    let pipe = Pipe()
    whichProc.standardOutput = pipe
    whichProc.standardError = FileHandle.nullDevice
    if (try? whichProc.run()) != nil {
      whichProc.waitUntilExit()
      if whichProc.terminationStatus == 0 {
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let path = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !path.isEmpty && fm.isExecutableFile(atPath: path) {
          return path
        }
      }
    }
    return nil
  }

  /// 零终端命令开箱：自动检测本机桌面连接器是否在线，未运行时后台静默拉起并等待就绪后返回最新本地配对凭据
  private func ensureLocalBridgeRunning(result: @escaping FlutterResult) {
    bridgeLaunchQueue.async { [weak self] in
      guard let self = self else {
        DispatchQueue.main.async {
          result(["ok": false, "started": false, "running": false, "message": "应用已退出"])
        }
        return
      }

      let existingCfg = self.loadLocalBridgeConfigDict()
      let port = (existingCfg?["port"] as? Int) ?? 18765
      if self.probeLocalBridgeHealth(port: port), let readyCfg = self.loadLocalBridgeConfigDict() {
        DispatchQueue.main.async {
          result([
            "ok": true,
            "started": false,
            "running": true,
            "config": readyCfg,
            "message": "已自动发现并连接本机桌面连接器",
          ])
        }
        return
      }

      // 若之前拉起的子进程仍在启动中，短暂等待避免重复拉起占用端口
      if let runningProc = self.managedBridgeProcess, runningProc.isRunning {
        for _ in 0..<12 {
          Thread.sleep(forTimeInterval: 0.18)
          if self.probeLocalBridgeHealth(port: port), let readyCfg = self.loadLocalBridgeConfigDict() {
            DispatchQueue.main.async {
              result([
                "ok": true,
                "started": false,
                "running": true,
                "config": readyCfg,
                "message": "桌面连接器已就绪并建立连接",
              ])
            }
            return
          }
        }
      }

      let launchdArgs = self.readLaunchdProgramArgs()
      guard let cliPath = self.resolveBridgeCliPath(launchdArgs: launchdArgs) else {
        self.appendMacNativeLog(level: "warn", category: "bridge", message: "未找到桌面连接器 dist/cli.js")
        DispatchQueue.main.async {
          result([
            "ok": false,
            "started": false,
            "running": false,
            "message": "未找到本机桌面连接器构建产物，请在项目目录执行一次 `pnpm quickstart` 或 `pnpm start:bridge`",
          ])
        }
        return
      }
      guard let nodePath = self.resolveNodeExecutable(launchdArgs: launchdArgs, bridgeCliPath: cliPath) else {
        self.appendMacNativeLog(level: "warn", category: "bridge", message: "未检测到 Node.js 22+ 运行时")
        DispatchQueue.main.async {
          result([
            "ok": false,
            "started": false,
            "running": false,
            "message": "未检测到 Node.js 运行时，请先安装 Node.js 22+ 后再启动桌面连接器",
          ])
        }
        return
      }

      let fm = FileManager.default
      let logDir = self.resolveDesktopLogDirURL()
      let logUrl = logDir.appendingPathComponent("mac-bridge-managed.log")
      self.rotateLogFileIfNeeded(url: logUrl, maxBytes: 2 * 1024 * 1024)
      if !fm.fileExists(atPath: logUrl.path) {
        fm.createFile(atPath: logUrl.path, contents: nil)
      }
      let logHandle = try? FileHandle(forWritingTo: logUrl)
      logHandle?.seekToEndOfFile()

      let proc = Process()
      proc.executableURL = URL(fileURLWithPath: nodePath)
      proc.arguments = [cliPath]
      proc.currentDirectoryURL = URL(fileURLWithPath: cliPath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
      var childEnv = ProcessInfo.processInfo.environment
      let nodeBinDir = URL(fileURLWithPath: nodePath).deletingLastPathComponent().path
      let existingPath = childEnv["PATH"] ?? "/usr/bin:/bin"
      if !existingPath.contains(nodeBinDir) {
        childEnv["PATH"] = "\(nodeBinDir):/opt/homebrew/bin:/usr/local/bin:\(existingPath)"
      }
      proc.environment = childEnv
      proc.standardInput = FileHandle.nullDevice
      proc.standardOutput = logHandle ?? FileHandle.nullDevice
      proc.standardError = logHandle ?? FileHandle.nullDevice

      do {
        try proc.run()
        self.managedBridgeProcess = proc
      } catch {
        try? logHandle?.close()
        self.appendMacNativeLog(
          level: "error",
          category: "bridge",
          message: "后台拉起桌面连接器失败：\(error.localizedDescription)"
        )
        DispatchQueue.main.async {
          result([
            "ok": false,
            "started": false,
            "running": false,
            "message": "后台拉起桌面连接器失败：\(error.localizedDescription)",
          ])
        }
        return
      }

      // 等待连接器绑定端口并生成 ~/.pocket-pet/bridge-config.json（最长约 4.5s）
      for _ in 0..<25 {
        Thread.sleep(forTimeInterval: 0.18)
        let latestCfg = self.loadLocalBridgeConfigDict()
        let latestPort = (latestCfg?["port"] as? Int) ?? port
        if self.probeLocalBridgeHealth(port: latestPort), let readyCfg = self.loadLocalBridgeConfigDict() {
          self.appendMacNativeLog(level: "info", category: "bridge", message: "macOS 宿主已自动拉起桌面连接器 (port \(latestPort))")
          DispatchQueue.main.async {
            result([
              "ok": true,
              "started": true,
              "running": true,
              "config": readyCfg,
              "message": "已自动启动并连接本机桌面连接器",
            ])
          }
          return
        }
        if !proc.isRunning {
          break
        }
      }

      self.appendMacNativeLog(level: "warn", category: "bridge", message: "macOS 宿主等待桌面连接器启动超时")
      DispatchQueue.main.async {
        result([
          "ok": false,
          "started": false,
          "running": false,
          "message": "桌面连接器启动超时，请检查 ~/.pocket-pet/logs/mac-bridge-managed.log 或运行 `pnpm quickstart`",
        ])
      }
    }
  }

  private func resolveDesktopLogDirURL() -> URL {
    let fm = FileManager.default
    let dir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".pocket-pet/logs")
    if !fm.fileExists(atPath: dir.path) {
      try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    return dir
  }

  private func rotateLogFileIfNeeded(url: URL, maxBytes: UInt64) {
    let fm = FileManager.default
    guard fm.fileExists(atPath: url.path),
          let attrs = try? fm.attributesOfItem(atPath: url.path),
          let size = attrs[.size] as? NSNumber,
          size.uint64Value >= maxBytes else {
      return
    }
    let backupUrl = url.deletingLastPathComponent()
      .appendingPathComponent("\(url.deletingPathExtension().lastPathComponent).1.\(url.pathExtension)")
    try? fm.removeItem(at: backupUrl)
    try? fm.moveItem(at: url, to: backupUrl)
  }

  /// 脱敏 macOS 原生侧异常描述与系统用户名路径，避免 Token/API Key 落盘
  private func sanitizeMacLogText(_ raw: String) -> String {
    var out = raw
    let rules: [(String, String, NSRegularExpression.Options)] = [
      (#"\bBearer\s+[A-Za-z0-9._~+/=-]+"#, "Bearer ***REDACTED***", [.caseInsensitive]),
      (#"\bpp_[A-Za-z0-9_-]{6,}\b"#, "pp_***REDACTED***", []),
      (#"\bsk-[A-Za-z0-9_-]{8,}\b"#, "sk-***REDACTED***", []),
      (#"/Users/[^/\s"'`]+"#, "/Users/<USER>", []),
    ]
    for (pattern, replacement, options) in rules {
      if let re = try? NSRegularExpression(pattern: pattern, options: options) {
        let range = NSRange(out.startIndex..., in: out)
        out = re.stringByReplacingMatches(
          in: out,
          options: [],
          range: range,
          withTemplate: replacement
        )
      }
    }
    if out.count > 1000 {
      out = "\(out.prefix(1000))…(truncated)"
    }
    return out
  }

  /// 串行写入 macOS 原生侧 JSONL 日志（按 512 KB 滚动保留 1 个归档）
  private func appendMacNativeLog(level: String, category: String, message: String) {
    let ts = Int64(Date().timeIntervalSince1970 * 1000.0)
    let safeMessage = sanitizeMacLogText(message)
    nativeLogQueue.async { [weak self] in
      guard let self else { return }
      let logUrl = self.resolveDesktopLogDirURL().appendingPathComponent("macos-native.jsonl")
      self.rotateLogFileIfNeeded(url: logUrl, maxBytes: 512 * 1024)
      let entry: [String: Any] = [
        "ts": ts,
        "level": level,
        "source": "macos_native",
        "category": category,
        "message": safeMessage,
      ]
      guard let data = try? JSONSerialization.data(withJSONObject: entry),
            var line = String(data: data, encoding: .utf8) else {
        return
      }
      line.append("\n")
      guard let lineData = line.data(using: .utf8) else { return }
      let fm = FileManager.default
      if !fm.fileExists(atPath: logUrl.path) {
        fm.createFile(atPath: logUrl.path, contents: lineData)
        return
      }
      if let handle = try? FileHandle(forWritingTo: logUrl) {
        handle.seekToEndOfFile()
        handle.write(lineData)
        try? handle.close()
      }
    }
  }

  private func readMacNativeLogs(limit: Int) -> [[String: Any]] {
    let logDir = resolveDesktopLogDirURL()
    let primary = logDir.appendingPathComponent("macos-native.jsonl")
    let backup = logDir.appendingPathComponent("macos-native.1.jsonl")
    let safeLimit = max(1, min(500, limit))
    var out: [[String: Any]] = []
    for url in [primary, backup] {
      if out.count >= safeLimit { break }
      guard let raw = try? String(contentsOf: url, encoding: .utf8) else { continue }
      let lines = raw.components(separatedBy: .newlines)
      for line in lines.reversed() {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { continue }
        guard let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
          continue
        }
        out.append(obj)
        if out.count >= safeLimit { break }
      }
    }
    return out
  }

  private func clearMacNativeLogs() {
    let fm = FileManager.default
    let logDir = resolveDesktopLogDirURL()
    for name in ["macos-native.jsonl", "macos-native.1.jsonl"] {
      try? fm.removeItem(at: logDir.appendingPathComponent(name))
    }
  }

  private func saveTokenToKeychain(_ token: String) {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: keychainService,
      kSecAttrAccount as String: keychainTokenAccount,
    ]
    SecItemDelete(query as CFDictionary)
    guard !token.isEmpty, let data = token.data(using: .utf8) else { return }
    var item = query
    item[kSecValueData as String] = data
    let status = SecItemAdd(item as CFDictionary, nil)
    if status != errSecSuccess {
      appendMacNativeLog(level: "warn", category: "security", message: "macOS Keychain 保存 Token 失败: OSStatus=\(status)")
    }
  }

  // MARK: - 方向 A 窑瓷微声播放（复用 Flutter 打包 WAV 资产）

  private func isSafeSoundKey(_ key: String) -> Bool {
    guard !key.isEmpty, key.count <= 48 else { return false }
    for scalar in key.unicodeScalars {
      let ok = CharacterSet.alphanumerics.contains(scalar) || scalar == "_"
      if !ok { return false }
    }
    return true
  }

  private func resolveFlutterSoundUrl(for cueKey: String) -> URL? {
    guard isSafeSoundKey(cueKey) else { return nil }
    let fileName = "sfx_\(cueKey).wav"
    let candidates: [URL] = [
      Bundle.main.bundleURL
        .appendingPathComponent("Contents/Frameworks/App.framework/Resources/flutter_assets/assets/sounds/\(fileName)"),
      Bundle.main.bundleURL
        .appendingPathComponent("Contents/Resources/flutter_assets/assets/sounds/\(fileName)"),
    ]
    for url in candidates where FileManager.default.fileExists(atPath: url.path) {
      return url
    }
    if let appBundle = Bundle(identifier: "io.flutter.flutter.app"),
       let path = appBundle.path(forResource: "sfx_\(cueKey)", ofType: "wav", inDirectory: "flutter_assets/assets/sounds") {
      return URL(fileURLWithPath: path)
    }
    return nil
  }

  private func resolveSoundPlayer(for cueKey: String) -> AVAudioPlayer? {
    if let cached = soundPlayers[cueKey] {
      return cached
    }
    guard let url = resolveFlutterSoundUrl(for: cueKey),
          let player = try? AVAudioPlayer(contentsOf: url) else {
      return nil
    }
    player.prepareToPlay()
    soundPlayers[cueKey] = player
    return player
  }

  private func playCeramicSound(cueKey: String, volume: Float) -> Bool {
    let clamped = max(0.0, min(1.0, volume))
    guard clamped > 0.001, let player = resolveSoundPlayer(for: cueKey) else {
      return false
    }
    player.volume = clamped
    player.currentTime = 0
    return player.play()
  }

  // MARK: - macOS 本地通知

  private func getNotificationPermissionStatus(result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      let status: String
      switch settings.authorizationStatus {
      case .authorized, .provisional:
        status = "granted"
      case .denied:
        status = "denied"
      case .notDetermined:
        status = "notDetermined"
      @unknown default:
        status = "denied"
      }
      DispatchQueue.main.async { result(status) }
    }
  }

  private func requestNotificationPermission(result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { granted, _ in
      DispatchQueue.main.async { result(granted ? "granted" : "denied") }
    }
  }

  private func showLocalNotification(args: [String: Any], result: @escaping FlutterResult) {
    let center = UNUserNotificationCenter.current()
    center.getNotificationSettings { settings in
      guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
        DispatchQueue.main.async { result(false) }
        return
      }
      let identifier = (args["id"] as? String) ?? "pocketpet.local"
      let content = UNMutableNotificationContent()
      content.title = (args["title"] as? String) ?? "Pocket Pet"
      content.body = (args["body"] as? String) ?? ""
      content.sound = .default
      content.userInfo = ["route": (args["route"] as? String) ?? "pocketpet://care"]
      let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
      let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
      center.add(request) { error in
        DispatchQueue.main.async { result(error == nil) }
      }
    }
  }

  private func syncScheduledNotifications(items: [[String: Any]], result: @escaping FlutterResult) {
    let center = UNUserNotificationCenter.current()
    let prefix = scheduleIdentifierPrefix
    center.getPendingNotificationRequests { requests in
      let stale = requests.map { $0.identifier }.filter { $0.hasPrefix(prefix) }
      center.removePendingNotificationRequests(withIdentifiers: stale)
      let nowMs = Date().timeIntervalSince1970 * 1000.0
      for item in items {
        guard let triggerAtMs = (item["triggerAtMs"] as? NSNumber)?.doubleValue else { continue }
        let rawId = (item["id"] as? String) ?? UUID().uuidString
        let content = UNMutableNotificationContent()
        content.title = (item["title"] as? String) ?? "Pocket Pet"
        content.body = (item["body"] as? String) ?? ""
        content.sound = .default
        content.userInfo = ["route": (item["route"] as? String) ?? "pocketpet://care"]
        let seconds = max(1.0, (triggerAtMs - nowMs) / 1000.0)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
        let request = UNNotificationRequest(identifier: prefix + rawId, content: content, trigger: trigger)
        center.add(request, withCompletionHandler: nil)
      }
      DispatchQueue.main.async { result(nil) }
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if #available(macOS 11.0, *) {
      completionHandler([.banner, .list, .sound])
    } else {
      completionHandler([.alert, .sound])
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if let route = response.notification.request.content.userInfo["route"] as? String,
       !route.isEmpty {
      showWorkbenchWindow()
      if let channel = nativeChannel {
        channel.invokeMethod("onNotificationTapped", arguments: ["route": route])
      } else {
        pendingRoute = route
      }
    }
    completionHandler()
  }
}
