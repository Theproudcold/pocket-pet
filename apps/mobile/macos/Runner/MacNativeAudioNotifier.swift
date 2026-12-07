import AVFoundation
import Cocoa
import FlutterMacOS
import UserNotifications

/// 负责 macOS 原生触感反馈、窑瓷微声缓存播放、语音播报、16kHz 麦克风录音与系统本地通知调度
final class MacNativeAudioNotifier {
  private let scheduleIdentifierPrefix = "pocketpet.sched."
  private let speechSynthesizer = AVSpeechSynthesizer()
  private var soundPlayers: [String: AVAudioPlayer] = [:]
  private var pcmAudioEngine: AVAudioEngine?
  private let pcmBufferLock = NSLock()
  private var pcmRecordedData = Data()
  private var pcmRecordingActive = false
  private var pcmMaxBytes = 16000 * 2 * 15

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

  // MARK: - 16kHz Mono PCM/WAV 录音

  func startAudioRecording(maxDurationSec: Int, result: @escaping FlutterResult) {
    let safeSec = max(1, min(30, maxDurationSec))
    pcmBufferLock.lock()
    let alreadyActive = pcmRecordingActive
    pcmBufferLock.unlock()
    if alreadyActive {
      result([
        "ok": false,
        "errorCode": "busy",
        "message": "正在录音中，请先完成或取消当前收音。",
      ])
      return
    }

    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized:
      beginMacPcmEngine(maxDurationSec: safeSec, result: result)
    case .notDetermined:
      AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
        DispatchQueue.main.async {
          guard let self = self else { return }
          if granted {
            self.beginMacPcmEngine(maxDurationSec: safeSec, result: result)
          } else {
            result([
              "ok": false,
              "errorCode": "permission_denied",
              "message": "未获得麦克风权限，请在「系统设置 → 隐私与安全性 → 麦克风」允许 Pocket Pet。",
            ])
          }
        }
      }
    case .denied, .restricted:
      result([
        "ok": false,
        "errorCode": "permission_denied",
        "message": "未获得麦克风权限，请在「系统设置 → 隐私与安全性 → 麦克风」允许 Pocket Pet。",
      ])
    @unknown default:
      result([
        "ok": false,
        "errorCode": "permission_denied",
        "message": "系统未授予麦克风权限。",
      ])
    }
  }

  private func beginMacPcmEngine(maxDurationSec: Int, result: @escaping FlutterResult) {
    do {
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
        result([
          "ok": false,
          "errorCode": "audio_error",
          "message": "未检测到可用的 macOS 音频输入设备。",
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
            self.pcmRecordedData.append(
              UnsafeRawPointer(channelPtr[0]).assumingMemoryBound(to: UInt8.self),
              count: appendCount
            )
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
      result(["ok": true])
    } catch {
      pcmBufferLock.lock()
      pcmRecordingActive = false
      pcmRecordedData.removeAll(keepingCapacity: false)
      pcmBufferLock.unlock()
      pcmAudioEngine = nil
      result([
        "ok": false,
        "errorCode": "audio_error",
        "message": "启动麦克风失败：\(error.localizedDescription)",
      ])
    }
  }

  func stopAudioRecording(cancel: Bool, result: @escaping FlutterResult) {
    if let engine = pcmAudioEngine {
      engine.stop()
      engine.inputNode.removeTap(onBus: 0)
    }
    pcmAudioEngine = nil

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
        "message": "未采集到有效音频，请检查系统输入设备与麦克风权限。",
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
    header.append(contentsOf: [0x52, 0x49, 0x46, 0x46])
    var chunkSize = (36 + dataSize).littleEndian
    header.append(Data(bytes: &chunkSize, count: 4))
    header.append(contentsOf: [0x57, 0x41, 0x56, 0x45])
    header.append(contentsOf: [0x66, 0x6D, 0x74, 0x20])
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
    header.append(contentsOf: [0x64, 0x61, 0x74, 0x61])
    var subchunk2Size = dataSize.littleEndian
    header.append(Data(bytes: &subchunk2Size, count: 4))
    header.append(pcm)
    return header
  }
}
