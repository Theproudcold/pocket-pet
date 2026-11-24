import 'package:flutter/material.dart';

// 方向 A · 温润极简 Design Tokens（严格对齐 docs/DESIGN_SYSTEM.md 与 style-tile-a.html）
abstract final class DirectionATokens {
  static const Color canvasTop = Color(0xFFFAF9F6);
  static const Color canvasPorcelain = Color(0xFFF7F6F2);
  static const Color canvasBottom = Color(0xFFECE8E0);
  static const Color warmMist = Color(0xFFEAE5DC);
  static const Color surfaceWhite = Color(0xFFFFFFFF);
  static const Color graphiteInk = Color(0xFF1C1B1A);
  static const Color charcoalSub = Color(0xFF47433E);
  static const Color mutedStone = Color(0xFF75716B);
  static const Color subtleLine = Color(0xFFE2DDD3);
  static const Color warmAmber = Color(0xFFD97736);
  static const Color warmAmberSoft = Color(0x1FD97736);
  static const Color dangerCrimson = Color(0xFFD64545);
  static const Color dangerSoft = Color(0x1AD64545);
  static const Color diffAddBg = Color(0x182E8555);
  static const Color diffAddInk = Color(0xFF1F6A41);
  static const Color diffDelBg = Color(0x18D64545);
  static const Color diffDelInk = Color(0xFFB33232);

  static const LinearGradient livingRoomGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    stops: [0.0, 0.62, 1.0],
    colors: [canvasTop, Color(0xFFF3F0EA), canvasBottom],
  );

  static List<BoxShadow> softCardShadow = [
    BoxShadow(
      color: const Color(0xFF3C342B).withValues(alpha: 0.065),
      blurRadius: 24,
      offset: const Offset(0, 10),
    ),
    BoxShadow(
      color: const Color(0xFF3C342B).withValues(alpha: 0.025),
      blurRadius: 6,
      offset: const Offset(0, 2),
    ),
  ];
}

ThemeData buildDirectionATheme() {
  return ThemeData(
    useMaterial3: true,
    scaffoldBackgroundColor: DirectionATokens.canvasPorcelain,
    splashFactory: InkSparkle.splashFactory,
    colorScheme: const ColorScheme.light(
      surface: DirectionATokens.canvasPorcelain,
      onSurface: DirectionATokens.graphiteInk,
      primary: DirectionATokens.graphiteInk,
      onPrimary: DirectionATokens.canvasPorcelain,
      secondary: DirectionATokens.warmAmber,
      error: DirectionATokens.dangerCrimson,
    ),
    textTheme: const TextTheme(
      headlineMedium: TextStyle(
        color: DirectionATokens.graphiteInk,
        fontSize: 25,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.6,
        height: 1.2,
      ),
      titleMedium: TextStyle(
        color: DirectionATokens.graphiteInk,
        fontSize: 16,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
      ),
      bodyMedium: TextStyle(
        color: DirectionATokens.graphiteInk,
        fontSize: 14,
        height: 1.45,
      ),
      bodySmall: TextStyle(
        color: DirectionATokens.mutedStone,
        fontSize: 12,
        height: 1.4,
      ),
    ),
  );
}
