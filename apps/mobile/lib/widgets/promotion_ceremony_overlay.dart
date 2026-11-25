import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../engine/promotion_events.dart';
import '../services/haptic_director.dart';
import '../theme/direction_a_theme.dart';
import 'frosted_surface.dart';

// 主屏分幕晋升演出（方向 A 温润极简）
// 聚韵震颤（0~0.6s）→ 破壳/窑变光波跃迁（0.6~1.2s）→ 陶瓷铭牌揭晓（1.2s 后）。
class PromotionCeremonyOverlay extends StatefulWidget {
  const PromotionCeremonyOverlay({
    super.key,
    required this.event,
    required this.petName,
    required this.onDismiss,
    required this.onOpenArchive,
  });

  final PetPromotionEvent event;
  final String petName;
  final VoidCallback onDismiss;
  final VoidCallback onOpenArchive;

  @override
  State<PromotionCeremonyOverlay> createState() =>
      _PromotionCeremonyOverlayState();
}

class _PromotionCeremonyOverlayState extends State<PromotionCeremonyOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _hapticPlayed = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    );
    _controller.addListener(_maybePlayBurstHaptic);
    _controller.forward();
  }

  void _maybePlayBurstHaptic() {
    // 光波跃迁瞬间（约 0.6s）触发一次四拍渐强触觉，仅一次
    if (!_hapticPlayed && _controller.value >= 0.26) {
      _hapticPlayed = true;
      HapticDirector.instance.play(PetHapticPattern.levelUp);
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_maybePlayBurstHaptic);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final event = widget.event;
    final isEggHatch = event.isStageChange && event.toStage.index == 1;

    return Positioned.fill(
      key: const ValueKey('promotion_ceremony_overlay'),
      child: Material(
        color: Colors.transparent,
        child: Stack(
          children: [
            // 柔瓷白幕布：保留底层舞台的呼吸感，不做突兀的纯黑遮罩
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0, -0.35),
                    radius: 1.15,
                    colors: [
                      DirectionATokens.canvasTop.withValues(alpha: 0.97),
                      DirectionATokens.canvasPorcelain.withValues(alpha: 0.985),
                      DirectionATokens.warmMist.withValues(alpha: 0.99),
                    ],
                    stops: const [0.0, 0.55, 1.0],
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _controller,
                  builder: (context, _) => CustomPaint(
                    painter: _CeremonyStagePainter(
                      progress: _controller.value,
                      isEggHatch: isEggHatch,
                      isReplay: event.isReplay,
                    ),
                  ),
                ),
              ),
            ),
            AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                final reveal = ((_controller.value - 0.45) / 0.55).clamp(0.0, 1.0);
                final eased = Curves.easeOutCubic.transform(reveal);
                return Positioned(
                  left: 20,
                  right: 20,
                  bottom: 24,
                  child: IgnorePointer(
                    ignoring: reveal < 0.9,
                    child: Opacity(
                      opacity: eased,
                      child: Transform.translate(
                        offset: Offset(0, 26 * (1 - eased)),
                        child: _CeremonyPlaque(
                          event: event,
                          petName: widget.petName,
                          onDismiss: widget.onDismiss,
                          onOpenArchive: widget.onOpenArchive,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _CeremonyPlaque extends StatelessWidget {
  const _CeremonyPlaque({
    required this.event,
    required this.petName,
    required this.onDismiss,
    required this.onOpenArchive,
  });

  final PetPromotionEvent event;
  final String petName;
  final VoidCallback onDismiss;
  final VoidCallback onOpenArchive;

  @override
  Widget build(BuildContext context) {
    final kindLabel = event.isReplay
        ? '重温晋升演出'
        : (event.isStageChange ? '阶段晋升' : '阶位晋升');
    return FrostedSurface(
      borderRadius: 28,
      opacity: 0.94,
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: const BoxDecoration(
                  color: DirectionATokens.warmAmber,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '$kindLabel · $petName',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.4,
                  color: DirectionATokens.mutedStone,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            event.headline,
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontSize: 22,
                ),
          ),
          const SizedBox(height: 8),
          Text(
            event.narration,
            style: const TextStyle(
              fontSize: 13,
              height: 1.55,
              color: DirectionATokens.charcoalSub,
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              for (final tag in event.abilityTags)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: DirectionATokens.warmAmberSoft,
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(
                      color: DirectionATokens.warmAmber.withValues(alpha: 0.22),
                    ),
                  ),
                  child: Text(
                    tag,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: DirectionATokens.warmAmber,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const ValueKey('promotion_archive_button'),
                  onPressed: onOpenArchive,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    side: const BorderSide(color: DirectionATokens.subtleLine),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                  child: const Text(
                    '成长档案',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: DirectionATokens.graphiteInk,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  key: const ValueKey('promotion_accept_button'),
                  onPressed: onDismiss,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    backgroundColor: DirectionATokens.graphiteInk,
                    foregroundColor: DirectionATokens.canvasPorcelain,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                  child: const Text(
                    '收下',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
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

// 分幕演出画布：聚韵震颤 → 破壳 / 窑变光波
class _CeremonyStagePainter extends CustomPainter {
  _CeremonyStagePainter({
    required this.progress,
    required this.isEggHatch,
    required this.isReplay,
  });

  final double progress;
  final bool isEggHatch;
  final bool isReplay;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.30);
    final unit = math.min(size.width, size.height) / 420;

    final gather = (progress / 0.25).clamp(0.0, 1.0);
    final burst = ((progress - 0.25) / 0.22).clamp(0.0, 1.0);
    final settle = ((progress - 0.42) / 0.58).clamp(0.0, 1.0);

    _paintAmbientHalo(canvas, center, unit, gather, settle);

    if (isEggHatch) {
      _paintEggCeremony(canvas, center, unit, gather, burst, settle);
    } else {
      _paintEvolutionWave(canvas, center, unit, gather, burst, settle);
    }
  }

  void _paintAmbientHalo(
    Canvas canvas,
    Offset center,
    double unit,
    double gather,
    double settle,
  ) {
    // 常态柔光 + 聚韵时向内收拢的暖琥珀微尘
    final glowRadius = (96 + math.sin(progress * math.pi) * 8) * unit;
    final glowRect = Rect.fromCircle(center: center, radius: glowRadius);
    canvas.drawCircle(
      center,
      glowRadius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            const Color(0xFFF7DFC2).withValues(alpha: 0.34 + gather * 0.18),
            DirectionATokens.warmAmber.withValues(alpha: 0.06),
            Colors.transparent,
          ],
          stops: const [0.0, 0.62, 1.0],
        ).createShader(glowRect),
    );

    final dustCount = 7;
    for (var i = 0; i < dustCount; i++) {
      final angle = i * (math.pi * 2 / dustCount) + progress * 1.6;
      final radius = (1.35 - gather * 0.75) * 92 * unit;
      final pos = center + Offset(math.cos(angle) * radius, math.sin(angle) * radius * 0.86);
      final alpha = (gather * 0.85 * (1 - settle * 0.6)).clamp(0.0, 0.85);
      canvas.drawCircle(
        pos,
        (1.8 - gather * 0.6) * unit,
        Paint()..color = DirectionATokens.warmAmber.withValues(alpha: alpha),
      );
    }
  }

  void _paintEvolutionWave(
    Canvas canvas,
    Offset center,
    double unit,
    double gather,
    double burst,
    double settle,
  ) {
    // 聚韵震颤：极轻的抖动外环
    if (burst <= 0) {
      final jitter = math.sin(progress * math.pi * 26) * 1.6 * unit * gather;
      canvas.drawCircle(
        center + Offset(jitter, 0),
        (62 + gather * 6) * unit,
        Paint()
          ..color = DirectionATokens.warmAmber.withValues(alpha: 0.20 + gather * 0.20)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4 * unit,
      );
      return;
    }

    // 破壳/窑变光波：三圈暖琥珀同心釉光扩散
    for (var ring = 0; ring < 3; ring++) {
      final local = ((burst - ring * 0.16) / 0.84).clamp(0.0, 1.0);
      if (local <= 0) continue;
      final eased = Curves.easeOutCubic.transform(local);
      final radius = (46 + eased * (108 + ring * 22)) * unit;
      final fade = (1 - local) * (0.62 - ring * 0.12);
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = DirectionATokens.warmAmber.withValues(alpha: fade.clamp(0.0, 1.0))
          ..style = PaintingStyle.stroke
          ..strokeWidth = (2.0 - ring * 0.4) * unit,
      );
    }

    // 弹性放大的柔光核
    final pop = Curves.elasticOut.transform(math.min(1, burst / 0.7));
    final coreRadius = (26 + pop * 34) * unit;
    final coreRect = Rect.fromCircle(center: center, radius: coreRadius);
    canvas.drawCircle(
      center,
      coreRadius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Colors.white.withValues(alpha: 0.92 * (1 - settle * 0.5)),
            const Color(0xFFF5CFA5).withValues(alpha: 0.65),
            DirectionATokens.warmAmber.withValues(alpha: 0.12),
          ],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(coreRect),
    );

    // 跃迁后漂浮的微星尘（仪式感，但不喧宾夺主）
    if (burst > 0.35) {
      for (var i = 0; i < 6; i++) {
        final angle = -math.pi / 2 + (i - 2.5) * 0.55;
        final distance = (34 + Curves.easeOutCubic.transform(burst) * 78) * unit;
        final pos = center + Offset(math.cos(angle), math.sin(angle)) * distance;
        canvas.drawCircle(
          pos,
          (2.4 - burst * 1.2) * unit,
          Paint()
            ..color = const Color(0xFFF3C38E)
                .withValues(alpha: (1 - burst).clamp(0.0, 1.0) * 0.9),
        );
      }
    }
  }

  void _paintEggCeremony(
    Canvas canvas,
    Offset center,
    double unit,
    double gather,
    double burst,
    double settle,
  ) {
    if (burst <= 0) {
      // 聚韵震颤：暖釉瓷蛋轻颤，裂纹透出暖光
      final jitter = math.sin(progress * math.pi * 30) * 1.8 * unit * gather;
      canvas.save();
      canvas.translate(center.dx + jitter, center.dy);
      final eggRect = Rect.fromCenter(
        center: Offset.zero,
        width: 118 * unit,
        height: 150 * unit,
      );
      canvas.drawOval(
        eggRect,
        Paint()
          ..shader = const RadialGradient(
            center: Alignment(-0.32, -0.42),
            colors: [Color(0xFFFFFFFF), Color(0xFFF8F5EF), Color(0xFFD9CFC0)],
            stops: [0.0, 0.55, 1.0],
          ).createShader(eggRect),
      );
      canvas.drawOval(
        Rect.fromCenter(center: Offset(0, 4 * unit), width: 54 * unit, height: 62 * unit),
        Paint()
          ..color = const Color(0xFFF4B272)
              .withValues(alpha: 0.16 + gather * 0.26),
      );
      final crack = Path()
        ..moveTo(-18 * unit, -6 * unit)
        ..lineTo(-6 * unit, -16 * unit)
        ..lineTo(4 * unit, -4 * unit)
        ..lineTo(18 * unit, -14 * unit);
      canvas.drawPath(
        crack,
        Paint()
          ..color = DirectionATokens.warmAmber.withValues(alpha: 0.65 + gather * 0.3)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2 * unit
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      canvas.restore();
      return;
    }

    // 破壳：暖白瓷片向四周柔散，内部透出光核
    final eased = Curves.easeOutCubic.transform(burst);
    final shellFade = (1 - burst).clamp(0.0, 1.0);
    for (var i = 0; i < 6; i++) {
      final angle = -math.pi / 2 + i * (math.pi * 2 / 6) + 0.18;
      final distance = (20 + eased * (72 + (i % 3) * 14)) * unit;
      final shardCenter = center + Offset(math.cos(angle), math.sin(angle)) * distance;
      canvas.save();
      canvas.translate(shardCenter.dx, shardCenter.dy);
      canvas.rotate(angle + burst * 1.2);
      final shard = Path()
        ..moveTo(-9 * unit, -6 * unit)
        ..lineTo(9 * unit, -3 * unit)
        ..lineTo(4 * unit, 8 * unit)
        ..lineTo(-7 * unit, 5 * unit)
        ..close();
      canvas.drawPath(
        shard,
        Paint()
          ..color = const Color(0xFFFFFCF7).withValues(alpha: shellFade * 0.92),
      );
      canvas.restore();
    }

    final coreRadius = (18 + eased * 46) * unit;
    final coreRect = Rect.fromCircle(center: center, radius: coreRadius);
    canvas.drawCircle(
      center,
      coreRadius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Colors.white.withValues(alpha: 0.94 * (1 - settle * 0.55)),
            const Color(0xFFF7D6AF).withValues(alpha: 0.72),
            DirectionATokens.warmAmber.withValues(alpha: 0.10),
          ],
          stops: const [0.0, 0.5, 1.0],
        ).createShader(coreRect),
    );

    canvas.drawCircle(
      center,
      (70 + eased * 66) * unit,
      Paint()
        ..color = DirectionATokens.warmAmber.withValues(alpha: (1 - burst) * 0.42)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6 * unit,
    );
  }

  @override
  bool shouldRepaint(covariant _CeremonyStagePainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.isEggHatch != isEggHatch ||
        oldDelegate.isReplay != isReplay;
  }
}
