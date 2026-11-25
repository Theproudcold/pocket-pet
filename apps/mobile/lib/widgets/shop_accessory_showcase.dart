import 'package:flutter/material.dart';

import '../protocol/growth_catalog.dart';
import '../protocol/models.dart';
import '../theme/direction_a_theme.dart';
import 'frosted_surface.dart';
import 'glaze_coin_icon.dart';
import 'pet_3d_body_layer.dart';
import 'pet_accessory_layer.dart';
import 'pet_ceramic_painter.dart';

/// 单件 3D 微配饰橱窗条目元数据（阶位免费门槛与釉币提前购价对齐 protocol/models.dart）
class _ShowcaseAccessoryItem {
  const _ShowcaseAccessoryItem({
    required this.slot,
    required this.value,
  });

  /// 0 头部 / 1 面部 / 2 颈部
  final int slot;
  final int value;

  String get slotWire => accessorySlotWireName(slot);
  String get key => accessoryKeyFor(slot, value);
  AccessoryShopRule get rule => accessoryShopCatalog[key]!;
  int get requiredTier => rule.requiredTier;
  int get price => rule.price;
  int get shardPrice => rule.shardPrice;
  String get name => GrowthCatalog.accessoryName(slot, value);
  String? get assetPath => GrowthCatalog.accessoryAsset(slot, value);
  String get unlockHint => switch (requiredTier) {
        1 => 'LV.15',
        2 => 'LV.20',
        3 => 'LV.30',
        _ => 'LV.1',
      };
}

/// 商场「外观与配饰馆」活橱窗组件
///
/// 上半区提供静态零 Ticker 的 3D 陶瓷本体 + 活体五官 + 已佩戴/试戴预览配饰；
/// 下半区展示全部 6 件 3D 棚拍透明微配饰：
/// - 达阶位免费解锁或已用釉币购入的配饰，单击即可实时试戴/卸下；
/// - 未解锁配饰单击可在左侧 3D 预览台提前试戴效果，并在下方展开「阶位免费解锁 / 釉币提前购」操作条。
class ShopAccessoryShowcase extends StatefulWidget {
  const ShopAccessoryShowcase({
    super.key,
    required this.snapshot,
    required this.onOpenGrowthArchive,
    required this.onEquipAccessories,
    required this.onLockedAccessoryTap,
    this.onBuyAccessory,
    this.onBuyAccessoryWithShards,
  });

  final PocketPetSnapshot snapshot;
  final VoidCallback onOpenGrowthArchive;
  final void Function(int? head, int? face, int? neck) onEquipAccessories;
  final void Function(String accessoryName, int requiredTier)
      onLockedAccessoryTap;
  final void Function(String slot, int value)? onBuyAccessory;
  final void Function(String slot, int value)? onBuyAccessoryWithShards;

  @override
  State<ShopAccessoryShowcase> createState() => _ShopAccessoryShowcaseState();
}

class _ShopAccessoryShowcaseState extends State<ShopAccessoryShowcase> {
  /// 与 growth_archive_sheet.dart 及 accessoryShopCatalog 保持严格一致的 12 件 3D 服饰与微配饰
  static const List<_ShowcaseAccessoryItem> _catalog = [
    _ShowcaseAccessoryItem(slot: 0, value: 1),
    _ShowcaseAccessoryItem(slot: 0, value: 2),
    _ShowcaseAccessoryItem(slot: 0, value: 3),
    _ShowcaseAccessoryItem(slot: 0, value: 4),
    _ShowcaseAccessoryItem(slot: 1, value: 1),
    _ShowcaseAccessoryItem(slot: 1, value: 2),
    _ShowcaseAccessoryItem(slot: 1, value: 3),
    _ShowcaseAccessoryItem(slot: 2, value: 1),
    _ShowcaseAccessoryItem(slot: 2, value: 2),
    _ShowcaseAccessoryItem(slot: 2, value: 3),
    _ShowcaseAccessoryItem(slot: 2, value: 4),
    _ShowcaseAccessoryItem(slot: 2, value: 5),
  ];

  /// 当前在 3D 预览台上试戴的未解锁配饰
  _ShowcaseAccessoryItem? _previewLockedItem;

  @override
  void didUpdateWidget(covariant ShopAccessoryShowcase oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 若正在预览的配饰已被买下或随升级免费解锁，自动收起解锁操作条
    final preview = _previewLockedItem;
    if (preview != null &&
        widget.snapshot.pet.isAccessoryUnlocked(preview.slot, preview.value)) {
      _previewLockedItem = null;
    }
  }

  bool _isEquipped(PetAccessories equipped, _ShowcaseAccessoryItem item) {
    return switch (item.slot) {
      0 => equipped.head == item.value,
      1 => equipped.face == item.value,
      _ => equipped.neck == item.value,
    };
  }

  void _toggleAccessory(_ShowcaseAccessoryItem item, bool currentlyEquipped) {
    final nextVal = currentlyEquipped ? 0 : item.value;
    switch (item.slot) {
      case 0:
        widget.onEquipAccessories(nextVal, null, null);
      case 1:
        widget.onEquipAccessories(null, nextVal, null);
      default:
        widget.onEquipAccessories(null, null, nextVal);
    }
  }

  PetAccessories _accessoriesForPreview(PetAccessories equipped) {
    final preview = _previewLockedItem;
    if (preview == null) return equipped;
    return switch (preview.slot) {
      0 => equipped.copyWith(head: preview.value),
      1 => equipped.copyWith(face: preview.value),
      _ => equipped.copyWith(neck: preview.value),
    };
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.snapshot;
    final pet = snapshot.pet;
    final pathLabel = GrowthCatalog.evolutionPathLabel(
      pet.stage,
      pet.evolutionPath,
    );
    final bodySpec = Pet3dBodySpec.of(
      stage: pet.stage,
      evolutionPath: pet.evolutionPath,
    );
    final postcardCount =
        snapshot.postcards.map((e) => e.destinationId).toSet().length;
    final equipped = pet.accessories;
    final previewAccessories = _accessoriesForPreview(equipped);
    final isEgg = pet.stage == PetStage.egg;
    final unlockedTotal = _catalog
        .where((item) => pet.isAccessoryUnlocked(item.slot, item.value))
        .length;

    return FrostedSurface(
      borderRadius: 22,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      opacity: 0.9,
      useBackdropBlur: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 上半区：3D 实时试戴预览台 + 成长档案直达入口
          GestureDetector(
            key: const ValueKey('shop_growth_entry'),
            behavior: HitTestBehavior.opaque,
            onTap: widget.onOpenGrowthArchive,
            child: Row(
              children: [
                _Static3dPetPreview(
                  pet: pet,
                  accessoriesOverride: previewAccessories,
                  isPreviewing: _previewLockedItem != null && !isEgg,
                  expression: snapshot.expression,
                  thumbAssetKey: 'shop_growth_3d_thumb_${bodySpec.asset}',
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '$pathLabel · ${GrowthCatalog.tierName(pet.ascensionTier)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: DirectionATokens.graphiteInk,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Text(
                            '档案',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: DirectionATokens.warmAmber,
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right_rounded,
                            size: 16,
                            color: DirectionATokens.warmAmber,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '已解锁配饰 $unlockedTotal/${_catalog.length} · 明信片 $postcardCount/${travelPostcardCatalog.length}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: DirectionATokens.mutedStone,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        isEgg
                            ? '破壳成为雏雀后即可佩戴微配饰'
                            : '已佩戴 ${equipped.equippedCount}/2 件 · 轻触下方试戴或提前购',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: DirectionATokens.charcoalSub,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),
          Divider(
            height: 1,
            thickness: 0.7,
            color: DirectionATokens.subtleLine.withValues(alpha: 0.7),
          ),
          const SizedBox(height: 12),

          // 下半区：6 件 3D 棚拍透明微配饰横向橱窗带
          SizedBox(
            height: 86,
            child: ListView.separated(
              key: const ValueKey('shop_accessory_shelf'),
              scrollDirection: Axis.horizontal,
              itemCount: _catalog.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final item = _catalog[index];
                final unlocked = pet.isAccessoryUnlocked(item.slot, item.value);
                final ownedByCoins = pet.ownedAccessories.contains(item.key) &&
                    pet.ascensionTier < item.requiredTier;
                final equippedNow = _isEquipped(equipped, item);
                final previewingNow = _previewLockedItem?.key == item.key;
                return _AccessoryTile(
                  key: ValueKey('shop_accessory_${item.slot}_${item.value}'),
                  item: item,
                  unlocked: unlocked,
                  ownedByCoins: ownedByCoins,
                  selected: equippedNow,
                  previewing: previewingNow,
                  isEgg: isEgg,
                  onTap: () {
                    if (!unlocked) {
                      setState(() {
                        _previewLockedItem = previewingNow ? null : item;
                      });
                      widget.onLockedAccessoryTap(item.name, item.requiredTier);
                      return;
                    }
                    if (_previewLockedItem != null) {
                      setState(() => _previewLockedItem = null);
                    }
                    _toggleAccessory(item, equippedNow);
                  },
                );
              },
            ),
          ),

          // 未解锁配饰按需展开：3D 实时试戴预览说明 + 釉币/窑晶双币提前购入条
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: _previewLockedItem == null
                ? const SizedBox.shrink()
                : _buildLockedUnlockBar(
                    _previewLockedItem!,
                    pet.coins,
                    pet.kilnShards,
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildLockedUnlockBar(
    _ShowcaseAccessoryItem item,
    int coins,
    int kilnShards,
  ) {
    final coinAffordable = coins >= item.price;
    final shardAffordable = kilnShards >= item.shardPrice;
    final tierHint = GrowthCatalog.tierLevelHints[
        item.requiredTier.clamp(0, GrowthCatalog.tierLevelHints.length - 1)];

    return Container(
      key: const ValueKey('shop_accessory_unlock_bar'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: DirectionATokens.warmMist.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: DirectionATokens.warmAmber.withValues(alpha: 0.28),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '试戴预览 · ${item.name}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: DirectionATokens.graphiteInk,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '$tierHint 免费解锁 · 亦可用釉币或青釉窑晶提前购',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 10.5,
              height: 1.35,
              color: DirectionATokens.mutedStone,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  key: ValueKey('shop_buy_accessory_${item.slot}_${item.value}'),
                  onPressed: coinAffordable && widget.onBuyAccessory != null
                      ? () => widget.onBuyAccessory!(item.slotWire, item.value)
                      : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: DirectionATokens.graphiteInk,
                    disabledBackgroundColor: DirectionATokens.warmMist,
                    foregroundColor: DirectionATokens.canvasTop,
                    disabledForegroundColor: DirectionATokens.mutedStone,
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    minimumSize: const Size(0, 34),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: GlazeCoinAmount(
                    label: '${item.price} 釉币',
                    iconSize: 13,
                    spacing: 4,
                    tone: coinAffordable
                        ? GlazeCoinTone.onDark
                        : GlazeCoinTone.muted,
                    textStyle: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: coinAffordable
                          ? DirectionATokens.canvasTop
                          : DirectionATokens.mutedStone,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  key: ValueKey(
                    'shop_buy_accessory_shards_${item.slot}_${item.value}',
                  ),
                  onPressed:
                      shardAffordable && widget.onBuyAccessoryWithShards != null
                          ? () => widget.onBuyAccessoryWithShards!(
                                item.slotWire,
                                item.value,
                              )
                          : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: kKilnShardCeladonInk,
                    disabledBackgroundColor: DirectionATokens.warmMist,
                    foregroundColor: DirectionATokens.canvasTop,
                    disabledForegroundColor: DirectionATokens.mutedStone,
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    minimumSize: const Size(0, 34),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: KilnShardAmount(
                    label: '${item.shardPrice} 窑晶',
                    iconSize: 13,
                    spacing: 4,
                    tone: shardAffordable
                        ? GlazeCoinTone.onDark
                        : GlazeCoinTone.muted,
                    textStyle: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: shardAffordable
                          ? DirectionATokens.canvasTop
                          : DirectionATokens.mutedStone,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 静态零 Ticker 3D 釉丸预览台：完整叠合 3D 陶瓷主体 + 静态五官 + 3D 微配饰
class _Static3dPetPreview extends StatelessWidget {
  const _Static3dPetPreview({
    required this.pet,
    required this.accessoriesOverride,
    required this.isPreviewing,
    required this.expression,
    required this.thumbAssetKey,
  });

  final PetProfile pet;
  final PetAccessories accessoriesOverride;
  final bool isPreviewing;
  final PetMoodExpression expression;
  final String thumbAssetKey;

  @override
  Widget build(BuildContext context) {
    const double boxSize = 62;
    return Container(
      key: ValueKey(thumbAssetKey),
      width: boxSize,
      height: boxSize,
      decoration: BoxDecoration(
        color: isPreviewing
            ? DirectionATokens.warmAmberSoft
            : DirectionATokens.warmMist.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isPreviewing
              ? DirectionATokens.warmAmber.withValues(alpha: 0.55)
              : DirectionATokens.subtleLine.withValues(alpha: 0.75),
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(17),
        child: RepaintBoundary(
          child: SizedBox.square(
            dimension: boxSize,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Pet3dBodyLayer(
                  stage: pet.stage,
                  expression: expression,
                  evolutionPath: pet.evolutionPath,
                  size: boxSize,
                ),
                CustomPaint(
                  size: const Size.square(boxSize),
                  painter: MatteCeramicPetPainter(
                    expression: expression,
                    stage: pet.stage,
                    isDarkCanvas: false,
                    isBlinking: false,
                    pulsePhase: 0,
                    evolutionPath: pet.evolutionPath,
                    ascensionTier: pet.ascensionTier,
                    layer: CeramicPetPaintLayer.faceOnly,
                    use3dBodyBackdrop: true,
                  ),
                ),
                PetAccessoryLayer(
                  accessories: accessoriesOverride,
                  stage: pet.stage,
                  evolutionPath: pet.evolutionPath,
                  size: boxSize,
                ),
                if (isPreviewing)
                  Positioned(
                    left: 4,
                    bottom: 4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: DirectionATokens.graphiteInk.withValues(
                          alpha: 0.82,
                        ),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: const Text(
                        '预览',
                        style: TextStyle(
                          fontSize: 8,
                          fontWeight: FontWeight.w600,
                          color: DirectionATokens.canvasTop,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AccessoryTile extends StatelessWidget {
  const _AccessoryTile({
    super.key,
    required this.item,
    required this.unlocked,
    required this.ownedByCoins,
    required this.selected,
    required this.previewing,
    required this.isEgg,
    required this.onTap,
  });

  final _ShowcaseAccessoryItem item;
  final bool unlocked;
  final bool ownedByCoins;
  final bool selected;
  final bool previewing;
  final bool isEgg;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final highlighted = selected || previewing;
    final borderColor = highlighted
        ? DirectionATokens.warmAmber.withValues(alpha: 0.65)
        : DirectionATokens.subtleLine.withValues(alpha: 0.8);
    final bgColor = selected
        ? DirectionATokens.warmAmberSoft
        : previewing
            ? DirectionATokens.warmAmberSoft.withValues(alpha: 0.55)
            : unlocked
                ? Colors.white.withValues(alpha: 0.92)
                : DirectionATokens.warmMist.withValues(alpha: 0.55);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        width: 76,
        padding: const EdgeInsets.fromLTRB(6, 7, 6, 5),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: borderColor, width: highlighted ? 1.3 : 1.0),
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Expanded(
                  child: Center(
                    child: Opacity(
                      opacity: unlocked || previewing ? 1.0 : 0.52,
                      child: item.assetPath != null
                          ? Image.asset(
                              item.assetPath!,
                              width: 36,
                              height: 36,
                              fit: BoxFit.contain,
                              filterQuality: FilterQuality.medium,
                              errorBuilder: (_, _, _) => const Icon(
                                Icons.auto_awesome_outlined,
                                size: 20,
                                color: DirectionATokens.mutedStone,
                              ),
                            )
                          : const Icon(
                              Icons.auto_awesome_outlined,
                              size: 20,
                              color: DirectionATokens.mutedStone,
                            ),
                    ),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: highlighted ? FontWeight.w600 : FontWeight.w500,
                    color: highlighted
                        ? DirectionATokens.warmAmber
                        : unlocked
                            ? DirectionATokens.graphiteInk
                            : DirectionATokens.mutedStone,
                  ),
                ),
                if (!unlocked) ...[
                  const SizedBox(height: 2),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const GlazeCoinIcon(size: 10),
                      const SizedBox(width: 2),
                      Text(
                        '${item.price}',
                        style: const TextStyle(
                          fontSize: 8.5,
                          fontWeight: FontWeight.w600,
                          color: DirectionATokens.warmAmber,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ] else if (ownedByCoins && !selected) ...[
                  const SizedBox(height: 2),
                  const Text(
                    '已购',
                    style: TextStyle(
                      fontSize: 8.5,
                      fontWeight: FontWeight.w600,
                      color: DirectionATokens.mutedStone,
                    ),
                  ),
                ],
              ],
            ),
            // 右上角极简状态标：已佩戴亮琥珀圆点 / 未解锁标等级免费门槛
            if (selected && !isEgg)
              Positioned(
                top: -1,
                right: -1,
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: DirectionATokens.warmAmber,
                    shape: BoxShape.circle,
                  ),
                ),
              )
            else if (!unlocked)
              Positioned(
                top: -2,
                right: -2,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: DirectionATokens.canvasPorcelain.withValues(
                      alpha: 0.94,
                    ),
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(
                      color: previewing
                          ? DirectionATokens.warmAmber.withValues(alpha: 0.5)
                          : DirectionATokens.subtleLine,
                      width: 0.8,
                    ),
                  ),
                  child: Text(
                    item.unlockHint,
                    style: TextStyle(
                      fontSize: 8,
                      fontWeight: FontWeight.w600,
                      color: previewing
                          ? DirectionATokens.warmAmber
                          : DirectionATokens.mutedStone,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
