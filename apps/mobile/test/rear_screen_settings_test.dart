import 'dart:convert';
import 'dart:io';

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
    AgentBridgeStatus? agent,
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
    final baseSnap = createInitialSnapshot(1700000000000).copyWith(agentBridge: agent);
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
      expect(find.text('手动导出模式'), findsOneWidget);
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
      expect(find.text('Shizuku 已就绪 · 需先生成系统壁纸'), findsOneWidget);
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
      expect(find.text('Shizuku 已就绪'), findsOneWidget);
      final countBadge = find.byKey(const ValueKey('rear_slot_count_badge'));
      expect(countBadge, findsOneWidget);
      expect(tester.widget<Text>(countBadge).data, '共 1 个');
      expect(find.text('一键写入背屏'), findsOneWidget);
      // 单槽位不显示多余选择器
      expect(find.byKey(const ValueKey('rear_slot_selector')), findsNothing);
      await tester.ensureVisible(
        find.byKey(const ValueKey('rear_primary_action_button')),
      );
      await tester.tap(
        find.byKey(const ValueKey('rear_primary_action_button')),
      );
      await tester.pumpAndSettle();
      expect(calledShizuku, isNull);
      expect(find.textContaining('single123456'), findsWidgets);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(calledShizuku, isNull);
      await tester.tap(find.byKey(const ValueKey('rear_primary_action_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认覆盖'));
      await tester.pumpAndSettle();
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
      expect(find.text('未写入 · #slot1111'), findsOneWidget);
      // 初始选中 slot1111aaaa（无备份，不应出现还原按钮）
      expect(
        find.byKey(const ValueKey('rear_restore_backup_button')),
        findsNothing,
      );

      // 点击「写入位置」打开底部抽屉，再切换到损坏但有备份的 slot2222bbbb
      await tester.ensureVisible(
        find.byKey(const ValueKey('rear_slot_selector')),
      );
      await tester.tap(
        find.byKey(const ValueKey('rear_slot_selector')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rear_slot_picker_sheet')), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const ValueKey('rear_slot_item_slot2222bbbb')),
      );
      await tester.tap(
        find.byKey(const ValueKey('rear_slot_item_slot2222bbbb')),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('rear_slot_picker_sheet')), findsNothing);
      expect(find.text('需修复 · #slot2222'), findsOneWidget);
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
      await tester.pumpAndSettle();
      expect(writtenSlotId, isNull);
      await tester.tap(find.text('确认覆盖'));
      await tester.pumpAndSettle();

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

    testWidgets('未确认备份的旧槽位不能继续覆盖，也可手动导出', (tester) async {
      await pumpRearScreenPage(
        tester,
        buildViewData(
          deployStatus: const RearScreenDeployStatus(
            shizukuState: 'ready',
            templateVersion: 4,
            slots: [
              RearScreenSlotInfo(
                slotId: 'legacy',
                hasPocketPet: true,
                healthy: true,
                hasBackup: false,
              ),
            ],
          ),
        ),
      );
      expect(find.textContaining('缺少有效备份'), findsOneWidget);
      expect(find.text('一键写入背屏'), findsNothing);
      expect(find.text('前往生成 AI 壁纸'), findsOneWidget);
      expect(find.text('手动导出'), findsOneWidget);
    });

    testWidgets('部署诊断区分导出、预览、真实读取、页面、同步及版本变化', (tester) async {
      final evidence = <String, dynamic>{
        'version': 4, 'currentVersion': 4, 'slotId': '', 'exportedAt': 1,
      };
      Future<void> check(String step) async {
        await pumpRearScreenPage(
          tester,
          buildViewData(deployStatus: RearScreenDeployStatus.fromMap({
            'shizukuState': 'not_installed', 'deployment': evidence,
          })),
        );
        expect(find.text(step), findsOneWidget);
        expect(find.textContaining('模板 v4'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await check('已导出');
      evidence['writtenAt'] = 2;
      evidence['slotId'] = 'one';
      await check('已写入并回读');
      evidence['previewAt'] = 3;
      await check('系统已预览');
      expect(find.textContaining('背屏已就绪'), findsNothing);
      evidence['readAt'] = 4;
      await check('背屏已读取');
      expect(find.textContaining('检查背屏桥接'), findsOneWidget);
      evidence['pageAt'] = 5;
      await check('页面已就绪');
      evidence['syncAt'] = 6;
      await check('背屏已就绪 · 快照已同步');
      evidence['changed'] = true;
      await check('待更新 · 上次页面已就绪');
      expect(find.textContaining('背屏已就绪'), findsNothing);
      expect(find.textContaining('重新应用'), findsOneWidget);
    });

    testWidgets('手动导出反馈区展示备份、覆盖、应用和恢复指引与复制目标路径按钮', (tester) async {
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
      expect(find.textContaining('确认备份可打开'), findsOneWidget);
      expect(find.textContaining('重命名为 rearscreen 覆盖至同一槽位'), findsOneWidget);
      expect(find.textContaining('还原时将备份复制回同一槽位'), findsOneWidget);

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

      for (final label in ['伴工时自动切换看板', '待机小动作']) {
        final toggle = find.text(label);
        await tester.ensureVisible(toggle);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
      }
      final privacy = find.text('解锁后显示任务和字幕');
      expect(latestCal?.showTaskDetails, isFalse);
      await tester.ensureVisible(privacy);
      await tester.tap(privacy);
      await tester.pumpAndSettle();
      expect(latestCal?.showTaskDetails, isTrue);

      // 切换机型时，保留样式、隐私设置和 AOD 开关
      final proMaxBtn = find.text('17 Pro Max');
      await tester.ensureVisible(proMaxBtn);
      await tester.tap(proMaxBtn);
      await tester.pump();
      expect(latestCal?.preset, 'mi17promax');
      expect(latestCal?.styleMode, RearScreenStyleMode.flip);
      expect(latestCal?.autoCompanion, isTrue);
      expect(latestCal?.ambientMotion, isFalse);
      expect(latestCal?.aodEnabled, isTrue);
      expect(latestCal?.showTaskDetails, isTrue);
    });

    testWidgets('两机型四种样式使用相同的安全区，长任务摘要只占一行', (tester) async {
      final fixture = jsonDecode(
        File('../../packages/protocol/rear-layout-cases.json').readAsStringSync(),
      );
      final task = fixture['task'] as String;
      for (final c in fixture['cases']) {
        final mode = RearScreenStyleMode.fromWire(c['style']);
        final preset = c['preset'] == 'mi17pro'
            ? RearScreenCalibration.mi17Pro
            : RearScreenCalibration.mi17ProMax;
        await pumpRearScreenPage(
          tester,
          buildViewData(
            deployStatus: RearScreenDeployStatus.fallbackManual,
            calibration: preset.copyWith(
              styleMode: mode,
              showTaskDetails: true,
              offsetX: c['x'],
              offsetY: c['y'],
            ),
            agent: AgentBridgeStatus(
              connected: true,
              activeCount: 2,
              workStartedAt: 100,
              currentTaskSummary: task,
              earnedCoinsThisSession: 0,
              updatedAt: 100,
            ),
          ),
        );
        final summary = tester.widget<Text>(find.text(task));
        expect(summary.overflow, TextOverflow.ellipsis);
        expect(summary.maxLines, 1);
        expect(tester.getSize(find.text(task)).width,
            lessThanOrEqualTo(c['expected']['clockWidth']));
        expect(tester.takeException(), isNull, reason: 'mode=${mode.wireValue}');
      }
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

    testWidgets(
        '11 槽位在 360dp 与 1.25x 大字号下主卡片保持单行收束，抽屉分组、折叠与原地还原正常',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 3.0; // 360 x 740 dp
      tester.platformDispatcher.textScaleFactorTestValue = 1.25;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final slots = <RearScreenSlotInfo>[
        RearScreenSlotInfo(
          slotId: 'e007fd7c1111',
          hasPocketPet: true,
          healthy: true,
          hasBackup: true,
          lastModifiedMs: nowMs - 10 * 60 * 1000,
        ),
        RearScreenSlotInfo(
          slotId: 'aefc0bb22222',
          hasPocketPet: true,
          healthy: true,
          hasBackup: true,
          lastModifiedMs: nowMs - 24 * 60 * 60 * 1000,
        ),
        RearScreenSlotInfo(
          slotId: '7cfed53a3333',
          hasPocketPet: true,
          healthy: true,
          hasBackup: false,
          lastModifiedMs: nowMs - 3 * 24 * 60 * 60 * 1000,
        ),
        for (var i = 1; i <= 8; i++)
          RearScreenSlotInfo(
            slotId: 'other0${i}_123456',
            hasPocketPet: false,
            healthy: true,
            hasBackup: false,
            lastModifiedMs: nowMs - (i + 3) * 24 * 60 * 60 * 1000,
          ),
      ];

      var currentStatus = RearScreenDeployStatus(
        shizukuState: 'ready',
        slots: slots,
        defaultSlotId: 'e007fd7c1111',
      );
      String? restoredSlotId;

      final baseData = buildViewData(
        deployStatus: currentStatus,
        onRestoreRearScreenSlot: (slotId) async {
          restoredSlotId = slotId;
          final updatedSlots = currentStatus.slots.map((s) {
            if (s.slotId == slotId) {
              // 模拟 Android 真机行为：还原后 .orig.zip 备份文件仍在，但包体已恢复健康原生壁纸
              return RearScreenSlotInfo(
                slotId: s.slotId,
                hasPocketPet: false,
                healthy: true,
                hasBackup: true,
                lastModifiedMs: nowMs,
              );
            }
            return s;
          }).toList(growable: false);
          currentStatus = RearScreenDeployStatus(
            shizukuState: 'ready',
            slots: updatedSlots,
            defaultSlotId: 'e007fd7c1111',
          );
          return (ok: true, message: '已还原原壁纸', errorCode: null);
        },
      );

      final notifier = ValueNotifier<SettingsViewData>(
        SettingsViewData(
          snapshot: baseData.snapshot,
          iosLiveActivityEnabled: false,
          hapticsEnabled: false,
          capabilities: baseData.capabilities,
          notificationPreferences: baseData.notificationPreferences,
          notificationPermission: baseData.notificationPermission,
          scheduledNotifications: baseData.scheduledNotifications,
          onUpdateNotificationPreferences:
              baseData.onUpdateNotificationPreferences,
          onUpdateCalibration: baseData.onUpdateCalibration,
          onToggleIosLiveActivity: baseData.onToggleIosLiveActivity,
          onToggleHaptics: baseData.onToggleHaptics,
          onToggleMacBridge: baseData.onToggleMacBridge,
          isActive: false,
          onExportRearScreen: baseData.onExportRearScreen,
          onLoadRearScreenStatus: () async => currentStatus,
          onRestoreRearScreenSlot: baseData.onRestoreRearScreenSlot,
        ),
      );
      addTearDown(notifier.dispose);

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
      expect(tester.takeException(), isNull);

      // 主卡片顶部计数、单行写入位置与主按钮同在，无多余平铺胶囊
      expect(find.text('Shizuku 已就绪'), findsOneWidget);
      expect(find.text('共 11 个'), findsOneWidget);
      expect(find.text('写入位置'), findsOneWidget);
      expect(find.text('已写入 · #e007fd7c'), findsOneWidget);
      expect(find.text('一键写入背屏'), findsOneWidget);
      expect(find.textContaining('槽位1'), findsNothing);

      // 打开底部抽屉
      await tester.ensureVisible(
        find.byKey(const ValueKey('rear_slot_selector')),
      );
      await tester.tap(
        find.byKey(const ValueKey('rear_slot_selector')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      expect(find.byKey(const ValueKey('rear_slot_picker_sheet')), findsOneWidget);
      expect(find.text('已写入 Pocket Pet（3）'), findsOneWidget);
      expect(find.text('其他系统 AI 壁纸（8）'), findsOneWidget);
      // 严禁多个槽位同时出现「当前」或「当前目标」
      expect(find.text('当前目标'), findsOneWidget);
      expect(find.textContaining('· 当前'), findsNothing);

      // 其余 8 个系统壁纸默认折叠，点击后可展开
      expect(
        find.byKey(const ValueKey('rear_slot_item_other01_123456')),
        findsNothing,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('rear_other_slots_toggle')),
      );
      await tester.tap(
        find.byKey(const ValueKey('rear_other_slots_toggle')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('rear_slot_item_other01_123456')),
        findsOneWidget,
      );

      // 在抽屉内直接还原第 2 个已写入槽位
      await tester.ensureVisible(
        find.byKey(const ValueKey('rear_slot_restore_aefc0bb22222')),
      );
      await tester.tap(
        find.byKey(const ValueKey('rear_slot_restore_aefc0bb22222')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(restoredSlotId, 'aefc0bb22222');
      expect(find.text('已写入 Pocket Pet（2）'), findsOneWidget);
      expect(find.text('其他系统 AI 壁纸（9）'), findsOneWidget);
      expect(find.text('已还原原壁纸'), findsWidgets);
      expect(
        find.byKey(const ValueKey('rear_slot_restore_aefc0bb22222')),
        findsNothing,
      );

      // 选中一个未写入系统壁纸后自动关闭抽屉并同步主卡片摘要
      await tester.ensureVisible(
        find.byKey(const ValueKey('rear_slot_item_other01_123456')),
      );
      await tester.tap(
        find.byKey(const ValueKey('rear_slot_item_other01_123456')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rear_slot_picker_sheet')), findsNothing);
      expect(find.text('未写入 · #other01_'), findsOneWidget);
    });
  });

  group('formatRearSlotTimestamp 时间格式化测试', () {
    test('区分无效值、今天、昨天、同年与跨年日期', () {
      final now = DateTime(2026, 12, 7, 11, 40);
      expect(formatRearSlotTimestamp(0, now: now), '');
      expect(formatRearSlotTimestamp(-100, now: now), '');
      expect(
        formatRearSlotTimestamp(
          DateTime(2026, 12, 7, 9, 5).millisecondsSinceEpoch,
          now: now,
        ),
        '今天 09:05',
      );
      expect(
        formatRearSlotTimestamp(
          DateTime(2026, 12, 6, 21, 30).millisecondsSinceEpoch,
          now: now,
        ),
        '昨天 21:30',
      );
      expect(
        formatRearSlotTimestamp(
          DateTime(2026, 12, 4, 8, 9).millisecondsSinceEpoch,
          now: now,
        ),
        '12月4日 08:09',
      );
      expect(
        formatRearSlotTimestamp(
          DateTime(2025, 11, 28, 15, 20).millisecondsSinceEpoch,
          now: now,
        ),
        '2025/11/28',
      );
    });
  });
}
