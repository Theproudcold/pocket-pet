import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../protocol/models.dart';
import '../theme/direction_a_theme.dart';

// 四条窑变成年外观与阶位光韵的模块化绘制器
// 几何与色值严格取自 design/pet-concepts/evolution-paths-v1.html 与 youwan-rive-spec.md §2 双底光影 Tokens。

/// 单条窑变分支在瓷白 / 纯黑两种底色下的材质调色板
class EvolutionPalette {
  const EvolutionPalette({
    required this.path,
    required this.bodyColors,
    required this.bodyStops,
    required this.wingColors,
    required this.tailColors,
    required this.isInk,
  });

  final int path;
  final List<Color> bodyColors;
  final List<double> bodyStops;
  final List<Color> wingColors;
  final List<Color> tailColors;
  final bool isInk;

  static const EvolutionPalette _fallback = EvolutionPalette(
    path: 0,
    bodyColors: [Color(0xFFFFFFFF), Color(0xFFF8F5EF), Color(0xFFE4DCD0), Color(0xFFC8BDB0)],
    bodyStops: [0.0, 0.45, 0.80, 1.0],
    wingColors: [Color(0xFFFAF8F4), Color(0xFFEAE2D6), Color(0xFFCEC3B3)],
    tailColors: [Color(0xFFE5DDD1), Color(0xFFBCAE9D)],
    isInk: false,
  );

  /// 按窑变路径返回材质；生病态统一回落为中性雾灰，不叠加窑变色。
  static EvolutionPalette of(
    int path, {
    required bool isDarkCanvas,
    required bool isSick,
  }) {
    if (isSick) {
      final body = isDarkCanvas
          ? const [Color(0xFFEFEFED), Color(0xFFD4D2CE), Color(0xFF9F9D98), Color(0xFF64625E)]
          : const [Color(0xFFF5F4F2), Color(0xFFE7E5E1), Color(0xFFD3D0CB), Color(0xFFB8B4AE)];
      return EvolutionPalette(
        path: path,
        bodyColors: body,
        bodyStops: const [0.0, 0.45, 0.80, 1.0],
        wingColors: isDarkCanvas
            ? const [Color(0xFFF4EFE6), Color(0xFFC8BFB2), Color(0xFF7D7469)]
            : const [Color(0xFFFAF8F4), Color(0xFFEAE2D6), Color(0xFFCEC3B3)],
        tailColors: isDarkCanvas
            ? const [Color(0xFFC8BFB2), Color(0xFF696158)]
            : const [Color(0xFFE5DDD1), Color(0xFFBCAE9D)],
        isInk: false,
      );
    }

    switch (path) {
      case 1:
        return EvolutionPalette(
          path: 1,
          bodyColors: isDarkCanvas
              ? const [Color(0xFFF7F4EE), Color(0xFFDBD5CC), Color(0xFF9B9389), Color(0xFF5A544E)]
              : const [Color(0xFFFAF8F5), Color(0xFFEAE5DE), Color(0xFFCCC4BA), Color(0xFF9E968D)],
          bodyStops: isDarkCanvas
              ? const [0.0, 0.52, 0.84, 1.0]
              : const [0.0, 0.56, 0.86, 1.0],
          wingColors: isDarkCanvas
              ? const [Color(0xFF9A938B), Color(0xFF5D5751), Color(0xFF2D2A27)]
              : const [Color(0xFF8A847D), Color(0xFF57524C), Color(0xFF332F2C)],
          tailColors: isDarkCanvas
              ? const [Color(0xFF9A938B), Color(0xFF2D2A27)]
              : const [Color(0xFF8A847D), Color(0xFF332F2C)],
          isInk: true,
        );
      case 2:
        return EvolutionPalette(
          path: 2,
          bodyColors: isDarkCanvas
              ? const [Color(0xFFFFFBF2), Color(0xFFF1E4CF), Color(0xFFC6B194), Color(0xFF82705A)]
              : const [Color(0xFFFFFDF8), Color(0xFFFAF1E3), Color(0xFFE9D8C0), Color(0xFFD2BC9E)],
          bodyStops: isDarkCanvas
              ? const [0.0, 0.46, 0.80, 1.0]
              : const [0.0, 0.48, 0.82, 1.0],
          wingColors: isDarkCanvas
              ? const [Color(0xFFF1E4CF), Color(0xFFC6B194), Color(0xFF82705A)]
              : const [Color(0xFFFAF1E3), Color(0xFFE9D8C0), Color(0xFFD2BC9E)],
          tailColors: isDarkCanvas
              ? const [Color(0xFFE9D8C0), Color(0xFF82705A)]
              : const [Color(0xFFFAF1E3), Color(0xFFD2BC9E)],
          isInk: false,
        );
      case 3:
        return EvolutionPalette(
          path: 3,
          bodyColors: isDarkCanvas
              ? const [Color(0xFFFFFFFF), Color(0xFFECEAE4), Color(0xFFBCB8B0), Color(0xFF76726B)]
              : const [Color(0xFFFFFFFF), Color(0xFFF5F3EF), Color(0xFFE3DFD8), Color(0xFFCFCAC1)],
          bodyStops: isDarkCanvas
              ? const [0.0, 0.52, 0.82, 1.0]
              : const [0.0, 0.55, 0.86, 1.0],
          wingColors: isDarkCanvas
              ? const [Color(0xFFF4EFE6), Color(0xFFC8BFB2), Color(0xFF7D7469)]
              : const [Color(0xFFFAF8F4), Color(0xFFEAE2D6), Color(0xFFCEC3B3)],
          tailColors: isDarkCanvas
              ? const [Color(0xFFC8BFB2), Color(0xFF696158)]
              : const [Color(0xFFE5DDD1), Color(0xFFBCAE9D)],
          isInk: false,
        );
      default:
        if (isDarkCanvas) {
          return const EvolutionPalette(
            path: 0,
            bodyColors: [Color(0xFFFFFFFF), Color(0xFFEFEAE1), Color(0xFFBEB5A8), Color(0xFF746B60)],
            bodyStops: [0.0, 0.44, 0.78, 1.0],
            wingColors: [Color(0xFFF4EFE6), Color(0xFFC8BFB2), Color(0xFF7D7469)],
            tailColors: [Color(0xFFC8BFB2), Color(0xFF696158)],
            isInk: false,
          );
        }
        return _fallback;
    }
  }
}

/// 成年主身轮廓：云团静眠雀更圆扁软糯，其余沿用微梨形团雀
Path adultBodyPath(double unit, int path) {
  if (path == 3) {
    return Path()
      ..moveTo(-62 * unit, 8 * unit)
      ..cubicTo(-62 * unit, -30 * unit, -36 * unit, -48 * unit, 0, -48 * unit)
      ..cubicTo(36 * unit, -48 * unit, 62 * unit, -30 * unit, 62 * unit, 8 * unit)
      ..cubicTo(62 * unit, 40 * unit, 38 * unit, 50 * unit, 0, 50 * unit)
      ..cubicTo(-38 * unit, 50 * unit, -62 * unit, 40 * unit, -62 * unit, 8 * unit)
      ..close();
  }
  return Path()
    ..moveTo(-56 * unit, 4 * unit)
    ..cubicTo(-56 * unit, -38 * unit, -32 * unit, -56 * unit, 0, -56 * unit)
    ..cubicTo(32 * unit, -56 * unit, 56 * unit, -38 * unit, 56 * unit, 4 * unit)
    ..cubicTo(56 * unit, 40 * unit, 34 * unit, 54 * unit, 0, 54 * unit)
    ..cubicTo(-34 * unit, 54 * unit, -56 * unit, 40 * unit, -56 * unit, 4 * unit)
    ..close();
}

/// 成年头饰：双簇羽冠 / 雕塑枭耳 + 星环 / 三瓣晴冠 / 柔卷云朵呆毛
void paintAdultHeadpiece(
  Canvas canvas,
  double unit,
  int path, {
  required Paint bodyPaint,
  required Paint inkPaint,
  required bool isDarkCanvas,
  required double pulsePhase,
}) {
  final sway = math.sin(pulsePhase * math.pi) * -0.06;
  canvas.save();
  canvas.translate(0, -52 * unit);
  canvas.rotate(sway);
  canvas.translate(0, 52 * unit);

  switch (path) {
    case 1:
      // 雕塑小枭耳（墨窑灰釉）
      final leftEar = Path()
        ..moveTo(-42 * unit, -30 * unit)
        ..cubicTo(-48 * unit, -60 * unit, -32 * unit, -66 * unit, -16 * unit, -46 * unit)
        ..close();
      final rightEar = Path()
        ..moveTo(42 * unit, -30 * unit)
        ..cubicTo(48 * unit, -60 * unit, 32 * unit, -66 * unit, 16 * unit, -46 * unit)
        ..close();
      canvas.drawPath(leftEar, inkPaint);
      canvas.drawPath(rightEar, inkPaint);
    case 2:
      // 舒展三瓣晴冠
      final crown = Path()
        ..moveTo(-16 * unit, -49 * unit)
        ..cubicTo(-26 * unit, -68 * unit, -10 * unit, -74 * unit, -2 * unit, -56 * unit)
        ..cubicTo(0, -76 * unit, 12 * unit, -75 * unit, 10 * unit, -56 * unit)
        ..cubicTo(20 * unit, -70 * unit, 30 * unit, -62 * unit, 18 * unit, -48 * unit)
        ..close();
      canvas.drawPath(crown, bodyPaint);
      final budRect = Rect.fromCircle(center: Offset(4 * unit, -70 * unit), radius: 3.4 * unit);
      canvas.drawOval(
        budRect,
        Paint()
          ..shader = const RadialGradient(
            center: Alignment(-0.3, -0.35),
            colors: [Color(0xFFFDE3BC), Color(0xFFE3853C), Color(0xFFA14B16)],
          ).createShader(budRect),
      );
    case 3:
      // 柔卷云朵呆毛
      final curly = Path()
        ..moveTo(-12 * unit, -46 * unit)
        ..cubicTo(-22 * unit, -64 * unit, 4 * unit, -68 * unit, 6 * unit, -52 * unit)
        ..cubicTo(12 * unit, -58 * unit, 20 * unit, -52 * unit, 12 * unit, -45 * unit)
        ..close();
      canvas.drawPath(curly, bodyPaint);
    default:
      // 标准白瓷双簇羽冠
      final tuft = Path()
        ..moveTo(-9 * unit, -52 * unit)
        ..cubicTo(-15 * unit, -69 * unit, -1 * unit, -73 * unit, 4 * unit, -58 * unit)
        ..cubicTo(10 * unit, -68 * unit, 19 * unit, -62 * unit, 12 * unit, -50 * unit)
        ..close();
      canvas.drawPath(tuft, bodyPaint);
  }
  canvas.restore();

  if (path == 1) {
    paintStarHalo(canvas, unit, pulsePhase: pulsePhase);
  }
}

/// 墨窑守夜枭雀头顶暖琥珀微星环（瓷白 / 纯黑双底均清晰）
void paintStarHalo(Canvas canvas, double unit, {required double pulsePhase}) {
  final center = Offset(2 * unit, (-80 - pulsePhase * 3) * unit);
  final haloRadius = 10.5 * unit;
  canvas.drawCircle(
    center,
    haloRadius,
    Paint()
      ..color = DirectionATokens.warmAmber.withValues(alpha: 0.48)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6 * unit,
  );
  // 星环上的两颗微尘
  for (final angle in const [-0.9, 2.3]) {
    canvas.drawCircle(
      center + Offset(math.cos(angle), math.sin(angle)) * haloRadius,
      1.15 * unit,
      Paint()..color = const Color(0xFFF3C38E).withValues(alpha: 0.9),
    );
  }
  final orbRect = Rect.fromCircle(center: center, radius: 4.5 * unit);
  canvas.drawOval(
    orbRect,
    Paint()
      ..shader = const RadialGradient(
        center: Alignment(-0.35, -0.4),
        colors: [Color(0xFFFDE3BC), Color(0xFFE3853C), Color(0xFFA14B16)],
      ).createShader(orbRect),
  );
}

/// 金缮晴冠雀腹际一道极细暖琥珀金缮釉纹
void paintGiltChestMark(Canvas canvas, double unit, {required bool isDarkCanvas}) {
  final path = Path()
    ..moveTo(-28 * unit, 34 * unit)
    ..quadraticBezierTo(0, 43 * unit, 28 * unit, 34 * unit);
  canvas.drawPath(
    path,
    Paint()
      ..color = (isDarkCanvas ? const Color(0xFFE2843C) : DirectionATokens.warmAmber)
          .withValues(alpha: isDarkCanvas ? 0.86 : 0.72)
      ..style = PaintingStyle.stroke
      ..strokeWidth = (isDarkCanvas ? 2.4 : 2.2) * unit
      ..strokeCap = StrokeCap.round,
  );
}

/// 云团静眠雀蓬松云领弧
void paintCloudCollar(Canvas canvas, double unit, {required bool isDarkCanvas}) {
  final path = Path()
    ..moveTo(-44 * unit, 26 * unit)
    ..quadraticBezierTo(-22 * unit, 38 * unit, 0, 32 * unit)
    ..quadraticBezierTo(22 * unit, 38 * unit, 44 * unit, 26 * unit);
  canvas.drawPath(
    path,
    Paint()
      ..color = isDarkCanvas
          ? const Color(0xFFD2CBC1).withValues(alpha: 0.55)
          : const Color(0xFFEAE4DA)
      ..style = PaintingStyle.stroke
      ..strokeWidth = (isDarkCanvas ? 8 : 9) * unit
      ..strokeCap = StrokeCap.round,
  );
}

/// 阶位晋升光韵：釉华 / 器灵 / 传世逐级叠加，保持方向 A 的克制。
/// 仅绘制在主体背后，不侵入脸部焦点。
void paintAscensionAura(
  Canvas canvas,
  double unit,
  int tier, {
  required bool isDarkCanvas,
  required double pulsePhase,
}) {
  if (tier <= 0) return;
  final center = Offset(0, -4 * unit);
  final baseAlpha = isDarkCanvas ? 0.34 : 0.22;
  final breath = 0.82 + math.sin(pulsePhase * math.pi * 2) * 0.18;

  final ringCount = tier == 1 ? 1 : (tier == 2 ? 2 : 3);
  for (var i = 0; i < ringCount; i++) {
    final radius = (72 + i * 9 + pulsePhase * 2) * unit;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = DirectionATokens.warmAmber
            .withValues(alpha: baseAlpha * (1 - i * 0.22) * breath)
        ..style = PaintingStyle.stroke
        ..strokeWidth = (1.4 - i * 0.2).clamp(0.7, 1.4) * unit,
    );
  }

  // 器灵及以上浮现缓慢环绕的暖琥珀微星尘
  if (tier >= 2) {
    final dustCount = tier >= 3 ? 8 : 5;
    for (var i = 0; i < dustCount; i++) {
      final angle = pulsePhase * math.pi * 2 + i * (math.pi * 2 / dustCount);
      final radius = (78 + (i.isEven ? 4 : -3)) * unit;
      final pos = center + Offset(math.cos(angle) * radius, math.sin(angle) * radius * 0.92);
      final dotRadius = (tier >= 3 ? 2.2 : 1.8) * unit;
      canvas.drawCircle(
        pos,
        dotRadius,
        Paint()
          ..color = (i.isEven ? DirectionATokens.warmAmber : const Color(0xFFF3C38E))
              .withValues(alpha: (isDarkCanvas ? 0.82 : 0.6) * breath),
      );
    }
  }

  // 传世额外一层极淡的暖光晕，强化“器成传世”的仪式感
  if (tier >= 3) {
    final glowRect = Rect.fromCircle(center: center, radius: 92 * unit);
    canvas.drawCircle(
      center,
      92 * unit,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0x00D97736), Color(0x14D97736), Color(0x00D97736)],
          stops: [0.0, 0.62, 1.0],
        ).createShader(glowRect),
    );
  }
}

/// 模块化微配饰（head 0~2 / face 0~1 / neck 0~3），材质限定拉丝钛金 / 暖燕麦 / 暖琥珀
void paintAccessories(
  Canvas canvas,
  double unit,
  PetAccessories accessories, {
  required bool isDarkCanvas,
}) {
  _paintNeck(canvas, unit, accessories.neck, isDarkCanvas);
  _paintHead(canvas, unit, accessories.head, isDarkCanvas);
  _paintFace(canvas, unit, accessories.face, isDarkCanvas);
}

void _paintHead(Canvas canvas, double unit, int head, bool isDarkCanvas) {
  if (head == 1) {
    // 极简拉丝钛金头戴微耳机（右耳暖琥珀 LED 呼吸灯环）
    final band = Path()
      ..moveTo(-33 * unit, -48 * unit)
      ..quadraticBezierTo(0, -76 * unit, 33 * unit, -48 * unit);
    canvas.drawPath(
      band,
      Paint()
        ..color = const Color(0xFFD9CBB6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.4 * unit
        ..strokeCap = StrokeCap.round,
    );
    for (final sign in const [-1.0, 1.0]) {
      final cupRect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(sign * 38 * unit, -34 * unit),
          width: 13 * unit,
          height: 18 * unit,
        ),
        Radius.circular(6 * unit),
      );
      canvas.drawRRect(
        cupRect,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFF3EADB), Color(0xFFB9A78E)],
          ).createShader(cupRect.outerRect),
      );
    }
    canvas.drawCircle(
      Offset(38 * unit, -31 * unit),
      2.1 * unit,
      Paint()..color = DirectionATokens.warmAmber.withValues(alpha: 0.92),
    );
  } else if (head == 2) {
    // 暖燕麦羊绒贝雷帽（顶缀琥珀蒂珠）
    canvas.save();
    canvas.translate(0, -56 * unit);
    canvas.rotate(-0.10);
    final capRect = Rect.fromCenter(center: Offset.zero, width: 66 * unit, height: 26 * unit);
    canvas.drawOval(
      capRect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.3, -0.5),
          colors: isDarkCanvas
              ? const [Color(0xFFF0E6D6), Color(0xFFCDBCA2), Color(0xFF8C7A62)]
              : const [Color(0xFFF6EEE0), Color(0xFFDDCFB7), Color(0xFFB7A488)],
        ).createShader(capRect),
    );
    canvas.drawOval(
      Rect.fromCenter(center: Offset(0, 9 * unit), width: 58 * unit, height: 9 * unit),
      Paint()..color = const Color(0xFFC9B79B).withValues(alpha: 0.55),
    );
    canvas.drawCircle(
      Offset(0, -15 * unit),
      3.2 * unit,
      Paint()..color = DirectionATokens.warmAmber,
    );
    canvas.restore();
  }
}

void _paintFace(Canvas canvas, double unit, int face, bool isDarkCanvas) {
  if (face != 1) return;
  // 香槟拉丝钛金极细圆框眼镜
  final framePaint = Paint()
    ..color = (isDarkCanvas ? const Color(0xFFE6D6BC) : const Color(0xFFBBA98D))
        .withValues(alpha: 0.92)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.25 * unit;
  for (final sign in const [-1.0, 1.0]) {
    canvas.drawCircle(Offset(sign * 21 * unit, -6 * unit), 11 * unit, framePaint);
  }
  canvas.drawLine(
    Offset(-10 * unit, -6 * unit),
    Offset(10 * unit, -6 * unit),
    framePaint,
  );
  canvas.drawLine(Offset(-32 * unit, -7 * unit), Offset(-42 * unit, -9 * unit), framePaint);
  canvas.drawLine(Offset(32 * unit, -7 * unit), Offset(42 * unit, -9 * unit), framePaint);
}

void _paintNeck(Canvas canvas, double unit, int neck, bool isDarkCanvas) {
  switch (neck) {
    case 1:
      // 暖燕麦罗纹微围巾 + 琥珀陶铃
      final scarf = Path()
        ..moveTo(-34 * unit, 24 * unit)
        ..quadraticBezierTo(0, 36 * unit, 34 * unit, 24 * unit);
      canvas.drawPath(
        scarf,
        Paint()
          ..color = const Color(0xFFE0D3BE)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 9 * unit
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawCircle(
        Offset(20 * unit, 33 * unit),
        4.2 * unit,
        Paint()..color = DirectionATokens.warmAmber,
      );
    case 2:
      // 米白细绳 + 琥珀陶珠坠
      final cord = Path()
        ..moveTo(-16 * unit, 26 * unit)
        ..lineTo(0, 44 * unit)
        ..lineTo(16 * unit, 26 * unit);
      canvas.drawPath(
        cord,
        Paint()
          ..color = const Color(0xFFE8DFD0).withValues(alpha: 0.95)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5 * unit
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawCircle(
        Offset(0, 47 * unit),
        3.4 * unit,
        Paint()..color = DirectionATokens.warmAmber,
      );
    case 3:
      // 暖琥珀 / 墨陶双色迷你领结
      final bowLeft = Path()
        ..moveTo(0, 30 * unit)
        ..lineTo(-16 * unit, 22 * unit)
        ..lineTo(-16 * unit, 38 * unit)
        ..close();
      final bowRight = Path()
        ..moveTo(0, 30 * unit)
        ..lineTo(16 * unit, 22 * unit)
        ..lineTo(16 * unit, 38 * unit)
        ..close();
      canvas.drawPath(bowLeft, Paint()..color = const Color(0xFF2E2A26));
      canvas.drawPath(bowRight, Paint()..color = DirectionATokens.warmAmber);
      canvas.drawCircle(Offset(0, 30 * unit), 2.6 * unit, Paint()..color = const Color(0xFFF3C38E));
  }
}
