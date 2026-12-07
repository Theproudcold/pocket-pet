import Cocoa
import FlutterMacOS
import UserNotifications

@main
class AppDelegate: FlutterAppDelegate, UNUserNotificationCenterDelegate, NSWindowDelegate, MacMenuBarControllerDelegate {
  private let channelName = "com.pocketpet/native_bridge"

  // 窗口 1：主控制台 / 工作台窗口（运行主 FlutterEngine，持有全部权威状态）
  private weak var mainWindow: NSWindow?
  private weak var flutterViewController: FlutterViewController?
  private var nativeChannel: FlutterMethodChannel?

  // 协作者模块：原生日志、本地连接器、音频通知、独立桌宠窗口、顶部状态栏与右键菜单
  private let nativeLogger = MacNativeLogger()
  private let audioNotifier = MacNativeAudioNotifier()
  private lazy var bridgeProcessManager = MacBridgeProcessManager(logger: nativeLogger)
  private lazy var petWindowController = DesktopPetWindowController(
    audioNotifier: audioNotifier,
    mainWindowProvider: { [weak self] in self?.mainWindow },
    detachLifecycleDelegate: { [weak self] engine in
      self?.removeApplicationLifecycleDelegate(engine)
    },
    invokeMainChannel: { [weak self] method, arguments in
      self?.nativeChannel?.invokeMethod(method, arguments: arguments)
    },
    showWorkbench: { [weak self] in
      self?.showWorkbenchWindow()
    },
    syncStatusBarMenus: { [weak self] in
      self?.syncStatusBarMenuStates()
    }
  )
  private lazy var menuBarController = MacMenuBarController(delegate: self)

  // 控制台窗口行为配置
  private var isWorkbenchAlwaysOnTop = false
  private var closeWorkbenchToPet = true
  private var roamingEnabledInMenu = true
  private var pendingRoute: String?
  private var lifecycleObservers: [NSObjectProtocol] = []

  override func applicationDidFinishLaunching(_ notification: Notification) {
    petWindowController.loadSavedPetOrigin()
    menuBarController.setupStatusBarItem(initialState: buildMenuBarState())
    registerAppLifecycleObservers()
    bridgeProcessManager.syncBundledBridgeInBackground()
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
    petWindowController.teardown()
    bridgeProcessManager.stopManagedBridgeIfOwned()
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
          self?.petWindowController.syncEngineLifecycle()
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
      if let payload = targetState.data(using: .utf8) {
        engine.binaryMessenger.send(onChannel: "flutter/lifecycle", message: payload)
      }
    }
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if sender === mainWindow {
      // 关闭控制台时，如开启「关闭工作台时化为桌宠」且桌宠尚未放出，则自动放出独立桌宠；
      // 若桌宠已在桌面，则仅隐藏控制台，桌宠不受打扰继续陪伴。
      if closeWorkbenchToPet && !petWindowController.isPetVisible {
        _ = petWindowController.setVisible(true, notifyMain: true)
      }
      hideWorkbenchWindow()
      return false
    }
    return true
  }

  func windowDidBecomeKey(_ notification: Notification) {
    guard let win = notification.object as? NSWindow, win === mainWindow else { return }
    syncMainEngineLifecycleIfVisible()
  }

  func windowDidDeminiaturize(_ notification: Notification) {
    guard let win = notification.object as? NSWindow, win === mainWindow else { return }
    syncMainEngineLifecycleIfVisible()
  }

  func windowDidChangeOcclusionState(_ notification: Notification) {
    guard let win = notification.object as? NSWindow, win === mainWindow else { return }
    syncMainEngineLifecycleIfVisible()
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

  // MARK: - 主工作台窗口与菜单状态同步

  private func buildMenuBarState() -> MacMenuBarState {
    let workbenchOpen = (mainWindow?.isVisible ?? false) && !(mainWindow?.isMiniaturized ?? false)
    return MacMenuBarState(
      workbenchOpen: workbenchOpen,
      petVisible: petWindowController.isPetVisible,
      roamingEnabled: roamingEnabledInMenu,
      petAlwaysOnTop: petWindowController.isPetAlwaysOnTop,
      workbenchAlwaysOnTop: isWorkbenchAlwaysOnTop
    )
  }

  private func syncStatusBarMenuStates() {
    menuBarController.syncStates(buildMenuBarState())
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
      self?.petWindowController.syncEngineLifecycle()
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

  // MARK: - MacMenuBarControllerDelegate

  func menuBarToggleWorkbench() {
    guard let win = mainWindow else { return }
    if win.isVisible && !win.isMiniaturized {
      hideWorkbenchWindow()
    } else {
      showWorkbenchWindow()
    }
  }

  func menuBarTogglePetOverlay() {
    _ = petWindowController.setVisible(!petWindowController.isPetVisible, notifyMain: true)
  }

  func menuBarToggleRoaming() {
    roamingEnabledInMenu.toggle()
    menuBarController.syncRoamingMenuState(roamingEnabledInMenu)
    nativeChannel?.invokeMethod(
      "onDesktopCommand",
      arguments: ["command": roamingEnabledInMenu ? "pet_roam_on" : "pet_roam_off"]
    )
  }

  func menuBarTogglePetAlwaysOnTop() {
    let next = !petWindowController.isPetAlwaysOnTop
    petWindowController.applyAlwaysOnTop(next)
    nativeChannel?.invokeMethod(
      "onDesktopCommand",
      arguments: [
        "command": next ? "pet_always_on_top_on" : "pet_always_on_top_off",
      ]
    )
  }

  func menuBarToggleWorkbenchAlwaysOnTop() {
    let next = !isWorkbenchAlwaysOnTop
    applyWorkbenchAlwaysOnTop(next)
    nativeChannel?.invokeMethod(
      "onDesktopCommand",
      arguments: [
        "command": next ? "workbench_always_on_top_on" : "workbench_always_on_top_off",
      ]
    )
  }

  func menuBarSummonPetHome() {
    petWindowController.summonHome()
  }

  func menuBarQuickFeed() {
    nativeChannel?.invokeMethod("onDesktopCommand", arguments: ["command": "pet_feed"])
  }

  func menuBarOpenInbox() {
    showWorkbenchWindow()
    nativeChannel?.invokeMethod("onDesktopCommand", arguments: ["command": "open_inbox"])
  }

  func menuBarOpenConsole() {
    let discovered = bridgeProcessManager.loadLocalBridgeConfigDict()
    let port = (discovered?["port"] as? Int) ?? 18765
    let urlStr = "http://127.0.0.1:\(port)/console"
    _ = bridgeProcessManager.openValidatedUrl(urlStr)
  }

  func menuBarOpenSettings() {
    showWorkbenchWindow()
    nativeChannel?.invokeMethod("onDesktopCommand", arguments: ["command": "open_settings"])
  }

  func menuBarQuit() {
    petWindowController.teardown()
    NSApp.terminate(nil)
  }

  func menuBarHandlePetContextCommand(_ command: String) {
    switch command {
    case "open_workbench":
      showWorkbenchWindow()
    case "hide_workbench":
      hideWorkbenchWindow()
    case "hide_pet":
      _ = petWindowController.setVisible(false, notifyMain: true)
    case "pet_always_on_top_on":
      petWindowController.applyAlwaysOnTop(true)
      nativeChannel?.invokeMethod("onDesktopCommand", arguments: ["command": command])
    case "pet_always_on_top_off":
      petWindowController.applyAlwaysOnTop(false)
      nativeChannel?.invokeMethod("onDesktopCommand", arguments: ["command": command])
    case "quit_app":
      menuBarQuit()
    case "open_inbox", "open_voice", "open_archive", "open_settings":
      showWorkbenchWindow()
      nativeChannel?.invokeMethod("onDesktopCommand", arguments: ["command": command])
    default:
      if command.hasPrefix("pet_teleport:") {
        let anchor = String(command.dropFirst("pet_teleport:".count))
        petWindowController.dispatchTeleport(anchor: anchor, arriveOnly: false)
        return
      }
      nativeChannel?.invokeMethod("onDesktopCommand", arguments: ["command": command])
    }
  }

  func menuBarSetContextMenuOpen(_ open: Bool) {
    petWindowController.setContextMenuOpen(open)
  }

  // MARK: - 主工作台 Flutter MethodChannel 路由

  private func handleNativeCall(call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]

    switch call.method {
    case "getDeviceCapabilities":
      let defaults = UserDefaults.standard
      let hasSaved = !(defaults.string(forKey: "bridge_base_url") ?? "").isEmpty
      let hasLocalFile = bridgeProcessManager.loadLocalBridgeConfigDict() != nil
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
      result(bridgeProcessManager.loadLocalBridgeConfigDict())

    case "ensureLocalBridgeRunning":
      bridgeProcessManager.ensureLocalBridgeRunning(result: result)

    case "setDesktopPetVisible":
      let visible = (args["visible"] as? Bool) ?? true
      petWindowController.configureAppearance(
        scale: (args["scale"] as? NSNumber)?.doubleValue,
        alwaysOnTop: args["petAlwaysOnTop"] as? Bool
      )
      result(petWindowController.setVisible(visible, notifyMain: false))

    case "showDesktopWorkbench":
      showWorkbenchWindow()
      result(true)

    case "hideDesktopWorkbench":
      hideWorkbenchWindow()
      result(true)

    case "pushDesktopPetOverlayState":
      petWindowController.pushOverlayState(args)
      result(true)

    case "triggerDesktopPetTeleport":
      let anchor = (args["anchor"] as? String) ?? "bottom_right"
      let arriveOnly = (args["arriveOnly"] as? Bool) ?? false
      petWindowController.triggerTeleport(anchor: anchor, arriveOnly: arriveOnly)
      result(true)

    case "setDesktopWindowMode":
      // 兼容旧单窗协议：在双窗并存宿主上转为分别显隐桌宠或唤出工作台，永不互斥销毁
      let mode = (args["mode"] as? String) ?? "standard"
      petWindowController.configureAppearance(
        scale: (args["scale"] as? NSNumber)?.doubleValue,
        alwaysOnTop: args["petAlwaysOnTop"] as? Bool
      )
      if mode == "pet" || mode == "mini" {
        result(petWindowController.setVisible(true, notifyMain: false))
      } else {
        showWorkbenchWindow()
        result(true)
      }

    case "setDesktopAlwaysOnTop":
      let alwaysOnTop = (args["alwaysOnTop"] as? Bool) ?? false
      let target = (args["target"] as? String) ?? "workbench"
      if target == "pet" {
        petWindowController.applyAlwaysOnTop(alwaysOnTop)
      } else {
        applyWorkbenchAlwaysOnTop(alwaysOnTop)
      }
      result(true)

    case "setDesktopPetScale":
      let scale = (args["scale"] as? NSNumber)?.doubleValue ?? 1.0
      petWindowController.applyScale(scale)
      result(true)

    case "setDesktopPetHitRegions":
      petWindowController.updateHitRects(from: args)
      result(nil)

    case "syncDesktopPetNativeConfig":
      if let follow = args["followCursor"] as? Bool {
        petWindowController.updateFollowCursor(follow)
      }
      if let closeToPet = args["closeWorkbenchToPet"] as? Bool {
        closeWorkbenchToPet = closeToPet
      }
      if let roam = args["roamingEnabled"] as? Bool {
        roamingEnabledInMenu = roam
        menuBarController.syncRoamingMenuState(roam)
      }
      if let pinPet = args["petAlwaysOnTop"] as? Bool {
        petWindowController.applyAlwaysOnTop(pinPet)
      }
      result(nil)

    case "beginDesktopPetDrag":
      result(petWindowController.beginDrag())

    case "endDesktopPetDrag":
      petWindowController.endDrag(notifyFlutter: false)
      result(nil)

    case "moveDesktopWindow":
      let x = (args["x"] as? NSNumber)?.doubleValue ?? 0
      let y = (args["y"] as? NSNumber)?.doubleValue ?? 0
      let clamp = (args["clampToScreen"] as? Bool) ?? true
      result(petWindowController.moveWindowTo(NSPoint(x: x, y: y), clampToScreen: clamp))

    case "getDesktopScreenMetrics":
      result(petWindowController.buildScreenMetrics())

    case "teleportDesktopPet":
      let anchor = (args["anchor"] as? String) ?? "bottom_right"
      let animated = (args["animated"] as? Bool) ?? false
      result(petWindowController.teleport(toAnchor: anchor, animated: animated))

    case "showDesktopPetContextMenu":
      result(
        menuBarController.showPetContextMenu(
          args: args,
          in: petWindowController.petWindow,
          workbenchVisible: mainWindow?.isVisible ?? false,
          defaultRoaming: roamingEnabledInMenu,
          defaultFollowCursor: petWindowController.followCursorEnabled,
          defaultAlwaysOnTop: petWindowController.isPetAlwaysOnTop,
          defaultScale: petWindowController.petScale
        )
      )

    case "openExternalUrl":
      let rawUrl = (args["url"] as? String) ?? ""
      result(bridgeProcessManager.openValidatedUrl(rawUrl))

    case "getAppLogDirectory":
      result(nativeLogger.resolveDesktopLogDirURL().path)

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
      nativeLogger.readLogsAsync(limit: limit) { entries in
        result(entries)
      }

    case "clearNativeLogs":
      nativeLogger.clearLogsAsync {
        result(true)
      }

    case "saveBridgeCredentials":
      let baseUrl = (args["baseUrl"] as? String) ?? ""
      let token = (args["bearerToken"] as? String) ?? ""
      UserDefaults.standard.set(baseUrl, forKey: "bridge_base_url")
      UserDefaults.standard.removeObject(forKey: "bridge_bearer_token")
      bridgeProcessManager.saveTokenToKeychain(token)
      result(nil)

    case "readSecureSecret":
      let key = (args["key"] as? String) ?? ""
      result(bridgeProcessManager.readSecretFromKeychain(key: key))

    case "writeSecureSecret":
      let key = (args["key"] as? String) ?? ""
      let value = (args["value"] as? String) ?? ""
      result(bridgeProcessManager.writeSecretToKeychain(key: key, value: value))

    case "deleteSecureSecret":
      let key = (args["key"] as? String) ?? ""
      result(bridgeProcessManager.deleteSecretFromKeychain(key: key))

    case "playLinearHaptic":
      audioNotifier.playLinearHaptic()
      result(true)

    case "playSoundCue":
      let cueKey = (args["cueKey"] as? String) ?? ""
      let volume = (args["volume"] as? NSNumber)?.floatValue ?? 0.68
      result(audioNotifier.playCeramicSound(cueKey: cueKey, volume: volume))

    case "preloadSoundCues":
      let cueKeys = (args["cueKeys"] as? [String]) ?? []
      audioNotifier.preloadSoundCues(cueKeys)
      result(nil)

    case "speakText":
      let text = (args["text"] as? String) ?? ""
      result(audioNotifier.speakText(text))

    case "getAppDataDirectory":
      let fm = FileManager.default
      if let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
        let dir = appSupport.appendingPathComponent("PocketPet", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        result(dir.path)
      } else {
        result(nil)
      }

    case "startAudioRecording":
      let maxDurationSec = (args["maxDurationSec"] as? NSNumber)?.intValue ?? 15
      audioNotifier.startAudioRecording(maxDurationSec: maxDurationSec, result: result)

    case "stopAudioRecording":
      let cancel = (args["cancel"] as? Bool) ?? false
      audioNotifier.stopAudioRecording(cancel: cancel, result: result)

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
      audioNotifier.getNotificationPermissionStatus(result: result)

    case "requestNotificationPermission":
      audioNotifier.requestNotificationPermission(result: result)

    case "openNotificationSettings":
      result(audioNotifier.openNotificationSettings())

    case "showLocalNotification":
      audioNotifier.showLocalNotification(args: args, result: result)

    case "syncScheduledNotifications":
      let items = (args["items"] as? [[String: Any]]) ?? []
      audioNotifier.syncScheduledNotifications(items: items, result: result)

    case "cancelLocalNotification":
      let identifier = (args["id"] as? String) ?? ""
      audioNotifier.cancelLocalNotification(identifier: identifier)
      result(nil)

    case "cancelAllLocalNotifications":
      audioNotifier.cancelAllLocalNotifications()
      result(nil)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - UNUserNotificationCenterDelegate

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler(audioNotifier.foregroundPresentationOptions())
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if let route = audioNotifier.extractRoute(from: response) {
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
