import Cocoa
import FlutterMacOS

/// 负责独立无边框透明自由桌宠窗口与副 FlutterEngine 的生命周期、30Hz 穿透/视线监控、60Hz 拖拽与瞬移锚点调度
final class DesktopPetWindowController: NSObject, NSWindowDelegate {
  private let channelName = "com.pocketpet/native_bridge"
  private let petOverlayChannelName = "com.pocketpet/desktop_pet_overlay"
  private let petOriginXKey = "desktop_pet_origin_x"
  private let petOriginYKey = "desktop_pet_origin_y"

  private let audioNotifier: MacNativeAudioNotifier
  private let mainWindowProvider: () -> NSWindow?
  private let detachLifecycleDelegate: (FlutterEngine) -> Void
  private let invokeMainChannel: (_ method: String, _ arguments: Any?) -> Void
  private let showWorkbench: () -> Void
  private let syncStatusBarMenus: () -> Void

  private(set) var petWindow: DesktopPetWindow?
  private var petEngine: FlutterEngine?
  private var petViewController: FlutterViewController?
  private var petOverlayChannel: FlutterMethodChannel?
  private var petNativeBridgeChannel: FlutterMethodChannel?

  private(set) var isPetVisible = false
  private var isPetOverlayReady = false
  private var latestOverlayStatePayload: [String: Any]?
  private var pendingTeleportRequest: (anchor: String, arriveOnly: Bool)?

  private(set) var isPetAlwaysOnTop = true
  private(set) var followCursorEnabled = true
  private(set) var petScale: Double = 1.0
  private var savedPetOrigin: NSPoint?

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

  init(
    audioNotifier: MacNativeAudioNotifier,
    mainWindowProvider: @escaping () -> NSWindow?,
    detachLifecycleDelegate: @escaping (FlutterEngine) -> Void,
    invokeMainChannel: @escaping (_ method: String, _ arguments: Any?) -> Void,
    showWorkbench: @escaping () -> Void,
    syncStatusBarMenus: @escaping () -> Void
  ) {
    self.audioNotifier = audioNotifier
    self.mainWindowProvider = mainWindowProvider
    self.detachLifecycleDelegate = detachLifecycleDelegate
    self.invokeMainChannel = invokeMainChannel
    self.showWorkbench = showWorkbench
    self.syncStatusBarMenus = syncStatusBarMenus
    super.init()
  }

  // MARK: - 持久化原点与副引擎生命周期

  func loadSavedPetOrigin() {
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

  /// 独立桌宠副引擎脱离 NSApp 级生命周期广播，改由桌宠窗口真实可见性唯一驱动，避免延迟创建时内部 _visible 恒为 false 触发永久冻结
  func syncEngineLifecycle() {
    guard let engine = petEngine else { return }
    let visible = isPetVisible && (petWindow?.isVisible ?? false)
    let state = visible ? "AppLifecycleState.resumed" : "AppLifecycleState.hidden"
    guard let payload = state.data(using: .utf8) else { return }
    engine.binaryMessenger.send(onChannel: "flutter/lifecycle", message: payload)
  }

  func configureAppearance(scale: Double?, alwaysOnTop: Bool?) {
    if let scale {
      petScale = scale
    }
    if let alwaysOnTop {
      isPetAlwaysOnTop = alwaysOnTop
    }
  }

  func updateFollowCursor(_ enabled: Bool) {
    followCursorEnabled = enabled
    if !enabled {
      lastLookX = 0
      lastLookY = 0
      petOverlayChannel?.invokeMethod("onCursorLook", arguments: ["nx": 0.0, "ny": 0.0])
    }
  }

  func pushOverlayState(_ args: [String: Any]) {
    latestOverlayStatePayload = args
    if isPetOverlayReady {
      petOverlayChannel?.invokeMethod("syncState", arguments: args)
    }
  }

  func triggerTeleport(anchor: String, arriveOnly: Bool) {
    let wasVisible = isPetVisible && (petWindow?.isVisible ?? false)
    if !wasVisible {
      _ = setVisible(true, notifyMain: false)
      _ = teleport(toAnchor: anchor, animated: false)
      dispatchTeleport(anchor: anchor, arriveOnly: true)
    } else {
      petWindow?.orderFrontRegardless()
      dispatchTeleport(anchor: anchor, arriveOnly: arriveOnly)
    }
  }

  func summonHome() {
    let wasVisiblePet = isPetVisible && (petWindow?.isVisible ?? false)
    if !wasVisiblePet {
      _ = setVisible(true, notifyMain: true)
      _ = teleport(toAnchor: "bottom_right", animated: false)
      dispatchTeleport(anchor: "bottom_right", arriveOnly: true)
    } else {
      petWindow?.orderFrontRegardless()
      dispatchTeleport(anchor: "bottom_right", arriveOnly: false)
    }
  }

  func setContextMenuOpen(_ open: Bool) {
    isContextMenuOpen = open
    if open {
      petWindow?.ignoresMouseEvents = false
    }
  }

  func teardown() {
    endDrag(notifyFlutter: false)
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
  func setVisible(_ visible: Bool, notifyMain: Bool) -> Bool {
    if visible {
      guard let win = ensurePetWindowCreated() else { return false }
      isPetVisible = true
      applyAlwaysOnTop(isPetAlwaysOnTop)
      applyScale(petScale)
      let clamped = clampedPetOrigin(win.frame.origin, size: win.frame.size, acrossAllScreens: false)
      if abs(clamped.x - win.frame.origin.x) > 1 || abs(clamped.y - win.frame.origin.y) > 1 {
        win.setFrameOrigin(clamped)
        persistPetOrigin(clamped)
      }
      win.orderFrontRegardless()
      syncEngineLifecycle()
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
      endDrag(notifyFlutter: false)
      stopPetMouseMonitor()
      petWindow?.orderOut(nil)
      syncEngineLifecycle()
      if isPetOverlayReady {
        petOverlayChannel?.invokeMethod("onVisibilityChanged", arguments: ["visible": false])
      }
    }
    syncStatusBarMenus()
    if notifyMain {
      invokeMainChannel(
        "onDesktopCommand",
        ["command": visible ? "pet_visible_on" : "pet_visible_off"]
      )
    }
    return true
  }

  func dispatchTeleport(anchor: String, arriveOnly: Bool) {
    if isPetOverlayReady, let channel = petOverlayChannel {
      channel.invokeMethod(
        "onTriggerTeleport",
        arguments: ["anchor": anchor, "arriveOnly": arriveOnly]
      )
    } else {
      pendingTeleportRequest = (anchor: anchor, arriveOnly: arriveOnly)
    }
  }

  // MARK: - NSWindowDelegate

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if sender === petWindow {
      _ = setVisible(false, notifyMain: true)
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
    guard let win = notification.object as? NSWindow, win === petWindow else { return }
    syncEngineLifecycle()
  }

  func windowDidChangeOcclusionState(_ notification: Notification) {
    guard let win = notification.object as? NSWindow, win === petWindow else { return }
    syncEngineLifecycle()
  }

  // MARK: - 独立桌宠几何、缩放与置顶控制

  func updateHitRects(from args: [String: Any]) {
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

  func applyScale(_ scale: Double) {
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

  func applyAlwaysOnTop(_ enabled: Bool) {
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
    syncStatusBarMenus()
  }

  func moveWindowTo(_ origin: NSPoint, clampToScreen: Bool) -> Bool {
    guard let win = petWindow, isPetVisible, !isDraggingPet else { return false }
    let next = clampToScreen
      ? clampedPetOrigin(origin, size: win.frame.size, acrossAllScreens: false)
      : origin
    win.setFrameOrigin(next)
    savedPetOrigin = next
    return true
  }

  func buildScreenMetrics() -> [String: Any]? {
    guard let win = petWindow ?? mainWindowProvider() else { return nil }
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
  func teleport(toAnchor anchor: String, animated: Bool) -> Bool {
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

  // MARK: - 独立桌宠原生 60fps 零抖动跨屏拖拽

  func beginDrag() -> Bool {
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

  func endDrag(notifyFlutter: Bool) {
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

  // MARK: - 内部实现（副引擎构建、MethodChannel、30Hz 鼠标监控）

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
    detachLifecycleDelegate(engine)

    let controller = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
    controller.backgroundColor = .clear
    controller.mouseTrackingMode = .always
    controller.view.wantsLayer = true
    controller.view.layer?.backgroundColor = NSColor.clear.cgColor

    let targetSize = petWindowSize(for: petScale)
    let screen = mainWindowProvider()?.screen ?? NSScreen.main ?? NSScreen.screens.first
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

    applyAlwaysOnTop(isPetAlwaysOnTop)
    persistPetOrigin(safeOrigin)
    return window
  }

  private func flushPendingTeleportIfReady() {
    guard isPetOverlayReady, let pending = pendingTeleportRequest else { return }
    pendingTeleportRequest = nil
    petOverlayChannel?.invokeMethod(
      "onTriggerTeleport",
      arguments: ["anchor": pending.anchor, "arriveOnly": pending.arriveOnly]
    )
  }

  private func handlePetOverlayCall(call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]

    switch call.method {
    case "ready":
      isPetOverlayReady = true
      syncEngineLifecycle()
      petOverlayChannel?.invokeMethod("onVisibilityChanged", arguments: ["visible": isPetVisible])
      if let cached = latestOverlayStatePayload {
        petOverlayChannel?.invokeMethod("syncState", arguments: cached)
      }
      flushPendingTeleportIfReady()
      invokeMainChannel("onDesktopPetOverlayEvent", ["event": "ready"])
      result(true)

    case "emitEvent":
      let eventName = (args["event"] as? String) ?? ""
      if eventName == "open_workbench" || eventName == "open_inbox" || eventName == "open_voice" {
        showWorkbench()
      } else if eventName == "hide_pet" {
        _ = setVisible(false, notifyMain: true)
        result(true)
        return
      }
      invokeMainChannel("onDesktopPetOverlayEvent", args)
      result(true)

    case "setHitRegions":
      updateHitRects(from: args)
      result(nil)

    case "beginDrag":
      result(beginDrag())

    case "endDrag":
      endDrag(notifyFlutter: false)
      result(nil)

    case "moveWindow":
      let x = (args["x"] as? NSNumber)?.doubleValue ?? 0
      let y = (args["y"] as? NSNumber)?.doubleValue ?? 0
      let clamp = (args["clampToScreen"] as? Bool) ?? true
      result(moveWindowTo(NSPoint(x: x, y: y), clampToScreen: clamp))

    case "getScreenMetrics":
      result(buildScreenMetrics())

    case "teleportWindow":
      let anchor = (args["anchor"] as? String) ?? "bottom_right"
      let animated = (args["animated"] as? Bool) ?? false
      result(teleport(toAnchor: anchor, animated: animated))

    case "setWindowScale":
      let scale = (args["scale"] as? NSNumber)?.doubleValue ?? 1.0
      applyScale(scale)
      result(true)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func handlePetFeedbackCall(call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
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
    default:
      result(FlutterMethodNotImplemented)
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
      mainWindowProvider()?.screen ??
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

  private func tickDesktopPetDrag() {
    guard isDraggingPet, isPetVisible, let win = petWindow else {
      endDrag(notifyFlutter: true)
      return
    }
    if (NSEvent.pressedMouseButtons & 1) == 0 {
      endDrag(notifyFlutter: true)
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
}
