import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/protocol/models.dart';
import 'package:pocket_pet_mobile/storage/pet_repository.dart';
import 'package:pocket_pet_mobile/widgets/frosted_surface.dart';
import 'package:pocket_pet_mobile/widgets/pet_ceramic_painter.dart';
import 'package:pocket_pet_mobile/widgets/pet_stage_view.dart';

void main() {
  group('主屏渲染流畅度与持久化性能防退化用例', () {
    testWidgets('PetStageView 在 isActive=false 时暂停后台呼吸 Ticker，切回可见后恢复', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: PetStageView(
                expression: PetMoodExpression.idle,
                stage: PetStage.baby,
                isActive: false,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      // 不可见状态下不安排持续呼吸动画帧回调，杜绝后台 Tab 空转
      expect(tester.binding.transientCallbackCount, 0);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: PetStageView(
                expression: PetMoodExpression.idle,
                stage: PetStage.baby,
                isActive: true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      // 再次切走后立即停止呼吸 Ticker
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: PetStageView(
                expression: PetMoodExpression.idle,
                stage: PetStage.baby,
                isActive: false,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
    });

    test('MatteCeramicPetPainter 动静分层：静态前景层在呼吸脉冲期间 0 重绘', () {
      final staticA = MatteCeramicPetPainter(
        expression: PetMoodExpression.idle,
        stage: PetStage.adult,
        isDarkCanvas: false,
        isBlinking: false,
        pulsePhase: 0.1,
        evolutionPath: 2,
        ascensionTier: 3,
        layer: CeramicPetPaintLayer.staticForeground,
      );
      final staticB = MatteCeramicPetPainter(
        expression: PetMoodExpression.idle,
        stage: PetStage.adult,
        isDarkCanvas: false,
        isBlinking: false,
        pulsePhase: 0.85,
        evolutionPath: 2,
        ascensionTier: 3,
        layer: CeramicPetPaintLayer.staticForeground,
      );
      expect(staticB.shouldRepaint(staticA), isFalse);

      // 雏雀无协同态且无阶位光韵时，动态背后层无内容且无需逐帧重绘
      final babyBackA = MatteCeramicPetPainter(
        expression: PetMoodExpression.idle,
        stage: PetStage.baby,
        isDarkCanvas: false,
        isBlinking: false,
        pulsePhase: 0.2,
        layer: CeramicPetPaintLayer.dynamicBack,
      );
      final babyBackB = MatteCeramicPetPainter(
        expression: PetMoodExpression.idle,
        stage: PetStage.baby,
        isDarkCanvas: false,
        isBlinking: false,
        pulsePhase: 0.9,
        layer: CeramicPetPaintLayer.dynamicBack,
      );
      expect(babyBackA.hasDynamicBackContent, isFalse);
      expect(babyBackB.shouldRepaint(babyBackA), isFalse);
    });

    testWidgets('FrostedSurface 按需跳过滚动卡片离屏 BackdropFilter，悬浮层保留模糊与边界隔离', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                FrostedSurface(
                  key: ValueKey('card_no_blur'),
                  useBackdropBlur: false,
                  child: Text('列表卡'),
                ),
                FrostedSurface(
                  key: ValueKey('dock_with_blur'),
                  useBackdropBlur: true,
                  child: Text('悬浮栏'),
                ),
              ],
            ),
          ),
        ),
      );

      expect(
        find.descendant(
          of: find.byKey(const ValueKey('card_no_blur')),
          matching: find.byType(BackdropFilter),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('dock_with_blur')),
          matching: find.byType(BackdropFilter),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('dock_with_blur')),
          matching: find.byType(RepaintBoundary),
        ),
        findsWidgets,
      );
    });

    test('PetRepository.saveSnapshot 对相同快照内容去重，避免冗余持久化与原生广播', () async {
      var notifyCalls = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('com.pocketpet/native_bridge'),
        (call) async {
          if (call.method == 'notifySnapshotChanged') {
            notifyCalls++;
          }
          return null;
        },
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(
          const MethodChannel('com.pocketpet/native_bridge'),
          null,
        );
      });

      final repo = PetRepository(useMemoryOnly: true);
      final snap = createInitialSnapshot(1700000000000);
      await repo.saveSnapshot(snap);
      await repo.saveSnapshot(snap);
      expect(notifyCalls, 1);

      final changed = applyAction(snap, const PetTapAction(), 1700000005000);
      await repo.saveSnapshot(changed);
      expect(notifyCalls, 2);
    });
  });
}
