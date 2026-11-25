import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/engine/promotion_events.dart';
import 'package:pocket_pet_mobile/main.dart';
import 'package:pocket_pet_mobile/protocol/growth_catalog.dart';
import 'package:pocket_pet_mobile/protocol/models.dart';
import 'package:pocket_pet_mobile/screens/growth_archive_sheet.dart';
import 'package:pocket_pet_mobile/widgets/level_crest_badge.dart';
import 'package:pocket_pet_mobile/widgets/living_room_level_strip.dart';
import 'package:pocket_pet_mobile/widgets/promotion_ceremony_overlay.dart';

const _nowMs = 1700000000000;

PocketPetSnapshot _snapshotWithPet({
  PetStage stage = PetStage.adult,
  int level = 20,
  int tier = 2,
  int path = 1,
  List<int> unlockedPaths = const [0, 1],
  PetAccessories accessories = const PetAccessories(),
}) {
  final base = createInitialSnapshot(_nowMs);
  return base.copyWith(
    pet: base.pet.copyWith(
      stage: stage,
      level: level,
      ascensionTier: tier,
      evolutionPath: path,
      unlockedPaths: unlockedPaths,
      accessories: accessories,
    ),
  );
}

Widget _wrap(Widget child) => MaterialApp(
      home: Scaffold(body: child),
    );

/// 覆盖 7 阶窑印的 (stage, evolutionPath, ascensionTier) 组合
const List<(PetStage, int, int)> _crestCases = [
  (PetStage.egg, 0, 0),
  (PetStage.baby, 0, 0),
  (PetStage.teen, 0, 0),
  (PetStage.adult, 0, 0),
  (PetStage.adult, 1, 0),
  (PetStage.adult, 2, 0),
  (PetStage.adult, 3, 0),
  (PetStage.adult, 0, 1),
  (PetStage.adult, 0, 2),
  (PetStage.adult, 0, 3),
];

void main() {
  group('旧存档兼容与晋升事件', () {
    test('旧存档缺省窑变 / 阶位 / 配饰字段时按基线默认值还原', () {
      final pet = PetProfile.fromJson(const {
        'name': '糯米',
        'species': 'origin',
        'stage': 'adult',
        'level': 12,
        'exp': 950,
        'coins': 260,
        'skinId': 'matte-porcelain',
      });

      expect(pet.evolutionPath, 0);
      expect(pet.ascensionTier, 0);
      expect(pet.growthTraits.careCount, 0);
      expect(pet.growthTraits.workCount, 0);
      expect(pet.growthTraits.idleHours, 0);
      expect(pet.unlockedPaths, isEmpty);
      expect(pet.accessories.equippedCount, 0);

      // 全字段 JSON round-trip 后数值不丢失
      final restored = PetProfile.fromJson(pet.toJson());
      expect(restored.toJson(), pet.toJson());
    });

    test('检测阶段跃迁与阶位跃迁，并生成回放事件', () {
      final base = createInitialSnapshot(_nowMs).pet;
      final adult = base.copyWith(
        stage: PetStage.adult,
        level: 10,
        ascensionTier: 0,
        evolutionPath: 2,
      );

      final stageEvent = detectPetPromotion(base, adult);
      expect(stageEvent, isNotNull);
      expect(stageEvent!.isStageChange, isTrue);
      expect(stageEvent.evolutionPath, 2);
      expect(stageEvent.headline, contains('晴冠雀'));

      final tierEvent = detectPetPromotion(
        adult,
        adult.copyWith(level: 20, ascensionTier: 2),
      );
      expect(tierEvent, isNotNull);
      expect(tierEvent!.isStageChange, isFalse);
      expect(tierEvent.headline, contains('器灵'));

      expect(detectPetPromotion(adult, adult), isNull);

      final replay = buildReplayPromotion(adult);
      expect(replay.isReplay, isTrue);
      expect(replay.headline, contains('重温'));
    });
  });

  group('成长档案', () {
    testWidgets('LV.20 器灵后可轻触图鉴卡片窑变重塑并换装配饰', (WidgetTester tester) async {
      int? switchedPath;
      (int?, int?, int?)? equipped;

      await tester.pumpWidget(
        _wrap(
          GrowthArchiveSheet(
            snapshot: _snapshotWithPet(),
            onEquipAccessories: (head, face, neck) =>
                equipped = (head, face, neck),
            onSwitchEvolutionPath: (path) => switchedPath = path,
            onReplayCeremony: () {},
          ),
        ),
      );

      expect(find.byKey(const ValueKey('growth_timeline')), findsOneWidget);
      expect(find.text('LV.20 器灵后可窑变重塑'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('growth_path_card_2')));
      await tester.pump();
      expect(switchedPath, 2);

      await tester.ensureVisible(
        find.byKey(const ValueKey('growth_accessory_0_1')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('growth_accessory_0_1')));
      await tester.pump();
      expect(equipped, (1, null, null));
    });

    testWidgets('LV.20 以下图鉴不可切换，未达阶位的配饰显示锁定且不可点击', (WidgetTester tester) async {
      int? switchedPath;
      var equipCalls = 0;

      await tester.pumpWidget(
        _wrap(
          GrowthArchiveSheet(
            snapshot: _snapshotWithPet(level: 15, tier: 1, path: 0),
            onEquipAccessories: (_, _, _) => equipCalls += 1,
            onSwitchEvolutionPath: (path) => switchedPath = path,
            onReplayCeremony: () {},
          ),
        ),
      );

      expect(find.text('LV.20 器灵后可窑变重塑'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('growth_path_card_3')),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(switchedPath, isNull);

      // 头部 1（LV.15 可用）可点击，头部 2（LV.20）锁定
      await tester.ensureVisible(
        find.byKey(const ValueKey('growth_accessory_0_1')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('growth_accessory_0_1')));
      await tester.pump();
      expect(equipCalls, 1);

      await tester.tap(
        find.byKey(const ValueKey('growth_accessory_0_2')),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(equipCalls, 1);
    });

    testWidgets('重温晋升演出按钮触发回放回调', (WidgetTester tester) async {
      var replayed = false;
      await tester.pumpWidget(
        _wrap(
          GrowthArchiveSheet(
            snapshot: _snapshotWithPet(),
            onEquipAccessories: (_, _, _) {},
            onSwitchEvolutionPath: (_) {},
            onReplayCeremony: () => replayed = true,
          ),
        ),
      );

      await tester.ensureVisible(
        find.byKey(const ValueKey('growth_replay_button')),
      );
      await tester.tap(find.byKey(const ValueKey('growth_replay_button')));
      await tester.pump();
      expect(replayed, isTrue);
    });
  });

  group('晋升演出', () {
    testWidgets('分幕演出展示铭牌、双按钮并在收下后回调关闭', (WidgetTester tester) async {
      final base = createInitialSnapshot(_nowMs).pet;
      final next = base.copyWith(stage: PetStage.adult, level: 10, evolutionPath: 1);
      final event = detectPetPromotion(base, next)!;
      var dismissed = false;
      var archiveOpened = false;

      await tester.pumpWidget(
        _wrap(
          Stack(
            children: [
              PromotionCeremonyOverlay(
                event: event,
                petName: '糯米',
                onDismiss: () => dismissed = true,
                onOpenArchive: () => archiveOpened = true,
              ),
            ],
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 2600));
      expect(
        find.byKey(const ValueKey('promotion_ceremony_overlay')),
        findsOneWidget,
      );
      expect(find.text('收下'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('promotion_archive_button')),
        findsOneWidget,
      );
      expect(find.textContaining('阶段晋升'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('promotion_accept_button')));
      await tester.pump();
      expect(dismissed, isTrue);

      await tester.tap(find.byKey(const ValueKey('promotion_archive_button')));
      await tester.pump();
      expect(archiveOpened, isTrue);
    });
  });

  group('客厅等级条与窑印徽标', () {
    testWidgets('客厅等级条渲染窑印徽标、等级文案与经验进度', (WidgetTester tester) async {
      await tester.pumpWidget(const PocketPetApp());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final strip = find.byKey(const ValueKey('growth_level_capsule'));
      expect(strip, findsOneWidget);
      expect(find.byType(LivingRoomLevelStrip), findsOneWidget);
      expect(
        find.descendant(of: strip, matching: find.byType(LevelCrestBadge)),
        findsOneWidget,
      );

      // 初始存档 LV.2 初生雏雀 / 累计 exp 120 → 级内进度 20/100
      expect(find.text('LV.02 · 初生雏雀'), findsOneWidget);
      expect(find.text('20/100'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('growth_level_exp_bar')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('7 阶窑印组合均可正常绘制且越界阶位安全降级', (WidgetTester tester) async {
      await tester.pumpWidget(
        _wrap(
          Center(
            child: Wrap(
              children: [
                for (final (stage, path, tier) in _crestCases)
                  Padding(
                    padding: const EdgeInsets.all(4),
                    child: LevelCrestBadge(
                      stage: stage,
                      evolutionPath: path,
                      ascensionTier: tier,
                      size: 28,
                    ),
                  ),
                // 越界阶位与越界路径需安全降级，不抛绘制异常
                const LevelCrestBadge(
                  stage: PetStage.adult,
                  evolutionPath: 9,
                  ascensionTier: 8,
                  size: 40,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(
        find.byType(LevelCrestBadge),
        findsNWidgets(_crestCases.length + 1),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('成长档案头部复用窑印徽标且时间线按等级递增', (WidgetTester tester) async {
      await tester.pumpWidget(
        _wrap(
          GrowthArchiveSheet(
            snapshot: _snapshotWithPet(level: 20, tier: 2, path: 1),
            onEquipAccessories: (_, _, _) {},
            onSwitchEvolutionPath: (_) {},
            onReplayCeremony: () {},
          ),
        ),
      );
      await tester.pump();

      expect(
        find.descendant(
          of: find.byKey(const ValueKey('growth_archive_sheet')),
          matching: find.byType(LevelCrestBadge),
        ),
        findsOneWidget,
      );

      // 时间线按等级严格递增：成年窑变 LV.10 必须排在釉华 LV.15 之前
      expect(GrowthCatalog.timelineNodes, const [
        '暖釉瓷蛋',
        '初生雏雀',
        '少年团雀',
        '成年窑变 LV.10',
        '釉华 LV.15',
        '器灵 LV.20',
        '传世 LV.30',
      ]);
      expect(GrowthCatalog.timelineNodeLevels, const [1, 2, 5, 10, 15, 20, 30]);
      final adultX = tester.getTopLeft(find.text('成年窑变 LV.10')).dx;
      final bloomX = tester.getTopLeft(find.text('釉华 LV.15')).dx;
      expect(adultX, lessThan(bloomX));
      expect(tester.takeException(), isNull);
    });

    testWidgets('360dp / 1.25x 大字号下等级条不溢出且高度克制', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 3.0; // 360 x 740 dp
      tester.platformDispatcher.textScaleFactorTestValue = 1.25;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });

      var tapped = false;
      await tester.pumpWidget(
        _wrap(
          Center(
            child: LivingRoomLevelStrip(
              level: 30,
              exp: 199,
              stage: PetStage.adult,
              evolutionPath: 1,
              ascensionTier: 3,
              onTap: () => tapped = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('LV.30 · 墨窑 · 守夜枭雀'), findsOneWidget);
      expect(find.text('传世'), findsOneWidget);
      expect(find.text('99/100'), findsOneWidget);

      final size = tester.getSize(find.byType(LivingRoomLevelStrip));
      expect(size.width, lessThanOrEqualTo(LivingRoomLevelStrip.maxWidth));
      expect(size.height, lessThan(64));

      await tester.tap(find.byKey(const ValueKey('growth_level_exp_bar')));
      expect(tapped, isTrue);
    });

    testWidgets('360dp / 1.25x 大字号下成长档案头部与时间线无溢出', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 3.0;
      tester.platformDispatcher.textScaleFactorTestValue = 1.25;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });

      await tester.pumpWidget(
        _wrap(
          GrowthArchiveSheet(
            snapshot: _snapshotWithPet(level: 30, tier: 3, path: 2),
            onEquipAccessories: (_, _, _) {},
            onSwitchEvolutionPath: (_) {},
            onReplayCeremony: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('growth_archive_sheet')),
          matching: find.byType(LevelCrestBadge),
        ),
        findsOneWidget,
      );
    });
  });

  testWidgets('主屏等级胶囊可打开成长档案', (WidgetTester tester) async {
    await tester.pumpWidget(const PocketPetApp());
    await tester.pump();

    expect(find.byKey(const ValueKey('growth_level_capsule')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('growth_level_capsule')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byKey(const ValueKey('growth_timeline')), findsOneWidget);
    expect(find.text('窑变图鉴'), findsOneWidget);
    expect(find.text('模块化微配饰'), findsOneWidget);
    // 档案头部与客厅各一枚窑印徽标，视觉保持一致
    expect(find.byType(LevelCrestBadge), findsNWidgets(2));
    // 时间线节点已按等级递增排列
    expect(
      tester.getTopLeft(find.text('成年窑变 LV.10')).dx,
      lessThan(tester.getTopLeft(find.text('釉华 LV.15')).dx),
    );
  });
}
