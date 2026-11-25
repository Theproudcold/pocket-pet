import 'package:flutter/material.dart';

import '../protocol/models.dart';
import '../theme/direction_a_theme.dart';
import 'frosted_surface.dart';

/// 四维状态条展示形态：客厅紧凑微胶囊 vs 商场标准陈列条
enum PetStatusStripVariant {
  livingRoom,
  shop,
}

/// 方向 A · 图标化四维状态条（饱食 / 清洁 / 心情 / 健康）
///
/// 客厅与商场共用同一套视觉语言：极简线框图标 + 等宽数值 + 极细进度轨；
/// 状态良好时保持低权重中性灰，低于警戒阈值或虚弱时点亮全局唯一暖琥珀强调色。
class PetStatusStrip extends StatelessWidget {
  const PetStatusStrip({
    super.key,
    required this.stats,
    this.variant = PetStatusStripVariant.livingRoom,
    this.onTap,
  });

  final PetStats stats;
  final PetStatusStripVariant variant;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final metrics = <_StatusMetricData>[
      _StatusMetricData(
        id: 'hunger',
        label: '饱食',
        value: stats.hunger,
        icon: Icons.rice_bowl_outlined,
        warn: stats.hunger <= 45,
      ),
      _StatusMetricData(
        id: 'hygiene',
        label: '清洁',
        value: stats.hygiene,
        icon: Icons.water_drop_outlined,
        warn: stats.hygiene <= 45,
      ),
      _StatusMetricData(
        id: 'mood',
        label: '心情',
        value: stats.mood,
        icon: Icons.sentiment_satisfied_outlined,
        warn: stats.mood <= 35,
      ),
      _StatusMetricData(
        id: 'health',
        label: stats.isSick ? '虚弱' : '健康',
        value: stats.health,
        icon: Icons.favorite_outline_rounded,
        warn: stats.isSick || stats.health <= 45,
      ),
    ];

    if (variant == PetStatusStripVariant.livingRoom) {
      return _buildLivingRoomCapsule(metrics);
    }
    return _buildShopCard(metrics);
  }

  /// 客厅紧凑图标胶囊：上限 272dp 与等级条同宽对齐，低视觉权重不侵占主角留白
  Widget _buildLivingRoomCapsule(List<_StatusMetricData> metrics) {
    final anyWarn = metrics.any((m) => m.warn);
    final content = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 272),
      child: Container(
        key: const ValueKey('living_room_status_strip'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.66),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: anyWarn
                ? DirectionATokens.warmAmber.withValues(alpha: 0.34)
                : DirectionATokens.subtleLine.withValues(alpha: 0.8),
            width: 0.9,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.max,
          children: [
            for (var i = 0; i < metrics.length; i++) ...[
              Expanded(child: _LivingRoomMetricCell(data: metrics[i])),
              if (i != metrics.length - 1)
                Container(
                  width: 1,
                  height: 12,
                  color: DirectionATokens.subtleLine.withValues(alpha: 0.75),
                ),
            ],
          ],
        ),
      ),
    );

    if (onTap == null) return content;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: content,
    );
  }

  /// 商场标准图标状态卡：单行紧凑图标 + 数值 + 极细进度轨，采买前一眼锁定紧缺项
  Widget _buildShopCard(List<_StatusMetricData> metrics) {
    return FrostedSurface(
      key: const ValueKey('shop_status_strip'),
      borderRadius: 18,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      opacity: 0.88,
      useBackdropBlur: false,
      child: Row(
        children: [
          for (var i = 0; i < metrics.length; i++) ...[
            Expanded(child: _ShopMetricCell(data: metrics[i])),
            if (i != metrics.length - 1)
              Container(
                width: 1,
                height: 20,
                margin: const EdgeInsets.symmetric(horizontal: 2),
                color: DirectionATokens.subtleLine.withValues(alpha: 0.65),
              ),
          ],
        ],
      ),
    );
  }
}

class _StatusMetricData {
  const _StatusMetricData({
    required this.id,
    required this.label,
    required this.value,
    required this.icon,
    required this.warn,
  });

  final String id;
  final String label;
  final int value;
  final IconData icon;
  final bool warn;
}

class _LivingRoomMetricCell extends StatelessWidget {
  const _LivingRoomMetricCell({required this.data});

  final _StatusMetricData data;

  @override
  Widget build(BuildContext context) {
    final fg = data.warn
        ? DirectionATokens.warmAmber
        : DirectionATokens.charcoalSub;
    final ratio = (data.value / 100.0).clamp(0.0, 1.0);

    return Semantics(
      label: '${data.label} ${data.value}',
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(data.icon, size: 13.5, color: fg),
                  const SizedBox(width: 3),
                  Text(
                    '${data.value}',
                    key: ValueKey('living_room_stat_${data.id}'),
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: data.warn ? FontWeight.w700 : FontWeight.w600,
                      color: data.warn
                          ? DirectionATokens.warmAmber
                          : DirectionATokens.graphiteInk,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 3),
            // 极细 2.5px 进度微轨，不增加噪音又能直观感知水位
            SizedBox(
              width: 32,
              height: 2.5,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: ratio,
                  minHeight: 2.5,
                  backgroundColor: DirectionATokens.warmMist,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    data.warn
                        ? DirectionATokens.warmAmber
                        : DirectionATokens.charcoalSub.withValues(alpha: 0.48),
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

class _ShopMetricCell extends StatelessWidget {
  const _ShopMetricCell({required this.data});

  final _StatusMetricData data;

  @override
  Widget build(BuildContext context) {
    final iconColor = data.warn
        ? DirectionATokens.warmAmber
        : DirectionATokens.mutedStone;
    final valueColor = data.warn
        ? DirectionATokens.warmAmber
        : DirectionATokens.graphiteInk;
    final ratio = (data.value / 100.0).clamp(0.0, 1.0);

    return Semantics(
      label: '${data.label} ${data.value}',
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(data.icon, size: 14, color: iconColor),
                  const SizedBox(width: 4),
                  Text(
                    '${data.value}',
                    key: ValueKey('shop_stat_${data.id}'),
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: valueColor,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 2.5,
                backgroundColor: DirectionATokens.warmMist,
                valueColor: AlwaysStoppedAnimation<Color>(
                  data.warn
                      ? DirectionATokens.warmAmber
                      : DirectionATokens.charcoalSub.withValues(alpha: 0.42),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
