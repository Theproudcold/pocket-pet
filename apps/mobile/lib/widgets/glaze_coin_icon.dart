import 'package:flutter/material.dart';

import '../theme/direction_a_theme.dart';

/// 暖琥珀釉币色调变体，适配亮底瓷白、深石墨按钮与禁用柔灰三种界面语境
enum GlazeCoinTone {
  /// 标准暖琥珀鎏金陶瓷币（主屏瓷白 / 毛玻璃 / 浅琥珀胶囊底）
  standard,

  /// 亮香槟釉币（深石墨按钮等深底反白语境）
  onDark,

  /// 暖雾素陶币（金币不足禁用态）
  muted,
}

/// Pocket Pet 专属货币造型 · 暖琥珀釉币（Glaze Coin）
///
/// 遵循方向 A 无硬描边磨砂陶瓷美学：
/// 圆润厚釉圆盘 + 柔和定向顶光 + 淡香槟双层压印内环 + 中央「釉丸羽冠菱芒」微浮雕。
/// 纯 CustomPainter 零额外位图资源，在 12dp ~ 48dp 任意字号下均清晰通透。
class GlazeCoinIcon extends StatelessWidget {
  const GlazeCoinIcon({
    super.key,
    this.size = 16,
    this.tone = GlazeCoinTone.standard,
    this.showShadow = false,
  });

  final double size;
  final GlazeCoinTone tone;
  final bool showShadow;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _GlazeCoinPainter(tone: tone, showShadow: showShadow),
      ),
    );
  }
}

class _GlazeCoinPainter extends CustomPainter {
  const _GlazeCoinPainter({required this.tone, required this.showShadow});

  final GlazeCoinTone tone;
  final bool showShadow;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = s * 0.46;

    // 1. 可选底部微接触影（用于顶栏钱包或较大展示位）
    if (showShadow) {
      final shadowRect = Rect.fromCenter(
        center: Offset(center.dx, center.dy + radius * 0.92),
        width: radius * 1.48,
        height: radius * 0.34,
      );
      canvas.drawOval(
        shadowRect,
        Paint()
          ..shader = const RadialGradient(
            colors: [Color(0x388A4C22), Color(0x008A4C22)],
          ).createShader(shadowRect),
      );
    }

    final (rimColors, faceColors, ringColor, emblemHighlight, emblemShadow) =
        switch (tone) {
      GlazeCoinTone.standard => (
          const [Color(0xFFFDE5BE), Color(0xFFE38B47), Color(0xFFA9521B)],
          const [Color(0xFFFBE0B4), DirectionATokens.warmAmber, Color(0xFFB85B20)],
          const Color(0xCCFFF8EC),
          const Color(0xF5FFF9F0),
          const Color(0x4D7A360D),
        ),
      GlazeCoinTone.onDark => (
          const [Color(0xFFFFF0D4), Color(0xFFF0A25E), Color(0xFFC26425)],
          const [Color(0xFFFFE9C4), Color(0xFFE4863F), Color(0xFFC06123)],
          const Color(0xD9FFF9F0),
          const Color(0xFAFFFFFF),
          const Color(0x457C370E),
        ),
      GlazeCoinTone.muted => (
          const [Color(0xFFE7E2D8), Color(0xFFC8C1B6), Color(0xFFA9A297)],
          const [Color(0xFFE0DAD0), Color(0xFFC1BAB0), Color(0xFFA49E94)],
          const Color(0x99F8F6F1),
          const Color(0xC9F8F6F1),
          const Color(0x336D6860),
        ),
    };

    final coinRect = Rect.fromCircle(center: center, radius: radius);

    // 2. 外层圆润釉边（呈现压印硬币的厚润过渡）
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: rimColors,
        ).createShader(coinRect),
    );

    // 3. 币面内盘（柔和定向顶光微渐变）
    final innerRadius = radius * 0.85;
    final innerRect = Rect.fromCircle(center: center, radius: innerRadius);
    canvas.drawCircle(
      center,
      innerRadius,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.36, -0.42),
          radius: 1.05,
          colors: faceColors,
        ).createShader(innerRect),
    );

    // 4. 淡香槟双层细压印凹环
    canvas.drawCircle(
      center,
      radius * 0.78,
      Paint()
        ..color = ringColor.withValues(alpha: 0.58)
        ..style = PaintingStyle.stroke
        ..strokeWidth = (s * 0.055).clamp(0.7, 1.8),
    );

    // 5. 中央专属「釉丸羽冠菱芒」压印浮雕（下沿柔影 + 主体暖白微凸）
    final emblemR = radius * 0.44;
    final shadowPath = _buildCrestDiamond(
      Offset(center.dx + s * 0.015, center.dy + s * 0.025),
      emblemR,
    );
    canvas.drawPath(shadowPath, Paint()..color = emblemShadow);

    final mainPath = _buildCrestDiamond(center, emblemR);
    canvas.drawPath(mainPath, Paint()..color = emblemHighlight);

    // 6. 左上方一抹柔润瓷釉高光弧（不刺眼、呼应陶瓷高光）
    final shineRect = Rect.fromCenter(
      center: Offset(center.dx - radius * 0.28, center.dy - radius * 0.30),
      width: radius * 0.52,
      height: radius * 0.24,
    );
    canvas.save();
    canvas.translate(shineRect.center.dx, shineRect.center.dy);
    canvas.rotate(-0.55);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset.zero,
        width: shineRect.width,
        height: shineRect.height,
      ),
      Paint()..color = Colors.white.withValues(alpha: tone == GlazeCoinTone.muted ? 0.24 : 0.42),
    );
    canvas.restore();
  }

  /// 釉丸羽冠四瓣柔菱徽记：上下修长、左右收束，极小尺寸下也锐利辨识
  Path _buildCrestDiamond(Offset c, double r) {
    final w = r * 0.78;
    final pinch = r * 0.24;
    return Path()
      ..moveTo(c.dx, c.dy - r)
      ..quadraticBezierTo(c.dx + pinch, c.dy - pinch, c.dx + w, c.dy)
      ..quadraticBezierTo(c.dx + pinch, c.dy + pinch, c.dx, c.dy + r)
      ..quadraticBezierTo(c.dx - pinch, c.dy + pinch, c.dx - w, c.dy)
      ..quadraticBezierTo(c.dx - pinch, c.dy - pinch, c.dx, c.dy - r)
      ..close();
  }

  @override
  bool shouldRepaint(covariant _GlazeCoinPainter oldDelegate) =>
      oldDelegate.tone != tone || oldDelegate.showShadow != showShadow;
}

/// 暖琥珀釉币图文组合（图标 + 等宽数值，保持方向 A 极简紧凑排版）
class GlazeCoinAmount extends StatelessWidget {
  const GlazeCoinAmount({
    super.key,
    required this.label,
    this.iconSize = 14,
    this.spacing = 4,
    this.tone = GlazeCoinTone.standard,
    this.showShadow = false,
    this.textStyle,
  });

  final String label;
  final double iconSize;
  final double spacing;
  final GlazeCoinTone tone;
  final bool showShadow;
  final TextStyle? textStyle;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        GlazeCoinIcon(size: iconSize, tone: tone, showShadow: showShadow),
        SizedBox(width: spacing),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textStyle ??
                const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: DirectionATokens.warmAmber,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
          ),
        ),
      ],
    );
  }
}

/// 窑晶专属清雅青瓷色板（与方向 A 瓷白/纯黑画布克制协同，不抢暖琥珀主色）
const Color kKilnShardCeladonInk = Color(0xFF4F7D75);
const Color kKilnShardCeladonSoft = Color(0xFFECF4F2);

/// 旅途邮戳暖陶朱砂色板（低饱和素陶印泥感，与高危警告红区分）
const Color kTravelStampInk = Color(0xFF9E5A3C);
const Color kTravelStampSoft = Color(0xFFF6ECE5);

/// Pocket Pet 稀缺工坊货币造型 · 青釉窑晶（Kiln Shard）
///
/// 遵循方向 A 温润哑光陶瓷语言：
/// 圆角六瓣青釉玉片 + 柔和冰裂微光 + 中央暖琥珀金缮细纹，12dp ~ 48dp 清晰通透。
class KilnShardIcon extends StatelessWidget {
  const KilnShardIcon({
    super.key,
    this.size = 16,
    this.tone = GlazeCoinTone.standard,
    this.showShadow = false,
  });

  final double size;
  final GlazeCoinTone tone;
  final bool showShadow;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _KilnShardPainter(tone: tone, showShadow: showShadow),
      ),
    );
  }
}

class _KilnShardPainter extends CustomPainter {
  const _KilnShardPainter({required this.tone, required this.showShadow});

  final GlazeCoinTone tone;
  final bool showShadow;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final c = Offset(size.width / 2, size.height / 2);
    final r = s * 0.45;

    if (showShadow) {
      final shadowRect = Rect.fromCenter(
        center: Offset(c.dx, c.dy + r * 0.9),
        width: r * 1.4,
        height: r * 0.32,
      );
      canvas.drawOval(
        shadowRect,
        Paint()
          ..shader = const RadialGradient(
            colors: [Color(0x303D6A62), Color(0x003D6A62)],
          ).createShader(shadowRect),
      );
    }

    final (outerColors, facetColors, veinColor, glintAlpha) = switch (tone) {
      GlazeCoinTone.standard => (
          const [Color(0xFFE7F3F0), Color(0xFF9AC0B8), Color(0xFF537E77)],
          const [Color(0xFFF3FAF8), Color(0xFFA9CBC4), Color(0xFF5E8D85)],
          DirectionATokens.warmAmber,
          0.55,
        ),
      GlazeCoinTone.onDark => (
          const [Color(0xFFF2FAF8), Color(0xFFB3D6CF), Color(0xFF6B9C93)],
          const [Color(0xFFFFFFFF), Color(0xFFC2E1DA), Color(0xFF79ABA2)],
          const Color(0xFFF3A762),
          0.65,
        ),
      GlazeCoinTone.muted => (
          const [Color(0xFFE6E3DC), Color(0xFFC6C2BA), Color(0xFFA39E96)],
          const [Color(0xFFECEAE4), Color(0xFFCAC6BE), Color(0xFFACA79F)],
          const Color(0xFF9E978D),
          0.25,
        ),
    };

    final rect = Rect.fromCircle(center: c, radius: r);
    final hex = _roundedHexPath(c, r);

    // 1. 青釉外润厚边
    canvas.drawPath(
      hex,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: outerColors,
        ).createShader(rect),
    );

    // 2. 窑晶内玉切面
    final innerHex = _roundedHexPath(c, r * 0.80);
    canvas.drawPath(
      innerHex,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.32, -0.38),
          radius: 1.08,
          colors: facetColors,
        ).createShader(rect),
    );

    // 3. 中央暖琥珀「金缮修补细脉」：呼应器灵金缮工艺
    final veinPath = Path()
      ..moveTo(c.dx - r * 0.30, c.dy - r * 0.42)
      ..lineTo(c.dx + r * 0.04, c.dy - r * 0.06)
      ..lineTo(c.dx - r * 0.10, c.dy + r * 0.14)
      ..lineTo(c.dx + r * 0.24, c.dy + r * 0.46);
    canvas.drawPath(
      veinPath,
      Paint()
        ..color = veinColor.withValues(alpha: tone == GlazeCoinTone.muted ? 0.55 : 0.92)
        ..style = PaintingStyle.stroke
        ..strokeWidth = (s * 0.075).clamp(0.9, 2.2)
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    // 4. 金缮交汇小暖珠点 + 左上瓷釉轻光
    canvas.drawCircle(
      Offset(c.dx + r * 0.04, c.dy - r * 0.06),
      (s * 0.065).clamp(0.8, 2.0),
      Paint()..color = const Color(0xFFFFF6E8).withValues(alpha: glintAlpha + 0.3),
    );
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(c.dx - r * 0.26, c.dy - r * 0.28),
        width: r * 0.42,
        height: r * 0.20,
      ),
      Paint()..color = Colors.white.withValues(alpha: glintAlpha),
    );
  }

  /// 圆角六边形路径（上下修长如玉圭）
  Path _roundedHexPath(Offset c, double r) {
    final pts = <Offset>[
      Offset(c.dx, c.dy - r),
      Offset(c.dx + r * 0.84, c.dy - r * 0.46),
      Offset(c.dx + r * 0.84, c.dy + r * 0.46),
      Offset(c.dx, c.dy + r),
      Offset(c.dx - r * 0.84, c.dy + r * 0.46),
      Offset(c.dx - r * 0.84, c.dy - r * 0.46),
    ];
    final path = Path();
    const corner = 0.22;
    for (var i = 0; i < pts.length; i++) {
      final prev = pts[(i - 1 + pts.length) % pts.length];
      final curr = pts[i];
      final next = pts[(i + 1) % pts.length];
      final p1 = Offset.lerp(curr, prev, corner)!;
      final p2 = Offset.lerp(curr, next, corner)!;
      if (i == 0) {
        path.moveTo(p1.dx, p1.dy);
      } else {
        path.lineTo(p1.dx, p1.dy);
      }
      path.quadraticBezierTo(curr.dx, curr.dy, p2.dx, p2.dy);
    }
    return path..close();
  }

  @override
  bool shouldRepaint(covariant _KilnShardPainter oldDelegate) =>
      oldDelegate.tone != tone || oldDelegate.showShadow != showShadow;
}

/// 青釉窑晶图文组合
class KilnShardAmount extends StatelessWidget {
  const KilnShardAmount({
    super.key,
    required this.label,
    this.iconSize = 14,
    this.spacing = 4,
    this.tone = GlazeCoinTone.standard,
    this.showShadow = false,
    this.textStyle,
  });

  final String label;
  final double iconSize;
  final double spacing;
  final GlazeCoinTone tone;
  final bool showShadow;
  final TextStyle? textStyle;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        KilnShardIcon(size: iconSize, tone: tone, showShadow: showShadow),
        SizedBox(width: spacing),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textStyle ??
                const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: kKilnShardCeladonInk,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
          ),
        ),
      ],
    );
  }
}

/// Pocket Pet 出游专属货币造型 · 旅途邮戳（Travel Stamp）
///
/// 温润宣纸邮票底 + 素陶朱砂细印框 + 极简远山与斜阳徽记，呼应明信片采风记忆。
class TravelStampIcon extends StatelessWidget {
  const TravelStampIcon({
    super.key,
    this.size = 16,
    this.tone = GlazeCoinTone.standard,
    this.showShadow = false,
  });

  final double size;
  final GlazeCoinTone tone;
  final bool showShadow;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _TravelStampPainter(tone: tone, showShadow: showShadow),
      ),
    );
  }
}

class _TravelStampPainter extends CustomPainter {
  const _TravelStampPainter({required this.tone, required this.showShadow});

  final GlazeCoinTone tone;
  final bool showShadow;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final c = Offset(size.width / 2, size.height / 2);
    final w = s * 0.86;
    final h = s * 0.78;
    final rect = Rect.fromCenter(center: c, width: w, height: h);

    final (paperTop, paperBottom, ink, sunColor) = switch (tone) {
      GlazeCoinTone.standard => (
          const Color(0xFFFFFCF7),
          const Color(0xFFF3E6D8),
          kTravelStampInk,
          DirectionATokens.warmAmber,
        ),
      GlazeCoinTone.onDark => (
          const Color(0xFFFFF8EE),
          const Color(0xFFF4DFCB),
          const Color(0xFFB76846),
          const Color(0xFFE78E45),
        ),
      GlazeCoinTone.muted => (
          const Color(0xFFECE9E3),
          const Color(0xFFDAD5CC),
          const Color(0xFF9C968D),
          const Color(0xFFB3ADA3),
        ),
    };

    if (showShadow) {
      final shadowRect = Rect.fromCenter(
        center: Offset(c.dx, c.dy + h * 0.48),
        width: w * 0.86,
        height: h * 0.22,
      );
      canvas.drawOval(
        shadowRect,
        Paint()
          ..shader = const RadialGradient(
            colors: [Color(0x287A452C), Color(0x007A452C)],
          ).createShader(shadowRect),
      );
    }

    // 1. 宣纸圆角票面
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(s * 0.18));
    canvas.drawRRect(
      rrect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [paperTop, paperBottom],
        ).createShader(rect),
    );

    // 2. 素陶朱砂内框印章线
    final inset = s * 0.095;
    final innerRect = rect.deflate(inset);
    canvas.drawRRect(
      RRect.fromRectAndRadius(innerRect, Radius.circular(s * 0.09)),
      Paint()
        ..color = ink.withValues(alpha: 0.72)
        ..style = PaintingStyle.stroke
        ..strokeWidth = (s * 0.055).clamp(0.75, 1.6),
    );

    // 3. 极简远山剪影
    final mountain = Path()
      ..moveTo(innerRect.left + innerRect.width * 0.14, innerRect.bottom - innerRect.height * 0.22)
      ..lineTo(innerRect.left + innerRect.width * 0.44, innerRect.top + innerRect.height * 0.34)
      ..lineTo(innerRect.left + innerRect.width * 0.64, innerRect.bottom - innerRect.height * 0.38)
      ..lineTo(innerRect.left + innerRect.width * 0.76, innerRect.top + innerRect.height * 0.48)
      ..lineTo(innerRect.right - innerRect.width * 0.12, innerRect.bottom - innerRect.height * 0.22)
      ..close();
    canvas.drawPath(mountain, Paint()..color = ink.withValues(alpha: 0.85));

    // 4. 右上角暖琥珀落日印点
    canvas.drawCircle(
      Offset(
        innerRect.right - innerRect.width * 0.26,
        innerRect.top + innerRect.height * 0.28,
      ),
      (s * 0.075).clamp(0.9, 2.2),
      Paint()..color = sunColor,
    );
  }

  @override
  bool shouldRepaint(covariant _TravelStampPainter oldDelegate) =>
      oldDelegate.tone != tone || oldDelegate.showShadow != showShadow;
}

/// 旅途邮戳图文组合
class TravelStampAmount extends StatelessWidget {
  const TravelStampAmount({
    super.key,
    required this.label,
    this.iconSize = 14,
    this.spacing = 4,
    this.tone = GlazeCoinTone.standard,
    this.showShadow = false,
    this.textStyle,
  });

  final String label;
  final double iconSize;
  final double spacing;
  final GlazeCoinTone tone;
  final bool showShadow;
  final TextStyle? textStyle;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TravelStampIcon(size: iconSize, tone: tone, showShadow: showShadow),
        SizedBox(width: spacing),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textStyle ??
                const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: kTravelStampInk,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
          ),
        ),
      ],
    );
  }
}
