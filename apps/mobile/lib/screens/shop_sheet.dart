import 'package:flutter/material.dart';

import '../protocol/growth_catalog.dart';
import '../protocol/models.dart';
import '../theme/direction_a_theme.dart';
import '../widgets/frosted_surface.dart';

// 商店可购道具定义
enum ShopItemKind {
  food('温热主食', '饱食 +30 · 心情 +5', 25, Icons.rice_bowl_outlined),
  snack('琥珀小零食', '心情 +15 · 饱食 +12', 20, Icons.cookie_outlined),
  medicine('恢复药剂', '健康 +40 · 解除虚弱', 45, Icons.medication_outlined);

  const ShopItemKind(this.title, this.subtitle, this.price, this.icon);

  final String title;
  final String subtitle;
  final int price;
  final IconData icon;
}

// 商场页：补给采买 → 外观配饰馆 → 外出赚金币经验 → 极简状态参考
// 与宠物的即时互动（喂食 / 零食 / 清洁 / 用药）已迁回客厅，此处不再提供执行按钮
class ShopSheet extends StatelessWidget {
  const ShopSheet({
    super.key,
    required this.snapshot,
    required this.onAction,
    required this.onBuyItem,
    required this.onFastForwardHours,
    required this.onOpenGrowthArchive,
    this.embedded = false,
  });

  final PocketPetSnapshot snapshot;
  final ValueChanged<PetAction> onAction;
  final ValueChanged<ShopItemKind> onBuyItem;
  final ValueChanged<int> onFastForwardHours;
  final VoidCallback onOpenGrowthArchive;
  final bool embedded;

  void _maybeClose(BuildContext context) {
    if (!embedded) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final header = Padding(
      padding: EdgeInsets.fromLTRB(22, embedded ? 14 : 18, 22, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '商场',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontSize: embedded ? 24 : 21,
                  ),
            ),
          ),
          const SizedBox(width: 10),
          Container(
            key: const ValueKey('shop_coins_capsule'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: DirectionATokens.warmAmberSoft,
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text(
              '${snapshot.pet.coins} 金币',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: DirectionATokens.warmAmber,
              ),
            ),
          ),
        ],
      ),
    );

    final scrollBody = SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        6,
        20,
        embedded ? 108 + bottomInset : 28 + bottomInset,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. 补给商城：金币 → 库存的核心消费闭环
          const _SectionTitle('补给商城'),
          const SizedBox(height: 8),
          _buildSupplyCard(),

          const SizedBox(height: 20),
          // 2. 外观与配饰馆：轻量入口卡，点开成长档案换装与查看窑变图鉴
          const _SectionTitle('外观与配饰馆'),
          const SizedBox(height: 8),
          _buildGrowthEntryCard(),

          const SizedBox(height: 20),
          // 3. 外出日程：赚金币与经验，形成「外出 → 采买 → 回客厅喂养」闭环
          const _SectionTitle('外出日程 · 赚取金币与经验'),
          const SizedBox(height: 8),
          _buildActivityCard(context),

          const SizedBox(height: 20),
          // 4. 紧凑状态参考条：买补给前扫一眼四维数值，不抢商城主视觉
          const _SectionTitle('当前状态参考'),
          const SizedBox(height: 8),
          _buildStatsStrip(),

          if (!embedded) ...[
            const SizedBox(height: 20),
            const _SectionTitle('离线时间戳演练'),
            const SizedBox(height: 8),
            Row(
              children: [
                for (final hrs in const [4, 12, 48]) ...[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () {
                        onFastForwardHours(hrs);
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

    if (embedded) {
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

  Widget _buildSupplyCard() {
    final inventory = snapshot.inventory;
    final stockOf = <ShopItemKind, int>{
      ShopItemKind.food: inventory.food,
      ShopItemKind.snack: inventory.snack,
      ShopItemKind.medicine: inventory.medicine,
    };

    return FrostedSurface(
      borderRadius: 22,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      opacity: 0.9,
      child: Column(
        children: [
          for (final item in ShopItemKind.values)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: DirectionATokens.warmMist,
                      borderRadius: BorderRadius.circular(13),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      item.icon,
                      size: 19,
                      color: DirectionATokens.charcoalSub,
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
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
                          item.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: DirectionATokens.mutedStone,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '库存 ${stockOf[item]}',
                    key: ValueKey('shop_stock_${item.name}'),
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: DirectionATokens.mutedStone,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _BuyButton(
                    key: ValueKey('shop_buy_${item.name}'),
                    price: item.price,
                    enabled: snapshot.pet.coins >= item.price,
                    onTap: () => onBuyItem(item),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildGrowthEntryCard() {
    final pet = snapshot.pet;
    final pathLabel = GrowthCatalog.evolutionPathLabel(
      pet.stage,
      pet.evolutionPath,
    );
    final equippedParts = <String>[
      if (pet.accessories.head > 0)
        GrowthCatalog.accessoryName(0, pet.accessories.head),
      if (pet.accessories.face > 0)
        GrowthCatalog.accessoryName(1, pet.accessories.face),
      if (pet.accessories.neck > 0)
        GrowthCatalog.accessoryName(2, pet.accessories.neck),
    ];
    final accessorySummary = equippedParts.isEmpty
        ? '素身无饰 · 3 个槽位待装扮'
        : '已佩戴 ${equippedParts.join(' · ')}';

    return GestureDetector(
      key: const ValueKey('shop_growth_entry'),
      behavior: HitTestBehavior.opaque,
      onTap: onOpenGrowthArchive,
      child: FrostedSurface(
        borderRadius: 22,
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        opacity: 0.9,
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: DirectionATokens.warmAmberSoft,
                borderRadius: BorderRadius.circular(14),
              ),
              alignment: Alignment.center,
              child: const Icon(
                Icons.auto_awesome_outlined,
                size: 19,
                color: DirectionATokens.warmAmber,
              ),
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
                      const SizedBox(width: 8),
                      Text(
                        '图鉴 ${pet.unlockedPaths.length}/4',
                        style: const TextStyle(
                          fontSize: 11,
                          color: DirectionATokens.mutedStone,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    accessorySummary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: DirectionATokens.mutedStone,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            const Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: DirectionATokens.mutedStone,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatsStrip() {
    final stats = snapshot.stats;
    return FrostedSurface(
      borderRadius: 20,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      opacity: 0.86,
      child: Row(
        children: [
          Expanded(child: _MiniStat(label: '饱食', value: stats.hunger)),
          Expanded(child: _MiniStat(label: '清洁', value: stats.hygiene)),
          Expanded(child: _MiniStat(label: '心情', value: stats.mood)),
          Expanded(
            child: _MiniStat(
              label: stats.isSick ? '健康 · 虚弱' : '健康',
              value: stats.health,
              forceWarn: stats.isSick,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActivityCard(BuildContext context) {
    if (snapshot.activity.type != PetActivityType.idle) {
      return FrostedSurface(
        borderRadius: 22,
        padding: const EdgeInsets.all(16),
        opacity: 0.92,
        child: Row(
          children: [
            Container(
              width: 9,
              height: 9,
              decoration: const BoxDecoration(
                color: DirectionATokens.warmAmber,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    snapshot.activity.label ?? '挂机日程进行中',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: DirectionATokens.graphiteInk,
                    ),
                  ),
                  const Text(
                    '到期后自动按时间戳发放金币与经验',
                    style: TextStyle(
                      fontSize: 12,
                      color: DirectionATokens.mutedStone,
                    ),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: () {
                onAction(const CancelActivityAction());
                _maybeClose(context);
              },
              child: const Text('提前召回'),
            ),
          ],
        ),
      );
    }

    return Row(
      children: [
        Expanded(
          child: _ScheduleCard(
            title: '咖啡馆打工',
            reward: '2h · +80 金币',
            onTap: () {
              onAction(
                const StartActivityAction(
                  activityType: PetActivityType.working,
                  label: '咖啡馆安静打工中',
                  durationHours: 2,
                ),
              );
              _maybeClose(context);
            },
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _ScheduleCard(
            title: '安静阅读',
            reward: '2h · +90 经验',
            onTap: () {
              onAction(
                const StartActivityAction(
                  activityType: PetActivityType.studying,
                  label: '窗边安静阅读中',
                  durationHours: 2,
                ),
              );
              _maybeClose(context);
            },
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _ScheduleCard(
            title: '轻装出游',
            reward: '4h · 明信片',
            onTap: () {
              onAction(
                const StartActivityAction(
                  activityType: PetActivityType.traveling,
                  label: '外出采风中',
                  durationHours: 4,
                ),
              );
              _maybeClose(context);
            },
          ),
        ),
      ],
    );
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

// 深石墨价格按钮：金币不足时退为暖雾灰禁用态
class _BuyButton extends StatelessWidget {
  const _BuyButton({
    super.key,
    required this.price,
    required this.enabled,
    required this.onTap,
  });

  final int price;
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
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Text(
        '$price 金币',
        maxLines: 1,
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({
    required this.label,
    required this.value,
    this.forceWarn = false,
  });

  final String label;
  final int value;
  final bool forceWarn;

  @override
  Widget build(BuildContext context) {
    final warn = forceWarn || value <= 35;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            maxLines: 1,
            softWrap: false,
            style: const TextStyle(
              fontSize: 10.5,
              color: DirectionATokens.mutedStone,
            ),
          ),
        ),
        const SizedBox(height: 3),
        Text(
          '$value',
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: warn ? DirectionATokens.warmAmber : DirectionATokens.graphiteInk,
          ),
        ),
      ],
    );
  }
}

class _ScheduleCard extends StatelessWidget {
  const _ScheduleCard({
    required this.title,
    required this.reward,
    required this.onTap,
  });

  final String title;
  final String reward;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: DirectionATokens.subtleLine.withValues(alpha: 0.7),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                title,
                maxLines: 1,
                softWrap: false,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: DirectionATokens.graphiteInk,
                ),
              ),
            ),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                reward,
                maxLines: 1,
                softWrap: false,
                style: const TextStyle(
                  fontSize: 11,
                  color: DirectionATokens.mutedStone,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
