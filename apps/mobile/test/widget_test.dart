import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/main.dart';

void main() {
  testWidgets('方向 A 主屏四页底部 Tab 栏与设置分组交互正常', (WidgetTester tester) async {
    await tester.pumpWidget(const PocketPetApp());
    await tester.pump();

    // 默认停留在「客厅」Tab，展示主角名、设备在线胶囊与待拍板预览条
    expect(find.text('糯米'), findsWidgets);
    expect(find.text('背屏在线'), findsOneWidget);
    expect(find.text('查看'), findsOneWidget);

    // 底部 Tab 栏包含 4 个一级导航项（客厅/照料/信箱/设置）+ 中央全局语音胶囊
    expect(find.byKey(const ValueKey('tab_living_room')), findsOneWidget);
    expect(find.byKey(const ValueKey('tab_care')), findsOneWidget);
    expect(find.byKey(const ValueKey('tab_inbox')), findsOneWidget);
    expect(find.byKey(const ValueKey('tab_settings')), findsOneWidget);
    expect(find.byKey(const ValueKey('dock_voice_button')), findsOneWidget);

    // 1. 点击客厅待拍板预览条的「查看」直达「信箱」Tab（且不再显示开发演练按钮）
    await tester.tap(find.text('查看'));
    await tester.pump();
    expect(find.text('决策信箱'), findsOneWidget);
    expect(find.text('长按 1s 批准'), findsOneWidget);
    expect(find.text('本地演练 · 模拟 Mac Agent 推送'), findsNothing);

    // 2. 切换至「照料」Tab 并执行喂食（原地完成不弹回首页，且不再显示时间快进演练）
    await tester.tap(find.byKey(const ValueKey('tab_care')));
    await tester.pump();
    expect(find.text('照料与日程'), findsOneWidget);
    expect(find.text('离线时间戳演练'), findsNothing);
    await tester.tap(find.text('正餐'));
    await tester.pump();
    expect(find.textContaining('喂食完成'), findsOneWidget);
    expect(find.text('照料与日程'), findsOneWidget);

    // 3. 切换至「设置」Tab，验证硬件延伸、语音 AI、体验档案与可折叠本地演练
    await tester.tap(find.byKey(const ValueKey('tab_settings')));
    await tester.pump();
    expect(find.text('硬件延伸 · 背屏与灵动岛'), findsOneWidget);
    expect(find.text('小米 17 Pro 妙享背屏校准'), findsOneWidget);
    expect(find.text('Mac 协同与语音 AI'), findsOneWidget);
    expect(find.text('办公静音仅字幕'), findsOneWidget);
    expect(find.text('体验与宠物档案'), findsOneWidget);
    expect(find.text('本地演练'), findsOneWidget);
    expect(find.text('3 选 1 方案'), findsNothing);

    // 展开底部「本地演练」分组后可看到模拟推送按钮
    await tester.ensureVisible(find.text('本地演练'));
    await tester.tap(find.text('本地演练'));
    await tester.pump();
    expect(find.text('3 选 1 方案'), findsOneWidget);

    // 4. 在任意 Tab 下点击中央语音胶囊均可唤起双路语音浮层
    await tester.tap(find.byKey(const ValueKey('dock_voice_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('静音字幕'), findsOneWidget);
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
      find.byKey(const ValueKey('switch_notifications_enabled')),
    );
    await tester.pump();

    // 分组与分项开关齐全
    expect(find.text('通知与提醒'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('switch_notifications_enabled')),
      findsOneWidget,
    );
    expect(find.text('待拍板决策提醒'), findsOneWidget);
    expect(find.text('挂机日程完成提醒'), findsOneWidget);
    expect(find.text('温和照料关怀提醒'), findsOneWidget);
    expect(find.text('夜间免打扰（23:00 – 08:00）'), findsOneWidget);
    expect(find.byKey(const ValueKey('button_test_notification')), findsOneWidget);

    // 关闭总开关折叠分项设置，再次开启恢复
    await tester.tap(find.byKey(const ValueKey('switch_notifications_enabled')));
    await tester.pump();
    await tester.pump();
    expect(find.text('待拍板决策提醒'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('switch_notifications_enabled')));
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

    // 1. 客厅 Tab
    expect(tester.takeException(), isNull);

    // 2. 照料 Tab
    await tester.tap(find.byKey(const ValueKey('tab_care')));
    await tester.pump();
    expect(tester.takeException(), isNull);

    // 3. 信箱 Tab
    await tester.tap(find.byKey(const ValueKey('tab_inbox')));
    await tester.pump();
    expect(tester.takeException(), isNull);

    // 4. 设置 Tab（含 ContentProvider 长 URI、导出按钮、试震按钮与折叠本地演练）
    await tester.tap(find.byKey(const ValueKey('tab_settings')));
    await tester.pump();
    expect(tester.takeException(), isNull);

    // 校验导出与 Shizuku 双按钮单行等高，不被挤成两行
    final exportBtn = tester.getSize(
      find.ancestor(
        of: find.text('导出 MAML 包'),
        matching: find.byType(OutlinedButton),
      ),
    );
    final shizukuBtn = tester.getSize(
      find.ancestor(
        of: find.text('Shizuku 检测写入'),
        matching: find.byType(FilledButton),
      ),
    );
    expect((exportBtn.height - shizukuBtn.height).abs(), lessThanOrEqualTo(2.0));

    // 展开底部「本地演练」并校验 +4h/+12h/+48h 虚弱 三按钮单行等高且无溢出
    await tester.ensureVisible(find.text('本地演练'));
    await tester.tap(find.text('本地演练'));
    await tester.pump();
    expect(tester.takeException(), isNull);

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

    for (final key in const [
      ValueKey('tab_care'),
      ValueKey('tab_inbox'),
      ValueKey('tab_settings'),
    ]) {
      await tester.tap(find.byKey(key));
      await tester.pump();
      expect(tester.takeException(), isNull);
    }

    await tester.ensureVisible(find.text('本地演练'));
    await tester.tap(find.text('本地演练'));
    await tester.pump();
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('dock_voice_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.takeException(), isNull);
  });
}
