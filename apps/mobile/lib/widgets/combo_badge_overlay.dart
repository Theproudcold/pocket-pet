import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/direction_a_theme.dart';

/// 连击视觉档位（T1 ~ T5），与小米 17 Pro 背屏保持同一套阶梯语义。
enum ComboTier { t1, t2, t3, t4, t5 }

/// 连击里程碑演出类型（全部遵循方向 A 暖琥珀 + 象牙柔光，不做页游彩虹特效）。
enum ComboCelebration { none, warmHop, sparkBurst, ringSpin, fullGlow }

/// 连击角标从第 2 击开始浮现，第 1 击维持分部位反应与常态大留白。
const int kComboBadgeMinCount = 2;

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
  });

  final int count;
  final int pulseSeed;
  final bool isDarkCanvas;
  final VoidCallback onExpired;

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
    final style = _ComboTierStyle.of(tier, widget.isDarkCanvas);

    return IgnorePointer(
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
            final breath = style.breathing
                ? 0.86 +
                      0.14 * Curves.easeInOut.transform(_breathController.value)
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
                  alignment: Alignment.centerRight,
                  scale:
                      popScale *
                      (style.breathing ? 1.0 + (breath - 0.86) * 0.14 : 1.0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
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
                            color: DirectionATokens.warmAmber.withValues(
                              alpha: style.breathing ? breath : 0.9,
                            ),
                          ),
                        ),
                        const SizedBox(height: 2),
                      ],
                      _buildCountText(tier, style, breath),
                      const SizedBox(height: 5),
                      _buildCountdownBar(style, remaining, breath),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildCountText(ComboTier tier, _ComboTierStyle style, double breath) {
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
        color: style.useGradient ? Colors.white : style.textColor,
        shadows: [
          Shadow(
            color: style.glowColor.withValues(alpha: style.glowAlpha * breath),
            blurRadius: style.glowBlur,
          ),
          if (tier.index >= ComboTier.t3.index)
            Shadow(
              color: DirectionATokens.warmAmber.withValues(
                alpha: (widget.isDarkCanvas ? 0.52 : 0.34) * breath,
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

    // T3 起启用暖金高光渐变，保持字形锐利且在瓷白/纯黑双底色下均具立体冲击力
    final colors = tier == ComboTier.t5
        ? const [Color(0xFFFFE5BA), Color(0xFFEA883C), Color(0xFFC45B18)]
        : const [Color(0xFFF7CFA0), DirectionATokens.warmAmber, Color(0xFFC86220)];
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (bounds) => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: colors,
      ).createShader(bounds),
      child: text,
    );
  }

  Widget _buildCountdownBar(
    _ComboTierStyle style,
    double remaining,
    double breath,
  ) {
    return Container(
      width: style.barWidth,
      height: 3.5,
      decoration: BoxDecoration(
        color: DirectionATokens.warmAmber.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(99),
      ),
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: remaining,
        heightFactor: 1,
        alignment: Alignment.centerLeft,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: style.barGlow
                  ? const [Color(0xFFFFDFB0), DirectionATokens.warmAmber]
                  : const [Color(0xFFF3B375), DirectionATokens.warmAmber],
            ),
            borderRadius: BorderRadius.circular(99),
            boxShadow: [
              BoxShadow(
                color: DirectionATokens.warmAmber.withValues(
                  alpha: (style.barGlow ? 0.65 : 0.32) * breath,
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

/// 档位视觉参数表：字号、过冲峰值、上弹幅度、渐变、微摆、辉光与倒计时条宽度。
class _ComboTierStyle {
  const _ComboTierStyle({
    required this.fontSize,
    required this.popPeak,
    required this.popLift,
    required this.useGradient,
    required this.wobbleRadians,
    required this.textColor,
    required this.glowColor,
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
  final Color textColor;
  final Color glowColor;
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
        textColor: DirectionATokens.warmAmber,
        glowColor: DirectionATokens.warmAmber,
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
        useGradient: false,
        wobbleRadians: 3.2 * math.pi / 180,
        textColor: DirectionATokens.warmAmber,
        glowColor: const Color(0xFFF3C38E),
        glowAlpha: isDarkCanvas ? 0.65 : 0.34,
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
        textColor: DirectionATokens.warmAmber,
        glowColor: const Color(0xFFF3C38E),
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
        textColor: DirectionATokens.warmAmber,
        glowColor: const Color(0xFFFFD8A3),
        glowAlpha: isDarkCanvas ? 0.88 : 0.48,
        glowBlur: 20,
        barWidth: 70,
        barGlow: true,
        breathing: false,
        kickerLabel: 'HOT',
      ),
      ComboTier.t5 => _ComboTierStyle(
        fontSize: 40,
        popPeak: 1.56,
        popLift: 8.5,
        useGradient: true,
        wobbleRadians: 6.0 * math.pi / 180,
        textColor: DirectionATokens.warmAmber,
        glowColor: const Color(0xFFFFE1B3),
        glowAlpha: isDarkCanvas ? 0.96 : 0.56,
        glowBlur: 24,
        barWidth: 78,
        barGlow: true,
        breathing: true,
        kickerLabel: 'MAX',
      ),
    };
  }
}
