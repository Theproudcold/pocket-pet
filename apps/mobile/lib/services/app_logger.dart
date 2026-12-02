import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'app_log_sanitizer.dart';
import 'app_log_storage_stub.dart'
    if (dart.library.io) 'app_log_storage_io.dart';

/// 移动端与桌面端统一运行日志级别
enum AppLogLevel {
  debug(10, 'DEBUG', 'debug'),
  info(20, 'INFO', 'info'),
  warn(30, 'WARN', 'warn'),
  error(40, 'ERROR', 'error');

  const AppLogLevel(this.weight, this.badge, this.wireValue);

  final int weight;
  final String badge;
  final String wireValue;

  static AppLogLevel fromWire(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'debug':
        return AppLogLevel.debug;
      case 'warn':
      case 'warning':
        return AppLogLevel.warn;
      case 'error':
        return AppLogLevel.error;
      case 'info':
      default:
        return AppLogLevel.info;
    }
  }
}

/// 单条全链路脱敏运行日志条目（Flutter 与原生侧 JSONL 通用）
class AppLogEntry {
  const AppLogEntry({
    required this.ts,
    required this.level,
    required this.source,
    required this.category,
    required this.message,
    this.sessionId,
    this.fields,
  });

  final int ts;
  final AppLogLevel level;
  final String source;
  final String category;
  final String message;
  final String? sessionId;
  final Map<String, Object?>? fields;

  Map<String, dynamic> toJson() => {
        'ts': ts,
        'level': level.wireValue,
        'source': source,
        'category': category,
        'message': message,
        if (sessionId != null) 'sessionId': sessionId,
        if (fields != null && fields!.isNotEmpty) 'fields': fields,
      };

  static AppLogEntry? tryFromJson(Map<String, dynamic> json) {
    final ts = (json['ts'] as num?)?.toInt() ?? (json['timestamp'] as num?)?.toInt();
    final msg = json['message'] as String?;
    final cat = json['category'] as String?;
    if (ts == null || msg == null || cat == null) return null;
    final rawFields = json['fields'];
    Map<String, Object?>? fields;
    if (rawFields is Map) {
      fields = AppLogSanitizer.sanitizeFields(
        rawFields.map((k, v) => MapEntry(k.toString(), v)),
      );
    }
    return AppLogEntry(
      ts: ts,
      level: AppLogLevel.fromWire(json['level'] as String?),
      source: AppLogSanitizer.sanitizeText(
        (json['source'] as String?) ?? 'flutter',
        maxLength: 48,
      ),
      category: AppLogSanitizer.sanitizeText(cat, maxLength: 48),
      message: AppLogSanitizer.sanitizeText(msg),
      sessionId: json['sessionId'] as String?,
      fields: fields,
    );
  }

  String formatLine() {
    final dt = DateTime.fromMillisecondsSinceEpoch(ts).toIso8601String();
    final extra =
        fields != null && fields!.isNotEmpty ? ' ${jsonEncode(fields)}' : '';
    return '[$dt] [${level.badge}] [$source/$category] $message$extra';
  }
}

/// 跨端主屏与桌面端统一脱敏日志管理器：
/// - 默认仅记录 info 及以上，支持动态开启 debug 调试日志；
/// - 内存环形缓冲（默认 500 条）+ 可选异步滚动 JSONL 落盘（单测不调用 initializeFileSink 即零磁盘副作用）；
/// - 统一全局异常捕获入口（FlutterError.onError + PlatformDispatcher.instance.onError）。
class AppLogger {
  AppLogger({
    int maxMemoryEntries = 500,
    String? sessionId,
    int Function()? nowProvider,
  })  : _maxMemoryEntries = maxMemoryEntries,
        sessionId = sessionId ?? _generateSessionId(),
        _nowProvider = nowProvider ?? (() => DateTime.now().millisecondsSinceEpoch);

  static final AppLogger instance = AppLogger();

  final int _maxMemoryEntries;
  final String sessionId;
  final int Function() _nowProvider;
  final List<AppLogEntry> _entries = <AppLogEntry>[];
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  AppLogLevel _minLevel = AppLogLevel.info;
  AppLogFileSink? _fileSink;
  String? _logDirectoryPath;
  bool _globalHandlersInstalled = false;

  static String _generateSessionId() {
    final rng = math.Random();
    final buf = StringBuffer();
    for (var i = 0; i < 8; i++) {
      buf.write(rng.nextInt(16).toRadixString(16));
    }
    return buf.toString();
  }

  AppLogLevel get minLevel => _minLevel;

  bool get isDebugEnabled => _minLevel == AppLogLevel.debug;

  String? get logDirectoryPath => _logDirectoryPath;

  String? get logFilePath => _fileSink?.filePath;

  void setDebugEnabled(bool enabled) {
    final next = enabled ? AppLogLevel.debug : AppLogLevel.info;
    if (_minLevel == next) return;
    _minLevel = next;
    info('system', enabled ? '已开启详细调试日志 (Debug)' : '已关闭详细调试日志，切回标准日志级别');
  }

  /// 初始化磁盘 JSONL 滚动落盘器（幂等；同一目录重复调用不重建）
  void initializeFileSink({String? directoryPath}) {
    final resolved = directoryPath?.trim().isNotEmpty == true
        ? directoryPath!.trim()
        : resolveDefaultDesktopLogDir();
    if (resolved == null || resolved.isEmpty) return;
    if (_fileSink != null && _logDirectoryPath == resolved) return;
    _logDirectoryPath = resolved;
    _fileSink = AppLogFileSink(
      directoryPath: resolved,
      fileName: 'app.jsonl',
      maxBytes: 1024 * 1024,
      maxFiles: 3,
    );
  }

  /// 挂接全局未捕获 Flutter 框架异常与平台异步异常，保留原有回调行为
  void installGlobalErrorHandlers({String entryName = 'main'}) {
    if (_globalHandlersInstalled) return;
    _globalHandlersInstalled = true;

    final previousFlutterError = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      error(
        'crash',
        'Flutter 框架异常 ($entryName)：${details.exceptionAsString()}',
        error: details.exception,
        stackTrace: details.stack,
        fields: {
          'entry': entryName,
          if (details.library != null) 'library': details.library,
        },
      );
      if (previousFlutterError != null) {
        previousFlutterError(details);
      } else {
        FlutterError.presentError(details);
      }
    };

    final previousPlatformError = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (Object err, StackTrace st) {
      error(
        'crash',
        '未捕获平台异常 ($entryName)',
        error: err,
        stackTrace: st,
        fields: {'entry': entryName},
      );
      if (previousPlatformError != null) {
        return previousPlatformError(err, st);
      }
      return false;
    };
  }

  void debug(
    String category,
    String message, {
    Map<String, Object?>? fields,
  }) =>
      log(AppLogLevel.debug, category, message, fields: fields);

  void info(
    String category,
    String message, {
    Map<String, Object?>? fields,
  }) =>
      log(AppLogLevel.info, category, message, fields: fields);

  void warn(
    String category,
    String message, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?>? fields,
  }) =>
      log(
        AppLogLevel.warn,
        category,
        message,
        error: error,
        stackTrace: stackTrace,
        fields: fields,
      );

  void error(
    String category,
    String message, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?>? fields,
  }) =>
      log(
        AppLogLevel.error,
        category,
        message,
        error: error,
        stackTrace: stackTrace,
        fields: fields,
      );

  void log(
    AppLogLevel level,
    String category,
    String message, {
    String source = 'flutter',
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?>? fields,
  }) {
    if (level.weight < _minLevel.weight) return;

    final mergedFields = <String, Object?>{
      if (fields != null) ...fields,
      if (error != null) 'error': error.toString(),
      if (stackTrace != null) 'stack': stackTrace.toString(),
    };
    final cleanFields = AppLogSanitizer.sanitizeFields(
      mergedFields.isEmpty ? null : mergedFields,
    );
    final entry = AppLogEntry(
      ts: _nowProvider(),
      level: level,
      source: AppLogSanitizer.sanitizeText(source, maxLength: 48),
      category: AppLogSanitizer.sanitizeText(
        category.trim().isEmpty ? 'app' : category.trim(),
        maxLength: 48,
      ),
      message: AppLogSanitizer.sanitizeText(message),
      sessionId: sessionId,
      fields: cleanFields,
    );

    _entries.insert(0, entry);
    if (_entries.length > _maxMemoryEntries) {
      _entries.removeRange(_maxMemoryEntries, _entries.length);
    }

    try {
      _fileSink?.appendLine(jsonEncode(entry.toJson()));
    } catch (_) {
      // 落盘失败不得递归记录日志
    }

    revision.value++;
  }

  Future<void> flush() async {
    await _fileSink?.flush();
  }

  /// 读取脱敏日志列表（最新在前），可合并磁盘归档与多条件过滤
  Future<List<AppLogEntry>> listEntries({
    int limit = 200,
    AppLogLevel? minLevel,
    String? category,
    String? search,
    bool includePersisted = true,
  }) async {
    final safeLimit = limit.clamp(1, 1000);
    final merged = List<AppLogEntry>.from(_entries);

    if (includePersisted && _fileSink != null) {
      final rawLines = await _fileSink!.readRecentLines(limit: safeLimit * 2);
      final seen = <String>{
        for (final item in merged)
          '${item.sessionId ?? ''}:${item.ts}:${item.category}:${item.message}',
      };
      for (final line in rawLines) {
        try {
          final decoded = jsonDecode(line);
          if (decoded is! Map) continue;
          final parsed = AppLogEntry.tryFromJson(
            decoded.map((k, v) => MapEntry(k.toString(), v)),
          );
          if (parsed == null) continue;
          final key =
              '${parsed.sessionId ?? ''}:${parsed.ts}:${parsed.category}:${parsed.message}';
          if (seen.add(key)) {
            merged.add(parsed);
          }
        } catch (_) {}
      }
      merged.sort((a, b) => b.ts.compareTo(a.ts));
    }

    final catFilter = category?.trim().toLowerCase();
    final query = search?.trim().toLowerCase();
    final filtered = <AppLogEntry>[];
    for (final entry in merged) {
      if (minLevel != null && entry.level.weight < minLevel.weight) continue;
      if (catFilter != null &&
          catFilter.isNotEmpty &&
          entry.category.toLowerCase() != catFilter) {
        continue;
      }
      if (query != null && query.isNotEmpty) {
        final hay =
            '${entry.source} ${entry.category} ${entry.message} ${entry.fields != null ? jsonEncode(entry.fields) : ''}'
                .toLowerCase();
        if (!hay.contains(query)) continue;
      }
      filtered.add(entry);
      if (filtered.length >= safeLimit) break;
    }
    return filtered;
  }

  /// 基于当前内存缓冲汇总条数与告警/错误数（用于设置卡片即时展示）
  ({int total, int warnCount, int errorCount}) countSummary() {
    var warnCount = 0;
    var errorCount = 0;
    for (final item in _entries) {
      if (item.level == AppLogLevel.warn) warnCount++;
      if (item.level == AppLogLevel.error) errorCount++;
    }
    return (total: _entries.length, warnCount: warnCount, errorCount: errorCount);
  }

  Future<void> clear() async {
    _entries.clear();
    await _fileSink?.clear();
    revision.value++;
  }
}
