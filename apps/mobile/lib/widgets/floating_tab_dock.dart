import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/direction_a_theme.dart';
import 'frosted_surface.dart';

// 主屏底部一级导航分页（与中央语音胶囊组成 2 + 1 + 2 对称布局）
// 客厅负责即时陪伴与照料，商场负责补给采买、挂机日程与外观配饰
enum PocketPetTab {
  livingRoom('客厅'),
  shop('商场'),
  inbox('信箱'),
  settings('设置');

  const PocketPetTab(this.label);
  final String label;
}

// 方向 A · 温润极简底部悬浮 Tab 栏
// 结构：左侧「客厅 / 商场」+ 中央深石墨全局语音胶囊 + 右侧「信箱 / 设置」
class FloatingTabDock extends StatelessWidget {
  const FloatingTabDock({
    super.key,
    required this.currentTab,
    required this.onSelectTab,
    required this.onVoiceTap,
    this.pendingDecisionCount = 0,
    this.hasHighRiskDecision = false,
    this.shopNeedsRestock = false,
    this.deviceConnected = false,
  });

  final PocketPetTab currentTab;
  final ValueChanged<PocketPetTab> onSelectTab;
  final VoidCallback onVoiceTap;
  final int pendingDecisionCount;
  final bool hasHighRiskDecision;

  /// 仅当金币足以补上紧缺补给（主食 / 药剂）时，在商场上浮极小暖琥珀微点
  final bool shopNeedsRestock;
  final bool deviceConnected;

  void _handleSelect(PocketPetTab tab) {
    if (tab != currentTab) {
      HapticFeedback.selectionClick();
    }
    onSelectTab(tab);
  }

  @override
  Widget build(BuildContext context) {
    return FrostedSurface(
      borderRadius: 34,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      opacity: 0.93,
      blur: 20,
      child: Row(
        children: [
          Expanded(
            child: _TabDockItem(
              key: const ValueKey('tab_living_room'),
              label: PocketPetTab.livingRoom.label,
              icon: Icons.home_outlined,
              activeIcon: Icons.home_rounded,
              selected: currentTab == PocketPetTab.livingRoom,
              onTap: () => _handleSelect(PocketPetTab.livingRoom),
            ),
          ),
          Expanded(
            child: _TabDockItem(
              key: const ValueKey('tab_shop'),
              label: PocketPetTab.shop.label,
              icon: Icons.storefront_outlined,
              activeIcon: Icons.storefront_rounded,
              selected: currentTab == PocketPetTab.shop,
              showDot: shopNeedsRestock,
              onTap: () => _handleSelect(PocketPetTab.shop),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: _VoiceCapsuleButton(
              hasPendingDecision: pendingDecisionCount > 0,
              onTap: onVoiceTap,
            ),
          ),
          Expanded(
            child: _TabDockItem(
              key: const ValueKey('tab_inbox'),
              label: PocketPetTab.inbox.label,
              icon: Icons.inbox_outlined,
              activeIcon: Icons.inbox_rounded,
              selected: currentTab == PocketPetTab.inbox,
              badgeCount: pendingDecisionCount,
              badgeColor: hasHighRiskDecision
                  ? DirectionATokens.dangerCrimson
                  : DirectionATokens.warmAmber,
              onTap: () => _handleSelect(PocketPetTab.inbox),
            ),
          ),
          Expanded(
            child: _TabDockItem(
              key: const ValueKey('tab_settings'),
              label: PocketPetTab.settings.label,
              icon: Icons.settings_outlined,
              activeIcon: Icons.settings_rounded,
              selected: currentTab == PocketPetTab.settings,
              showDot: deviceConnected,
              onTap: () => _handleSelect(PocketPetTab.settings),
            ),
          ),
        ],
      ),
    );
  }
}

class _TabDockItem extends StatelessWidget {
  const _TabDockItem({
    super.key,
    required this.label,
    required this.icon,
    required this.activeIcon,
    required this.selected,
    required this.onTap,
    this.badgeCount = 0,
    this.badgeColor = DirectionATokens.warmAmber,
    this.showDot = false,
  });

  final String label;
  final IconData icon;
  final IconData activeIcon;
  final bool selected;
  final VoidCallback onTap;
  final int badgeCount;
  final Color badgeColor;
  final bool showDot;

  @override
  Widget build(BuildContext context) {
    final fgColor =
        selected ? DirectionATokens.graphiteInk : DirectionATokens.mutedStone;

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
          decoration: BoxDecoration(
            color: selected
                ? DirectionATokens.warmMist.withValues(alpha: 0.78)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: 28,
                height: 22,
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    AnimatedScale(
                      scale: selected ? 1.06 : 1.0,
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      child: Icon(
                        selected ? activeIcon : icon,
                        size: 21,
                        color: fgColor,
                      ),
                    ),
                    if (badgeCount > 0)
                      Positioned(
                        top: -3,
                        right: -7,
                        child: Container(
                          constraints: const BoxConstraints(
                            minWidth: 15,
                            minHeight: 15,
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          decoration: BoxDecoration(
                            color: badgeColor,
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.92),
                              width: 1.2,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            badgeCount > 9 ? '9+' : '$badgeCount',
                            style: const TextStyle(
                              fontSize: 9.5,
                              height: 1.1,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      )
                    else if (showDot)
                      Positioned(
                        top: -1,
                        right: 0,
                        child: Container(
                          width: 6.5,
                          height: 6.5,
                          decoration: BoxDecoration(
                            color: badgeColor,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.92),
                              width: 1,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  height: 1.1,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: fgColor,
                  letterSpacing: 0.1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// 中央深石墨全局语音胶囊（跨任意 Tab 随时唤起双路语音与口头决策）
class _VoiceCapsuleButton extends StatefulWidget {
  const _VoiceCapsuleButton({
    required this.hasPendingDecision,
    required this.onTap,
  });

  final bool hasPendingDecision;
  final VoidCallback onTap;

  @override
  State<_VoiceCapsuleButton> createState() => _VoiceCapsuleButtonState();
}

class _VoiceCapsuleButtonState extends State<_VoiceCapsuleButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '语音交互',
      child: GestureDetector(
        key: const ValueKey('dock_voice_button'),
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) {
          setState(() => _pressed = false);
          HapticFeedback.lightImpact();
          widget.onTap();
        },
        onTapCancel: () => setState(() => _pressed = false),
        child: AnimatedScale(
          scale: _pressed ? 0.93 : 1.0,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              Container(
                width: 60,
                height: 46,
                decoration: BoxDecoration(
                  color: DirectionATokens.graphiteInk,
                  borderRadius: BorderRadius.circular(23),
                  boxShadow: [
                    BoxShadow(
                      color: DirectionATokens.graphiteInk.withValues(alpha: 0.18),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.mic_none_rounded,
                  color: DirectionATokens.canvasTop,
                  size: 22,
                ),
              ),
              if (widget.hasPendingDecision)
                Positioned(
                  top: 6,
                  right: 8,
                  child: Container(
                    width: 6,
                    height: 6,
                    decoration: const BoxDecoration(
                      color: DirectionATokens.warmAmber,
                      shape: BoxShape.circle,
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
