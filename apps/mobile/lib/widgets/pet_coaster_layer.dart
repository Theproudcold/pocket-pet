import 'package:flutter/material.dart';

import '../theme/direction_a_theme.dart';

/// 客厅陶瓷茶托底座绘制层（方向 A 温润哑光美学 · 零 Ticker 纯 CustomPainter）
///
/// 位于主角 3D 陶瓷体与接触影之下，支持：
/// - `none`：素瓷微影（不额外绘制器物盘，维持极简大留白）
/// - `celadon_mat`：青石茶托（冷青瓷薄盘 + 温润弧光衬底）
/// - `walnut_tray`：胡桃木座（暖褐胡桃木圆托 + 柔和木纹环）
/// - `kintsugi_disc`：金缮云盘（墨玉圆盘 + 一抹极细暖琥珀金缮脉）
class PetCoasterLayer extends StatelessWidget {
  const PetCoasterLayer({
    super.key,
    required this.coasterId,
    required this.stageSize,
    this.isDarkCanvas = false,
  });

  final String coasterId;
  final double stageSize;
  final bool isDarkCanvas;

  @override
  Widget build(BuildContext context) {
    if (coasterId == 'none') return const SizedBox.shrink();
    return IgnorePointer(
      child: CustomPaint(
        key: ValueKey('pet_coaster_layer_$coasterId'),
        size: Size(stageSize * 0.78, stageSize * 0.24),
        painter: _PetCoasterPainter(
          coasterId: coasterId,
          isDarkCanvas: isDarkCanvas,
        ),
      ),
    );
  }
}

/// 商场茶托陈列卡使用的 42×26 迷你器物预览图
class CoasterPreviewThumb extends StatelessWidget {
  const CoasterPreviewThumb({
    super.key,
    required this.coasterId,
    this.width = 46,
    this.height = 24,
  });

  final String coasterId;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: _PetCoasterPainter(
          coasterId: coasterId,
          isDarkCanvas: false,
          drawNoneShadow: true,
        ),
      ),
    );
  }
}

class _PetCoasterPainter extends CustomPainter {
  const _PetCoasterPainter({
    required this.coasterId,
    required this.isDarkCanvas,
    this.drawNoneShadow = false,
  });

  final String coasterId;
  final bool isDarkCanvas;
  final bool drawNoneShadow;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final center = Offset(w / 2, h * 0.54);

    if (coasterId == 'none') {
      if (!drawNoneShadow) return;
      final shadowRect = Rect.fromCenter(
        center: Offset(w / 2, h * 0.56),
        width: w * 0.72,
        height: h * 0.42,
      );
      canvas.drawOval(
        shadowRect,
        Paint()
          ..shader = const RadialGradient(
            colors: [Color(0x36918B83), Color(0x00918B83)],
          ).createShader(shadowRect),
      );
      return;
    }

    // 1. 底部柔和桌面接触影
    final contactShadow = Rect.fromCenter(
      center: Offset(center.dx, center.dy + h * 0.16),
      width: w * 0.94,
      height: h * 0.62,
    );
    canvas.drawOval(
      contactShadow,
      Paint()
        ..shader = RadialGradient(
          colors: isDarkCanvas
              ? const [Color(0x55000000), Color(0x00000000)]
              : const [Color(0x325C5248), Color(0x005C5248)],
        ).createShader(contactShadow),
    );

    final (rimColors, topColors, innerStroke, accentColor) = switch (coasterId) {
      'celadon_mat' => (
          const [Color(0xFF9CBDB6), Color(0xFF6B938C), Color(0xFF4F756E)],
          const [Color(0xFFEBF5F3), Color(0xFFC3DCD6), Color(0xFF8CB2AA)],
          const Color(0x99FFFFFF),
          const Color(0x66D97736),
        ),
      'walnut_tray' => (
          const [Color(0xFF8A684D), Color(0xFF614530), Color(0xFF422E1F)],
          const [Color(0xFFB59272), Color(0xFF8C684B), Color(0xFF674A34)],
          const Color(0x45FFF1DF),
          const Color(0x55E9C49A),
        ),
      'kintsugi_disc' => (
          const [Color(0xFF454341), Color(0xFF2B2A28), Color(0xFF1A1918)],
          const [Color(0xFF53504D), Color(0xFF343230), Color(0xFF232220)],
          const Color(0x40F5CFA0),
          DirectionATokens.warmAmber,
        ),
      _ => (
          const [Color(0xFFDAD5CE), Color(0xFFB9B2A8), Color(0xFF9C968E)],
          const [Color(0xFFF6F4F0), Color(0xFFE6E1D9), Color(0xFFD3CCC1)],
          const Color(0x88FFFFFF),
          DirectionATokens.warmAmber,
        ),
    };

    // 2. 器物厚度侧沿（下移微椭圆营造薄胎圆盘立体感）
    final rimRect = Rect.fromCenter(
      center: Offset(center.dx, center.dy + h * 0.08),
      width: w * 0.88,
      height: h * 0.62,
    );
    canvas.drawOval(
      rimRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: rimColors,
        ).createShader(rimRect),
    );

    // 3. 盘面主体（柔和定向顶光微渐变）
    final topRect = Rect.fromCenter(
      center: Offset(center.dx, center.dy - h * 0.03),
      width: w * 0.88,
      height: h * 0.58,
    );
    canvas.drawOval(
      topRect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.28, -0.42),
          radius: 1.05,
          colors: topColors,
        ).createShader(topRect),
    );

    // 4. 内凹盘心细环
    final recessRect = Rect.fromCenter(
      center: Offset(center.dx, center.dy - h * 0.02),
      width: w * 0.68,
      height: h * 0.42,
    );
    canvas.drawOval(
      recessRect,
      Paint()
        ..color = innerStroke
        ..style = PaintingStyle.stroke
        ..strokeWidth = (h * 0.035).clamp(0.7, 1.4),
    );

    // 5. 材质专属细节纹路
    if (coasterId == 'walnut_tray') {
      // 柔和年轮木纹弧线
      final grainPaint = Paint()
        ..color = accentColor.withValues(alpha: 0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = (h * 0.03).clamp(0.6, 1.2);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(center.dx - w * 0.04, center.dy - h * 0.02),
          width: w * 0.48,
          height: h * 0.28,
        ),
        grainPaint,
      );
    } else if (coasterId == 'kintsugi_disc') {
      // 墨玉金缮细脉（克制的暖琥珀修补线）
      final vein = Path()
        ..moveTo(topRect.left + topRect.width * 0.16, topRect.center.dy + h * 0.06)
        ..lineTo(topRect.left + topRect.width * 0.40, topRect.center.dy - h * 0.04)
        ..lineTo(topRect.left + topRect.width * 0.56, topRect.center.dy + h * 0.09)
        ..lineTo(topRect.right - topRect.width * 0.16, topRect.center.dy - h * 0.05);
      canvas.drawPath(
        vein,
        Paint()
          ..color = accentColor.withValues(alpha: 0.9)
          ..style = PaintingStyle.stroke
          ..strokeWidth = (h * 0.045).clamp(0.9, 1.8)
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    } else if (coasterId == 'celadon_mat') {
      // 青瓷左前柔和瓷釉高光点
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(center.dx - w * 0.22, center.dy - h * 0.12),
          width: w * 0.22,
          height: h * 0.10,
        ),
        Paint()..color = Colors.white.withValues(alpha: 0.48),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PetCoasterPainter oldDelegate) =>
      oldDelegate.coasterId != coasterId ||
      oldDelegate.isDarkCanvas != isDarkCanvas ||
      oldDelegate.drawNoneShadow != drawNoneShadow;
}
