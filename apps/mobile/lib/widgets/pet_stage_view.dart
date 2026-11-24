import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../protocol/models.dart';
import '../services/haptic_director.dart';
import '../theme/direction_a_theme.dart';

// 宠物舞台专属克制光效事件类型（全部遵循方向 A 暖琥珀 + 象牙柔光色系）
enum PetFxKind {
  tap,
  comboTap,
  feed,
  clean,
  heal,
  coinReward,
  levelUp,
}

class PetFxTrigger {
  const PetFxTrigger({
    required this.kind,
    required this.id,
    this.caption,
  });

  final PetFxKind kind;
  final int id;
  final String? caption;
}

// 方向 A 磨砂微立体宠物舞台组件（含呼吸、眨眼、连戳物理弹性、虚弱微颤与专属光效粒子层）
// 对外保持标准状态契约，待并行会话产出 pet.riv 后直接切换 Rive Runtime，业务层零改动。
class PetStageView extends StatefulWidget {
  const PetStageView({
    super.key,
    required this.expression,
    required this.stage,
    required this.onTap,
    this.onComboTap,
    this.fxTrigger,
    this.isDarkCanvas = false,
    this.size = 240,
  });

  final PetMoodExpression expression;
  final PetStage stage;
  final VoidCallback onTap;
  final VoidCallback? onComboTap;
  final PetFxTrigger? fxTrigger;
  final bool isDarkCanvas;
  final double size;

  @override
  State<PetStageView> createState() => _PetStageViewState();
}

class _PetStageViewState extends State<PetStageView>
    with TickerProviderStateMixin {
  late final AnimationController _breatheController;
  late final AnimationController _squishController;
  late final AnimationController _fxController;
  Timer? _blinkTimer;
  Timer? _comboResetTimer;
  bool _isBlinking = false;
  int _tapComboCount = 0;
  PetFxKind _activeFxKind = PetFxKind.tap;
  String? _floatingCaption;
  Offset _tapOriginNorm = const Offset(0.5, 0.5);

  @override
  void initState() {
    super.initState();
    _breatheController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3400),
    )..repeat(reverse: true);

    _squishController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 440),
    );

    _fxController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 820),
    );

    _scheduleBlink();
  }

  @override
  void didUpdateWidget(covariant PetStageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.fxTrigger != null &&
        widget.fxTrigger?.id != oldWidget.fxTrigger?.id) {
      _playFx(widget.fxTrigger!.kind, caption: widget.fxTrigger!.caption);
    }
    if (widget.expression == PetMoodExpression.sick &&
        oldWidget.expression != PetMoodExpression.sick) {
      HapticDirector.instance.play(PetHapticPattern.sickShiver);
    }
  }

  void _playFx(PetFxKind kind, {String? caption}) {
    setState(() {
      _activeFxKind = kind;
      _floatingCaption = caption;
    });
    _squishController.forward(from: 0);
    _fxController.forward(from: 0);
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
    _comboResetTimer?.cancel();
    _breatheController.dispose();
    _squishController.dispose();
    _fxController.dispose();
    super.dispose();
  }

  void _handleTapDown(TapDownDetails details) {
    final local = details.localPosition;
    _tapOriginNorm = Offset(
      (local.dx / widget.size).clamp(0.2, 0.8),
      (local.dy / widget.size).clamp(0.2, 0.8),
    );
  }

  void _handleTap() {
    _tapComboCount++;
    _comboResetTimer?.cancel();
    _comboResetTimer = Timer(const Duration(milliseconds: 1200), () {
      _tapComboCount = 0;
    });

    final isCombo = _tapComboCount >= 3;
    if (isCombo) {
      HapticDirector.instance.play(PetHapticPattern.petCombo);
      _playFx(PetFxKind.comboTap, caption: '开心连击 ×$_tapComboCount');
      widget.onComboTap?.call();
    } else {
      HapticDirector.instance.play(PetHapticPattern.petTap);
      _playFx(PetFxKind.tap, caption: '+3 EXP');
    }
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
      onTapDown: _handleTapDown,
      onTap: _handleTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: AnimatedBuilder(
          animation: Listenable.merge([
            _breatheController,
            _squishController,
            _fxController,
          ]),
          builder: (context, _) {
            final breathe = Curves.easeInOut.transform(_breatheController.value);
            final dy = (breathe - 0.5) * -7.0;

            // 虚弱态间歇性克制轻颤（呼应 PRD 虚弱发抖状态）
            final isSickShiverWindow =
                widget.expression == PetMoodExpression.sick &&
                    breathe > 0.72 &&
                    breathe < 0.88;
            final sickJitterX = isSickShiverWindow
                ? math.sin(breathe * math.pi * 34) * 2.2
                : 0.0;

            // 物理弹性挤压与轻微跃起（连击与喂食弹跳更轻盈）
            final t = _squishController.value;
            final amp = _activeFxKind == PetFxKind.comboTap ||
                    _activeFxKind == PetFxKind.levelUp
                ? 0.115
                : 0.085;
            final squish =
                t == 0 ? 0.0 : math.sin(t * math.pi * 2.2) * (1 - t) * amp;
            final hopY = t == 0
                ? 0.0
                : -math.sin(t * math.pi) *
                    (_activeFxKind == PetFxKind.comboTap ? 12.0 : 5.0);
            final sx = (1 + squish) * stageScale;
            final sy = (1 - squish) * stageScale;

            final fxT = _fxController.value;
            final fxVisible = fxT > 0 && fxT < 1;

            return Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                // 空气感柔光晕（触发光效时柔和增亮）
                Container(
                  width: widget.size * (0.96 + (fxVisible ? fxT * 0.08 : 0)),
                  height: widget.size * (0.96 + (fxVisible ? fxT * 0.08 : 0)),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: widget.isDarkCanvas
                          ? [
                              const Color(0xFFF2D5B3).withValues(alpha: 0.17),
                              DirectionATokens.warmAmber.withValues(alpha: 0.04),
                              Colors.transparent,
                            ]
                          : [
                              Colors.white.withValues(alpha: 0.94),
                              Colors.white.withValues(alpha: 0.36),
                              Colors.transparent,
                            ],
                      stops: const [0.0, 0.58, 1.0],
                    ),
                  ),
                ),

                // 磨砂微立体主体
                Transform.translate(
                  offset: Offset(sickJitterX, dy + hopY),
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

                // 方向 A 克制暖光微粒与光环特效层
                if (fxVisible)
                  IgnorePointer(
                    child: CustomPaint(
                      size: Size.square(widget.size),
                      painter: _DirectionAFxPainter(
                        kind: _activeFxKind,
                        progress: fxT,
                        originNorm: _tapOriginNorm,
                        isDarkCanvas: widget.isDarkCanvas,
                      ),
                    ),
                  ),

                // 极轻浮动数值微字（如 +3 EXP / +30 饱食）
                if (fxVisible && _floatingCaption != null)
                  Positioned(
                    top: widget.size * 0.06 - fxT * 26,
                    child: Opacity(
                      opacity: (1 - fxT).clamp(0.0, 1.0),
                      child: Text(
                        _floatingCaption!,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.2,
                          color: _activeFxKind == PetFxKind.clean
                              ? DirectionATokens.mutedStone
                              : DirectionATokens.warmAmber,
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

class _DirectionAFxPainter extends CustomPainter {
  _DirectionAFxPainter({
    required this.kind,
    required this.progress,
    required this.originNorm,
    required this.isDarkCanvas,
  });

  final PetFxKind kind;
  final double progress;
  final Offset originNorm;
  final bool isDarkCanvas;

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
              ..color = DirectionATokens.warmAmber.withValues(alpha: fade * 0.28)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.2,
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
          final radius = (kind == PetFxKind.comboTap ? 3.2 : 2.5) * (1 - progress * 0.5);
          canvas.drawCircle(
            pos,
            radius,
            Paint()
              ..color = (i.isEven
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
          final pos = center + Offset(math.cos(angle) * dist, math.sin(angle) * dist);
          canvas.drawCircle(
            pos,
            3.0 * (1 - progress * 0.35),
            Paint()
              ..color = DirectionATokens.warmAmber.withValues(alpha: fade * 0.85),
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
      case PetFxKind.levelUp:
        // 抛物线轻盈跃起的暖琥珀光点
        final dots = kind == PetFxKind.levelUp ? 8 : 5;
        for (var i = 0; i < dots; i++) {
          final spread = (i - (dots - 1) / 2) * 18.0;
          final x = center.dx + spread * (0.6 + eased);
          final y = center.dy - 10 - eased * 92 + math.pow(progress, 2) * 28;
          canvas.drawCircle(
            Offset(x, y),
            kind == PetFxKind.levelUp ? 3.8 : 3.2,
            Paint()
              ..color = DirectionATokens.warmAmber.withValues(alpha: fade * 0.9),
          );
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
  bool shouldRepaint(covariant _DirectionAFxPainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.kind != kind;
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
          ..color = DirectionATokens.warmAmber
              .withValues(alpha: 0.35 * (1 - pulsePhase))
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
