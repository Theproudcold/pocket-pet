import Flutter
import UIKit
import UserNotifications
#if canImport(WidgetKit)
import WidgetKit
#endif

@main
@objc class AppDelegate: FlutterAppDelegate {
  private let channelName = "com.pocketpet/native_bridge"
  private let appGroupId = "group.com.pocketpet.shared"
  private let scheduleIdentifierPrefix = "pocketpet.sched."
  private var nativeChannel: FlutterMethodChannel?
  private var pendingNotificationRoute: String?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)

    if let controller = window?.rootViewController as? FlutterViewController {
      let channel = FlutterMethodChannel(
        name: channelName,
        binaryMessenger: controller.binaryMessenger
      )
      channel.setMethodCallHandler { [weak self] call, result in
        self?.handleNativeCall(call: call, result: result)
      }
      nativeChannel = channel
    }

    // 前台横幅、通知点击与权限查询统一交给 AppDelegate 处理
    UNUserNotificationCenter.current().delegate = self

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func sharedDefaults() -> UserDefaults {
    return UserDefaults(suiteName: appGroupId) ?? UserDefaults.standard
  }

  private func handleNativeCall(call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]

    switch call.method {
    case "getDeviceCapabilities":
      let defaults = sharedDefaults()
      let configured = !(defaults.string(forKey: "bridge_base_url") ?? "").isEmpty
      var liveActivitySupported = false
      if #available(iOS 16.2, *) {
        liveActivitySupported = true
      }
      result([
        "platform": "ios",
        "hasShizukuInstalled": false,
        "providerAuthority": appGroupId,
        "iosLiveActivitySupported": liveActivitySupported,
        "macBridgeConfigured": configured,
      ])

    case "notifySnapshotChanged":
      if let snapshotJson = args["snapshotJson"] as? String {
        let defaults = sharedDefaults()
        defaults.set(snapshotJson, forKey: "rearscreen_snapshot_json")
        if let updatedAt = args["updatedAt"] as? NSNumber {
          defaults.set(updatedAt.int64Value, forKey: "rearscreen_snapshot_updated_at")
        }
        reloadWidgetTimelines()
      }
      result(nil)

    case "syncIosLiveActivity":
      let enabled = (args["enabled"] as? Bool) ?? false
      let defaults = sharedDefaults()
      defaults.set(enabled, forKey: "ios_live_activity_enabled")
      if let snapshotJson = args["snapshotJson"] as? String {
        defaults.set(snapshotJson, forKey: "rearscreen_snapshot_json")
      }
      reloadWidgetTimelines()
      result(nil)

    case "playLinearHaptic":
      let patternKey = (args["patternKey"] as? String) ?? "petTap"
      playTapticPattern(patternKey: patternKey)
      result(true)

    case "drainPendingRearActions":
      result([])

    case "exportRearScreenBundle":
      result([
        "success": false,
        "channel": "ios_unsupported",
        "outputPath": "",
        "message": "小米 17 Pro MAML 背屏包仅用于 Android 设备；iOS 端请直接开启上方灵动岛与 WidgetKit 同步。",
      ])

    case "saveBridgeCredentials":
      let defaults = sharedDefaults()
      defaults.set(args["baseUrl"] as? String ?? "", forKey: "bridge_base_url")
      defaults.set(args["bearerToken"] as? String ?? "", forKey: "bridge_bearer_token")
      result(nil)

    case "getNotificationPermissionStatus":
      UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
        let status = self?.notificationPermissionString(settings.authorizationStatus) ?? "denied"
        DispatchQueue.main.async { result(status) }
      }

    case "requestNotificationPermission":
      let center = UNUserNotificationCenter.current()
      center.getNotificationSettings { [weak self] settings in
        if settings.authorizationStatus == .denied {
          DispatchQueue.main.async {
            self?.openAppNotificationSettings()
            result("denied")
          }
          return
        }
        center.requestAuthorization(
          options: [.alert, .badge, .sound]
        ) { granted, _ in
          DispatchQueue.main.async { result(granted ? "granted" : "denied") }
        }
      }

    case "openNotificationSettings":
      openAppNotificationSettings()
      result(true)

    case "showLocalNotification":
      let center = UNUserNotificationCenter.current()
      center.getNotificationSettings { [weak self] settings in
        let status = self?.notificationPermissionString(settings.authorizationStatus) ?? "denied"
        guard status == "granted" else {
          DispatchQueue.main.async { result(false) }
          return
        }
        let identifier = (args["id"] as? String) ?? "pocketpet.local"
        let content = UNMutableNotificationContent()
        content.title = (args["title"] as? String) ?? "Pocket Pet"
        content.body = (args["body"] as? String) ?? ""
        content.sound = .default
        content.userInfo = ["route": (args["route"] as? String) ?? "pocketpet://care"]
        // 即时通知使用 1 秒最短触发，保证设置页测试通知可立刻验证
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let request = UNNotificationRequest(
          identifier: identifier,
          content: content,
          trigger: trigger
        )
        center.add(request) { error in
          DispatchQueue.main.async { result(error == nil) }
        }
      }

    case "syncScheduledNotifications":
      let items = (args["items"] as? [[String: Any]]) ?? []
      syncScheduledNotifications(items: items, result: result)

    case "cancelLocalNotification":
      let identifier = (args["id"] as? String) ?? ""
      var identifiers: [String] = []
      if !identifier.isEmpty {
        identifiers.append(identifier)
        identifiers.append(scheduleIdentifierPrefix + identifier)
      }
      let center = UNUserNotificationCenter.current()
      center.removePendingNotificationRequests(withIdentifiers: identifiers)
      center.removeDeliveredNotifications(withIdentifiers: identifiers)
      result(nil)

    case "cancelAllLocalNotifications":
      let center = UNUserNotificationCenter.current()
      center.removeAllPendingNotificationRequests()
      center.removeAllDeliveredNotifications()
      result(nil)

    case "consumeInitialNotificationRoute":
      let route = pendingNotificationRoute
      pendingNotificationRoute = nil
      result(route)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// 差分替换以 `pocketpet.sched.` 为前缀的定时预约，保持至多一轮最新计划
  private func syncScheduledNotifications(
    items: [[String: Any]],
    result: @escaping FlutterResult
  ) {
    let center = UNUserNotificationCenter.current()
    let prefix = scheduleIdentifierPrefix
    center.getPendingNotificationRequests { requests in
      let stale = requests
        .map { $0.identifier }
        .filter { $0.hasPrefix(prefix) }
      center.removePendingNotificationRequests(withIdentifiers: stale)

      let nowMs = Date().timeIntervalSince1970 * 1000.0
      for item in items {
        guard let triggerAtMs = (item["triggerAtMs"] as? NSNumber)?.doubleValue else {
          continue
        }
        let rawId = (item["id"] as? String) ?? UUID().uuidString
        let content = UNMutableNotificationContent()
        content.title = (item["title"] as? String) ?? "Pocket Pet"
        content.body = (item["body"] as? String) ?? ""
        content.sound = .default
        content.userInfo = ["route": (item["route"] as? String) ?? "pocketpet://care"]

        let seconds = max(1.0, (triggerAtMs - nowMs) / 1000.0)
        let trigger = UNTimeIntervalNotificationTrigger(
          timeInterval: seconds,
          repeats: false
        )
        let request = UNNotificationRequest(
          identifier: prefix + rawId,
          content: content,
          trigger: trigger
        )
        center.add(request, withCompletionHandler: nil)
      }
      DispatchQueue.main.async { result(nil) }
    }
  }

  private func openAppNotificationSettings() {
    if let url = URL(string: UIApplication.openSettingsURLString),
       UIApplication.shared.canOpenURL(url) {
      UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }
  }

  private func notificationPermissionString(_ status: UNAuthorizationStatus) -> String {
    if #available(iOS 14.0, *), status == .ephemeral {
      return "granted"
    }
    switch status {
    case .authorized, .provisional:
      return "granted"
    case .denied:
      return "denied"
    case .notDetermined:
      return "notDetermined"
    @unknown default:
      return "denied"
    }
  }

  private func reloadWidgetTimelines() {
    #if canImport(WidgetKit)
    if #available(iOS 14.0, *) {
      WidgetCenter.shared.reloadAllTimelines()
    }
    #endif
  }

  // MARK: - UNUserNotificationCenterDelegate

  /// App 位于前台时也展示横幅与声音，便于新决策与测试通知即时可见
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if #available(iOS 14.0, *) {
      completionHandler([.banner, .list, .sound])
    } else {
      completionHandler([.alert, .sound])
    }
  }

  /// 通知点击：运行中直接回传 Flutter；冷启动或后台恢复先暂存，
  /// 由 Dart 侧 consumeInitialNotificationRoute 消费，保证任何路径都不丢路由。
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if let route = response.notification.request.content.userInfo["route"] as? String,
       !route.isEmpty {
      if UIApplication.shared.applicationState == .active, let channel = nativeChannel {
        channel.invokeMethod("onNotificationTapped", arguments: ["route": route])
      } else {
        pendingNotificationRoute = route
      }
    }
    completionHandler()
  }

  /// 驱动 iPhone Taptic Engine 分级触觉脉冲，与 Android 线性马达波形语义对齐
  private func playTapticPattern(patternKey: String) {
    switch patternKey {
    case "petTap":
      let gen = UIImpactFeedbackGenerator(style: .light)
      gen.impactOccurred(intensity: 0.72)

    case "petCombo":
      UISelectionFeedbackGenerator().selectionChanged()
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.065) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.9)
      }

    case "careFeed":
      UIImpactFeedbackGenerator(style: .light).impactOccurred()
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
      }

    case "careClean":
      UISelectionFeedbackGenerator().selectionChanged()
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.055) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
      }

    case "coinDrop":
      for delay in [0.0, 0.045, 0.09] {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
          UISelectionFeedbackGenerator().selectionChanged()
        }
      }

    case "holdTickLight":
      UISelectionFeedbackGenerator().selectionChanged()

    case "holdTickMedium":
      UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.85)

    case "holdTickStrong":
      UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.9)

    case "holdConfirm":
      UINotificationFeedbackGenerator().notificationOccurred(.success)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
      }

    case "decisionDeny":
      UINotificationFeedbackGenerator().notificationOccurred(.warning)

    case "levelUp":
      let styles: [(Double, UIImpactFeedbackGenerator.FeedbackStyle)] = [
        (0.0, .light),
        (0.06, .light),
        (0.13, .medium),
        (0.21, .heavy),
      ]
      for (delay, style) in styles {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
          UIImpactFeedbackGenerator(style: style).impactOccurred()
        }
      }

    default:
      UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
  }
}
