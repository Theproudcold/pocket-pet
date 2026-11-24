import 'package:flutter/material.dart';

import '../protocol/models.dart';
import '../theme/direction_a_theme.dart';
import '../widgets/frosted_surface.dart';

// 商店可购道具定义
enum ShopItemKind {
  food('温热主食', '饱食 +30 · 心情 +5', 25),
  snack('琥珀小零食', '心情 +15 · 饱食 +12', 20),
  medicine('恢复药剂', '健康 +40 · 解除虚弱', 45);

  const ShopItemKind(this.title, this.subtitle, this.price);
  final String title;
  final String subtitle;
  final int price;
}

// 照料、挂机日程与极简小店页面（支持嵌入一级 Tab 页或作为抽屉弹出）
class CareDrawerSheet extends StatelessWidget {
  const CareDrawerSheet({
    super.key,
    required this.snapshot,
    required this.onAction,
    required this.onBuyItem,
    required this.onFastForwardHours,
    this.embedded = false,
  });

  final PocketPetSnapshot snapshot;
  final ValueChanged<PetAction> onAction;
  final ValueChanged<ShopItemKind> onBuyItem;
  final ValueChanged<int> onFastForwardHours;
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
              '照料与日程',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontSize: embedded ? 24 : 21,
                  ),
            ),
          ),
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: DirectionATokens.warmMist,
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text(
              'LV.${snapshot.pet.level} · ${snapshot.pet.coins} 金币',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: DirectionATokens.graphiteInk,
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
          // 四维轻量化状态条（按需展开）
          FrostedSurface(
            borderRadius: 22,
            padding: const EdgeInsets.all(16),
            opacity: 0.9,
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _StatMeter(
                        label: '饱食',
                        value: snapshot.stats.hunger,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: _StatMeter(
                        label: '清洁',
                        value: snapshot.stats.hygiene,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _StatMeter(
                        label: '心情',
                        value: snapshot.stats.mood,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: _StatMeter(
                        label: snapshot.stats.isSick ? '健康 (虚弱)' : '健康',
                        value: snapshot.stats.health,
                        forceWarn: snapshot.stats.isSick,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),
          const _SectionTitle('日常照料'),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _CareTile(
                  title: '正餐',
                  meta: '余 ${snapshot.inventory.food}',
                  enabled: snapshot.inventory.food > 0,
                  onTap: () {
                    onAction(const FeedAction());
                    _maybeClose(context);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _CareTile(
                  title: '零食',
                  meta: '余 ${snapshot.inventory.snack}',
                  enabled: snapshot.inventory.snack > 0,
                  onTap: () {
                    onAction(const SnackAction());
                    _maybeClose(context);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _CareTile(
                  title: '清洁',
                  meta: snapshot.events.poopCount > 0
                      ? '待清 ${snapshot.events.poopCount}'
                      : '整洁',
                  enabled: true,
                  onTap: () {
                    onAction(const CleanAction());
                    _maybeClose(context);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _CareTile(
                  title: '用药',
                  meta: '余 ${snapshot.inventory.medicine}',
                  enabled: snapshot.inventory.medicine > 0,
                  highlight: snapshot.stats.isSick,
                  onTap: () {
                    onAction(const MedicineAction());
                    _maybeClose(context);
                  },
                ),
              ),
            ],
          ),

          const SizedBox(height: 20),
          const _SectionTitle('离线挂机日程（按时间戳结算）'),
          const SizedBox(height: 8),
          _buildActivityCard(context),

          const SizedBox(height: 20),
          const _SectionTitle('极简小店'),
          const SizedBox(height: 8),
          FrostedSurface(
            borderRadius: 22,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            opacity: 0.9,
            child: Column(
              children: ShopItemKind.values.map((item) {
                final canAfford = snapshot.pet.coins >= item.price;
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: DirectionATokens.graphiteInk,
                              ),
                            ),
                            Text(
                              item.subtitle,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: DirectionATokens.mutedStone,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      FilledButton(
                        onPressed: canAfford ? () => onBuyItem(item) : null,
                        style: FilledButton.styleFrom(
                          backgroundColor: DirectionATokens.graphiteInk,
                          disabledBackgroundColor: DirectionATokens.warmMist,
                          shape: const StadiumBorder(),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          minimumSize: Size.zero,
                        ),
                        child: Text(
                          '${item.price} 金币',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ),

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

class _StatMeter extends StatelessWidget {
  const _StatMeter({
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
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  color: DirectionATokens.mutedStone,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '$value',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: warn
                    ? DirectionATokens.warmAmber
                    : DirectionATokens.graphiteInk,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            value: value / 100,
            minHeight: 5,
            backgroundColor: DirectionATokens.warmMist,
            valueColor: AlwaysStoppedAnimation(
              warn ? DirectionATokens.warmAmber : DirectionATokens.graphiteInk,
            ),
          ),
        ),
      ],
    );
  }
}

class _CareTile extends StatelessWidget {
  const _CareTile({
    required this.title,
    required this.meta,
    required this.enabled,
    required this.onTap,
    this.highlight = false,
  });

  final String title;
  final String meta;
  final bool enabled;
  final VoidCallback onTap;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.45,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
          decoration: BoxDecoration(
            color: highlight ? DirectionATokens.warmAmberSoft : Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: highlight
                  ? DirectionATokens.warmAmber.withValues(alpha: 0.45)
                  : DirectionATokens.subtleLine.withValues(alpha: 0.7),
            ),
          ),
          child: Column(
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  title,
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: DirectionATokens.graphiteInk,
                  ),
                ),
              ),
              const SizedBox(height: 3),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  meta,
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
      ),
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
