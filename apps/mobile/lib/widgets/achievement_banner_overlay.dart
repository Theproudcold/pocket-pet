import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../engine/achievements.dart';
import '../theme/direction_a_theme.dart';
import 'frosted_surface.dart';

/// 方向 A 温润极简「成就达成」顶部纪念浮层
/// 具备：顶部弹性滑入、暖琥珀徽章脉冲与瓷釉扫光、底部 2px 自动退场进度轨、
/// 支持上滑轻扫收起或轻触直达成长档案。
class AchievementBannerOverlay extends StatefulWidget {
  const AchievementBannerOverlay({
    super.key,
    required this.achievement,
    this.extraCount = 0,
    this.autoDismissDuration = const Duration(milliseconds: 3800),
    required this.onTap,
    required this.onDismiss,
  });

  final PetAchievement achievement;
  final int extraCount;
  final Duration autoDismissDuration;
  final VoidCallback onTap;
  final VoidCallback onDismiss;

  @override
  State<AchievementBannerOverlay> createState() =>
      _AchievementBannerOverlayState();
}

class _AchievementBannerOverlayState extends State<AchievementBannerOverlay>
    with TickerProviderStateMixin {
  late final AnimationController _entryController;
  late final AnimationController _glowController;
  late final AnimationController _countdownController;
  bool _dismissing = false;
  double _dragOffsetY = 0.0;

  @override
  void initState() {
    super.initState();
    _entryController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
      reverseDuration: const Duration(milliseconds: 210),
    );
    _glowController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 760),
    );
    _countdownController = AnimationController(
      vsync: this,
      duration: widget.autoDismissDuration,
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _triggerDismiss();
        }
      });

    _playEntrance();
  }

  @override
  void didUpdateWidget(covariant AchievementBannerOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.achievement.id != oldWidget.achievement.id ||
        widget.extraCount != oldWidget.extraCount) {
      _dismissing = false;
      _dragOffsetY = 0.0;
      _playEntrance();
    }
  }

  void _playEntrance() {
    _entryController.forward(from: 0);
    _glowController.forward(from: 0);
    _countdownController.duration = widget.autoDismissDuration;
    _countdownController.forward(from: 0);
  }

  Future<void> _triggerDismiss() async {
    if (_dismissing || !mounted) return;
    _dismissing = true;
    _countdownController.stop();
    await _entryController.reverse();
    if (mounted) {
      widget.onDismiss();
    }
  }

  @override
  void dispose() {
    _entryController.dispose();
    _glowController.dispose();
    _countdownController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;
    return Positioned(
      top: topInset + 12,
      left: 18,
      right: 18,
      child: AnimatedBuilder(
        animation: Listenable.merge([
          _entryController,
          _glowController,
          _countdownController,
        ]),
        builder: (context, _) {
          final v = _entryController.value;
          final isReversing =
              _entryController.status == AnimationStatus.reverse;
          final opacity = isReversing
              ? Curves.easeInCubic.transform(v)
              : Curves.easeOutCubic.transform(v);
          final slideY = isReversing
              ? -(1.0 - Curves.easeInCubic.transform(v)) * 24.0
              : -(1.0 - Curves.easeOutBack.transform(v)) * 28.0;
          final scale = isReversing
              ? 0.96 + 0.04 * Curves.easeInCubic.transform(v)
              : 0.94 + 0.06 * Curves.easeOutBack.transform(v);

          final glowT = _glowController.value;
          final badgeBoost =
              glowT > 0 && glowT < 1 ? math.sin(glowT * math.pi) * 0.14 : 0.0;
          final remaining = (1.0 - _countdownController.value).clamp(0.0, 1.0);

          return Opacity(
            opacity: opacity.clamp(0.0, 1.0),
            child: Transform.translate(
              offset: Offset(0, slideY + _dragOffsetY),
              child: Transform.scale(
                scale: scale,
                child: GestureDetector(
                  key: ValueKey('achievement_banner_${widget.achievement.id}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    _countdownController.stop();
                    widget.onTap();
                  },
                  onVerticalDragUpdate: (details) {
                    if (details.delta.dy < 0 || _dragOffsetY < 0) {
                      setState(() {
                        _dragOffsetY = (_dragOffsetY + details.delta.dy)
                            .clamp(-42.0, 0.0);
                      });
                    }
                  },
                  onVerticalDragEnd: (details) {
                    if (_dragOffsetY <= -18.0 ||
                        (details.primaryVelocity ?? 0) < -180) {
                      _triggerDismiss();
                    } else {
                      setState(() => _dragOffsetY = 0.0);
                    }
                  },
                  child: FrostedSurface(
                    borderRadius: 22,
                    padding: EdgeInsets.zero,
                    opacity: 0.94,
                    child: Stack(
                      children: [
                        // 入场瓷釉暖琥珀扫光
                        if (glowT > 0 && glowT < 1)
                          Positioned.fill(
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment(-1.5 + glowT * 3.0, -0.4),
                                    end: Alignment(-0.7 + glowT * 3.0, 0.4),
                                    colors: [
                                      Colors.transparent,
                                      DirectionATokens.warmAmber.withValues(
                                        alpha: (1.0 - glowT) * 0.15,
                                      ),
                                      Colors.transparent,
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 12, 12, 13),
                          child: Row(
                            children: [
                              Transform.scale(
                                scale: 1.0 + badgeBoost,
                                child: Container(
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    color: DirectionATokens.warmAmberSoft,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: DirectionATokens.warmAmber
                                          .withValues(alpha: 0.45),
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: DirectionATokens.warmAmber
                                            .withValues(
                                          alpha: 0.18 + badgeBoost * 1.4,
                                        ),
                                        blurRadius: 8 + badgeBoost * 18,
                                      ),
                                    ],
                                  ),
                                  alignment: Alignment.center,
                                  child: const Icon(
                                    Icons.workspace_premium_rounded,
                                    size: 18,
                                    color: DirectionATokens.warmAmber,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 11),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Row(
                                      children: [
                                        const Text(
                                          '成就达成',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w600,
                                            color: DirectionATokens.warmAmber,
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            widget.extraCount > 0
                                                ? '${widget.achievement.title} +${widget.extraCount}'
                                                : widget.achievement.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w600,
                                              color:
                                                  DirectionATokens.graphiteInk,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      widget.achievement.subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: DirectionATokens.mutedStone,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: DirectionATokens.warmAmberSoft,
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: const Text(
                                  '档案',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: DirectionATokens.warmAmber,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              GestureDetector(
                                onTap: _triggerDismiss,
                                behavior: HitTestBehavior.opaque,
                                child: const Padding(
                                  padding: EdgeInsets.all(4),
                                  child: Icon(
                                    Icons.close_rounded,
                                    size: 16,
                                    color: DirectionATokens.mutedStone,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        // 底部 2px 自动退场进度轨
                        Positioned(
                          left: 16,
                          right: 16,
                          bottom: 2,
                          child: IgnorePointer(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(99),
                              child: SizedBox(
                                height: 2,
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: FractionallySizedBox(
                                    widthFactor: remaining,
                                    heightFactor: 1,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          colors: [
                                            DirectionATokens.warmAmber
                                                .withValues(alpha: 0.45),
                                            DirectionATokens.warmAmber
                                                .withValues(alpha: 0.85),
                                          ],
                                        ),
                                      ),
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
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
