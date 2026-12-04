import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/screens/settings/diagnostics_lab_page.dart';
import 'package:pocket_pet_mobile/screens/settings/diagnostics_log_viewer_page.dart';
import 'package:pocket_pet_mobile/screens/settings/settings_widgets.dart';
import 'package:pocket_pet_mobile/services/app_log_sanitizer.dart';
import 'package:pocket_pet_mobile/services/app_log_storage_io.dart';
import 'package:pocket_pet_mobile/services/app_logger.dart';
import 'package:pocket_pet_mobile/services/diagnostic_bundle_service.dart';
import 'package:pocket_pet_mobile/services/mac_bridge_client.dart';
import 'package:pocket_pet_mobile/services/native_bridge.dart';
import 'package:pocket_pet_mobile/services/notification_models.dart';
import 'package:pocket_pet_mobile/widgets/pet_rive_contract.dart';

SettingsViewData _buildSettingsData({
  bool debugLogEnabled = false,
  Future<void> Function(bool)? onToggleDebugLog,
  Future<DiagnosticExportResult> Function({bool includeRemoteBridge})?
      onExportDiagnosticBundle,
  Future<void> Function({bool includeRemoteBridge})? onCopyDiagnosticSummary,
  Future<List<AppLogEntry>> Function()? onLoadDiagnosticLogs,
  Future<void> Function()? onClearDiagnosticLogs,
}) {
  final snap = createInitialSnapshot(1_700_000_000_000);
  return SettingsViewData(
    snapshot: snap,
    iosLiveActivityEnabled: true,
    hapticsEnabled: true,
    capabilities: NativeDeviceCapabilities.fallbackWeb,
    notificationPreferences: const NotificationPreferences(),
    notificationPermission: NotificationPermissionStatus.granted,
    scheduledNotifications: const [],
    onUpdateNotificationPreferences: (_) {},
    onUpdateCalibration: (_) {},
    onToggleIosLiveActivity: (_) {},
    onToggleHaptics: (_) {},
    onToggleMacBridge: () {},
    onExportRearScreen: (_, {required preferShizuku, slotId}) async =>
        const RearScreenExportResult(
      success: true,
      channel: 'download',
      outputPath: 'Download/PocketPet/rearscreen/rearscreen.zip',
      message: 'ok',
    ),
    debugLogEnabled: debugLogEnabled,
    onToggleDebugLog: onToggleDebugLog,
    onExportDiagnosticBundle: onExportDiagnosticBundle,
    onCopyDiagnosticSummary: onCopyDiagnosticSummary,
    onLoadDiagnosticLogs: onLoadDiagnosticLogs,
    onClearDiagnosticLogs: onClearDiagnosticLogs,
  );
}

void main() {
  group('AppLogSanitizer 与跨端脱敏一致性', () {
    final goldenFile = File('../../packages/protocol/log-sanitizer-cases.json');
    final goldenRaw =
        jsonDecode(goldenFile.readAsStringSync()) as Map<String, dynamic>;
    final goldenCases = goldenRaw['cases'] as List<dynamic>;

    for (final entry in goldenCases) {
      final testCase = entry as Map<String, dynamic>;
      final name = testCase['name'] as String;
      final input = testCase['input'] as String;
      final expected = testCase['expected'] as String;
      final maxLength = (testCase['maxLength'] as num?)?.toInt();

      test('Golden 样本一致: $name', () {
        final actual = maxLength != null
            ? AppLogSanitizer.sanitizeText(input, maxLength: maxLength)
            : AppLogSanitizer.sanitizeText(input);
        expect(actual, expected, reason: name);
      });
    }

    test('脱敏 Bearer/pp_/sk-/AIza/ghp_/Query/JSON/系统用户路径/环引用与黑名单字段', () {
      final bearer = 'Bearer ${['tok', 'en_secret_123456'].join()}';
      final pp = 'pp_${['unit_test_', 'abcdef123'].join()}';
      final sk = 'sk-${['unit_test_', '1234567890'].join()}';
      final aiza = 'AIza${['DummyKeyValue_', '1234567890abcd'].join()}';
      final ghp = 'ghp_${['DummyGitHub_', '1234567890abcdef'].join()}';

      final raw = [
        bearer,
        pp,
        sk,
        aiza,
        ghp,
        'https://127.0.0.1:18765/pair?token=url_secret&ok=1',
        '{"apiKey":"inline_secret_abc","bearerToken":"inline_bearer"}',
        '/Users/hypoy/.pocket-pet/logs/app.jsonl',
        '/home/devuser/.local/share/pocket-pet',
        r'C:\Users\winuser\AppData\Local\PocketPet',
      ].join(' | ');

      final clean = AppLogSanitizer.sanitizeText(raw, maxLength: 5000);
      expect(clean, isNot(contains('en_secret_123456')));
      expect(clean, isNot(contains('abcdef123')));
      expect(clean, isNot(contains('1234567890')));
      expect(clean, isNot(contains('url_secret')));
      expect(clean, isNot(contains('inline_secret_abc')));
      expect(clean, isNot(contains('inline_bearer')));
      expect(clean, isNot(contains('hypoy')));
      expect(clean, isNot(contains('devuser')));
      expect(clean, isNot(contains('winuser')));
      expect(clean, contains('/Users/<USER>'));
      expect(clean, contains('/home/<USER>'));
      expect(clean, contains(r'C:\Users\<USER>'));

      final cyclic = <String, Object?>{'name': 'ok'};
      cyclic['self'] = cyclic;
      final fields = AppLogSanitizer.sanitizeFields({
        'bearerToken': 'should_hide',
        'nested': {'password': '123', 'stack': 'S' * 4300},
        'cyclic': cyclic,
      });
      expect(fields?['bearerToken'], '***REDACTED***');
      final nested = fields?['nested'] as Map<String, Object?>;
      expect(nested['password'], '***REDACTED***');
      expect((nested['stack'] as String), contains('…(truncated)'));
      final cleanCyclic = fields?['cyclic'] as Map<String, Object?>;
      expect(cleanCyclic['self'], '[Circular]');
    });

    test('readLocalDesktopBridgeLogs 正确按 UTF-8 解码含中文日志尾部并脱敏', () async {
      final tmpHome = await Directory.systemTemp.createTemp('pp-utf8-log-');
      addTearDown(() async {
        if (await tmpHome.exists()) {
          await tmpHome.delete(recursive: true);
        }
      });
      final logDir = Directory('${tmpHome.path}/.pocket-pet/logs');
      await logDir.create(recursive: true);
      final bridgeErr = File('${logDir.path}/mac-bridge.err.log');
      final fakeToken = 'pp_${['utf8_secret_', '987654321'].join()}';
      await bridgeErr.writeAsString(
        '启动失败：连接桌面连接器超时 Bearer $fakeToken 路径 /Users/tester/app\n',
      );

      final tails = await readLocalDesktopBridgeLogs(homeOverride: tmpHome.path);
      final text = tails['bridgeStderr'] ?? '';
      expect(text, contains('启动失败：连接桌面连接器超时'));
      expect(text, contains('/Users/<USER>'));
      expect(text, isNot(contains('987654321')));
      expect(text, isNot(contains('tester')));
    });
  });

  group('AppLogger 级别过滤、滚动落盘与全局捕获', () {
    test('支持默认级别过滤、环形上限、滚动写入与跨实例读取及清空', () async {
      final tmpDir = await Directory.systemTemp.createTemp('pp-app-logger-');
      addTearDown(() async {
        if (await tmpDir.exists()) {
          await tmpDir.delete(recursive: true);
        }
      });

      final logger = AppLogger(maxMemoryEntries: 50, sessionId: 'test-sess');
      logger.initializeFileSink(directoryPath: tmpDir.path);

      logger.debug('net', '默认关闭 debug 不应落盘');
      logger.info('app', '正常启动事件');
      logger.setDebugEnabled(true);
      logger.debug('net', '开启后 debug 应正常记录');
      logger.error('bridge', '连接失败', fields: {'token': 'raw_secret_val'});

      await logger.flush();

      final list = await logger.listEntries(limit: 50);
      expect(
        list.any((e) => e.message.contains('默认关闭 debug')),
        isFalse,
      );
      expect(
        list.any((e) => e.message.contains('开启后 debug')),
        isTrue,
      );
      final errEntry = list.firstWhere((e) => e.category == 'bridge');
      expect(errEntry.fields?['token'], '***REDACTED***');

      // 使用仅初始化同目录的新 logger 实例验证从磁盘 app.jsonl 恢复
      final readerLogger = AppLogger(sessionId: 'reader-sess');
      readerLogger.initializeFileSink(directoryPath: tmpDir.path);
      final persisted = await readerLogger.listEntries(
        limit: 50,
        includePersisted: true,
      );
      expect(persisted.any((e) => e.message == '正常启动事件'), isTrue);

      await logger.clear();
      final afterClear = await readerLogger.listEntries(limit: 50);
      expect(afterClear, isEmpty);
    });

    test('AppLogFileSink 超过体积阈值时自动滚动轮转并可跨归档读取', () async {
      final tmpDir = await Directory.systemTemp.createTemp('pp-sink-rotate-');
      addTearDown(() async {
        if (await tmpDir.exists()) {
          await tmpDir.delete(recursive: true);
        }
      });

      final sink = AppLogFileSink(
        directoryPath: tmpDir.path,
        maxBytes: 2048,
        maxFiles: 2,
      );
      for (var i = 1; i <= 40; i++) {
        sink.appendLine(
          jsonEncode({
            'ts': 1_700_000_000_000 + i * 100,
            'level': 'info',
            'source': 'flutter',
            'category': 'test',
            'message': '第 $i 条滚动测试数据 ${'Z' * 120}',
          }),
        );
      }
      await sink.flush();

      expect(File('${tmpDir.path}/app.jsonl').existsSync(), isTrue);
      expect(File('${tmpDir.path}/app.1.jsonl').existsSync(), isTrue);
      final lines = await sink.readRecentLines(limit: 50);
      expect(lines.length, greaterThan(20));
      expect(lines.first, contains('第 40 条'));
    });

    test('installGlobalErrorHandlers 捕获 FlutterError 并写入 crash 错误日志', () {
      final prevOnError = FlutterError.onError;
      addTearDown(() {
        FlutterError.onError = prevOnError;
      });
      // 置空原有 test 钩子以单独验证 logger 捕获不向外抛异常
      FlutterError.onError = (_) {};
      final logger = AppLogger(sessionId: 'crash-test');
      logger.installGlobalErrorHandlers(entryName: 'test_entry');

      FlutterError.reportError(
        FlutterErrorDetails(
          exception: StateError('模拟渲染崩溃'),
          stack: StackTrace.current,
          library: 'widgets library',
        ),
      );

      final summary = logger.countSummary();
      expect(summary.errorCount, 1);
    });
  });

  group('DiagnosticBundleService 全链路排查包汇聚与零泄露', () {
    test('汇聚本地/原生/远端日志并剥离 bearerToken，远端超时时不阻塞导出', () async {
      final tmpExport = await Directory.systemTemp.createTemp('pp-export-');
      addTearDown(() async {
        if (await tmpExport.exists()) {
          await tmpExport.delete(recursive: true);
        }
      });

      final logger = AppLogger(sessionId: 'bundle-test');
      final secretToken = 'pp_${['bundle_secret_', 'token_12345'].join()}';
      logger.warn('bridge', '连接失败，携带凭据 $secretToken');

      final service = DiagnosticBundleService(logger: logger);
      final ctx = DiagnosticBundleContext(
        capabilities: NativeDeviceCapabilities.fallbackWeb,
        snapshot: createInitialSnapshot(1_700_000_000_000),
        rivAssetManifest: PetRivAssetManifest.empty,
        bridgeConnectionState: MacBridgeConnectionState.connected,
        bridgeConfig: MacBridgeConfig(
          baseUrl: 'http://192.168.1.10:18765',
          bearerToken: secretToken,
        ),
        readNativeLogsOverride: () async => [
          {
            'ts': 1_700_000_000_100,
            'level': 'error',
            'source': 'android_native',
            'category': 'rearscreen',
            'message': '息屏直回失败',
          },
        ],
        fetchRemoteBridgeBundle: () async {
          await Future<void>.delayed(const Duration(seconds: 5));
          return {'unexpected': true};
        },
        desktopExportDirOverride: tmpExport.path,
      );

      final summary = await service.buildReadableSummary(ctx);
      expect(summary, contains('# Pocket Pet 问题排查摘要'));
      expect(summary, contains('息屏直回失败'));
      expect(summary, isNot(contains(secretToken)));

      final bundle = await service.collectBundle(ctx, includeRemoteBridge: true);
      expect(jsonEncode(bundle), isNot(contains(secretToken)));
      expect((bundle['nativeLogs'] as List).length, 1);
    });
  });

  group('方向 A 诊断与运行日志 UI Widget 测试', () {
    testWidgets('DiagnosticsLabPage 支持切换 Debug、跳转日志查看器、筛选与导出复制且 360dp/1.25x 零溢出',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 3.0; // 360 x 740 dp
      tester.platformDispatcher.textScaleFactorTestValue = 1.25;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });

      var debugOn = false;
      var exportedCalled = false;
      var copiedCalled = false;
      final sampleLogs = [
        const AppLogEntry(
          ts: 1_700_000_001_000,
          level: AppLogLevel.error,
          source: 'flutter',
          category: 'bridge',
          message: '连接器握手超时',
          fields: {'attempt': 2},
        ),
        const AppLogEntry(
          ts: 1_700_000_000_500,
          level: AppLogLevel.debug,
          source: 'flutter',
          category: 'http',
          message: '调试心跳请求',
        ),
      ];

      final notifier = ValueNotifier<SettingsViewData>(
        _buildSettingsData(
          debugLogEnabled: debugOn,
          onToggleDebugLog: (v) async {
            debugOn = v;
          },
          onExportDiagnosticBundle: ({bool includeRemoteBridge = true}) async {
            exportedCalled = true;
            return const DiagnosticExportResult(
              ok: true,
              channel: 'test',
              message: '已生成测试排查包',
            );
          },
          onCopyDiagnosticSummary: ({bool includeRemoteBridge = true}) async {
            copiedCalled = true;
          },
          onLoadDiagnosticLogs: () async => sampleLogs,
        ),
      );
      addTearDown(notifier.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DiagnosticsLabPage(dataListenable: notifier),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 1. 切换 Debug 开关
      await tester.ensureVisible(
        find.byKey(const ValueKey('switch_debug_log_enabled')),
      );
      await tester.tap(find.byKey(const ValueKey('switch_debug_log_enabled')));
      await tester.pump();
      expect(debugOn, isTrue);

      // 2. 点击导出与复制按钮
      await tester.ensureVisible(
        find.byKey(const ValueKey('diagnostics_export_bundle_btn')),
      );
      await tester.tap(
        find.byKey(const ValueKey('diagnostics_export_bundle_btn')),
      );
      await tester.pumpAndSettle();
      expect(exportedCalled, isTrue);
      expect(find.text('已生成测试排查包'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('diagnostics_copy_summary_btn')),
      );
      await tester.pumpAndSettle();
      expect(copiedCalled, isTrue);

      // 3. 进入运行日志查看器并筛选/展开（保证窄屏大字号下零溢出）
      await tester.ensureVisible(
        find.byKey(const ValueKey('diagnostics_open_log_viewer')),
      );
      await tester.tap(
        find.byKey(const ValueKey('diagnostics_open_log_viewer')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(DiagnosticsLogViewerPage), findsOneWidget);
      expect(find.text('连接器握手超时'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 切换到「告警与错误」芯片并点击展开明细
      await tester.tap(
        find.byKey(const ValueKey('log_filter_scope_warnAndError')),
      );
      await tester.pump();
      await tester.tap(find.text('连接器握手超时'));
      await tester.pump();
      expect(find.text('复制本条'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
