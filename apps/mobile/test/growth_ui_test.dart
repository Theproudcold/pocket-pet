import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/achievements.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/engine/promotion_events.dart';
import 'package:pocket_pet_mobile/main.dart';
import 'package:pocket_pet_mobile/protocol/growth_catalog.dart';
import 'package:pocket_pet_mobile/protocol/models.dart';
import 'package:pocket_pet_mobile/screens/growth_archive_sheet.dart';
import 'package:pocket_pet_mobile/widgets/level_crest_badge.dart';
import 'package:pocket_pet_mobile/widgets/living_room_level_strip.dart';
import 'package:pocket_pet_mobile/widgets/pet_accessory_layer.dart';
import 'package:pocket_pet_mobile/widgets/pet_body_spec.dart';
import 'package:pocket_pet_mobile/widgets/pet_ceramic_painter.dart';
import 'package:pocket_pet_mobile/widgets/pet_stage_view.dart';
import 'package:pocket_pet_mobile/widgets/postcard_card.dart';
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

PetPromotionEvent _promotionTo({
  required PetStage fromStage,
  required PetStage toStage,
  int fromTier = 0,
  int toTier = 0,
  int path = 0,
}) =>
    PetPromotionEvent(
      fromStage: fromStage,
      toStage: toStage,
      fromTier: fromTier,
      toTier: toTier,
      evolutionPath: path,
      fromEvolutionPath: path,
    );

/// 6 个晋升节点与对应分镜 id
final List<({PetPromotionEvent event, String actId})> _promotionCases = [
  (
    event: _promotionTo(fromStage: PetStage.egg, toStage: PetStage.baby),
    actId: 'lv2',
  ),
  (
    event: _promotionTo(fromStage: PetStage.baby, toStage: PetStage.teen),
    actId: 'lv5',
  ),
  (
    event: _promotionTo(
      fromStage: PetStage.teen,
      toStage: PetStage.adult,
      path: 1,
    ),
    actId: 'lv10',
  ),
  (
    event: _promotionTo(
      fromStage: PetStage.adult,
      toStage: PetStage.adult,
      fromTier: 0,
      toTier: 1,
      path: 2,
    ),
    actId: 'lv15',
  ),
  (
    event: _promotionTo(
      fromStage: PetStage.adult,
      toStage: PetStage.adult,
      fromTier: 1,
      toTier: 2,
      path: 2,
    ),
    actId: 'lv20',
  ),
  (
    event: _promotionTo(
      fromStage: PetStage.adult,
      toStage: PetStage.adult,
      fromTier: 2,
      toTier: 3,
      path: 2,
    ),
    actId: 'lv30',
  ),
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

    testWidgets('成长档案展示旅途明信片相册与日常轻成就徽章', (WidgetTester tester) async {
      final base = _snapshotWithPet(
        stage: PetStage.adult,
        level: 12,
      );
      final withCard = base.copyWith(
        pet: base.pet.copyWith(
          growthTraits: const PetGrowthTraits(careCount: 3, workCount: 2),
        ),
        postcards: const [
          TravelPostcard(
            id: 'pc_1700014400000_jingdezhen_kiln',
            destinationId: 'jingdezhen_kiln',
            title: '景德镇 · 清晨柴窑',
            note: '天刚泛白时蹲在窑口听木柴轻响，带回一缕温润松烟气。',
            collectedAt: 1700014400000,
            durationHours: 4,
          ),
        ],
      );

      await tester.pumpWidget(
        _wrap(
          GrowthArchiveSheet(
            snapshot: withCard,
            onEquipAccessories: (_, _, _) {},
            onSwitchEvolutionPath: (_) {},
            onReplayCeremony: () {},
          ),
        ),
      );

      expect(find.byKey(const ValueKey('growth_postcard_album')), findsOneWidget);
      expect(find.text('已收集 1/12'), findsOneWidget);
      expect(find.byKey(const ValueKey('postcard_item_jingdezhen_kiln')), findsOneWidget);
      expect(find.byKey(const ValueKey('postcard_locked_reykjavik_aurora')), findsOneWidget);
      expect(find.byKey(const ValueKey('growth_achievements')), findsOneWidget);
      expect(find.text('● 旅途拾光'), findsOneWidget);
      expect(find.text('● 初遇照料'), findsOneWidget);
    });

    test('全部 12 张旅途明信片视觉映射与本地 WebP 资源文件 1:1 完整齐备', () {
      expect(postcardVisualCatalog.length, travelPostcardCatalog.length);
      for (final tpl in travelPostcardCatalog) {
        final meta = postcardVisualCatalog[tpl.destinationId];
        expect(meta, isNotNull, reason: '缺少视觉元数据: ${tpl.destinationId}');
        final file = File(meta!.assetPath);
        expect(
          file.existsSync(),
          isTrue,
          reason: '缺少明信片资源文件: ${meta.assetPath}',
        );
        expect(
          file.lengthSync(),
          greaterThan(4096),
          reason: '明信片资源文件异常过小: ${meta.assetPath}',
        );
        expect(meta.isRare, tpl.minHours >= 6);
      }
    });

    testWidgets('点击已收集明信片打开大图弹窗并支持 3D 翻面查看背面寄语与邮戳（360dp / 1.25x 无溢出）', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final base = _snapshotWithPet(stage: PetStage.adult, level: 12);
      final withCard = base.copyWith(
        postcards: const [
          TravelPostcard(
            id: 'pc_1700014400000_jingdezhen_kiln',
            destinationId: 'jingdezhen_kiln',
            title: '景德镇 · 清晨柴窑',
            note: '天刚泛白时蹲在窑口听木柴轻响，带回一缕温润松烟气。',
            collectedAt: 1700014400000,
            durationHours: 4,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(360, 740),
              textScaler: TextScaler.linear(1.25),
            ),
            child: Scaffold(
              body: GrowthArchiveSheet(
                snapshot: withCard,
                onEquipAccessories: (_, _, _) {},
                onSwitchEvolutionPath: (_) {},
                onReplayCeremony: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final cardFinder =
          find.byKey(const ValueKey('postcard_item_jingdezhen_kiln'));
      await tester.ensureVisible(cardFinder);
      await tester.pumpAndSettle();
      await tester.tap(cardFinder);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('postcard_viewer_dialog')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('postcard_front_face')),
        findsOneWidget,
      );
      expect(find.text('景德镇 · 清晨柴窑'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('postcard_flip_button')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('postcard_back_face')),
        findsOneWidget,
      );
      expect(find.text('POST CARD · POCKET PET'), findsOneWidget);
      expect(
        find.text('天刚泛白时蹲在窑口听木柴轻响，带回一缕温润松烟气。'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    test('detectNewlyUnlockedAchievements 精准捕获新解锁的成就且不重复触发', () {
      final initial = createInitialSnapshot(_nowMs);
      final afterCare = applyAction(initial, const FeedAction(), _nowMs);
      final firstUnlock = detectNewlyUnlockedAchievements(initial, afterCare);
      expect(firstUnlock.map((e) => e.id), ['first_care']);

      // 再次照料不应重复解锁
      final afterSecondCare = applyAction(afterCare, const CleanAction(), _nowMs);
      expect(detectNewlyUnlockedAchievements(afterCare, afterSecondCare), isEmpty);

      // 4 小时出游到期后应解锁 travel_card
      final startedTravel = applyAction(
        afterSecondCare,
        const StartActivityAction(
          activityType: PetActivityType.traveling,
          durationHours: 4,
        ),
        _nowMs,
      );
      final settledTravel = settleState(
        startedTravel,
        _nowMs + 4 * 3600000,
      );
      final travelUnlock =
          detectNewlyUnlockedAchievements(startedTravel, settledTravel);
      expect(travelUnlock.map((e) => e.id), ['travel_card']);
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

      // 初始存档 LV.2 初生雏雀 / 累计 exp 80 → LV.2 级内进度 20/70，且满元气显示 ×1.25
      expect(find.text('LV.02 · 初生雏雀'), findsOneWidget);
      expect(find.text('20/70'), findsOneWidget);
      expect(find.text('×1.25'), findsOneWidget);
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
              exp: 7334,
              stage: PetStage.adult,
              evolutionPath: 1,
              ascensionTier: 3,
              expMultiplierPercent: 125,
              onTap: () => tapped = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('LV.30 · 墨窑 · 守夜枭雀'), findsOneWidget);
      expect(find.text('传世'), findsOneWidget);
      expect(find.text('99/500'), findsOneWidget);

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

  group('3D 成长资产', () {
    test('3D 实体勋章按阶段与阶位映射 7 枚零重复资源', () {
      expect(
        LevelCrestBadge.medalIndexFor(
          stage: PetStage.egg,
          ascensionTier: 0,
        ),
        0,
      );
      expect(
        LevelCrestBadge.medalIndexFor(
          stage: PetStage.baby,
          ascensionTier: 0,
        ),
        1,
      );
      expect(
        LevelCrestBadge.medalIndexFor(
          stage: PetStage.teen,
          ascensionTier: 0,
        ),
        2,
      );
      for (var tier = 0; tier <= 3; tier++) {
        expect(
          LevelCrestBadge.medalIndexFor(
            stage: PetStage.adult,
            ascensionTier: tier,
          ),
          tier + 3,
        );
      }
      final assets = <String>{
        for (final (stage, tier) in const [
          (PetStage.egg, 0),
          (PetStage.baby, 0),
          (PetStage.teen, 0),
          (PetStage.adult, 0),
          (PetStage.adult, 1),
          (PetStage.adult, 2),
          (PetStage.adult, 3),
        ])
          LevelCrestBadge.medalAssetFor(
            stage: stage,
            ascensionTier: tier,
          ),
      };
      expect(assets.length, 7);
      expect(
        LevelCrestBadge.medalAssetFor(
          stage: PetStage.adult,
          ascensionTier: 3,
        ),
        'assets/medals/medal_6.png',
      );
      // 越界阶位安全降级到传世勋章，不产生非法资源路径
      expect(
        LevelCrestBadge.medalAssetFor(
          stage: PetStage.adult,
          ascensionTier: 9,
        ),
        'assets/medals/medal_6.png',
      );
    });

    testWidgets('主屏 3D 配饰分件叠加层与宠物本体共享变换树', (WidgetTester tester) async {
      await tester.pumpWidget(
        _wrap(
          Center(
            child: PetStageView(
              expression: PetMoodExpression.happy,
              stage: PetStage.adult,
              evolutionPath: 1,
              ascensionTier: 1,
              size: 220,
              accessories: const PetAccessories(head: 1, face: 1, neck: 1),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 60));

      expect(find.byType(PetAccessoryLayer), findsOneWidget);
      for (final asset in const [
        'head_1_headphones',
        'face_1_glasses',
        'neck_1_scarf',
      ]) {
        expect(
          find.byKey(
            ValueKey('pet_accessory_assets/accessories/$asset.png'),
          ),
          findsOneWidget,
        );
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('成长档案配饰卡片展示 3D 配饰缩略图', (WidgetTester tester) async {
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

      for (final asset in const [
        'head_1_headphones',
        'head_2_beret',
        'head_3_bucket_hat',
        'head_4_crown',
        'face_1_glasses',
        'face_2_monocle',
        'face_3_shades',
        'neck_1_scarf',
        'neck_2_pendant',
        'neck_3_bowtie',
        'neck_4_cape',
        'neck_5_bandana',
      ]) {
        expect(
          find.byKey(
            ValueKey('growth_accessory_thumb_assets/accessories/$asset.png'),
          ),
          findsOneWidget,
        );
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('新增 6 件 3D 服饰与动作/微表情可在舞台与试妆工坊正常渲染', (WidgetTester tester) async {
      await tester.pumpWidget(
        _wrap(
          Center(
            child: PetStageView(
              expression: PetMoodExpression.working,
              stage: PetStage.adult,
              evolutionPath: 1,
              ascensionTier: 3,
              size: 220,
              accessories: const PetAccessories(head: 4, face: 2, neck: 4),
              fxTrigger: const PetFxTrigger(
                kind: PetFxKind.dressUp,
                id: 1,
                caption: '闪闪发亮!',
                reaction: PetReactionKind.dance,
                faceOverride: PetFaceOverride.sparkle,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 120));

      for (final asset in const [
        'head_4_crown',
        'face_2_monocle',
        'neck_4_cape',
      ]) {
        expect(
          find.byKey(
            ValueKey('pet_accessory_assets/accessories/$asset.png'),
          ),
          findsOneWidget,
        );
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('360dp / 1.25x 下配饰缩略图卡片无溢出', (WidgetTester tester) async {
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

      expect(
        find.byKey(
          const ValueKey(
            'growth_accessory_thumb_assets/accessories/neck_3_bowtie.png',
          ),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('6 阶零重复现代晋升分镜', () {
    test('6 个晋升节点解析为 6 套完全不同的分镜', () {
      final acts = _promotionCases
          .map((entry) => resolvePromotionAct(entry.event).id)
          .toList();
      expect(acts, const ['lv2', 'lv5', 'lv10', 'lv15', 'lv20', 'lv30']);
      expect(acts.toSet().length, 6);
    });

    test('重温晋升演出按当前阶位精准回放对应专属分镜', () {
      final base = createInitialSnapshot(_nowMs).pet;
      final profiles = [
        base.copyWith(stage: PetStage.baby),
        base.copyWith(stage: PetStage.teen),
        base.copyWith(stage: PetStage.adult, ascensionTier: 0),
        base.copyWith(stage: PetStage.adult, ascensionTier: 1),
        base.copyWith(stage: PetStage.adult, ascensionTier: 2),
        base.copyWith(stage: PetStage.adult, ascensionTier: 3),
      ];
      final acts = profiles
          .map((pet) => resolvePromotionAct(buildReplayPromotion(pet)).id)
          .toList();
      expect(acts, const ['lv2', 'lv5', 'lv10', 'lv15', 'lv20', 'lv30']);
    });

    testWidgets('6 套分镜均渲染真实宠物、3D 铭牌勋章与独有相位字幕', (WidgetTester tester) async {
      for (final entry in _promotionCases) {
        await tester.pumpWidget(
          _wrap(
            Stack(
              children: [
                PromotionCeremonyOverlay(
                  key: ValueKey('ceremony_${entry.actId}'),
                  event: entry.event,
                  petName: '糯米',
                  toTier: entry.event.toTier,
                  accessories: const PetAccessories(
                    head: 2,
                    face: 1,
                    neck: 3,
                  ),
                  onDismiss: () {},
                  onOpenArchive: () {},
                ),
              ],
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 900));

        expect(
          find.byKey(ValueKey('promotion_act_${entry.actId}')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ceremony_plaque_medal')),
          findsOneWidget,
        );
        expect(
          find.byKey(ValueKey('ceremony_phase_${entry.actId}')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    });

    testWidgets('360dp / 1.25x 下传世晋升分镜与 3D 铭牌勋章无溢出', (WidgetTester tester) async {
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
          Stack(
            children: [
              PromotionCeremonyOverlay(
                key: const ValueKey('narrow_ceremony'),
                event: _promotionTo(
                  fromStage: PetStage.adult,
                  toStage: PetStage.adult,
                  fromTier: 2,
                  toTier: 3,
                  path: 2,
                ),
                petName: '糯米',
                toTier: 3,
                accessories: const PetAccessories(head: 1, face: 1, neck: 1),
                onDismiss: () {},
                onOpenArchive: () {},
              ),
            ],
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 2300));

      expect(find.byKey(const ValueKey('promotion_act_lv30')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('ceremony_plaque_medal')),
        findsOneWidget,
      );
      expect(find.text('收下'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('晋升演出相位字幕、浮空勋章与底部铭牌避让系统状态栏与导航栏安全区', (WidgetTester tester) async {
      const topInset = 44.0;
      const bottomInset = 24.0;
      const viewportSize = Size(412, 915);
      tester.view.physicalSize = const Size(412 * 3, 915 * 3);
      tester.view.devicePixelRatio = 3.0;
      tester.view.padding = const FakeViewPadding(
        top: topInset * 3,
        bottom: bottomInset * 3,
      );
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetPadding();
      });

      for (final event in [
        _promotionTo(
          fromStage: PetStage.adult,
          toStage: PetStage.adult,
          fromTier: 0,
          toTier: 1,
          path: 2,
        ),
        _promotionTo(
          fromStage: PetStage.adult,
          toStage: PetStage.adult,
          fromTier: 2,
          toTier: 3,
          path: 2,
        ),
      ]) {
        final act = resolvePromotionAct(event);
        await tester.pumpWidget(
          _wrap(
            Stack(
              children: [
                PromotionCeremonyOverlay(
                  key: ValueKey('safe_area_ceremony_${act.id}'),
                  event: event,
                  petName: '糯米',
                  toTier: event.toTier,
                  accessories: const PetAccessories(head: 1),
                  onDismiss: () {},
                  onOpenArchive: () {},
                ),
              ],
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 2400));

        final phaseFinder = find.byKey(ValueKey('ceremony_phase_${act.id}'));
        expect(phaseFinder, findsOneWidget);
        final phaseRect = tester.getRect(phaseFinder);
        expect(
          phaseRect.top,
          greaterThanOrEqualTo(topInset + 10.0),
          reason: '${act.id} 相位字幕不应与系统状态栏重叠',
        );

        if (act == PromotionAct.heirloomVault) {
          final medalRect = tester.getRect(
            find.byKey(const ValueKey('ceremony_floating_medal')),
          );
          expect(
            medalRect.top,
            greaterThanOrEqualTo(phaseRect.bottom + 4.0),
            reason: '传世浮空勋章不应遮挡相位字幕或状态栏',
          );
        }

        final acceptRect = tester.getRect(
          find.byKey(const ValueKey('promotion_accept_button')),
        );
        expect(
          viewportSize.height - acceptRect.bottom,
          greaterThanOrEqualTo(bottomInset + 24.0),
          reason: '${act.id} 底部铭牌应完整避让系统导航栏安全区',
        );
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    });

    testWidgets('全套 12 件 3D 配饰渲染比例自然、眼部对齐且头饰不压眼', (WidgetTester tester) async {
      const stageSize = 240.0;
      const cases = <(PetAccessories, String)>[
        (PetAccessories(head: 1), 'head_1_headphones'),
        (PetAccessories(head: 2), 'head_2_beret'),
        (PetAccessories(head: 3), 'head_3_bucket_hat'),
        (PetAccessories(head: 4), 'head_4_crown'),
        (PetAccessories(face: 1), 'face_1_glasses'),
        (PetAccessories(face: 2), 'face_2_monocle'),
        (PetAccessories(face: 3), 'face_3_shades'),
        (PetAccessories(neck: 1), 'neck_1_scarf'),
        (PetAccessories(neck: 2), 'neck_2_pendant'),
        (PetAccessories(neck: 3), 'neck_3_bowtie'),
        (PetAccessories(neck: 4), 'neck_4_cape'),
        (PetAccessories(neck: 5), 'neck_5_bandana'),
      ];

      for (final (accessories, asset) in cases) {
        await tester.pumpWidget(
          _wrap(
            Center(
              child: SizedBox.square(
                key: const ValueKey('accessory_stage_box'),
                dimension: stageSize,
                child: PetAccessoryLayer(
                  accessories: accessories,
                  stage: PetStage.adult,
                  evolutionPath: 2,
                  size: stageSize,
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final stageRect = tester.getRect(
          find.byKey(const ValueKey('accessory_stage_box')),
        );
        final accFinder = find.byKey(
          ValueKey('pet_accessory_assets/accessories/$asset.png'),
        );
        expect(accFinder, findsOneWidget);
        final rect = tester.getRect(accFinder);
        // 所有配饰均为 1:1 画布 PNG，Image 宽高比即相对原图的拉伸倍率，必须保持自然不压扁
        final stretchRatio = rect.width / rect.height;
        expect(
          stretchRatio,
          inInclusiveRange(0.95, 1.05),
          reason: '$asset 渲染拉伸比异常 ($stretchRatio)',
        );

        // 对称正视眼镜与墨镜框体中心必须严格落在角色水平中轴（无悬空 3/4 右侧镜腿）
        if (asset == 'face_1_glasses' || asset == 'face_3_shades') {
          expect(
            rect.center.dx,
            closeTo(stageRect.center.dx, 1.5),
            reason: '$asset 应严格水平居中对齐双眼',
          );
        }

        final unit = stageSize / 172.0;
        final eyeCenterY =
            stageRect.top + stageSize / 2 + stageSize * 0.04 - 22.0 * unit;
        final headTopY =
            stageRect.top + stageSize / 2 + stageSize * 0.04 - 50.0 * unit;

        // 头戴耳机为正视包耳穿戴：头梁拱过头顶且双耳罩延展至眼侧太阳穴夹住头两侧
        if (asset == 'head_1_headphones') {
          expect(
            rect.top,
            lessThan(headTopY),
            reason: 'head_1_headphones 头梁应越过头顶弧线',
          );
          expect(
            rect.bottom,
            greaterThan(eyeCenterY),
            reason: 'head_1_headphones 耳罩应下探至太阳穴/眼侧而非压在额头上方',
          );
          expect(
            rect.width * 0.93,
            greaterThan(Pet3dBodySpec.adultKintsugi.headWidthUnits * unit),
            reason: 'head_1_headphones 总宽应大于头宽以从两侧夹贴头部',
          );
        } else if (asset.startsWith('head_')) {
          // 帽饰与冠冕底边不应压住金缮晴冠雀眼心（faceCenterYUnits = -22）
          expect(
            rect.bottom,
            lessThan(eyeCenterY + 6.0),
            reason: '$asset 不应下压遮挡眼睛',
          );
        }
      }
    });

    testWidgets('颈部与肩部服饰按 6 态真实颈宽/肩宽轮廓动态包覆而非浮贴胸前', (
      WidgetTester tester,
    ) async {
      const stageSize = 240.0;
      const unit = stageSize / 172.0;

      Future<Rect> measureAccessory({
        required PetStage stage,
        required int evolutionPath,
        required PetAccessories accessories,
        required String asset,
      }) async {
        await tester.pumpWidget(
          _wrap(
            Center(
              child: SizedBox.square(
                dimension: stageSize,
                child: PetAccessoryLayer(
                  accessories: accessories,
                  stage: stage,
                  evolutionPath: evolutionPath,
                  size: stageSize,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        final finder = find.byKey(
          ValueKey('pet_accessory_assets/accessories/$asset.png'),
        );
        expect(finder, findsOneWidget);
        return tester.getRect(finder);
      }

      // 墨窑守夜枭雀（neckWidth=108）比云团静眠雀（neckWidth=85）更宽，围巾/细绳/方巾必须随体宽自适应
      final inkScarf = await measureAccessory(
        stage: PetStage.adult,
        evolutionPath: 1,
        accessories: const PetAccessories(neck: 1),
        asset: 'neck_1_scarf',
      );
      final cloudScarf = await measureAccessory(
        stage: PetStage.adult,
        evolutionPath: 3,
        accessories: const PetAccessories(neck: 1),
        asset: 'neck_1_scarf',
      );
      expect(
        inkScarf.width * 0.93,
        greaterThanOrEqualTo(Pet3dBodySpec.adultInk.neckWidthUnits * unit * 0.96),
        reason: '墨窑枭雀围巾内容宽度应包覆完整颈宽（禁止退回 68u 浮贴）',
      );
      expect(
        inkScarf.width,
        greaterThan(cloudScarf.width + 20.0),
        reason: '围巾应按不同窑变形态颈宽轮廓动态贴合',
      );

      final inkCape = await measureAccessory(
        stage: PetStage.adult,
        evolutionPath: 1,
        accessories: const PetAccessories(neck: 4),
        asset: 'neck_4_cape',
      );
      expect(
        inkCape.width * 0.93,
        greaterThanOrEqualTo(
          Pet3dBodySpec.adultInk.shoulderWidthUnits * unit * 1.0,
        ),
        reason: '羊绒披肩内容宽度应完整覆过肩翼轮廓',
      );

      final inkBandana = await measureAccessory(
        stage: PetStage.adult,
        evolutionPath: 1,
        accessories: const PetAccessories(neck: 5),
        asset: 'neck_5_bandana',
      );
      expect(
        inkBandana.width * 0.93,
        greaterThanOrEqualTo(
          Pet3dBodySpec.adultInk.neckWidthUnits * unit * 0.96,
        ),
        reason: '墨陶三角方巾内容宽度应完整绕颈贴合',
      );

      final inkPendant = await measureAccessory(
        stage: PetStage.adult,
        evolutionPath: 1,
        accessories: const PetAccessories(neck: 2),
        asset: 'neck_2_pendant',
      );
      expect(
        inkPendant.width * 0.93,
        greaterThanOrEqualTo(
          Pet3dBodySpec.adultInk.neckWidthUnits * unit * 0.90,
        ),
        reason: '细绳琥珀坠两端应贴合颈部左右轮廓而非缩在肚皮中央',
      );
    });
  });
}
