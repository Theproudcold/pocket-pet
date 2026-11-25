import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/direction_a_theme.dart';
import 'frosted_surface.dart';

// 方向 A · 温润极简全局轻语反馈胶囊
// 具备：底部浮岛上方弹性入场、退场轻飘消散、连续触发微脉冲、暖琥珀数值高亮与触觉波形起伏
class WhisperToast extends StatefulWidget {
  const WhisperToast({
    super.key,
    required this.visible,
    required this.message,
    required this.revision,
    this.hapticTimelineMs,
  });

  final bool visible;
  final String message;
  final int revision;
  final List<int>? hapticTimelineMs;

  @override
  State<WhisperToast> createState() => _WhisperToastState();
}

class _WhisperToastState extends State<WhisperToast>
    with TickerProviderStateMixin {
  // 高亮文案中的核心增益数值（如 心情 +6、饱食 +30、+20 金币、LV.2、×3）
  static final RegExp _highlightPattern = RegExp(
    r'(?:心情|饱食|健康|清洁)\s*[+＋]\d+|[+＋]\d+\s*(?:金币|EXP|心情|饱食|健康)|LV\.\d+|×\d+',
  );

  late final AnimationController _visibilityController;
  late final AnimationController _pulseController;
  String _lastDisplayMessage = '';
  List<int>? _lastTimelineMs;

  @override
  void initState() {
    super.initState();
    _lastDisplayMessage = widget.message;
    _lastTimelineMs = widget.hapticTimelineMs;

    _visibilityController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
      reverseDuration: const Duration(milliseconds: 190),
      value: widget.visible ? 1.0 : 0.0,
    );

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
    );

    if (widget.visible) {
      _pulseController.forward(from: 0);
    }
  }

  @override
  void didUpdateWidget(covariant WhisperToast oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.message.isNotEmpty) {
      _lastDisplayMessage = widget.message;
    }
    if (widget.hapticTimelineMs != null) {
      _lastTimelineMs = widget.hapticTimelineMs;
    }

    if (widget.visible && !oldWidget.visible) {
      _visibilityController.forward();
      _pulseController.forward(from: 0);
    } else if (!widget.visible && oldWidget.visible) {
      _visibilityController.reverse();
    } else if (widget.visible && widget.revision != oldWidget.revision) {
      // 连续触发时不闪灭，通过微弹性脉冲平滑反馈
      _pulseController.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _visibilityController.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  TextSpan _buildRichMessage(String text) {
    const baseStyle = TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w500,
      height: 1.25,
      color: DirectionATokens.charcoalSub,
    );
    const accentStyle = TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w700,
      height: 1.25,
      color: DirectionATokens.warmAmber,
    );

    final matches = _highlightPattern.allMatches(text);
    if (matches.isEmpty) {
      return TextSpan(text: text, style: baseStyle);
    }

    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final m in matches) {
      if (m.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, m.start)));
      }
      spans.add(
        TextSpan(
          text: text.substring(m.start, m.end),
          style: accentStyle,
        ),
      );
      cursor = m.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }
    return TextSpan(style: baseStyle, children: spans);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([_visibilityController, _pulseController]),
      builder: (context, _) {
        final v = _visibilityController.value;
        if (v == 0 && !widget.visible) {
          return const SizedBox.shrink();
        }

        final isReversing =
            _visibilityController.status == AnimationStatus.reverse;
        final opacity = isReversing
            ? Curves.easeInCubic.transform(v)
            : Curves.easeOutCubic.transform(v);

        // 入场由下方 12px 轻浮就位；退场向上轻飘 6px 柔和消散
        final translateY = isReversing
            ? -(1.0 - Curves.easeInCubic.transform(v)) * 6.0
            : (1.0 - Curves.easeOutCubic.transform(v)) * 12.0;

        // 入场轻弹性放大 + 连续触发微脉冲
        final baseScale = isReversing
            ? 0.96 + 0.04 * Curves.easeInCubic.transform(v)
            : 0.90 + 0.10 * Curves.easeOutBack.transform(v);
        final pulseT = _pulseController.value;
        final pulseBoost = pulseT > 0 && pulseT < 1
            ? math.sin(pulseT * math.pi) * 0.042
            : 0.0;

        final displayText =
            widget.visible && widget.message.isNotEmpty
                ? widget.message
                : _lastDisplayMessage;
        final timeline = widget.hapticTimelineMs ?? _lastTimelineMs;

        return Opacity(
          opacity: opacity.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, translateY),
            child: Transform.scale(
              scale: baseScale + pulseBoost,
              child: FrostedSurface(
                borderRadius: 99,
                padding: const EdgeInsets.symmetric(
                  horizontal: 15,
                  vertical: 8,
                ),
                opacity: 0.92,
                blur: 18,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (timeline != null && timeline.isNotEmpty) ...[
                      _AnimatedHapticWaveform(
                        timelineMs: timeline,
                        progress: pulseT,
                      ),
                      const SizedBox(width: 8),
                    ] else ...[
                      _AmberBreathDot(progress: pulseT),
                      const SizedBox(width: 8),
                    ],
                    Flexible(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 180),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, anim) {
                          return FadeTransition(
                            opacity: anim,
                            child: SlideTransition(
                              position: Tween<Offset>(
                                begin: const Offset(0, 0.22),
                                end: Offset.zero,
                              ).animate(anim),
                              child: child,
                            ),
                          );
                        },
                        child: Text.rich(
                          _buildRichMessage(displayText),
                          key: ValueKey(displayText),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

// 极简暖琥珀呼吸光点（无触觉波形时作为轻语胶囊前缀点睛）
class _AmberBreathDot extends StatelessWidget {
  const _AmberBreathDot({required this.progress});

  final double progress;

  @override
  Widget build(BuildContext context) {
    final boost =
        progress > 0 && progress < 1 ? math.sin(progress * math.pi) : 0.0;
    return Transform.scale(
      scale: 1.0 + boost * 0.35,
      child: Container(
        width: 6.5,
        height: 6.5,
        decoration: BoxDecoration(
          color: DirectionATokens.warmAmber,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: DirectionATokens.warmAmber.withValues(
                alpha: 0.28 + boost * 0.32,
              ),
              blurRadius: 4 + boost * 4,
            ),
          ],
        ),
      ),
    );
  }
}

// 动态线性马达波形微标（按脉冲毫秒长度比例渲染，并在每次触发时错峰轻跃）
class _AnimatedHapticWaveform extends StatelessWidget {
  const _AnimatedHapticWaveform({
    required this.timelineMs,
    required this.progress,
  });

  final List<int> timelineMs;
  final double progress;

  @override
  Widget build(BuildContext context) {
    final pulses = <int>[];
    for (var i = 0; i < timelineMs.length; i += 2) {
      pulses.add(timelineMs[i]);
    }
    if (pulses.isEmpty) return const SizedBox.shrink();

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(pulses.length, (index) {
        final baseH = (5.0 + (pulses[index] / 28.0) * 7.5).clamp(5.0, 12.5);
        // 依次错峰波浪，模拟真实马达震动序列
        final phase = ((progress * 1.45) - index * 0.16).clamp(0.0, 1.0);
        final wave =
            progress > 0 && progress < 1 ? math.sin(phase * math.pi) * 3.5 : 0.0;
        return Container(
          width: 2.4,
          height: (baseH + wave).clamp(4.5, 15.0),
          margin: const EdgeInsets.symmetric(horizontal: 1.25),
          decoration: BoxDecoration(
            color: DirectionATokens.warmAmber,
            borderRadius: BorderRadius.circular(2),
          ),
        );
      }),
    );
  }
}
