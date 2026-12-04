import Cocoa
import FlutterMacOS
import Security

/// 负责 macOS 本地桌面连接器（mac-bridge）探测、增量同步、后台进程托管及 Keychain 凭证管理
final class MacBridgeProcessManager {
  private let keychainService = "com.pocketpet.bridge"
  private let keychainTokenAccount = "bridge_bearer_token"
  private let logger: MacNativeLogger
  private let bridgeLaunchQueue = DispatchQueue(label: "com.pocketpet.bridge.launch")
  private var managedBridgeProcess: Process?

  init(logger: MacNativeLogger) {
    self.logger = logger
  }

  /// 应用启动时在后台同步内嵌桌面连接器至 `~/.pocket-pet/runtime/mac-bridge`
  func syncBundledBridgeInBackground() {
    bridgeLaunchQueue.async { [weak self] in
      _ = self?.syncBundledBridgeToStableRuntime()
    }
  }

  /// 读取本机 `~/.pocket-pet/bridge-config.json`（由桌面连接器生成，权限 0600）
  func loadLocalBridgeConfigDict() -> [String: Any]? {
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
  func stopManagedBridgeIfOwned() {
    if let proc = managedBridgeProcess, proc.isRunning {
      proc.terminate()
    }
    managedBridgeProcess = nil
  }

  /// 零终端命令开箱：自动检测本机桌面连接器是否在线，未运行时后台静默拉起并等待就绪后返回最新本地配对凭据
  func ensureLocalBridgeRunning(result: @escaping FlutterResult) {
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
        self.logger.append(level: "warn", category: "bridge", message: "未找到桌面连接器 dist/cli.js")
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
        self.logger.append(level: "warn", category: "bridge", message: "未检测到 Node.js 22+ 运行时")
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
      let logDir = self.logger.resolveDesktopLogDirURL()
      let logUrl = logDir.appendingPathComponent("mac-bridge-managed.log")
      self.logger.rotateLogFileIfNeeded(url: logUrl, maxBytes: 2 * 1024 * 1024)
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
        self.logger.append(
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
          self.logger.append(level: "info", category: "bridge", message: "macOS 宿主已自动拉起桌面连接器 (port \(latestPort))")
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

      self.logger.append(level: "warn", category: "bridge", message: "macOS 宿主等待桌面连接器启动超时")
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

  /// 从 macOS 传统钥匙串读取指定键的敏感凭据（兼容未签名本地构建，未找到或失败返回 nil）
  func readSecretFromKeychain(key: String) -> String? {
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
    if status != errSecSuccess && status != errSecItemNotFound {
      logger.append(
        level: "warn",
        category: "security",
        message: "macOS Keychain 读取凭据失败 (key=\(key), OSStatus=\(status))"
      )
    }
    guard status == errSecSuccess,
          let data = item as? Data,
          let text = String(data: data, encoding: .utf8) else {
      return nil
    }
    return text
  }

  /// 将敏感凭据写入 macOS 传统钥匙串（空字符串等价清理；失败返回 false 供上层降级）
  func writeSecretToKeychain(key: String, value: String) -> Bool {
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
    let status = SecItemAdd(item as CFDictionary, nil)
    if status != errSecSuccess {
      logger.append(
        level: "warn",
        category: "security",
        message: "macOS Keychain 保存凭据失败 (key=\(key), OSStatus=\(status))"
      )
      return false
    }
    return true
  }

  /// 从 macOS 钥匙串删除指定键凭据（项不存在亦视为删除成功）
  func deleteSecretFromKeychain(key: String) -> Bool {
    guard isSafeSecretKey(key) else { return false }
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: keychainService,
      kSecAttrAccount as String: key,
    ]
    let status = SecItemDelete(query as CFDictionary)
    if status != errSecSuccess && status != errSecItemNotFound {
      logger.append(
        level: "warn",
        category: "security",
        message: "macOS Keychain 删除凭据失败 (key=\(key), OSStatus=\(status))"
      )
      return false
    }
    return true
  }

  /// 将连接器 Bearer Token 安全存入 macOS Keychain（空值即清理）
  func saveTokenToKeychain(_ token: String) {
    _ = writeSecretToKeychain(key: keychainTokenAccount, value: token)
  }

  /// 仅允许通过系统浏览器打开校验通过的 http/https 链接
  func openValidatedUrl(_ rawUrl: String) -> Bool {
    guard let url = URL(string: rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)),
          let scheme = url.scheme?.lowercased(),
          scheme == "http" || scheme == "https" else {
      return false
    }
    return NSWorkspace.shared.open(url)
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
}
