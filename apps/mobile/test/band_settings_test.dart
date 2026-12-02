import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/pet_demo_factory.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/protocol/models.dart';
import 'package:pocket_pet_mobile/screens/settings/diagnostics_lab_page.dart';
import 'package:pocket_pet_mobile/screens/settings/settings_widgets.dart';
import 'package:pocket_pet_mobile/screens/settings/xiaomi_band_settings_page.dart';
import 'package:pocket_pet_mobile/services/native_bridge.dart';
import 'package:pocket_pet_mobile/services/notification_models.dart';
import 'package:pocket_pet_mobile/theme/direction_a_theme.dart';

void main() {
  SettingsViewData buildViewData({
    required NativeDeviceCapabilities capabilities,
    NotificationPermissionStatus permission =
        NotificationPermissionStatus.granted,
    Future<bool> Function()? onSendBandTestNotification,
  }) {
    final snap = createInitialSnapshot(1700000000000);
    return SettingsViewData(
      snapshot: snap,
      iosLiveActivityEnabled: false,
      hapticsEnabled: true,
      capabilities: capabilities,
      notificationPreferences: const NotificationPreferences(),
      notificationPermission: permission,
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
        outputPath: '',
        message: 'ok',
      ),
      onSendTestNotification: () async => true,
      onSendBandTestNotification: onSendBandTestNotification,
    );
  }

  group('M7-4 小米手环设置页与 Interconnect 状态交互', () {
    testWidgets('Android 无 AAR 降级态可清晰提示并支持导出侧载指引与打开小米运动健康',
        (tester) async {
      var bandTestSent = false;
      final notifier = ValueNotifier<SettingsViewData>(
        buildViewData(
          capabilities: const NativeDeviceCapabilities(
            platform: 'android',
            hasShizukuInstalled: false,
            hasMiFitnessInstalled: true,
            bandInterconnectSdkAvailable: false,
            bandConnectionStatus: 'sdk_unavailable',
            providerAuthority: 'content://com.pocketpet.provider/state',
            iosLiveActivitySupported: false,
            macBridgeConfigured: false,
          ),
          onSendBandTestNotification: () async {
            bandTestSent = true;
            return true;
          },
        ),
      );
      addTearDown(notifier.dispose);

      var miFitnessOpened = false;
      var exportCalled = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: XiaomiBandSettingsPage(
              dataListenable: notifier,
              onFetchBandStatus: () async => BandBridgeStatus.sdkUnavailable,
              onRequestBandAuth: () async => BandBridgeStatus.sdkUnavailable,
              onExportBandBundle: () async {
                exportCalled = true;
                return const BandSideloadExportResult(
                  success: true,
                  hasRpk: false,
                  outputPath: 'Download/PocketPet/band/BAND_INSTALL_STEPS.txt',
                  message: '已导出小米手环 manifest.json 与 AstroBox 侧载指引。',
                );
              },
              onOpenMiFitness: () async {
                miFitnessOpened = true;
                return true;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('band_interconnect_status_label')),
        findsOneWidget,
      );
      expect(find.text('待集成 SDK'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('button_band_test_notification')),
      );
      await tester.pumpAndSettle();
      expect(bandTestSent, isTrue);
      expect(find.textContaining('高优决策渠道'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('button_open_mi_fitness')));
      await tester.pump();
      expect(miFitnessOpened, isTrue);

      await tester.ensureVisible(
        find.byKey(const ValueKey('button_band_export_sideload')),
      );
      await tester.tap(
        find.byKey(const ValueKey('button_band_export_sideload')),
      );
      await tester.pumpAndSettle();
      expect(exportCalled, isTrue);
      expect(
        find.byKey(const ValueKey('band_feedback_banner')),
        findsOneWidget,
      );
      expect(find.textContaining('AstroBox'), findsWidgets);
    });

    testWidgets('Android 已连接手环态支持立即同步快照，且在 360dp / 1.25x 大字号下零溢出',
        (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final notifier = ValueNotifier<SettingsViewData>(
        buildViewData(
          capabilities: const NativeDeviceCapabilities(
            platform: 'android',
            hasShizukuInstalled: true,
            hasMiFitnessInstalled: true,
            bandInterconnectSdkAvailable: true,
            bandConnectionStatus: 'connected',
            bandNodeName: '小米手环 9',
            providerAuthority: 'content://com.pocketpet.provider/state',
            iosLiveActivitySupported: false,
            macBridgeConfigured: true,
          ),
        ),
      );
      addTearDown(notifier.dispose);

      var syncCalled = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.25),
            ),
            child: child!,
          ),
          home: Scaffold(
            body: XiaomiBandSettingsPage(
              dataListenable: notifier,
              onFetchBandStatus: () async => const BandBridgeStatus(
                status: 'connected',
                sdkAvailable: true,
                connected: true,
                nodeId: 'band-9-node',
                nodeName: '小米手环 9',
              ),
              onSyncBandSnapshot: () async {
                syncCalled = true;
                return const BandBridgeStatus(
                  status: 'connected',
                  sdkAvailable: true,
                  connected: true,
                  nodeId: 'band-9-node',
                  nodeName: '小米手环 9',
                  sent: true,
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('已连 · 小米手环 9'), findsOneWidget);
      expect(find.text('立即同步快照'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const ValueKey('button_band_auth_or_sync')),
      );
      await tester.tap(find.byKey(const ValueKey('button_band_auth_or_sync')));
      await tester.pumpAndSettle();

      expect(syncCalled, isTrue);
      expect(find.textContaining('已将最新精简快照'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('iOS 平台优雅隐藏 Android Interconnect 实操按钮并提示仅 Android 支持',
        (tester) async {
      final notifier = ValueNotifier<SettingsViewData>(
        buildViewData(
          capabilities: const NativeDeviceCapabilities(
            platform: 'ios',
            hasShizukuInstalled: false,
            hasMiFitnessInstalled: false,
            bandInterconnectSdkAvailable: false,
            bandConnectionStatus: 'unsupported',
            providerAuthority: 'group.com.pocketpet.shared',
            iosLiveActivitySupported: true,
            macBridgeConfigured: false,
          ),
        ),
      );
      addTearDown(notifier.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: XiaomiBandSettingsPage(dataListenable: notifier),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('仅 Android 支持'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('button_band_auth_or_sync')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('button_band_export_sideload')),
        findsNothing,
      );
    });

    testWidgets('诊断与演练页展示手环精简快照字节预算并支持注入极高危演示任务（360dp / 1.25x 零溢出）',
        (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      String? injectedKind;
      final snap = createInitialSnapshot(1700000000000);
      final notifier = ValueNotifier<SettingsViewData>(
        SettingsViewData(
          snapshot: snap,
          iosLiveActivityEnabled: false,
          hapticsEnabled: true,
          capabilities: const NativeDeviceCapabilities(
            platform: 'android',
            hasShizukuInstalled: true,
            hasMiFitnessInstalled: true,
            bandInterconnectSdkAvailable: false,
            bandConnectionStatus: 'sdk_unavailable',
            providerAuthority: 'content://com.pocketpet.provider/state',
            iosLiveActivitySupported: false,
            macBridgeConfigured: false,
          ),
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
            outputPath: '',
            message: 'ok',
          ),
          onFastForwardHours: (_) {},
          onInjectDemoDecision: (kind) => injectedKind = kind,
        ),
      );
      addTearDown(notifier.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.25),
            ),
            child: child!,
          ),
          home: Scaffold(
            body: DiagnosticsLabPage(dataListenable: notifier),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('settings_band_snapshot_status')),
        findsOneWidget,
      );
      expect(find.text('≤ 1.2 KB'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const ValueKey('button_inject_critical_decision')),
      );
      await tester.tap(
        find.byKey(const ValueKey('button_inject_critical_decision')),
      );
      await tester.pump();

      expect(injectedKind, 'critical');
      expect(
        createDemoDecision('critical', 1700000000000).riskLevel,
        DecisionRiskLevel.critical,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
