import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/feedback_choreographer.dart';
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
// 支持与轻语胶囊 / 待拍板到达 / 补货提示 / 设备同步的瞬时一次性联动脉冲。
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
    this.pulseTarget,
    this.pulseSeq = 0,
    this.pulseHighRisk = false,
  });

  final PocketPetTab currentTab;
  final ValueChanged<PocketPetTab> onSelectTab;
  final VoidCallback onVoiceTap;
  final int pendingDecisionCount;
  final bool hasHighRiskDecision;

  /// 仅当金币足以补上紧缺补给（主食 / 药剂）时，在商场上浮极小暖琥珀微点
  final bool shopNeedsRestock;
  final bool deviceConnected;
  final LinkageTarget? pulseTarget;
  final int pulseSeq;
  final bool pulseHighRisk;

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
              pulseSeq: pulseTarget == LinkageTarget.dockShop ? pulseSeq : 0,
              onTap: () => _handleSelect(PocketPetTab.shop),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: _VoiceCapsuleButton(
              hasPendingDecision: pendingDecisionCount > 0,
              hasHighRiskDecision: hasHighRiskDecision,
              pulseSeq: pulseTarget == LinkageTarget.dockVoice ||
                      pulseTarget == LinkageTarget.dockInbox
                  ? pulseSeq
                  : 0,
              pulseHighRisk: pulseHighRisk,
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
              pulseSeq: pulseTarget == LinkageTarget.dockInbox ? pulseSeq : 0,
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
              pulseSeq:
                  pulseTarget == LinkageTarget.dockSettings ? pulseSeq : 0,
              onTap: () => _handleSelect(PocketPetTab.settings),
            ),
          ),
        ],
      ),
    );
  }
}

class _TabDockItem extends StatefulWidget {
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
    this.pulseSeq = 0,
  });

  final String label;
  final IconData icon;
  final IconData activeIcon;
  final bool selected;
  final VoidCallback onTap;
  final int badgeCount;
  final Color badgeColor;
  final bool showDot;
  final int pulseSeq;

  @override
  State<_TabDockItem> createState() => _TabDockItemState();
}

class _TabDockItemState extends State<_TabDockItem>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 480),
    );
  }

  @override
  void didUpdateWidget(covariant _TabDockItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    final badgeIncreased = widget.badgeCount > oldWidget.badgeCount;
    final dotAppeared = widget.showDot && !oldWidget.showDot;
    final externalPulsed =
        widget.pulseSeq > 0 && widget.pulseSeq != oldWidget.pulseSeq;
    if (badgeIncreased || dotAppeared || externalPulsed) {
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
    final fgColor = widget.selected
        ? DirectionATokens.graphiteInk
        : DirectionATokens.mutedStone;

    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedBuilder(
          animation: _pulseController,
          builder: (context, _) {
            final t = _pulseController.value;
            final active = t > 0 && t < 1;
            final wave = active ? math.sin(t * math.pi) : 0.0;
            final ringEase = Curves.easeOutCubic.transform(t);
            final ringFade = (1.0 - t).clamp(0.0, 1.0);
            final badgePop = 1.0 + wave * 0.28;
            final iconBounce = 1.0 + wave * 0.12;

            return AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              constraints: const BoxConstraints(minHeight: 52),
              padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
              decoration: BoxDecoration(
                color: widget.selected
                    ? DirectionATokens.warmMist.withValues(alpha: 0.78)
                    : (active
                        ? widget.badgeColor.withValues(alpha: wave * 0.08)
                        : Colors.transparent),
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
                          scale: (widget.selected ? 1.06 : 1.0) * iconBounce,
                          duration: const Duration(milliseconds: 180),
                          curve: Curves.easeOutCubic,
                          child: Icon(
                            widget.selected ? widget.activeIcon : widget.icon,
                            size: 21,
                            color: active
                                ? Color.lerp(
                                    fgColor,
                                    widget.badgeColor,
                                    wave * 0.45,
                                  )
                                : fgColor,
                          ),
                        ),
                        if (widget.badgeCount > 0)
                          Positioned(
                            top: -3,
                            right: -7,
                            child: Stack(
                              clipBehavior: Clip.none,
                              alignment: Alignment.center,
                              children: [
                                if (active)
                                  Transform.scale(
                                    scale: 1.0 + ringEase * 0.95,
                                    child: Container(
                                      width: 16,
                                      height: 16,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: widget.badgeColor.withValues(
                                            alpha: ringFade * 0.65,
                                          ),
                                          width: 1.4,
                                        ),
                                      ),
                                    ),
                                  ),
                                Transform.scale(
                                  scale: badgePop,
                                  child: Container(
                                    constraints: const BoxConstraints(
                                      minWidth: 15,
                                      minHeight: 15,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: widget.badgeColor,
                                      borderRadius: BorderRadius.circular(99),
                                      border: Border.all(
                                        color: Colors.white.withValues(
                                          alpha: 0.92,
                                        ),
                                        width: 1.2,
                                      ),
                                    ),
                                    alignment: Alignment.center,
                                    child: Text(
                                      widget.badgeCount > 9
                                          ? '9+'
                                          : '${widget.badgeCount}',
                                      style: const TextStyle(
                                        fontSize: 9.5,
                                        height: 1.1,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          )
                        else if (widget.showDot)
                          Positioned(
                            top: -1,
                            right: 0,
                            child: Stack(
                              clipBehavior: Clip.none,
                              alignment: Alignment.center,
                              children: [
                                if (active)
                                  Transform.scale(
                                    scale: 1.0 + ringEase * 1.4,
                                    child: Container(
                                      width: 8,
                                      height: 8,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: widget.badgeColor.withValues(
                                            alpha: ringFade * 0.65,
                                          ),
                                          width: 1.2,
                                        ),
                                      ),
                                    ),
                                  ),
                                Transform.scale(
                                  scale: 1.0 + wave * 0.35,
                                  child: Container(
                                    width: 6.5,
                                    height: 6.5,
                                    decoration: BoxDecoration(
                                      color: widget.badgeColor,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: Colors.white.withValues(
                                          alpha: 0.92,
                                        ),
                                        width: 1,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.1,
                      fontWeight:
                          widget.selected ? FontWeight.w600 : FontWeight.w500,
                      color: fgColor,
                      letterSpacing: 0.1,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

// 中央深石墨全局语音胶囊（跨任意 Tab 随时唤起双路语音与口头决策，联动决策/语音事件微脉冲）
class _VoiceCapsuleButton extends StatefulWidget {
  const _VoiceCapsuleButton({
    required this.hasPendingDecision,
    required this.hasHighRiskDecision,
    required this.pulseSeq,
    required this.pulseHighRisk,
    required this.onTap,
  });

  final bool hasPendingDecision;
  final bool hasHighRiskDecision;
  final int pulseSeq;
  final bool pulseHighRisk;
  final VoidCallback onTap;

  @override
  State<_VoiceCapsuleButton> createState() => _VoiceCapsuleButtonState();
}

class _VoiceCapsuleButtonState extends State<_VoiceCapsuleButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
  }

  @override
  void didUpdateWidget(covariant _VoiceCapsuleButton oldWidget) {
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
    final dotColor = widget.hasHighRiskDecision || widget.pulseHighRisk
        ? DirectionATokens.dangerCrimson
        : DirectionATokens.warmAmber;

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
        child: AnimatedBuilder(
          animation: _pulseController,
          builder: (context, _) {
            final t = _pulseController.value;
            final active = t > 0 && t < 1;
            final wave = active ? math.sin(t * math.pi) : 0.0;
            final scale = (_pressed ? 0.93 : 1.0) * (1.0 + wave * 0.06);

            return Transform.scale(
              scale: scale,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  if (active)
                    Container(
                      width: 60 + t * 14,
                      height: 46 + t * 10,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(28),
                        border: Border.all(
                          color: dotColor.withValues(alpha: (1.0 - t) * 0.45),
                          width: 1.5,
                        ),
                      ),
                    ),
                  Container(
                    width: 60,
                    height: 46,
                    decoration: BoxDecoration(
                      color: DirectionATokens.graphiteInk,
                      borderRadius: BorderRadius.circular(23),
                      boxShadow: [
                        BoxShadow(
                          color: (active
                                  ? dotColor
                                  : DirectionATokens.graphiteInk)
                              .withValues(alpha: active ? 0.28 : 0.18),
                          blurRadius: active ? 16 : 12,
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
                      child: Transform.scale(
                        scale: 1.0 + wave * 0.4,
                        child: Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: dotColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
