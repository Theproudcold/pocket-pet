import AVFoundation
import Cocoa
import FlutterMacOS
import UserNotifications

/// 负责 macOS 原生触感反馈、窑瓷微声缓存播放、语音播报与系统本地通知调度
final class MacNativeAudioNotifier {
  private let scheduleIdentifierPrefix = "pocketpet.sched."
  private let speechSynthesizer = AVSpeechSynthesizer()
  private var soundPlayers: [String: AVAudioPlayer] = [:]

  // MARK: - 触感、窑瓷音效与语音合成

  func playLinearHaptic() {
    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
  }

  func playCeramicSound(cueKey: String, volume: Float) -> Bool {
    let clamped = max(0.0, min(1.0, volume))
    guard clamped > 0.001, let player = resolveSoundPlayer(for: cueKey) else {
      return false
    }
    player.volume = clamped
    player.currentTime = 0
    return player.play()
  }

  func preloadSoundCues(_ cueKeys: [String]) {
    for key in cueKeys {
      _ = resolveSoundPlayer(for: key)
    }
  }

  func speakText(_ rawText: String) -> Bool {
    let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return false }
    if speechSynthesizer.isSpeaking {
      speechSynthesizer.stopSpeaking(at: .immediate)
    }
    let utterance = AVSpeechUtterance(string: text)
    utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
    utterance.rate = AVSpeechUtteranceDefaultSpeechRate
    speechSynthesizer.speak(utterance)
    return true
  }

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

  // MARK: - macOS 本地通知

  func getNotificationPermissionStatus(result: @escaping FlutterResult) {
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

  func requestNotificationPermission(result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { granted, _ in
      DispatchQueue.main.async { result(granted ? "granted" : "denied") }
    }
  }

  func openNotificationSettings() -> Bool {
    guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") else {
      return false
    }
    return NSWorkspace.shared.open(url)
  }

  func showLocalNotification(args: [String: Any], result: @escaping FlutterResult) {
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

  func syncScheduledNotifications(items: [[String: Any]], result: @escaping FlutterResult) {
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

  func cancelLocalNotification(identifier: String) {
    guard !identifier.isEmpty else { return }
    let center = UNUserNotificationCenter.current()
    let ids = [identifier, scheduleIdentifierPrefix + identifier]
    center.removePendingNotificationRequests(withIdentifiers: ids)
    center.removeDeliveredNotifications(withIdentifiers: ids)
  }

  func cancelAllLocalNotifications() {
    let center = UNUserNotificationCenter.current()
    center.removeAllPendingNotificationRequests()
    center.removeAllDeliveredNotifications()
  }

  func foregroundPresentationOptions() -> UNNotificationPresentationOptions {
    if #available(macOS 11.0, *) {
      return [.banner, .list, .sound]
    }
    return [.alert, .sound]
  }

  func extractRoute(from response: UNNotificationResponse) -> String? {
    guard let route = response.notification.request.content.userInfo["route"] as? String,
          !route.isEmpty else {
      return nil
    }
    return route
  }
}
