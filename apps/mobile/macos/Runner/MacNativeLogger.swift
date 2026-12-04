import Foundation

/// macOS 原生侧脱敏 JSONL 日志与日志目录管理器（串行队列写入、按 512 KB 滚动保留 1 份归档）
final class MacNativeLogger {
  private let queue = DispatchQueue(label: "com.pocketpet.native-logger")

  /// 返回用户桌面日志目录 `~/.pocket-pet/logs`（不存在时自动创建）
  func resolveDesktopLogDirURL() -> URL {
    let fm = FileManager.default
    let dir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".pocket-pet/logs")
    if !fm.fileExists(atPath: dir.path) {
      try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    return dir
  }

  /// 超出阈值时滚动保留 1 份 `.1.<ext>` 归档
  func rotateLogFileIfNeeded(url: URL, maxBytes: UInt64) {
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

  /// 与 TS / Dart / Kotlin 严格对齐的日志敏感信息与系统路径预编译脱敏规则
  private static let sanitizeRules: [(NSRegularExpression, String)] = {
    let specs: [(String, String, NSRegularExpression.Options)] = [
      (#"\bBearer\s+[A-Za-z0-9._~+/=-]+"#, "Bearer ***REDACTED***", [.caseInsensitive]),
      (#"\bpp_[A-Za-z0-9_-]{6,}\b"#, "pp_***REDACTED***", []),
      (#"\bsk-[A-Za-z0-9_-]{8,}\b"#, "sk-***REDACTED***", []),
      (#"\bAIza[0-9A-Za-z_-]{20,}\b"#, "***REDACTED***", []),
      (#"\bghp_[A-Za-z0-9_-]{20,}\b"#, "***REDACTED***", []),
      (#"\bgsk_[A-Za-z0-9_-]{20,}\b"#, "***REDACTED***", []),
      (#"\bxox[baprs]-[A-Za-z0-9-]+\b"#, "***REDACTED***", []),
      (#"([?&](?:token|api_key|apikey|key|secret|password|auth)=)[^&\s]+"#, "$1***REDACTED***", [.caseInsensitive]),
      (##"("(?:bearerToken|apiKey|cloudApiKey|token|password|secret|authorization|x-api-key)"\s*:\s*")([^"]*)(")"##, "$1***REDACTED***$3", [.caseInsensitive]),
      (##"/Users/[^/\s"'`]+"##, "/Users/<USER>", []),
      (##"/home/[^/\s"'`]+"##, "/home/<USER>", []),
      (##"([A-Za-z]:\\Users\\)[^\\\s"'`]+"##, "$1<USER>", []),
    ]
    return specs.compactMap { pattern, replacement, options in
      guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
        return nil
      }
      return (regex, replacement)
    }
  }()

  /// 脱敏 macOS 原生侧异常描述、凭据前缀、Query/JSON 内联密钥与系统用户名路径，避免敏感信息落盘
  func sanitizeLogText(_ raw: String, maxLength: Int = 1000) -> String {
    var out = raw
    for (re, replacement) in Self.sanitizeRules {
      let range = NSRange(out.startIndex..., in: out)
      out = re.stringByReplacingMatches(
        in: out,
        options: [],
        range: range,
        withTemplate: replacement
      )
    }
    if maxLength > 0 && out.count > maxLength {
      out = "\(out.prefix(maxLength))…(truncated)"
    }
    return out
  }

  /// 串行写入 macOS 原生侧 JSONL 日志（按 512 KB 滚动保留 1 个归档）
  func append(level: String, category: String, message: String) {
    let ts = Int64(Date().timeIntervalSince1970 * 1000.0)
    let safeMessage = sanitizeLogText(message)
    queue.async { [weak self] in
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

  /// 在串行队列中异步读取最近若干条原生日志并回到主线程回调
  func readLogsAsync(limit: Int, completion: @escaping ([[String: Any]]) -> Void) {
    queue.async { [weak self] in
      let entries = self?.readMacNativeLogsSync(limit: limit) ?? []
      DispatchQueue.main.async {
        completion(entries)
      }
    }
  }

  /// 在串行队列中异步清空原生日志文件并回到主线程回调
  func clearLogsAsync(completion: @escaping () -> Void) {
    queue.async { [weak self] in
      self?.clearMacNativeLogsSync()
      DispatchQueue.main.async {
        completion()
      }
    }
  }

  private func readMacNativeLogsSync(limit: Int) -> [[String: Any]] {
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

  private func clearMacNativeLogsSync() {
    let fm = FileManager.default
    let logDir = resolveDesktopLogDirURL()
    for name in ["macos-native.jsonl", "macos-native.1.jsonl"] {
      try? fm.removeItem(at: logDir.appendingPathComponent(name))
    }
  }
}
