import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../protocol/growth_catalog.dart';
import '../protocol/models.dart';
import '../theme/direction_a_theme.dart';

/// 陶瓷窑印等级徽标（客厅等级条、成长档案头与晋升铭牌共用）
///
/// 优先渲染 3D 棚拍实体勋章（`assets/medals/medal_0~6.png`），并带一层克制的柔和底影；
/// 资源缺失时自动回落到 [LevelCrestPainter] 纯矢量窑印，保证极端环境零报错。
class LevelCrestBadge extends StatelessWidget {
  const LevelCrestBadge({
    super.key,
    required this.stage,
    this.evolutionPath = 0,
    this.ascensionTier = 0,
    this.size = 28.0,
  });

  final PetStage stage;
  final int evolutionPath;
  final int ascensionTier;
  final double size;

  /// 7 枚 3D 实体勋章与成长阶段 / 阶位的对应关系：
  /// 0 暖釉瓷蛋 / 1 初生雏雀 / 2 少年团雀 / 3 成年窑变 / 4 釉华 / 5 器灵 / 6 传世
  static int medalIndexFor({
    required PetStage stage,
    required int ascensionTier,
  }) {
    return switch (stage) {
      PetStage.egg => 0,
      PetStage.baby => 1,
      PetStage.teen => 2,
      PetStage.adult => (ascensionTier.clamp(0, 3)) + 3,
    };
  }

  static String medalAssetFor({
    required PetStage stage,
    required int ascensionTier,
  }) =>
      'assets/medals/medal_${medalIndexFor(stage: stage, ascensionTier: ascensionTier)}.png';

  @override
  Widget build(BuildContext context) {
    final asset = medalAssetFor(stage: stage, ascensionTier: ascensionTier);
    return Semantics(
      label: '等级徽标 ${_stageLabel()}',
      image: true,
      child: SizedBox(
        width: size,
        height: size,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: DirectionATokens.graphiteInk.withValues(alpha: 0.14),
                blurRadius: size * 0.22,
                offset: Offset(0, size * 0.06),
              ),
            ],
          ),
          child: Image.asset(
            asset,
            key: ValueKey('level_crest_medal_$asset'),
            fit: BoxFit.contain,
            filterQuality: FilterQuality.high,
            gaplessPlayback: true,
            errorBuilder: (context, error, stackTrace) => CustomPaint(
              painter: LevelCrestPainter(
                stage: stage,
                evolutionPath: evolutionPath,
                ascensionTier: ascensionTier,
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _stageLabel() {
    if (stage != PetStage.adult) {
      return GrowthCatalog.stageName(stage.riveIndex);
    }
    if (ascensionTier >= 1) return GrowthCatalog.tierName(ascensionTier);
    return GrowthCatalog.stageName(stage.riveIndex);
  }
}

/// 陶瓷窑印矢量绘制器：以 28dp 为基准坐标系等比缩放
class LevelCrestPainter extends CustomPainter {
  LevelCrestPainter({
    required this.stage,
    required this.evolutionPath,
    required this.ascensionTier,
  });

  final PetStage stage;
  final int evolutionPath;
  final int ascensionTier;

  static const Color _amber = DirectionATokens.warmAmber;
  static const Color _ink = DirectionATokens.graphiteInk;
  static const Color _stone = DirectionATokens.mutedStone;
  static const Color _mist = DirectionATokens.warmMist;
  static const Color _porcelainShade = Color(0xFFF4F1EA);

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.shortestSide / 28.0;
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - unit * 0.6;

    if (stage == PetStage.egg) {
      _paintEgg(canvas, center, radius, unit);
      return;
    }
    if (stage == PetStage.baby) {
      _paintBaby(canvas, center, radius, unit);
      return;
    }
    if (stage == PetStage.teen) {
      _paintTeen(canvas, center, radius, unit);
      return;
    }
    switch (ascensionTier) {
      case 0:
        _paintAdultKiln(canvas, center, radius, unit);
        break;
      case 1:
        _paintGlazeBloom(canvas, center, radius, unit);
        break;
      case 2:
        _paintVesselSpirit(canvas, center, radius, unit);
        break;
      default:
        _paintHeirloom(canvas, center, radius, unit);
    }
  }

  // 1. LV.1 暖釉瓷蛋：暖雾灰卵形 + 细线环 + 一道极简微裂折线
  void _paintEgg(Canvas canvas, Offset center, double radius, double unit) {
    final oval = Rect.fromCenter(
      center: center,
      width: radius * 1.62,
      height: radius * 1.9,
    );
    canvas.drawOval(
      oval,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.35, -0.45),
          radius: 1.0,
          colors: [Color(0xFFF3EFE7), _mist],
        ).createShader(oval),
    );
    canvas.drawOval(
      oval.deflate(unit),
      _stroke(DirectionATokens.charcoalSub.withValues(alpha: 0.18), 0.9 * unit),
    );
    final crack = Path()
      ..moveTo(center.dx - 2.6 * unit, center.dy - 4.0 * unit)
      ..lineTo(center.dx - 0.9 * unit, center.dy - 1.4 * unit)
      ..lineTo(center.dx + 1.4 * unit, center.dy - 0.2 * unit)
      ..lineTo(center.dx + 0.4 * unit, center.dy + 2.6 * unit);
    canvas.drawPath(
      crack,
      _stroke(_stone.withValues(alpha: 0.62), 0.8 * unit),
    );
  }

  // 2. LV.2–4 初生雏雀：素瓷白底 + 单圈细环 + 暖琥珀萌芽圆点
  void _paintBaby(Canvas canvas, Offset center, double radius, double unit) {
    _paintPorcelainBase(canvas, center, radius);
    canvas.drawCircle(
      center,
      radius - 0.7 * unit,
      _stroke(DirectionATokens.charcoalSub.withValues(alpha: 0.16), 0.9 * unit),
    );
    canvas.drawCircle(
      center.translate(0, 0.4 * unit),
      2.0 * unit,
      Paint()..color = _amber,
    );
  }

  // 3. LV.5–9 少年团雀：素瓷白底 + 深石墨细环 + 顶部小羽弧 + 暖琥珀芯点
  void _paintTeen(Canvas canvas, Offset center, double radius, double unit) {
    _paintPorcelainBase(canvas, center, radius);
    canvas.drawCircle(
      center,
      radius - 0.7 * unit,
      _stroke(_ink.withValues(alpha: 0.58), 1.0 * unit),
    );
    canvas.drawArc(
      Rect.fromCircle(center: center.translate(0, -3.4 * unit), radius: 4.2 * unit),
      math.pi * 1.12,
      math.pi * 0.76,
      false,
      _stroke(_amber.withValues(alpha: 0.62), 0.95 * unit),
    );
    canvas.drawCircle(
      center.translate(0, 0.8 * unit),
      1.9 * unit,
      Paint()..color = _amber,
    );
  }

  // 4. LV.10–14 成年窑变：双线同心环 + 按窑变分支区分的极简微符号 + 暖琥珀内芯
  void _paintAdultKiln(Canvas canvas, Offset center, double radius, double unit) {
    _paintPorcelainBase(canvas, center, radius);
    canvas.drawCircle(
      center,
      radius - 0.7 * unit,
      _stroke(_ink.withValues(alpha: 0.62), 0.9 * unit),
    );
    canvas.drawCircle(
      center,
      radius - 3.0 * unit,
      _stroke(_ink.withValues(alpha: 0.24), 0.7 * unit),
    );

    final symbolPaint = _stroke(_amber.withValues(alpha: 0.88), 0.9 * unit);
    // 小尺寸下微符号略微放大，保证 28dp 徽标内仍可辨识
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(1.14);
    canvas.translate(-center.dx, -center.dy);
    switch (evolutionPath.clamp(0, 3)) {
      case 0:
        _paintTwinFeathers(canvas, center, unit, symbolPaint);
      case 1:
        _paintTwinEarTufts(canvas, center, unit, symbolPaint);
      case 2:
        _paintKintsugiArc(canvas, center, unit, symbolPaint);
      default:
        _paintSoftCloud(canvas, center, unit, symbolPaint);
    }
    canvas.restore();
    canvas.drawCircle(center, 1.5 * unit, Paint()..color = _amber);
  }

  // 素釉 · 晨雀：双羽弧
  void _paintTwinFeathers(
    Canvas canvas,
    Offset center,
    double unit,
    Paint paint,
  ) {
    for (final side in const [-1.0, 1.0]) {
      final path = Path()
        ..moveTo(center.dx + side * 0.6 * unit, center.dy + 3.0 * unit)
        ..quadraticBezierTo(
          center.dx + side * 4.2 * unit,
          center.dy + 1.0 * unit,
          center.dx + side * 2.4 * unit,
          center.dy - 3.2 * unit,
        );
      canvas.drawPath(path, paint);
    }
  }

  // 墨窑 · 守夜枭雀：双小耳簇
  void _paintTwinEarTufts(
    Canvas canvas,
    Offset center,
    double unit,
    Paint paint,
  ) {
    for (final side in const [-1.0, 1.0]) {
      final path = Path()
        ..moveTo(center.dx + side * 4.0 * unit, center.dy - 1.8 * unit)
        ..lineTo(center.dx + side * 2.8 * unit, center.dy - 6.0 * unit)
        ..lineTo(center.dx + side * 1.2 * unit, center.dy - 2.4 * unit);
      canvas.drawPath(path, paint);
    }
  }

  // 金缮 · 晴冠雀：柔弧 + 一道金缮细纹
  void _paintKintsugiArc(
    Canvas canvas,
    Offset center,
    double unit,
    Paint paint,
  ) {
    final path = Path()
      ..moveTo(center.dx - 4.6 * unit, center.dy + 3.0 * unit)
      ..quadraticBezierTo(
        center.dx - 0.8 * unit,
        center.dy + 4.2 * unit,
        center.dx + 4.6 * unit,
        center.dy - 2.8 * unit,
      );
    canvas.drawPath(path, paint);
    canvas.drawLine(
      Offset(center.dx - 2.2 * unit, center.dy + 1.2 * unit),
      Offset(center.dx - 3.0 * unit, center.dy + 3.6 * unit),
      paint,
    );
  }

  // 云团 · 静眠雀：软云弧
  void _paintSoftCloud(
    Canvas canvas,
    Offset center,
    double unit,
    Paint paint,
  ) {
    final path = Path()
      ..moveTo(center.dx - 4.8 * unit, center.dy + 2.2 * unit)
      ..quadraticBezierTo(
        center.dx - 3.4 * unit,
        center.dy - 1.8 * unit,
        center.dx - 1.3 * unit,
        center.dy - 0.1 * unit,
      )
      ..quadraticBezierTo(
        center.dx - 0.3 * unit,
        center.dy - 3.0 * unit,
        center.dx + 1.4 * unit,
        center.dy - 0.1 * unit,
      )
      ..quadraticBezierTo(
        center.dx + 3.4 * unit,
        center.dy - 1.8 * unit,
        center.dx + 4.8 * unit,
        center.dy + 2.2 * unit,
      );
    canvas.drawPath(path, paint);
  }

  // 5. LV.15–19 釉华：浅暖琥珀柔光底 + 双线瓷环 + 四向十字釉芒 + 暖琥珀内环
  void _paintGlazeBloom(Canvas canvas, Offset center, double radius, double unit) {
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.25, -0.35),
          radius: 1.0,
          colors: [
            Colors.white,
            _amber.withValues(alpha: 0.14),
            _amber.withValues(alpha: 0.30),
          ],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );
    canvas.drawCircle(
      center,
      radius - 0.7 * unit,
      _stroke(Colors.white.withValues(alpha: 0.92), 1.1 * unit),
    );
    canvas.drawCircle(
      center,
      radius - 2.8 * unit,
      _stroke(_amber.withValues(alpha: 0.42), 0.7 * unit),
    );
    final rayPaint = _stroke(_amber.withValues(alpha: 0.58), 0.7 * unit);
    for (var i = 0; i < 4; i++) {
      final angle = math.pi / 2 * i;
      final direction = Offset(math.cos(angle), math.sin(angle));
      canvas.drawLine(
        center + direction * (4.6 * unit),
        center + direction * (7.4 * unit),
        rayPaint,
      );
    }
    canvas.drawCircle(
      center,
      3.9 * unit,
      _stroke(_amber.withValues(alpha: 0.85), 1.0 * unit),
    );
    canvas.drawCircle(center, 1.4 * unit, Paint()..color = _amber);
  }

  // 6. LV.20–29 器灵：深石墨印章底 + 暖琥珀星环双轨 + 暖琥珀亮核
  void _paintVesselSpirit(
    Canvas canvas,
    Offset center,
    double radius,
    double unit,
  ) {
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.3, -0.4),
          radius: 1.1,
          colors: [Color(0xFF2B2825), _ink, Color(0xFF0E0D0C)],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );
    canvas.drawCircle(
      center,
      radius - 0.8 * unit,
      _stroke(_amber.withValues(alpha: 0.9), 1.0 * unit),
    );
    canvas.drawCircle(
      center,
      radius - 3.4 * unit,
      _stroke(_amber.withValues(alpha: 0.5), 0.7 * unit),
    );
    final notchPaint = Paint()..color = _amber.withValues(alpha: 0.75);
    for (var i = 0; i < 4; i++) {
      final angle = math.pi / 4 + math.pi / 2 * i;
      canvas.drawCircle(
        center +
            Offset(math.cos(angle), math.sin(angle)) * (radius - 2.1 * unit),
        0.7 * unit,
        notchPaint,
      );
    }
    canvas.drawCircle(
      center,
      4.8 * unit,
      Paint()
        ..shader = RadialGradient(
          colors: [_amber.withValues(alpha: 0.55), _amber.withValues(alpha: 0)],
        ).createShader(
          Rect.fromCircle(center: center, radius: 4.8 * unit),
        ),
    );
    canvas.drawCircle(center, 2.0 * unit, Paint()..color = _amber);
  }

  // 7. LV.30+ 传世：深石墨磨砂底 + 渐变双环高光 + 四角微星芒 + 顶部羽冠印记
  void _paintHeirloom(Canvas canvas, Offset center, double radius, double unit) {
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2D2A27), _ink, Color(0xFF121110)],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );
    final ringRect = Rect.fromCircle(center: center, radius: radius);
    final ringShader = SweepGradient(
      colors: [
        _amber,
        _amber.withValues(alpha: 0.32),
        _amber,
        _amber.withValues(alpha: 0.6),
        _amber,
      ],
      stops: const [0.0, 0.25, 0.5, 0.75, 1.0],
    ).createShader(ringRect);
    canvas.drawCircle(
      center,
      radius - 0.8 * unit,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1 * unit
        ..shader = ringShader,
    );
    canvas.drawCircle(
      center,
      radius - 3.2 * unit,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7 * unit
        ..shader = ringShader,
    );

    // 四角微星芒
    final starPaint = Paint()..color = _amber.withValues(alpha: 0.82);
    final starDistance = (radius - 5.0 * unit) * 0.72;
    for (final direction in const [
      Offset(1, 1),
      Offset(1, -1),
      Offset(-1, 1),
      Offset(-1, -1),
    ]) {
      final normalized = direction / direction.distance;
      _drawSparkle(
        canvas,
        center + normalized * starDistance,
        1.15 * unit,
        starPaint,
      );
    }

    // 顶部羽冠印记
    final crownPaint = _stroke(_amber.withValues(alpha: 0.85), 0.8 * unit);
    final crownBase = center.translate(0, -5.6 * unit);
    canvas.drawLine(crownBase, crownBase.translate(0, -3.0 * unit), crownPaint);
    canvas.drawLine(
      crownBase.translate(-3.0 * unit, 1.2 * unit),
      crownBase.translate(-1.6 * unit, -1.8 * unit),
      crownPaint,
    );
    canvas.drawLine(
      crownBase.translate(3.0 * unit, 1.2 * unit),
      crownBase.translate(1.6 * unit, -1.8 * unit),
      crownPaint,
    );

    canvas.drawCircle(center, 1.5 * unit, Paint()..color = _amber);
  }

  void _paintPorcelainBase(Canvas canvas, Offset center, double radius) {
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.35, -0.45),
          radius: 1.0,
          colors: [Colors.white, _porcelainShade],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );
  }

  void _drawSparkle(Canvas canvas, Offset center, double size, Paint paint) {
    final path = Path()
      ..moveTo(center.dx, center.dy - size)
      ..quadraticBezierTo(
        center.dx,
        center.dy,
        center.dx + size,
        center.dy,
      )
      ..quadraticBezierTo(
        center.dx,
        center.dy,
        center.dx,
        center.dy + size,
      )
      ..quadraticBezierTo(
        center.dx,
        center.dy,
        center.dx - size,
        center.dy,
      )
      ..quadraticBezierTo(
        center.dx,
        center.dy,
        center.dx,
        center.dy - size,
      )
      ..close();
    canvas.drawPath(path, paint);
  }

  Paint _stroke(Color color, double width) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..color = color;

  @override
  bool shouldRepaint(covariant LevelCrestPainter oldDelegate) =>
      oldDelegate.stage != stage ||
      oldDelegate.evolutionPath != evolutionPath ||
      oldDelegate.ascensionTier != ascensionTier;
}
