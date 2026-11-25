import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../engine/achievements.dart';
import '../engine/pet_engine.dart';
import '../protocol/models.dart';
import '../theme/direction_a_theme.dart';
import '../widgets/frosted_surface.dart';
import '../widgets/glaze_coin_icon.dart';
import '../widgets/pet_coaster_layer.dart';
import '../widgets/pet_status_strip.dart';
import '../widgets/shop_accessory_showcase.dart';
import '../widgets/shop_supply_art.dart';

/// 商店可购常规补给定义
enum ShopItemKind {
  food(
    '温热主食',
    '饱食 +30 · 心情 +5',
    25,
    Icons.rice_bowl_outlined,
    SupplyArtKind.food,
  ),
  snack(
    '琥珀小零食',
    '心情 +15 · 饱食 +12',
    20,
    Icons.cookie_outlined,
    SupplyArtKind.snack,
  ),
  medicine(
    '恢复药剂',
    '健康 +40 · 解除虚弱',
    45,
    Icons.medication_outlined,
    SupplyArtKind.medicine,
  );

  const ShopItemKind(
    this.title,
    this.subtitle,
    this.price,
    this.icon,
    this.artKind,
  );

  final String title;
  final String subtitle;
  final int price;
  final IconData icon;
  final SupplyArtKind artKind;
}

/// 商店精选陶瓷组合礼盒（囤货立省，无需扩充背包协议字段）
enum ShopBundleKind {
  dailyBox(
    title: '日常暖食盒',
    contents: '温热主食 ×2 · 琥珀小零食 ×2',
    price: 75,
    originalPrice: 90,
    foodCount: 2,
    snackCount: 2,
    medicineCount: 0,
    artKind: SupplyArtKind.dailyBox,
  ),
  careBox(
    title: '安心看护礼盒',
    contents: '主食 ×2 · 零食 ×1 · 药剂 ×1',
    price: 98,
    originalPrice: 115,
    foodCount: 2,
    snackCount: 1,
    medicineCount: 1,
    artKind: SupplyArtKind.careBox,
  );

  const ShopBundleKind({
    required this.title,
    required this.contents,
    required this.price,
    required this.originalPrice,
    required this.foodCount,
    required this.snackCount,
    required this.medicineCount,
    required this.artKind,
  });

  final String title;
  final String contents;
  final int price;
  final int originalPrice;
  final int foodCount;
  final int snackCount;
  final int medicineCount;
  final SupplyArtKind artKind;

  int get savedCoins => originalPrice - price;
}

/// 外出排班时长档位（复用状态机 durationHours 灵活排班）
enum _ActivityShiftTier {
  short('轻排班', workHours: 1, studyHours: 1, travelHours: 2),
  standard('标准', workHours: 2, studyHours: 2, travelHours: 4),
  deep('深度', workHours: 4, studyHours: 4, travelHours: 6);

  const _ActivityShiftTier(
    this.label, {
    required this.workHours,
    required this.studyHours,
    required this.travelHours,
  });

  final String label;
  final int workHours;
  final int studyHours;
  final int travelHours;
}

/// 商场页：专属釉币钱包与待拾取 → 图标化状态参考 → 今日暖灶赚币站 → 补给单品与陶瓷礼盒 → 3D 配饰活橱窗 → 灵活排班外出日程
///
/// 与宠物的即时互动（喂食 / 零食 / 清洁 / 用药）保留在客厅，此处专注赚币、采买、试戴与外出排程闭环。
class ShopSheet extends StatefulWidget {
  const ShopSheet({
    super.key,
    required this.snapshot,
    required this.onAction,
    required this.onBuyItem,
    required this.onFastForwardHours,
    required this.onOpenGrowthArchive,
    this.onBuyBundle,
    this.onEquipAccessories,
    this.onLockedAccessoryTap,
    this.onBuyAccessory,
    this.onBuyAccessoryWithShards,
    this.onOpenInbox,
    this.onGoLivingRoom,
    this.nowMsOverride,
    this.embedded = false,
  });

  final PocketPetSnapshot snapshot;
  final ValueChanged<PetAction> onAction;
  final void Function(ShopItemKind item, int quantity) onBuyItem;
  final ValueChanged<ShopBundleKind>? onBuyBundle;
  final ValueChanged<int> onFastForwardHours;
  final VoidCallback onOpenGrowthArchive;
  final void Function(int? head, int? face, int? neck)? onEquipAccessories;
  final void Function(String name, int requiredTier)? onLockedAccessoryTap;
  final void Function(String slot, int value)? onBuyAccessory;
  final void Function(String slot, int value)? onBuyAccessoryWithShards;
  final VoidCallback? onOpenInbox;
  final VoidCallback? onGoLivingRoom;
  final int? nowMsOverride;
  final bool embedded;

  @override
  State<ShopSheet> createState() => _ShopSheetState();
}

class _ShopSheetState extends State<ShopSheet> {
  int _buyQuantity = 1;
  _ActivityShiftTier _shiftTier = _ActivityShiftTier.standard;
  String? _selectedLockedCoasterId;
  bool _confirmingCancel = false;
  Timer? _cancelConfirmTimer;

  int get _nowMs =>
      widget.nowMsOverride ?? DateTime.now().millisecondsSinceEpoch;

  @override
  void didUpdateWidget(covariant ShopSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    final selected = _selectedLockedCoasterId;
    if (selected != null && widget.snapshot.pet.isCoasterOwned(selected)) {
      _selectedLockedCoasterId = null;
    }
  }

  @override
  void dispose() {
    _cancelConfirmTimer?.cancel();
    super.dispose();
  }

  void _maybeClose(BuildContext context) {
    if (!widget.embedded) {
      Navigator.of(context).pop();
    }
  }

  void _armCancelConfirm() {
    _cancelConfirmTimer?.cancel();
    setState(() => _confirmingCancel = true);
    _cancelConfirmTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      setState(() => _confirmingCancel = false);
    });
  }

  void _resetCancelConfirm() {
    _cancelConfirmTimer?.cancel();
    _cancelConfirmTimer = null;
    if (_confirmingCancel && mounted) {
      setState(() => _confirmingCancel = false);
    }
  }

  /// 按当前四维与库存判断某补给是否应轻高亮推荐
  String? _recommendTagFor(ShopItemKind item) {
    final stats = widget.snapshot.stats;
    final inv = widget.snapshot.inventory;
    return switch (item) {
      ShopItemKind.medicine =>
        stats.isSick && inv.medicine == 0 ? '虚弱急需' : null,
      ShopItemKind.food =>
        inv.food == 0 || stats.hunger <= 45 ? '建议补货' : null,
      ShopItemKind.snack =>
        inv.snack == 0 && stats.mood <= 35 ? '哄开心' : null,
    };
  }

  /// 金币不足以购入当前最紧缺补给时，轻柔提示打工赚币
  bool _shouldHighlightWorking() {
    final coins = widget.snapshot.pet.coins;
    final inv = widget.snapshot.inventory;
    final stats = widget.snapshot.stats;
    if (stats.isSick &&
        inv.medicine == 0 &&
        coins < ShopItemKind.medicine.price) {
      return true;
    }
    if (inv.food == 0 && coins < ShopItemKind.food.price) {
      return true;
    }
    return coins < ShopItemKind.snack.price;
  }

  /// 下一个尚未达成的连击里程碑（25 / 50 / 99）
  ({int target, int bonus})? _nextComboMilestone() {
    final maxCombo = widget.snapshot.pet.maxTapCombo;
    for (final entry in tapComboMilestoneCoins.entries) {
      if (maxCombo < entry.key) {
        return (target: entry.key, bonus: entry.value);
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final snapshot = widget.snapshot;
    final hasCoinDrop = snapshot.events.coinDrop > 0;
    final sessionCoins = snapshot.agentBridge.earnedCoinsThisSession;

    final header = Padding(
      padding: EdgeInsets.fromLTRB(22, widget.embedded ? 14 : 18, 22, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '商场',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                        fontSize: widget.embedded ? 24 : 21,
                      ),
                ),
              ),
              if (hasCoinDrop) ...[
                const SizedBox(width: 8),
                GestureDetector(
                  key: const ValueKey('shop_collect_coins'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => widget.onAction(const CollectCoinsAction()),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: DirectionATokens.surfaceWhite,
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(
                        color: DirectionATokens.warmAmber.withValues(alpha: 0.45),
                      ),
                    ),
                    child: GlazeCoinAmount(
                      label: '拾取 +${snapshot.events.coinDrop}',
                      iconSize: 13,
                      spacing: 4,
                      textStyle: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: DirectionATokens.warmAmber,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              Container(
                key: const ValueKey('shop_coins_capsule'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: DirectionATokens.warmAmberSoft,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const GlazeCoinIcon(
                      key: ValueKey('shop_wallet_glaze_coin'),
                      size: 16,
                      showShadow: true,
                    ),
                    const SizedBox(width: 5),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      transitionBuilder: (child, anim) => ScaleTransition(
                        scale:
                            Tween<double>(begin: 0.88, end: 1.0).animate(anim),
                        child: FadeTransition(opacity: anim, child: child),
                      ),
                      child: Text(
                        '${snapshot.pet.coins} 金币',
                        key: ValueKey('coins_${snapshot.pet.coins}'),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: DirectionATokens.warmAmber,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // 稀缺二三层货币（青釉窑晶 + 旅途邮戳）与当前温润元气倍率
          Wrap(
            spacing: 7,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                key: const ValueKey('shop_shards_capsule'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 9,
                  vertical: 4.5,
                ),
                decoration: BoxDecoration(
                  color: kKilnShardCeladonSoft,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: KilnShardAmount(
                  label: '${snapshot.pet.kilnShards} 窑晶',
                  iconSize: 13.5,
                  spacing: 4,
                  textStyle: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: kKilnShardCeladonInk,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              Container(
                key: const ValueKey('shop_stamps_capsule'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 9,
                  vertical: 4.5,
                ),
                decoration: BoxDecoration(
                  color: kTravelStampSoft,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: TravelStampAmount(
                  label: '${snapshot.pet.travelStamps} 邮戳',
                  iconSize: 13.5,
                  spacing: 4,
                  textStyle: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: kTravelStampInk,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              _VitalityBadge(
                multiplierPercent: resolveExpMultiplierPercent(snapshot.stats),
              ),
            ],
          ),
          if (sessionCoins > 0) ...[
            const SizedBox(height: 5),
            Text(
              '本轮伴工已赚 +$sessionCoins 金币',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11,
                color: DirectionATokens.mutedStone,
              ),
            ),
          ],
        ],
      ),
    );

    final scrollBody = SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        4,
        20,
        widget.embedded ? 108 + bottomInset : 28 + bottomInset,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. 图标化状态参考前置：采买前一眼锁定低水位维度
          const _SectionTitle('当前状态参考'),
          const SizedBox(height: 6),
          PetStatusStrip(
            stats: snapshot.stats,
            variant: PetStatusStripVariant.shop,
          ),

          const SizedBox(height: 14),
          // 2. 今日暖灶 · 赚币补给站 + 每周窑口手札（3 项不肝周常）
          const _SectionTitle('今日暖灶 · 每周窑口手札'),
          const SizedBox(height: 6),
          _buildEarnHubCard(context),
          const SizedBox(height: 10),
          _buildWeeklyJournalCard(context),

          const SizedBox(height: 14),
          // 3. 补给商城：单品器物陈列架（×1/×3/×5）+ 精选陶瓷组合礼盒
          Row(
            children: [
              const Expanded(child: _SectionTitle('补给商城')),
              _QuantityToggle(
                quantity: _buyQuantity,
                onChanged: (qty) => setState(() => _buyQuantity = qty),
              ),
            ],
          ),
          const SizedBox(height: 6),
          _buildSupplyCard(),
          const SizedBox(height: 10),
          _buildBundleCard(),

          const SizedBox(height: 14),
          // 3.5 青釉窑晶工坊 & 旅途邮戳驿站（三货币专属消费闭环）
          const _SectionTitle('窑晶工坊 · 邮戳驿站'),
          const SizedBox(height: 6),
          _buildKilnWorkshopCard(context),
          const SizedBox(height: 10),
          _buildStampStationCard(context),

          const SizedBox(height: 14),
          // 4. 外观与配饰馆：3D 实时试戴预览 + 12 件 3D 配饰双轨解锁（阶位免费 / 釉币或窑晶提前购）
          const _SectionTitle('外观与配饰馆'),
          const SizedBox(height: 6),
          ShopAccessoryShowcase(
            snapshot: snapshot,
            onOpenGrowthArchive: widget.onOpenGrowthArchive,
            onEquipAccessories: (head, face, neck) {
              if (widget.onEquipAccessories != null) {
                widget.onEquipAccessories!(head, face, neck);
              } else {
                widget.onAction(
                  EquipAccessoriesAction(head: head, face: face, neck: neck),
                );
              }
            },
            onLockedAccessoryTap: (name, tier) {
              widget.onLockedAccessoryTap?.call(name, tier);
            },
            onBuyAccessory: (slot, value) {
              if (widget.onBuyAccessory != null) {
                widget.onBuyAccessory!(slot, value);
              } else {
                widget.onAction(BuyAccessoryAction(slot: slot, value: value));
              }
            },
            onBuyAccessoryWithShards: (slot, value) {
              if (widget.onBuyAccessoryWithShards != null) {
                widget.onBuyAccessoryWithShards!(slot, value);
              } else {
                widget.onAction(
                  BuyAccessoryAction(
                    slot: slot,
                    value: value,
                    currency: accessoryCurrencyKilnShards,
                  ),
                );
              }
            },
          ),
          const SizedBox(height: 10),
          _buildCoasterSectionCard(context),

          const SizedBox(height: 20),
          // 5. 外出日程：灵活排班档位 + 透明收益 + 进行中离线进度条 + 防误触二段召回
          Row(
            children: [
              const Expanded(child: _SectionTitle('外出日程 · 赚取金币与经验')),
              if (snapshot.activity.type == PetActivityType.idle)
                _ShiftTierToggle(
                  selected: _shiftTier,
                  onChanged: (tier) => setState(() => _shiftTier = tier),
                ),
            ],
          ),
          const SizedBox(height: 8),
          _buildActivitySection(context),

          if (!widget.embedded) ...[
            const SizedBox(height: 20),
            const _SectionTitle('离线时间戳演练'),
            const SizedBox(height: 8),
            Row(
              children: [
                for (final hrs in const [4, 12, 48]) ...[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () {
                        widget.onFastForwardHours(hrs);
                        _maybeClose(context);
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: DirectionATokens.charcoalSub,
                        side: const BorderSide(
                          color: DirectionATokens.subtleLine,
                        ),
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 10,
                        ),
                        minimumSize: const Size(0, 40),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          hrs == 48 ? '+48h 虚弱' : '+${hrs}h',
                          maxLines: 1,
                          softWrap: false,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                  ),
                  if (hrs != 48) const SizedBox(width: 8),
                ],
              ],
            ),
          ],
        ],
      ),
    );

    if (widget.embedded) {
      return SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            Expanded(child: scrollBody),
          ],
        ),
      );
    }

    final maxHeight = MediaQuery.of(context).size.height * 0.84;

    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: const BoxDecoration(
        color: DirectionATokens.canvasPorcelain,
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 10),
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: DirectionATokens.subtleLine,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          header,
          Flexible(child: scrollBody),
        ],
      ),
    );
  }

  /// 今日暖灶 · 釉币获取站：每日连签 + 按需浮现的待领成就赏金 + 三路快捷赚币导览
  Widget _buildEarnHubCard(BuildContext context) {
    final snapshot = widget.snapshot;
    final checkIn = previewDailyCheckIn(snapshot.pet, _nowMs);
    final claimableBadges = evaluateAchievements(snapshot)
        .where((b) => b.claimable)
        .toList(growable: false);
    final nextDayIdx = math.min(
      checkIn.nextStreak,
      dailyCheckInRewards.length - 1,
    );
    final tomorrowCoins = dailyCheckInRewards[nextDayIdx].coins;
    final filledDots = checkIn.canClaimToday
        ? (checkIn.nextStreak - 1).clamp(0, 7)
        : checkIn.nextStreak.clamp(1, 7);
    final pendingCount = snapshot.pendingDecisions.length;
    final nextCombo = _nextComboMilestone();
    final coinDrop = snapshot.events.coinDrop;
    final dailyExp = previewDailyExpState(snapshot.pet, _nowMs);

    return FrostedSurface(
      key: const ValueKey('shop_earn_hub'),
      borderRadius: 22,
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
      opacity: 0.9,
      useBackdropBlur: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. 每日暖灶签到主行
          Row(
            key: const ValueKey('shop_daily_checkin_row'),
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: checkIn.canClaimToday
                      ? DirectionATokens.warmAmberSoft
                      : DirectionATokens.warmMist.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: checkIn.canClaimToday
                        ? DirectionATokens.warmAmber.withValues(alpha: 0.35)
                        : DirectionATokens.subtleLine.withValues(alpha: 0.75),
                  ),
                ),
                alignment: Alignment.center,
                child: GlazeCoinIcon(
                  size: 23,
                  tone: checkIn.canClaimToday
                      ? GlazeCoinTone.standard
                      : GlazeCoinTone.muted,
                  showShadow: checkIn.canClaimToday,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Flexible(
                          child: Text(
                            '每日暖灶签到',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: DirectionATokens.graphiteInk,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: DirectionATokens.warmAmberSoft,
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            checkIn.canClaimToday
                                ? '第 ${checkIn.nextStreak} 天'
                                : '已连签 ${snapshot.pet.checkInStreak} 天',
                            maxLines: 1,
                            style: const TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w600,
                              color: DirectionATokens.warmAmber,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      checkIn.canClaimToday
                          ? (checkIn.reward.kilnShards > 0
                              ? '满签礼：+${checkIn.reward.coins} 釉币 · +${checkIn.reward.kilnShards} 窑晶 · 零食 ×${checkIn.reward.snack}'
                              : '今日领 +${checkIn.reward.coins} 釉币 · +${checkIn.reward.exp} 经验 · 心情 +5')
                          : '今日暖灶已领 · 明日连签可领 +$tomorrowCoins 釉币',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: DirectionATokens.mutedStone,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const ValueKey('shop_daily_checkin_button'),
                onPressed: checkIn.canClaimToday
                    ? () => widget.onAction(const ClaimDailyCheckInAction())
                    : null,
                style: FilledButton.styleFrom(
                  backgroundColor: DirectionATokens.graphiteInk,
                  disabledBackgroundColor: DirectionATokens.warmMist,
                  foregroundColor: DirectionATokens.canvasTop,
                  disabledForegroundColor: DirectionATokens.mutedStone,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 8,
                  ),
                  minimumSize: const Size(0, 34),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: checkIn.canClaimToday
                    ? GlazeCoinAmount(
                        label: '+${checkIn.reward.coins}',
                        iconSize: 13,
                        spacing: 4,
                        tone: GlazeCoinTone.onDark,
                        textStyle: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: DirectionATokens.canvasTop,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      )
                    : const Text(
                        '今日已领',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
            ],
          ),

          // 7 天连签极简进度点（第 7 天满签赠小零食提示）
          const SizedBox(height: 10),
          Row(
            children: [
              for (var i = 0; i < 7; i++) ...[
                Expanded(
                  child: Container(
                    height: 4,
                    decoration: BoxDecoration(
                      color: i < filledDots
                          ? DirectionATokens.warmAmber
                          : (i == filledDots && checkIn.canClaimToday)
                              ? DirectionATokens.warmAmber.withValues(alpha: 0.35)
                              : DirectionATokens.warmMist,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                if (i != 6) const SizedBox(width: 5),
              ],
              const SizedBox(width: 8),
              const Text(
                '7日赠零食+3窑晶',
                style: TextStyle(
                  fontSize: 9.5,
                  color: DirectionATokens.mutedStone,
                ),
              ),
            ],
          ),

          // 1.5 今日经验节律（首喂/首拍双倍灵感 + 抚摸经验日上限）
          const SizedBox(height: 9),
          Wrap(
            key: const ValueKey('shop_daily_exp_rhythm'),
            spacing: 6,
            runSpacing: 5,
            children: [
              _DailyRhythmChip(
                label: dailyExp.firstFeedClaimed ? '首喂双倍已用' : '首喂双倍经验',
                active: !dailyExp.firstFeedClaimed,
              ),
              _DailyRhythmChip(
                label: dailyExp.firstDecisionClaimed ? '首拍双倍已用' : '首拍双倍经验',
                active: !dailyExp.firstDecisionClaimed,
              ),
              _DailyRhythmChip(
                label: '抚摸经验 ${dailyExp.tapExpEarned}/$dailyTapExpCap',
                active: dailyExp.tapExpEarned < dailyTapExpCap,
              ),
            ],
          ),

          // 2. 按需浮现：待领轻成就赏金（全部领完自动收起）
          if (claimableBadges.isNotEmpty) ...[
            const SizedBox(height: 11),
            Divider(
              height: 1,
              thickness: 0.6,
              color: DirectionATokens.subtleLine.withValues(alpha: 0.7),
            ),
            const SizedBox(height: 9),
            for (var i = 0; i < math.min(2, claimableBadges.length); i++) ...[
              _buildClaimableAchievementRow(claimableBadges[i]),
              if (i == 0 && claimableBadges.length > 1)
                const SizedBox(height: 8),
            ],
            if (claimableBadges.length > 2) ...[
              const SizedBox(height: 6),
              Text(
                '还有 ${claimableBadges.length - 2} 项已达成赏金待领取',
                style: const TextStyle(
                  fontSize: 10.5,
                  color: DirectionATokens.warmAmber,
                ),
              ),
            ],
          ],

          // 3. 三路日常赚币快捷通道
          const SizedBox(height: 11),
          Divider(
            height: 1,
            thickness: 0.6,
            color: DirectionATokens.subtleLine.withValues(alpha: 0.7),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _EarnShortcutPill(
                  key: const ValueKey('shop_earn_shortcut_decision'),
                  title: pendingCount > 0 ? '待拍板 ×$pendingCount' : 'AI 拍板',
                  rewardLabel: '+20',
                  highlighted: pendingCount > 0,
                  onTap: widget.onOpenInbox,
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: _EarnShortcutPill(
                  key: const ValueKey('shop_earn_shortcut_combo'),
                  title: nextCombo != null
                      ? '连击 ×${nextCombo.target}'
                      : '连击全满',
                  rewardLabel: nextCombo != null ? '+${nextCombo.bonus}' : '已收官',
                  highlighted: false,
                  showCoin: nextCombo != null,
                  onTap: nextCombo != null ? widget.onGoLivingRoom : null,
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: _EarnShortcutPill(
                  key: const ValueKey('shop_earn_shortcut_drop'),
                  title: coinDrop > 0 ? '捡掉落' : '离线掉落',
                  rewardLabel: coinDrop > 0 ? '+$coinDrop' : '4h +10',
                  highlighted: coinDrop > 0,
                  onTap: coinDrop > 0
                      ? () => widget.onAction(const CollectCoinsAction())
                      : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 每周窑口手札（3 项轻量不肝周常：喂食 5 次 / 出游 2 趟 / 伴工或拍板 3 次，周一自动轮换）
  Widget _buildWeeklyJournalCard(BuildContext context) {
    final journal = previewWeeklyJournal(widget.snapshot.pet, _nowMs);
    final feedDone = journal.feedCount >= weeklyJournalTargetFeed;
    final travelDone = journal.travelCount >= weeklyJournalTargetTravel;
    final workDone = journal.workCount >= weeklyJournalTargetWork;

    return FrostedSurface(
      key: const ValueKey('shop_weekly_journal'),
      borderRadius: 22,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      opacity: 0.9,
      useBackdropBlur: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '每周窑口手札',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: DirectionATokens.graphiteInk,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                journal.rewardClaimed
                    ? '本周已领窑晶匣'
                    : (journal.canClaim ? '三项齐备 · 可领取' : '每周一自动轮换'),
                maxLines: 1,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight:
                      journal.canClaim ? FontWeight.w600 : FontWeight.w500,
                  color: journal.canClaim
                      ? DirectionATokens.warmAmber
                      : DirectionATokens.mutedStone,
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              Expanded(
                child: _WeeklyTaskPill(
                  label: '喂食',
                  current: journal.feedCount,
                  target: weeklyJournalTargetFeed,
                  done: feedDone,
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: _WeeklyTaskPill(
                  label: '出游',
                  current: journal.travelCount,
                  target: weeklyJournalTargetTravel,
                  done: travelDone,
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: _WeeklyTaskPill(
                  label: '伴工',
                  current: journal.workCount,
                  target: weeklyJournalTargetWork,
                  done: workDone,
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              const Expanded(
                child: Text(
                  '窑晶匣：+$weeklyJournalRewardCoins 釉币 · +$weeklyJournalRewardShards 窑晶 · +$weeklyJournalRewardStamps 邮戳',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.35,
                    color: DirectionATokens.mutedStone,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const ValueKey('shop_claim_weekly_journal'),
                onPressed: journal.canClaim
                    ? () => widget.onAction(const ClaimWeeklyJournalAction())
                    : null,
                style: FilledButton.styleFrom(
                  backgroundColor: DirectionATokens.graphiteInk,
                  disabledBackgroundColor: DirectionATokens.warmMist,
                  foregroundColor: DirectionATokens.canvasTop,
                  disabledForegroundColor: DirectionATokens.mutedStone,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 7,
                  ),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  journal.rewardClaimed
                      ? '本周已领'
                      : (journal.canClaim ? '领窑晶匣' : '进行中'),
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 客厅茶托底座陈列馆（4 款方向 A 器物底座，消耗中后期溢出釉币 / 窑晶 / 邮戳）
  Widget _buildCoasterSectionCard(BuildContext context) {
    final pet = widget.snapshot.pet;
    final coasters = coasterCatalog.values.toList(growable: false);
    final selectedLocked = _selectedLockedCoasterId != null
        ? coasterCatalog[_selectedLockedCoasterId!]
        : null;

    return FrostedSurface(
      key: const ValueKey('shop_coaster_section'),
      borderRadius: 22,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      opacity: 0.9,
      useBackdropBlur: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '客厅茶托底座',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: DirectionATokens.graphiteInk,
                  ),
                ),
              ),
              Text(
                '已藏 ${pet.ownedCoasters.length + 1}/${coasters.length}',
                style: const TextStyle(
                  fontSize: 10.5,
                  color: DirectionATokens.mutedStone,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          SizedBox(
            height: 82,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: coasters.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final rule = coasters[index];
                final owned = pet.isCoasterOwned(rule.id);
                final equipped = pet.equippedCoaster == rule.id;
                final previewing = _selectedLockedCoasterId == rule.id;
                final highlighted = equipped || previewing;
                return GestureDetector(
                  key: ValueKey('shop_coaster_${rule.id}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (owned) {
                      if (_selectedLockedCoasterId != null) {
                        setState(() => _selectedLockedCoasterId = null);
                      }
                      if (!equipped) {
                        widget.onAction(EquipCoasterAction(rule.id));
                      }
                      return;
                    }
                    setState(() {
                      _selectedLockedCoasterId = previewing ? null : rule.id;
                    });
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    width: 88,
                    padding: const EdgeInsets.fromLTRB(7, 8, 7, 6),
                    decoration: BoxDecoration(
                      color: equipped
                          ? DirectionATokens.warmAmberSoft
                          : (previewing
                              ? kKilnShardCeladonSoft
                              : (owned
                                  ? Colors.white.withValues(alpha: 0.92)
                                  : DirectionATokens.warmMist
                                      .withValues(alpha: 0.55))),
                      borderRadius: BorderRadius.circular(15),
                      border: Border.all(
                        color: highlighted
                            ? DirectionATokens.warmAmber.withValues(alpha: 0.55)
                            : DirectionATokens.subtleLine
                                .withValues(alpha: 0.8),
                        width: highlighted ? 1.2 : 1.0,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        CoasterPreviewThumb(
                          coasterId: rule.id,
                          width: 48,
                          height: 22,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          rule.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: equipped
                                ? DirectionATokens.warmAmber
                                : DirectionATokens.graphiteInk,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          equipped
                              ? '陈列中'
                              : (owned
                                  ? '轻触换上'
                                  : (rule.priceStamps > 0
                                      ? '${rule.priceStamps} 邮戳'
                                      : '${rule.priceCoins} 釉币')),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w500,
                            color: equipped
                                ? DirectionATokens.warmAmber
                                : DirectionATokens.mutedStone,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: selectedLocked == null
                ? const SizedBox.shrink()
                : _buildCoasterUnlockBar(selectedLocked, pet),
          ),
        ],
      ),
    );
  }

  Widget _buildCoasterUnlockBar(CoasterRule rule, PetProfile pet) {
    final buttons = <Widget>[];
    if (rule.priceCoins > 0) {
      final ok = pet.coins >= rule.priceCoins;
      buttons.add(
        Expanded(
          child: FilledButton(
            key: ValueKey('shop_buy_coaster_${rule.id}_coins'),
            onPressed: ok
                ? () => widget.onAction(
                      BuyCoasterAction(
                        coasterId: rule.id,
                        currency: coasterCurrencyCoins,
                      ),
                    )
                : null,
            style: FilledButton.styleFrom(
              backgroundColor: DirectionATokens.graphiteInk,
              disabledBackgroundColor: DirectionATokens.warmMist,
              foregroundColor: DirectionATokens.canvasTop,
              disabledForegroundColor: DirectionATokens.mutedStone,
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: GlazeCoinAmount(
              label: '${rule.priceCoins} 釉币',
              iconSize: 12.5,
              spacing: 4,
              tone: ok ? GlazeCoinTone.onDark : GlazeCoinTone.muted,
              textStyle: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: ok
                    ? DirectionATokens.canvasTop
                    : DirectionATokens.mutedStone,
              ),
            ),
          ),
        ),
      );
    }
    if (rule.priceStamps > 0) {
      final ok = pet.travelStamps >= rule.priceStamps;
      if (buttons.isNotEmpty) buttons.add(const SizedBox(width: 8));
      buttons.add(
        Expanded(
          child: FilledButton(
            key: ValueKey('shop_buy_coaster_${rule.id}_stamps'),
            onPressed: ok
                ? () => widget.onAction(
                      BuyCoasterAction(
                        coasterId: rule.id,
                        currency: coasterCurrencyTravelStamps,
                      ),
                    )
                : null,
            style: FilledButton.styleFrom(
              backgroundColor: kTravelStampInk,
              disabledBackgroundColor: DirectionATokens.warmMist,
              foregroundColor: DirectionATokens.canvasTop,
              disabledForegroundColor: DirectionATokens.mutedStone,
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: TravelStampAmount(
              label: '${rule.priceStamps} 邮戳',
              iconSize: 12.5,
              spacing: 4,
              tone: ok ? GlazeCoinTone.onDark : GlazeCoinTone.muted,
              textStyle: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: ok
                    ? DirectionATokens.canvasTop
                    : DirectionATokens.mutedStone,
              ),
            ),
          ),
        ),
      );
    }
    if (rule.priceShards > 0) {
      final ok = pet.kilnShards >= rule.priceShards;
      if (buttons.isNotEmpty) buttons.add(const SizedBox(width: 8));
      buttons.add(
        Expanded(
          child: FilledButton(
            key: ValueKey('shop_buy_coaster_${rule.id}_shards'),
            onPressed: ok
                ? () => widget.onAction(
                      BuyCoasterAction(
                        coasterId: rule.id,
                        currency: coasterCurrencyKilnShards,
                      ),
                    )
                : null,
            style: FilledButton.styleFrom(
              backgroundColor: kKilnShardCeladonInk,
              disabledBackgroundColor: DirectionATokens.warmMist,
              foregroundColor: DirectionATokens.canvasTop,
              disabledForegroundColor: DirectionATokens.mutedStone,
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: KilnShardAmount(
              label: '${rule.priceShards} 窑晶',
              iconSize: 12.5,
              spacing: 4,
              tone: ok ? GlazeCoinTone.onDark : GlazeCoinTone.muted,
              textStyle: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: ok
                    ? DirectionATokens.canvasTop
                    : DirectionATokens.mutedStone,
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      key: const ValueKey('shop_coaster_unlock_bar'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: DirectionATokens.warmMist.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: DirectionATokens.warmAmber.withValues(alpha: 0.25),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${rule.title} · ${rule.subtitle}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: DirectionATokens.graphiteInk,
            ),
          ),
          const SizedBox(height: 8),
          Row(children: buttons),
        ],
      ),
    );
  }

  Widget _buildClaimableAchievementRow(PetAchievement badge) {
    return Row(
      key: ValueKey('shop_achievement_row_${badge.id}'),
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: const BoxDecoration(
            color: DirectionATokens.warmAmber,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '成就赏金 · ${badge.title}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: DirectionATokens.graphiteInk,
                ),
              ),
              Text(
                badge.rewardShards > 0 || badge.rewardStamps > 0
                    ? '${badge.subtitle}${badge.rewardShards > 0 ? ' · +${badge.rewardShards} 窑晶' : ''}${badge.rewardStamps > 0 ? ' · +${badge.rewardStamps} 邮戳' : ''}'
                    : badge.subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 10.5,
                  color: DirectionATokens.mutedStone,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        GestureDetector(
          key: ValueKey('shop_claim_achievement_${badge.id}'),
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onAction(ClaimAchievementRewardAction(badge.id)),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: DirectionATokens.warmAmberSoft,
              borderRadius: BorderRadius.circular(99),
              border: Border.all(
                color: DirectionATokens.warmAmber.withValues(alpha: 0.45),
              ),
            ),
            child: GlazeCoinAmount(
              label: '+${badge.rewardCoins} 领取',
              iconSize: 13,
              spacing: 4,
              textStyle: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: DirectionATokens.warmAmber,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSupplyCard() {
    final inventory = widget.snapshot.inventory;
    final coins = widget.snapshot.pet.coins;
    final stockOf = <ShopItemKind, int>{
      ShopItemKind.food: inventory.food,
      ShopItemKind.snack: inventory.snack,
      ShopItemKind.medicine: inventory.medicine,
    };

    return FrostedSurface(
      borderRadius: 22,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      opacity: 0.9,
      useBackdropBlur: false,
      child: Column(
        children: [
          for (var i = 0; i < ShopItemKind.values.length; i++) ...[
            _buildSupplyRow(
              item: ShopItemKind.values[i],
              stock: stockOf[ShopItemKind.values[i]] ?? 0,
              coins: coins,
            ),
            if (i != ShopItemKind.values.length - 1)
              Divider(
                height: 1,
                thickness: 0.6,
                indent: 56,
                color: DirectionATokens.subtleLine.withValues(alpha: 0.65),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildSupplyRow({
    required ShopItemKind item,
    required int stock,
    required int coins,
  }) {
    final recommendTag = _recommendTagFor(item);
    final totalPrice = item.price * _buyQuantity;
    final affordable = coins >= totalPrice;
    final deficit = totalPrice - coins;
    final outOfStock = stock <= 0;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          ShopSupplyArt(
            kind: item.artKind,
            size: 40,
            highlighted: recommendTag != null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: DirectionATokens.graphiteInk,
                        ),
                      ),
                    ),
                    if (recommendTag != null) ...[
                      const SizedBox(width: 6),
                      Container(
                        key: ValueKey('shop_recommend_${item.name}'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: DirectionATokens.warmAmberSoft,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          recommendTag,
                          maxLines: 1,
                          style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w600,
                            color: DirectionATokens.warmAmber,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  item.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: DirectionATokens.mutedStone,
                  ),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      child: Text(
                        '库存 $stock',
                        key: ValueKey('shop_stock_${item.name}'),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight:
                              outOfStock ? FontWeight.w600 : FontWeight.w500,
                          color: outOfStock
                              ? DirectionATokens.warmAmber
                              : DirectionATokens.mutedStone,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    if (!affordable) ...[
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          '还差 $deficit 金币',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 10.5,
                            color: DirectionATokens.mutedStone,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _BuyButton(
            key: ValueKey('shop_buy_${item.name}'),
            price: totalPrice,
            quantity: _buyQuantity,
            enabled: affordable,
            onTap: () => widget.onBuyItem(item, _buyQuantity),
          ),
        ],
      ),
    );
  }

  /// 精选陶瓷组合礼盒卡片：囤货立省，不破坏原单品价格体系
  Widget _buildBundleCard() {
    final coins = widget.snapshot.pet.coins;
    final stats = widget.snapshot.stats;
    final inv = widget.snapshot.inventory;

    return FrostedSurface(
      key: const ValueKey('shop_bundle_card'),
      borderRadius: 22,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
      opacity: 0.9,
      useBackdropBlur: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.only(bottom: 4),
            child: Row(
              children: [
                Text(
                  '精选组合礼盒',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: DirectionATokens.charcoalSub,
                  ),
                ),
                SizedBox(width: 6),
                Text(
                  '按需囤货立省釉币',
                  style: TextStyle(
                    fontSize: 10.5,
                    color: DirectionATokens.mutedStone,
                  ),
                ),
              ],
            ),
          ),
          for (var i = 0; i < ShopBundleKind.values.length; i++) ...[
            _buildBundleRow(
              bundle: ShopBundleKind.values[i],
              coins: coins,
              highlighted: ShopBundleKind.values[i] == ShopBundleKind.careBox &&
                  (stats.isSick || (inv.food == 0 && inv.medicine == 0)),
            ),
            if (i != ShopBundleKind.values.length - 1)
              Divider(
                height: 1,
                thickness: 0.6,
                indent: 56,
                color: DirectionATokens.subtleLine.withValues(alpha: 0.65),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildBundleRow({
    required ShopBundleKind bundle,
    required int coins,
    required bool highlighted,
  }) {
    final affordable = coins >= bundle.price;
    final deficit = bundle.price - coins;

    return Padding(
      key: ValueKey('shop_bundle_${bundle.name}'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          ShopSupplyArt(
            kind: bundle.artKind,
            size: 40,
            highlighted: highlighted,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        bundle.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: DirectionATokens.graphiteInk,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: DirectionATokens.warmAmberSoft,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        '省 ${bundle.savedCoins}',
                        style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w600,
                          color: DirectionATokens.warmAmber,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  bundle.contents,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: DirectionATokens.mutedStone,
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Text(
                      '原价 ${bundle.originalPrice}',
                      style: const TextStyle(
                        fontSize: 10,
                        color: DirectionATokens.mutedStone,
                        decoration: TextDecoration.lineThrough,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (!affordable) ...[
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          '还差 $deficit 金币',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 10,
                            color: DirectionATokens.mutedStone,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _BuyButton(
            key: ValueKey('shop_buy_bundle_${bundle.name}'),
            price: bundle.price,
            quantity: 1,
            enabled: affordable && widget.onBuyBundle != null,
            onTap: () => widget.onBuyBundle?.call(bundle),
          ),
        ],
      ),
    );
  }

  /// 青釉窑晶工坊：消耗青釉窑晶冲泡「窑火灵感茶」，立即获得受元气加成的成长经验与心情
  Widget _buildKilnWorkshopCard(BuildContext context) {
    final shards = widget.snapshot.pet.kilnShards;
    final affordable = shards >= kilnTeaCostShards;
    final deficit = kilnTeaCostShards - shards;
    final expectedExp = scaleExpByStats(kilnTeaBaseExp, widget.snapshot.stats);

    return FrostedSurface(
      key: const ValueKey('shop_kiln_workshop'),
      borderRadius: 22,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      opacity: 0.9,
      useBackdropBlur: false,
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: affordable
                  ? kKilnShardCeladonSoft
                  : DirectionATokens.warmMist.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: affordable
                    ? kKilnShardCeladonInk.withValues(alpha: 0.28)
                    : DirectionATokens.subtleLine.withValues(alpha: 0.75),
              ),
            ),
            alignment: Alignment.center,
            child: KilnShardIcon(
              size: 22,
              tone: affordable ? GlazeCoinTone.standard : GlazeCoinTone.muted,
              showShadow: affordable,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Flexible(
                      child: Text(
                        '窑火灵感茶',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: DirectionATokens.graphiteInk,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: kKilnShardCeladonSoft,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        '+$expectedExp 经验',
                        style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w600,
                          color: kKilnShardCeladonInk,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  affordable
                      ? '心情 +$kilnTeaMoodBonus · 立即冲级并触发升级回馈'
                      : '心情 +$kilnTeaMoodBonus · 还差 $deficit 窑晶（升级 / 成就 / 高危拍板可得）',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    height: 1.35,
                    color: DirectionATokens.mutedStone,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            key: const ValueKey('shop_use_kiln_tea'),
            onPressed: affordable
                ? () => widget.onAction(const UseKilnTeaAction())
                : null,
            style: FilledButton.styleFrom(
              backgroundColor: kKilnShardCeladonInk,
              disabledBackgroundColor: DirectionATokens.warmMist,
              foregroundColor: DirectionATokens.canvasTop,
              disabledForegroundColor: DirectionATokens.mutedStone,
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              minimumSize: const Size(0, 34),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: KilnShardAmount(
              label: '$kilnTeaCostShards 窑晶',
              iconSize: 13,
              spacing: 4,
              tone: affordable ? GlazeCoinTone.onDark : GlazeCoinTone.muted,
              textStyle: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: affordable
                    ? DirectionATokens.canvasTop
                    : DirectionATokens.mutedStone,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 旅途邮戳驿站（独立兑换店）：出游带回明信片即赠邮戳，可直兑三档精选礼遇
  Widget _buildStampStationCard(BuildContext context) {
    final stamps = widget.snapshot.pet.travelStamps;
    final items = stampShopCatalog.values.toList(growable: false);

    return FrostedSurface(
      key: const ValueKey('shop_stamp_station'),
      borderRadius: 22,
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 8),
      opacity: 0.9,
      useBackdropBlur: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const TravelStampIcon(size: 14),
              const SizedBox(width: 6),
              const Text(
                '旅途邮戳驿站',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: DirectionATokens.charcoalSub,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  stamps > 0 ? '可用 $stamps 枚邮戳直兑' : '出游带回明信片即赠邮戳',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: stamps > 0
                        ? kTravelStampInk
                        : DirectionATokens.mutedStone,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          for (var i = 0; i < items.length; i++) ...[
            _buildStampShopRow(items[i], stamps),
            if (i != items.length - 1)
              Divider(
                height: 1,
                thickness: 0.6,
                color: DirectionATokens.subtleLine.withValues(alpha: 0.65),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildStampShopRow(StampShopItemRule item, int stamps) {
    final affordable = stamps >= item.costStamps;
    return Padding(
      key: ValueKey('shop_stamp_row_${item.id}'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: affordable
                  ? kTravelStampSoft
                  : DirectionATokens.warmMist.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(11),
            ),
            alignment: Alignment.center,
            child: TravelStampIcon(
              size: 19,
              tone: affordable ? GlazeCoinTone.standard : GlazeCoinTone.muted,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: DirectionATokens.graphiteInk,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  item.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: DirectionATokens.mutedStone,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            key: ValueKey('shop_redeem_${item.id}'),
            onPressed: affordable
                ? () => widget.onAction(RedeemStampItemAction(item.id))
                : null,
            style: FilledButton.styleFrom(
              backgroundColor: kTravelStampInk,
              disabledBackgroundColor: DirectionATokens.warmMist,
              foregroundColor: DirectionATokens.canvasTop,
              disabledForegroundColor: DirectionATokens.mutedStone,
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: TravelStampAmount(
              label: '${item.costStamps} 邮戳',
              iconSize: 12,
              spacing: 4,
              tone: affordable ? GlazeCoinTone.onDark : GlazeCoinTone.muted,
              textStyle: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: affordable
                    ? DirectionATokens.canvasTop
                    : DirectionATokens.mutedStone,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActivitySection(BuildContext context) {
    final activity = widget.snapshot.activity;
    if (activity.type != PetActivityType.idle) {
      return _buildActiveActivityCard(context, activity);
    }

    final highlightWork = _shouldHighlightWorking();
    final collectedPostcards =
        widget.snapshot.postcards.map((e) => e.destinationId).toSet().length;
    final workH = _shiftTier.workHours;
    final studyH = _shiftTier.studyHours;
    final travelH = _shiftTier.travelHours;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: _ScheduleCard(
                key: const ValueKey('shop_activity_working'),
                title: '咖啡馆打工',
                durationTag: '${workH}h',
                coinReward: '+${workH * 40}',
                expReward: '+${workH * 20} 经验',
                hint: highlightWork ? '缺币推荐 · 伴工倾向' : '稳定赚币 · 伴工倾向',
                highlighted: highlightWork,
                onTap: () {
                  widget.onAction(
                    StartActivityAction(
                      activityType: PetActivityType.working,
                      label: '咖啡馆安静打工中',
                      durationHours: workH,
                    ),
                  );
                  _maybeClose(context);
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _ScheduleCard(
                key: const ValueKey('shop_activity_studying'),
                title: '安静阅读',
                durationTag: '${studyH}h',
                coinReward: '+${studyH * 10}',
                expReward: '+${studyH * 45} 经验',
                hint: '快速冲级 · 伴工倾向',
                onTap: () {
                  widget.onAction(
                    StartActivityAction(
                      activityType: PetActivityType.studying,
                      label: '窗边安静阅读中',
                      durationHours: studyH,
                    ),
                  );
                  _maybeClose(context);
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _ScheduleCard(
          key: const ValueKey('shop_activity_traveling'),
          title: '轻装出游',
          durationTag: '${travelH}h',
          coinReward: '+${travelH * 25}',
          expReward: travelH < minPostcardTravelHours
              ? '+${travelH * 30} 经验 · +1 邮戳（轻游无明信片）'
              : (travelH >= deepPostcardTravelHours
                  ? '+${travelH * 30} 经验 · 优先稀有明信片 + 双窑晶'
                  : '+${travelH * 30} 经验 · 常规明信片 + 邮戳'),
          hint:
              '明信片已收集 $collectedPostcards/${travelPostcardCatalog.length} · 6h 深度解锁稀有 6 地',
          wide: true,
          onTap: () {
            widget.onAction(
              StartActivityAction(
                activityType: PetActivityType.traveling,
                label: '外出采风中',
                durationHours: travelH,
              ),
            );
            _maybeClose(context);
          },
        ),
      ],
    );
  }

  Widget _buildActiveActivityCard(BuildContext context, PetActivity activity) {
    final nowMs = _nowMs;
    final totalMs = (activity.endsAt - activity.startedAt).clamp(1, 1 << 50);
    final elapsedMs = (nowMs - activity.startedAt).clamp(0, totalMs);
    final progress = (elapsedMs / totalMs).clamp(0.0, 1.0);
    final remainingMs = (activity.endsAt - nowMs).clamp(0, totalMs);
    final durationHours = ((activity.endsAt - activity.startedAt) / 3600000)
        .round()
        .clamp(1, 24);
    final rewardSummary = _expectedActivityReward(activity.type, durationHours);
    final etaText = _formatEtaClock(activity.endsAt);
    final remainText = _formatRemaining(remainingMs);

    return FrostedSurface(
      key: const ValueKey('shop_active_activity_card'),
      borderRadius: 22,
      padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
      opacity: 0.92,
      useBackdropBlur: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ActivityProgressDot(progress: progress),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      activity.label ?? '挂机日程进行中',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: DirectionATokens.graphiteInk,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      remainingMs <= 0
                          ? '已到归来时刻 · 结算中'
                          : '预计 $etaText 归来 · $remainText',
                      key: const ValueKey('shop_schedule_countdown'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: DirectionATokens.mutedStone,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                key: const ValueKey('shop_cancel_activity_button'),
                onPressed: () {
                  if (!_confirmingCancel) {
                    _armCancelConfirm();
                    return;
                  }
                  _resetCancelConfirm();
                  widget.onAction(const CancelActivityAction());
                  _maybeClose(context);
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: _confirmingCancel
                      ? DirectionATokens.warmAmber
                      : DirectionATokens.charcoalSub,
                  backgroundColor: _confirmingCancel
                      ? DirectionATokens.warmAmberSoft
                      : Colors.transparent,
                  side: BorderSide(
                    color: _confirmingCancel
                        ? DirectionATokens.warmAmber.withValues(alpha: 0.65)
                        : DirectionATokens.subtleLine,
                  ),
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  _confirmingCancel ? '确认召回' : '提前召回',
                  maxLines: 1,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 11),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              key: const ValueKey('shop_schedule_progress'),
              value: progress,
              minHeight: 4.5,
              backgroundColor: DirectionATokens.warmMist,
              valueColor: const AlwaysStoppedAnimation<Color>(
                DirectionATokens.warmAmber,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const GlazeCoinIcon(size: 12),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  '到期预计 $rewardSummary',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: DirectionATokens.charcoalSub,
                  ),
                ),
              ),
              if (_confirmingCancel)
                const Text(
                  '召回将清空进度',
                  style: TextStyle(
                    fontSize: 10.5,
                    color: DirectionATokens.warmAmber,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  static String _expectedActivityReward(PetActivityType type, int hours) {
    return switch (type) {
      PetActivityType.working =>
        '+${hours * 40} 金币 · +${hours * 20} 经验',
      PetActivityType.studying =>
        '+${hours * 45} 经验 · +${hours * 10} 金币',
      PetActivityType.traveling => hours < minPostcardTravelHours
          ? '+${hours * 25} 金币 · +${hours * 30} 经验 · +1 邮戳'
          : (hours >= deepPostcardTravelHours
              ? '+${hours * 25} 金币 · +${hours * 30} 经验 · 稀有明信片 + 邮戳'
              : '+${hours * 25} 金币 · +${hours * 30} 经验 · 明信片 + 邮戳'),
      PetActivityType.idle => '',
    };
  }

  static String _formatEtaClock(int endsAtMs) {
    final dt = DateTime.fromMillisecondsSinceEpoch(endsAtMs);
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  static String _formatRemaining(int remainingMs) {
    final totalMin = (remainingMs / 60000).ceil();
    if (totalMin <= 1) return '不足 1 分钟';
    final hours = totalMin ~/ 60;
    final minutes = totalMin % 60;
    if (hours <= 0) return '约剩 $minutes 分钟';
    if (minutes == 0) return '约剩 $hours 小时';
    return '约剩 ${hours}h ${minutes}m';
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: DirectionATokens.mutedStone,
        letterSpacing: 0.2,
      ),
    );
  }
}

/// 当前温润元气经验倍率胶囊（直观解释状态与经验效率联动）
class _VitalityBadge extends StatelessWidget {
  const _VitalityBadge({required this.multiplierPercent});

  final int multiplierPercent;

  @override
  Widget build(BuildContext context) {
    final (label, bg, fg) = switch (multiplierPercent) {
      >= 125 => (
          '元气 ×1.25',
          DirectionATokens.warmAmberSoft,
          DirectionATokens.warmAmber,
        ),
      <= 50 => (
          '虚弱 ×0.5',
          DirectionATokens.dangerCrimson.withValues(alpha: 0.12),
          DirectionATokens.dangerCrimson,
        ),
      < 100 => (
          '略疲惫 ×0.85',
          DirectionATokens.warmMist,
          DirectionATokens.charcoalSub,
        ),
      _ => (
          '元气 ×1.0',
          DirectionATokens.warmMist,
          DirectionATokens.mutedStone,
        ),
    };
    return Container(
      key: const ValueKey('shop_vitality_pill'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: fg,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// 今日经验节律轻量提示胶囊（首喂双倍 / 首拍双倍 / 抚摸日上限）
class _DailyRhythmChip extends StatelessWidget {
  const _DailyRhythmChip({required this.label, required this.active});

  final String label;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: active
            ? DirectionATokens.warmAmberSoft.withValues(alpha: 0.72)
            : DirectionATokens.warmMist.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: active ? FontWeight.w600 : FontWeight.w500,
          color: active
              ? DirectionATokens.warmAmber
              : DirectionATokens.mutedStone,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// 每周窑口手札单项任务进度胶囊
class _WeeklyTaskPill extends StatelessWidget {
  const _WeeklyTaskPill({
    required this.label,
    required this.current,
    required this.target,
    required this.done,
  });

  final String label;
  final int current;
  final int target;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final shown = math.min(current, target);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: done
            ? DirectionATokens.warmAmberSoft
            : DirectionATokens.warmMist.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: done
                    ? DirectionATokens.warmAmber
                    : DirectionATokens.graphiteInk,
              ),
            ),
          ),
          const SizedBox(width: 4),
          Text(
            '$shown/$target',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: done
                  ? DirectionATokens.warmAmber
                  : DirectionATokens.mutedStone,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// 赚币途径紧凑快览胶囊
class _EarnShortcutPill extends StatelessWidget {
  const _EarnShortcutPill({
    super.key,
    required this.title,
    required this.rewardLabel,
    required this.highlighted,
    this.showCoin = true,
    this.onTap,
  });

  final String title;
  final String rewardLabel;
  final bool highlighted;
  final bool showCoin;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        decoration: BoxDecoration(
          color: highlighted
              ? DirectionATokens.warmAmberSoft
              : DirectionATokens.warmMist.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(
            color: highlighted
                ? DirectionATokens.warmAmber.withValues(alpha: 0.4)
                : DirectionATokens.subtleLine.withValues(alpha: 0.7),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: highlighted
                    ? DirectionATokens.warmAmber
                    : DirectionATokens.graphiteInk,
              ),
            ),
            const SizedBox(height: 2),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showCoin) ...[
                  GlazeCoinIcon(
                    size: 11,
                    tone: highlighted
                        ? GlazeCoinTone.standard
                        : GlazeCoinTone.muted,
                  ),
                  const SizedBox(width: 3),
                ],
                Flexible(
                  child: Text(
                    rewardLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: highlighted
                          ? DirectionATokens.warmAmber
                          : DirectionATokens.mutedStone,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 补给数量极简切换胶囊（×1 / ×3 / ×5）
class _QuantityToggle extends StatelessWidget {
  const _QuantityToggle({required this.quantity, required this.onChanged});

  final int quantity;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: DirectionATokens.warmMist.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(
          color: DirectionATokens.subtleLine.withValues(alpha: 0.8),
          width: 0.8,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final option in const [1, 3, 5])
            GestureDetector(
              key: ValueKey('shop_qty_$option'),
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(option),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: quantity == option
                      ? DirectionATokens.surfaceWhite
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  '×$option',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight:
                        quantity == option ? FontWeight.w700 : FontWeight.w500,
                    color: quantity == option
                        ? DirectionATokens.graphiteInk
                        : DirectionATokens.mutedStone,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 外出排班档位极简切换胶囊（轻排班 / 标准 / 深度）
class _ShiftTierToggle extends StatelessWidget {
  const _ShiftTierToggle({required this.selected, required this.onChanged});

  final _ActivityShiftTier selected;
  final ValueChanged<_ActivityShiftTier> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: DirectionATokens.warmMist.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(
          color: DirectionATokens.subtleLine.withValues(alpha: 0.8),
          width: 0.8,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final tier in _ActivityShiftTier.values)
            GestureDetector(
              key: ValueKey('shop_shift_${tier.name}'),
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(tier),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: selected == tier
                      ? DirectionATokens.surfaceWhite
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  tier.label,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight:
                        selected == tier ? FontWeight.w700 : FontWeight.w500,
                    color: selected == tier
                        ? DirectionATokens.graphiteInk
                        : DirectionATokens.mutedStone,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 深石墨釉币价格按钮：内置暖琥珀釉币造型，金币不足时退为暖雾灰素陶禁用态
class _BuyButton extends StatelessWidget {
  const _BuyButton({
    super.key,
    required this.price,
    required this.quantity,
    required this.enabled,
    required this.onTap,
  });

  final int price;
  final int quantity;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: enabled ? onTap : null,
      style: FilledButton.styleFrom(
        backgroundColor: DirectionATokens.graphiteInk,
        disabledBackgroundColor: DirectionATokens.warmMist,
        foregroundColor: DirectionATokens.canvasTop,
        disabledForegroundColor: DirectionATokens.mutedStone,
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        minimumSize: const Size(70, 34),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: GlazeCoinAmount(
        label: quantity > 1 ? '×$quantity · $price' : '$price',
        iconSize: 13,
        spacing: 4,
        tone: enabled ? GlazeCoinTone.onDark : GlazeCoinTone.muted,
        textStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color:
              enabled ? DirectionATokens.canvasTop : DirectionATokens.mutedStone,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// 外出日程卡片（支持 2 列并排与通栏出游两种形态，内置暖琥珀釉币收益标识）
class _ScheduleCard extends StatelessWidget {
  const _ScheduleCard({
    super.key,
    required this.title,
    required this.durationTag,
    required this.coinReward,
    required this.expReward,
    required this.hint,
    required this.onTap,
    this.highlighted = false,
    this.wide = false,
  });

  final String title;
  final String durationTag;
  final String coinReward;
  final String expReward;
  final String hint;
  final VoidCallback onTap;
  final bool highlighted;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.symmetric(
          vertical: 13,
          horizontal: wide ? 15 : 13,
        ),
        decoration: BoxDecoration(
          color: highlighted
              ? DirectionATokens.warmAmberSoft.withValues(alpha: 0.7)
              : Colors.white.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: highlighted
                ? DirectionATokens.warmAmber.withValues(alpha: 0.45)
                : DirectionATokens.subtleLine.withValues(alpha: 0.75),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: DirectionATokens.graphiteInk,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: highlighted
                        ? DirectionATokens.warmAmber.withValues(alpha: 0.16)
                        : DirectionATokens.warmMist,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    durationTag,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: highlighted
                          ? DirectionATokens.warmAmber
                          : DirectionATokens.charcoalSub,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            Row(
              children: [
                const GlazeCoinIcon(size: 12),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    '$coinReward · $expReward',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: highlighted
                          ? DirectionATokens.warmAmber
                          : DirectionATokens.charcoalSub,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              hint,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10.5,
                color: DirectionATokens.mutedStone,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
