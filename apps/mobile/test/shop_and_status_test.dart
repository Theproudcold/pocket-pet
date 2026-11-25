import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/main.dart';
import 'package:pocket_pet_mobile/protocol/models.dart';
import 'package:pocket_pet_mobile/screens/growth_archive_sheet.dart';
import 'package:pocket_pet_mobile/screens/shop_sheet.dart';
import 'package:pocket_pet_mobile/theme/direction_a_theme.dart';
import 'package:pocket_pet_mobile/widgets/floating_tab_dock.dart';
import 'package:pocket_pet_mobile/widgets/glaze_coin_icon.dart';

void main() {
  group('purchaseShopItem 纯函数结算契约', () {
    test('购买前先按时间戳结算到期打工金币，支持批量购买且保持原快照不可变', () {
      const startMs = 1700000000000;
      final base = createInitialSnapshot(startMs);
      final workingLowCoins = base.copyWith(
        pet: base.pet.copyWith(coins: 10),
        activity: const PetActivity(
          type: PetActivityType.working,
          label: '咖啡馆安静打工中',
          startedAt: startMs,
          endsAt: startMs + 2 * 3600000,
        ),
      );

      // 2 小时后打工到期：结算 +80 金币 +50 经验（元气 ×1.25），exp 80->130 升至 LV.3 另获 +15 金币 +1 窑晶，
      // 余额 10 -> 105，购入 3 份温热主食（75 金币）后剩 30 金币
      final result = purchaseShopItem(
        workingLowCoins,
        unitPrice: ShopItemKind.food.price,
        quantity: 3,
        applyInventory: (inv, qty) => inv.copyWith(food: inv.food + qty),
        nowMs: startMs + 2 * 3600000,
      );

      expect(result.purchased, isTrue);
      expect(result.totalCost, 75);
      expect(result.snapshot.pet.coins, 30);
      expect(result.snapshot.pet.level, 3);
      expect(result.snapshot.pet.kilnShards, base.pet.kilnShards + 1);
      expect(result.snapshot.inventory.food, base.inventory.food + 3);
      expect(result.snapshot.activity.type, PetActivityType.idle);
      // 原入参快照保持不可变
      expect(workingLowCoins.pet.coins, 10);
      expect(workingLowCoins.inventory.food, base.inventory.food);
    });

    test('金币不足时拒绝购买且不产生负金币，同时保留已推进的时间戳结算', () {
      const startMs = 1700000000000;
      final broke = createInitialSnapshot(startMs).copyWith(
        pet: createInitialSnapshot(startMs).pet.copyWith(coins: 15),
      );

      final result = purchaseShopItem(
        broke,
        unitPrice: ShopItemKind.food.price,
        quantity: 1,
        applyInventory: (inv, qty) => inv.copyWith(food: inv.food + qty),
        nowMs: startMs + 3600000,
      );

      expect(result.purchased, isFalse);
      expect(result.snapshot.pet.coins, 15);
      expect(result.snapshot.inventory.food, broke.inventory.food);
      expect(result.snapshot.events.lastTickAt, startMs + 3600000);
    });
  });

  group('客厅图标状态条与商场完整闭环回归测试', () {
    testWidgets('客厅展示图标化四维状态条，点击直达商场并支持 ×3 采买与未解锁配饰轻语', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(const PocketPetApp());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // 客厅展示图标化四维状态条
      final livingStrip = find.byKey(const ValueKey('living_room_status_strip'));
      expect(livingStrip, findsOneWidget);
      expect(find.byKey(const ValueKey('living_room_stat_hunger')), findsOneWidget);
      expect(find.byKey(const ValueKey('living_room_stat_hygiene')), findsOneWidget);
      expect(find.byKey(const ValueKey('living_room_stat_mood')), findsOneWidget);
      expect(find.byKey(const ValueKey('living_room_stat_health')), findsOneWidget);

      // 轻触客厅状态条直达商场
      await tester.tap(livingStrip);
      await tester.pump();
      expect(
        tester.widget<FloatingTabDock>(find.byType(FloatingTabDock)).currentTab,
        PocketPetTab.shop,
      );
      expect(find.byKey(const ValueKey('shop_status_strip')), findsOneWidget);

      // 切换 ×3 批量购买温热主食（初始 160 金币，库存 6 -> 扣 75 剩 85，库存 9）
      final qty3 = find.byKey(const ValueKey('shop_qty_3'));
      await tester.ensureVisible(qty3);
      await tester.pump();
      await tester.tap(qty3);
      await tester.pump();
      final buyFood = find.byKey(const ValueKey('shop_buy_food'));
      await tester.ensureVisible(buyFood);
      await tester.pump();
      await tester.tap(buyFood);
      await tester.pump();
      expect(find.text('已购入 温热主食 ×3'), findsOneWidget);
      expect(find.text('85 金币'), findsOneWidget);
      expect(find.text('库存 9'), findsOneWidget);

      // 雏雀阶段点击未解锁配饰给出阶位提示，不报错
      await tester.ensureVisible(
        find.byKey(const ValueKey('shop_accessory_0_1')),
      );
      await tester.tap(find.byKey(const ValueKey('shop_accessory_0_1')));
      await tester.pump();
      expect(find.textContaining('需达到 LV.15'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('商场 3D 配饰直换、掉落金币一键拾取、进行中日程二段召回及极限窄屏零溢出', (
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

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final base = createInitialSnapshot(nowMs);
      final richSnap = base.copyWith(
        pet: base.pet.copyWith(
          stage: PetStage.adult,
          level: 22,
          ascensionTier: 2,
          coins: 30,
          accessories: const PetAccessories(head: 0, face: 0, neck: 0),
        ),
        stats: const PetStats(
          hunger: 32,
          hygiene: 40,
          mood: 28,
          health: 38,
          isSick: true,
        ),
        inventory: const PetInventory(food: 0, snack: 0, medicine: 0),
        events: base.events.copyWith(coinDrop: 45),
        activity: PetActivity(
          type: PetActivityType.traveling,
          label: '外出采风中',
          startedAt: nowMs - 3600000,
          endsAt: nowMs + 3 * 3600000,
        ),
      );

      final dispatched = <PetAction>[];
      (int?, int?, int?)? equippedArgs;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: ShopSheet(
              embedded: true,
              snapshot: richSnap,
              onAction: dispatched.add,
              onBuyItem: (_, _) {},
              onFastForwardHours: (_) {},
              onOpenGrowthArchive: () {},
              onEquipAccessories: (head, face, neck) {
                equippedArgs = (head, face, neck);
              },
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      // 1. 顶栏待拾取金币按钮可见并派发 CollectCoinsAction
      final collectBtn = find.byKey(const ValueKey('shop_collect_coins'));
      expect(collectBtn, findsOneWidget);
      await tester.tap(collectBtn);
      await tester.pump();
      expect(dispatched.last, isA<CollectCoinsAction>());

      // 2. 虚弱断粮时展示对应推荐标签
      expect(find.byKey(const ValueKey('shop_recommend_food')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('shop_recommend_medicine')),
        findsOneWidget,
      );

      // 3. 高阶位宠物在活橱窗内单击已解锁配饰直接试戴
      final headphonesTile = find.byKey(const ValueKey('shop_accessory_0_1'));
      await tester.ensureVisible(headphonesTile);
      await tester.tap(headphonesTile);
      await tester.pump();
      expect(equippedArgs, (1, null, null));

      // 4. 进行中日程：首次点「提前召回」进入二次确认态，不立即取消；再次点击才派发取消
      final cancelBtn = find.byKey(
        const ValueKey('shop_cancel_activity_button'),
      );
      await tester.ensureVisible(cancelBtn);
      await tester.tap(cancelBtn);
      await tester.pump();
      expect(find.text('确认召回'), findsOneWidget);
      expect(dispatched.whereType<CancelActivityAction>(), isEmpty);

      await tester.tap(cancelBtn);
      await tester.pump();
      expect(dispatched.whereType<CancelActivityAction>().length, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('暖琥珀釉币专属造型、每日暖灶签到、成就赏金、组合礼盒、配饰提前购与灵活排班全闭环', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(const PocketPetApp());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // 先在客厅摸一次宠物，解锁「初遇照料」轻成就（赏金 +25 釉币）
      await tester.tap(find.byKey(const ValueKey('living_room_care_clean')));
      await tester.pump();

      // 切到商场 Tab
      await tester.tap(find.byKey(const ValueKey('tab_shop')));
      await tester.pump();

      // 1. 专属暖琥珀釉币图标在钱包胶囊与按钮中可见
      expect(
        find.byKey(const ValueKey('shop_wallet_glaze_coin')),
        findsOneWidget,
      );
      expect(find.byType(GlazeCoinIcon), findsWidgets);

      // 2. 每日暖灶首签：160 -> 190 金币，且按钮切为「今日已领」不可重复领取
      final checkInBtn = find.byKey(const ValueKey('shop_daily_checkin_button'));
      expect(checkInBtn, findsOneWidget);
      await tester.tap(checkInBtn);
      await tester.pump();
      expect(find.text('190 金币'), findsOneWidget);
      expect(find.text('今日已领'), findsOneWidget);

      // 3. 领取「初遇照料」成就赏金：190 -> 215 金币，领完后赏金行自动收起
      final claimFirstCare = find.byKey(
        const ValueKey('shop_claim_achievement_first_care'),
      );
      expect(claimFirstCare, findsOneWidget);
      await tester.tap(claimFirstCare);
      await tester.pump();
      expect(find.text('215 金币'), findsOneWidget);
      expect(claimFirstCare, findsNothing);

      // 4. 购买「日常暖食盒」（特惠 75 釉币，立省 15）：215 -> 140 金币，主食 6->8，零食 4->6
      final buyDailyBox = find.byKey(
        const ValueKey('shop_buy_bundle_dailyBox'),
      );
      await tester.ensureVisible(buyDailyBox);
      await tester.pump();
      await tester.tap(buyDailyBox);
      await tester.pump();
      expect(find.text('140 金币'), findsOneWidget);
      expect(find.text('库存 8'), findsOneWidget);

      // 5. 未解锁 3D 配饰「钛金微耳机」：点击弹出试戴预览 + 120 提前购，买下后扣至 20 金币并自动试戴
      final headphonesTile = find.byKey(const ValueKey('shop_accessory_0_1'));
      await tester.ensureVisible(headphonesTile);
      await tester.pump();
      await tester.tap(headphonesTile);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      expect(
        find.byKey(const ValueKey('shop_accessory_unlock_bar')),
        findsOneWidget,
      );
      final buyHeadphones = find.byKey(
        const ValueKey('shop_buy_accessory_0_1'),
      );
      await tester.ensureVisible(buyHeadphones);
      await tester.pump();
      await tester.tap(buyHeadphones);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      expect(find.text('20 金币'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('shop_accessory_unlock_bar')),
        findsNothing,
      );

      // 6. 外出日程切换「深度排班」后派发 4 小时咖啡馆打工（+160 金币）
      final deepShift = find.byKey(const ValueKey('shop_shift_deep'));
      await tester.ensureVisible(deepShift);
      await tester.pump();
      await tester.tap(deepShift);
      await tester.pump();
      expect(find.text('4h'), findsWidgets);
      final workCard = find.byKey(const ValueKey('shop_activity_working'));
      await tester.ensureVisible(workCard);
      await tester.pump();
      await tester.tap(workCard);
      await tester.pump();
      expect(
        find.byKey(const ValueKey('shop_active_activity_card')),
        findsOneWidget,
      );
      expect(find.textContaining('+160 金币'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('釉币提前购入的配饰在成长档案中同步解锁，且 GlazeCoinIcon 三种色调渲染正常', (
      WidgetTester tester,
    ) async {
      final base = createInitialSnapshot(1700000000000);
      final ownedSnap = base.copyWith(
        pet: base.pet.copyWith(
          ascensionTier: 0,
          ownedAccessories: const ['head:1'],
        ),
      );

      (int?, int?, int?)? equipped;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: Column(
              children: [
                const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    GlazeCoinIcon(size: 16, tone: GlazeCoinTone.standard, showShadow: true),
                    GlazeCoinIcon(size: 16, tone: GlazeCoinTone.onDark),
                    GlazeCoinIcon(size: 16, tone: GlazeCoinTone.muted),
                  ],
                ),
                Expanded(
                  child: GrowthArchiveSheet(
                    snapshot: ownedSnap,
                    onEquipAccessories: (head, face, neck) =>
                        equipped = (head, face, neck),
                    onSwitchEvolutionPath: (_) {},
                    onReplayCeremony: () {},
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 即使阶位为 0，已用釉币购入的 head:1 在成长档案里同样可点击试戴
      final chip = find.byKey(const ValueKey('growth_accessory_0_1'));
      await tester.ensureVisible(chip);
      await tester.pump();
      await tester.tap(chip);
      await tester.pump();
      expect(equipped, (1, null, null));
      expect(tester.takeException(), isNull);
    });

    testWidgets('极限窄屏与大字号 (360dp / 1.25x) 下商场空闲态（含排班切换、签到与组合礼盒）零溢出', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 3.0;
      tester.platformDispatcher.textScaleFactorTestValue = 1.25;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });

      final snap = createInitialSnapshot(1700000000000);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: ShopSheet(
              embedded: true,
              snapshot: snap,
              onAction: (_) {},
              onBuyItem: (_, _) {},
              onBuyBundle: (_) {},
              onFastForwardHours: (_) {},
              onOpenGrowthArchive: () {},
              onBuyAccessory: (_, _) {},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      // 展开未解锁配饰试戴预览与提前购操作条，窄屏大字号同样零溢出
      final lockedTile = find.byKey(const ValueKey('shop_accessory_0_1'));
      await tester.ensureVisible(lockedTile);
      await tester.pump();
      await tester.tap(lockedTile);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      expect(
        find.byKey(const ValueKey('shop_accessory_unlock_bar')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('三货币体系：窑晶灵感茶跨级回馈、邮戳驿站三档兑换、窑晶双币解锁配饰与提前窑变重塑', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(const PocketPetApp());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // 切到商场 Tab，核验三货币顶栏与今日经验节律
      await tester.tap(find.byKey(const ValueKey('tab_shop')));
      await tester.pump();
      expect(find.byKey(const ValueKey('shop_coins_capsule')), findsOneWidget);
      expect(find.byKey(const ValueKey('shop_shards_capsule')), findsOneWidget);
      expect(find.byKey(const ValueKey('shop_stamps_capsule')), findsOneWidget);
      expect(find.byKey(const ValueKey('shop_vitality_pill')), findsOneWidget);
      expect(find.byKey(const ValueKey('shop_daily_exp_rhythm')), findsOneWidget);
      expect(find.text('3 窑晶'), findsWidgets);
      expect(find.text('0 邮戳'), findsOneWidget);

      // 1. 消耗开箱 3 枚青釉窑晶冲泡「窑火灵感茶」：
      // exp 80 + 75(元气×1.25) = 155 -> 升至 LV.3，即时回馈 +15 金币 +1 窑晶（160->175 金币，窑晶 3-3+1=1）
      final kilnTeaBtn = find.byKey(const ValueKey('shop_use_kiln_tea'));
      await tester.ensureVisible(kilnTeaBtn);
      await tester.pump();
      await tester.tap(kilnTeaBtn);
      await tester.pump();
      expect(find.text('175 金币'), findsOneWidget);
      expect(find.text('1 窑晶'), findsOneWidget);

      // 2. 独立测试：KilnShardIcon / TravelStampIcon 三色调 + 邮戳驿站三档兑换 + 窑晶买配饰 + LV.12 提前窑变重塑
      final rich = createInitialSnapshot(1700000000000);
      final customSnap = rich.copyWith(
        pet: rich.pet.copyWith(
          stage: PetStage.adult,
          level: 12,
          exp: 1300,
          ascensionTier: 0,
          coins: 0,
          kilnShards: 12,
          travelStamps: 6,
          unlockedPaths: const [0],
        ),
      );
      final actions = <PetAction>[];
      (String, int)? shardBought;
      int? earlySwitchedPath;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: Column(
              children: [
                const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    KilnShardIcon(size: 16, tone: GlazeCoinTone.standard, showShadow: true),
                    KilnShardIcon(size: 16, tone: GlazeCoinTone.onDark),
                    KilnShardIcon(size: 16, tone: GlazeCoinTone.muted),
                    TravelStampIcon(size: 16, tone: GlazeCoinTone.standard, showShadow: true),
                    TravelStampIcon(size: 16, tone: GlazeCoinTone.onDark),
                    TravelStampIcon(size: 16, tone: GlazeCoinTone.muted),
                  ],
                ),
                Expanded(
                  child: ShopSheet(
                    embedded: true,
                    snapshot: customSnap,
                    onAction: actions.add,
                    onBuyItem: (_, _) {},
                    onFastForwardHours: (_) {},
                    onOpenGrowthArchive: () {},
                    onBuyAccessory: (_, _) {},
                    onBuyAccessoryWithShards: (slot, value) =>
                        shardBought = (slot, value),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      // 邮戳驿站兑换「行囊粮包」
      final redeemBtn = find.byKey(const ValueKey('shop_redeem_stamp_ration'));
      await tester.ensureVisible(redeemBtn);
      await tester.pump();
      await tester.tap(redeemBtn);
      await tester.pump();
      expect(
        actions.whereType<RedeemStampItemAction>().single.itemId,
        'stamp_ration',
      );

      // 0 釉币但有 12 窑晶时，展开未解锁配饰后可用窑晶按钮提前购
      final lockedTile = find.byKey(const ValueKey('shop_accessory_0_1'));
      await tester.ensureVisible(lockedTile);
      await tester.pump();
      await tester.tap(lockedTile);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      final buyWithShards = find.byKey(
        const ValueKey('shop_buy_accessory_shards_0_1'),
      );
      await tester.ensureVisible(buyWithShards);
      await tester.pump();
      await tester.tap(buyWithShards);
      await tester.pump();
      expect(shardBought, ('head', 1));

      // 成长档案 LV.12 成年且有 12 窑晶：点击其他窑变卡片触发 5 窑晶提前重塑回调
      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: GrowthArchiveSheet(
              snapshot: customSnap,
              onEquipAccessories: (_, _, _) {},
              onSwitchEvolutionPath: (_) {},
              onEarlySwitchEvolutionPath: (path) => earlySwitchedPath = path,
              onReplayCeremony: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final path2Card = find.byKey(const ValueKey('growth_path_card_2'));
      await tester.ensureVisible(path2Card);
      await tester.pump();
      await tester.tap(path2Card);
      await tester.pump();
      expect(earlySwitchedPath, 2);
      expect(tester.takeException(), isNull);
    });

    testWidgets('每周窑口手札领奖、客厅茶托底座多币购入陈列与 360dp/1.25x 零溢出', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 3.0;
      tester.platformDispatcher.textScaleFactorTestValue = 1.25;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });

      const nowMs = 1700000000000;
      final base = createInitialSnapshot(nowMs);
      final readySnap = base.copyWith(
        pet: base.pet.copyWith(
          coins: 300,
          kilnShards: 12,
          travelStamps: 6,
          weeklyJournalWeek: resolveCheckInWeek(nowMs),
          weeklyFeedCount: weeklyJournalTargetFeed,
          weeklyTravelCount: weeklyJournalTargetTravel,
          weeklyWorkCount: weeklyJournalTargetWork,
          weeklyRewardClaimed: false,
        ),
      );
      final actions = <PetAction>[];

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: ShopSheet(
              embedded: true,
              snapshot: readySnap,
              nowMsOverride: nowMs,
              onAction: actions.add,
              onBuyItem: (_, _) {},
              onFastForwardHours: (_) {},
              onOpenGrowthArchive: () {},
              onBuyAccessory: (_, _) {},
            ),
          ),
        ),
      );
      await tester.pump();

      // 1. 每周窑口手札三项齐备可领取窑晶匣
      final claimWeeklyBtn = find.byKey(
        const ValueKey('shop_claim_weekly_journal'),
      );
      await tester.ensureVisible(claimWeeklyBtn);
      await tester.pump();
      await tester.tap(claimWeeklyBtn);
      await tester.pump();
      expect(actions.whereType<ClaimWeeklyJournalAction>(), hasLength(1));

      // 2. 展开「青石茶托」并用釉币购入，零溢出
      final celadonTile = find.byKey(const ValueKey('shop_coaster_celadon_mat'));
      await tester.ensureVisible(celadonTile);
      await tester.pump();
      await tester.tap(celadonTile);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      expect(
        find.byKey(const ValueKey('shop_coaster_unlock_bar')),
        findsOneWidget,
      );
      final buyCeladon = find.byKey(
        const ValueKey('shop_buy_coaster_celadon_mat_coins'),
      );
      await tester.ensureVisible(buyCeladon);
      await tester.pump();
      await tester.tap(buyCeladon);
      await tester.pump();
      final bought = actions.whereType<BuyCoasterAction>().single;
      expect(bought.coasterId, 'celadon_mat');
      expect(bought.currency, coasterCurrencyCoins);
      expect(tester.takeException(), isNull);
    });
  });
}
