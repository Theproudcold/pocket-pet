import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../protocol/models.dart';
import '../theme/direction_a_theme.dart';

// 方向 A 磨砂微立体宠物舞台组件
// 对外暴露与 docs/TECH_STACK.md 第 3 节完全对齐的状态契约，
// 待并行会话产出 pet.riv 后只需在此组件内部切换 Rive Runtime，业务层零改动。
class PetStageView extends StatefulWidget {
  const PetStageView({
    super.key,
    required this.expression,
    required this.stage,
    required this.onTap,
    this.isDarkCanvas = false,
    this.size = 240,
  });

  final PetMoodExpression expression;
  final PetStage stage;
  final VoidCallback onTap;
  final bool isDarkCanvas;
  final double size;

  @override
  State<PetStageView> createState() => _PetStageViewState();
}

class _PetStageViewState extends State<PetStageView>
    with TickerProviderStateMixin {
  late final AnimationController _breatheController;
  late final AnimationController _squishController;
  Timer? _blinkTimer;
  bool _isBlinking = false;
  int _sparkSeed = 0;

  @override
  void initState() {
    super.initState();
    _breatheController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3400),
    )..repeat(reverse: true);

    _squishController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
    );

    _scheduleBlink();
  }

  void _scheduleBlink() {
    _blinkTimer?.cancel();
    _blinkTimer = Timer(const Duration(milliseconds: 3600), () {
      if (!mounted) return;
      setState(() => _isBlinking = true);
      Timer(const Duration(milliseconds: 140), () {
        if (!mounted) return;
        setState(() => _isBlinking = false);
        _scheduleBlink();
      });
    });
  }

  @override
  void dispose() {
    _blinkTimer?.cancel();
    _breatheController.dispose();
    _squishController.dispose();
    super.dispose();
  }

  void _handleTap() {
    HapticFeedback.lightImpact();
    _squishController.forward(from: 0);
    setState(() => _sparkSeed++);
    widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final stageScale = 0.88 + widget.stage.riveIndex * 0.06;
    final tiltRadians = switch (widget.expression) {
      PetMoodExpression.waitingDecision => -0.11,
      PetMoodExpression.sick => 0.07,
      PetMoodExpression.listening => -0.05,
      _ => 0.0,
    };

    return GestureDetector(
      onTap: _handleTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: AnimatedBuilder(
          animation: Listenable.merge([_breatheController, _squishController]),
          builder: (context, _) {
            final breathe = Curves.easeInOut.transform(_breatheController.value);
            final dy = (breathe - 0.5) * -7.0;

            // 弹簧挤压形变（点击瞬间压扁后回弹）
            final t = _squishController.value;
            final squish = t == 0 ? 0.0 : math.sin(t * math.pi * 2) * (1 - t) * 0.09;
            final sx = (1 + squish) * stageScale;
            final sy = (1 - squish) * stageScale;

            return Stack(
              alignment: Alignment.center,
              children: [
                // 空气感柔光晕
                Container(
                  width: widget.size * 0.96,
                  height: widget.size * 0.96,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: widget.isDarkCanvas
                          ? [
                              const Color(0xFFF2D5B3).withValues(alpha: 0.16),
                              DirectionATokens.warmAmber.withValues(alpha: 0.04),
                              Colors.transparent,
                            ]
                          : [
                              Colors.white.withValues(alpha: 0.92),
                              Colors.white.withValues(alpha: 0.35),
                              Colors.transparent,
                            ],
                      stops: const [0.0, 0.58, 1.0],
                    ),
                  ),
                ),

                // 轻触时的暖琥珀微光波纹
                if (_sparkSeed > 0 && t > 0 && t < 1)
                  Opacity(
                    opacity: (1 - t) * 0.45,
                    child: Container(
                      width: widget.size * (0.52 + t * 0.36),
                      height: widget.size * (0.52 + t * 0.36),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: DirectionATokens.warmAmber,
                          width: 1.6,
                        ),
                      ),
                    ),
                  ),

                // 磨砂微立体主体
                Transform.translate(
                  offset: Offset(0, dy),
                  child: Transform.rotate(
                    angle: tiltRadians,
                    child: Transform(
                      alignment: Alignment.center,
                      transform: Matrix4.diagonal3Values(sx, sy, 1),
                      child: CustomPaint(
                        size: Size.square(widget.size * 0.84),
                        painter: _MatteCeramicPetPainter(
                          expression: widget.expression,
                          isDarkCanvas: widget.isDarkCanvas,
                          isBlinking: _isBlinking,
                          pulsePhase: breathe,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _MatteCeramicPetPainter extends CustomPainter {
  _MatteCeramicPetPainter({
    required this.expression,
    required this.isDarkCanvas,
    required this.isBlinking,
    required this.pulsePhase,
  });

  final PetMoodExpression expression;
  final bool isDarkCanvas;
  final bool isBlinking;
  final double pulsePhase;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final unit = size.width / 200;

    // 1. 柔和落地软影
    final shadowRect = Rect.fromCenter(
      center: Offset(cx, cy + 74 * unit),
      width: 122 * unit,
      height: 24 * unit,
    );
    final shadowPaint = Paint()
      ..shader = RadialGradient(
        colors: isDarkCanvas
            ? [
                DirectionATokens.warmAmber.withValues(alpha: 0.24),
                Colors.transparent,
              ]
            : [
                const Color(0xFF8C7F70).withValues(alpha: 0.25),
                const Color(0xFF8C7F70).withValues(alpha: 0.06),
                Colors.transparent,
              ],
      ).createShader(shadowRect);
    canvas.drawOval(shadowRect, shadowPaint);

    // 2. 磨砂陶瓷/软胶体积光照渐变（无硬描边）
    final bodyRect = Rect.fromCenter(
      center: Offset(cx, cy + 6 * unit),
      width: 128 * unit,
      height: 126 * unit,
    );
    final bodyPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.34, -0.44),
        radius: 1.08,
        colors: isDarkCanvas
            ? const [
                Color(0xFFFFFFFF),
                Color(0xFFEFEAE1),
                Color(0xFFBFB5A8),
                Color(0xFF7C7368),
              ]
            : const [
                Color(0xFFFFFFFF),
                Color(0xFFF7F4EE),
                Color(0xFFE4DDD3),
                Color(0xFFCFC6B9),
              ],
        stops: const [0.0, 0.45, 0.80, 1.0],
      ).createShader(bodyRect);

    // 3. 左右雕塑感圆耳
    final leftEar = Path()
      ..moveTo(cx - 48 * unit, cy - 22 * unit)
      ..cubicTo(
        cx - 58 * unit,
        cy - 64 * unit,
        cx - 42 * unit,
        cy - 76 * unit,
        cx - 16 * unit,
        cy - 50 * unit,
      )
      ..close();
    final rightEar = Path()
      ..moveTo(cx + 48 * unit, cy - 22 * unit)
      ..cubicTo(
        cx + 58 * unit,
        cy - 64 * unit,
        cx + 42 * unit,
        cy - 76 * unit,
        cx + 16 * unit,
        cy - 50 * unit,
      )
      ..close();
    canvas.drawPath(leftEar, bodyPaint);
    canvas.drawPath(rightEar, bodyPaint);

    // 柔雾内耳反光
    final earInnerPaint = Paint()
      ..color = const Color(0xFFF0C2B0).withValues(alpha: isDarkCanvas ? 0.55 : 0.65);
    final leftInner = Path()
      ..moveTo(cx - 41 * unit, cy - 29 * unit)
      ..cubicTo(
        cx - 46 * unit,
        cy - 52 * unit,
        cx - 38 * unit,
        cy - 58 * unit,
        cx - 24 * unit,
        cy - 45 * unit,
      )
      ..close();
    final rightInner = Path()
      ..moveTo(cx + 41 * unit, cy - 29 * unit)
      ..cubicTo(
        cx + 46 * unit,
        cy - 52 * unit,
        cx + 38 * unit,
        cy - 58 * unit,
        cx + 24 * unit,
        cy - 45 * unit,
      )
      ..close();
    canvas.drawPath(leftInner, earInnerPaint);
    canvas.drawPath(rightInner, earInnerPaint);

    // 4. 主体圆润胶囊体积
    canvas.drawRRect(
      RRect.fromRectAndRadius(bodyRect, Radius.circular(58 * unit)),
      bodyPaint,
    );

    // 5. 顶部柔光漫反射弧
    canvas.save();
    canvas.translate(cx - 20 * unit, cy - 30 * unit);
    canvas.rotate(-0.24);
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: 58 * unit, height: 20 * unit),
      Paint()..color = Colors.white.withValues(alpha: isDarkCanvas ? 0.55 : 0.72),
    );
    canvas.restore();

    // 6. 空气感腮红
    for (final sign in const [-1.0, 1.0]) {
      final blushRect = Rect.fromCenter(
        center: Offset(cx + sign * 36 * unit, cy + 16 * unit),
        width: 30 * unit,
        height: 20 * unit,
      );
      canvas.drawOval(
        blushRect,
        Paint()
          ..shader = RadialGradient(
            colors: [
              const Color(0xFFE8947C).withValues(alpha: 0.42),
              const Color(0xFFE8947C).withValues(alpha: 0.0),
            ],
          ).createShader(blushRect),
      );
    }

    // 7. 表情五官
    _paintFace(canvas, cx, cy, unit);

    // 8. 唯一暖琥珀点睛饰物
    final bellRect = Rect.fromCircle(
      center: Offset(cx, cy + 56 * unit),
      radius: 8.5 * unit,
    );
    canvas.drawOval(
      bellRect,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.35, -0.35),
          colors: [
            Color(0xFFF7BE82),
            DirectionATokens.warmAmber,
            Color(0xFF9E4D1B),
          ],
        ).createShader(bellRect),
    );

    // 9. 伴工 / 聆听微光状态点
    if (expression == PetMoodExpression.working ||
        expression == PetMoodExpression.listening) {
      final ringRadius = (10 + pulsePhase * 6) * unit;
      canvas.drawCircle(
        Offset(cx + 48 * unit, cy - 52 * unit),
        5.5 * unit,
        Paint()..color = DirectionATokens.warmAmber,
      );
      canvas.drawCircle(
        Offset(cx + 48 * unit, cy - 52 * unit),
        ringRadius,
        Paint()
          ..color = DirectionATokens.warmAmber.withValues(alpha: 0.35 * (1 - pulsePhase))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6 * unit,
      );
    }
  }

  void _paintFace(Canvas canvas, double cx, double cy, double unit) {
    final strokePaint = Paint()
      ..color = const Color(0xFF332D29)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.8 * unit
      ..strokeCap = StrokeCap.round;

    if (expression == PetMoodExpression.sleepy || isBlinking) {
      for (final sign in const [-1.0, 1.0]) {
        final eyeArc = Path()
          ..moveTo(cx + sign * 15 * unit, cy + 2 * unit)
          ..quadraticBezierTo(
            cx + sign * 24 * unit,
            cy + 7 * unit,
            cx + sign * 33 * unit,
            cy + 2 * unit,
          );
        canvas.drawPath(eyeArc, strokePaint);
      }
    } else if (expression == PetMoodExpression.happy) {
      for (final sign in const [-1.0, 1.0]) {
        final smileEye = Path()
          ..moveTo(cx + sign * 15 * unit, cy + 3 * unit)
          ..quadraticBezierTo(
            cx + sign * 24 * unit,
            cy - 7 * unit,
            cx + sign * 33 * unit,
            cy + 3 * unit,
          );
        canvas.drawPath(smileEye, strokePaint);
      }
    } else if (expression == PetMoodExpression.sick) {
      for (final sign in const [-1.0, 1.0]) {
        final ex = cx + sign * 24 * unit;
        final ey = cy + 1 * unit;
        canvas.drawLine(
          Offset(ex - 6 * unit, ey - 5 * unit),
          Offset(ex + 6 * unit, ey + 5 * unit),
          strokePaint,
        );
        canvas.drawLine(
          Offset(ex + 6 * unit, ey - 5 * unit),
          Offset(ex - 6 * unit, ey + 5 * unit),
          strokePaint,
        );
      }
    } else {
      // 黑曜石玻璃质感双眸 + 双高光
      for (final sign in const [-1.0, 1.0]) {
        final center = Offset(cx + sign * 24 * unit, cy + 1 * unit);
        final eyeRect = Rect.fromCircle(center: center, radius: 10 * unit);
        canvas.drawOval(
          eyeRect,
          Paint()
            ..shader = const RadialGradient(
              center: Alignment(-0.3, -0.35),
              colors: [Color(0xFF3E3A37), Color(0xFF171514), Color(0xFF090808)],
            ).createShader(eyeRect),
        );
        canvas.drawCircle(
          center + Offset(-3.2 * unit, -3.4 * unit),
          3.2 * unit,
          Paint()..color = Colors.white.withValues(alpha: 0.92),
        );
        canvas.drawCircle(
          center + Offset(2.8 * unit, 3.0 * unit),
          1.3 * unit,
          Paint()..color = Colors.white.withValues(alpha: 0.55),
        );
      }
    }

    // 极克制口部表情
    if (expression == PetMoodExpression.hungry) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(cx, cy + 17 * unit),
          width: 10 * unit,
          height: 8 * unit,
        ),
        Paint()..color = const Color(0xFF473F3A),
      );
    } else if (expression == PetMoodExpression.sick) {
      final frown = Path()
        ..moveTo(cx - 7 * unit, cy + 19 * unit)
        ..quadraticBezierTo(cx, cy + 13 * unit, cx + 7 * unit, cy + 19 * unit);
      canvas.drawPath(frown, strokePaint);
    } else if (expression == PetMoodExpression.waitingDecision) {
      final curious = Path()
        ..moveTo(cx - 5 * unit, cy + 16 * unit)
        ..quadraticBezierTo(cx, cy + 15 * unit, cx + 6 * unit, cy + 17 * unit);
      canvas.drawPath(curious, strokePaint);
    } else {
      final smile = Path()
        ..moveTo(cx - 6.5 * unit, cy + 13 * unit)
        ..quadraticBezierTo(cx, cy + 19 * unit, cx + 6.5 * unit, cy + 13 * unit);
      canvas.drawPath(smile, strokePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _MatteCeramicPetPainter oldDelegate) {
    return oldDelegate.expression != expression ||
        oldDelegate.isDarkCanvas != isDarkCanvas ||
        oldDelegate.isBlinking != isBlinking ||
        oldDelegate.pulsePhase != pulsePhase;
  }
}
