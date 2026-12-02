import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/main.dart';
import 'package:pocket_pet_mobile/protocol/models.dart';
import 'package:pocket_pet_mobile/widgets/combo_badge_overlay.dart';
import 'package:pocket_pet_mobile/widgets/floating_tab_dock.dart';
import 'package:pocket_pet_mobile/widgets/pet_stage_view.dart';

void main() {
  testWidgets('方向 A 主屏「客厅 / 商场 / 信箱 / 设置」导航、客厅照料栏与商场采买正常', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const PocketPetApp());
    await tester.pump();
    // 等待冷启动存档 hydrate 完成，避免异步回灌覆盖后续互动状态
    await tester.pump(const Duration(milliseconds: 50));

    // 默认停留在「客厅」Tab，展示主角名、状态胶囊与待拍板预览条
    expect(find.text('糯米'), findsWidgets);
    expect(find.byKey(const ValueKey('living_room_status_badge')), findsOneWidget);
    expect(find.text('查看'), findsOneWidget);

    // 客厅等级条（成长胶囊卡）：窑印徽标 + 等级 / 窑变文案 + 级内经验
    expect(find.byKey(const ValueKey('growth_level_capsule')), findsOneWidget);
    expect(find.text('LV.02 · 初生雏雀'), findsOneWidget);
    expect(find.text('20/70'), findsOneWidget);

    // 底部 Tab 栏包含 4 个一级导航项（客厅/商场/信箱/设置）+ 中央全局语音胶囊
    expect(find.byKey(const ValueKey('tab_living_room')), findsOneWidget);
    expect(find.byKey(const ValueKey('tab_shop')), findsOneWidget);
    expect(find.byKey(const ValueKey('tab_care')), findsNothing);
    expect(find.byKey(const ValueKey('tab_inbox')), findsOneWidget);
    expect(find.byKey(const ValueKey('tab_settings')), findsOneWidget);
    expect(find.byKey(const ValueKey('dock_voice_button')), findsOneWidget);

    // 客厅照料栏：四个即时互动动作 + 余量角标，旧零散快捷胶囊已移除
    final feedButton = find.byKey(const ValueKey('living_room_care_feed'));
    final snackButton = find.byKey(const ValueKey('living_room_care_snack'));
    final cleanButton = find.byKey(const ValueKey('living_room_care_clean'));
    final medicineButton = find.byKey(
      const ValueKey('living_room_care_medicine'),
    );
    expect(feedButton, findsOneWidget);
    expect(snackButton, findsOneWidget);
    expect(cleanButton, findsOneWidget);
    expect(medicineButton, findsOneWidget);
    expect(find.text('喂一顿正餐'), findsNothing);
    expect(find.text('轻声用药恢复'), findsNothing);
    expect(
      find.descendant(of: feedButton, matching: find.text('6')),
      findsOneWidget,
    );

    // 1. 客厅原地照料：正餐 / 零食 / 清洁 / 用药各自生效并扣减余量
    await tester.tap(feedButton);
    await tester.pump();
    expect(find.textContaining('喂食完成'), findsOneWidget);
    expect(
      find.descendant(of: feedButton, matching: find.text('5')),
      findsOneWidget,
    );

    await tester.tap(snackButton);
    await tester.pump();
    expect(find.textContaining('吃下小零食'), findsOneWidget);
    expect(
      find.descendant(of: snackButton, matching: find.text('3')),
      findsOneWidget,
    );

    await tester.tap(cleanButton);
    await tester.pump();
    expect(find.textContaining('毛发本来就很干净'), findsOneWidget);

    await tester.tap(medicineButton);
    await tester.pump();
    expect(find.textContaining('服药休息中'), findsOneWidget);
    expect(
      find.descendant(of: medicineButton, matching: find.text('1')),
      findsOneWidget,
    );

    // 2. 点击客厅待拍板预览条的「查看」直达「信箱」Tab（且不再显示开发演练按钮）
    await tester.tap(find.text('查看'));
    await tester.pump();
    expect(find.text('决策信箱'), findsOneWidget);
    expect(find.text('长按 1s 批准'), findsOneWidget);
    expect(find.text('本地演练 · 模拟 Mac Agent 推送'), findsNothing);

    // 3. 切换至「商场」Tab：补给商城 / 外观配饰馆 / 外出日程 / 状态参考
    await tester.tap(find.byKey(const ValueKey('tab_shop')));
    await tester.pump();
    expect(
      tester.widget<FloatingTabDock>(find.byType(FloatingTabDock)).currentTab,
      PocketPetTab.shop,
    );
    expect(find.text('补给商城'), findsOneWidget);
    expect(find.text('外观与配饰馆'), findsOneWidget);
    expect(find.text('外出日程 · 赚取金币与经验'), findsOneWidget);
    expect(find.text('当前状态参考'), findsOneWidget);
    // 原「日常照料」执行按钮已迁回客厅，商场不再重复出现
    expect(find.text('日常照料'), findsNothing);
    expect(find.text('照料与日程'), findsNothing);
    expect(find.text('库存 5'), findsOneWidget);
    expect(find.text('160 金币'), findsOneWidget);

    // 购买正餐：扣金币、加库存并即时反馈
    await tester.ensureVisible(find.byKey(const ValueKey('shop_buy_food')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('shop_buy_food')));
    await tester.pump();
    expect(find.text('已购入 温热主食'), findsOneWidget);
    expect(find.text('135 金币'), findsOneWidget);
    expect(find.text('库存 6'), findsOneWidget);

    // 外观与配饰馆入口打开成长档案，关闭后仍停留在商场
    await tester.ensureVisible(find.byKey(const ValueKey('shop_growth_entry')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('shop_growth_entry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const ValueKey('growth_archive_sheet')), findsOneWidget);
    await tester.tapAt(const Offset(8, 8));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('growth_archive_sheet')), findsNothing);

    // 4. 切换至「设置」Tab，验证二级设置入口与诊断演练页
    await tester.tap(find.byKey(const ValueKey('tab_settings')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('settings_rear_screen_entry')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings_mac_bridge_entry')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings_notifications_entry')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings_diagnostics_entry')),
      findsOneWidget,
    );

    await tester.ensureVisible(
      find.byKey(const ValueKey('settings_diagnostics_entry')),
    );
    await tester.tap(find.byKey(const ValueKey('settings_diagnostics_entry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('3 选 1 方案'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('settings_subpage_back')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // 5. 在任意 Tab 下点击中央语音胶囊均可唤起双路语音浮层
    await tester.tap(find.byKey(const ValueKey('dock_voice_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('静音字幕'), findsOneWidget);
  });

  testWidgets('客厅补给耗尽时点击正餐自动切到「商场」补货', (WidgetTester tester) async {
    await tester.pumpWidget(const PocketPetApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final feedButton = find.byKey(const ValueKey('living_room_care_feed'));
    // 初始余量 6，连续喂完，期间不应因缺货而静默失效
    for (var i = 0; i < 6; i++) {
      await tester.tap(feedButton);
      await tester.pump();
    }
    expect(
      find.descendant(of: feedButton, matching: find.text('0')),
      findsOneWidget,
    );

    // 余量为 0 时再点正餐：轻声提示并顺滑切到商场 Tab
    await tester.tap(feedButton);
    await tester.pump();
    expect(find.text('温热主食已用完，去商场补货'), findsOneWidget);
    final dock = tester.widget<FloatingTabDock>(find.byType(FloatingTabDock));
    expect(dock.currentTab, PocketPetTab.shop);
    // 金币充足（160 >= 25），商场上浮补货微点
    expect(dock.shopNeedsRestock, isTrue);
    expect(find.text('补给商城'), findsOneWidget);
    expect(find.text('库存 0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置页「通知与提醒」分组可切换总开关并发送测试通知', (WidgetTester tester) async {
    // 模拟原生通道：权限已授予，但系统未真正受理测试通知，用于验证温和降级反馈
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.pocketpet/native_bridge'),
      (call) async {
        return switch (call.method) {
          'getNotificationPermissionStatus' => 'granted',
          'showLocalNotification' => false,
          _ => null,
        };
      },
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(
        const MethodChannel('com.pocketpet/native_bridge'),
        null,
      );
    });

    await tester.pumpWidget(const PocketPetApp());
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('tab_settings')));
    await tester.pump();

    await tester.ensureVisible(
      find.byKey(const ValueKey('settings_notifications_entry')),
    );
    await tester.tap(
      find.byKey(const ValueKey('settings_notifications_entry')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    await tester.ensureVisible(
      find.byKey(const ValueKey('switch_notifications_enabled')),
    );
    await tester.pump();

    // 分组与分项开关齐全
    expect(find.text('通知与提醒'), findsWidgets);
    expect(
      find.byKey(const ValueKey('switch_notifications_enabled')),
      findsOneWidget,
    );
    expect(find.text('待拍板决策提醒'), findsOneWidget);
    expect(find.text('挂机日程完成提醒'), findsOneWidget);
    expect(find.text('温和照料关怀提醒'), findsOneWidget);
    expect(find.text('夜间免打扰（23:00 – 08:00）'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('button_test_notification')),
      findsOneWidget,
    );

    // 关闭总开关折叠分项设置，再次开启恢复
    await tester.tap(
      find.byKey(const ValueKey('switch_notifications_enabled')),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('待拍板决策提醒'), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey('switch_notifications_enabled')),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('待拍板决策提醒'), findsOneWidget);

    // 测试通知在无原生通道的测试环境安全降级并给出温和反馈
    // 将按钮滚动到视口中部，避免被底部悬浮 Tab 栏遮挡
    await Scrollable.ensureVisible(
      tester.element(find.byKey(const ValueKey('button_test_notification'))),
      alignment: 0.5,
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('button_test_notification')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('测试通知未送达，请先开启系统通知权限'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('未授权状态下冷启动自动申请权限，且设置页展示权限横幅与授权测试按钮', (WidgetTester tester) async {
    var permissionState = 'notDetermined';
    var requestCount = 0;
    var showCount = 0;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.pocketpet/native_bridge'),
      (call) async {
        switch (call.method) {
          case 'getNotificationPermissionStatus':
            return permissionState;
          case 'requestNotificationPermission':
            requestCount++;
            // 首次冷启动模拟用户先拒绝，随后点测试按钮时允许授权
            permissionState = requestCount == 1 ? 'denied' : 'granted';
            return permissionState;
          case 'showLocalNotification':
            showCount++;
            return permissionState == 'granted';
          default:
            return null;
        }
      },
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(
        const MethodChannel('com.pocketpet/native_bridge'),
        null,
      );
    });

    await tester.pumpWidget(const PocketPetApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // 冷启动检测到 notDetermined 时自动弹出过 1 次系统授权请求
    expect(requestCount, 1);

    // 进入「设置」→「通知与提醒」二级页可看到未授权提示横幅与「授权并发送测试通知」
    await tester.tap(find.byKey(const ValueKey('tab_settings')));
    await tester.pump();
    await tester.ensureVisible(
      find.byKey(const ValueKey('settings_notifications_entry')),
    );
    await tester.tap(
      find.byKey(const ValueKey('settings_notifications_entry')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.ensureVisible(
      find.byKey(const ValueKey('notification_permission_banner')),
    );
    await tester.pump();
    expect(find.text('尚未开启系统通知权限'), findsWidgets);
    expect(find.text('去系统设置'), findsWidgets);
    expect(find.text('授权并发送测试通知'), findsOneWidget);

    // 点击「授权并发送测试通知」自动申请权限并在授权后发送测试通知
    await Scrollable.ensureVisible(
      tester.element(find.byKey(const ValueKey('button_test_notification'))),
      alignment: 0.5,
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('button_test_notification')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    expect(requestCount, 2);
    expect(showCount, 1);
    expect(find.text('测试通知已发送，请查看通知栏'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('notification_permission_banner')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('小米 17 Pro 真机视口下全页面与展开设置项零布局溢出且双按钮等高单行', (
    WidgetTester tester,
  ) async {
    // 复现真机物理分辨率 1220x2656 @ 520dpi（逻辑视口 375.38 x 817.23 dp）
    tester.view.physicalSize = const Size(1220, 2656);
    tester.view.devicePixelRatio = 520 / 160;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(const PocketPetApp());
    await tester.pump();

    // 1. 客厅 Tab（含新增的单行照料栏）
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('living_room_care_feed')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('living_room_care_medicine')),
      findsOneWidget,
    );

    // 2. 商场 Tab
    await tester.tap(find.byKey(const ValueKey('tab_shop')));
    await tester.pump();
    expect(find.text('补给商城'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 3. 信箱 Tab
    await tester.tap(find.byKey(const ValueKey('tab_inbox')));
    await tester.pump();
    expect(tester.takeException(), isNull);

    // 4. 设置 Tab 与二级子页（背屏校准双按钮与诊断演练页）
    await tester.tap(find.byKey(const ValueKey('tab_settings')));
    await tester.pump();
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('settings_rear_screen_entry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.takeException(), isNull);

    // 校验背屏页收敛为单一主按钮与次要系统设置入口，无冗余换行溢出
    await tester.ensureVisible(
      find.byKey(const ValueKey('rear_primary_action_button')),
    );
    await tester.pump();
    final primaryBtn = tester.getSize(
      find.byKey(const ValueKey('rear_primary_action_button')),
    );
    final openSettingsBtn = tester.getSize(
      find.byKey(const ValueKey('rear_open_settings_button')),
    );
    expect(primaryBtn.height, inInclusiveRange(40.0, 52.0));
    expect(openSettingsBtn.height, lessThanOrEqualTo(44.0));
    expect(
      find.byKey(const ValueKey('rear_export_bundle_button')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('settings_subpage_back')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // 进入「诊断与演练」子页校验 +4h/+12h/+48h 虚弱 三按钮单行等高且无溢出
    await tester.ensureVisible(
      find.byKey(const ValueKey('settings_diagnostics_entry')),
    );
    await tester.tap(find.byKey(const ValueKey('settings_diagnostics_entry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(find.text('+4h'));
    await tester.pump();
    final ff4Btn = tester.getSize(
      find.ancestor(
        of: find.text('+4h'),
        matching: find.byType(OutlinedButton),
      ),
    );
    final ff48Btn = tester.getSize(
      find.ancestor(
        of: find.text('+48h 虚弱'),
        matching: find.byType(OutlinedButton),
      ),
    );
    expect((ff4Btn.height - ff48Btn.height).abs(), lessThanOrEqualTo(2.0));
    await tester.tap(find.byKey(const ValueKey('settings_subpage_back')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // 5. 全局双路语音抽屉
    await tester.tap(find.byKey(const ValueKey('dock_voice_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.takeException(), isNull);
  });

  testWidgets('极限窄屏与大字号 (360dp / 1.25x) 下全页面与语音浮层零布局溢出', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2220);
    tester.view.devicePixelRatio = 3.0; // 360 x 740 dp
    tester.platformDispatcher.textScaleFactorTestValue = 1.25;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });

    await tester.pumpWidget(const PocketPetApp());
    await tester.pump();
    expect(tester.takeException(), isNull);

    // 窄屏大字号下等级条保持 272dp 上限宽度与克制高度
    final levelStrip = find.byKey(const ValueKey('growth_level_capsule'));
    expect(levelStrip, findsOneWidget);
    final levelStripSize = tester.getSize(levelStrip);
    expect(levelStripSize.width, lessThanOrEqualTo(272));
    expect(levelStripSize.height, lessThan(64));

    for (final key in const [
      ValueKey('tab_shop'),
      ValueKey('tab_inbox'),
      ValueKey('tab_settings'),
    ]) {
      await tester.tap(find.byKey(key));
      await tester.pump();
      expect(tester.takeException(), isNull);
    }

    for (final entryKey in const [
      ValueKey('settings_rear_screen_entry'),
      ValueKey('settings_mac_bridge_entry'),
      ValueKey('settings_notifications_entry'),
      ValueKey('settings_diagnostics_entry'),
    ]) {
      await tester.ensureVisible(find.byKey(entryKey));
      await tester.tap(find.byKey(entryKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('settings_subpage_back')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(tester.takeException(), isNull);
    }

    await tester.tap(find.byKey(const ValueKey('dock_voice_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.takeException(), isNull);
  });

  testWidgets('心情轻语胶囊位于底部 Dock 上方且不压住顶栏，连点宠物可并发飘字并正常消散', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const PocketPetApp());
    await tester.pump();

    // 轻触宠物触发「糯米蹭了蹭你 · 心情 +6」与舞台飘字
    final petStage = find.byType(PetStageView);
    expect(petStage, findsOneWidget);
    await tester.tap(petStage);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));

    final toastFinder = find.byKey(const ValueKey('whisper_toast'));
    expect(toastFinder, findsOneWidget);
    expect(find.textContaining('心情 +6'), findsOneWidget);

    // 断言轻语胶囊位于顶栏状态胶囊下方、照料栏上方、且位于底部语音胶囊上方
    final statusBadgeRect = tester.getRect(
      find.byKey(const ValueKey('living_room_status_badge')),
    );
    final toastRect = tester.getRect(toastFinder);
    final careBarRect = tester.getRect(
      find.byKey(const ValueKey('living_room_care_feed')),
    );
    final dockVoiceRect = tester.getRect(
      find.byKey(const ValueKey('dock_voice_button')),
    );
    expect(toastRect.top, greaterThan(statusBadgeRect.bottom + 80));
    expect(toastRect.bottom, lessThanOrEqualTo(careBarRect.top));
    expect(toastRect.bottom, lessThanOrEqualTo(dockVoiceRect.top));

    // 连续点击两次，验证并发飘字与连击角标递进无异常
    await tester.tap(petStage);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tap(petStage);
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.text('×3'), findsOneWidget);

    // 等待飘字与轻语胶囊自然退场
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('combo_badge')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('连击阶梯规则：档位 / 窗口 / 收益结算 / 庆祝节奏与背屏同源', () {
    expect(comboTierFor(2), ComboTier.t1);
    expect(comboTierFor(9), ComboTier.t1);
    expect(comboTierFor(10), ComboTier.t2);
    expect(comboTierFor(25), ComboTier.t3);
    expect(comboTierFor(50), ComboTier.t4);
    expect(comboTierFor(99), ComboTier.t5);
    expect(comboTierFor(128), ComboTier.t5);

    expect(comboWindowMsFor(2), 1400);
    expect(comboWindowMsFor(10), 1250);
    expect(comboWindowMsFor(30), 1100);
    expect(comboWindowMsFor(128), 1100);

    const settled = [1, 2, 3, 10, 25, 50, 99, 100, 150, 200];
    for (final count in settled) {
      expect(shouldSettlePetTap(count), isTrue, reason: '×$count 应结算');
    }
    for (final count in [4, 5, 9, 11, 20, 24, 26, 49, 51, 98, 101, 128]) {
      expect(shouldSettlePetTap(count), isFalse, reason: '×$count 不应结算');
    }

    expect(comboCelebrationFor(10), ComboCelebration.warmHop);
    expect(comboCelebrationFor(20), ComboCelebration.warmHop);
    expect(comboCelebrationFor(25), ComboCelebration.sparkBurst);
    expect(comboCelebrationFor(40), ComboCelebration.sparkBurst);
    expect(comboCelebrationFor(50), ComboCelebration.ringSpin);
    expect(comboCelebrationFor(90), ComboCelebration.ringSpin);
    expect(comboCelebrationFor(99), ComboCelebration.fullGlow);
    expect(comboCelebrationFor(120), ComboCelebration.none);
    expect(comboCelebrationFor(150), ComboCelebration.fullGlow);
  });

  testWidgets('连击角标：第 1 击隐藏，×2 起浮现并在超时后柔和复位', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: PetStageView(
              expression: PetMoodExpression.idle,
              stage: PetStage.baby,
              size: 240,
            ),
          ),
        ),
      ),
    );
    final stage = find.byType(PetStageView);

    // 第 1 击维持分部位反应与常态大留白，不出现连击角标
    await tester.tap(stage);
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.byKey(const ValueKey('combo_badge')), findsNothing);

    // 第 2 击起展示常驻连击角标
    await tester.tap(stage);
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.byKey(const ValueKey('combo_badge')), findsOneWidget);
    expect(find.text('×2'), findsOneWidget);

    // 断连超时后干净复位并柔和淡出
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pump(const Duration(milliseconds: 260));
    expect(find.byKey(const ValueKey('combo_badge')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('连击跨档递进、×99 后继续累加，收益按节流规则结算', (WidgetTester tester) async {
    final settled = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: PetStageView(
              expression: PetMoodExpression.idle,
              stage: PetStage.baby,
              size: 240,
              onTapSettled: settled.add,
            ),
          ),
        ),
      ),
    );
    final stage = find.byType(PetStageView);

    for (var i = 0; i < 100; i++) {
      await tester.tap(stage);
      await tester.pump(const Duration(milliseconds: 20));
    }
    // 到 ×99 触发满格庆祝后仍继续累加，不截断不归零
    expect(find.text('×100'), findsOneWidget);
    expect(settled, [1, 2, 3, 10, 25, 50, 99, 100]);

    for (var i = 0; i < 28; i++) {
      await tester.tap(stage);
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.text('×128'), findsOneWidget);
    // ×101 ~ ×128 均非里程碑，不再追加结算
    expect(settled.last, 100);
    expect(tester.takeException(), isNull);
  });

  testWidgets('一轮连击结束时回传最终击数，超时后仅回调一次', (WidgetTester tester) async {
    final ended = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: PetStageView(
              expression: PetMoodExpression.idle,
              stage: PetStage.baby,
              size: 240,
              onComboEnd: ended.add,
            ),
          ),
        ),
      ),
    );
    final stage = find.byType(PetStageView);
    for (var i = 0; i < 5; i++) {
      await tester.tap(stage);
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(ended, isEmpty);

    // 断连超时（1400ms 窗口）后回调本轮最终击数，并经帧末调度只触发一次
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump();
    expect(ended, [5]);
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pump();
    expect(ended, [5]);
  });

  test('PetProfile / pet_tap 的连击字段对旧存档与前向兼容', () {
    final legacy = PetProfile.fromJson(const {
      'name': '糯米',
      'species': 'origin',
      'stage': 'baby',
      'level': 2,
      'exp': 140,
      'coins': 120,
      'skinId': 'default',
    });
    expect(legacy.maxTapCombo, 0);
    expect(legacy.toJson()['maxTapCombo'], 0);

    final negative = PetProfile.fromJson(const {
      'name': '糯米',
      'species': 'origin',
      'stage': 'baby',
      'level': 2,
      'exp': 140,
      'coins': 120,
      'skinId': 'default',
      'maxTapCombo': -3,
    });
    expect(negative.maxTapCombo, 0);

    final withCount = PetAction.fromJson(const {
      'type': 'pet_tap',
      'comboCount': 42,
    }) as PetTapAction;
    expect(withCount.comboCount, 42);
    final withoutCount =
        PetAction.fromJson(const {'type': 'pet_tap'}) as PetTapAction;
    expect(withoutCount.comboCount, isNull);
  });

  testWidgets('离开客厅（切换 Tab）时立即复位连击角标', (WidgetTester tester) async {
    Widget build(bool isActive) => MaterialApp(
      home: Scaffold(
        body: Center(
          child: PetStageView(
            expression: PetMoodExpression.idle,
            stage: PetStage.baby,
            size: 240,
            isActive: isActive,
          ),
        ),
      ),
    );

    await tester.pumpWidget(build(true));
    final stage = find.byType(PetStageView);
    await tester.tap(stage);
    await tester.tap(stage);
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text('×2'), findsOneWidget);

    await tester.pumpWidget(build(false));
    await tester.pump(const Duration(milliseconds: 260));
    expect(find.byKey(const ValueKey('combo_badge')), findsNothing);
  });
}
