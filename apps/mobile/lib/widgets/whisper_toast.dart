import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/feedback_choreographer.dart';
import '../theme/direction_a_theme.dart';
import 'frosted_surface.dart';

// 方向 A · 温润极简全局轻语反馈胶囊
// 具备：语义情绪配色（暖琥珀 / 高危克制朱红 / 中性暖石）、底部浮岛上方弹性入场、
// 退场轻飘消散、连续触发微脉冲、庆贺柔光扫过、高危顿挫微摆、底部极细倒计时微迹、
// 暖琥珀数值高亮、触觉波形起伏与按需直达快捷动作。
class WhisperToast extends StatefulWidget {
  const WhisperToast({
    super.key,
    required this.visible,
    required this.message,
    required this.revision,
    this.tone = WhisperTone.calm,
    this.hapticTimelineMs,
    this.actionLabel,
    this.onActionTap,
    this.durationMs = 2200,
  });

  final bool visible;
  final String message;
  final int revision;
  final WhisperTone tone;
  final List<int>? hapticTimelineMs;
  final String? actionLabel;
  final VoidCallback? onActionTap;
  final int durationMs;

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
  late final AnimationController _countdownController;
  String _lastDisplayMessage = '';
  WhisperTone _lastTone = WhisperTone.calm;
  List<int>? _lastTimelineMs;
  String? _lastActionLabel;

  @override
  void initState() {
    super.initState();
    _lastDisplayMessage = widget.message;
    _lastTone = widget.tone;
    _lastTimelineMs = widget.hapticTimelineMs;
    _lastActionLabel = widget.actionLabel;

    _visibilityController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
      reverseDuration: const Duration(milliseconds: 190),
      value: widget.visible ? 1.0 : 0.0,
    );

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );

    _countdownController = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: widget.durationMs.clamp(800, 6000)),
    );

    if (widget.visible) {
      _pulseController.forward(from: 0);
      _countdownController.forward(from: 0);
    }
  }

  @override
  void didUpdateWidget(covariant WhisperToast oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.message.isNotEmpty) {
      _lastDisplayMessage = widget.message;
    }
    if (widget.visible) {
      _lastTone = widget.tone;
      _lastActionLabel = widget.actionLabel;
    }
    if (widget.hapticTimelineMs != null) {
      _lastTimelineMs = widget.hapticTimelineMs;
    }

    if (widget.visible && !oldWidget.visible) {
      _visibilityController.forward();
      _pulseController.forward(from: 0);
      _restartCountdown();
    } else if (!widget.visible && oldWidget.visible) {
      _visibilityController.reverse();
      _countdownController.stop();
    } else if (widget.visible && widget.revision != oldWidget.revision) {
      // 连续触发时不闪灭，通过微弹性脉冲与进度重置平滑反馈
      _pulseController.forward(from: 0);
      _restartCountdown();
    }
  }

  void _restartCountdown() {
    _countdownController.duration = Duration(
      milliseconds: widget.durationMs.clamp(800, 6000),
    );
    _countdownController.forward(from: 0);
  }

  @override
  void dispose() {
    _visibilityController.dispose();
    _pulseController.dispose();
    _countdownController.dispose();
    super.dispose();
  }

  Color _accentColorFor(WhisperTone tone) => switch (tone) {
        WhisperTone.highRisk => DirectionATokens.dangerCrimson,
        WhisperTone.notice => DirectionATokens.mutedStone,
        WhisperTone.calm ||
        WhisperTone.celebrate ||
        WhisperTone.decision ||
        WhisperTone.sync =>
          DirectionATokens.warmAmber,
      };

  TextSpan _buildRichMessage(String text, Color accentColor) {
    const baseStyle = TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w500,
      height: 1.25,
      color: DirectionATokens.charcoalSub,
    );
    final accentStyle = TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w700,
      height: 1.25,
      color: accentColor == DirectionATokens.mutedStone
          ? DirectionATokens.warmAmber
          : accentColor,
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

  Widget _buildPrefix({
    required WhisperTone tone,
    required Color accentColor,
    required List<int>? timeline,
    required double pulseT,
  }) {
    if (timeline != null && timeline.isNotEmpty) {
      return _AnimatedHapticWaveform(
        timelineMs: timeline,
        progress: pulseT,
        color: accentColor,
      );
    }

    final boost = pulseT > 0 && pulseT < 1 ? math.sin(pulseT * math.pi) : 0.0;
    return switch (tone) {
      WhisperTone.celebrate => Transform.scale(
          scale: 1.0 + boost * 0.28,
          child: Icon(
            Icons.auto_awesome_rounded,
            size: 14,
            color: accentColor,
          ),
        ),
      WhisperTone.sync => Transform.rotate(
          angle: pulseT * math.pi,
          child: Icon(
            Icons.sync_rounded,
            size: 14,
            color: accentColor,
          ),
        ),
      WhisperTone.decision || WhisperTone.highRisk => _AlertPulseBeacon(
          color: accentColor,
          progress: pulseT,
        ),
      WhisperTone.calm || WhisperTone.notice => _ToneBreathDot(
          color: accentColor,
          progress: pulseT,
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        _visibilityController,
        _pulseController,
        _countdownController,
      ]),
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
            ? math.sin(pulseT * math.pi) * 0.038
            : 0.0;

        final tone = widget.visible ? widget.tone : _lastTone;
        final accentColor = _accentColorFor(tone);
        // 高危提醒附带一次克制的横向顿挫微摆，呼应线性马达警示感
        final shakeX = tone == WhisperTone.highRisk && pulseT > 0 && pulseT < 1
            ? math.sin(pulseT * math.pi * 4) * (1.0 - pulseT) * 2.6
            : 0.0;

        final displayText =
            widget.visible && widget.message.isNotEmpty
                ? widget.message
                : _lastDisplayMessage;
        final timeline = widget.hapticTimelineMs ?? _lastTimelineMs;
        final actionLabel = widget.visible ? widget.actionLabel : _lastActionLabel;
        final hasAction =
            widget.visible && actionLabel != null && widget.onActionTap != null;
        final remaining = (1.0 - _countdownController.value).clamp(0.0, 1.0);
        final showShimmer =
            (tone == WhisperTone.celebrate || tone == WhisperTone.sync) &&
            pulseT > 0 &&
            pulseT < 1;

        Widget pill = FrostedSurface(
          borderRadius: 99,
          padding: EdgeInsets.zero,
          opacity: 0.93,
          blur: 18,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(99),
              border: tone == WhisperTone.highRisk
                  ? Border.all(
                      color: DirectionATokens.dangerCrimson.withValues(
                        alpha: 0.34 + (1.0 - pulseT) * 0.22,
                      ),
                      width: 1,
                    )
                  : tone == WhisperTone.celebrate || tone == WhisperTone.decision
                      ? Border.all(
                          color: DirectionATokens.warmAmber.withValues(
                            alpha: 0.24 + (1.0 - pulseT) * 0.18,
                          ),
                          width: 0.9,
                        )
                      : null,
            ),
            child: Stack(
              children: [
                // 庆贺 / 联动时的极轻暖琥珀瓷釉扫光
                if (showShimmer)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment(-1.6 + pulseT * 3.2, -0.3),
                            end: Alignment(-0.8 + pulseT * 3.2, 0.3),
                            colors: [
                              Colors.transparent,
                              accentColor.withValues(
                                alpha: (1.0 - pulseT) * 0.14,
                              ),
                              Colors.transparent,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    15,
                    8,
                    hasAction ? 8 : 15,
                    9,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildPrefix(
                        tone: tone,
                        accentColor: accentColor,
                        timeline: timeline,
                        pulseT: pulseT,
                      ),
                      const SizedBox(width: 8),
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
                            _buildRichMessage(displayText, accentColor),
                            key: ValueKey(displayText),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      if (actionLabel != null && actionLabel.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Container(
                          key: const ValueKey('whisper_toast_action'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 3.5,
                          ),
                          decoration: BoxDecoration(
                            color: accentColor.withValues(alpha: 0.13),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                actionLabel,
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  height: 1.1,
                                  color: accentColor,
                                ),
                              ),
                              const SizedBox(width: 1),
                              Icon(
                                Icons.chevron_right_rounded,
                                size: 13,
                                color: accentColor,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                // 底部极细 1.5px 自动退场进度微迹，与停留时长完全同频
                Positioned(
                  left: 18,
                  right: 18,
                  bottom: 2,
                  child: IgnorePointer(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: SizedBox(
                        height: 1.5,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: FractionallySizedBox(
                            widthFactor: remaining,
                            heightFactor: 1,
                            child: ColoredBox(
                              color: accentColor.withValues(alpha: 0.36),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );

        if (hasAction) {
          pill = Semantics(
            button: true,
            label: '$displayText，$actionLabel',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onActionTap,
              child: pill,
            ),
          );
        } else {
          pill = IgnorePointer(child: pill);
        }

        return Opacity(
          opacity: opacity.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(shakeX, translateY),
            child: Transform.scale(
              scale: baseScale + pulseBoost,
              child: pill,
            ),
          ),
        );
      },
    );
  }
}

// 极简语义呼吸光点（无触觉波形时作为轻语胶囊前缀点睛）
class _ToneBreathDot extends StatelessWidget {
  const _ToneBreathDot({required this.color, required this.progress});

  final Color color;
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
          color: color,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: color.withValues(alpha: 0.28 + boost * 0.32),
              blurRadius: 4 + boost * 4,
            ),
          ],
        ),
      ),
    );
  }
}

// 决策 / 高危提醒扩散光圈信标（仅在触发脉冲时扩散一轮，不常驻空转）
class _AlertPulseBeacon extends StatelessWidget {
  const _AlertPulseBeacon({required this.color, required this.progress});

  final Color color;
  final double progress;

  @override
  Widget build(BuildContext context) {
    final ringVisible = progress > 0 && progress < 1;
    final eased = Curves.easeOutCubic.transform(progress);
    final ringFade = (1.0 - progress).clamp(0.0, 1.0);
    return SizedBox(
      width: 14,
      height: 14,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          if (ringVisible)
            Transform.scale(
              scale: 0.7 + eased * 1.15,
              child: Container(
                width: 11,
                height: 11,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: color.withValues(alpha: ringFade * 0.7),
                    width: 1.4,
                  ),
                ),
              ),
            ),
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: color.withValues(alpha: 0.34),
                  blurRadius: 5,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// 动态线性马达波形微标（按脉冲毫秒长度比例渲染，并在每次触发时错峰轻跃）
class _AnimatedHapticWaveform extends StatelessWidget {
  const _AnimatedHapticWaveform({
    required this.timelineMs,
    required this.progress,
    required this.color,
  });

  final List<int> timelineMs;
  final double progress;
  final Color color;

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
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        );
      }),
    );
  }
}
