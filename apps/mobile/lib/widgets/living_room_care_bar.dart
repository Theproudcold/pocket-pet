import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../protocol/models.dart';
import '../theme/direction_a_theme.dart';
import 'frosted_surface.dart';

// 客厅底部即时照料栏：低视觉权重单行磨砂胶囊，只承载与宠物直接互动的四个动作
// 补货采买统一收敛到「商场」Tab，此处仅提示余量并在缺货时引导跳转；
// 支持来自手触、语音照料与背屏回流的统一联动脉冲反馈。
class LivingRoomCareBar extends StatelessWidget {
  const LivingRoomCareBar({
    super.key,
    required this.stats,
    required this.inventory,
    required this.poopCount,
    required this.onAction,
    this.pulseActionKey,
    this.pulseSeq = 0,
  });

  final PetStats stats;
  final PetInventory inventory;
  final int poopCount;
  final ValueChanged<PetAction> onAction;

  /// 最近一次触发的照料动作标识（'feed' | 'snack' | 'clean' | 'medicine'），与 pulseSeq 配合联动呼应
  final String? pulseActionKey;
  final int pulseSeq;

  @override
  Widget build(BuildContext context) {
    return FrostedSurface(
      borderRadius: 26,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      opacity: 0.9,
      blur: 16,
      child: Row(
        children: [
          Expanded(
            child: _CareBarButton(
              key: const ValueKey('living_room_care_feed'),
              icon: Icons.rice_bowl_outlined,
              label: '正餐',
              badge: '${inventory.food}',
              highlighted: stats.hunger <= 45,
              semanticHint: '饱食 ${stats.hunger}',
              pulseSeq: pulseActionKey == 'feed' ? pulseSeq : 0,
              onTap: () => onAction(const FeedAction()),
            ),
          ),
          Expanded(
            child: _CareBarButton(
              key: const ValueKey('living_room_care_snack'),
              icon: Icons.cookie_outlined,
              label: '零食',
              badge: '${inventory.snack}',
              highlighted: stats.mood <= 35,
              semanticHint: '心情 ${stats.mood}',
              pulseSeq: pulseActionKey == 'snack' ? pulseSeq : 0,
              onTap: () => onAction(const SnackAction()),
            ),
          ),
          Expanded(
            child: _CareBarButton(
              key: const ValueKey('living_room_care_clean'),
              icon: Icons.cleaning_services_outlined,
              label: '清洁',
              badge: poopCount > 0 ? '×$poopCount' : null,
              highlighted: poopCount > 0 || stats.hygiene <= 45,
              semanticHint: poopCount > 0 ? '待清理 $poopCount 处' : '客厅整洁',
              pulseSeq: pulseActionKey == 'clean' ? pulseSeq : 0,
              onTap: () => onAction(const CleanAction()),
            ),
          ),
          Expanded(
            child: _CareBarButton(
              key: const ValueKey('living_room_care_medicine'),
              icon: Icons.medication_outlined,
              label: '用药',
              badge: '${inventory.medicine}',
              highlighted: stats.isSick,
              semanticHint: stats.isSick ? '身体虚弱' : '健康 ${stats.health}',
              pulseSeq: pulseActionKey == 'medicine' ? pulseSeq : 0,
              onTap: () => onAction(const MedicineAction()),
            ),
          ),
        ],
      ),
    );
  }
}

// 单个照料动作：极简细线图标 + 短标签 + 余量/待清理小角标
// 缺货不置灰，仍可点击（交给上层弹轻声提示并跳转商场）；支持同步脉冲弹跳与余量平滑跳变
class _CareBarButton extends StatefulWidget {
  const _CareBarButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    required this.semanticHint,
    this.badge,
    this.highlighted = false,
    this.pulseSeq = 0,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final String semanticHint;
  final String? badge;
  final bool highlighted;
  final int pulseSeq;

  @override
  State<_CareBarButton> createState() => _CareBarButtonState();
}

class _CareBarButtonState extends State<_CareBarButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    );
  }

  @override
  void didUpdateWidget(covariant _CareBarButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pulseSeq > 0 && widget.pulseSeq != oldWidget.pulseSeq) {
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
    return Semantics(
      button: true,
      label: '${widget.label}，${widget.semanticHint}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: () {
          _pulseController.forward(from: 0);
          widget.onTap();
        },
        child: AnimatedBuilder(
          animation: _pulseController,
          builder: (context, _) {
            final t = _pulseController.value;
            final wave = t > 0 && t < 1 ? math.sin(t * math.pi) : 0.0;
            final pressScale = _pressed ? 0.94 : 1.0;
            final iconScale = 1.0 + wave * 0.16;
            final baseColor = widget.highlighted
                ? DirectionATokens.warmAmber
                : DirectionATokens.charcoalSub;
            final fgColor = Color.lerp(
              baseColor,
              DirectionATokens.warmAmber,
              wave * 0.85,
            )!;
            final bgColor = widget.highlighted
                ? DirectionATokens.warmAmberSoft
                : DirectionATokens.warmAmber.withValues(alpha: wave * 0.11);
            final borderColor = widget.highlighted
                ? DirectionATokens.warmAmber.withValues(
                    alpha: 0.32 + wave * 0.24,
                  )
                : DirectionATokens.warmAmber.withValues(alpha: wave * 0.32);

            return AnimatedScale(
              scale: pressScale,
              duration: const Duration(milliseconds: 110),
              curve: Curves.easeOutCubic,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                constraints: const BoxConstraints(minHeight: 46),
                padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
                decoration: BoxDecoration(
                  color: bgColor,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: borderColor),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 34,
                      height: 20,
                      child: Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.center,
                        children: [
                          Transform.scale(
                            scale: iconScale,
                            child: Icon(widget.icon, size: 19, color: fgColor),
                          ),
                          if (widget.badge != null)
                            Positioned(
                              top: -5,
                              right: -2,
                              child: Container(
                                constraints: const BoxConstraints(
                                  minWidth: 15,
                                  minHeight: 13,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.92),
                                  borderRadius: BorderRadius.circular(99),
                                  border: Border.all(
                                    color: widget.highlighted || wave > 0.1
                                        ? DirectionATokens.warmAmber.withValues(
                                            alpha: 0.4,
                                          )
                                        : DirectionATokens.subtleLine,
                                    width: 0.8,
                                  ),
                                ),
                                alignment: Alignment.center,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 180),
                                    transitionBuilder: (child, anim) =>
                                        ScaleTransition(
                                          scale: Tween<double>(
                                            begin: 0.72,
                                            end: 1.0,
                                          ).animate(anim),
                                          child: FadeTransition(
                                            opacity: anim,
                                            child: child,
                                          ),
                                        ),
                                    child: Text(
                                      widget.badge!,
                                      key: ValueKey(widget.badge),
                                      maxLines: 1,
                                      style: TextStyle(
                                        fontSize: 8.5,
                                        height: 1.1,
                                        fontWeight: FontWeight.w700,
                                        color: widget.highlighted || wave > 0.1
                                            ? DirectionATokens.warmAmber
                                            : DirectionATokens.mutedStone,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 2),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        widget.label,
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 10.5,
                          height: 1.1,
                          fontWeight: widget.highlighted
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: fgColor,
                          letterSpacing: 0.1,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
