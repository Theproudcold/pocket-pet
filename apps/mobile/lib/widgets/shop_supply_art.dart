import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/direction_a_theme.dart';

/// 商店补给器皿类型标识（含三件单品与两款陶瓷组合礼盒）
enum SupplyArtKind {
  food,
  snack,
  medicine,
  dailyBox,
  careBox,
}

/// 方向 A · 温润磨砂陶瓷器皿微插画
///
/// 遵循无硬描边、柔和定向顶光、暖雾灰釉面与全局唯一暖琥珀点睛的美学基调，
/// 替代系统通用线框图标，使商场货架与 3D 陶瓷宠物视觉质感统一。
class ShopSupplyArt extends StatelessWidget {
  const ShopSupplyArt({
    super.key,
    required this.kind,
    this.size = 44,
    this.highlighted = false,
  });

  final SupplyArtKind kind;
  final double size;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: highlighted
            ? DirectionATokens.warmAmberSoft
            : DirectionATokens.warmMist.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: highlighted
              ? DirectionATokens.warmAmber.withValues(alpha: 0.36)
              : DirectionATokens.subtleLine.withValues(alpha: 0.75),
        ),
      ),
      alignment: Alignment.center,
      child: CustomPaint(
        size: Size.square(size * 0.76),
        painter: _SupplyArtPainter(kind: kind, highlighted: highlighted),
      ),
    );
  }
}

class _SupplyArtPainter extends CustomPainter {
  const _SupplyArtPainter({required this.kind, required this.highlighted});

  final SupplyArtKind kind;
  final bool highlighted;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    // 统一微接地柔影
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(s * 0.5, s * 0.87),
        width: s * 0.62,
        height: s * 0.14,
      ),
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0x366B6053), Color(0x006B6053)],
        ).createShader(
          Rect.fromCenter(
            center: Offset(s * 0.5, s * 0.87),
            width: s * 0.62,
            height: s * 0.14,
          ),
        ),
    );

    switch (kind) {
      case SupplyArtKind.food:
        _paintCeramicBowl(canvas, s);
      case SupplyArtKind.snack:
        _paintAmberCandyJar(canvas, s);
      case SupplyArtKind.medicine:
        _paintFrostedVial(canvas, s);
      case SupplyArtKind.dailyBox:
        _paintDailyBentoBox(canvas, s);
      case SupplyArtKind.careBox:
        _paintCareGiftBox(canvas, s);
    }
  }

  /// 温热主食：素白圆肚瓷碗 + 蓬松米饭团 + 暖琥珀碗沿与轻烟
  void _paintCeramicBowl(Canvas canvas, double s) {
    // 缕缕暖雾轻烟
    final steamPaint = Paint()
      ..color = DirectionATokens.warmAmber.withValues(alpha: highlighted ? 0.55 : 0.36)
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.045
      ..strokeCap = StrokeCap.round;
    for (final dx in const [0.38, 0.52, 0.65]) {
      final path = Path()
        ..moveTo(s * dx, s * 0.30)
        ..quadraticBezierTo(
          s * (dx - 0.05),
          s * 0.21,
          s * (dx + 0.02),
          s * 0.14,
        );
      canvas.drawPath(path, steamPaint);
    }

    // 温热米团（暖白穹顶）
    final riceRect = Rect.fromLTWH(s * 0.20, s * 0.33, s * 0.60, s * 0.30);
    canvas.drawOval(
      riceRect,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.28, -0.45),
          colors: [Color(0xFFFFFFFF), Color(0xFFF3EFE8), Color(0xFFE5DDD0)],
        ).createShader(riceRect),
    );

    // 瓷碗主体（下半圆弧磨砂白瓷）
    final bowlRect = Rect.fromLTWH(s * 0.13, s * 0.45, s * 0.74, s * 0.40);
    final bowlPath = Path()
      ..moveTo(bowlRect.left, bowlRect.top + bowlRect.height * 0.12)
      ..lineTo(bowlRect.right, bowlRect.top + bowlRect.height * 0.12)
      ..cubicTo(
        bowlRect.right - s * 0.03,
        bowlRect.bottom,
        bowlRect.left + s * 0.03,
        bowlRect.bottom,
        bowlRect.left,
        bowlRect.top + bowlRect.height * 0.12,
      )
      ..close();
    canvas.drawPath(
      bowlPath,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFAF8F4), Color(0xFFE7E1D6), Color(0xFFD5CDC0)],
        ).createShader(bowlRect),
    );

    // 暖琥珀细釉碗沿
    canvas.drawLine(
      Offset(s * 0.15, s * 0.50),
      Offset(s * 0.85, s * 0.50),
      Paint()
        ..color = DirectionATokens.warmAmber.withValues(alpha: 0.82)
        ..strokeWidth = s * 0.055
        ..strokeCap = StrokeCap.round,
    );

    // 碗肚柔高光
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(s * 0.34, s * 0.65),
        width: s * 0.18,
        height: s * 0.09,
      ),
      Paint()..color = Colors.white.withValues(alpha: 0.55),
    );
  }

  /// 琥珀小零食：圆润磨砂糖豆罐 + 温木盖 + 琥珀光泽糖粒
  void _paintAmberCandyJar(Canvas canvas, double s) {
    final jarRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(s * 0.21, s * 0.32, s * 0.58, s * 0.52),
      Radius.circular(s * 0.20),
    );

    // 磨砂玻璃罐底色
    canvas.drawRRect(
      jarRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFCFBF8), Color(0xFFEDE7DC), Color(0xFFDCD4C7)],
        ).createShader(jarRect.outerRect),
    );

    // 罐内三颗暖琥珀糖豆（错落叠加）
    final candies = [
      (Offset(s * 0.38, s * 0.66), s * 0.115),
      (Offset(s * 0.60, s * 0.67), s * 0.11),
      (Offset(s * 0.49, s * 0.54), s * 0.105),
    ];
    for (final (center, r) in candies) {
      final rect = Rect.fromCircle(center: center, radius: r);
      canvas.drawCircle(
        center,
        r,
        Paint()
          ..shader = const RadialGradient(
            center: Alignment(-0.35, -0.35),
            colors: [Color(0xFFF6C28F), DirectionATokens.warmAmber, Color(0xFFB3571E)],
          ).createShader(rect),
      );
    }

    // 罐身通透柔反光
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(s * 0.27, s * 0.40, s * 0.09, s * 0.32),
        Radius.circular(s * 0.05),
      ),
      Paint()..color = Colors.white.withValues(alpha: 0.62),
    );

    // 软木暖陶盖子
    final lidRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(s * 0.28, s * 0.18, s * 0.44, s * 0.16),
      Radius.circular(s * 0.07),
    );
    canvas.drawRRect(
      lidRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFE3C9AE), Color(0xFFC49E7A)],
        ).createShader(lidRect.outerRect),
    );
  }

  /// 恢复药剂：圆肩素瓷磨砂滴瓶 + 木塞 + 瓶身极简暖琥珀微滴
  void _paintFrostedVial(Canvas canvas, double s) {
    // 软木瓶塞
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(s * 0.40, s * 0.14, s * 0.20, s * 0.12),
        Radius.circular(s * 0.04),
      ),
      Paint()..color = const Color(0xFFCBA682),
    );

    // 瓶颈
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(s * 0.36, s * 0.23, s * 0.28, s * 0.11),
        Radius.circular(s * 0.05),
      ),
      Paint()..color = const Color(0xFFE9E4DA),
    );

    // 圆肩磨砂瓶身
    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(s * 0.24, s * 0.32, s * 0.52, s * 0.52),
      Radius.circular(s * 0.19),
    );
    canvas.drawRRect(
      bodyRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFFFFFF), Color(0xFFECE6DC), Color(0xFFDAD2C5)],
        ).createShader(bodyRect.outerRect),
    );

    // 瓶内温润药液（底部暖琥珀柔光）
    canvas.save();
    canvas.clipRRect(bodyRect);
    final liquidRect = Rect.fromLTWH(s * 0.22, s * 0.58, s * 0.56, s * 0.28);
    canvas.drawRect(
      liquidRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            DirectionATokens.warmAmber.withValues(alpha: 0.30),
            DirectionATokens.warmAmber.withValues(alpha: 0.68),
          ],
        ).createShader(liquidRect),
    );
    canvas.restore();

    // 瓶身极简暖琥珀十字徽记（柔和圆角，绝不使用刺眼亮红）
    final crossPaint = Paint()
      ..color = DirectionATokens.warmAmber
      ..strokeWidth = s * 0.07
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(s * 0.50, s * 0.44),
      Offset(s * 0.50, s * 0.58),
      crossPaint,
    );
    canvas.drawLine(
      Offset(s * 0.43, s * 0.51),
      Offset(s * 0.57, s * 0.51),
      crossPaint,
    );

    // 柔和竖向高光
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(s * 0.31, s * 0.39, s * 0.07, s * 0.28),
        Radius.circular(s * 0.04),
      ),
      Paint()..color = Colors.white.withValues(alpha: 0.68),
    );
  }

  /// 日常暖食盒：双层磨砂素瓷便当盒 + 暖琥珀编织系带与圆扣
  void _paintDailyBentoBox(Canvas canvas, double s) {
    // 下层盒身
    final lowerRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(s * 0.16, s * 0.48, s * 0.68, s * 0.34),
      Radius.circular(s * 0.12),
    );
    canvas.drawRRect(
      lowerRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFAF8F4), Color(0xFFE7E1D6), Color(0xFFD5CDC0)],
        ).createShader(lowerRect.outerRect),
    );

    // 上层微盖盒盖
    final upperRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(s * 0.14, s * 0.28, s * 0.72, s * 0.24),
      Radius.circular(s * 0.11),
    );
    canvas.drawRRect(
      upperRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFFFFFF), Color(0xFFF0EBE2), Color(0xFFDFD7CA)],
        ).createShader(upperRect.outerRect),
    );

    // 纵向暖琥珀礼带
    final ribbonRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(s * 0.44, s * 0.27, s * 0.12, s * 0.56),
      Radius.circular(s * 0.04),
    );
    canvas.drawRRect(
      ribbonRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFEBA063), DirectionATokens.warmAmber, Color(0xFFB3571E)],
        ).createShader(ribbonRect.outerRect),
    );

    // 盒顶暖琥珀结扣
    canvas.drawCircle(
      Offset(s * 0.50, s * 0.26),
      s * 0.09,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.3, -0.35),
          colors: [Color(0xFFFBE0B4), DirectionATokens.warmAmber],
        ).createShader(
          Rect.fromCircle(center: Offset(s * 0.50, s * 0.26), radius: s * 0.09),
        ),
    );

    // 盒面柔高光
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(s * 0.22, s * 0.34, s * 0.15, s * 0.07),
        Radius.circular(s * 0.04),
      ),
      Paint()..color = Colors.white.withValues(alpha: 0.65),
    );
  }

  /// 安心看护礼盒：圆角陶瓷提匣 + 柔弧提手 + 暖琥珀看护十字封章
  void _paintCareGiftBox(Canvas canvas, double s) {
    // 顶部陶瓷柔弧提手
    canvas.drawArc(
      Rect.fromCenter(
        center: Offset(s * 0.50, s * 0.31),
        width: s * 0.30,
        height: s * 0.22,
      ),
      math.pi,
      math.pi,
      false,
      Paint()
        ..color = const Color(0xFFCBBBA7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = s * 0.06
        ..strokeCap = StrokeCap.round,
    );

    // 礼匣主体
    final boxRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(s * 0.15, s * 0.31, s * 0.70, s * 0.52),
      Radius.circular(s * 0.15),
    );
    canvas.drawRRect(
      boxRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFFFFFF), Color(0xFFEDE7DC), Color(0xFFDAD1C3)],
        ).createShader(boxRect.outerRect),
    );

    // 中央暖琥珀圆章
    final sealCenter = Offset(s * 0.50, s * 0.57);
    final sealR = s * 0.16;
    canvas.drawCircle(
      sealCenter,
      sealR,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.32, -0.35),
          colors: [Color(0xFFF6C28F), DirectionATokens.warmAmber, Color(0xFFB3571E)],
        ).createShader(Rect.fromCircle(center: sealCenter, radius: sealR)),
    );

    // 封章内极简暖白十字
    final crossPaint = Paint()
      ..color = const Color(0xFFFFFAF2)
      ..strokeWidth = s * 0.055
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(sealCenter.dx, sealCenter.dy - s * 0.075),
      Offset(sealCenter.dx, sealCenter.dy + s * 0.075),
      crossPaint,
    );
    canvas.drawLine(
      Offset(sealCenter.dx - s * 0.075, sealCenter.dy),
      Offset(sealCenter.dx + s * 0.075, sealCenter.dy),
      crossPaint,
    );

    // 左上角瓷釉高光
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(s * 0.22, s * 0.38, s * 0.10, s * 0.26),
        Radius.circular(s * 0.05),
      ),
      Paint()..color = Colors.white.withValues(alpha: 0.62),
    );
  }

  @override
  bool shouldRepaint(covariant _SupplyArtPainter oldDelegate) =>
      oldDelegate.kind != kind || oldDelegate.highlighted != highlighted;
}

/// 供外出日程使用的极简进度弧点缀（避免单调圆点）
class ActivityProgressDot extends StatelessWidget {
  const ActivityProgressDot({super.key, required this.progress});

  final double progress;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 24,
      height: 24,
      child: CustomPaint(
        painter: _ActivityProgressDotPainter(progress: progress.clamp(0.0, 1.0)),
      ),
    );
  }
}

class _ActivityProgressDotPainter extends CustomPainter {
  const _ActivityProgressDotPainter({required this.progress});

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 2;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = DirectionATokens.warmMist
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4,
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      math.pi * 2 * math.max(0.08, progress),
      false,
      Paint()
        ..color = DirectionATokens.warmAmber
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(
      center,
      3.2,
      Paint()..color = DirectionATokens.warmAmber,
    );
  }

  @override
  bool shouldRepaint(covariant _ActivityProgressDotPainter oldDelegate) =>
      (oldDelegate.progress - progress).abs() > 0.01;
}
