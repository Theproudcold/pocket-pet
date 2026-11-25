import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

import '../services/haptic_director.dart';
import '../services/sound_director.dart';
import '../services/sound_models.dart';
import '../theme/direction_a_theme.dart';

// 方向 A 通用毛玻璃表面容器（无杂乱边框，依靠极细高光描边与柔和暖影分层）
// 对悬浮在动态内容之上的浮层（Dock / Toast / 预览条）启用实时 BackdropFilter 并加 RepaintBoundary 隔离；
// 对滚动列表内位于柔和单色渐变背景上的静态卡片，可设 useBackdropBlur: false 跳过离屏高斯模糊以保障 120Hz 滚动流畅度。
class FrostedSurface extends StatelessWidget {
  const FrostedSurface({
    super.key,
    required this.child,
    this.borderRadius = 26,
    this.padding = const EdgeInsets.all(16),
    this.opacity = 0.86,
    this.blur = 18,
    this.useBackdropBlur = true,
  });

  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry padding;
  final double opacity;
  final double blur;
  final bool useBackdropBlur;

  @override
  Widget build(BuildContext context) {
    final surfaceContent = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: Colors.white.withValues(
          alpha: useBackdropBlur ? opacity : (opacity + 0.04).clamp(0.0, 0.96),
        ),
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.78),
          width: 1,
        ),
      ),
      child: child,
    );

    if (!useBackdropBlur || blur <= 0) {
      return Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(borderRadius),
          boxShadow: DirectionATokens.softCardShadow,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(borderRadius),
          child: surfaceContent,
        ),
      );
    }

    return RepaintBoundary(
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(borderRadius),
          boxShadow: DirectionATokens.softCardShadow,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(borderRadius),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
            child: surfaceContent,
          ),
        ),
      ),
    );
  }
}

// 高危决策专用：长按 1000ms 蓄力确认按钮
// 具备 25% / 50% / 75% 递增触觉刻度、蓄力微幅高频震感与 100% 锁定冲击反馈
class HoldToConfirmButton extends StatefulWidget {
  const HoldToConfirmButton({
    super.key,
    required this.label,
    required this.onConfirmed,
    this.duration = const Duration(milliseconds: 1000),
    this.accentColor = DirectionATokens.dangerCrimson,
  });

  final String label;
  final VoidCallback onConfirmed;
  final Duration duration;
  final Color accentColor;

  @override
  State<HoldToConfirmButton> createState() => _HoldToConfirmButtonState();
}

class _HoldToConfirmButtonState extends State<HoldToConfirmButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _completed = false;
  int _lastMilestone = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration)
      ..addListener(_handleProgressTick)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed && !_completed) {
          _completed = true;
          HapticDirector.instance.play(PetHapticPattern.holdConfirm);
          SoundDirector.instance.play(PetSoundCue.holdConfirm);
          widget.onConfirmed();
        }
      });
  }

  void _handleProgressTick() {
    if (_controller.status != AnimationStatus.forward) return;
    final v = _controller.value;
    if (v >= 0.75 && _lastMilestone < 3) {
      _lastMilestone = 3;
      HapticDirector.instance.play(PetHapticPattern.holdTickStrong);
      SoundDirector.instance.play(PetSoundCue.holdTickStrong);
    } else if (v >= 0.50 && _lastMilestone < 2) {
      _lastMilestone = 2;
      HapticDirector.instance.play(PetHapticPattern.holdTickMedium);
      SoundDirector.instance.play(PetSoundCue.holdTickMedium);
    } else if (v >= 0.25 && _lastMilestone < 1) {
      _lastMilestone = 1;
      HapticDirector.instance.play(PetHapticPattern.holdTickLight);
      SoundDirector.instance.play(PetSoundCue.holdTickLight);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _startHold() {
    _completed = false;
    _lastMilestone = 0;
    HapticDirector.instance.play(PetHapticPattern.holdTickLight);
    SoundDirector.instance.play(PetSoundCue.holdTickLight);
    _controller.forward(from: 0);
  }

  void _cancelHold() {
    if (!_completed) {
      if (_controller.value > 0.12) {
        HapticDirector.instance.play(PetHapticPattern.decisionDeny);
        SoundDirector.instance.play(PetSoundCue.decisionDeny);
      }
      _lastMilestone = 0;
      _controller.animateBack(
        0,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => _startHold(),
      onTapUp: (_) => _cancelHold(),
      onTapCancel: _cancelHold,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final progress = _controller.value;
          final isCharging =
              _controller.status == AnimationStatus.forward && progress > 0.05;
          // 蓄力过程克制高频微颤（0.6px ~ 2.0px），模拟线性马达渐强阻力感
          final jitterAmp = isCharging ? (0.6 + progress * 1.4) : 0.0;
          final jitterX = isCharging
              ? math.sin(progress * math.pi * 22) * jitterAmp
              : 0.0;
          final scale = isCharging ? (1.0 - progress * 0.018) : 1.0;

          return Transform.translate(
            offset: Offset(jitterX, 0),
            child: Transform.scale(
              scale: scale,
              child: Container(
                height: 48,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: isCharging
                      ? [
                          BoxShadow(
                            color: widget.accentColor
                                .withValues(alpha: 0.12 + progress * 0.22),
                            blurRadius: 12 + progress * 12,
                            spreadRadius: progress * 1.5,
                          ),
                        ]
                      : null,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(24),
                  child: Container(
                    decoration: BoxDecoration(
                      color: widget.accentColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(
                        color: widget.accentColor
                            .withValues(alpha: 0.32 + progress * 0.45),
                      ),
                    ),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Align(
                          alignment: Alignment.centerLeft,
                          child: FractionallySizedBox(
                            widthFactor: progress,
                            heightFactor: 1,
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [
                                    widget.accentColor.withValues(alpha: 0.88),
                                    widget.accentColor,
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Text(
                            progress > 0.05
                                ? '蓄力确认 ${(progress * 100).round()}%'
                                : widget.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: progress > 0.45
                                  ? Colors.white
                                  : widget.accentColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
