import 'package:flutter/material.dart';

import '../protocol/models.dart';
import '../services/mac_bridge_client.dart';
import '../theme/direction_a_theme.dart';
import 'floating_tab_dock.dart';
import 'frosted_surface.dart';
import 'glaze_coin_icon.dart';

// 方向 A · 桌面端左侧纤细磨砂导航轨（宽屏 >= 760px 启用）
class DesktopNavigationRail extends StatelessWidget {
  const DesktopNavigationRail({
    super.key,
    required this.currentTab,
    required this.onSelectTab,
    required this.onVoiceTap,
    required this.pendingDecisionCount,
    required this.hasHighRiskDecision,
    required this.shopNeedsRestock,
    required this.bridgeConnected,
    required this.alwaysOnTop,
    this.petOverlayVisible = false,
    required this.onToggleMiniMode,
    required this.onToggleAlwaysOnTop,
    required this.onOpenConsole,
  });

  final PocketPetTab currentTab;
  final ValueChanged<PocketPetTab> onSelectTab;
  final VoidCallback onVoiceTap;
  final int pendingDecisionCount;
  final bool hasHighRiskDecision;
  final bool shopNeedsRestock;
  final bool bridgeConnected;
  final bool alwaysOnTop;
  final bool petOverlayVisible;
  final VoidCallback onToggleMiniMode;
  final VoidCallback onToggleAlwaysOnTop;
  final VoidCallback onOpenConsole;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('desktop_navigation_rail'),
      width: 82,
      decoration: const BoxDecoration(
        color: Color(0xD9FFFFFF),
        border: Border(
          right: BorderSide(color: DirectionATokens.subtleLine, width: 1),
        ),
      ),
      child: SafeArea(
        right: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // 适配 macOS 最小窗口高度（540px 含标题栏约 512px 视口）：紧凑高度自动收紧纵向节奏，极矮窗口允许静默滚动防裁切溢出
            final compact = constraints.maxHeight < 580;
            final outerPad = compact
                ? const EdgeInsets.fromLTRB(10, 12, 10, 10)
                : const EdgeInsets.fromLTRB(10, 18, 10, 16);
            final brandSize = compact ? 38.0 : 42.0;
            final topGap = compact ? 10.0 : 18.0;
            final navGap = compact ? 4.0 : 6.0;
            final voiceGap = compact ? 8.0 : 14.0;
            final voiceHeight = compact ? 36.0 : 40.0;
            final utilGap = compact ? 4.0 : 6.0;
            final utilHeight = compact ? 32.0 : 36.0;
            final navVerticalPad = compact ? 6.5 : 9.0;

            return SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: IntrinsicHeight(
                  child: Padding(
                    padding: outerPad,
                    child: Column(
                      children: [
                        // 顶部极简釉丸标识与连接器微灯
                        Tooltip(
                          message: bridgeConnected ? '桌面连接器已连线' : '离线养宠模式',
                          child: Container(
                            width: brandSize,
                            height: brandSize,
                            decoration: BoxDecoration(
                              color: DirectionATokens.canvasPorcelain,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: DirectionATokens.subtleLine,
                              ),
                            ),
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                Icon(
                                  Icons.spa_outlined,
                                  size: compact ? 18 : 20,
                                  color: DirectionATokens.graphiteInk,
                                ),
                                Positioned(
                                  right: 5,
                                  top: 5,
                                  child: Container(
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: bridgeConnected
                                          ? DirectionATokens.warmAmber
                                          : DirectionATokens.mutedStone
                                              .withValues(alpha: 0.45),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        SizedBox(height: topGap),
                        _RailNavButton(
                          key: const ValueKey('desktop_nav_living_room'),
                          label: '客厅',
                          icon: Icons.home_outlined,
                          activeIcon: Icons.home_rounded,
                          selected: currentTab == PocketPetTab.livingRoom,
                          verticalPadding: navVerticalPad,
                          onTap: () => onSelectTab(PocketPetTab.livingRoom),
                        ),
                        SizedBox(height: navGap),
                        _RailNavButton(
                          key: const ValueKey('desktop_nav_shop'),
                          label: '商场',
                          icon: Icons.storefront_outlined,
                          activeIcon: Icons.storefront_rounded,
                          selected: currentTab == PocketPetTab.shop,
                          showDot: shopNeedsRestock,
                          verticalPadding: navVerticalPad,
                          onTap: () => onSelectTab(PocketPetTab.shop),
                        ),
                        SizedBox(height: navGap),
                        _RailNavButton(
                          key: const ValueKey('desktop_nav_inbox'),
                          label: '信箱',
                          icon: Icons.inbox_outlined,
                          activeIcon: Icons.inbox_rounded,
                          selected: currentTab == PocketPetTab.inbox,
                          badgeCount: pendingDecisionCount,
                          badgeColor: hasHighRiskDecision
                              ? DirectionATokens.dangerCrimson
                              : DirectionATokens.warmAmber,
                          verticalPadding: navVerticalPad,
                          onTap: () => onSelectTab(PocketPetTab.inbox),
                        ),
                        SizedBox(height: navGap),
                        _RailNavButton(
                          key: const ValueKey('desktop_nav_settings'),
                          label: '设置',
                          icon: Icons.settings_outlined,
                          activeIcon: Icons.settings_rounded,
                          selected: currentTab == PocketPetTab.settings,
                          showDot: bridgeConnected,
                          verticalPadding: navVerticalPad,
                          onTap: () => onSelectTab(PocketPetTab.settings),
                        ),
                        SizedBox(height: voiceGap),
                        // 全局深石墨语音胶囊
                        Tooltip(
                          message: '桌边语音交互',
                          child: InkWell(
                            key: const ValueKey('desktop_nav_voice'),
                            borderRadius: BorderRadius.circular(18),
                            onTap: onVoiceTap,
                            child: Container(
                              width: 48,
                              height: voiceHeight,
                              decoration: BoxDecoration(
                                color: DirectionATokens.graphiteInk,
                                borderRadius: BorderRadius.circular(18),
                              ),
                              child: const Icon(
                                Icons.mic_none_rounded,
                                color: DirectionATokens.canvasTop,
                                size: 20,
                              ),
                            ),
                          ),
                        ),
                        const Spacer(),
                        Divider(
                          color: DirectionATokens.subtleLine,
                          height: compact ? 14 : 18,
                        ),
                        _RailUtilityButton(
                          key: const ValueKey('desktop_toggle_mini_mode'),
                          tooltip: petOverlayVisible
                              ? '收起桌面自由桌宠（独立浮窗）'
                              : '放出透明自由桌宠（与控制台并存）',
                          icon: Icons.pets_rounded,
                          active: petOverlayVisible,
                          height: utilHeight,
                          onTap: onToggleMiniMode,
                        ),
                        SizedBox(height: utilGap),
                        _RailUtilityButton(
                          key: const ValueKey('desktop_toggle_always_on_top'),
                          tooltip: alwaysOnTop ? '取消控制台置顶' : '控制台始终置顶',
                          icon: alwaysOnTop
                              ? Icons.push_pin_rounded
                              : Icons.push_pin_outlined,
                          active: alwaysOnTop,
                          height: utilHeight,
                          onTap: onToggleAlwaysOnTop,
                        ),
                        SizedBox(height: utilGap),
                        _RailUtilityButton(
                          key: const ValueKey('desktop_open_console'),
                          tooltip: '打开连接器 Web 控制中心',
                          icon: Icons.open_in_browser_rounded,
                          active: false,
                          height: utilHeight,
                          onTap: onOpenConsole,
                        ),
                      ],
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

class _RailNavButton extends StatelessWidget {
  const _RailNavButton({
    super.key,
    required this.label,
    required this.icon,
    required this.activeIcon,
    required this.selected,
    required this.onTap,
    this.badgeCount = 0,
    this.badgeColor = DirectionATokens.warmAmber,
    this.showDot = false,
    this.verticalPadding = 9,
  });

  final String label;
  final IconData icon;
  final IconData activeIcon;
  final bool selected;
  final VoidCallback onTap;
  final int badgeCount;
  final Color badgeColor;
  final bool showDot;
  final double verticalPadding;

  @override
  Widget build(BuildContext context) {
    final fg = selected
        ? DirectionATokens.graphiteInk
        : DirectionATokens.mutedStone;
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.symmetric(vertical: verticalPadding, horizontal: 4),
        decoration: BoxDecoration(
          color: selected
              ? DirectionATokens.warmMist.withValues(alpha: 0.85)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 28,
              height: 22,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  Icon(selected ? activeIcon : icon, size: 20, color: fg),
                  if (badgeCount > 0)
                    Positioned(
                      top: -4,
                      right: -6,
                      child: Container(
                        constraints: const BoxConstraints(
                          minWidth: 15,
                          minHeight: 15,
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          color: badgeColor,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          badgeCount > 9 ? '9+' : '$badgeCount',
                          style: const TextStyle(
                            fontSize: 9.5,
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
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RailUtilityButton extends StatelessWidget {
  const _RailUtilityButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.active,
    required this.onTap,
    this.height = 36,
  });

  final String tooltip;
  final IconData icon;
  final bool active;
  final VoidCallback onTap;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          width: 44,
          height: height,
          decoration: BoxDecoration(
            color: active
                ? DirectionATokens.warmAmberSoft
                : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(
            icon,
            size: 18,
            color: active
                ? DirectionATokens.warmAmber
                : DirectionATokens.mutedStone,
          ),
        ),
      ),
    );
  }
}

// 宽屏桌面客厅右侧伴工侧栏（保持客厅主角大留白的同时，一屏掌握连接器、伴工 Agent 与待拍板）
class DesktopCompanionSidebar extends StatelessWidget {
  const DesktopCompanionSidebar({
    super.key,
    required this.snapshot,
    required this.connectionState,
    required this.activeAgents,
    required this.alwaysOnTop,
    this.petOverlayVisible = false,
    required this.onAutoConnectLocal,
    required this.onOpenConsole,
    required this.onOpenInbox,
    required this.onOpenSettings,
    this.onOpenQuickSetup,
    required this.onSyncSnapshotNow,
    required this.onToggleMiniMode,
    required this.onToggleAlwaysOnTop,
  });

  final PocketPetSnapshot snapshot;
  final MacBridgeConnectionState connectionState;
  final List<ActiveAgentInfo> activeAgents;
  final bool alwaysOnTop;
  final bool petOverlayVisible;
  final VoidCallback onAutoConnectLocal;
  final VoidCallback onOpenConsole;
  final VoidCallback onOpenInbox;
  final VoidCallback onOpenSettings;
  final VoidCallback? onOpenQuickSetup;
  final VoidCallback onSyncSnapshotNow;
  final VoidCallback onToggleMiniMode;
  final VoidCallback onToggleAlwaysOnTop;

  @override
  Widget build(BuildContext context) {
    final connected = connectionState == MacBridgeConnectionState.connected;
    final pending = snapshot.pendingDecisions;

    return Container(
      key: const ValueKey('desktop_companion_sidebar'),
      width: 312,
      decoration: const BoxDecoration(
        color: Color(0x88FFFFFF),
        border: Border(
          left: BorderSide(color: DirectionATokens.subtleLine, width: 1),
        ),
      ),
      child: SafeArea(
        left: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 18, 18, 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1. 桌面连接器状态卡
              FrostedSurface(
                borderRadius: 22,
                padding: const EdgeInsets.all(15),
                opacity: 0.92,
                useBackdropBlur: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 7.5,
                          height: 7.5,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: connected
                                ? DirectionATokens.warmAmber
                                : DirectionATokens.mutedStone,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            connected ? '桌面连接器 · 已连线' : '桌面连接器 · ${connectionState.label}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: DirectionATokens.graphiteInk,
                            ),
                          ),
                        ),
                        if (onOpenQuickSetup != null)
                          IconButton(
                            key: const ValueKey('desktop_sidebar_quick_setup'),
                            tooltip: '一键开箱向导与手机扫码',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(
                              width: 28,
                              height: 28,
                            ),
                            onPressed: onOpenQuickSetup,
                            icon: const Icon(
                              Icons.auto_awesome_rounded,
                              size: 15.5,
                              color: DirectionATokens.warmAmber,
                            ),
                          ),
                        IconButton(
                          tooltip: '连接器设置',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(
                            width: 28,
                            height: 28,
                          ),
                          onPressed: onOpenSettings,
                          icon: const Icon(
                            Icons.tune_rounded,
                            size: 16,
                            color: DirectionATokens.mutedStone,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      connected
                          ? '本会话伴工收益 +${snapshot.agentBridge.earnedCoinsThisSession} 釉币，支持多端宠物与决策双向同步'
                          : '离线可继续本地养宠；点下方一键自动拉起并连接桌面连接器，零终端命令',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: DirectionATokens.mutedStone,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        if (!connected)
                          Expanded(
                            child: FilledButton(
                              key: const ValueKey('desktop_sidebar_auto_connect'),
                              onPressed: onAutoConnectLocal,
                              style: FilledButton.styleFrom(
                                backgroundColor: DirectionATokens.graphiteInk,
                                shape: const StadiumBorder(),
                                minimumSize: const Size(0, 34),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                              ),
                              child: const Text(
                                '启动并连接',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          )
                        else
                          Expanded(
                            child: OutlinedButton(
                              key: const ValueKey('desktop_sidebar_sync_now'),
                              onPressed: onSyncSnapshotNow,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: DirectionATokens.graphiteInk,
                                side: const BorderSide(
                                  color: DirectionATokens.subtleLine,
                                ),
                                shape: const StadiumBorder(),
                                minimumSize: const Size(0, 34),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                              ),
                              child: const Text(
                                '同步存档',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            key: const ValueKey('desktop_sidebar_open_console'),
                            onPressed: onOpenConsole,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: DirectionATokens.warmAmber,
                              side: BorderSide(
                                color: DirectionATokens.warmAmber
                                    .withValues(alpha: 0.45),
                              ),
                              shape: const StadiumBorder(),
                              minimumSize: const Size(0, 34),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                            ),
                            child: const Text(
                              'Web 控制台',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 14),
              // 2. 活跃伴工 Agent 透视
              FrostedSurface(
                borderRadius: 22,
                padding: const EdgeInsets.all(15),
                opacity: 0.92,
                useBackdropBlur: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            '桌面伴工 Agent',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: DirectionATokens.graphiteInk,
                            ),
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const GlazeCoinIcon(size: 13),
                            const SizedBox(width: 4),
                            Text(
                              '${snapshot.pet.coins}',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: DirectionATokens.charcoalSub,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (activeAgents.isEmpty)
                      Text(
                        snapshot.agentBridge.currentTaskSummary ??
                            '暂无运行中的 Agent，启动 Claude / Codex / Cursor / T3 Code 后将自动伴工。',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: DirectionATokens.mutedStone,
                          height: 1.45,
                        ),
                      )
                    else
                      ...activeAgents.take(4).map(
                        (agent) => Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                margin: const EdgeInsets.only(top: 5),
                                decoration: const BoxDecoration(
                                  color: DirectionATokens.warmAmber,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      agent.source,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: DirectionATokens.graphiteInk,
                                      ),
                                    ),
                                    Text(
                                      agent.taskSummary?.trim().isNotEmpty ==
                                              true
                                          ? agent.taskSummary!
                                          : '专注执行中',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: DirectionATokens.mutedStone,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),

              const SizedBox(height: 14),
              // 3. 待拍板快速队列
              FrostedSurface(
                borderRadius: 22,
                padding: const EdgeInsets.all(15),
                opacity: 0.92,
                useBackdropBlur: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '待拍板 (${pending.length})',
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: DirectionATokens.graphiteInk,
                            ),
                          ),
                        ),
                        if (pending.isNotEmpty)
                          TextButton(
                            onPressed: onOpenInbox,
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text(
                              '全部审阅',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: DirectionATokens.warmAmber,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (pending.isEmpty)
                      const Text(
                        '目前没有待确认操作，安心写代码吧。',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: DirectionATokens.mutedStone,
                        ),
                      )
                    else
                      ...pending.take(2).map((d) {
                        final isHigh = d.riskLevel == DecisionRiskLevel.high ||
                            d.riskLevel == DecisionRiskLevel.critical;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: onOpenInbox,
                            child: Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: isHigh
                                    ? DirectionATokens.dangerCrimson
                                        .withValues(alpha: 0.08)
                                    : DirectionATokens.warmMist
                                        .withValues(alpha: 0.65),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    d.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: isHigh
                                          ? DirectionATokens.dangerCrimson
                                          : DirectionATokens.graphiteInk,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${d.source} · ${d.summary}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: DirectionATokens.mutedStone,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }),
                  ],
                ),
              ),

              const SizedBox(height: 14),
              // 4. 桌宠浮窗快捷控制
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const ValueKey('desktop_sidebar_toggle_pet'),
                      onPressed: onToggleMiniMode,
                      icon: const Icon(
                        Icons.pets_rounded,
                        size: 14,
                      ),
                      label: Text(
                        petOverlayVisible ? '收起桌宠' : '放出桌宠',
                        style: const TextStyle(fontSize: 12),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: petOverlayVisible
                            ? DirectionATokens.warmAmber
                            : DirectionATokens.charcoalSub,
                        side: BorderSide(
                          color: petOverlayVisible
                              ? DirectionATokens.warmAmber.withValues(alpha: 0.5)
                              : DirectionATokens.subtleLine,
                        ),
                        shape: const StadiumBorder(),
                        minimumSize: const Size(0, 36),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: onToggleAlwaysOnTop,
                      icon: Icon(
                        alwaysOnTop
                            ? Icons.push_pin_rounded
                            : Icons.push_pin_outlined,
                        size: 14,
                      ),
                      label: Text(
                        alwaysOnTop ? '已置顶' : '窗口置顶',
                        style: const TextStyle(fontSize: 12),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: alwaysOnTop
                            ? DirectionATokens.warmAmber
                            : DirectionATokens.charcoalSub,
                        side: BorderSide(
                          color: alwaysOnTop
                              ? DirectionATokens.warmAmber.withValues(alpha: 0.5)
                              : DirectionATokens.subtleLine,
                        ),
                        shape: const StadiumBorder(),
                        minimumSize: const Size(0, 36),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// 迷你悬浮桌宠模式顶部轻薄控制条（仅在用户手动切入迷你桌宠浮窗时浮现）
class DesktopMiniModeBar extends StatelessWidget {
  const DesktopMiniModeBar({
    super.key,
    required this.alwaysOnTop,
    required this.onExpandToWorkbench,
    required this.onToggleAlwaysOnTop,
  });

  final bool alwaysOnTop;
  final VoidCallback onExpandToWorkbench;
  final VoidCallback onToggleAlwaysOnTop;

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: const ValueKey('desktop_mini_mode_bar'),
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(99),
            onTap: onToggleAlwaysOnTop,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: alwaysOnTop
                    ? DirectionATokens.warmAmberSoft
                    : DirectionATokens.warmMist.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    alwaysOnTop
                        ? Icons.push_pin_rounded
                        : Icons.push_pin_outlined,
                    size: 12,
                    color: alwaysOnTop
                        ? DirectionATokens.warmAmber
                        : DirectionATokens.mutedStone,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    alwaysOnTop ? '已置顶' : '置顶',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: alwaysOnTop
                          ? DirectionATokens.warmAmber
                          : DirectionATokens.charcoalSub,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          InkWell(
            key: const ValueKey('desktop_expand_workbench_button'),
            borderRadius: BorderRadius.circular(99),
            onTap: onExpandToWorkbench,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: DirectionATokens.graphiteInk,
                borderRadius: BorderRadius.circular(99),
              ),
              child: const Text(
                '展开工作台',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
