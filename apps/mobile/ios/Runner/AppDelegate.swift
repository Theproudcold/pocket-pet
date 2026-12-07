import AVFoundation
import Flutter
import Security
import Speech
import UIKit
import UserNotifications
#if canImport(WidgetKit)
import WidgetKit
#endif

@main
@objc class AppDelegate: FlutterAppDelegate {
  private let channelName = "com.pocketpet/native_bridge"
  private let appGroupId = "group.com.pocketpet.shared"
  private let keychainService = "com.pocketpet.bridge"
  private let keychainTokenAccount = "bridge_bearer_token"
  private let scheduleIdentifierPrefix = "pocketpet.sched."
  private var nativeChannel: FlutterMethodChannel?
  private var pendingNotificationRoute: String?
  private let speechSynthesizer = AVSpeechSynthesizer()
  // 复用 Taptic Engine 触觉生成器，避免连点高频分配对象与冷启延迟
  private let lightImpact = UIImpactFeedbackGenerator(style: .light)
  private let mediumImpact = UIImpactFeedbackGenerator(style: .medium)
  private let heavyImpact = UIImpactFeedbackGenerator(style: .heavy)
  private let selectionFeedback = UISelectionFeedbackGenerator()
  private let notificationFeedback = UINotificationFeedbackGenerator()
  private var lastSyncedSnapshotJson: String?
  private var lastSyncedLiveActivityEnabled: Bool?
  private var speechAudioEngine: AVAudioEngine?
  private var speechTask: SFSpeechRecognitionTask?
  private var voiceCaptureActive = false
  private var pcmAudioEngine: AVAudioEngine?
  private let pcmBufferLock = NSLock()
  private var pcmRecordedData = Data()
  private var pcmRecordingActive = false
  private var pcmMaxBytes = 16000 * 2 * 15
  // 方向 A 窑瓷微声播放池（预加载 Flutter 资产 WAV，遵循系统静音开关与混音协议）
  private var soundPlayers: [String: AVAudioPlayer] = [:]
  private var ambientAudioConfigured = false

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

    // 捕获冷启动 pocketpet:// Deep Link（扫码配对或灵动岛直达）
    if let launchUrl = launchOptions?[.url] as? URL, launchUrl.scheme == "pocketpet" {
      pendingNotificationRoute = launchUrl.absoluteString
    }

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// 支持 iOS 相机扫码 pocketpet://pair?... 或灵动岛/小组件 Deep Link 直达 Flutter
  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    if url.scheme == "pocketpet" {
      let route = url.absoluteString
      if let channel = nativeChannel {
        channel.invokeMethod("onNotificationTapped", arguments: ["route": route])
      } else {
        pendingNotificationRoute = route
      }
      return true
    }
    return super.application(app, open: url, options: options)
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
        "hasMiFitnessInstalled": false,
        "bandInterconnectSdkAvailable": false,
        "bandConnectionStatus": "unsupported",
        "providerAuthority": appGroupId,
        "iosLiveActivitySupported": liveActivitySupported,
        "macBridgeConfigured": configured,
      ])

    case "notifySnapshotChanged":
      if let snapshotJson = args["snapshotJson"] as? String {
        if snapshotJson != lastSyncedSnapshotJson {
          lastSyncedSnapshotJson = snapshotJson
          let defaults = sharedDefaults()
          defaults.set(snapshotJson, forKey: "rearscreen_snapshot_json")
          persistLiveActivitySummary(snapshotJson: snapshotJson, defaults: defaults)
          if let updatedAt = args["updatedAt"] as? NSNumber {
            defaults.set(updatedAt.int64Value, forKey: "rearscreen_snapshot_updated_at")
          }
          reloadWidgetTimelines()
        }
      }
      result(nil)

    case "syncIosLiveActivity":
      let enabled = (args["enabled"] as? Bool) ?? false
      let snapshotJson = args["snapshotJson"] as? String
      let changed = enabled != lastSyncedLiveActivityEnabled ||
        (snapshotJson != nil && snapshotJson != lastSyncedSnapshotJson)
      if changed {
        lastSyncedLiveActivityEnabled = enabled
        let defaults = sharedDefaults()
        defaults.set(enabled, forKey: "ios_live_activity_enabled")
        if let snapshotJson = snapshotJson {
          lastSyncedSnapshotJson = snapshotJson
          defaults.set(snapshotJson, forKey: "rearscreen_snapshot_json")
          persistLiveActivitySummary(snapshotJson: snapshotJson, defaults: defaults)
        }
        reloadWidgetTimelines()
      }
      result(nil)

    case "playLinearHaptic":
      let patternKey = (args["patternKey"] as? String) ?? "petTap"
      playTapticPattern(patternKey: patternKey)
      result(true)

    case "playSoundCue":
      let cueKey = (args["cueKey"] as? String) ?? ""
      let volume = (args["volume"] as? NSNumber)?.floatValue ?? 0.68
      let respectSilentMode = (args["respectSilentMode"] as? Bool) ?? true
      let played = playCeramicSound(
        cueKey: cueKey,
        volume: volume,
        respectSilentMode: respectSilentMode
      )
      result(played)

    case "preloadSoundCues":
      let cueKeys = (args["cueKeys"] as? [String]) ?? []
      preloadCeramicSounds(cueKeys: cueKeys)
      result(nil)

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
      let baseUrl = args["baseUrl"] as? String ?? ""
      let token = args["bearerToken"] as? String ?? ""
      defaults.set(baseUrl, forKey: "bridge_base_url")
      // Bearer Token 存入 iOS Keychain（严禁明文留存于 UserDefaults）
      defaults.removeObject(forKey: "bridge_bearer_token")
      saveTokenToKeychain(token)
      result(nil)

    case "readSecureSecret":
      let key = (args["key"] as? String) ?? ""
      result(readSecretFromKeychain(key: key))

    case "writeSecureSecret":
      let key = (args["key"] as? String) ?? ""
      let value = (args["value"] as? String) ?? ""
      result(writeSecretToKeychain(key: key, value: value))

    case "deleteSecureSecret":
      let key = (args["key"] as? String) ?? ""
      result(deleteSecretFromKeychain(key: key))

    case "speakText":
      let text = (args["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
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

    case "capturePhoneVoice":
      let durationSec = max(2.0, min(8.0, (args["maxDurationSec"] as? NSNumber)?.doubleValue ?? 4.0))
      capturePhoneVoice(maxDurationSec: durationSec, result: result)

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
      let maxDurationSec = max(1, min(30, (args["maxDurationSec"] as? NSNumber)?.intValue ?? 15))
      startIosPcmRecording(maxDurationSec: maxDurationSec, result: result)

    case "stopAudioRecording":
      let cancel = (args["cancel"] as? Bool) ?? false
      stopIosPcmRecording(cancel: cancel, result: result)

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

    case "openExternalUrl":
      let rawUrl = ((args["url"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      guard let url = URL(string: rawUrl),
            let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https" else {
        result(false)
        return
      }
      DispatchQueue.main.async {
        UIApplication.shared.open(url, options: [:]) { success in
          result(success)
        }
      }

    case "getAppLogDirectory":
      let fm = FileManager.default
      if let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first {
        let logDir = caches.appendingPathComponent("logs", isDirectory: true)
        try? fm.createDirectory(at: logDir, withIntermediateDirectories: true)
        result(logDir.path)
      } else {
        result(nil)
      }

    case "exportDiagnosticBundle":
      let rawName = (args["fileName"] as? String) ?? "pocket-pet-diagnostics.json"
      let content = (args["content"] as? String) ?? "{}"
      let shareSheet = (args["shareSheet"] as? Bool) ?? false
      exportIosDiagnosticBundle(
        rawFileName: rawName,
        content: content,
        shareSheet: shareSheet,
        result: result
      )

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func sanitizeDiagnosticFileName(_ raw: String) -> String {
    let base = (raw as NSString).lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
    let cleanedScalars = base.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
    let cleaned = String(cleanedScalars)
    if cleaned.isEmpty { return "pocket-pet-diagnostics.json" }
    return cleaned.lowercased().hasSuffix(".json") ? cleaned : "\(cleaned).json"
  }

  private func exportIosDiagnosticBundle(
    rawFileName: String,
    content: String,
    shareSheet: Bool,
    result: @escaping FlutterResult
  ) {
    let fm = FileManager.default
    guard let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first else {
      result([
        "ok": false,
        "channel": "ios_cache_error",
        "message": "无法定位系统缓存目录",
      ])
      return
    }
    let exportDir = caches.appendingPathComponent("exports", isDirectory: true)
    try? fm.createDirectory(at: exportDir, withIntermediateDirectories: true)
    let safeName = sanitizeDiagnosticFileName(rawFileName)
    let fileUrl = exportDir.appendingPathComponent(safeName)
    do {
      try content.write(to: fileUrl, atomically: true, encoding: .utf8)
    } catch {
      result([
        "ok": false,
        "channel": "ios_write_error",
        "message": "写入诊断文件失败：\(error.localizedDescription)",
      ])
      return
    }

    if shareSheet {
      DispatchQueue.main.async { [weak self] in
        if var presenter = self?.window?.rootViewController {
          while let next = presenter.presentedViewController, !next.isBeingDismissed {
            presenter = next
          }
          let activity = UIActivityViewController(activityItems: [fileUrl], applicationActivities: nil)
          if let popover = activity.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(
              x: presenter.view.bounds.midX,
              y: presenter.view.bounds.midY,
              width: 1,
              height: 1
            )
          }
          presenter.present(activity, animated: true)
        }
      }
    }

    result([
      "ok": true,
      "channel": shareSheet ? "ios_share" : "ios_file",
      "filePath": fileUrl.path,
      "canRevealInExplorer": false,
      "message": shareSheet
          ? "已生成脱敏排查包并通过系统分享面板导出：\(safeName)"
          : "已导出脱敏排查包至 \(safeName)",
    ])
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

  /// 校验原生凭据存储键名仅含 ASCII 小写字母、数字、下划线、点与连字符，防止非法键名注入
  private func isSafeSecretKey(_ key: String) -> Bool {
    guard !key.isEmpty, key.count <= 64, !key.contains("..") else { return false }
    for scalar in key.unicodeScalars {
      let v = scalar.value
      let ok = (v >= 97 && v <= 122) || // a-z
        (v >= 48 && v <= 57) || // 0-9
        v == 95 || // _
        v == 46 || // .
        v == 45    // -
      if !ok { return false }
    }
    return true
  }

  /// 从 iOS Keychain 读取指定键的敏感凭据（未找到、键非法或解码失败返回 nil）
  private func readSecretFromKeychain(key: String) -> String? {
    guard isSafeSecretKey(key) else { return nil }
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: keychainService,
      kSecAttrAccount as String: key,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    guard status == errSecSuccess,
          let data = item as? Data,
          let text = String(data: data, encoding: .utf8) else {
      return nil
    }
    return text
  }

  /// 将敏感凭据写入 iOS Keychain（空串等价删除；失败返回 false 供上层降级）
  private func writeSecretToKeychain(key: String, value: String) -> Bool {
    guard isSafeSecretKey(key) else { return false }
    if value.isEmpty {
      return deleteSecretFromKeychain(key: key)
    }
    guard let data = value.data(using: .utf8) else { return false }
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: keychainService,
      kSecAttrAccount as String: key,
    ]
    SecItemDelete(query as CFDictionary)
    var item = query
    item[kSecValueData as String] = data
    item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
  }

  /// 从 iOS Keychain 删除指定键凭据（项不存在亦视为删除成功）
  private func deleteSecretFromKeychain(key: String) -> Bool {
    guard isSafeSecretKey(key) else { return false }
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: keychainService,
      kSecAttrAccount as String: key,
    ]
    let status = SecItemDelete(query as CFDictionary)
    return status == errSecSuccess || status == errSecItemNotFound
  }

  /// 将 Bearer Token 写入系统 Keychain（空串时清除旧凭据）
  private func saveTokenToKeychain(_ token: String) {
    _ = writeSecretToKeychain(key: keychainTokenAccount, value: token)
  }

  /// 为 WidgetKit / Live Activity 预提取精简状态摘要，避免扩展进程重复反序列化整棵快照
  private func persistLiveActivitySummary(snapshotJson: String, defaults: UserDefaults) {
    guard let data = snapshotJson.data(using: .utf8),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      return
    }
    let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
    let pet = root["pet"] as? [String: Any] ?? [:]
    let agentBridge = root["agentBridge"] as? [String: Any] ?? [:]
    let rawDecisions = root["pendingDecisions"] as? [[String: Any]] ?? []
    let activeDecisions = rawDecisions.filter { item in
      let expAt = (item["expiresAt"] as? NSNumber)?.int64Value ?? Int64.max
      return expAt > nowMs
    }
    let riskRank: (String) -> Int = { level in
      switch level {
      case "critical": return 4
      case "high": return 3
      case "medium": return 2
      default: return 1
      }
    }
    let top = activeDecisions.sorted { lhs, rhs in
      let lRank = riskRank((lhs["riskLevel"] as? String) ?? "low")
      let rRank = riskRank((rhs["riskLevel"] as? String) ?? "low")
      if lRank != rRank { return lRank > rRank }
      let lCreated = (lhs["createdAt"] as? NSNumber)?.int64Value ?? 0
      let rCreated = (rhs["createdAt"] as? NSNumber)?.int64Value ?? 0
      return lCreated < rCreated
    }.first
    let risk = (top?["riskLevel"] as? String) ?? "low"
    let summary: [String: Any] = [
      "petName": (pet["name"] as? String) ?? "釉丸",
      "expression": (root["expression"] as? String) ?? "idle",
      "pendingDecisionCount": activeDecisions.count,
      "topDecisionId": (top?["decisionId"] as? String) ?? "",
      "topDecisionTitle": (top?["title"] as? String) ?? "",
      "isHighRisk": risk == "high" || risk == "critical",
      "agentSummary": (agentBridge["currentTaskSummary"] as? String) ?? "",
      "updatedAt": nowMs,
    ]
    if let encoded = try? JSONSerialization.data(withJSONObject: summary),
       let text = String(data: encoded, encoding: .utf8) {
      defaults.set(text, forKey: "widget_summary_json")
    }
  }

  /// 离桌状态通过 iOS 系统 SFSpeechRecognizer 短时采集并转写本机麦克风语音
  private func capturePhoneVoice(maxDurationSec: Double, result: @escaping FlutterResult) {
    if voiceCaptureActive {
      result([
        "ok": false,
        "errorCode": "busy",
        "message": "本机语音收音正在进行中。",
      ])
      return
    }
    guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
          recognizer.isAvailable else {
      result([
        "ok": false,
        "errorCode": "unavailable",
        "message": "当前系统语音识别暂不可用，请稍后重试或改用文字输入。",
      ])
      return
    }

    SFSpeechRecognizer.requestAuthorization { [weak self] authStatus in
      guard authStatus == .authorized else {
        DispatchQueue.main.async {
          result([
            "ok": false,
            "errorCode": "permission_denied",
            "message": "未获得语音识别权限，请在系统设置中允许 Pocket Pet 使用语音识别。",
          ])
        }
        return
      }
      AVAudioSession.sharedInstance().requestRecordPermission { granted in
        DispatchQueue.main.async {
          guard granted else {
            result([
              "ok": false,
              "errorCode": "permission_denied",
              "message": "未获得麦克风权限，请在系统设置中允许 Pocket Pet 使用麦克风。",
            ])
            return
          }
          self?.runIosSpeechSession(
            recognizer: recognizer,
            maxDurationSec: maxDurationSec,
            result: result
          )
        }
      }
    }
  }

  private func runIosSpeechSession(
    recognizer: SFSpeechRecognizer,
    maxDurationSec: Double,
    result: @escaping FlutterResult
  ) {
    voiceCaptureActive = true
    var settled = false
    var latestTranscript = ""

    let finish: (Bool, String, String?) -> Void = { [weak self] ok, textOrMsg, code in
      guard !settled else { return }
      settled = true
      self?.speechTask?.cancel()
      self?.speechTask = nil
      if let engine = self?.speechAudioEngine {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
      }
      self?.speechAudioEngine = nil
      self?.voiceCaptureActive = false
      self?.ambientAudioConfigured = false
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
      if ok {
        result([
          "ok": true,
          "transcript": textOrMsg,
          "message": "已通过本机麦克风识别语音",
        ])
      } else {
        result([
          "ok": false,
          "errorCode": code ?? "failed",
          "message": textOrMsg,
        ])
      }
    }

    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.record, mode: .measurement, options: .duckOthers)
      try session.setActive(true, options: .notifyOthersOnDeactivation)

      let request = SFSpeechAudioBufferRecognitionRequest()
      request.shouldReportPartialResults = true
      let engine = AVAudioEngine()
      speechAudioEngine = engine
      let inputNode = engine.inputNode
      let format = inputNode.outputFormat(forBus: 0)
      inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
        request.append(buffer)
      }

      engine.prepare()
      try engine.start()

      speechTask = recognizer.recognitionTask(with: request) { recognitionResult, error in
        if let recognitionResult = recognitionResult {
          latestTranscript = recognitionResult.bestTranscription.formattedString
            .trimmingCharacters(in: .whitespacesAndNewlines)
          if recognitionResult.isFinal && !latestTranscript.isEmpty {
            DispatchQueue.main.async { finish(true, latestTranscript, nil) }
          }
        }
        if error != nil {
          DispatchQueue.main.async {
            if !latestTranscript.isEmpty {
              finish(true, latestTranscript, nil)
            } else {
              finish(false, "没有听清刚才的内容，请再试一次。", "empty")
            }
          }
        }
      }

      DispatchQueue.main.asyncAfter(deadline: .now() + maxDurationSec) {
        request.endAudio()
        if !latestTranscript.isEmpty {
          finish(true, latestTranscript, nil)
        } else {
          finish(false, "收音结束，未检测到清晰语音。", "empty")
        }
      }
    } catch {
      finish(false, "本机麦克风启动失败，请重试。", "audio_error")
    }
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

  /// 驱动 iPhone Taptic Engine 分级触觉脉冲，复用生成器实例以降低连点延迟
  private func playTapticPattern(patternKey: String) {
    switch patternKey {
    case "petTap":
      lightImpact.impactOccurred(intensity: 0.72)
      lightImpact.prepare()

    case "petCombo":
      selectionFeedback.selectionChanged()
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.065) { [weak self] in
        self?.lightImpact.impactOccurred(intensity: 0.9)
      }

    case "comboTickT2":
      lightImpact.impactOccurred(intensity: 0.82)
      lightImpact.prepare()

    case "comboTickT3":
      mediumImpact.impactOccurred(intensity: 0.78)
      mediumImpact.prepare()

    case "comboTickT4":
      mediumImpact.impactOccurred(intensity: 0.92)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.045) { [weak self] in
        self?.lightImpact.impactOccurred(intensity: 0.72)
      }

    case "comboTickT5":
      heavyImpact.impactOccurred(intensity: 0.9)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
        self?.mediumImpact.impactOccurred(intensity: 0.85)
      }

    case "sickShiver":
      lightImpact.impactOccurred(intensity: 0.55)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
        self?.lightImpact.impactOccurred(intensity: 0.55)
      }

    case "careFeed":
      lightImpact.impactOccurred()
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self] in
        self?.mediumImpact.impactOccurred()
      }

    case "careClean":
      selectionFeedback.selectionChanged()
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.055) { [weak self] in
        self?.lightImpact.impactOccurred()
      }

    case "coinDrop":
      for delay in [0.0, 0.045, 0.09] {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
          self?.selectionFeedback.selectionChanged()
        }
      }

    case "holdTickLight":
      selectionFeedback.selectionChanged()

    case "holdTickMedium":
      lightImpact.impactOccurred(intensity: 0.85)

    case "holdTickStrong":
      mediumImpact.impactOccurred(intensity: 0.9)

    case "holdConfirm":
      notificationFeedback.notificationOccurred(.success)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
        self?.heavyImpact.impactOccurred()
      }

    case "decisionDeny":
      notificationFeedback.notificationOccurred(.warning)

    case "levelUp":
      let steps: [(Double, UIImpactFeedbackGenerator)] = [
        (0.0, lightImpact),
        (0.06, lightImpact),
        (0.13, mediumImpact),
        (0.21, heavyImpact),
      ]
      for (delay, gen) in steps {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
          gen.impactOccurred()
        }
      }

    default:
      lightImpact.impactOccurred()
    }
  }

  /// 校验音效语义键仅含字母、数字与下划线，避免非法路径拼接
  private func isSafeSoundKey(_ key: String) -> Bool {
    guard !key.isEmpty, key.count <= 48 else { return false }
    for scalar in key.unicodeScalars {
      let ok = CharacterSet.alphanumerics.contains(scalar) || scalar == "_"
      if !ok { return false }
    }
    return true
  }

  /// 按需加载 Flutter 打包的窑瓷 WAV 资产到内存播放器池
  private func resolveSoundPlayer(for cueKey: String) -> AVAudioPlayer? {
    if let cached = soundPlayers[cueKey] {
      return cached
    }
    guard isSafeSoundKey(cueKey) else { return nil }
    let assetKey = FlutterDartProject.lookupKey(forAsset: "assets/sounds/sfx_\(cueKey).wav")
    guard let filePath = Bundle.main.path(forResource: assetKey, ofType: nil) else {
      return nil
    }
    let url = URL(fileURLWithPath: filePath)
    guard let player = try? AVAudioPlayer(contentsOf: url) else {
      return nil
    }
    player.prepareToPlay()
    soundPlayers[cueKey] = player
    return player
  }

  private func preloadCeramicSounds(cueKeys: [String]) {
    for key in cueKeys {
      _ = resolveSoundPlayer(for: key)
    }
  }

  /// 播放方向 A 窑瓷微声：默认使用 .ambient 遵循物理静音键并与背景音乐柔和混音，且绝不干扰录音
  private func playCeramicSound(
    cueKey: String,
    volume: Float,
    respectSilentMode: Bool
  ) -> Bool {
    if voiceCaptureActive { return false }
    let clampedVolume = max(0.0, min(1.0, volume))
    guard clampedVolume > 0.001, let player = resolveSoundPlayer(for: cueKey) else {
      return false
    }

    let desiredCategory: AVAudioSession.Category = respectSilentMode ? .ambient : .playback
    let session = AVAudioSession.sharedInstance()
    if !ambientAudioConfigured || session.category != desiredCategory {
      try? session.setCategory(desiredCategory, options: [.mixWithOthers])
      try? session.setActive(true)
      ambientAudioConfigured = true
    }

    player.volume = clampedVolume
    player.currentTime = 0
    return player.play()
  }

  // MARK: - 16kHz Mono PCM/WAV 通用录音（供内置 Sherpa-ONNX 或自定义 OpenAI 兼容 STT 使用）

  private func startIosPcmRecording(maxDurationSec: Int, result: @escaping FlutterResult) {
    if voiceCaptureActive || pcmRecordingActive {
      result([
        "ok": false,
        "errorCode": "busy",
        "message": "正在录音中，请先完成或取消当前收音。",
      ])
      return
    }

    AVAudioSession.sharedInstance().requestRecordPermission { [weak self] granted in
      DispatchQueue.main.async {
        guard let self = self else { return }
        guard granted else {
          result([
            "ok": false,
            "errorCode": "permission_denied",
            "message": "未获得麦克风权限，请在系统设置中允许 Pocket Pet 使用麦克风。",
          ])
          return
        }
        self.beginIosPcmEngine(maxDurationSec: maxDurationSec, result: result)
      }
    }
  }

  private func beginIosPcmEngine(maxDurationSec: Int, result: @escaping FlutterResult) {
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.record, mode: .measurement, options: .duckOthers)
      try session.setActive(true, options: .notifyOthersOnDeactivation)
      ambientAudioConfigured = false

      let engine = AVAudioEngine()
      let inputNode = engine.inputNode
      let inputFormat = inputNode.outputFormat(forBus: 0)
      guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
            let targetFormat = AVAudioFormat(
              commonFormat: .pcmFormatInt16,
              sampleRate: 16000,
              channels: 1,
              interleaved: true
            ),
            let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        result([
          "ok": false,
          "errorCode": "audio_error",
          "message": "当前设备音频输入格式不可用，无法启动录音。",
        ])
        return
      }

      pcmBufferLock.lock()
      pcmRecordedData.removeAll(keepingCapacity: true)
      pcmMaxBytes = 16000 * 2 * maxDurationSec
      pcmRecordingActive = true
      pcmBufferLock.unlock()

      let ratio = 16000.0 / inputFormat.sampleRate
      inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
        guard let self = self else { return }
        let outFrames = AVAudioFrameCount(max(64.0, ceil(Double(buffer.frameLength) * ratio) + 16.0))
        guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outFrames) else {
          return
        }
        var consumed = false
        var err: NSError?
        _ = converter.convert(to: converted, error: &err) { _, outStatus in
          if consumed {
            outStatus.pointee = .noDataNow
            return nil
          }
          consumed = true
          outStatus.pointee = .haveData
          return buffer
        }
        guard err == nil, converted.frameLength > 0, let channelPtr = converted.int16ChannelData else {
          return
        }
        let byteCount = Int(converted.frameLength) * 2
        self.pcmBufferLock.lock()
        if self.pcmRecordingActive && self.pcmRecordedData.count < self.pcmMaxBytes {
          let remaining = self.pcmMaxBytes - self.pcmRecordedData.count
          let appendCount = min(byteCount, remaining)
          if appendCount > 0 {
            self.pcmRecordedData.append(UnsafeRawPointer(channelPtr[0]).assumingMemoryBound(to: UInt8.self), count: appendCount)
          }
          if self.pcmRecordedData.count >= self.pcmMaxBytes {
            self.pcmRecordingActive = false
          }
        }
        self.pcmBufferLock.unlock()
      }

      engine.prepare()
      try engine.start()
      pcmAudioEngine = engine
      voiceCaptureActive = true
      result(["ok": true])
    } catch {
      pcmBufferLock.lock()
      pcmRecordingActive = false
      pcmRecordedData.removeAll(keepingCapacity: false)
      pcmBufferLock.unlock()
      pcmAudioEngine = nil
      voiceCaptureActive = false
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
      result([
        "ok": false,
        "errorCode": "audio_error",
        "message": "启动麦克风失败：\(error.localizedDescription)",
      ])
    }
  }

  private func stopIosPcmRecording(cancel: Bool, result: @escaping FlutterResult) {
    if let engine = pcmAudioEngine {
      engine.stop()
      engine.inputNode.removeTap(onBus: 0)
    }
    pcmAudioEngine = nil
    voiceCaptureActive = false
    ambientAudioConfigured = false
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)

    pcmBufferLock.lock()
    pcmRecordingActive = false
    let captured = cancel ? Data() : pcmRecordedData
    pcmRecordedData.removeAll(keepingCapacity: false)
    pcmBufferLock.unlock()

    if cancel {
      result([
        "ok": true,
        "cancelled": true,
      ])
      return
    }

    if captured.isEmpty {
      result([
        "ok": false,
        "errorCode": "empty",
        "message": "未采集到有效音频，请检查麦克风权限后重试。",
      ])
      return
    }

    let wavData = buildWavData(fromPcm16: captured, sampleRate: 16000)
    let durationMs = (captured.count * 1000) / (16000 * 2)
    result([
      "ok": true,
      "cancelled": false,
      "wavBytes": FlutterStandardTypedData(bytes: wavData),
      "durationMs": durationMs,
      "sampleRate": 16000,
    ])
  }

  private func buildWavData(fromPcm16 pcm: Data, sampleRate: Int) -> Data {
    let dataSize = UInt32(pcm.count)
    let byteRate = UInt32(sampleRate * 2)
    var header = Data(capacity: 44 + pcm.count)
    header.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // RIFF
    var chunkSize = (36 + dataSize).littleEndian
    header.append(Data(bytes: &chunkSize, count: 4))
    header.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // WAVE
    header.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // fmt 
    var subchunk1Size = UInt32(16).littleEndian
    header.append(Data(bytes: &subchunk1Size, count: 4))
    var audioFormat = UInt16(1).littleEndian
    header.append(Data(bytes: &audioFormat, count: 2))
    var numChannels = UInt16(1).littleEndian
    header.append(Data(bytes: &numChannels, count: 2))
    var sampleRateLe = UInt32(sampleRate).littleEndian
    header.append(Data(bytes: &sampleRateLe, count: 4))
    var byteRateLe = byteRate.littleEndian
    header.append(Data(bytes: &byteRateLe, count: 4))
    var blockAlign = UInt16(2).littleEndian
    header.append(Data(bytes: &blockAlign, count: 2))
    var bitsPerSample = UInt16(16).littleEndian
    header.append(Data(bytes: &bitsPerSample, count: 2))
    header.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // data
    var subchunk2Size = dataSize.littleEndian
    header.append(Data(bytes: &subchunk2Size, count: 4))
    header.append(pcm)
    return header
  }
}
