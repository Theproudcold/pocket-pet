import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../protocol/models.dart';
import '../theme/direction_a_theme.dart';
import 'frosted_surface.dart';

/// 客厅顶栏「Mac 在线 / 独立模式」协同状态胶囊
/// 反映与电脑端 mac-bridge 的连线态；连接切换、背屏回流或通知送达时，状态圆点扩散柔和光圈回应。
class LivingRoomStatusBadge extends StatefulWidget {
  const LivingRoomStatusBadge({
    super.key,
    required this.connected,
    required this.pulseSeq,
    required this.onTap,
  });

  final bool connected;
  final int pulseSeq;
  final VoidCallback onTap;

  @override
  State<LivingRoomStatusBadge> createState() => _LivingRoomStatusBadgeState();
}

class _LivingRoomStatusBadgeState extends State<LivingRoomStatusBadge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );
  }

  @override
  void didUpdateWidget(covariant LivingRoomStatusBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.connected != oldWidget.connected ||
        (widget.pulseSeq > 0 && widget.pulseSeq != oldWidget.pulseSeq)) {
      _pulseController.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dotColor = widget.connected
        ? DirectionATokens.warmAmber
        : DirectionATokens.mutedStone;
    final label = widget.connected ? 'Mac 在线' : '独立模式';

    return GestureDetector(
      key: const ValueKey('living_room_status_badge'),
      onTap: widget.onTap,
      child: AnimatedBuilder(
        animation: _pulseController,
        builder: (context, _) {
          final t = _pulseController.value;
          final active = t > 0 && t < 1;
          final wave = active ? math.sin(t * math.pi) : 0.0;
          final ringEase = Curves.easeOutCubic.transform(t);
          final ringFade = (1.0 - t).clamp(0.0, 1.0);

          return Transform.scale(
            scale: 1.0 + wave * 0.045,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.76),
                borderRadius: BorderRadius.circular(99),
                border: Border.all(
                  color: active
                      ? dotColor.withValues(alpha: 0.42)
                      : Colors.white.withValues(alpha: 0.9),
                ),
                boxShadow: active
                    ? [
                        BoxShadow(
                          color: dotColor.withValues(alpha: wave * 0.16),
                          blurRadius: 10,
                        ),
                      ]
                    : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 10,
                    height: 10,
                    child: Stack(
                      alignment: Alignment.center,
                      clipBehavior: Clip.none,
                      children: [
                        if (active)
                          Transform.scale(
                            scale: 0.9 + ringEase * 1.35,
                            child: Container(
                              width: 9,
                              height: 9,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: dotColor.withValues(
                                    alpha: ringFade * 0.72,
                                  ),
                                  width: 1.3,
                                ),
                              ),
                            ),
                          ),
                        Transform.scale(
                          scale: 1.0 + wave * 0.3,
                          child: Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: dotColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: Text(
                      label,
                      key: ValueKey(label),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: DirectionATokens.charcoalSub,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 客厅底部待拍板预览条（按需滑入 + 新待办到达时与轻语胶囊、信箱角标同步脉冲呼应）
class LivingRoomDecisionPreviewBar extends StatefulWidget {
  const LivingRoomDecisionPreviewBar({
    super.key,
    required this.decision,
    required this.pulseSeq,
    required this.highRiskPulse,
    required this.onTap,
  });

  final PendingDecision? decision;
  final int pulseSeq;
  final bool highRiskPulse;
  final VoidCallback onTap;

  @override
  State<LivingRoomDecisionPreviewBar> createState() =>
      _LivingRoomDecisionPreviewBarState();
}

class _LivingRoomDecisionPreviewBarState
    extends State<LivingRoomDecisionPreviewBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
  }

  @override
  void didUpdateWidget(covariant LivingRoomDecisionPreviewBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final decisionChanged =
        widget.decision != null &&
        widget.decision?.decisionId != oldWidget.decision?.decisionId;
    final externalPulsed =
        widget.decision != null &&
        widget.pulseSeq > 0 &&
        widget.pulseSeq != oldWidget.pulseSeq;
    if (decisionChanged || externalPulsed) {
      _pulseController.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topDecision = widget.decision;
    return AnimatedSize(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 280),
        switchInCurve: Curves.easeOutBack,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, anim) => FadeTransition(
          opacity: anim,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.22),
              end: Offset.zero,
            ).animate(anim),
            child: child,
          ),
        ),
        child: topDecision == null
            ? const SizedBox.shrink(key: ValueKey('decision_bar_empty'))
            : AnimatedBuilder(
                key: ValueKey(topDecision.decisionId),
                animation: _pulseController,
                builder: (context, _) {
                  final isHighRisk =
                      topDecision.riskLevel == DecisionRiskLevel.high ||
                      topDecision.riskLevel == DecisionRiskLevel.critical ||
                      widget.highRiskPulse;
                  final accentColor = isHighRisk
                      ? DirectionATokens.dangerCrimson
                      : DirectionATokens.warmAmber;
                  final t = _pulseController.value;
                  final active = t > 0 && t < 1;
                  final wave = active ? math.sin(t * math.pi) : 0.0;
                  final shakeX = isHighRisk && active
                      ? math.sin(t * math.pi * 4) * (1.0 - t) * 2.2
                      : 0.0;

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Transform.translate(
                      offset: Offset(shakeX, 0),
                      child: Transform.scale(
                        scale: 1.0 + wave * 0.018,
                        child: GestureDetector(
                          key: const ValueKey('living_room_decision_bar'),
                          onTap: widget.onTap,
                          child: FrostedSurface(
                            borderRadius: 24,
                            padding: EdgeInsets.zero,
                            opacity: 0.88,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(24),
                                border: active
                                    ? Border.all(
                                        color: accentColor.withValues(
                                          alpha: 0.34 * wave,
                                        ),
                                        width: 1.1,
                                      )
                                    : null,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  18,
                                  14,
                                  14,
                                  14,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              SizedBox(
                                                width: 11,
                                                height: 11,
                                                child: Stack(
                                                  alignment: Alignment.center,
                                                  clipBehavior: Clip.none,
                                                  children: [
                                                    if (active)
                                                      Transform.scale(
                                                        scale:
                                                            0.9 +
                                                            Curves.easeOutCubic
                                                                    .transform(
                                                                      t,
                                                                    ) *
                                                                1.4,
                                                        child: Container(
                                                          width: 9,
                                                          height: 9,
                                                          decoration:
                                                              BoxDecoration(
                                                                shape: BoxShape
                                                                    .circle,
                                                                border: Border.all(
                                                                  color: accentColor
                                                                      .withValues(
                                                                        alpha:
                                                                            (1.0 -
                                                                                t) *
                                                                            0.7,
                                                                      ),
                                                                  width: 1.3,
                                                                ),
                                                              ),
                                                        ),
                                                      ),
                                                    Container(
                                                      width: 7,
                                                      height: 7,
                                                      decoration: BoxDecoration(
                                                        color: accentColor,
                                                        shape: BoxShape.circle,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                              Expanded(
                                                child: Text(
                                                  '${topDecision.source} · 需要你拍板',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.w500,
                                                    color: DirectionATokens
                                                        .mutedStone,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 6),
                                          Text(
                                            topDecision.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 14.5,
                                              fontWeight: FontWeight.w600,
                                              color:
                                                  DirectionATokens.graphiteInk,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 18,
                                        vertical: 9,
                                      ),
                                      decoration: BoxDecoration(
                                        color: DirectionATokens.graphiteInk,
                                        borderRadius: BorderRadius.circular(99),
                                      ),
                                      child: const Text(
                                        '查看',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: DirectionATokens.canvasTop,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }
}
