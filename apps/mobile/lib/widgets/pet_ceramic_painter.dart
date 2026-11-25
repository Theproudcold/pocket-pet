import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../protocol/models.dart';
import '../theme/direction_a_theme.dart';
import 'pet_body_spec.dart';
import 'pet_evolution_art.dart';

/// 交互瞬间临时表情覆盖（不修改权威状态机，定时柔和恢复）
enum PetFaceOverride {
  happySquint,
  shy,
  wow,
  purr,
  chomp,
  sparkle,
  wink,
  proud,
  drowsy,
  dizzy,
  cozy,
}

/// 釉丸陶瓷绘制分层模式，用于动静分离与 RepaintBoundary 纹理缓存
enum CeramicPetPaintLayer {
  /// 完整绘制（默认，兼容所有外部调用与单测）
  all,

  /// 仅绘制随呼吸/脉冲微动的背后层（阶位光韵、协同微珠、微摇短尾、微摆头饰）
  dynamicBack,

  /// 仅绘制静态陶瓷主体与五官（不依赖 pulsePhase，可缓存为独立纹理层）
  staticForeground,

  /// 仅绘制静态陶瓷主体与翅膀/胸饰（不含五官，供 3D PNG 降级兜底，避免与外层 faceOnly 叠出双脸）
  staticBodyOnly,

  /// 仅绘制活体五官与腮红（叠加在 3D 棚拍透明陶瓷主体 PNG 上，含眼窝 AO 与视差）
  faceOnly,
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
    this.layer = CeramicPetPaintLayer.all,
    this.use3dBodyBackdrop = false,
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
  final CeramicPetPaintLayer layer;

  /// 当外层叠加了 [Pet3dBodyLayer] 时，dynamicBack 仅绘阶位光韵与协同微珠，避免与 3D 头饰重影
  final bool use3dBodyBackdrop;

  static const RadialGradient _darkShadowGradient = RadialGradient(
    colors: [Color(0x3DE39D63), Color(0x0FD97736), Color(0x00000000)],
    stops: [0.0, 0.65, 1.0],
  );
  static const RadialGradient _lightShadowGradient = RadialGradient(
    colors: [Color(0x478B7E6F), Color(0x148B7E6F), Color(0x008B7E6F)],
    stops: [0.0, 0.65, 1.0],
  );
  static const RadialGradient _eyeGradient = RadialGradient(
    center: Alignment(-0.32, -0.44),
    colors: [Color(0xFF45403D), Color(0xFF171514), Color(0xFF060505)],
  );
  static const RadialGradient _beakGradient = RadialGradient(
    center: Alignment(-0.35, -0.42),
    colors: [Color(0xFFF9C98E), DirectionATokens.warmAmber, Color(0xFF9A4B19)],
  );
  static const RadialGradient _orbGlowGradient = RadialGradient(
    colors: [Color(0x70E58B42), Color(0x1FD97736), Color(0x00D97736)],
  );
  static const RadialGradient _amberBeadGradient = RadialGradient(
    center: Alignment(-0.35, -0.35),
    colors: [Color(0xFFFDE3BC), Color(0xFFE3853C), Color(0xFFA14B16)],
  );

  bool get _isAgentActive =>
      expression == PetMoodExpression.working ||
      expression == PetMoodExpression.waitingDecision ||
      expression == PetMoodExpression.listening ||
      expression == PetMoodExpression.speaking;

  /// 当前参数下 dynamicBack 层是否有可见内容（用于跳过无意义的空帧重绘）
  bool get hasDynamicBackContent {
    if (use3dBodyBackdrop) {
      return stage == PetStage.egg || _isAgentActive || ascensionTier > 0;
    }
    return stage == PetStage.egg ||
        stage == PetStage.teen ||
        stage == PetStage.adult ||
        _isAgentActive ||
        ascensionTier > 0;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2 + size.height * 0.04;
    // 以 youwan-spec-v1.html 的 180 坐标系等比映射
    final unit = size.width / 172;

    if (layer == CeramicPetPaintLayer.faceOnly) {
      if (stage == PetStage.egg) return;
      final spec = Pet3dBodySpec.of(stage: stage, evolutionPath: evolutionPath);
      canvas.save();
      canvas.translate(cx, cy);
      canvas.scale(spec.stageScale, spec.stageScale);
      _paintBlush(
        canvas,
        unit,
        centerY: spec.faceCenterYUnits + 9.0,
        offsetX: spec.eyeSpacingUnits + 7.2,
      );
      _paintFace(
        canvas,
        unit,
        eyeCenterY: spec.faceCenterYUnits,
        eyeDx: spec.eyeSpacingUnits,
        baseEyeR: spec.eyeRadiusUnits,
        withSocketAo: true,
      );
      canvas.restore();
      return;
    }

    if (stage == PetStage.egg) {
      if (use3dBodyBackdrop && layer == CeramicPetPaintLayer.dynamicBack) {
        // 3D 瓷蛋裂纹呼吸暖光晕（叠加在 3D 蛋体背后）
        canvas.drawCircle(
          Offset(cx, cy - 2 * unit),
          56 * unit,
          Paint()
            ..color = const Color(0xFFF4B272)
                .withValues(alpha: 0.14 + pulsePhase * 0.10),
        );
        return;
      }
      // 蛋阶段图元极简且含裂纹呼吸微光，统一在 all 或 dynamicBack 层绘制
      if (layer != CeramicPetPaintLayer.staticForeground) {
        _paintEggStage(canvas, cx, cy, unit);
      }
      return;
    }

    final isSick = expression == PetMoodExpression.sick;
    final isAgentActive = _isAgentActive;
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

    final paintBack = layer != CeramicPetPaintLayer.staticForeground &&
        layer != CeramicPetPaintLayer.staticBodyOnly;
    final paintFront = layer != CeramicPetPaintLayer.dynamicBack;
    final paintFace = layer != CeramicPetPaintLayer.staticBodyOnly;

    // 1. 柔和落地软影（不依赖 pulsePhase，随静态前景层一起缓存）
    if (paintFront) {
      final shadowRect = Rect.fromCenter(
        center: Offset(cx, cy + 59 * unit),
        width: 112 * unit * scaleByStage,
        height: 22 * unit,
      );
      canvas.drawOval(
        shadowRect,
        Paint()
          ..shader = (isDarkCanvas ? _darkShadowGradient : _lightShadowGradient)
              .createShader(shadowRect),
      );
    }

    // 若仅绘制 dynamicBack 且当前无任何动态背后元素，直接短路返回
    if (!paintFront && !hasDynamicBackContent) {
      return;
    }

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

    if (paintBack) {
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

      if (!use3dBodyBackdrop) {
        // 3. 微翘短尾（带自然微摇；雏雀无尾，少年小尾，成年全尾）
        if (stage == PetStage.teen || stage == PetStage.adult) {
          final tailPaint = Paint()
            ..shader = RadialGradient(
              center: const Alignment(-0.4, -0.4),
              radius: 1.1,
              colors: palette.tailColors,
            ).createShader(
              Rect.fromLTRB(30 * unit, -12 * unit, 74 * unit, 26 * unit),
            );
          final tailAngle = math.sin(pulsePhase * math.pi * 2) * 0.07;
          canvas.save();
          canvas.translate(36 * unit, 16 * unit);
          canvas.rotate(tailAngle);
          canvas.translate(-36 * unit, -16 * unit);
          if (stage == PetStage.teen) {
            final tail = Path()
              ..moveTo(38 * unit, 24 * unit)
              ..cubicTo(
                54 * unit,
                20 * unit,
                60 * unit,
                10 * unit,
                54 * unit,
                4 * unit,
              )
              ..cubicTo(
                46 * unit,
                0,
                38 * unit,
                10 * unit,
                32 * unit,
                16 * unit,
              )
              ..close();
            canvas.drawPath(tail, tailPaint);
          } else {
            final tail = Path()
              ..moveTo(38 * unit, 22 * unit)
              ..cubicTo(
                62 * unit,
                18 * unit,
                72 * unit,
                4 * unit,
                64 * unit,
                -4 * unit,
              )
              ..cubicTo(
                55 * unit,
                -10 * unit,
                42 * unit,
                4 * unit,
                32 * unit,
                10 * unit,
              )
              ..close();
            canvas.drawPath(tail, tailPaint);
          }
          canvas.restore();
        }

        // 5. 头饰（少年单缕呆毛；成年按窑变分支分化羽冠 / 枭耳 / 晴冠 / 云朵呆毛）
        if (stage == PetStage.teen) {
          final tuftAngle = math.sin(pulsePhase * math.pi) * -0.08;
          canvas.save();
          canvas.translate(0, -52 * unit);
          canvas.rotate(tuftAngle);
          canvas.translate(0, 52 * unit);
          final tuft = Path()
            ..moveTo(-6 * unit, -52 * unit)
            ..cubicTo(
              -10 * unit,
              -66 * unit,
              4 * unit,
              -68 * unit,
              5 * unit,
              -52 * unit,
            )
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
      }
    }

    if (!paintFront) {
      canvas.restore();
      return;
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

    if (paintFace) {
      // 9. 柔和腮红
      _paintBlush(canvas, unit);

      // 10. 黑曜石双眸与暖琥珀雕塑圆喙
      _paintFace(canvas, unit);
    }

    // 11. 素釉晨雀专属暖琥珀胸扣微珠
    if (stage == PetStage.adult && effectivePath == 0) {
      final beadRect = Rect.fromCircle(center: Offset(0, 36 * unit), radius: 5.2 * unit);
      canvas.drawOval(
        beadRect,
        Paint()..shader = _amberBeadGradient.createShader(beadRect),
      );
    }

    // 12. 模块化微配饰由 PetAccessoryLayer 以 3D 透明 PNG 在视图层叠加，
    //     与本绘制器共用同一棵变换树，保证呼吸 / 挤压 / 视差完全同步。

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
        ..shader = _orbGlowGradient.createShader(
          Rect.fromCircle(center: orbCenter, radius: 19 * unit),
        ),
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
        ..shader = _amberBeadGradient.createShader(
          Rect.fromCircle(center: orbCenter, radius: 6.6 * unit),
        ),
    );
    // 按 youwan-rive-spec.md §4.1：listening 侧上方 3 弧微声波 / speaking 侧上方极简三点微符
    if (expression == PetMoodExpression.listening) {
      for (var i = 0; i < 3; i++) {
        final radius = (9 + i * 5.2) * unit;
        final alpha = (0.72 - i * 0.18) * (0.65 + 0.35 * math.sin((pulsePhase + i * 0.22) * math.pi * 2));
        canvas.drawArc(
          Rect.fromCircle(center: Offset(38 * unit, -52 * unit), radius: radius),
          -math.pi * 0.38,
          math.pi * 0.52,
          false,
          Paint()
            ..color = DirectionATokens.warmAmber.withValues(alpha: alpha.clamp(0.15, 0.85))
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.7 * unit
            ..strokeCap = StrokeCap.round,
        );
      }
    } else if (expression == PetMoodExpression.speaking) {
      for (var i = 0; i < 3; i++) {
        final wave = math.sin((pulsePhase * 2 + i * 0.32) * math.pi);
        final dotCenter = Offset((36 + i * 8.5) * unit, (-56 - wave * 3.2) * unit);
        canvas.drawCircle(
          dotCenter,
          (2.2 + (i == 1 ? 0.5 : 0.0)) * unit,
          Paint()
            ..color = DirectionATokens.warmAmber.withValues(
              alpha: (0.55 + 0.38 * wave.abs()).clamp(0.3, 0.92),
            ),
        );
      }
    }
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

  void _paintBlush(
    Canvas canvas,
    double unit, {
    double centerY = 4,
    double offsetX = 30,
  }) {
    final blushAlpha = switch (faceOverride) {
      PetFaceOverride.shy || PetFaceOverride.purr || PetFaceOverride.cozy => 0.56,
      PetFaceOverride.happySquint || PetFaceOverride.wink || PetFaceOverride.proud => 0.48,
      _ => expression == PetMoodExpression.happy ? 0.46 : 0.32,
    };
    for (final sign in const [-1.0, 1.0]) {
      final blushRect = Rect.fromCenter(
        center: Offset(sign * offsetX * unit, centerY * unit),
        width: 22 * unit,
        height: 13.5 * unit,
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
  }

  void _paintObsidianEye(
    Canvas canvas,
    double unit, {
    required Offset center,
    required double eyeR,
    required bool withSocketAo,
    bool sparkle = false,
    bool watery = false,
    bool focusedBrow = false,
    double browSign = 1.0,
    bool eagerUp = false,
    bool wideWow = false,
  }) {
    if (withSocketAo) {
      final aoRect = Rect.fromCircle(
        center: center + Offset(0, 1.1 * unit),
        radius: eyeR * 1.32,
      );
      canvas.drawOval(
        aoRect,
        Paint()
          ..shader = RadialGradient(
            colors: [
              const Color(0xFF3A322B).withValues(alpha: 0.24),
              const Color(0xFF3A322B).withValues(alpha: 0.0),
            ],
            stops: const [0.55, 1.0],
          ).createShader(aoRect),
      );
    }
    final eyeRect = Rect.fromCircle(center: center, radius: eyeR);
    canvas.drawOval(
      eyeRect,
      Paint()..shader = _eyeGradient.createShader(eyeRect),
    );
    if (sparkle) {
      // 四角暖白星芒瞳光，保持陶瓷高级感不杂乱
      final starCenter = center + Offset(-1.6 * unit, -1.8 * unit);
      final sr = 4.2 * unit;
      final ir = 1.2 * unit;
      final star = Path()
        ..moveTo(starCenter.dx, starCenter.dy - sr)
        ..quadraticBezierTo(starCenter.dx + ir, starCenter.dy - ir, starCenter.dx + sr, starCenter.dy)
        ..quadraticBezierTo(starCenter.dx + ir, starCenter.dy + ir, starCenter.dx, starCenter.dy + sr)
        ..quadraticBezierTo(starCenter.dx - ir, starCenter.dy + ir, starCenter.dx - sr, starCenter.dy)
        ..quadraticBezierTo(starCenter.dx - ir, starCenter.dy - ir, starCenter.dx, starCenter.dy - sr)
        ..close();
      canvas.drawPath(star, Paint()..color = const Color(0xFFFFF8EE).withValues(alpha: 0.96));
      canvas.drawCircle(
        center + Offset(2.3 * unit, 2.4 * unit),
        1.15 * unit,
        Paint()..color = const Color(0xFFF9C98E).withValues(alpha: 0.85),
      );
    } else {
      final hiOffset = eagerUp
          ? Offset(1.6 * unit, -2.8 * unit)
          : Offset(-2.2 * unit, -2.4 * unit);
      canvas.drawCircle(
        center + hiOffset,
        (wideWow ? 2.8 : 2.3) * unit,
        Paint()..color = Colors.white.withValues(alpha: 0.95),
      );
      canvas.drawCircle(
        center + Offset(2.0 * unit, 2.2 * unit),
        0.9 * unit,
        Paint()..color = Colors.white.withValues(alpha: 0.52),
      );
    }
    if (watery) {
      // 饥饿水润微晃下月牙柔光
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: eyeR * 0.72),
        math.pi * 0.16,
        math.pi * 0.68,
        false,
        Paint()
          ..color = const Color(0xFFFFF6EB).withValues(alpha: 0.62)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5 * unit
          ..strokeCap = StrokeCap.round,
      );
    }
    if (focusedBrow) {
      // 伴工态极克制微凝眉，不凶不硬
      final browPaint = Paint()
        ..color = const Color(0xFF2B2623).withValues(alpha: 0.82)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0 * unit
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(
        center + Offset(-browSign * 6.5 * unit, -eyeR - 3.6 * unit),
        center + Offset(browSign * 5.2 * unit, -eyeR - 1.6 * unit),
        browPaint,
      );
    }
  }

  void _paintFace(
    Canvas canvas,
    double unit, {
    double eyeCenterY = -6,
    double eyeDx = 21,
    double? baseEyeR,
    bool withSocketAo = false,
  }) {
    final strokePaint = Paint()
      ..color = const Color(0xFF262220)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.8 * unit
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.save();
    canvas.translate(lookOffset.dx * unit, lookOffset.dy * unit);

    final defaultR = baseEyeR ?? (stage == PetStage.baby ? 8.4 : 7.4);

    if (faceOverride == PetFaceOverride.purr ||
        faceOverride == PetFaceOverride.happySquint ||
        faceOverride == PetFaceOverride.chomp ||
        faceOverride == PetFaceOverride.cozy ||
        faceOverride == PetFaceOverride.proud ||
        (faceOverride == null && expression == PetMoodExpression.happy)) {
      for (final sign in const [-1.0, 1.0]) {
        final archLift = faceOverride == PetFaceOverride.cozy ? 5.2 : 6.5;
        final smileEye = Path()
          ..moveTo(sign * (eyeDx - 8) * unit, (eyeCenterY + 2) * unit)
          ..quadraticBezierTo(
            sign * eyeDx * unit,
            (eyeCenterY - archLift) * unit,
            sign * (eyeDx + 8) * unit,
            (eyeCenterY + 2) * unit,
          );
        canvas.drawPath(smileEye, strokePaint);
        if (faceOverride == PetFaceOverride.proud) {
          // 得意微扬眉弧
          final brow = Path()
            ..moveTo(sign * (eyeDx - 6.5) * unit, (eyeCenterY - 8.5) * unit)
            ..quadraticBezierTo(
              sign * eyeDx * unit,
              (eyeCenterY - 12.0) * unit,
              sign * (eyeDx + 6.5) * unit,
              (eyeCenterY - 9.0) * unit,
            );
          canvas.drawPath(
            brow,
            Paint()
              ..color = const Color(0xFF2B2623).withValues(alpha: 0.72)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.9 * unit
              ..strokeCap = StrokeCap.round,
          );
        }
      }
      if (faceOverride == PetFaceOverride.cozy) {
        // 暖心贴贴：右颊上方一枚极克制暖琥珀微心
        final hc = Offset((eyeDx + 16) * unit, (eyeCenterY - 12) * unit);
        final heart = Path()
          ..moveTo(hc.dx, hc.dy + 3.2 * unit)
          ..cubicTo(hc.dx - 5.2 * unit, hc.dy - 0.5 * unit, hc.dx - 4.4 * unit, hc.dy - 5.6 * unit, hc.dx, hc.dy - 2.2 * unit)
          ..cubicTo(hc.dx + 4.4 * unit, hc.dy - 5.6 * unit, hc.dx + 5.2 * unit, hc.dy - 0.5 * unit, hc.dx, hc.dy + 3.2 * unit)
          ..close();
        canvas.drawPath(heart, Paint()..color = DirectionATokens.warmAmber.withValues(alpha: 0.85));
      }
    } else if (faceOverride == PetFaceOverride.wink) {
      // 俏皮眨单眼：左黑曜石亮瞳 + 右弯月笑眼
      _paintObsidianEye(
        canvas,
        unit,
        center: Offset(-eyeDx * unit, eyeCenterY * unit),
        eyeR: defaultR * unit,
        withSocketAo: withSocketAo,
      );
      final rightWink = Path()
        ..moveTo((eyeDx - 8) * unit, (eyeCenterY + 1.5) * unit)
        ..quadraticBezierTo(
          eyeDx * unit,
          (eyeCenterY - 6.2) * unit,
          (eyeDx + 8) * unit,
          (eyeCenterY + 1.5) * unit,
        );
      canvas.drawPath(rightWink, strokePaint);
    } else if (faceOverride == PetFaceOverride.shy) {
      final leftChevron = Path()
        ..moveTo(-(eyeDx + 7) * unit, (eyeCenterY - 3) * unit)
        ..lineTo(-(eyeDx - 5) * unit, (eyeCenterY + 1) * unit)
        ..lineTo(-(eyeDx + 7) * unit, (eyeCenterY + 5) * unit);
      final rightChevron = Path()
        ..moveTo((eyeDx + 7) * unit, (eyeCenterY - 3) * unit)
        ..lineTo((eyeDx - 5) * unit, (eyeCenterY + 1) * unit)
        ..lineTo((eyeDx + 7) * unit, (eyeCenterY + 5) * unit);
      canvas.drawPath(leftChevron, strokePaint);
      canvas.drawPath(rightChevron, strokePaint);
    } else if (faceOverride == PetFaceOverride.dizzy) {
      // 晕乎乎极简双旋涡眼（2 圈阿基米德螺线，克制细腻）
      final spiralPaint = Paint()
        ..color = const Color(0xFF262220)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.1 * unit
        ..strokeCap = StrokeCap.round;
      for (final sign in const [-1.0, 1.0]) {
        final cx = sign * eyeDx * unit;
        final cy = eyeCenterY * unit;
        final spiral = Path();
        for (var step = 0; step <= 26; step++) {
          final theta = step * 0.42 * sign;
          final r = (step / 26.0) * 6.8 * unit;
          final px = cx + math.cos(theta) * r;
          final py = cy + math.sin(theta) * r;
          if (step == 0) {
            spiral.moveTo(px, py);
          } else {
            spiral.lineTo(px, py);
          }
        }
        canvas.drawPath(spiral, spiralPaint);
      }
    } else if (faceOverride == PetFaceOverride.drowsy) {
      // 犯困打哈欠：柔滑半眯上平弧眼 + 暖灰小睡纹
      for (final sign in const [-1.0, 1.0]) {
        final drowsyArc = Path()
          ..moveTo(sign * (eyeDx - 7.5) * unit, (eyeCenterY - 1.5) * unit)
          ..quadraticBezierTo(
            sign * eyeDx * unit,
            (eyeCenterY + 3.2) * unit,
            sign * (eyeDx + 7.5) * unit,
            (eyeCenterY - 1.5) * unit,
          );
        canvas.drawPath(drowsyArc, strokePaint);
      }
    } else if (expression == PetMoodExpression.sleepy || isBlinking) {
      for (final sign in const [-1.0, 1.0]) {
        final eyeArc = Path()
          ..moveTo(sign * (eyeDx - 8) * unit, eyeCenterY * unit)
          ..quadraticBezierTo(
            sign * eyeDx * unit,
            (eyeCenterY + 5) * unit,
            sign * (eyeDx + 8) * unit,
            eyeCenterY * unit,
          );
        canvas.drawPath(eyeArc, strokePaint);
      }
    } else if (expression == PetMoodExpression.sick) {
      for (final sign in const [-1.0, 1.0]) {
        final ex = sign * eyeDx * unit;
        final ey = eyeCenterY * unit;
        canvas.drawLine(
          Offset(ex - 5 * unit, ey - 4 * unit),
          Offset(ex + 5 * unit, ey + 4 * unit),
          strokePaint,
        );
        canvas.drawLine(
          Offset(ex + 5 * unit, ey - 4 * unit),
          Offset(ex - 5 * unit, ey + 4 * unit),
          strokePaint,
        );
      }
    } else {
      final isSparkle = faceOverride == PetFaceOverride.sparkle;
      final isWow = faceOverride == PetFaceOverride.wow;
      final isHungry = faceOverride == null && expression == PetMoodExpression.hungry;
      final isWorking = faceOverride == null && expression == PetMoodExpression.working;
      final isWaiting = faceOverride == null && expression == PetMoodExpression.waitingDecision;
      final eyeR = (isWow || isSparkle || isHungry ? defaultR + 0.9 : defaultR) * unit;
      for (final sign in const [-1.0, 1.0]) {
        _paintObsidianEye(
          canvas,
          unit,
          center: Offset(sign * eyeDx * unit, eyeCenterY * unit),
          eyeR: eyeR,
          withSocketAo: withSocketAo,
          sparkle: isSparkle,
          watery: isHungry,
          focusedBrow: isWorking,
          browSign: sign,
          eagerUp: isWaiting,
          wideWow: isWow,
        );
      }
    }

    // 暖琥珀雕塑小喙（在 3D 陶瓷体上叠加极柔下缘接触投影，保证立体嵌合感）
    final beakY = eyeCenterY + 7.2;
    if (withSocketAo) {
      final beakAo = Rect.fromCenter(
        center: Offset(0, (beakY + 1.8) * unit),
        width: 15.5 * unit,
        height: 10.5 * unit,
      );
      canvas.drawOval(
        beakAo,
        Paint()
          ..shader = RadialGradient(
            colors: [
              const Color(0xFF3F2815).withValues(alpha: 0.22),
              const Color(0xFF3F2815).withValues(alpha: 0.0),
            ],
          ).createShader(beakAo),
      );
    }

    final beakRect = Rect.fromCenter(
      center: Offset(0, beakY * unit),
      width: 15.5 * unit,
      height: 13.5 * unit,
    );
    final beakPaint = Paint()..shader = _beakGradient.createShader(beakRect);

    final isOpenBeak = faceOverride == PetFaceOverride.wow ||
        faceOverride == PetFaceOverride.chomp ||
        faceOverride == PetFaceOverride.drowsy ||
        (faceOverride == null &&
            (expression == PetMoodExpression.hungry ||
                expression == PetMoodExpression.speaking));

    if (isOpenBeak) {
      final openR = faceOverride == PetFaceOverride.drowsy ? 5.0 : 5.8;
      canvas.drawCircle(Offset(0, (beakY + 2.2) * unit), openR * unit, beakPaint);
    } else {
      final beakPath = Path()
        ..moveTo(-7.2 * unit, (beakY - 2.6) * unit)
        ..cubicTo(
          -3.8 * unit,
          (beakY - 6.8) * unit,
          3.8 * unit,
          (beakY - 6.8) * unit,
          7.2 * unit,
          (beakY - 2.6) * unit,
        )
        ..cubicTo(
          4.8 * unit,
          (beakY + 3.4) * unit,
          1.9 * unit,
          (beakY + 5.2) * unit,
          0,
          (beakY + 5.2) * unit,
        )
        ..cubicTo(
          -1.9 * unit,
          (beakY + 5.2) * unit,
          -4.8 * unit,
          (beakY + 3.4) * unit,
          -7.2 * unit,
          (beakY - 2.6) * unit,
        )
        ..close();
      canvas.drawPath(beakPath, beakPaint);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(-1.9 * unit, (beakY - 3.3) * unit),
          width: 4.5 * unit,
          height: 2.1 * unit,
        ),
        Paint()..color = const Color(0xFFFFE6C4).withValues(alpha: 0.74),
      );
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant MatteCeramicPetPainter oldDelegate) {
    if (oldDelegate.layer != layer ||
        oldDelegate.use3dBodyBackdrop != use3dBodyBackdrop) {
      return true;
    }
    final commonChanged =
        oldDelegate.expression != expression ||
        oldDelegate.stage != stage ||
        oldDelegate.isDarkCanvas != isDarkCanvas ||
        oldDelegate.evolutionPath != evolutionPath;
    if (commonChanged) return true;

    if (layer == CeramicPetPaintLayer.staticForeground ||
        layer == CeramicPetPaintLayer.faceOnly) {
      // 静态前景层与活体五官层完全不依赖 pulsePhase 与 ascensionTier，呼吸期间 0 重绘
      return oldDelegate.isBlinking != isBlinking ||
          oldDelegate.faceOverride != faceOverride ||
          oldDelegate.lookOffset != lookOffset;
    }

    if (layer == CeramicPetPaintLayer.dynamicBack) {
      if (!hasDynamicBackContent && !oldDelegate.hasDynamicBackContent) {
        return false;
      }
      return oldDelegate.ascensionTier != ascensionTier ||
          oldDelegate.pulsePhase != pulsePhase;
    }

    return oldDelegate.isBlinking != isBlinking ||
        oldDelegate.pulsePhase != pulsePhase ||
        oldDelegate.faceOverride != faceOverride ||
        oldDelegate.lookOffset != lookOffset ||
        oldDelegate.ascensionTier != ascensionTier;
  }
}
