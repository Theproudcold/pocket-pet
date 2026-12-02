import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../protocol/models.dart';
import '../widgets/pet_rive_contract.dart';
import 'app_log_sanitizer.dart';
import 'app_log_storage_stub.dart'
    if (dart.library.io) 'app_log_storage_io.dart';
import 'app_logger.dart';
import 'app_update_service.dart';
import 'mac_bridge_client.dart';
import 'native_bridge.dart';

export 'native_bridge.dart' show DiagnosticExportResult;

/// 收集全链路排查诊断包所需的脱敏上下文输入
class DiagnosticBundleContext {
  const DiagnosticBundleContext({
    required this.capabilities,
    required this.snapshot,
    required this.rivAssetManifest,
    required this.bridgeConnectionState,
    this.bridgeConfig,
    this.bridgeError,
    this.appVersion = AppReleaseInfo.currentVersion,
    this.clientDeviceId,
    this.fetchRemoteBridgeBundle,
    this.readNativeLogsOverride,
    this.exportBundleOverride,
    this.copyToClipboardOverride,
    this.desktopHomeOverride,
    this.desktopExportDirOverride,
  });

  final NativeDeviceCapabilities capabilities;
  final PocketPetSnapshot snapshot;
  final PetRivAssetManifest rivAssetManifest;
  final MacBridgeConnectionState bridgeConnectionState;
  final MacBridgeConfig? bridgeConfig;
  final String? bridgeError;
  final String appVersion;
  final String? clientDeviceId;
  final Future<Map<String, dynamic>?> Function()? fetchRemoteBridgeBundle;
  final Future<List<Map<String, dynamic>>> Function()? readNativeLogsOverride;
  final Future<DiagnosticExportResult> Function(String fileName, String content)?
      exportBundleOverride;
  final Future<void> Function(String text)? copyToClipboardOverride;
  final String? desktopHomeOverride;
  final String? desktopExportDirOverride;
}

/// 跨端排查诊断包汇总与导出服务（本地优先，绝不包含明文 Bearer Token / API Key）
class DiagnosticBundleService {
  DiagnosticBundleService({AppLogger? logger})
      : _logger = logger ?? AppLogger.instance;

  final AppLogger _logger;

  /// 带 3 秒超时的远端连接器诊断包拉取，超时或异常时安全降级为空而不阻塞本地导出
  Future<Map<String, dynamic>?> _safeFetchRemoteBridgeBundle(
    DiagnosticBundleContext ctx,
  ) async {
    final fetcher = ctx.fetchRemoteBridgeBundle;
    if (fetcher == null ||
        ctx.bridgeConnectionState != MacBridgeConnectionState.connected) {
      return null;
    }
    try {
      return await fetcher().timeout(const Duration(seconds: 3));
    } catch (_) {
      return null;
    }
  }

  /// 汇聚 Flutter 日志、原生宿主日志、本机或远端桌面连接器日志，构造全脱敏 JSON 结构
  Future<Map<String, dynamic>> collectBundle(
    DiagnosticBundleContext ctx, {
    bool includeRemoteBridge = true,
  }) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final secrets = <String>[
      if (ctx.bridgeConfig != null && ctx.bridgeConfig!.bearerToken.isNotEmpty)
        ctx.bridgeConfig!.bearerToken,
    ];

    final flutterFuture = _logger.listEntries(limit: 250, includePersisted: true);
    final nativeFuture = _safeReadNativeLogs(ctx);
    final localBridgeFuture = readLocalDesktopBridgeLogs(
      homeOverride: ctx.desktopHomeOverride,
    );
    final remoteFuture = includeRemoteBridge
        ? _safeFetchRemoteBridgeBundle(ctx)
        : Future<Map<String, dynamic>?>.value(null);

    final results = await Future.wait<Object?>([
      flutterFuture,
      nativeFuture,
      localBridgeFuture,
      remoteFuture,
    ]);

    final flutterEntries = results[0] as List<AppLogEntry>;
    final nativeEntries = results[1] as List<Map<String, dynamic>>;
    final localBridgeTails = results[2] as Map<String, String>;
    final remoteBridgeBundle = results[3] as Map<String, dynamic>?;

    final rawBundle = <String, dynamic>{
      'schemaVersion': 1,
      'generatedAt': nowMs,
      'generatedAtIso': DateTime.fromMillisecondsSinceEpoch(nowMs).toIso8601String(),
      'app': {
        'version': ctx.appVersion,
        'platform': ctx.capabilities.platform,
        'targetPlatform': defaultTargetPlatform.name,
        'isWeb': kIsWeb,
        'sessionId': _logger.sessionId,
        'debugLogEnabled': _logger.isDebugEnabled,
        if (ctx.clientDeviceId != null) 'deviceId': ctx.clientDeviceId,
      },
      'capabilities': {
        'providerAuthority': ctx.capabilities.providerAuthority,
        'hasShizukuInstalled': ctx.capabilities.hasShizukuInstalled,
        'hasMiFitnessInstalled': ctx.capabilities.hasMiFitnessInstalled,
        'bandInterconnectSdkAvailable':
            ctx.capabilities.bandInterconnectSdkAvailable,
        'bandConnectionStatus': ctx.capabilities.bandConnectionStatus,
        'iosLiveActivitySupported': ctx.capabilities.iosLiveActivitySupported,
        'desktopMultiWindowSupported':
            ctx.capabilities.desktopMultiWindowSupported,
        'rivAssetStatus': ctx.rivAssetManifest.statusLabel,
      },
      'bridge': {
        'configured': ctx.bridgeConfig?.isConfigured ?? false,
        'enabled': ctx.bridgeConfig?.enabled ?? false,
        'connectionState': ctx.bridgeConnectionState.name,
        if (ctx.bridgeConfig?.bridgeId != null)
          'bridgeId': ctx.bridgeConfig!.bridgeId,
        if (ctx.bridgeConfig?.baseUrl.isNotEmpty == true)
          'baseUrl': AppLogSanitizer.sanitizeText(ctx.bridgeConfig!.baseUrl),
        if (ctx.bridgeConfig?.normalizedTailscaleUrl != null)
          'tailscaleUrl': AppLogSanitizer.sanitizeText(
            ctx.bridgeConfig!.normalizedTailscaleUrl!,
          ),
        'sttProvider': ctx.bridgeConfig?.sttProvider ?? 'cloud',
        if (ctx.bridgeError != null && ctx.bridgeError!.isNotEmpty)
          'lastError': AppLogSanitizer.sanitizeText(ctx.bridgeError!),
      },
      'petSummary': {
        'name': ctx.snapshot.pet.name,
        'stage': ctx.snapshot.pet.stage.wireValue,
        'level': ctx.snapshot.pet.level,
        'coins': ctx.snapshot.pet.coins,
        'lastTickAt': ctx.snapshot.events.lastTickAt,
        'pendingDecisionCount': ctx.snapshot.pendingDecisions.length,
        'postcardCount': ctx.snapshot.postcards.length,
        'calibrationPreset': ctx.snapshot.calibration.preset,
      },
      'flutterLogs': flutterEntries.map((e) => e.toJson()).toList(),
      'nativeLogs': nativeEntries,
      if (localBridgeTails.isNotEmpty)
        'localDesktopBridgeLogs': localBridgeTails,
      'remoteBridgeBundle': ?remoteBridgeBundle,
    };

    final encoded = AppLogSanitizer.scrubKnownSecrets(
      jsonEncode(rawBundle),
      secrets,
    );
    final scrubbed = jsonDecode(encoded) as Map<String, dynamic>;
    return scrubbed;
  }

  /// 生成便于粘贴到 GitHub Issue 或群聊的简洁文本排查摘要
  Future<String> buildReadableSummary(
    DiagnosticBundleContext ctx, {
    bool includeRemoteBridge = true,
  }) async {
    final bundle = await collectBundle(
      ctx,
      includeRemoteBridge: includeRemoteBridge,
    );
    final app = bundle['app'] as Map<String, dynamic>;
    final caps = bundle['capabilities'] as Map<String, dynamic>;
    final bridge = bundle['bridge'] as Map<String, dynamic>;
    final flutterLogs = (bundle['flutterLogs'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    final nativeLogs = (bundle['nativeLogs'] as List<dynamic>)
        .cast<Map<String, dynamic>>();

    final warnOrError = flutterLogs.where((e) {
      final lvl = e['level'] as String?;
      return lvl == 'warn' || lvl == 'error';
    }).toList();
    final highlightLogs = (warnOrError.isNotEmpty ? warnOrError : flutterLogs)
        .take(20)
        .toList();

    final lines = <String>[
      '# Pocket Pet 问题排查摘要',
      '- 生成时间: ${bundle['generatedAtIso']}',
      '- 版本/平台: v${app['version']} · ${app['platform']} (${app['targetPlatform']}) · 会话 ${app['sessionId']}',
      '- 调试日志: ${app['debugLogEnabled'] == true ? '开启' : '关闭'} · Flutter日志 ${flutterLogs.length} 条 · 原生日志 ${nativeLogs.length} 条',
      '- 桥接状态: ${bridge['connectionState']} (已配对=${bridge['configured']}${bridge['lastError'] != null ? ', 错误=${bridge['lastError']}' : ''})',
      '- 硬件状态: 背屏Shizuku=${caps['hasShizukuInstalled']} · 手环=${caps['bandConnectionStatus']} · 渲染=${caps['rivAssetStatus']}',
      '',
      '## 最近${warnOrError.isNotEmpty ? '告警与错误' : '运行'}记录（Flutter）',
      if (highlightLogs.isEmpty) '- （暂无记录）',
      for (final item in highlightLogs)
        '- [${DateTime.fromMillisecondsSinceEpoch((item['ts'] as num).toInt()).toIso8601String()}] [${(item['level'] as String).toUpperCase()}] [${item['category']}] ${item['message']}${item['fields'] != null ? ' ${jsonEncode(item['fields'])}' : ''}',
    ];

    if (nativeLogs.isNotEmpty) {
      lines
        ..add('')
        ..add('## 最近原生日志（最多 10 条）');
      for (final item in nativeLogs.take(10)) {
        final ts = (item['ts'] as num?)?.toInt() ?? 0;
        final lvl = (item['level'] as String? ?? 'info').toUpperCase();
        final cat = item['category'] as String? ?? 'native';
        final msg = item['message'] as String? ?? '';
        lines.add(
          '- [${ts > 0 ? DateTime.fromMillisecondsSinceEpoch(ts).toIso8601String() : '-'}] [$lvl] [$cat] $msg',
        );
      }
    }

    if (bundle['remoteBridgeBundle'] is Map<String, dynamic>) {
      final remote = bundle['remoteBridgeBundle'] as Map<String, dynamic>;
      final rLogs = (remote['logs'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .where((l) => l['level'] == 'warn' || l['level'] == 'error')
          .take(8)
          .toList();
      if (rLogs.isNotEmpty) {
        lines
          ..add('')
          ..add('## 远端桌面连接器告警（最多 8 条）');
        for (final item in rLogs) {
          lines.add(
            '- [${(item['level'] as String? ?? 'warn').toUpperCase()}] [${item['category'] ?? 'bridge'}] ${item['message'] ?? ''}',
          );
        }
      }
    }

    return '${lines.join('\n')}\n';
  }

  /// 一键将完整脱敏排查包导出到设备目录（桌面写本地 exports/，移动端走原生导出或分享，Web 退化剪贴板）
  Future<DiagnosticExportResult> exportBundleToDevice(
    DiagnosticBundleContext ctx, {
    bool includeRemoteBridge = true,
    bool preferShareSheet = false,
  }) async {
    final bundle = await collectBundle(
      ctx,
      includeRemoteBridge: includeRemoteBridge,
    );
    final prettyJson = '${const JsonEncoder.withIndent('  ').convert(bundle)}\n';
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .replaceAll('.', '-')
        .substring(0, 19);
    final fileName = 'pocket-pet-diagnostics-$stamp.json';

    if (ctx.exportBundleOverride != null) {
      return ctx.exportBundleOverride!(fileName, prettyJson);
    }

    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux)) {
      final path = await writeDesktopDiagnosticBundleFile(
        fileName: fileName,
        content: prettyJson,
        overrideDirectory: ctx.desktopExportDirOverride,
      );
      if (path != null) {
        return DiagnosticExportResult(
          ok: true,
          channel: 'desktop_file',
          filePath: path,
          canRevealInExplorer: true,
          message: '已导出全链路脱敏排查包：$path',
        );
      }
    }

    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS)) {
      final nativeRes = await NativeBridge.instance.exportDiagnosticBundle(
        fileName: fileName,
        content: prettyJson,
        shareSheet: preferShareSheet,
      );
      if (nativeRes != null) {
        return nativeRes;
      }
    }

    // 兜底：复制完整 JSON 到剪贴板
    await _copyText(ctx, prettyJson);
    return const DiagnosticExportResult(
      ok: true,
      channel: 'clipboard',
      message: '当前环境已将完整脱敏排查包复制到剪贴板，可直接粘贴发送给开发者。',
    );
  }

  Future<void> copySummaryToClipboard(
    DiagnosticBundleContext ctx, {
    bool includeRemoteBridge = true,
  }) async {
    final summary = await buildReadableSummary(
      ctx,
      includeRemoteBridge: includeRemoteBridge,
    );
    await _copyText(ctx, summary);
  }

  Future<void> _copyText(DiagnosticBundleContext ctx, String text) async {
    if (ctx.copyToClipboardOverride != null) {
      await ctx.copyToClipboardOverride!(text);
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
  }

  Future<List<Map<String, dynamic>>> _safeReadNativeLogs(
    DiagnosticBundleContext ctx,
  ) async {
    if (ctx.readNativeLogsOverride != null) {
      return ctx.readNativeLogsOverride!();
    }
    try {
      return await NativeBridge.instance.readNativeLogs(limit: 200);
    } catch (_) {
      return const [];
    }
  }
}
