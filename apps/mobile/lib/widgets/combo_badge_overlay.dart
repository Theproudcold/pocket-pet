import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/direction_a_theme.dart';

/// 连击视觉档位（T1 ~ T5），与小米 17 Pro 背屏保持同一套阶梯语义。
enum ComboTier { t1, t2, t3, t4, t5 }

/// 五档窑火瓷釉色板（供连击角标、进度条、冲击波、火花与舞台柔光晕共享，保证视觉统一）。
/// 暖琥珀 → 赤陶珊瑚 → 绯红朱釉 → 钧瓷曜紫 → 天青熔金流光。
class ComboTierPalette {
  const ComboTierPalette({
    required this.primary,
    required this.secondary,
    required this.gradientColors,
    required this.glowColor,
    required this.barColors,
    required this.haloColor,
    required this.sparkPrimary,
    required this.sparkSecondary,
    required this.iridescent,
  });

  final Color primary;
  final Color secondary;
  final List<Color> gradientColors;
  final Color glowColor;
  final List<Color> barColors;
  final Color haloColor;
  final Color sparkPrimary;
  final Color sparkSecondary;
  final bool iridescent;
}

/// 按连击档位返回对应窑火色板（瓷白与纯黑双底色均保持高对比与温润质感）。
ComboTierPalette comboPaletteFor(ComboTier tier) {
  return switch (tier) {
    // T1 ×2~×9 · 素瓷暖琥珀
    ComboTier.t1 => const ComboTierPalette(
      primary: DirectionATokens.warmAmber,
      secondary: Color(0xFFF3C38E),
      gradientColors: [Color(0xFFF6C892), DirectionATokens.warmAmber],
      glowColor: DirectionATokens.warmAmber,
      barColors: [Color(0xFFF3B375), DirectionATokens.warmAmber],
      haloColor: Color(0xFFF3C38E),
      sparkPrimary: DirectionATokens.warmAmber,
      sparkSecondary: Color(0xFFF7CFA0),
      iridescent: false,
    ),
    // T2 ×10~×24 · 赤陶珊瑚初燃
    ComboTier.t2 => const ComboTierPalette(
      primary: Color(0xFFE35D3B),
      secondary: Color(0xFFFFA577),
      gradientColors: [Color(0xFFFFB284), Color(0xFFE35D3B), Color(0xFFB83D24)],
      glowColor: Color(0xFFFF885B),
      barColors: [Color(0xFFFFAD80), Color(0xFFE35D3B)],
      haloColor: Color(0xFFFF9B70),
      sparkPrimary: Color(0xFFE35D3B),
      sparkSecondary: Color(0xFFFFC196),
      iridescent: false,
    ),
    // T3 ×25~×49 · 绯红朱釉烈焰
    ComboTier.t3 => const ComboTierPalette(
      primary: Color(0xFFE23D59),
      secondary: Color(0xFFFF8FA3),
      gradientColors: [Color(0xFFFF98AA), Color(0xFFE23D59), Color(0xFFA81F3E)],
      glowColor: Color(0xFFFF6482),
      barColors: [Color(0xFFFF8FA3), Color(0xFFE23D59)],
      haloColor: Color(0xFFFF7A93),
      sparkPrimary: Color(0xFFE23D59),
      sparkSecondary: Color(0xFFFFC0A8),
      iridescent: false,
    ),
    // T4 ×50~×98 · 钧瓷紫霞窑变
    ComboTier.t4 => const ComboTierPalette(
      primary: Color(0xFFA855F7),
      secondary: Color(0xFFE9B8FF),
      gradientColors: [Color(0xFFF0C4FF), Color(0xFFA855F7), Color(0xFF6D28D9)],
      glowColor: Color(0xFFC084FC),
      barColors: [Color(0xFFE8B4FF), Color(0xFF9333EA)],
      haloColor: Color(0xFFC084FC),
      sparkPrimary: Color(0xFFA855F7),
      sparkSecondary: Color(0xFFFFDFB0),
      iridescent: false,
    ),
    // T5 ×99+ · 天青熔金传世流光
    ComboTier.t5 => const ComboTierPalette(
      primary: Color(0xFF5CC8F2),
      secondary: Color(0xFFFFC77D),
      gradientColors: [
        Color(0xFF7CE0FC),
        Color(0xFFC084FC),
        Color(0xFFFFB86C),
        Color(0xFF7CE0FC),
      ],
      glowColor: Color(0xFFB39DFF),
      barColors: [Color(0xFF7CE0FC), Color(0xFFC084FC), Color(0xFFFFB86C)],
      haloColor: Color(0xFF9CD4FC),
      sparkPrimary: Color(0xFF7CE0FC),
      sparkSecondary: Color(0xFFFFC77D),
      iridescent: true,
    ),
  };
}

/// 连击里程碑演出类型（随连击档位 T1~T5 逐级递进光晕与粒子张力，与背屏 combo.ts 保持同源）。
enum ComboCelebration { none, warmHop, sparkBurst, ringSpin, fullGlow }

/// 连击角标从第 2 击开始浮现，第 1 击维持分部位反应与常态大留白。
const int kComboBadgeMinCount = 2;

/// 连击角标在宠物舞台中的智能避让锚点（配合 FractionalTranslation 避免左右切换跳变）。
class ComboAnchorPlacement {
  const ComboAnchorPlacement({
    required this.x,
    required this.y,
    required this.alignRight,
  });

  /// 锚点横坐标：alignRight=false 时为角标左缘，alignRight=true 时为角标右缘。
  final double x;

  /// 锚点纵坐标（角标顶缘，始终位于触点上方以避开手指遮挡）。
  final double y;

  /// 是否右对齐（贴近舞台右侧肩部时向右对齐，避免多位数字挤占宠物五官）。
  final bool alignRight;
}

/// 根据触点归一化坐标计算「点击附近且不遮挡手指与宠物五官」的锚点位置。
ComboAnchorPlacement computeComboAnchorPlacement(
  Offset tapOriginNorm,
  double stageSize,
) {
  final relX = tapOriginNorm.dx.clamp(0.0, 1.0);
  final relY = tapOriginNorm.dy.clamp(0.0, 1.0);
  final tapX = relX * stageSize;
  final tapY = relY * stageSize;
  // 垂直落在触点上方，彻底避开指腹遮挡，同时限制在舞台可视高度内
  final y = (tapY - 66.0).clamp(-16.0, stageSize * 0.56);

  if (relX < 0.46) {
    // 触点在左半区：推向左肩外侧，左对齐向外延展，不压宠物脸部
    final x = (tapX - 38.0).clamp(-20.0, stageSize * 0.22);
    return ComboAnchorPlacement(x: x, y: y, alignRight: false);
  }
  // 触点在右半区或正中：推向右肩外侧，右对齐，不压五官且不冲出屏幕右缘
  final x = (tapX + 38.0).clamp(stageSize * 0.78, stageSize + 20.0);
  return ComboAnchorPlacement(x: x, y: y, alignRight: true);
}

/// 按点击次数取档位：×2 起 T1，×10 进 T2，×25 进 T3，×50 进 T4，×99 起 T5。
ComboTier comboTierFor(int count) {
  if (count >= 99) return ComboTier.t5;
  if (count >= 50) return ComboTier.t4;
  if (count >= 25) return ComboTier.t3;
  if (count >= 10) return ComboTier.t2;
  return ComboTier.t1;
}

/// 动态连击窗口：档位越高节奏越紧，超时即柔和淡出并清零。
int comboWindowMsFor(int count) {
  if (count >= 30) return 1100;
  if (count >= 10) return 1250;
  return 1400;
}

/// 结算规则：单轮连击前 3 击正常结算 pet_tap，其后仅在里程碑结算，避免刷级与写盘风暴。
bool shouldSettlePetTap(int count) {
  if (count <= 3) return true;
  if (count == 10 || count == 25 || count == 50 || count == 99) return true;
  return count > 99 && count % 50 == 0;
}

/// 连击庆祝节奏：严格对齐已确认的五档递进反馈阶梯。
ComboCelebration comboCelebrationFor(int count) {
  if (count == 99) return ComboCelebration.fullGlow;
  if (count > 99 && count % 50 == 0) return ComboCelebration.fullGlow;
  if (count >= 50 && count <= 98 && count % 10 == 0) {
    return ComboCelebration.ringSpin;
  }
  if (count == 25 || count == 30 || count == 40) {
    return ComboCelebration.sparkBurst;
  }
  if (count == 10 || count == 20) return ComboCelebration.warmHop;
  return ComboCelebration.none;
}

/// 常驻跳动连击角标：等宽数字 + 2px 暖琥珀倒计时条，超时自动回调外层清零。
///
/// 视觉完全由 [count] 与 [pulseSeed] 驱动：外层每点击一次递增 [pulseSeed]，
/// 内部重启过冲弹跳与倒计时，不依赖整页重建。
class ComboBadgeOverlay extends StatefulWidget {
  const ComboBadgeOverlay({
    super.key,
    required this.count,
    required this.pulseSeed,
    required this.isDarkCanvas,
    required this.onExpired,
    this.alignRight = true,
  });

  final int count;
  final int pulseSeed;
  final bool isDarkCanvas;
  final VoidCallback onExpired;
  final bool alignRight;

  @override
  State<ComboBadgeOverlay> createState() => _ComboBadgeOverlayState();
}

class _ComboBadgeOverlayState extends State<ComboBadgeOverlay>
    with TickerProviderStateMixin {
  late final AnimationController _popController;
  late final AnimationController _wobbleController;
  late final AnimationController _countdownController;
  late final AnimationController _breathController;

  @override
  void initState() {
    super.initState();
    _popController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _wobbleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    );
    _countdownController = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: comboWindowMsFor(widget.count)),
    );
    _breathController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );
    _countdownController.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        widget.onExpired();
      }
    });
    _startPulse();
  }

  @override
  void didUpdateWidget(covariant ComboBadgeOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pulseSeed != oldWidget.pulseSeed ||
        widget.count != oldWidget.count) {
      _startPulse();
    }
  }

  void _startPulse() {
    _countdownController.duration = Duration(
      milliseconds: comboWindowMsFor(widget.count),
    );
    _countdownController.forward(from: 0);
    _popController.forward(from: 0);
    // 所有连击档位都带奇偶微摆，随档位角度加大，提升点击反馈感
    _wobbleController.forward(from: 0);
    if (comboTierFor(widget.count) == ComboTier.t5) {
      if (!_breathController.isAnimating) {
        _breathController.repeat(reverse: true);
      }
    } else if (_breathController.isAnimating) {
      _breathController.stop();
      _breathController.value = 0;
    }
  }

  @override
  void dispose() {
    _popController.dispose();
    _wobbleController.dispose();
    _countdownController.dispose();
    _breathController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tier = comboTierFor(widget.count);
    final palette = comboPaletteFor(tier);
    final style = _ComboTierStyle.of(tier, widget.isDarkCanvas);

    return RepaintBoundary(
      child: IgnorePointer(
        child: Semantics(
          label: '连击 ${widget.count}',
          child: AnimatedBuilder(
          animation: Listenable.merge([
            _popController,
            _wobbleController,
            _countdownController,
            _breathController,
          ]),
          builder: (context, _) {
            final popT = _popController.value;
            // 0%~26% 骤然炸大过冲，26%~100% 弹性回落，打击感干脆利落
            final double popScale;
            final double popLiftY;
            if (popT < 0.26) {
              final k = Curves.easeOutCubic.transform(popT / 0.26);
              popScale = 0.92 + (style.popPeak - 0.92) * k;
              popLiftY = -style.popLift * k;
            } else {
              final k = Curves.easeOutBack.transform((popT - 0.26) / 0.74);
              popScale = style.popPeak + (1.0 - style.popPeak) * k;
              popLiftY = -style.popLift * (1.0 - k);
            }
            final wobbleDirection = widget.pulseSeed.isEven ? 1.0 : -1.0;
            final wobble =
                wobbleDirection *
                math.sin(_wobbleController.value * math.pi) *
                style.wobbleRadians;
            final breathPhase = _breathController.value;
            final breath = style.breathing
                ? 0.86 + 0.14 * Curves.easeInOut.transform(breathPhase)
                : 1.0;
            final remaining = (1.0 - _countdownController.value).clamp(
              0.0,
              1.0,
            );

            return Transform.translate(
              offset: Offset(0, popLiftY),
              child: Transform.rotate(
                angle: wobble,
                child: Transform.scale(
                  alignment: widget.alignRight
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  scale:
                      popScale *
                      (style.breathing ? 1.0 + (breath - 0.86) * 0.14 : 1.0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: widget.alignRight
                        ? CrossAxisAlignment.end
                        : CrossAxisAlignment.start,
                    children: [
                      if (style.kickerLabel != null) ...[
                        Text(
                          style.kickerLabel!,
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: 9.5,
                            height: 1.0,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.4,
                            color: palette.primary.withValues(
                              alpha: style.breathing ? breath : 0.92,
                            ),
                          ),
                        ),
                        const SizedBox(height: 2),
                      ],
                      _buildCountText(tier, palette, style, breath, breathPhase),
                      const SizedBox(height: 5),
                      _buildCountdownBar(palette, style, remaining, breath),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
      ),
    );
  }

  Widget _buildCountText(
    ComboTier tier,
    ComboTierPalette palette,
    _ComboTierStyle style,
    double breath,
    double breathPhase,
  ) {
    final text = Text(
      '×${widget.count}',
      key: const ValueKey('combo_badge_text'),
      maxLines: 1,
      softWrap: false,
      style: TextStyle(
        fontSize: style.fontSize,
        height: 0.96,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.8,
        fontFeatures: const [FontFeature.tabularFigures()],
        color: style.useGradient ? Colors.white : palette.primary,
        shadows: [
          Shadow(
            color: palette.glowColor.withValues(
              alpha: style.glowAlpha * breath,
            ),
            blurRadius: style.glowBlur,
          ),
          if (tier.index >= ComboTier.t2.index)
            Shadow(
              color: palette.primary.withValues(
                alpha: (widget.isDarkCanvas ? 0.56 : 0.34) * breath,
              ),
              blurRadius: style.glowBlur * 1.4,
              offset: const Offset(0, 2),
            ),
          if (!widget.isDarkCanvas)
            const Shadow(
              color: Color(0x66FFFFFF),
              blurRadius: 8,
              offset: Offset(0, 1),
            ),
        ],
      ),
    );

    if (!style.useGradient) return text;

    // T2 起启用多档窑火立体渐变；T5 随 breathPhase 平滑流动扫色
    final shift = palette.iridescent ? (breathPhase * 2.0 - 1.0) * 0.65 : 0.0;
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (bounds) => LinearGradient(
        begin: palette.iridescent
            ? Alignment(-1.0 + shift, -0.6)
            : Alignment.topCenter,
        end: palette.iridescent
            ? Alignment(1.0 + shift, 0.8)
            : Alignment.bottomCenter,
        colors: palette.gradientColors,
      ).createShader(bounds),
      child: text,
    );
  }

  Widget _buildCountdownBar(
    ComboTierPalette palette,
    _ComboTierStyle style,
    double remaining,
    double breath,
  ) {
    return Container(
      width: style.barWidth,
      height: 3.5,
      decoration: BoxDecoration(
        color: palette.primary.withValues(alpha: 0.20),
        borderRadius: BorderRadius.circular(99),
      ),
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: remaining,
        heightFactor: 1,
        alignment: Alignment.centerLeft,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: palette.barColors),
            borderRadius: BorderRadius.circular(99),
            boxShadow: [
              BoxShadow(
                color: palette.glowColor.withValues(
                  alpha: (style.barGlow ? 0.68 : 0.34) * breath,
                ),
                blurRadius: style.barGlow ? 8 : 4,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 档位视觉参数表：字号、过冲峰值、上弹幅度、渐变开关、微摆、辉光与倒计时条宽度。
class _ComboTierStyle {
  const _ComboTierStyle({
    required this.fontSize,
    required this.popPeak,
    required this.popLift,
    required this.useGradient,
    required this.wobbleRadians,
    required this.glowAlpha,
    required this.glowBlur,
    required this.barWidth,
    required this.barGlow,
    required this.breathing,
    this.kickerLabel,
  });

  final double fontSize;
  final double popPeak;
  final double popLift;
  final bool useGradient;
  final double wobbleRadians;
  final double glowAlpha;
  final double glowBlur;
  final double barWidth;
  final bool barGlow;
  final bool breathing;
  final String? kickerLabel;

  static _ComboTierStyle of(ComboTier tier, bool isDarkCanvas) {
    return switch (tier) {
      ComboTier.t1 => _ComboTierStyle(
        fontSize: 22,
        popPeak: 1.32,
        popLift: 4.5,
        useGradient: false,
        wobbleRadians: 2.0 * math.pi / 180,
        glowAlpha: isDarkCanvas ? 0.45 : 0.24,
        glowBlur: 10,
        barWidth: 52,
        barGlow: false,
        breathing: false,
      ),
      ComboTier.t2 => _ComboTierStyle(
        fontSize: 26,
        popPeak: 1.38,
        popLift: 5.5,
        useGradient: true,
        wobbleRadians: 3.2 * math.pi / 180,
        glowAlpha: isDarkCanvas ? 0.66 : 0.36,
        glowBlur: 14,
        barWidth: 58,
        barGlow: false,
        breathing: false,
      ),
      ComboTier.t3 => _ComboTierStyle(
        fontSize: 30,
        popPeak: 1.44,
        popLift: 6.5,
        useGradient: true,
        wobbleRadians: 4.8 * math.pi / 180,
        glowAlpha: isDarkCanvas ? 0.78 : 0.42,
        glowBlur: 16,
        barWidth: 64,
        barGlow: true,
        breathing: false,
        kickerLabel: 'COMBO',
      ),
      ComboTier.t4 => _ComboTierStyle(
        fontSize: 35,
        popPeak: 1.50,
        popLift: 7.5,
        useGradient: true,
        wobbleRadians: 5.5 * math.pi / 180,
        glowAlpha: isDarkCanvas ? 0.88 : 0.48,
        glowBlur: 20,
        barWidth: 70,
        barGlow: true,
        breathing: false,
        kickerLabel: 'FEVER',
      ),
      ComboTier.t5 => _ComboTierStyle(
        fontSize: 40,
        popPeak: 1.56,
        popLift: 8.5,
        useGradient: true,
        wobbleRadians: 6.0 * math.pi / 180,
        glowAlpha: isDarkCanvas ? 0.96 : 0.58,
        glowBlur: 24,
        barWidth: 78,
        barGlow: true,
        breathing: true,
        kickerLabel: 'MAX',
      ),
    };
  }
}
