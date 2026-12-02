import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../services/app_logger.dart';

/// Windows / Linux 桌面端基于 `dart:io` 的零依赖原子 JSON 持久化存储
/// （替代无官方实现的 sqflite，采用 `.tmp` 写入后原子替换防止掉电损坏存档）
class PetFileStore {
  PetFileStore({String? overridePath}) : _overridePath = overridePath;

  final String? _overridePath;

  bool get isSupported => resolveFilePath() != null;

  String? resolveFilePath() {
    final explicit = _overridePath?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;

    final env = Platform.environment;
    if (Platform.isWindows) {
      final localAppData = env['LOCALAPPDATA']?.trim();
      if (localAppData != null && localAppData.isNotEmpty) {
        return p.join(localAppData, 'PocketPet', 'pocket_pet_state.json');
      }
      final userProfile = env['USERPROFILE']?.trim();
      if (userProfile != null && userProfile.isNotEmpty) {
        return p.join(userProfile, '.pocket-pet', 'pocket_pet_state.json');
      }
      return null;
    }

    if (Platform.isLinux) {
      final xdgData = env['XDG_DATA_HOME']?.trim();
      if (xdgData != null && xdgData.isNotEmpty) {
        return p.join(xdgData, 'pocket-pet', 'pocket_pet_state.json');
      }
      final home = env['HOME']?.trim();
      if (home != null && home.isNotEmpty) {
        return p.join(
          home,
          '.local',
          'share',
          'pocket-pet',
          'pocket_pet_state.json',
        );
      }
      return null;
    }

    return null;
  }

  Future<Map<String, dynamic>?> readJsonMap() async {
    final targetPath = resolveFilePath();
    if (targetPath == null) return null;
    final file = File(targetPath);
    try {
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry(k.toString(), v));
      }
      return null;
    } catch (err) {
      // 文件损坏或不可读时不阻断启动，上层回落默认状态
      AppLogger.instance.warn('storage', '读取桌面存档 JSON 失败', error: err);
      return null;
    }
  }

  Future<void> writeJsonMap(Map<String, dynamic> data) async {
    final targetPath = resolveFilePath();
    if (targetPath == null) return;
    final targetFile = File(targetPath);
    final tmpFile = File('$targetPath.tmp');
    try {
      await targetFile.parent.create(recursive: true);
      final encoded = jsonEncode(data);
      await tmpFile.writeAsString(encoded, flush: true);
      await tmpFile.rename(targetPath);
    } catch (err) {
      AppLogger.instance.error('storage', '写入桌面存档 JSON 失败', error: err);
      // 清理残留临时文件，避免影响后续写入
      try {
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
      } catch (_) {
        // 忽略清理失败
      }
    }
  }
}

/// 解析当前用户主目录（Windows 优先 USERPROFILE，POSIX 优先 HOME）
String? resolveUserHomeDir({
  bool? isWindows,
  Map<String, String>? environment,
}) {
  final win = isWindows ?? Platform.isWindows;
  final env = environment ?? Platform.environment;
  final home = win
      ? (env['USERPROFILE']?.trim().isNotEmpty == true
          ? env['USERPROFILE']!.trim()
          : env['HOME']?.trim())
      : (env['HOME']?.trim().isNotEmpty == true
          ? env['HOME']!.trim()
          : env['USERPROFILE']?.trim());
  if (home == null || home.isEmpty) return null;
  return home;
}

/// 跨平台读取本机桌面连接器配置 `~/.pocket-pet/bridge-config.json`（Windows 使用 USERPROFILE）
Future<Map<String, dynamic>?> readLocalBridgeConfigFromHome({
  String? overridePath,
}) async {
  String? configPath = overridePath?.trim();
  if (configPath == null || configPath.isEmpty) {
    final home = resolveUserHomeDir();
    if (home == null) return null;
    configPath = p.join(home, '.pocket-pet', 'bridge-config.json');
  }

  final file = File(configPath);
  try {
    if (!await file.exists()) return null;
    final raw = await file.readAsString();
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    final root = decoded.map((k, v) => MapEntry(k.toString(), v));
    final token = (root['bearerToken'] as String?)?.trim() ?? '';
    if (token.isEmpty) return null;
    final port = (root['port'] as num?)?.toInt() ?? 18765;
    return {
      'baseUrl': 'http://127.0.0.1:$port',
      'bearerToken': token,
      'bridgeId': (root['bridgeId'] as String?) ?? '',
      'port': port,
    };
  } catch (_) {
    return null;
  }
}

/// 返回用户主目录下的稳定连接器运行目录：`~/.pocket-pet/runtime/mac-bridge`
String? resolveStableBridgeRuntimeDir({
  bool? isWindows,
  Map<String, String>? environment,
}) {
  final home = resolveUserHomeDir(
    isWindows: isWindows,
    environment: environment,
  );
  if (home == null) return null;
  return p.join(home, '.pocket-pet', 'runtime', 'mac-bridge');
}

String? _readTrimmedFileSync(String filePath) {
  try {
    final file = File(filePath);
    if (!file.existsSync()) return null;
    final text = file.readAsStringSync().trim();
    return text.isEmpty ? null : text;
  } catch (_) {
    return null;
  }
}

void _copyDirectoryRecursivelySync(Directory src, Directory dst) {
  dst.createSync(recursive: true);
  for (final entity in src.listSync(followLinks: false)) {
    final name = p.basename(entity.path);
    if (name == 'node_modules') continue;
    final targetPath = p.join(dst.path, name);
    if (entity is Directory) {
      _copyDirectoryRecursivelySync(entity, Directory(targetPath));
    } else if (entity is File) {
      entity.copySync(targetPath);
    }
  }
}

/// 将发行包随附的 `mac-bridge/` 按 `.bundle-stamp` 增量同步到 `~/.pocket-pet/runtime/mac-bridge`。
/// 目的：让外部 AI 工具（Claude Code / Cursor / Codex 等）固定引用稳定路径，
/// 避免桌面端覆盖升级或卸载重装后连接器路径失效；同步失败时静默返回 null 由调用方回退原路径。
String? syncBundledBridgeToStableDir({
  required String sourceBridgeRoot,
  bool? isWindows,
  Map<String, String>? environment,
  String? targetRootOverride,
}) {
  final win = isWindows ?? Platform.isWindows;
  final sourceDir = Directory(sourceBridgeRoot);
  if (!sourceDir.existsSync()) return null;
  if (!File(p.join(sourceBridgeRoot, 'dist', 'cli.js')).existsSync()) {
    return null;
  }

  final targetRoot = targetRootOverride?.trim().isNotEmpty == true
      ? targetRootOverride!.trim()
      : resolveStableBridgeRuntimeDir(
          isWindows: win,
          environment: environment,
        );
  if (targetRoot == null || targetRoot.isEmpty) return null;

  final normalizedSrc = p.normalize(p.absolute(sourceBridgeRoot));
  final normalizedDst = p.normalize(p.absolute(targetRoot));
  if (normalizedSrc == normalizedDst) return targetRoot;

  final nodeRel = p.join('runtime', win ? 'node.exe' : 'node');
  final sourceHasEmbeddedNode =
      File(p.join(sourceBridgeRoot, nodeRel)).existsSync();
  final sourceStamp = _readTrimmedFileSync(
    p.join(sourceBridgeRoot, '.bundle-stamp'),
  );
  final targetStamp = _readTrimmedFileSync(p.join(targetRoot, '.bundle-stamp'));
  final targetCliExists = File(p.join(targetRoot, 'dist', 'cli.js')).existsSync();
  final targetNodeOk = !sourceHasEmbeddedNode ||
      File(p.join(targetRoot, nodeRel)).existsSync();

  if (sourceStamp != null &&
      sourceStamp == targetStamp &&
      targetCliExists &&
      targetNodeOk) {
    return targetRoot;
  }

  final targetDir = Directory(targetRoot);
  final stagingDir = Directory('$targetRoot.tmp-$pid');
  final backupDir = Directory('$targetRoot.old-$pid');
  var movedOld = false;
  try {
    if (stagingDir.existsSync()) {
      stagingDir.deleteSync(recursive: true);
    }
    if (backupDir.existsSync()) {
      backupDir.deleteSync(recursive: true);
    }
    targetDir.parent.createSync(recursive: true);
    _copyDirectoryRecursivelySync(sourceDir, stagingDir);

    if (!win) {
      for (final rel in [
        p.join('dist', 'cli.js'),
        p.join('bin', 'mcp-server.mjs'),
        p.join('bin', 'claude-code-hook.mjs'),
        p.join('runtime', 'node'),
      ]) {
        final binPath = p.join(stagingDir.path, rel);
        if (File(binPath).existsSync()) {
          Process.runSync('chmod', ['+x', binPath]);
        }
      }
    }

    // 先移走旧目录再放入新目录，避免 Windows 文件锁导致半删损坏
    if (targetDir.existsSync()) {
      targetDir.renameSync(backupDir.path);
      movedOld = true;
    }
    try {
      stagingDir.renameSync(targetRoot);
    } catch (_) {
      if (movedOld && !targetDir.existsSync() && backupDir.existsSync()) {
        try {
          backupDir.renameSync(targetRoot);
        } catch (_) {}
      }
      rethrow;
    }
    if (movedOld && backupDir.existsSync()) {
      try {
        backupDir.deleteSync(recursive: true);
      } catch (_) {}
    }
    return targetRoot;
  } catch (_) {
    try {
      if (stagingDir.existsSync()) {
        stagingDir.deleteSync(recursive: true);
      }
    } catch (_) {}
    return null;
  }
}

String? _trySyncBundledCli(
  String bundledCliPath, {
  Map<String, String>? environment,
}) {
  final bridgeRoot = p.dirname(p.dirname(bundledCliPath));
  final syncedRoot = syncBundledBridgeToStableDir(
    sourceBridgeRoot: bridgeRoot,
    environment: environment,
  );
  if (syncedRoot == null) return null;
  final stableCli = p.join(syncedRoot, 'dist', 'cli.js');
  return File(stableCli).existsSync() ? stableCli : null;
}

/// 解析 Windows / Linux 桌面端内置或工作区内的连接器入口 `dist/cli.js`
String? resolveDesktopBridgeCliPath({
  String? resolvedExecutable,
  String? currentDirectory,
  Map<String, String>? environment,
  bool Function(String path)? fileExists,
}) {
  final env = environment ?? Platform.environment;
  final exists = fileExists ?? ((target) => File(target).existsSync());
  final candidates = <String>[];
  final bundledCandidates = <String>{};

  final explicitCli = env['POCKET_PET_BRIDGE_CLI']?.trim();
  if (explicitCli != null && explicitCli.isNotEmpty) {
    candidates.add(explicitCli);
  }
  final explicitRoot = env['POCKET_PET_BRIDGE_ROOT']?.trim();
  if (explicitRoot != null && explicitRoot.isNotEmpty) {
    candidates.add(p.join(explicitRoot, 'dist', 'cli.js'));
  }

  final exePath = resolvedExecutable ?? Platform.resolvedExecutable;
  final exeDir = exePath.isNotEmpty ? p.dirname(exePath) : '';
  if (exeDir.isNotEmpty) {
    // 发行包内嵌布局：<exeDir>/mac-bridge/dist/cli.js（与 macOS Resources/mac-bridge 统一）
    final primaryBundled = p.join(exeDir, 'mac-bridge', 'dist', 'cli.js');
    final secondaryBundled = p.join(exeDir, 'bridge', 'dist', 'cli.js');
    candidates.add(primaryBundled);
    candidates.add(secondaryBundled);
    bundledCandidates.add(primaryBundled);
    bundledCandidates.add(secondaryBundled);
  }

  final stableDir = resolveStableBridgeRuntimeDir(environment: env);
  if (stableDir != null) {
    candidates.add(p.join(stableDir, 'dist', 'cli.js'));
  }

  final searchRoots = <String>[
    if (exeDir.isNotEmpty) exeDir,
    currentDirectory ?? Directory.current.path,
  ];
  for (final root in searchRoots) {
    var cursor = p.normalize(root);
    for (var i = 0; i < 8; i++) {
      candidates.add(p.join(cursor, 'apps', 'mac-bridge', 'dist', 'cli.js'));
      final parent = p.dirname(cursor);
      if (parent == cursor) break;
      cursor = parent;
    }
  }

  for (final candidate in candidates) {
    if (candidate.isNotEmpty && exists(candidate)) {
      // 命中真实磁盘内嵌包时自动增量同步到稳定运行目录
      if (fileExists == null && bundledCandidates.contains(candidate)) {
        final stableCli = _trySyncBundledCli(candidate, environment: env);
        if (stableCli != null) return stableCli;
      }
      return candidate;
    }
  }
  return null;
}

/// 跨平台探测桌面端可用的 Node.js 可执行文件路径（优先连接器内嵌 runtime/node(.exe)）
Future<String?> resolveDesktopNodeExecutable({
  bool? isWindows,
  String? bridgeCliPath,
  Map<String, String>? environment,
  bool Function(String path)? fileExists,
  Future<String?> Function(String cmd)? lookupInPath,
}) async {
  final win = isWindows ?? Platform.isWindows;
  final env = environment ?? Platform.environment;
  final exists = fileExists ?? ((target) => File(target).existsSync());
  final candidates = <String>[];

  final explicitNode = env['POCKET_PET_NODE_BIN']?.trim();
  if (explicitNode != null && explicitNode.isNotEmpty) {
    candidates.add(explicitNode);
  }

  final nodeBinName = win ? 'node.exe' : 'node';
  if (bridgeCliPath != null && bridgeCliPath.trim().isNotEmpty) {
    final bridgeRoot = p.dirname(p.dirname(bridgeCliPath.trim()));
    candidates.add(p.join(bridgeRoot, 'runtime', nodeBinName));
  }
  final stableDir = resolveStableBridgeRuntimeDir(
    isWindows: win,
    environment: env,
  );
  if (stableDir != null) {
    candidates.add(p.join(stableDir, 'runtime', nodeBinName));
  }

  if (win) {
    final programFiles = env['ProgramFiles']?.trim();
    final programFilesX86 = env['ProgramFiles(x86)']?.trim();
    final localAppData = env['LOCALAPPDATA']?.trim();
    final nvmSymlink = env['NVM_SYMLINK']?.trim();
    final userProfile = env['USERPROFILE']?.trim();
    if (programFiles != null && programFiles.isNotEmpty) {
      candidates.add(p.join(programFiles, 'nodejs', 'node.exe'));
    }
    if (programFilesX86 != null && programFilesX86.isNotEmpty) {
      candidates.add(p.join(programFilesX86, 'nodejs', 'node.exe'));
    }
    if (localAppData != null && localAppData.isNotEmpty) {
      candidates.add(p.join(localAppData, 'Programs', 'nodejs', 'node.exe'));
    }
    if (nvmSymlink != null && nvmSymlink.isNotEmpty) {
      candidates.add(p.join(nvmSymlink, 'node.exe'));
    }
    if (userProfile != null && userProfile.isNotEmpty) {
      candidates.add(p.join(userProfile, '.volta', 'bin', 'node.exe'));
      candidates.add(
        p.join(userProfile, 'scoop', 'apps', 'nodejs', 'current', 'node.exe'),
      );
      candidates.add(
        p.join(userProfile, 'scoop', 'apps', 'nodejs-lts', 'current', 'node.exe'),
      );
    }
    candidates.add(r'C:\Program Files\nodejs\node.exe');
  } else {
    final home = env['HOME']?.trim() ?? '';
    candidates.addAll(const [
      '/opt/homebrew/bin/node',
      '/usr/local/bin/node',
      '/usr/bin/node',
    ]);
    if (home.isNotEmpty) {
      candidates.addAll([
        p.join(home, '.volta', 'bin', 'node'),
        p.join(home, '.fnm', 'current', 'bin', 'node'),
        p.join(home, '.asdf', 'shims', 'node'),
      ]);
      if (fileExists == null) {
        final nvmDir = Directory(p.join(home, '.nvm', 'versions', 'node'));
        try {
          if (nvmDir.existsSync()) {
            final versions = nvmDir
                .listSync()
                .whereType<Directory>()
                .map((d) => p.basename(d.path))
                .toList()
              ..sort();
            for (final ver in versions.reversed) {
              candidates.add(p.join(nvmDir.path, ver, 'bin', 'node'));
            }
          }
        } catch (_) {}
      }
    }
  }

  for (final candidate in candidates) {
    if (candidate.isNotEmpty && exists(candidate)) {
      return candidate;
    }
  }

  if (lookupInPath != null) {
    final found = await lookupInPath('node');
    if (found != null && found.trim().isNotEmpty && exists(found.trim())) {
      return found.trim();
    }
    return null;
  }

  try {
    final res = await Process.run(win ? 'where' : 'which', ['node']);
    if (res.exitCode == 0) {
      final firstLine = res.stdout
          .toString()
          .split(RegExp(r'\r?\n'))
          .map((e) => e.trim())
          .firstWhere((e) => e.isNotEmpty, orElse: () => '');
      if (firstLine.isNotEmpty && exists(firstLine)) {
        return firstLine;
      }
    }
  } catch (_) {}
  return null;
}

Future<bool> _defaultProbeLocalBridgeHealth(int port) async {
  final client = HttpClient()..connectionTimeout = const Duration(milliseconds: 500);
  try {
    final req = await client.getUrl(Uri.parse('http://127.0.0.1:$port/health'));
    final resp = await req.close().timeout(const Duration(milliseconds: 600));
    await resp.drain<void>();
    return resp.statusCode == 200;
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}

Future<bool> _defaultStartDetachedBridge(
  String nodePath,
  String cliPath,
  String workingDirectory,
) async {
  await Process.start(
    nodePath,
    [cliPath],
    workingDirectory: workingDirectory,
    mode: ProcessStartMode.detached,
  );
  return true;
}

/// Windows / Linux 桌面端免终端自动检测并静默拉起内置或工作区桌面连接器
Future<Map<String, dynamic>> ensureLocalBridgeRunningDesktop({
  String? bridgeConfigOverridePath,
  String? resolvedExecutable,
  String? currentDirectory,
  Map<String, String>? environment,
  bool Function(String path)? fileExists,
  Future<bool> Function(int port)? probeHealth,
  Future<String?> Function()? findNode,
  Future<bool> Function(String nodePath, String cliPath, String workingDirectory)?
      startDetached,
  Duration pollInterval = const Duration(milliseconds: 180),
  int maxWaitPolls = 25,
}) async {
  final probe = probeHealth ?? _defaultProbeLocalBridgeHealth;
  // 在连接或拉起连接器前先检查内嵌连接器是否需同步至 ~/.pocket-pet/runtime/mac-bridge
  if (fileExists == null) {
    resolveDesktopBridgeCliPath(
      resolvedExecutable: resolvedExecutable,
      currentDirectory: currentDirectory,
      environment: environment,
    );
  }

  final existingCfg = await readLocalBridgeConfigFromHome(
    overridePath: bridgeConfigOverridePath,
  );
  final initialPort = (existingCfg?['port'] as int?) ?? 18765;

  if (await probe(initialPort)) {
    final readyCfg = await readLocalBridgeConfigFromHome(
      overridePath: bridgeConfigOverridePath,
    );
    if (readyCfg != null) {
      return {
        'ok': true,
        'started': false,
        'running': true,
        'config': readyCfg,
        'message': '已自动发现并连接本机桌面连接器',
      };
    }
  }

  final cliPath = resolveDesktopBridgeCliPath(
    resolvedExecutable: resolvedExecutable,
    currentDirectory: currentDirectory,
    environment: environment,
    fileExists: fileExists,
  );
  if (cliPath == null) {
    AppLogger.instance.warn('bridge', '未找到本机桌面连接器构建产物 dist/cli.js');
    return const {
      'ok': false,
      'started': false,
      'running': false,
      'message':
          '未找到本机桌面连接器构建产物，请确认发行包内包含 mac-bridge/ 或运行 `pnpm --filter @pocket-pet/mac-bridge build`',
    };
  }

  final nodePath = await (findNode != null
      ? findNode()
      : resolveDesktopNodeExecutable(
          bridgeCliPath: cliPath,
          environment: environment,
          fileExists: fileExists,
        ));
  if (nodePath == null) {
    AppLogger.instance.warn('bridge', '未检测到 Node.js 22+ 运行时，无法拉起桌面连接器');
    return const {
      'ok': false,
      'started': false,
      'running': false,
      'message': '未检测到 Node.js 运行时，请先安装 Node.js 22+ 后再启动桌面连接器',
    };
  }

  final workingDir = p.dirname(p.dirname(cliPath));
  final launcher = startDetached ?? _defaultStartDetachedBridge;
  try {
    final launched = await launcher(nodePath, cliPath, workingDir);
    if (!launched) {
      AppLogger.instance.warn('bridge', '后台拉起桌面连接器返回 false');
      return const {
        'ok': false,
        'started': false,
        'running': false,
        'message': '后台拉起桌面连接器失败，请检查 Node.js 执行权限',
      };
    }
  } catch (e) {
    AppLogger.instance.error('bridge', '后台拉起桌面连接器异常', error: e);
    return {
      'ok': false,
      'started': false,
      'running': false,
      'message': '后台拉起桌面连接器失败：$e',
    };
  }

  for (var i = 0; i < maxWaitPolls; i++) {
    if (pollInterval > Duration.zero) {
      await Future<void>.delayed(pollInterval);
    }
    final latestCfg = await readLocalBridgeConfigFromHome(
      overridePath: bridgeConfigOverridePath,
    );
    final latestPort = (latestCfg?['port'] as int?) ?? initialPort;
    if (latestCfg != null && await probe(latestPort)) {
      AppLogger.instance.info(
        'bridge',
        '桌面端已自动拉起本机桌面连接器',
        fields: {'port': latestPort},
      );
      return {
        'ok': true,
        'started': true,
        'running': true,
        'config': latestCfg,
        'message': '已自动启动并连接本机桌面连接器',
      };
    }
  }

  AppLogger.instance.warn(
    'bridge',
    '桌面连接器启动等待超时',
    fields: {'port': initialPort, 'maxWaitPolls': maxWaitPolls},
  );
  return const {
    'ok': false,
    'started': false,
    'running': false,
    'message': '桌面连接器启动超时，请检查本机端口或运行 `pnpm quickstart`',
  };
}
