import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/direction_a_theme.dart';
import '../combo_badge_overlay.dart';
import '../pet_roam_motion.dart';
import 'pet_stage_models.dart';

/// 并发飘字微浮标的数据项（由 PetStageView 控制生命周期与 AnimationController 释放）
class PetStageFloatingCaptionEntry {
  PetStageFloatingCaptionEntry({
    required this.id,
    required this.text,
    required this.kind,
    required this.laneOffsetX,
    required this.driftX,
    required this.controller,
  });

  final int id;
  final String text;
  final PetFxKind kind;
  final double laneOffsetX;
  final double driftX;
  final AnimationController controller;
}

/// 并发弧线弹性数值与动作微浮标（脱离呼吸循环，独立动画）
class PetStageFloatingCaptionBubble extends StatelessWidget {
  const PetStageFloatingCaptionBubble({
    super.key,
    required this.entry,
    required this.stageSize,
    required this.isDarkCanvas,
  });

  final PetStageFloatingCaptionEntry entry;
  final double stageSize;
  final bool isDarkCanvas;

  @override
  Widget build(BuildContext context) {
    final accentColor = switch (entry.kind) {
      PetFxKind.clean => DirectionATokens.mutedStone,
      PetFxKind.highRiskAlert => DirectionATokens.dangerCrimson,
      _ => DirectionATokens.warmAmber,
    };
    // 静态胶囊提为 AnimatedBuilder.child，避免飘字动画期间每帧重建 BoxDecoration 与 Text
    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: isDarkCanvas
            ? const Color(0xFF1F1D1B).withValues(alpha: 0.86)
            : Colors.white.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(
          color: accentColor.withValues(alpha: 0.22),
          width: 0.8,
        ),
        boxShadow: isDarkCanvas ? null : DirectionATokens.softCardShadow,
      ),
      child: Text(
        entry.text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
          color: accentColor,
        ),
      ),
    );

    return AnimatedBuilder(
      animation: entry.controller,
      child: pill,
      builder: (context, cachedPill) {
        final t = entry.controller.value;
        // 0%~22% 弹性弹出，22%~68% 舒缓上浮，68%~100% 柔和消散
        final fadeIn = (t / 0.18).clamp(0.0, 1.0);
        final fadeOut = t < 0.65 ? 1.0 : ((1.0 - t) / 0.35).clamp(0.0, 1.0);
        final opacity = (fadeIn * fadeOut).clamp(0.0, 1.0);

        final scale = t < 0.22
            ? 0.72 + 0.34 * Curves.easeOutBack.transform(t / 0.22)
            : 1.06 - 0.06 * ((t - 0.22) / 0.78).clamp(0.0, 1.0);

        final rise = Curves.easeOutCubic.transform(t) * 38.0;
        final arcX =
            entry.laneOffsetX +
            math.sin(t * math.pi) * entry.driftX * 0.75 +
            entry.driftX * 0.25 * t;

        return Positioned(
          top: stageSize * 0.04 - rise,
          child: IgnorePointer(
            child: Transform.translate(
              offset: Offset(arcX, 0),
              child: Opacity(
                opacity: opacity,
                child: Transform.scale(scale: scale, child: cachedPill),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 方向 A 克制暖光微粒与光环特效绘制器（喂食/清洁/治愈/掉币/升级/警戒/同步/换装）
class PetStageDirectionAFxPainter extends CustomPainter {
  PetStageDirectionAFxPainter({
    required this.kind,
    required this.progress,
    required this.originNorm,
    required this.isDarkCanvas,
    this.comboBurst = 0,
  });

  final PetFxKind kind;
  final double progress;
  final Offset originNorm;
  final bool isDarkCanvas;

  /// 连击庆祝层级：0 普通 / 2 小跳 / 3 暖金微尘 / 4 环状光波 / 5 满格双层窑光
  final int comboBurst;

  @override
  void paint(Canvas canvas, Size size) {
    final eased = Curves.easeOutCubic.transform(progress);
    final fade = (1.0 - progress).clamp(0.0, 1.0);
    final center = Offset(size.width / 2, size.height / 2);

    switch (kind) {
      case PetFxKind.tap:
      case PetFxKind.comboTap:
        final origin = Offset(
          size.width * originNorm.dx,
          size.height * originNorm.dy,
        );
        // 双层细圆暖琥珀涟漪
        final ringPaint = Paint()
          ..color = DirectionATokens.warmAmber.withValues(alpha: fade * 0.42)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5;
        canvas.drawCircle(origin, 14 + eased * 44, ringPaint);
        if (kind == PetFxKind.comboTap) {
          canvas.drawCircle(
            center,
            size.width * (0.28 + eased * 0.24),
            Paint()
              ..color = DirectionATokens.warmAmber.withValues(
                alpha: fade * 0.28,
              )
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.2,
          );
        }
        // T4 起追加环状暖光波，T5 再叠一层象牙柔光，形成满格窑光
        if (comboBurst >= 4) {
          canvas.drawCircle(
            center,
            size.width * (0.18 + eased * 0.34),
            Paint()
              ..color = const Color(0xFFF3C38E).withValues(alpha: fade * 0.36)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.6,
          );
        }
        if (comboBurst >= 5) {
          canvas.drawCircle(
            center,
            size.width * (0.30 + eased * 0.30),
            Paint()
              ..color = Colors.white.withValues(alpha: fade * 0.22)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.0,
          );
        }
        // 上浮暖光微尘
        final count = kind == PetFxKind.comboTap ? 6 : 4;
        for (var i = 0; i < count; i++) {
          final angle = -math.pi / 2 + (i - (count - 1) / 2) * 0.52;
          final dist = 22 + eased * (kind == PetFxKind.comboTap ? 66 : 46);
          final pos = Offset(
            origin.dx + math.cos(angle) * dist * 0.72,
            origin.dy + math.sin(angle) * dist - eased * 12,
          );
          final radius =
              (kind == PetFxKind.comboTap ? 3.2 : 2.5) * (1 - progress * 0.5);
          canvas.drawCircle(
            pos,
            radius,
            Paint()
              ..color =
                  (i.isEven
                          ? DirectionATokens.warmAmber
                          : const Color(0xFFF3C38E))
                      .withValues(alpha: fade * 0.8),
          );
        }

      case PetFxKind.feed:
        // 暖光微粒向主体汇聚（满足感）
        for (var i = 0; i < 6; i++) {
          final angle = i * (math.pi * 2 / 6) + 0.3;
          final dist = (1.0 - eased) * (size.width * 0.38);
          final pos =
              center + Offset(math.cos(angle) * dist, math.sin(angle) * dist);
          canvas.drawCircle(
            pos,
            3.0 * (1 - progress * 0.35),
            Paint()
              ..color = DirectionATokens.warmAmber.withValues(
                alpha: fade * 0.85,
              ),
          );
        }
        canvas.drawCircle(
          center,
          size.width * (0.26 + eased * 0.16),
          Paint()
            ..color = const Color(0xFFF7BE82).withValues(alpha: fade * 0.26)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0,
        );

      case PetFxKind.clean:
        // 三颗极简象牙白星芒闪耀
        const offsets = [
          Offset(-0.24, -0.22),
          Offset(0.28, -0.14),
          Offset(-0.18, 0.24),
        ];
        for (var i = 0; i < offsets.length; i++) {
          final pos = Offset(
            center.dx + offsets[i].dx * size.width,
            center.dy + offsets[i].dy * size.height - eased * 12,
          );
          final r = (8.0 + i * 2.0) * math.sin(progress * math.pi);
          if (r > 0.5) {
            _drawMinimalStar(
              canvas,
              pos,
              r,
              (isDarkCanvas ? Colors.white : const Color(0xFFD97736))
                  .withValues(alpha: fade * 0.85),
            );
          }
        }

      case PetFxKind.heal:
        // 自下而上扫过的温润治愈光环
        final y = size.height * (0.76 - eased * 0.56);
        final rect = Rect.fromCenter(
          center: Offset(center.dx, y),
          width: size.width * 0.62,
          height: 18,
        );
        canvas.drawOval(
          rect,
          Paint()
            ..color = const Color(0xFFF5C78E).withValues(alpha: fade * 0.65)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.2,
        );

      case PetFxKind.coinReward:
        // 抛物线轻盈跃起并沿纵轴翻转闪耀的迷你暖琥珀釉币（呼应专属釉币造型）
        const coins = 5;
        for (var i = 0; i < coins; i++) {
          final spread = (i - (coins - 1) / 2) * 20.0;
          final x = center.dx + spread * (0.58 + eased);
          final y = center.dy - 12 - eased * 94 + math.pow(progress, 2) * 30;
          final spinScale =
              (0.32 + 0.68 * math.cos(progress * math.pi * 2.2 + i * 0.9).abs())
                  .clamp(0.32, 1.0);
          final r = 5.4 * (1.0 - progress * 0.22);
          final rect = Rect.fromCenter(
            center: Offset(x, y),
            width: r * 2 * spinScale,
            height: r * 2,
          );
          canvas.drawOval(
            rect,
            Paint()
              ..shader = LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  const Color(0xFFFBE0B4).withValues(alpha: fade * 0.96),
                  DirectionATokens.warmAmber.withValues(alpha: fade * 0.95),
                  const Color(0xFFB3571E).withValues(alpha: fade * 0.92),
                ],
              ).createShader(rect),
          );
          canvas.drawOval(
            rect.deflate(1.3),
            Paint()
              ..color = const Color(0xFFFFF8EC).withValues(alpha: fade * 0.62)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 0.8,
          );
        }

      case PetFxKind.levelUp:
        // 抛物线轻盈跃起的暖琥珀光点
        const dots = 8;
        for (var i = 0; i < dots; i++) {
          final spread = (i - (dots - 1) / 2) * 18.0;
          final x = center.dx + spread * (0.6 + eased);
          final y = center.dy - 10 - eased * 92 + math.pow(progress, 2) * 28;
          canvas.drawCircle(
            Offset(x, y),
            3.8,
            Paint()
              ..color = DirectionATokens.warmAmber.withValues(
                alpha: fade * 0.9,
              ),
          );
        }

      case PetFxKind.alert:
      case PetFxKind.highRiskAlert:
        // 通知 / 待拍板到达：自舞台向外扩散的克制双圈提醒声波（高危用克制朱红）
        final ringColor = kind == PetFxKind.highRiskAlert
            ? DirectionATokens.dangerCrimson
            : DirectionATokens.warmAmber;
        canvas.drawCircle(
          center,
          size.width * (0.24 + eased * 0.28),
          Paint()
            ..color = ringColor.withValues(alpha: fade * 0.44)
            ..style = PaintingStyle.stroke
            ..strokeWidth = kind == PetFxKind.highRiskAlert ? 2.0 : 1.6,
        );
        if (progress > 0.14) {
          final secondP = ((progress - 0.14) / 0.86).clamp(0.0, 1.0);
          final secondEase = Curves.easeOutCubic.transform(secondP);
          canvas.drawCircle(
            center,
            size.width * (0.20 + secondEase * 0.34),
            Paint()
              ..color = ringColor.withValues(
                alpha: (1.0 - secondP) * 0.28,
              )
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.2,
          );
        }

      case PetFxKind.syncPulse:
        // 双端连线 / 背屏动作回流：温润同心光晕与三点联动微尘
        canvas.drawCircle(
          center,
          size.width * (0.22 + eased * 0.30),
          Paint()
            ..color = DirectionATokens.warmAmber.withValues(alpha: fade * 0.36)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
        for (var i = 0; i < 3; i++) {
          final angle = -math.pi / 2 + (i - 1) * 0.65;
          final dist = size.width * (0.24 + eased * 0.20);
          canvas.drawCircle(
            center + Offset(math.cos(angle) * dist, math.sin(angle) * dist),
            2.6 * (1.0 - progress * 0.45),
            Paint()
              ..color = DirectionATokens.warmAmber.withValues(
                alpha: fade * 0.78,
              ),
          );
        }

      case PetFxKind.dressUp:
        // 换装亮眼反馈：香槟金与暖琥珀四角星芒环绕升起
        canvas.drawCircle(
          center,
          size.width * (0.26 + eased * 0.24),
          Paint()
            ..color = const Color(0xFFF3C38E).withValues(alpha: fade * 0.48)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6,
        );
        const dressOffsets = [
          Offset(-0.30, -0.26),
          Offset(0.32, -0.22),
          Offset(-0.26, 0.24),
          Offset(0.28, 0.20),
          Offset(0.0, -0.36),
        ];
        for (var i = 0; i < dressOffsets.length; i++) {
          final pos = Offset(
            center.dx + dressOffsets[i].dx * size.width * (0.85 + eased * 0.28),
            center.dy + dressOffsets[i].dy * size.height - eased * 14,
          );
          final r = (6.5 + (i % 2) * 2.5) * math.sin(progress * math.pi);
          if (r > 0.5) {
            _drawMinimalStar(
              canvas,
              pos,
              r,
              (i.isEven ? DirectionATokens.warmAmber : const Color(0xFFF3C38E))
                  .withValues(alpha: fade * 0.92),
            );
          }
        }
    }
  }

  void _drawMinimalStar(Canvas canvas, Offset c, double r, Color color) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(c.dx - r, c.dy), Offset(c.dx + r, c.dy), paint);
    canvas.drawLine(Offset(c.dx, c.dy - r), Offset(c.dx, c.dy + r), paint);
  }

  @override
  bool shouldRepaint(covariant PetStageDirectionAFxPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.kind != kind ||
        oldDelegate.comboBurst != comboBurst;
  }
}

/// 并发点击冲击波、暖金火花与极简四角星芒绘制器（随连击档位 T1 → T5 逐级强化）
class PetStageTapBurstPainter extends CustomPainter {
  PetStageTapBurstPainter({
    required this.progress,
    required this.originNorm,
    required this.tierIndex,
    required this.seed,
    required this.isDarkCanvas,
  });

  final double progress;
  final Offset originNorm;
  final int tierIndex;
  final int seed;
  final bool isDarkCanvas;

  @override
  void paint(Canvas canvas, Size size) {
    final eased = Curves.easeOutCubic.transform(progress);
    final fade = (1.0 - progress).clamp(0.0, 1.0);
    final origin = Offset(
      size.width * originNorm.dx,
      size.height * originNorm.dy,
    );
    final tier =
        ComboTier.values[tierIndex.clamp(0, ComboTier.values.length - 1)];
    final palette = comboPaletteFor(tier);

    // 1. 触点主冲击环（随连击档位切换窑火色相并增强线宽与半径）
    final maxRingRadius = 48.0 + tierIndex * 14.0;
    canvas.drawCircle(
      origin,
      12.0 + eased * maxRingRadius,
      Paint()
        ..color = palette.primary.withValues(
          alpha: fade * (0.50 + tierIndex * 0.08).clamp(0.0, 0.86),
        )
        ..style = PaintingStyle.stroke
        ..strokeWidth = (1.8 + tierIndex * 0.35) * (1.0 - progress * 0.45),
    );

    // 2. T3 起追加外圈副色扩散波纹
    if (tierIndex >= 2) {
      canvas.drawCircle(
        origin,
        20.0 + eased * (maxRingRadius + 24.0),
        Paint()
          ..color = palette.secondary.withValues(alpha: fade * 0.48)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }

    // 3. 放射状双色火花与四角星芒（粒子色板随档位同步变化）
    final count = 5 + tierIndex * 2;
    final phaseOffset = (seed % 7) * 0.43;
    for (var i = 0; i < count; i++) {
      final angle = phaseOffset + (math.pi * 2 * i) / count;
      final speedScale = 0.78 + ((i * 37 + seed * 13) % 10) * 0.055;
      final dist = (18.0 + eased * (56.0 + tierIndex * 14.0)) * speedScale;
      final pos = Offset(
        origin.dx + math.cos(angle) * dist,
        origin.dy + math.sin(angle) * dist - eased * 10.0,
      );
      final baseColor = palette.iridescent
          ? palette.gradientColors[(i + seed) %
              (palette.gradientColors.length - 1)]
          : (i.isEven ? palette.sparkPrimary : palette.sparkSecondary);
      final color = baseColor.withValues(alpha: fade * 0.94);

      // T2 起混入极简四角星芒，高连击质感更通透锐利
      if (tierIndex >= 1 && i % 3 == 0) {
        final r = (4.2 + tierIndex * 0.7) * (1.0 - progress * 0.45);
        final starPaint = Paint()
          ..color = color
          ..strokeWidth = 1.6
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(
          Offset(pos.dx - r, pos.dy),
          Offset(pos.dx + r, pos.dy),
          starPaint,
        );
        canvas.drawLine(
          Offset(pos.dx, pos.dy - r),
          Offset(pos.dx, pos.dy + r),
          starPaint,
        );
      } else {
        final radius = (2.6 + tierIndex * 0.4) * (1.0 - progress * 0.5);
        canvas.drawCircle(pos, radius, Paint()..color = color);
      }
    }
  }

  @override
  bool shouldRepaint(covariant PetStageTapBurstPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.tierIndex != tierIndex;
  }
}

/// 方向 A 极简微情绪符号层（仅用暖琥珀 / 香槟金 / 暖石色，零杂乱贴纸感）
class PetStageReactionEmotePainter extends CustomPainter {
  const PetStageReactionEmotePainter({
    required this.reaction,
    required this.progress,
    required this.isDarkCanvas,
    this.wanderDirSign = 1.0,
  });

  final PetReactionKind reaction;
  final double progress;
  final bool isDarkCanvas;
  final double wanderDirSign;

  static bool supports(PetReactionKind kind) => switch (kind) {
    PetReactionKind.doze ||
    PetReactionKind.hum ||
    PetReactionKind.ponder ||
    PetReactionKind.sneeze ||
    PetReactionKind.flutter ||
    PetReactionKind.nuzzle ||
    PetReactionKind.yawn ||
    PetReactionKind.wander ||
    PetReactionKind.twirl => true,
    _ => false,
  };

  @override
  void paint(Canvas canvas, Size size) {
    final fade = math.sin(progress * math.pi).clamp(0.0, 1.0);
    if (fade <= 0.01) return;
    final unit = size.width / 220.0;
    final stoneColor = isDarkCanvas
        ? const Color(0xFFE7DFD4)
        : DirectionATokens.mutedStone;

    switch (reaction) {
      case PetReactionKind.doze:
        // 0 ~ 0.72 轻柔飘出两枚极简 z / Z，惊醒瞬间消散
        if (progress >= 0.76) return;
        final sleepP = (progress / 0.72).clamp(0.0, 1.0);
        final sleepAlpha = math.sin(sleepP * math.pi) * 0.78;
        _drawMinimalZ(
          canvas,
          Offset(
            size.width * 0.67 + sleepP * 10 * unit,
            size.height * 0.30 - sleepP * 24 * unit,
          ),
          7.0 * unit,
          stoneColor.withValues(alpha: sleepAlpha),
          1.7 * unit,
        );
        if (sleepP > 0.25) {
          final p2 = ((sleepP - 0.25) / 0.75).clamp(0.0, 1.0);
          _drawMinimalZ(
            canvas,
            Offset(
              size.width * 0.74 + p2 * 12 * unit,
              size.height * 0.24 - p2 * 22 * unit,
            ),
            9.2 * unit,
            DirectionATokens.warmAmber.withValues(
              alpha: math.sin(p2 * math.pi) * 0.72,
            ),
            1.9 * unit,
          );
        }

      case PetReactionKind.hum:
        // 两枚极简暖琥珀八分音符随律动轻盈上浮
        for (var i = 0; i < 2; i++) {
          final localP = ((progress - i * 0.22) / 0.78).clamp(0.0, 1.0);
          if (localP <= 0 || localP >= 1) continue;
          final noteFade = math.sin(localP * math.pi) * 0.88;
          final baseX = size.width * (i == 0 ? 0.26 : 0.74);
          final swayX = math.sin(localP * math.pi * 2.5) * 7.0 * unit;
          final y = size.height * (0.34 - localP * 0.20);
          _drawMinimalNote(
            canvas,
            Offset(baseX + swayX, y),
            (i == 0 ? 7.5 : 6.4) * unit,
            (i == 0 ? DirectionATokens.warmAmber : const Color(0xFFE69D5E))
                .withValues(alpha: noteFade),
          );
        }

      case PetReactionKind.ponder:
        // 右上方三枚克制暖琥珀小圆点依次亮起
        for (var i = 0; i < 3; i++) {
          final delay = i * 0.14;
          final p = ((progress - delay) / (1.0 - delay)).clamp(0.0, 1.0);
          if (p <= 0) continue;
          final dotAlpha = math.sin(p * math.pi) * 0.82;
          final r = (2.1 + i * 0.7) * unit;
          final center = Offset(
            size.width * (0.66 + i * 0.052),
            size.height * (0.28 - i * 0.042) - math.sin(p * math.pi) * 4 * unit,
          );
          canvas.drawCircle(
            center,
            r,
            Paint()
              ..color =
                  (i == 2 ? DirectionATokens.warmAmber : stoneColor).withValues(
                    alpha: dotAlpha,
                  ),
          );
        }

      case PetReactionKind.sneeze:
        // 0.44 喷嚏爆发瞬间向右前方吐出三道极细气流弧
        if (progress < 0.42 || progress > 0.90) return;
        final p = ((progress - 0.42) / 0.48).clamp(0.0, 1.0);
        final alpha = (1.0 - p) * 0.80;
        final paint = Paint()
          ..color = stoneColor.withValues(alpha: alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8 * unit
          ..strokeCap = StrokeCap.round;
        final origin = Offset(size.width * 0.64, size.height * 0.48);
        for (var i = -1; i <= 1; i++) {
          final angle = i * 0.34;
          final startDist = (6 + p * 12) * unit;
          final endDist = (16 + p * 26) * unit;
          canvas.drawLine(
            origin + Offset(math.cos(angle) * startDist, math.sin(angle) * startDist),
            origin + Offset(math.cos(angle) * endDist, math.sin(angle) * endDist),
            paint,
          );
        }

      case PetReactionKind.flutter:
        // 悬空期脚下两道柔和风纹细弧
        if (progress < 0.18 || progress > 0.92) return;
        final p = ((progress - 0.18) / 0.74).clamp(0.0, 1.0);
        final alpha = math.sin(p * math.pi) * 0.56;
        final paint = Paint()
          ..color = DirectionATokens.warmAmber.withValues(alpha: alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6 * unit
          ..strokeCap = StrokeCap.round;
        for (var i = 0; i < 2; i++) {
          final w = (46 + i * 20 + math.sin(p * math.pi * 6) * 5) * unit;
          final y = size.height * (0.78 + i * 0.055);
          canvas.drawArc(
            Rect.fromCenter(center: Offset(size.width * 0.5, y), width: w, height: 12 * unit),
            0.18,
            math.pi - 0.36,
            false,
            paint,
          );
        }

      case PetReactionKind.nuzzle:
        // 两枚极简暖琥珀微心轻飘
        for (var i = 0; i < 2; i++) {
          final p = ((progress - i * 0.24) / 0.76).clamp(0.0, 1.0);
          if (p <= 0 || p >= 1) continue;
          final a = math.sin(p * math.pi) * 0.85;
          final c = Offset(
            size.width * (i == 0 ? 0.30 : 0.70) + (i == 0 ? -1 : 1) * p * 8 * unit,
            size.height * 0.30 - p * 22 * unit,
          );
          _drawMinimalHeart(
            canvas,
            c,
            (i == 0 ? 6.2 : 5.2) * unit,
            DirectionATokens.warmAmber.withValues(alpha: a),
          );
        }

      case PetReactionKind.yawn:
        // 柔和上浮的两道温润细气泡环
        final ringCenter = Offset(
          size.width * 0.58,
          size.height * (0.36 - progress * 0.14),
        );
        canvas.drawCircle(
          ringCenter,
          (4.5 + progress * 4.5) * unit,
          Paint()
            ..color = stoneColor.withValues(alpha: fade * 0.45)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5 * unit,
        );

      case PetReactionKind.wander:
        // 原地五段式小踱步：每步落地脚底泛起极克制触地轻尘，侧边停顿亮起一粒暖金好奇微星
        final wf = PetWanderReactionEvaluator.evaluate(
          progress,
          dirSign: wanderDirSign,
        );
        final footY = size.height * 0.79;
        final footX = size.width * 0.5 + wf.stepOriginX;
        if (wf.stepImpact > 0.01 && wf.stepImpact < 1.0) {
          final p = wf.stepImpact;
          final eased = Curves.easeOutCubic.transform(p);
          final dustFade = (1.0 - p).clamp(0.0, 1.0);
          canvas.drawOval(
            Rect.fromCenter(
              center: Offset(footX, footY + 1.5 * unit),
              width: (30.0 + eased * 28.0) * unit,
              height: (7.5 + eased * 7.5) * unit,
            ),
            Paint()
              ..color = DirectionATokens.warmAmber.withValues(
                alpha: dustFade * 0.34,
              )
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.3 * unit,
          );
          for (var i = 0; i < 2; i++) {
            final px =
                footX -
                wf.facingSign * (12.0 + eased * (18.0 + i * 8.0)) * unit;
            final py = footY - math.sin(p * math.pi) * (5.5 + i * 3.0) * unit;
            canvas.drawCircle(
              Offset(px, py),
              (1.9 * (1.0 - p * 0.5)) * unit,
              Paint()
                ..color = (i == 0 ? const Color(0xFFF3C38E) : stoneColor)
                    .withValues(alpha: dustFade * 0.54),
            );
          }
        }
        if (wf.isPausing) {
          final starAlpha = math.sin(wf.pauseProgress * math.pi) * 0.72;
          final starCenter = Offset(
            size.width * 0.5 + wf.dx + wf.facingSign * 36.0 * unit,
            size.height * 0.30 - math.sin(wf.pauseProgress * math.pi) * 4.0 * unit,
          );
          final r = 3.6 * unit;
          final starPaint = Paint()
            ..color = DirectionATokens.warmAmber.withValues(alpha: starAlpha)
            ..strokeWidth = 1.4 * unit
            ..strokeCap = StrokeCap.round;
          canvas.drawLine(
            Offset(starCenter.dx - r, starCenter.dy),
            Offset(starCenter.dx + r, starCenter.dy),
            starPaint,
          );
          canvas.drawLine(
            Offset(starCenter.dx, starCenter.dy - r),
            Offset(starCenter.dx, starCenter.dy + r),
            starPaint,
          );
        }

      case PetReactionKind.twirl:
        // 转圈香槟金细光轨
        canvas.drawArc(
          Rect.fromCenter(
            center: Offset(size.width * 0.5, size.height * 0.52),
            width: size.width * 0.74,
            height: size.height * 0.30,
          ),
          progress * math.pi * 2,
          math.pi * 0.85,
          false,
          Paint()
            ..color = const Color(0xFFF3C38E).withValues(alpha: fade * 0.72)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.8 * unit
            ..strokeCap = StrokeCap.round,
        );

      default:
        break;
    }
  }

  void _drawMinimalZ(
    Canvas canvas,
    Offset center,
    double size,
    Color color,
    double strokeWidth,
  ) {
    final half = size * 0.5;
    final path = Path()
      ..moveTo(center.dx - half, center.dy - half)
      ..lineTo(center.dx + half, center.dy - half)
      ..lineTo(center.dx - half, center.dy + half)
      ..lineTo(center.dx + half, center.dy + half);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  void _drawMinimalNote(
    Canvas canvas,
    Offset headCenter,
    double r,
    Color color,
  ) {
    canvas.drawOval(
      Rect.fromCenter(center: headCenter, width: r * 1.15, height: r * 0.85),
      Paint()..color = color,
    );
    final stemTop = Offset(headCenter.dx + r * 0.48, headCenter.dy - r * 2.1);
    final stemPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = (r * 0.24).clamp(1.3, 2.2)
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(headCenter.dx + r * 0.48, headCenter.dy),
      stemTop,
      stemPaint,
    );
    final flag = Path()
      ..moveTo(stemTop.dx, stemTop.dy)
      ..quadraticBezierTo(
        stemTop.dx + r * 1.1,
        stemTop.dy + r * 0.3,
        stemTop.dx + r * 0.75,
        stemTop.dy + r * 1.05,
      );
    canvas.drawPath(flag, stemPaint);
  }

  void _drawMinimalHeart(Canvas canvas, Offset c, double s, Color color) {
    final path = Path()
      ..moveTo(c.dx, c.dy + s * 0.62)
      ..cubicTo(
        c.dx - s * 1.0,
        c.dy - s * 0.08,
        c.dx - s * 0.86,
        c.dy - s * 1.05,
        c.dx,
        c.dy - s * 0.36,
      )
      ..cubicTo(
        c.dx + s * 0.86,
        c.dy - s * 1.05,
        c.dx + s * 1.0,
        c.dy - s * 0.08,
        c.dx,
        c.dy + s * 0.62,
      )
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant PetStageReactionEmotePainter oldDelegate) =>
      oldDelegate.reaction != reaction ||
      oldDelegate.progress != progress ||
      oldDelegate.isDarkCanvas != isDarkCanvas ||
      oldDelegate.wanderDirSign != wanderDirSign;
}
