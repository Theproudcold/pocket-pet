import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/protocol/models.dart';
import 'package:pocket_pet_mobile/screens/settings/rear_screen_settings_page.dart';
import 'package:pocket_pet_mobile/screens/settings/settings_widgets.dart';
import 'package:pocket_pet_mobile/services/native_bridge.dart';
import 'package:pocket_pet_mobile/services/notification_models.dart';
import 'package:pocket_pet_mobile/theme/direction_a_theme.dart';

void main() {
  SettingsViewData buildViewData({
    required RearScreenDeployStatus deployStatus,
    RearScreenCalibration? calibration,
    ValueChanged<RearScreenCalibration>? onUpdateCalibration,
    Future<RearScreenDeployStatus> Function()? onRequestShizukuPermission,
    Future<bool> Function()? onOpenShizukuApp,
    Future<bool> Function({bool preferAiWallpaperList})?
        onOpenRearScreenSettings,
    Future<({bool ok, String message, String? errorCode})> Function(
      String slotId,
    )? onRestoreRearScreenSlot,
    Future<RearScreenExportResult> Function(
      RearScreenCalibration calibration, {
      required bool preferShizuku,
      String? slotId,
    })? onExportRearScreen,
  }) {
    final baseSnap = createInitialSnapshot(1700000000000);
    final snap = calibration != null
        ? baseSnap.copyWith(calibration: calibration)
        : baseSnap;
    return SettingsViewData(
      snapshot: snap,
      iosLiveActivityEnabled: false,
      hapticsEnabled: false,
      capabilities: NativeDeviceCapabilities(
        platform: 'android',
        hasShizukuInstalled: deployStatus.shizukuState != 'not_installed',
        providerAuthority: 'content://com.pocketpet.provider/state',
        iosLiveActivitySupported: false,
        macBridgeConfigured: false,
      ),
      notificationPreferences: const NotificationPreferences(),
      notificationPermission: NotificationPermissionStatus.granted,
      scheduledNotifications: const [],
      onUpdateNotificationPreferences: (_) {},
      onUpdateCalibration: onUpdateCalibration ?? (_) {},
      onToggleIosLiveActivity: (_) {},
      onToggleHaptics: (_) {},
      onToggleMacBridge: () {},
      isActive: false,
      onExportRearScreen: onExportRearScreen ??
          (_, {required preferShizuku, slotId}) async =>
              const RearScreenExportResult(
                success: true,
                channel: 'download',
                outputPath: 'Download/PocketPet/rearscreen/rearscreen.zip',
                message: '已导出兼容安装包',
              ),
      onLoadRearScreenStatus: () async => deployStatus,
      onRequestShizukuPermission: onRequestShizukuPermission,
      onOpenShizukuApp: onOpenShizukuApp,
      onOpenRearScreenSettings: onOpenRearScreenSettings,
      onRestoreRearScreenSlot: onRestoreRearScreenSlot,
    );
  }

  Future<ValueNotifier<SettingsViewData>> pumpRearScreenPage(
    WidgetTester tester,
    SettingsViewData initialData,
  ) async {
    final notifier = ValueNotifier<SettingsViewData>(initialData);
    addTearDown(notifier.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDirectionATheme(),
        home: Scaffold(
          body: RearScreenSettingsPage(
            key: UniqueKey(),
            dataListenable: notifier,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    return notifier;
  }

  group('小米妙享背屏简化应用流程测试', () {
    testWidgets('5 种 Shizuku 状态分别展示正确状态语、单一主按钮与触发行为', (tester) async {
      // 1. not_installed -> 导出背屏安装包（兼作 rear_export_bundle_button）
      var exportedPreferShizuku = true;
      await pumpRearScreenPage(
        tester,
        buildViewData(
          deployStatus: RearScreenDeployStatus.fallbackManual,
          onExportRearScreen: (_, {required preferShizuku, slotId}) async {
            exportedPreferShizuku = preferShizuku;
            return const RearScreenExportResult(
              success: true,
              channel: 'download',
              outputPath: 'Download/PocketPet/rearscreen/rearscreen.zip',
              message: '已导出兼容安装包',
            );
          },
        ),
      );
      expect(find.text('免 Root 导出模式（支持 Shizuku 一键写入）'), findsOneWidget);
      expect(find.text('导出背屏安装包'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('rear_export_bundle_button')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('rear_recheck_shizuku_button')),
        findsOneWidget,
      );

      await tester.ensureVisible(
        find.byKey(const ValueKey('rear_primary_action_button')),
      );
      await tester.tap(
        find.byKey(const ValueKey('rear_primary_action_button')),
      );
      await tester.pump();
      expect(exportedPreferShizuku, isFalse);

      // 2. not_running -> 打开 Shizuku 启动
      var openedShizuku = false;
      await pumpRearScreenPage(
        tester,
        buildViewData(
          deployStatus: const RearScreenDeployStatus(
            shizukuState: 'not_running',
          ),
          onOpenShizukuApp: () async {
            openedShizuku = true;
            return true;
          },
        ),
      );
      expect(find.text('Shizuku 已安装 · 未启动'), findsOneWidget);
      expect(find.text('打开 Shizuku 启动'), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const ValueKey('rear_primary_action_button')),
      );
      await tester.tap(
        find.byKey(const ValueKey('rear_primary_action_button')),
      );
      await tester.pump();
      expect(openedShizuku, isTrue);

      // 3. unauthorized -> 授权 Shizuku，授权后切换为一键写入或生成壁纸
      var requestedPerm = false;
      await pumpRearScreenPage(
        tester,
        buildViewData(
          deployStatus: const RearScreenDeployStatus(
            shizukuState: 'unauthorized',
          ),
          onRequestShizukuPermission: () async {
            requestedPerm = true;
            return const RearScreenDeployStatus(
              shizukuState: 'ready',
              slots: [
                RearScreenSlotInfo(
                  slotId: 'slotA',
                  hasPocketPet: false,
                  healthy: true,
                  hasBackup: false,
                ),
              ],
              defaultSlotId: 'slotA',
            );
          },
        ),
      );
      expect(find.text('Shizuku 运行中 · 待授权'), findsOneWidget);
      expect(find.text('授权 Shizuku'), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const ValueKey('rear_primary_action_button')),
      );
      await tester.tap(
        find.byKey(const ValueKey('rear_primary_action_button')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(requestedPerm, isTrue);
      expect(find.text('一键写入背屏'), findsOneWidget);

      // 4. ready + empty -> 前往生成 AI 壁纸（preferAiWallpaperList: true）
      bool? preferAiListArg;
      await pumpRearScreenPage(
        tester,
        buildViewData(
          deployStatus: const RearScreenDeployStatus(
            shizukuState: 'ready',
            slots: [],
          ),
          onOpenRearScreenSettings: ({preferAiWallpaperList = false}) async {
            preferAiListArg = preferAiWallpaperList;
            return true;
          },
        ),
      );
      expect(find.text('Shizuku 已就绪 · 需先生成 1 张系统 AI 壁纸'), findsOneWidget);
      expect(find.text('前往生成 AI 壁纸'), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const ValueKey('rear_primary_action_button')),
      );
      await tester.tap(
        find.byKey(const ValueKey('rear_primary_action_button')),
      );
      await tester.pump();
      expect(preferAiListArg, isTrue);

      // 5. ready + slots -> 一键写入背屏
      bool? calledShizuku;
      String? calledSlotId;
      await pumpRearScreenPage(
        tester,
        buildViewData(
          deployStatus: const RearScreenDeployStatus(
            shizukuState: 'ready',
            slots: [
              RearScreenSlotInfo(
                slotId: 'single123456',
                hasPocketPet: false,
                healthy: true,
                hasBackup: false,
              ),
            ],
            defaultSlotId: 'single123456',
          ),
          onExportRearScreen: (_, {required preferShizuku, slotId}) async {
            calledShizuku = preferShizuku;
            calledSlotId = slotId;
            return const RearScreenExportResult(
              success: true,
              channel: 'shizuku_direct',
              outputPath:
                  'Android/data/com.android.thememanager/files/MIUI/.ai_wallpaper/maml/single123456/rearscreen',
              slotId: 'single123456',
              message: '已写入背屏槽位',
            );
          },
        ),
      );
      expect(find.text('Shizuku 已就绪 · 检测到 1 个 AI 壁纸槽位'), findsOneWidget);
      expect(find.text('一键写入背屏'), findsOneWidget);
      // 单槽位不显示多余选择器
      expect(find.byKey(const ValueKey('rear_slot_selector')), findsNothing);
      await tester.ensureVisible(
        find.byKey(const ValueKey('rear_primary_action_button')),
      );
      await tester.tap(
        find.byKey(const ValueKey('rear_primary_action_button')),
      );
      await tester.pump();
      expect(calledShizuku, isTrue);
      expect(calledSlotId, 'single123456');
    });

    testWidgets('多槽位展示选择器并透传所选 slotId，坏包提示修复，写入后切前往点应用且按备份显隐还原按钮',
        (tester) async {
      String? writtenSlotId;
      String? restoredSlotId;
      bool? openedMainRearSettings;
      var currentStatus = const RearScreenDeployStatus(
        shizukuState: 'ready',
        slots: [
          RearScreenSlotInfo(
            slotId: 'slot1111aaaa',
            hasPocketPet: false,
            healthy: true,
            hasBackup: false,
          ),
          RearScreenSlotInfo(
            slotId: 'slot2222bbbb',
            hasPocketPet: true,
            healthy: false,
            hasBackup: true,
          ),
        ],
        defaultSlotId: 'slot1111aaaa',
      );

      final notifier = ValueNotifier<SettingsViewData>(
        buildViewData(
          deployStatus: currentStatus,
          onExportRearScreen: (_, {required preferShizuku, slotId}) async {
            writtenSlotId = slotId;
            currentStatus = const RearScreenDeployStatus(
              shizukuState: 'ready',
              slots: [
                RearScreenSlotInfo(
                  slotId: 'slot1111aaaa',
                  hasPocketPet: false,
                  healthy: true,
                  hasBackup: false,
                ),
                RearScreenSlotInfo(
                  slotId: 'slot2222bbbb',
                  hasPocketPet: true,
                  healthy: true,
                  hasBackup: true,
                ),
              ],
              defaultSlotId: 'slot2222bbbb',
            );
            return RearScreenExportResult(
              success: true,
              channel: 'shizuku_direct',
              outputPath:
                  'Android/data/com.android.thememanager/files/MIUI/.ai_wallpaper/maml/$slotId/rearscreen',
              slotId: slotId,
              repaired: true,
              message: '已自动修复损坏槽位并写入背屏',
            );
          },
          onRestoreRearScreenSlot: (slotId) async {
            restoredSlotId = slotId;
            return (ok: true, message: '已还原原壁纸', errorCode: null);
          },
          onOpenRearScreenSettings: ({preferAiWallpaperList = false}) async {
            openedMainRearSettings = preferAiWallpaperList;
            return true;
          },
        ),
      );
      addTearDown(notifier.dispose);

      // 将 status loader 改为读取动态 currentStatus，模拟写入后刷新
      notifier.value = SettingsViewData(
        snapshot: notifier.value.snapshot,
        iosLiveActivityEnabled: false,
        hapticsEnabled: false,
        capabilities: notifier.value.capabilities,
        notificationPreferences: const NotificationPreferences(),
        notificationPermission: NotificationPermissionStatus.granted,
        scheduledNotifications: const [],
        onUpdateNotificationPreferences: (_) {},
        onUpdateCalibration: (_) {},
        onToggleIosLiveActivity: (_) {},
        onToggleHaptics: (_) {},
        onToggleMacBridge: () {},
        isActive: false,
        onExportRearScreen: notifier.value.onExportRearScreen,
        onLoadRearScreenStatus: () async => currentStatus,
        onRestoreRearScreenSlot: notifier.value.onRestoreRearScreenSlot,
        onOpenRearScreenSettings: notifier.value.onOpenRearScreenSettings,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: RearScreenSettingsPage(dataListenable: notifier),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byKey(const ValueKey('rear_slot_selector')), findsOneWidget);
      // 初始选中 slot1111aaaa（无备份，不应出现还原按钮）
      expect(
        find.byKey(const ValueKey('rear_restore_backup_button')),
        findsNothing,
      );

      // 切换到损坏但有备份的 slot2222bbbb
      await tester.ensureVisible(
        find.byKey(const ValueKey('rear_slot_chip_slot2222bbbb')),
      );
      await tester.tap(
        find.byKey(const ValueKey('rear_slot_chip_slot2222bbbb')),
      );
      await tester.pump();

      expect(find.text('修复并写入背屏'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('rear_restore_backup_button')),
        findsOneWidget,
      );

      // 点击修复并写入背屏
      await tester.ensureVisible(
        find.byKey(const ValueKey('rear_primary_action_button')),
      );
      await tester.tap(
        find.byKey(const ValueKey('rear_primary_action_button')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(writtenSlotId, 'slot2222bbbb');
      expect(find.text('前往妙享背屏点应用'), findsOneWidget);
      expect(find.byKey(const ValueKey('rear_feedback_box')), findsOneWidget);
      expect(find.textContaining('若当前已启用该壁纸提示应用失败'), findsOneWidget);

      // 点击直达妙享背屏点应用
      await tester.tap(
        find.byKey(const ValueKey('rear_primary_action_button')),
      );
      await tester.pump();
      expect(openedMainRearSettings, isFalse);

      // 点击还原原壁纸
      await tester.ensureVisible(
        find.byKey(const ValueKey('rear_restore_backup_button')),
      );
      await tester.tap(
        find.byKey(const ValueKey('rear_restore_backup_button')),
      );
      await tester.pump();
      expect(restoredSlotId, 'slot2222bbbb');
      expect(find.text('已还原原壁纸'), findsOneWidget);
    });

    testWidgets('手动导出反馈区展示 3 步指引与复制目标路径按钮', (tester) async {
      String? copiedText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });

      await pumpRearScreenPage(
        tester,
        buildViewData(
          deployStatus: RearScreenDeployStatus.fallbackManual,
        ),
      );

      await tester.ensureVisible(
        find.byKey(const ValueKey('rear_export_bundle_button')),
      );
      await tester.tap(
        find.byKey(const ValueKey('rear_export_bundle_button')),
      );
      await tester.pump();

      expect(find.byKey(const ValueKey('rear_feedback_box')), findsOneWidget);
      expect(find.textContaining('重命名为 rearscreen 覆盖至槽位目录'), findsOneWidget);

      final copyBtn =
          find.byKey(const ValueKey('rear_copy_target_path_button'));
      expect(copyBtn, findsOneWidget);
      await tester.ensureVisible(copyBtn);
      await tester.tap(copyBtn);
      await tester.pump();
      expect(
        copiedText,
        'Android/data/com.android.thememanager/files/MIUI/.ai_wallpaper/maml',
      );
    });

    testWidgets('360dp 窄屏与 1.25x 大字号下零布局溢出', (tester) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 3.0; // 360 x 740 dp
      tester.platformDispatcher.textScaleFactorTestValue = 1.25;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });

      await pumpRearScreenPage(
        tester,
        buildViewData(
          deployStatus: const RearScreenDeployStatus(
            shizukuState: 'ready',
            slots: [
              RearScreenSlotInfo(
                slotId: 'slotA_12345678',
                hasPocketPet: false,
                healthy: true,
                hasBackup: false,
              ),
              RearScreenSlotInfo(
                slotId: 'slotB_87654321',
                hasPocketPet: true,
                healthy: false,
                hasBackup: true,
              ),
            ],
            defaultSlotId: 'slotB_87654321',
          ),
        ),
      );
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(
        find.byKey(const ValueKey('rear_primary_action_button')),
      );
      await tester.tap(
        find.byKey(const ValueKey('rear_primary_action_button')),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('4 种背屏样式可切换并同步更新 1:1 实时预览，机型预设切换保留 styleMode',
        (tester) async {
      late ValueNotifier<SettingsViewData> notifier;
      RearScreenCalibration? latestCal;

      SettingsViewData makeData(RearScreenCalibration cal) => buildViewData(
            deployStatus: RearScreenDeployStatus.fallbackManual,
            calibration: cal,
            onUpdateCalibration: (next) {
              latestCal = next;
              notifier.value = SettingsViewData(
                snapshot: notifier.value.snapshot.copyWith(calibration: next),
                iosLiveActivityEnabled: notifier.value.iosLiveActivityEnabled,
                hapticsEnabled: notifier.value.hapticsEnabled,
                capabilities: notifier.value.capabilities,
                notificationPreferences: notifier.value.notificationPreferences,
                notificationPermission: notifier.value.notificationPermission,
                scheduledNotifications: notifier.value.scheduledNotifications,
                onUpdateNotificationPreferences:
                    notifier.value.onUpdateNotificationPreferences,
                onUpdateCalibration: notifier.value.onUpdateCalibration,
                onToggleIosLiveActivity: notifier.value.onToggleIosLiveActivity,
                onToggleHaptics: notifier.value.onToggleHaptics,
                onToggleMacBridge: notifier.value.onToggleMacBridge,
                isActive: notifier.value.isActive,
                onExportRearScreen: notifier.value.onExportRearScreen,
                onLoadRearScreenStatus: notifier.value.onLoadRearScreenStatus,
              );
            },
          );

      notifier = await pumpRearScreenPage(
        tester,
        makeData(RearScreenCalibration.mi17Pro),
      );

      expect(
        find.byKey(const ValueKey('rear_preview_mode_editorial')),
        findsOneWidget,
      );

      for (final mode in RearScreenStyleMode.values) {
        final tile = find.byKey(ValueKey('rear_style_mode_${mode.wireValue}'));
        expect(tile, findsOneWidget);
        await tester.ensureVisible(tile);
        await tester.tap(tile);
        await tester.pump();
        expect(latestCal?.styleMode, mode);
        expect(
          find.byKey(ValueKey('rear_preview_mode_${mode.wireValue}')),
          findsOneWidget,
        );
      }

      // 切换至 17 Pro Max 机型时，保留当前选中的翻页时钟样式与 AOD 开关
      final proMaxBtn = find.text('17 Pro Max');
      await tester.ensureVisible(proMaxBtn);
      await tester.tap(proMaxBtn);
      await tester.pump();
      expect(latestCal?.preset, 'mi17promax');
      expect(latestCal?.styleMode, RearScreenStyleMode.flip);
      expect(latestCal?.aodEnabled, isTrue);
    });

    testWidgets('360dp 窄屏与 1.25x 大字号下遍历 4 种背屏样式零布局溢出', (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3.0; // 360 x 780 dp
      tester.platformDispatcher.textScaleFactorTestValue = 1.25;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });

      for (final mode in RearScreenStyleMode.values) {
        await pumpRearScreenPage(
          tester,
          buildViewData(
            deployStatus: RearScreenDeployStatus.fallbackManual,
            calibration: RearScreenCalibration.mi17Pro.copyWith(styleMode: mode),
          ),
        );
        expect(tester.takeException(), isNull, reason: 'mode=${mode.wireValue}');
      }
    });
  });
}
