import 'package:flutter/material.dart';

import '../protocol/models.dart';
import '../theme/direction_a_theme.dart';
import 'frosted_surface.dart';

// 客厅底部即时照料栏：低视觉权重单行磨砂胶囊，只承载与宠物直接互动的四个动作
// 补货采买统一收敛到「商场」Tab，此处仅提示余量并在缺货时引导跳转
class LivingRoomCareBar extends StatelessWidget {
  const LivingRoomCareBar({
    super.key,
    required this.stats,
    required this.inventory,
    required this.poopCount,
    required this.onAction,
  });

  final PetStats stats;
  final PetInventory inventory;
  final int poopCount;
  final ValueChanged<PetAction> onAction;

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
              onTap: () => onAction(const MedicineAction()),
            ),
          ),
        ],
      ),
    );
  }
}

// 单个照料动作：极简细线图标 + 短标签 + 余量/待清理小角标
// 缺货不置灰，仍可点击（交给上层弹轻声提示并跳转商场）
class _CareBarButton extends StatelessWidget {
  const _CareBarButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    required this.semanticHint,
    this.badge,
    this.highlighted = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final String semanticHint;
  final String? badge;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final fgColor = highlighted
        ? DirectionATokens.warmAmber
        : DirectionATokens.charcoalSub;

    return Semantics(
      button: true,
      label: '$label，$semanticHint',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          constraints: const BoxConstraints(minHeight: 46),
          padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
          decoration: BoxDecoration(
            color: highlighted
                ? DirectionATokens.warmAmberSoft
                : Colors.transparent,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: highlighted
                  ? DirectionATokens.warmAmber.withValues(alpha: 0.32)
                  : Colors.transparent,
            ),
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
                    Icon(icon, size: 19, color: fgColor),
                    if (badge != null)
                      Positioned(
                        top: -5,
                        right: -2,
                        child: Container(
                          constraints: const BoxConstraints(
                            minWidth: 15,
                            minHeight: 13,
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.92),
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(
                              color: highlighted
                                  ? DirectionATokens.warmAmber
                                      .withValues(alpha: 0.4)
                                  : DirectionATokens.subtleLine,
                              width: 0.8,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              badge!,
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 8.5,
                                height: 1.1,
                                fontWeight: FontWeight.w700,
                                color: highlighted
                                    ? DirectionATokens.warmAmber
                                    : DirectionATokens.mutedStone,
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
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.1,
                    fontWeight:
                        highlighted ? FontWeight.w600 : FontWeight.w500,
                    color: fgColor,
                    letterSpacing: 0.1,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
