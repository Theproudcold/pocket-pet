import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'app_log_sanitizer.dart';

String? _resolveHomeDir({String? homeOverride}) {
  final explicit = homeOverride?.trim();
  if (explicit != null && explicit.isNotEmpty) return explicit;
  final env = Platform.environment;
  final raw = Platform.isWindows
      ? (env['USERPROFILE']?.trim().isNotEmpty == true
          ? env['USERPROFILE']!.trim()
          : env['HOME']?.trim())
      : (env['HOME']?.trim().isNotEmpty == true
          ? env['HOME']!.trim()
          : env['USERPROFILE']?.trim());
  if (raw == null || raw.isEmpty) return null;
  return raw;
}

/// 解析桌面端默认日志目录（macOS/Linux: ~/.pocket-pet/logs；Windows: %LOCALAPPDATA%\PocketPet\logs）
/// 在 `flutter test` 环境下且未显式传入 `homeOverride` 时返回 null，避免测试污染宿主机目录。
String? resolveDefaultDesktopLogDir({String? homeOverride}) {
  final env = Platform.environment;
  if (homeOverride == null && env['FLUTTER_TEST'] == 'true') {
    return null;
  }
  if (Platform.isWindows && homeOverride == null) {
    final localAppData = env['LOCALAPPDATA']?.trim();
    if (localAppData != null && localAppData.isNotEmpty) {
      return p.join(localAppData, 'PocketPet', 'logs');
    }
  }
  final home = _resolveHomeDir(homeOverride: homeOverride);
  if (home == null) return null;
  return p.join(home, '.pocket-pet', 'logs');
}

/// 基于 `dart:io` 的串行队列化滚动 JSONL 日志落盘器（任何磁盘异常静默吸收，绝不反哺递归日志）
class AppLogFileSink {
  AppLogFileSink({
    required String directoryPath,
    this.fileName = 'app.jsonl',
    int maxBytes = 1024 * 1024,
    int maxFiles = 3,
  })  : _directoryPath = directoryPath,
        _maxBytes = maxBytes < 2048 ? 2048 : maxBytes,
        _maxFiles = maxFiles < 1 ? 1 : (maxFiles > 8 ? 8 : maxFiles);

  final String _directoryPath;
  final String fileName;
  final int _maxBytes;
  final int _maxFiles;

  final List<String> _pendingLines = [];
  Future<void>? _inFlight;
  bool _clearing = false;

  String get filePath => p.join(_directoryPath, fileName);

  String _archivePath(int index) {
    final dot = fileName.lastIndexOf('.');
    final archiveName = dot > 0
        ? '${fileName.substring(0, dot)}.$index${fileName.substring(dot)}'
        : '$fileName.$index';
    return p.join(_directoryPath, archiveName);
  }

  void appendLine(String line) {
    if (_clearing) return;
    _pendingLines.add(line);
    _scheduleDrain();
  }

  void _scheduleDrain() {
    if (_inFlight != null || _clearing) return;
    late final Future<void> future;
    future = _drain().whenComplete(() {
      if (identical(_inFlight, future)) {
        _inFlight = null;
      }
      if (_pendingLines.isNotEmpty && !_clearing) {
        _scheduleDrain();
      }
    });
    _inFlight = future;
  }

  Future<void> _drain() async {
    while (_pendingLines.isNotEmpty && !_clearing) {
      final lines = List<String>.from(_pendingLines);
      _pendingLines.clear();
      if (lines.isEmpty) continue;
      try {
        final dir = Directory(_directoryPath);
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        await _rotateIfNeeded();
        final file = File(filePath);
        var currentSize = await file.exists() ? await file.length() : 0;
        final buffer = StringBuffer();
        var bufferBytes = 0;

        for (final line in lines) {
          final entryText = '$line\n';
          final lineBytes = utf8.encode(entryText).length;
          if (currentSize + bufferBytes > 0 &&
              currentSize + bufferBytes + lineBytes > _maxBytes) {
            if (bufferBytes > 0) {
              await file.writeAsString(
                buffer.toString(),
                mode: FileMode.append,
                flush: true,
              );
              buffer.clear();
              bufferBytes = 0;
            }
            await _rotateArchives();
            currentSize = 0;
          }
          buffer.write(entryText);
          bufferBytes += lineBytes;
        }

        if (bufferBytes > 0) {
          await file.writeAsString(
            buffer.toString(),
            mode: FileMode.append,
            flush: true,
          );
        }
      } catch (_) {
        // 磁盘写失败不阻断业务也不递归记录日志
      }
    }
  }

  Future<void> _rotateIfNeeded() async {
    try {
      final current = File(filePath);
      if (!await current.exists()) return;
      final size = await current.length();
      if (size < _maxBytes) return;
      await _rotateArchives();
    } catch (_) {
      // 忽略轮转异常
    }
  }

  Future<void> _rotateArchives() async {
    for (var i = _maxFiles; i >= 1; i--) {
      final src = File(i == 1 ? filePath : _archivePath(i - 1));
      final dst = File(_archivePath(i));
      if (await src.exists()) {
        if (await dst.exists()) {
          await dst.delete();
        }
        await src.rename(dst.path);
      }
    }
  }

  Future<void> flush() async {
    final pending = _inFlight;
    if (pending != null) {
      await pending;
    }
  }

  /// 按最新在前的顺序读取最近 JSONL 原始行（跨当前文件与轮转归档）
  Future<List<String>> readRecentLines({int limit = 250}) async {
    await flush();
    final safeLimit = limit.clamp(1, 2000);
    final files = <String>[
      filePath,
      for (var i = 1; i <= _maxFiles; i++) _archivePath(i),
    ];

    final out = <String>[];
    for (final path in files) {
      if (out.length >= safeLimit) break;
      try {
        final file = File(path);
        if (!await file.exists()) continue;
        final content = await file.readAsString();
        final lines = content.split('\n');
        for (var i = lines.length - 1; i >= 0; i--) {
          final line = lines[i].trim();
          if (line.isEmpty) continue;
          out.add(line);
          if (out.length >= safeLimit) break;
        }
      } catch (_) {
        // 单个归档不可读时继续读取其余文件
      }
    }
    return out;
  }

  Future<void> clear() async {
    _pendingLines.clear();
    _clearing = true;
    try {
      await flush();
      final targets = <String>[
        filePath,
        for (var i = 1; i <= _maxFiles; i++) _archivePath(i),
      ];
      for (final target in targets) {
        try {
          final f = File(target);
          if (await f.exists()) {
            await f.delete();
          }
        } catch (_) {}
      }
    } finally {
      _clearing = false;
    }
  }
}

/// 从桌面日志目录读取指定文件的最后 maxBytes 字节并按行脱敏
Future<String?> _readSanitizedTail(String filePath, {int maxBytes = 32 * 1024}) async {
  try {
    final file = File(filePath);
    if (!await file.exists()) return null;
    final len = await file.length();
    if (len <= 0) return null;
    final start = len > maxBytes ? len - maxBytes : 0;
    final raf = await file.open(mode: FileMode.read);
    try {
      await raf.setPosition(start);
      final bytes = await raf.read(len - start);
      var text = utf8.decode(bytes, allowMalformed: true);
      if (start > 0) {
        final firstNl = text.indexOf('\n');
        if (firstNl >= 0) {
          text = text.substring(firstNl + 1);
        }
      }
      final lines = text
          .split('\n')
          .map((l) => AppLogSanitizer.sanitizeText(l, maxLength: 1500))
          .where((l) => l.trim().isNotEmpty)
          .toList();
      if (lines.isEmpty) return null;
      return lines.join('\n');
    } finally {
      await raf.close();
    }
  } catch (_) {
    return null;
  }
}

/// 仅桌面端（macOS/Windows/Linux）读取本机 `~/.pocket-pet/logs/` 下的桌面连接器与守护进程日志尾部
Future<Map<String, String>> readLocalDesktopBridgeLogs({
  String? homeOverride,
}) async {
  if (homeOverride == null && Platform.environment['FLUTTER_TEST'] == 'true') {
    return const {};
  }
  if (!Platform.isMacOS && !Platform.isWindows && !Platform.isLinux && homeOverride == null) {
    return const {};
  }
  final home = _resolveHomeDir(homeOverride: homeOverride);
  if (home == null) return const {};
  final bridgeLogDir = p.join(home, '.pocket-pet', 'logs');
  final candidates = <String, String>{
    'bridgeJsonl': p.join(bridgeLogDir, 'bridge.jsonl'),
    'managedBridge': p.join(bridgeLogDir, 'mac-bridge-managed.log'),
    'bridgeStdout': p.join(bridgeLogDir, 'mac-bridge.out.log'),
    'bridgeStderr': p.join(bridgeLogDir, 'mac-bridge.err.log'),
    'mcpStdio': p.join(bridgeLogDir, 'mcp-stdio.jsonl'),
  };

  final result = <String, String>{};
  for (final entry in candidates.entries) {
    final tail = await _readSanitizedTail(entry.value);
    if (tail != null && tail.isNotEmpty) {
      result[entry.key] = tail;
    }
  }
  return result;
}

/// 将诊断排查包写入桌面端本地导出目录，返回实际落地路径
Future<String?> writeDesktopDiagnosticBundleFile({
  required String fileName,
  required String content,
  String? overrideDirectory,
}) async {
  final baseDir = overrideDirectory?.trim().isNotEmpty == true
      ? overrideDirectory!.trim()
      : resolveDefaultDesktopLogDir();
  if (baseDir == null || baseDir.isEmpty) return null;

  final exportDir = Directory(p.join(baseDir, 'exports'));
  final target = File(p.join(exportDir.path, fileName));
  final tmp = File('${target.path}.tmp');
  try {
    await exportDir.create(recursive: true);
    await tmp.writeAsString(content, flush: true);
    await tmp.rename(target.path);
    return target.path;
  } catch (_) {
    try {
      if (await tmp.exists()) {
        await tmp.delete();
      }
    } catch (_) {}
    return null;
  }
}
