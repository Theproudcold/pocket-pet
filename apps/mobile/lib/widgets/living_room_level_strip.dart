import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../engine/pet_engine.dart';
import '../protocol/growth_catalog.dart';
import '../protocol/models.dart';
import '../theme/direction_a_theme.dart';
import 'frosted_surface.dart';
import 'level_crest_badge.dart';

/// 客厅等级条（成长胶囊卡）
///
/// 左侧窑印徽标、中间等级 / 窑变文案与极细分段经验进度、右侧轻量箭头，
/// 整体为通透瓷白毛玻璃，最大宽度 272dp，不抢占主角留白。
/// 当经验增长、升级或收到成就联动脉冲时，自动触发一次性窑印微弹 + 暖琥珀瓷釉扫光。
class LivingRoomLevelStrip extends StatefulWidget {
  const LivingRoomLevelStrip({
    super.key,
    required this.level,
    required this.exp,
    required this.stage,
    required this.evolutionPath,
    required this.ascensionTier,
    required this.onTap,
    this.expMultiplierPercent = 100,
    this.pulseSeq = 0,
    this.isLevelUpPulse = false,
  });

  static const double maxWidth = 272;
  static const double barHeight = 3.5;

  final int level;
  final int exp;
  final PetStage stage;
  final int evolutionPath;
  final int ascensionTier;
  final VoidCallback onTap;

  /// 当前宠物状态对应的温润元气经验倍率百分比（125 / 100 / 85 / 50）
  final int expMultiplierPercent;

  /// 外部事件联动脉冲序号（例如成就解锁 / 拍板奖励），变化时触发一次柔和呼应
  final int pulseSeq;
  final bool isLevelUpPulse;

  @override
  State<LivingRoomLevelStrip> createState() => _LivingRoomLevelStripState();
}

class _LivingRoomLevelStripState extends State<LivingRoomLevelStrip>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  bool _celebrationBoost = false;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
  }

  @override
  void didUpdateWidget(covariant LivingRoomLevelStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    final leveledUp = widget.level > oldWidget.level;
    final expIncreased = widget.exp > oldWidget.exp;
    final externalPulsed = widget.pulseSeq != oldWidget.pulseSeq;
    if (leveledUp || expIncreased || externalPulsed) {
      _celebrationBoost = leveledUp || widget.isLevelUpPulse;
      _pulseController.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final prog = resolveProgression(widget.exp);
    final expInLevel = prog.levelExp;
    final nextLevelExp = prog.nextLevelExp;
    final expProgress =
        nextLevelExp > 0 ? (expInLevel / nextLevelExp).clamp(0.0, 1.0) : 1.0;
    final tierLabel =
        widget.stage == PetStage.adult && widget.ascensionTier > 0
            ? GrowthCatalog.tierName(widget.ascensionTier)
            : null;
    final levelLabel =
        'LV.${widget.level.toString().padLeft(2, '0')} · ${GrowthCatalog.evolutionPathLabel(widget.stage, widget.evolutionPath)}';
    final multLabel = switch (widget.expMultiplierPercent) {
      >= 125 => '×1.25',
      <= 50 => '×0.5',
      < 100 => '×0.85',
      _ => null,
    };

    return Semantics(
      button: true,
      label: '成长档案 $levelLabel 经验 $expInLevel / $nextLevelExp',
      child: GestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: LivingRoomLevelStrip.maxWidth,
          ),
          child: AnimatedBuilder(
            animation: _pulseController,
            builder: (context, _) {
              final t = _pulseController.value;
              final active = t > 0 && t < 1;
              final wave = active ? math.sin(t * math.pi) : 0.0;
              final capsuleScale =
                  1.0 + wave * (_celebrationBoost ? 0.032 : 0.018);
              final crestScale =
                  1.0 + wave * (_celebrationBoost ? 0.16 : 0.10);

              return Transform.scale(
                scale: capsuleScale,
                child: FrostedSurface(
                  borderRadius: 24,
                  padding: EdgeInsets.zero,
                  opacity: 0.74,
                  blur: 14,
                  child: Stack(
                    children: [
                      if (active)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment(-1.5 + t * 3.0, -0.3),
                                  end: Alignment(-0.7 + t * 3.0, 0.3),
                                  colors: [
                                    Colors.transparent,
                                    DirectionATokens.warmAmber.withValues(
                                      alpha:
                                          (1.0 - t) *
                                          (_celebrationBoost ? 0.22 : 0.13),
                                    ),
                                    Colors.transparent,
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(9, 8, 8, 8),
                        child: Row(
                          children: [
                            Transform.scale(
                              scale: crestScale,
                              child: LevelCrestBadge(
                                stage: widget.stage,
                                evolutionPath: widget.evolutionPath,
                                ascensionTier: widget.ascensionTier,
                                size: 30,
                              ),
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
                                          progress: expProgress,
                                          glowFactor: wave,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        '$expInLevel/$nextLevelExp',
                                        key: const ValueKey(
                                          'growth_level_exp_text',
                                        ),
                                        style: TextStyle(
                                          fontSize: 9.5,
                                          height: 1.0,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                          fontWeight: active
                                              ? FontWeight.w600
                                              : FontWeight.w400,
                                          color: Color.lerp(
                                            DirectionATokens.mutedStone,
                                            DirectionATokens.warmAmber,
                                            wave * 0.75,
                                          ),
                                        ),
                                      ),
                                      if (multLabel != null) ...[
                                        const SizedBox(width: 4),
                                        Text(
                                          multLabel,
                                          key: const ValueKey(
                                            'growth_level_vitality_tag',
                                          ),
                                          style: TextStyle(
                                            fontSize: 8.5,
                                            height: 1.0,
                                            fontWeight: FontWeight.w600,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                            color: widget.expMultiplierPercent >= 125
                                                ? DirectionATokens.warmAmber
                                                : (widget.expMultiplierPercent <= 50
                                                    ? DirectionATokens.dangerCrimson
                                                    : DirectionATokens.mutedStone),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 16,
                              color: DirectionATokens.mutedStone.withValues(
                                alpha: 0.75,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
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
  const _ExpProgressBar({
    required this.progress,
    this.glowFactor = 0.0,
  });

  final double progress;
  final double glowFactor;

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
                          Color.lerp(
                            DirectionATokens.warmAmber,
                            const Color(0xFFF3B375),
                            glowFactor * 0.6,
                          )!,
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
