import 'package:flutter/material.dart';

import '../protocol/growth_catalog.dart';
import '../protocol/models.dart';
import '../theme/direction_a_theme.dart';
import 'frosted_surface.dart';
import 'level_crest_badge.dart';

/// 客厅等级条（成长胶囊卡）
///
/// 左侧窑印徽标、中间等级 / 窑变文案与极细经验进度、右侧轻量箭头，
/// 整体为通透瓷白毛玻璃，最大宽度 272dp，不抢占主角留白。
class LivingRoomLevelStrip extends StatelessWidget {
  const LivingRoomLevelStrip({
    super.key,
    required this.level,
    required this.exp,
    required this.stage,
    required this.evolutionPath,
    required this.ascensionTier,
    required this.onTap,
  });

  static const double maxWidth = 272;
  static const double barHeight = 3.5;

  final int level;
  final int exp;
  final PetStage stage;
  final int evolutionPath;
  final int ascensionTier;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final expInLevel = exp % 100;
    final tierLabel =
        stage == PetStage.adult && ascensionTier > 0
            ? GrowthCatalog.tierName(ascensionTier)
            : null;
    final levelLabel =
        'LV.${level.toString().padLeft(2, '0')} · ${GrowthCatalog.evolutionPathLabel(stage, evolutionPath)}';

    return Semantics(
      button: true,
      label: '成长档案 $levelLabel 经验 $expInLevel / 100',
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: maxWidth),
          child: FrostedSurface(
            borderRadius: 24,
            padding: const EdgeInsets.fromLTRB(9, 8, 8, 8),
            opacity: 0.74,
            blur: 14,
            child: Row(
              children: [
                LevelCrestBadge(
                  stage: stage,
                  evolutionPath: evolutionPath,
                  ascensionTier: ascensionTier,
                  size: 28,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              levelLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -0.1,
                                height: 1.1,
                                color: DirectionATokens.graphiteInk,
                              ),
                            ),
                          ),
                          if (tierLabel != null) ...[
                            const SizedBox(width: 5),
                            _TierTag(label: tierLabel),
                          ],
                        ],
                      ),
                      const SizedBox(height: 5),
                      Row(
                        children: [
                          Expanded(
                            child: _ExpProgressBar(
                              progress: expInLevel / 100.0,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '$expInLevel/100',
                            key: const ValueKey('growth_level_exp_text'),
                            style: const TextStyle(
                              fontSize: 9.5,
                              height: 1.0,
                              fontFeatures: [FontFeature.tabularFigures()],
                              color: DirectionATokens.mutedStone,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 2),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 16,
                  color: DirectionATokens.mutedStone.withValues(alpha: 0.75),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 阶位字标：暖琥珀浅底 + 暖琥珀字
class _TierTag extends StatelessWidget {
  const _TierTag({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: DirectionATokens.warmAmberSoft,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: const TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w600,
          height: 1.1,
          color: DirectionATokens.warmAmber,
        ),
      ),
    );
  }
}

/// 3.5dp 极细经验进度：底轨暖雾灰，填充暖琥珀并平滑过渡
class _ExpProgressBar extends StatelessWidget {
  const _ExpProgressBar({required this.progress});

  final double progress;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      key: const ValueKey('growth_level_exp_bar'),
      borderRadius: BorderRadius.circular(99),
      child: SizedBox(
        height: LivingRoomLevelStrip.barHeight,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: DirectionATokens.warmMist),
            TweenAnimationBuilder<double>(
              tween: Tween<double>(
                begin: 0,
                end: progress.clamp(0.0, 1.0),
              ),
              duration: const Duration(milliseconds: 520),
              curve: Curves.easeOutCubic,
              builder: (context, value, _) => Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: value,
                  heightFactor: 1,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          DirectionATokens.warmAmber.withValues(alpha: 0.78),
                          DirectionATokens.warmAmber,
                        ],
                      ),
                    ),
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
