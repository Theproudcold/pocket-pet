import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/achievements.dart';
import 'package:pocket_pet_mobile/main.dart';
import 'package:pocket_pet_mobile/services/feedback_choreographer.dart';
import 'package:pocket_pet_mobile/services/haptic_director.dart';
import 'package:pocket_pet_mobile/widgets/achievement_banner_overlay.dart';
import 'package:pocket_pet_mobile/widgets/floating_tab_dock.dart';
import 'package:pocket_pet_mobile/widgets/whisper_toast.dart';

void main() {
  group('FeedbackChoreographer 统一反馈与联动脉冲单元测试', () {
    test('showWhisper 同步更新语义、时长与跨组件联动脉冲', () {
      final choreographer = FeedbackChoreographer();
      addTearDown(choreographer.dispose);

      var actionTapped = false;
      choreographer.showWhisper(
        '收到 Codex 待拍板：推送 main 分支？',
        tone: WhisperTone.highRisk,
        action: WhisperAction(
          label: '去审阅',
          onTap: () => actionTapped = true,
        ),
        targets: const [
          LinkageTarget.decisionBar,
          LinkageTarget.dockInbox,
          LinkageTarget.statusBadge,
        ],
      );

      final w = choreographer.whisper.value;
      expect(w.visible, isTrue);
      expect(w.tone, WhisperTone.highRisk);
      expect(w.durationMs, 3400);
      expect(w.action?.label, '去审阅');

      w.action!.onTap();
      expect(actionTapped, isTrue);

      final p = choreographer.pulse.value;
      expect(p.decisionBarSeq, 1);
      expect(p.decisionBarHighRisk, isTrue);
      expect(p.dockTarget, LinkageTarget.dockInbox);
      expect(p.dockPulseSeq, 1);
      expect(p.dockHighRisk, isTrue);
      expect(p.statusBadgeSeq, 1);

      choreographer.dismissWhisper();
      expect(choreographer.whisper.value.visible, isFalse);
      expect(choreographer.whisper.value.action, isNull);
    });

    test('高频连击触觉不单独弹出占位文案；有有效横幅时柔和合流波形，试震触觉正常弹出', () {
      final choreographer = FeedbackChoreographer();
      addTearDown(choreographer.dispose);

      // 1. 空闲态连击触觉被静默抑制，避免底部刷出「触觉 · 连击升温」
      choreographer.handleHapticPulse(
        const HapticPulseEvent(
          pattern: PetHapticPattern.comboTickT2,
          triggeredAt: 1000,
          sequenceId: 1,
        ),
      );
      expect(choreographer.whisper.value.visible, isFalse);

      // 2. 已有横幅时，触觉脉冲合流为波形而不覆盖横幅文案与语义
      choreographer.showWhisper(
        '喂食完成 · 饱食 +30',
        tone: WhisperTone.calm,
        targets: const [LinkageTarget.careBar, LinkageTarget.levelStrip],
        careActionKey: 'feed',
      );
      choreographer.handleHapticPulse(
        const HapticPulseEvent(
          pattern: PetHapticPattern.careFeed,
          triggeredAt: 1050,
          sequenceId: 2,
        ),
      );
      expect(choreographer.whisper.value.message, '喂食完成 · 饱食 +30');
      expect(
        choreographer.whisper.value.hapticPulse?.pattern,
        PetHapticPattern.careFeed,
      );
      expect(choreographer.pulse.value.careBarSeq, 1);
      expect(choreographer.pulse.value.careActionKey, 'feed');
      expect(choreographer.pulse.value.levelStripSeq, 1);

      // 3. 收起横幅后，独立试震触觉（如高危确认）仍可展示波形胶囊
      choreographer.dismissWhisper();
      choreographer.handleHapticPulse(
        const HapticPulseEvent(
          pattern: PetHapticPattern.holdConfirm,
          triggeredAt: 1200,
          sequenceId: 3,
        ),
      );
      expect(choreographer.whisper.value.visible, isTrue);
      expect(choreographer.whisper.value.message, '触觉 · 高危确认');
    });
  });

  group('通知胶囊交互与动效组件测试', () {
    testWidgets('WhisperToast 支持高危语义快捷动作点击，无动作时保持穿透', (tester) async {
      var actionClicked = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: WhisperToast(
                visible: true,
                message: '收到 Codex 待拍板',
                revision: 1,
                tone: WhisperTone.highRisk,
                actionLabel: '去审阅',
                onActionTap: () => actionClicked = true,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const ValueKey('whisper_toast_action')), findsOneWidget);
      expect(find.text('去审阅'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('whisper_toast_action')));
      await tester.pump();
      expect(actionClicked, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AchievementBannerOverlay 支持倒计时自动退场与上滑收起', (tester) async {
      const sample = PetAchievement(
        id: 'first_care',
        title: '初遇照料',
        subtitle: '第一次亲手照料糯米',
        unlocked: true,
      );
      var dismissCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                AchievementBannerOverlay(
                  achievement: sample,
                  autoDismissDuration: const Duration(milliseconds: 600),
                  onTap: () {},
                  onDismiss: () => dismissCount++,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.byKey(const ValueKey('achievement_banner_first_care')),
        findsOneWidget,
      );

      // 倒计时结束 + 210ms 退场动效后自动回调 onDismiss
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 260));
      expect(dismissCount, 1);

      // 重新挂载后验证向上轻扫收起
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                AchievementBannerOverlay(
                  achievement: sample,
                  autoDismissDuration: const Duration(milliseconds: 4000),
                  onTap: () {},
                  onDismiss: () => dismissCount++,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));
      await tester.fling(
        find.byKey(const ValueKey('achievement_banner_first_care')),
        const Offset(0, -120),
        600,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 280));
      expect(dismissCount, 2);
      expect(tester.takeException(), isNull);
    });

    testWidgets('全链路联动：注入待拍板触发带动作的轻语胶囊，点「去拍板」直达信箱并自动收起胶囊', (
      tester,
    ) async {
      await tester.pumpWidget(const PocketPetApp());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // 切到设置页进入「诊断与演练」二级页，注入一条 3 选 1 待拍板
      await tester.tap(find.byKey(const ValueKey('tab_settings')));
      await tester.pump();
      await tester.ensureVisible(
        find.byKey(const ValueKey('settings_diagnostics_entry')),
      );
      await tester.tap(
        find.byKey(const ValueKey('settings_diagnostics_entry')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      await tester.ensureVisible(find.text('3 选 1 方案'));
      await tester.tap(find.text('3 选 1 方案'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));

      // 轻语胶囊浮现且携带「去拍板」快捷入口
      expect(find.byKey(const ValueKey('whisper_toast_action')), findsOneWidget);
      expect(find.text('去拍板'), findsOneWidget);

      // 点击轻语胶囊快捷动作，直接跳转至信箱 Tab
      await tester.tap(find.byKey(const ValueKey('whisper_toast_action')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));

      final dock = tester.widget<FloatingTabDock>(find.byType(FloatingTabDock));
      expect(dock.currentTab, PocketPetTab.inbox);
      expect(find.byKey(const ValueKey('whisper_toast_action')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('窄屏大字号下照料触发成就横幅 + 轻语胶囊 + 等级条联动脉冲零溢出', (
      tester,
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
      await tester.pump(const Duration(milliseconds: 50));

      // 首次点击正餐：同时触发宠物进食动效、照料栏按钮脉冲、等级条扫光、轻语胶囊与顶部成就横幅
      await tester.tap(find.byKey(const ValueKey('living_room_care_feed')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));

      expect(
        find.byKey(const ValueKey('achievement_banner_first_care')),
        findsOneWidget,
      );
      expect(find.textContaining('喂食完成'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 等待顶部成就横幅与底部轻语胶囊自然退场
      await tester.pump(const Duration(milliseconds: 4200));
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.byKey(const ValueKey('achievement_banner_first_care')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
