import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../protocol/models.dart';
import '../theme/direction_a_theme.dart';
import 'pet_evolution_art.dart';

/// 交互瞬间临时表情覆盖（不修改权威状态机，定时柔和恢复）
enum PetFaceOverride {
  happySquint,
  shy,
  wow,
  purr,
  chomp,
}

// 釉丸（Youwan · 瓷釉银喉团雀）主屏/背屏微缩统一绘制器
// 严格遵循 design/pet-concepts/youwan-rive-spec.md 双底光影 Tokens、4 成长阶段与 9 表情规范
class MatteCeramicPetPainter extends CustomPainter {
  MatteCeramicPetPainter({
    required this.expression,
    required this.stage,
    required this.isDarkCanvas,
    required this.isBlinking,
    required this.pulsePhase,
    this.faceOverride,
    this.lookOffset = Offset.zero,
    this.evolutionPath = 0,
    this.ascensionTier = 0,
    this.accessories = const PetAccessories(),
  });

  final PetMoodExpression expression;
  final PetStage stage;
  final bool isDarkCanvas;
  final bool isBlinking;
  final double pulsePhase;
  final PetFaceOverride? faceOverride;
  final Offset lookOffset;
  final int evolutionPath;
  final int ascensionTier;
  final PetAccessories accessories;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2 + size.height * 0.04;
    // 以 youwan-spec-v1.html 的 180 坐标系等比映射
    final unit = size.width / 172;

    if (stage == PetStage.egg) {
      _paintEggStage(canvas, cx, cy, unit);
      return;
    }

    final isSick = expression == PetMoodExpression.sick;
    final isAgentActive = expression == PetMoodExpression.working ||
        expression == PetMoodExpression.waitingDecision ||
        expression == PetMoodExpression.listening ||
        expression == PetMoodExpression.speaking;
    final scaleByStage = switch (stage) {
      PetStage.baby => 0.84,
      PetStage.teen => 0.94,
      PetStage.adult => 1.0,
      PetStage.egg => 1.0,
    };
    // 窑变分支仅作用于成年形态，雏雀 / 少年沿用素釉材质
    final effectivePath = stage == PetStage.adult ? evolutionPath : 0;
    final palette = EvolutionPalette.of(
      effectivePath,
      isDarkCanvas: isDarkCanvas,
      isSick: isSick,
    );

    // 1. 柔和落地软影（瓷白主屏暖灰影 / 纯黑背屏暖琥珀漫反射光斑）
    final shadowRect = Rect.fromCenter(
      center: Offset(cx, cy + 59 * unit),
      width: 112 * unit * scaleByStage,
      height: 22 * unit,
    );
    canvas.drawOval(
      shadowRect,
      Paint()
        ..shader = RadialGradient(
          colors: isDarkCanvas
              ? const [
                  Color(0x3DE39D63),
                  Color(0x0FD97736),
                  Color(0x00000000),
                ]
              : const [
                  Color(0x478B7E6F),
                  Color(0x148B7E6F),
                  Color(0x008B7E6F),
                ],
          stops: const [0.0, 0.65, 1.0],
        ).createShader(shadowRect),
    );

    canvas.save();
    canvas.translate(cx, cy);
    canvas.scale(scaleByStage, scaleByStage);

    final bodyRect = Rect.fromLTRB(-56 * unit, -56 * unit, 56 * unit, 54 * unit);
    final bodyPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.34, -0.54),
        radius: 1.15,
        colors: palette.bodyColors,
        stops: palette.bodyStops,
      ).createShader(bodyRect);

    final wingPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.36, -0.5),
        radius: 1.1,
        colors: palette.wingColors,
        stops: const [0.0, 0.62, 1.0],
      ).createShader(Rect.fromLTRB(-76 * unit, -20 * unit, 76 * unit, 40 * unit));

    final tailPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.4, -0.4),
        radius: 1.1,
        colors: palette.tailColors,
      ).createShader(Rect.fromLTRB(30 * unit, -12 * unit, 74 * unit, 26 * unit));

    // 阶位光韵绘制在主体背后，保持脸部与轮廓干净
    paintAscensionAura(
      canvas,
      unit,
      ascensionTier,
      isDarkCanvas: isDarkCanvas,
      pulsePhase: pulsePhase,
    );

    // 2. Agent 协同态悬浮暖琥珀微珠
    if (isAgentActive) {
      _paintSignalOrb(canvas, unit);
    }

    // 3. 微翘短尾（带自然微摇；雏雀无尾，少年小尾，成年全尾）
    if (stage == PetStage.teen || stage == PetStage.adult) {
      final tailAngle = math.sin(pulsePhase * math.pi * 2) * 0.07;
      canvas.save();
      canvas.translate(36 * unit, 16 * unit);
      canvas.rotate(tailAngle);
      canvas.translate(-36 * unit, -16 * unit);
      if (stage == PetStage.teen) {
        final tail = Path()
          ..moveTo(38 * unit, 24 * unit)
          ..cubicTo(54 * unit, 20 * unit, 60 * unit, 10 * unit, 54 * unit, 4 * unit)
          ..cubicTo(46 * unit, 0, 38 * unit, 10 * unit, 32 * unit, 16 * unit)
          ..close();
        canvas.drawPath(tail, tailPaint);
      } else {
        final tail = Path()
          ..moveTo(38 * unit, 22 * unit)
          ..cubicTo(62 * unit, 18 * unit, 72 * unit, 4 * unit, 64 * unit, -4 * unit)
          ..cubicTo(55 * unit, -10 * unit, 42 * unit, 4 * unit, 32 * unit, 10 * unit)
          ..close();
        canvas.drawPath(tail, tailPaint);
      }
      canvas.restore();
    }

    // 4. 温润小爪
    final footPaint = Paint()
      ..color = isDarkCanvas ? const Color(0xFF9E958A) : const Color(0xFFC9BEB0);
    canvas.drawOval(
      Rect.fromCenter(center: Offset(-16 * unit, 52 * unit), width: 14.4 * unit, height: 7.6 * unit),
      footPaint,
    );
    canvas.drawOval(
      Rect.fromCenter(center: Offset(16 * unit, 52 * unit), width: 14.4 * unit, height: 7.6 * unit),
      footPaint,
    );

    // 5. 头饰（少年单缕呆毛；成年按窑变分支分化羽冠 / 枭耳 / 晴冠 / 云朵呆毛）
    if (stage == PetStage.teen) {
      final tuftAngle = math.sin(pulsePhase * math.pi) * -0.08;
      canvas.save();
      canvas.translate(0, -52 * unit);
      canvas.rotate(tuftAngle);
      canvas.translate(0, 52 * unit);
      final tuft = Path()
        ..moveTo(-6 * unit, -52 * unit)
        ..cubicTo(-10 * unit, -66 * unit, 4 * unit, -68 * unit, 5 * unit, -52 * unit)
        ..close();
      canvas.drawPath(tuft, bodyPaint);
      canvas.restore();
    } else if (stage == PetStage.adult) {
      paintAdultHeadpiece(
        canvas,
        unit,
        effectivePath,
        bodyPaint: bodyPaint,
        inkPaint: wingPaint,
        isDarkCanvas: isDarkCanvas,
        pulsePhase: pulsePhase,
      );
    }

    // 6. 主身（成年云团分支更圆扁软糯，其余沿用微梨形团雀）
    final bodyPath = stage == PetStage.adult
        ? adultBodyPath(unit, effectivePath)
        : (Path()
          ..moveTo(-56 * unit, 4 * unit)
          ..cubicTo(-56 * unit, -38 * unit, -32 * unit, -56 * unit, 0, -56 * unit)
          ..cubicTo(32 * unit, -56 * unit, 56 * unit, -38 * unit, 56 * unit, 4 * unit)
          ..cubicTo(56 * unit, 40 * unit, 34 * unit, 54 * unit, 0, 54 * unit)
          ..cubicTo(-34 * unit, 54 * unit, -56 * unit, 40 * unit, -56 * unit, 4 * unit)
          ..close());
    canvas.drawPath(bodyPath, bodyPaint);

    // 协同态头顶暖微光反射
    if (isAgentActive) {
      canvas.drawOval(
        Rect.fromCenter(center: Offset(1 * unit, -49 * unit), width: 44 * unit, height: 15 * unit),
        Paint()..color = const Color(0xFFF2A45E).withValues(alpha: 0.26),
      );
    }

    // 7. 纯黑背屏专属顶弧轮廓光（RimLight）与陶瓷定向主高光
    if (isDarkCanvas) {
      final rimPath = Path()
        ..moveTo(-53 * unit, -6 * unit)
        ..cubicTo(-51 * unit, -38 * unit, -29 * unit, -54 * unit, 0, -54 * unit)
        ..cubicTo(24 * unit, -54 * unit, 44 * unit, -42 * unit, 51 * unit, -20 * unit);
      canvas.drawPath(
        rimPath,
        Paint()
          ..color = const Color(0xFFFFF6EA).withValues(alpha: 0.38)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0 * unit
          ..strokeCap = StrokeCap.round,
      );
    } else {
      final bottomReflect = Path()
        ..moveTo(-32 * unit, 42 * unit)
        ..quadraticBezierTo(0, 52 * unit, 32 * unit, 42 * unit);
      canvas.drawPath(
        bottomReflect,
        Paint()
          ..color = const Color(0xFFFFF4E4).withValues(alpha: 0.52)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4.6 * unit
          ..strokeCap = StrokeCap.round,
      );
    }

    canvas.save();
    canvas.translate(-18 * unit, -35 * unit);
    canvas.rotate(-0.28);
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: 44 * unit, height: 16 * unit),
      Paint()..color = Colors.white.withValues(alpha: isDarkCanvas ? 0.54 : 0.80),
    );
    canvas.restore();

    // 7.5 窑变专属胸前细节（金缮釉纹 / 云领），保持在脸部焦点之外
    if (stage == PetStage.adult) {
      if (effectivePath == 2) {
        paintGiltChestMark(canvas, unit, isDarkCanvas: isDarkCanvas);
      } else if (effectivePath == 3) {
        paintCloudCollar(canvas, unit, isDarkCanvas: isDarkCanvas);
      }
    }

    // 8. 左右短翼（按开心/拍板/生病姿态微调）
    _paintWings(canvas, unit, wingPaint, isSick);

    // 9. 柔和腮红
    final blushAlpha = expression == PetMoodExpression.happy ? 0.48 : 0.34;
    for (final sign in const [-1.0, 1.0]) {
      final blushRect = Rect.fromCenter(
        center: Offset(sign * 30 * unit, 4 * unit),
        width: 24 * unit,
        height: 15 * unit,
      );
      canvas.drawOval(
        blushRect,
        Paint()
          ..shader = RadialGradient(
            colors: [
              const Color(0xFFE49078).withValues(alpha: blushAlpha),
              const Color(0xFFE49078).withValues(alpha: 0.0),
            ],
          ).createShader(blushRect),
      );
    }

    // 10. 黑曜石双眸与暖琥珀雕塑圆喙
    _paintFace(canvas, unit);

    // 11. 素釉晨雀专属暖琥珀胸扣微珠
    if (stage == PetStage.adult && effectivePath == 0) {
      final beadRect = Rect.fromCircle(center: Offset(0, 36 * unit), radius: 5.2 * unit);
      canvas.drawOval(
        beadRect,
        Paint()
          ..shader = const RadialGradient(
            center: Alignment(-0.35, -0.35),
            colors: [Color(0xFFFDE3BC), Color(0xFFE3853C), Color(0xFFA14B16)],
          ).createShader(beadRect),
      );
    }

    // 12. 模块化微配饰（头 / 脸 / 颈，最多同时佩戴 2 件）
    paintAccessories(
      canvas,
      unit,
      accessories,
      isDarkCanvas: isDarkCanvas,
    );

    canvas.restore();
  }

  List<Color> _bodyGradientColors(bool isSick) {
    if (isSick) {
      return isDarkCanvas
          ? const [Color(0xFFEFEFED), Color(0xFFD4D2CE), Color(0xFF9F9D98), Color(0xFF64625E)]
          : const [Color(0xFFF5F4F2), Color(0xFFE7E5E1), Color(0xFFD3D0CB), Color(0xFFB8B4AE)];
    }
    return isDarkCanvas
        ? const [Color(0xFFFFFFFF), Color(0xFFEFEAE1), Color(0xFFBEB5A8), Color(0xFF746B60)]
        : const [Color(0xFFFFFFFF), Color(0xFFF8F5EF), Color(0xFFE4DCD0), Color(0xFFC8BDB0)];
  }

  void _paintEggStage(Canvas canvas, double cx, double cy, double unit) {
    canvas.save();
    canvas.translate(cx, cy);
    final eggScale = 1.25;
    canvas.scale(eggScale, eggScale);
    final shadowRect = Rect.fromCenter(center: Offset(0, 44 * unit), width: 64 * unit, height: 14 * unit);
    canvas.drawOval(
      shadowRect,
      Paint()
        ..color = (isDarkCanvas ? DirectionATokens.warmAmber : const Color(0xFF8B7E6F))
            .withValues(alpha: 0.24),
    );
    final eggPath = Path()
      ..moveTo(-30 * unit, 8 * unit)
      ..cubicTo(-30 * unit, -24 * unit, -16 * unit, -42 * unit, 0, -42 * unit)
      ..cubicTo(16 * unit, -42 * unit, 30 * unit, -24 * unit, 30 * unit, 8 * unit)
      ..cubicTo(30 * unit, 30 * unit, 18 * unit, 40 * unit, 0, 40 * unit)
      ..cubicTo(-18 * unit, 40 * unit, -30 * unit, 30 * unit, -30 * unit, 8 * unit)
      ..close();
    canvas.drawPath(
      eggPath,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.35, -0.5),
          radius: 1.15,
          colors: _bodyGradientColors(false),
          stops: const [0.0, 0.45, 0.80, 1.0],
        ).createShader(Rect.fromLTRB(-32 * unit, -44 * unit, 32 * unit, 42 * unit)),
    );
    // 暖光裂纹
    canvas.drawCircle(
      Offset(2 * unit, -2 * unit),
      16 * unit,
      Paint()..color = const Color(0xFFF4B272).withValues(alpha: 0.28 + pulsePhase * 0.14),
    );
    final crack = Path()
      ..moveTo(-14 * unit, -4 * unit)
      ..lineTo(-4 * unit, -10 * unit)
      ..lineTo(4 * unit, -2 * unit)
      ..lineTo(15 * unit, -9 * unit);
    canvas.drawPath(
      crack,
      Paint()
        ..color = DirectionATokens.warmAmber
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2 * unit
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.restore();
  }

  void _paintSignalOrb(Canvas canvas, double unit) {
    final orbY = (-80 - pulsePhase * 4) * unit;
    final orbCenter = Offset(2 * unit, orbY);
    canvas.drawCircle(
      orbCenter,
      19 * unit,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0x70E58B42), Color(0x1FD97736), Color(0x00D97736)],
        ).createShader(Rect.fromCircle(center: orbCenter, radius: 19 * unit)),
    );
    if (expression == PetMoodExpression.waitingDecision ||
        expression == PetMoodExpression.listening) {
      canvas.drawCircle(
        orbCenter,
        (10 + pulsePhase * 6) * unit,
        Paint()
          ..color = DirectionATokens.warmAmber.withValues(alpha: 0.45 * (1 - pulsePhase))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6 * unit,
      );
    }
    canvas.drawCircle(
      orbCenter,
      6.6 * unit,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.35, -0.4),
          colors: [Color(0xFFFDE3BC), Color(0xFFE3853C), Color(0xFFA14B16)],
        ).createShader(Rect.fromCircle(center: orbCenter, radius: 6.6 * unit)),
    );
  }

  void _paintWings(Canvas canvas, double unit, Paint wingPaint, bool isSick) {
    final leftWing = Path();
    final rightWing = Path();
    if (expression == PetMoodExpression.happy) {
      leftWing
        ..moveTo(-45 * unit, -8 * unit)
        ..cubicTo(-72 * unit, -16 * unit, -76 * unit, 8 * unit, -54 * unit, 20 * unit)
        ..cubicTo(-44 * unit, 24 * unit, -36 * unit, 12 * unit, -38 * unit, 0)
        ..close();
      rightWing
        ..moveTo(45 * unit, -8 * unit)
        ..cubicTo(72 * unit, -16 * unit, 76 * unit, 8 * unit, 54 * unit, 20 * unit)
        ..cubicTo(44 * unit, 24 * unit, 36 * unit, 12 * unit, 38 * unit, 0)
        ..close();
    } else if (isSick) {
      leftWing
        ..moveTo(-42 * unit, -2 * unit)
        ..cubicTo(-54 * unit, 12 * unit, -46 * unit, 34 * unit, -26 * unit, 32 * unit)
        ..cubicTo(-20 * unit, 30 * unit, -24 * unit, 14 * unit, -32 * unit, 4 * unit)
        ..close();
      rightWing
        ..moveTo(42 * unit, -2 * unit)
        ..cubicTo(54 * unit, 12 * unit, 46 * unit, 34 * unit, 26 * unit, 32 * unit)
        ..cubicTo(20 * unit, 30 * unit, 24 * unit, 14 * unit, 32 * unit, 4 * unit)
        ..close();
    } else {
      leftWing
        ..moveTo(-47 * unit, -6 * unit)
        ..cubicTo(-64 * unit, 4 * unit, -64 * unit, 30 * unit, -44 * unit, 34 * unit)
        ..cubicTo(-36 * unit, 34 * unit, -34 * unit, 18 * unit, -38 * unit, 4 * unit)
        ..close();
      if (expression == PetMoodExpression.waitingDecision ||
          expression == PetMoodExpression.speaking) {
        rightWing
          ..moveTo(46 * unit, -8 * unit)
          ..cubicTo(68 * unit, -12 * unit, 72 * unit, 10 * unit, 52 * unit, 22 * unit)
          ..cubicTo(42 * unit, 26 * unit, 36 * unit, 14 * unit, 38 * unit, 2 * unit)
          ..close();
      } else {
        rightWing
          ..moveTo(47 * unit, -6 * unit)
          ..cubicTo(64 * unit, 4 * unit, 64 * unit, 30 * unit, 44 * unit, 34 * unit)
          ..cubicTo(36 * unit, 34 * unit, 34 * unit, 18 * unit, 38 * unit, 4 * unit)
          ..close();
      }
    }
    canvas.drawPath(leftWing, wingPaint);
    canvas.drawPath(rightWing, wingPaint);
  }

  void _paintFace(Canvas canvas, double unit) {
    final strokePaint = Paint()
      ..color = const Color(0xFF262220)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.8 * unit
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.save();
    canvas.translate(lookOffset.dx * unit, lookOffset.dy * unit);

    if (faceOverride == PetFaceOverride.purr ||
        faceOverride == PetFaceOverride.happySquint ||
        faceOverride == PetFaceOverride.chomp ||
        expression == PetMoodExpression.happy) {
      for (final sign in const [-1.0, 1.0]) {
        final smileEye = Path()
          ..moveTo(sign * 13 * unit, -4 * unit)
          ..quadraticBezierTo(sign * 21 * unit, -12.5 * unit, sign * 29 * unit, -4 * unit);
        canvas.drawPath(smileEye, strokePaint);
      }
    } else if (faceOverride == PetFaceOverride.shy) {
      final leftChevron = Path()
        ..moveTo(-28 * unit, -9 * unit)
        ..lineTo(-16 * unit, -5 * unit)
        ..lineTo(-28 * unit, -1 * unit);
      final rightChevron = Path()
        ..moveTo(28 * unit, -9 * unit)
        ..lineTo(16 * unit, -5 * unit)
        ..lineTo(28 * unit, -1 * unit);
      canvas.drawPath(leftChevron, strokePaint);
      canvas.drawPath(rightChevron, strokePaint);
    } else if (expression == PetMoodExpression.sleepy || isBlinking) {
      for (final sign in const [-1.0, 1.0]) {
        final eyeArc = Path()
          ..moveTo(sign * 13 * unit, -6 * unit)
          ..quadraticBezierTo(sign * 21 * unit, -1 * unit, sign * 29 * unit, -6 * unit);
        canvas.drawPath(eyeArc, strokePaint);
      }
    } else if (expression == PetMoodExpression.sick) {
      for (final sign in const [-1.0, 1.0]) {
        final ex = sign * 21 * unit;
        final ey = -6 * unit;
        canvas.drawLine(Offset(ex - 5 * unit, ey - 4 * unit), Offset(ex + 5 * unit, ey + 4 * unit), strokePaint);
        canvas.drawLine(Offset(ex + 5 * unit, ey - 4 * unit), Offset(ex - 5 * unit, ey + 4 * unit), strokePaint);
      }
    } else {
      final eyeR = (faceOverride == PetFaceOverride.wow
              ? 8.8
              : stage == PetStage.baby
                  ? 8.4
                  : 7.4) *
          unit;
      for (final sign in const [-1.0, 1.0]) {
        final center = Offset(sign * 21 * unit, -6 * unit);
        final eyeRect = Rect.fromCircle(center: center, radius: eyeR);
        canvas.drawOval(
          eyeRect,
          Paint()
            ..shader = const RadialGradient(
              center: Alignment(-0.32, -0.44),
              colors: [Color(0xFF45403D), Color(0xFF171514), Color(0xFF060505)],
            ).createShader(eyeRect),
        );
        canvas.drawCircle(
          center + Offset(-2.4 * unit, -2.6 * unit),
          (faceOverride == PetFaceOverride.wow ? 3.0 : 2.5) * unit,
          Paint()..color = Colors.white.withValues(alpha: 0.95),
        );
        canvas.drawCircle(
          center + Offset(2.2 * unit, 2.4 * unit),
          0.95 * unit,
          Paint()..color = Colors.white.withValues(alpha: 0.52),
        );
      }
    }

    // 暖琥珀雕塑小喙
    final beakRect = Rect.fromCenter(center: Offset(0, 1.5 * unit), width: 16 * unit, height: 14 * unit);
    final beakPaint = Paint()
      ..shader = const RadialGradient(
        center: Alignment(-0.35, -0.42),
        colors: [Color(0xFFF9C98E), DirectionATokens.warmAmber, Color(0xFF9A4B19)],
      ).createShader(beakRect);

    final isOpenBeak = faceOverride == PetFaceOverride.wow ||
        faceOverride == PetFaceOverride.chomp ||
        expression == PetMoodExpression.hungry ||
        expression == PetMoodExpression.speaking;

    if (isOpenBeak) {
      canvas.drawCircle(Offset(0, 4 * unit), 6.0 * unit, beakPaint);
    } else {
      final beakPath = Path()
        ..moveTo(-7.5 * unit, -1.5 * unit)
        ..cubicTo(-4 * unit, -6 * unit, 4 * unit, -6 * unit, 7.5 * unit, -1.5 * unit)
        ..cubicTo(5 * unit, 4.8 * unit, 2 * unit, 6.8 * unit, 0, 6.8 * unit)
        ..cubicTo(-2 * unit, 6.8 * unit, -5 * unit, 4.8 * unit, -7.5 * unit, -1.5 * unit)
        ..close();
      canvas.drawPath(beakPath, beakPaint);
      canvas.drawOval(
        Rect.fromCenter(center: Offset(-2 * unit, -2.2 * unit), width: 4.6 * unit, height: 2.2 * unit),
        Paint()..color = const Color(0xFFFFE6C4).withValues(alpha: 0.72),
      );
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant MatteCeramicPetPainter oldDelegate) {
    return oldDelegate.expression != expression ||
        oldDelegate.stage != stage ||
        oldDelegate.isDarkCanvas != isDarkCanvas ||
        oldDelegate.isBlinking != isBlinking ||
        oldDelegate.pulsePhase != pulsePhase ||
        oldDelegate.faceOverride != faceOverride ||
        oldDelegate.lookOffset != lookOffset ||
        oldDelegate.evolutionPath != evolutionPath ||
        oldDelegate.ascensionTier != ascensionTier ||
        oldDelegate.accessories != accessories;
  }
}
