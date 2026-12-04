import 'package:flutter/material.dart';

import '../engine/pet_engine.dart';
import '../protocol/models.dart';
import '../services/feedback_choreographer.dart';
import '../services/mac_bridge_client.dart';
import '../theme/direction_a_theme.dart';
import 'desktop_workspace_shell.dart';
import 'floating_tab_dock.dart';
import 'frosted_surface.dart';
import 'glaze_coin_icon.dart';
import 'living_room_care_bar.dart';
import 'living_room_level_strip.dart';
import 'living_room_overlays.dart';
import 'pet_stage_view.dart';
import 'pet_status_strip.dart';
import 'postcard_card.dart';

/// 根据当前宠物快照计算客厅顶部/状态轻语主标题文案
String buildLivingRoomStatusHeadline(PocketPetSnapshot snapshot) {
  if (snapshot.pendingDecisions.isNotEmpty) {
    return '正在等你拍板 · 状态饱满';
  }
  if (snapshot.stats.isSick) {
    return '有点虚弱 · 需要轻声照料';
  }
  if (snapshot.agentBridge.connected && snapshot.agentBridge.activeCount > 0) {
    return '正在帮你盯进度 · 状态饱满';
  }
  if (snapshot.activity.type != PetActivityType.idle) {
    return snapshot.activity.label ?? '外出日程进行中';
  }
  if (snapshot.stats.hunger <= 35) {
    return '肚子咕咕叫了 · 想吃顿热饭';
  }
  return '今天很安静 · 状态饱满';
}

/// 主屏客厅视图：70% 瓷白留白 + 磨砂微立体主角 + 底部即时照料栏 + 按需浮现决策预览与桌面伴工侧栏
class LivingRoomTabView extends StatelessWidget {
  const LivingRoomTabView({
    super.key,
    required this.snapshot,
    required this.useDesktopWideLayout,
    required this.currentTab,
    required this.fxTrigger,
    required this.choreographer,
    required this.unreadPostcard,
    required this.bridgeConnectionState,
    required this.activeAgents,
    required this.alwaysOnTop,
    required this.petOverlayVisible,
    required this.onOpenSettings,
    required this.onOpenInbox,
    required this.onOpenShop,
    required this.onOpenGrowthArchive,
    required this.onOpenStatusDetail,
    required this.onPetTapSettled,
    required this.onComboMilestone,
    required this.onComboEnd,
    required this.onCollectCoins,
    required this.onCareAction,
    required this.onOpenUnreadPostcard,
    required this.onOpenPostcardArchive,
    required this.onDismissUnreadPostcard,
    required this.onAutoConnectLocal,
    required this.onOpenConsole,
    required this.onOpenQuickSetup,
    required this.onSyncSnapshotNow,
    required this.onToggleMiniMode,
    required this.onToggleAlwaysOnTop,
  });

  final PocketPetSnapshot snapshot;
  final bool useDesktopWideLayout;
  final PocketPetTab currentTab;
  final PetFxTrigger? fxTrigger;
  final FeedbackChoreographer choreographer;
  final TravelPostcard? unreadPostcard;
  final MacBridgeConnectionState bridgeConnectionState;
  final List<ActiveAgentInfo> activeAgents;
  final bool alwaysOnTop;
  final bool petOverlayVisible;

  final VoidCallback onOpenSettings;
  final VoidCallback onOpenInbox;
  final VoidCallback onOpenShop;
  final VoidCallback onOpenGrowthArchive;
  final VoidCallback onOpenStatusDetail;
  final ValueChanged<int> onPetTapSettled;
  final ValueChanged<int> onComboMilestone;
  final ValueChanged<int> onComboEnd;
  final VoidCallback onCollectCoins;
  final ValueChanged<PetAction> onCareAction;
  final ValueChanged<TravelPostcard> onOpenUnreadPostcard;
  final VoidCallback onOpenPostcardArchive;
  final VoidCallback onDismissUnreadPostcard;
  final VoidCallback onAutoConnectLocal;
  final VoidCallback onOpenConsole;
  final VoidCallback onOpenQuickSetup;
  final VoidCallback onSyncSnapshotNow;
  final VoidCallback onToggleMiniMode;
  final VoidCallback onToggleAlwaysOnTop;

  @override
  Widget build(BuildContext context) {
    final topDecision = snapshot.pendingDecisions.isNotEmpty
        ? snapshot.pendingDecisions.first
        : null;
    // 客厅微事件区只保留金币拾取；喂食 / 清洁 / 用药统一收敛到下方照料栏
    final hasCoinDrop = snapshot.events.coinDrop > 0;

    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final bottomPadding =
        useDesktopWideLayout ? 24.0 + bottomInset : 92.0 + bottomInset;
    final statusHeadline = buildLivingRoomStatusHeadline(snapshot);

    final mainStage = SafeArea(
      bottom: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(22, 14, 22, bottomPadding),
        child: Column(
          children: [
            // 1. 极简顶部栏（大量留白 + 可点击设备联动状态胶囊，支持连线/背屏回流脉冲）
            Row(
              children: [
                Expanded(
                  child: Text(
                    snapshot.pet.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                ),
                const SizedBox(width: 12),
                ValueListenableBuilder<LinkagePulseState>(
                  valueListenable: choreographer.pulse,
                  builder: (context, pulse, _) => LivingRoomStatusBadge(
                    connected: snapshot.agentBridge.connected,
                    pulseSeq: pulse.statusBadgeSeq,
                    onTap: onOpenSettings,
                  ),
                ),
              ],
            ),

            // 2. 70% 主角留白舞台（自适应矮屏与大字号，防垂直溢出）
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final stageSize = (constraints.maxHeight * 0.56).clamp(
                    156.0,
                    244.0,
                  );
                  return SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: constraints.maxHeight,
                      ),
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              PetStageView(
                                expression: snapshot.expression,
                                stage: snapshot.pet.stage,
                                evolutionPath: snapshot.pet.evolutionPath,
                                ascensionTier: snapshot.pet.ascensionTier,
                                accessories: snapshot.pet.accessories,
                                equippedCoaster: snapshot.pet.equippedCoaster,
                                fxTrigger: fxTrigger,
                                size: stageSize,
                                isActive: currentTab == PocketPetTab.livingRoom,
                                onTapSettled: onPetTapSettled,
                                onComboMilestone: onComboMilestone,
                                onComboEnd: onComboEnd,
                              ),

                              // 微事件区仅保留金币拾取胶囊（常态无事件时完全隐身）
                              if (hasCoinDrop) ...[
                                const SizedBox(height: 8),
                                ActionChip(
                                  backgroundColor:
                                      DirectionATokens.warmAmberSoft,
                                  side: BorderSide.none,
                                  avatar: const GlazeCoinIcon(size: 15),
                                  label: Text(
                                    '拾取 +${snapshot.events.coinDrop} 金币',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: DirectionATokens.warmAmber,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  onPressed: onCollectCoins,
                                ),
                              ],

                              const SizedBox(height: 14),
                              // 状态文案随宠物情绪与待办变化平滑过渡
                              AnimatedSwitcher(
                                duration: const Duration(milliseconds: 240),
                                switchInCurve: Curves.easeOutCubic,
                                switchOutCurve: Curves.easeInCubic,
                                transitionBuilder: (child, anim) =>
                                    FadeTransition(
                                  opacity: anim,
                                  child: SlideTransition(
                                    position: Tween<Offset>(
                                      begin: const Offset(0, 0.16),
                                      end: Offset.zero,
                                    ).animate(anim),
                                    child: child,
                                  ),
                                ),
                                child: GestureDetector(
                                  key: const ValueKey(
                                    'living_room_status_trigger',
                                  ),
                                  onTap: onOpenStatusDetail,
                                  behavior: HitTestBehavior.opaque,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 3,
                                    ),
                                    child: Text(
                                      statusHeadline,
                                      key: ValueKey(statusHeadline),
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w500,
                                        color: DirectionATokens.graphiteInk,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              // 客厅等级条（成长胶囊卡）直达成长与窑变档案，并与 EXP / 升级 / 成就联动脉冲
                              ValueListenableBuilder<LinkagePulseState>(
                                valueListenable: choreographer.pulse,
                                builder: (context, pulse, _) =>
                                    LivingRoomLevelStrip(
                                  key: const ValueKey(
                                    'growth_level_capsule',
                                  ),
                                  level: snapshot.pet.level,
                                  exp: snapshot.pet.exp,
                                  stage: snapshot.pet.stage,
                                  evolutionPath: snapshot.pet.evolutionPath,
                                  ascensionTier: snapshot.pet.ascensionTier,
                                  expMultiplierPercent:
                                      resolveExpMultiplierPercent(
                                    snapshot.stats,
                                  ),
                                  pulseSeq: pulse.levelStripSeq,
                                  isLevelUpPulse: pulse.levelStripIsLevelUp,
                                  onTap: onOpenGrowthArchive,
                                ),
                              ),
                              const SizedBox(height: 8),
                              // 客厅极简图标化四维状态条（饱食 / 清洁 / 心情 / 健康，轻触可直达商场补给）
                              PetStatusStrip(
                                stats: snapshot.stats,
                                variant: PetStatusStripVariant.livingRoom,
                                onTap: onOpenShop,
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

            // 2.5 按需浮现的客厅「新明信片到达」互动信封卡（平滑展开折叠，点击直达成长档案相册）
            AnimatedSize(
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 280),
                switchInCurve: Curves.easeOutBack,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, 0.18),
                      end: Offset.zero,
                    ).animate(anim),
                    child: child,
                  ),
                ),
                child: unreadPostcard == null
                    ? const SizedBox.shrink(key: ValueKey('postcard_empty'))
                    : _LivingRoomPostcardBanner(
                        key: ValueKey('postcard_${unreadPostcard!.id}'),
                        card: unreadPostcard!,
                        onTapCard: () => onOpenUnreadPostcard(unreadPostcard!),
                        onTapAlbum: onOpenPostcardArchive,
                        onDismiss: onDismissUnreadPostcard,
                      ),
              ),
            ),

            // 3. 客厅即时照料栏（单行低权重磨砂胶囊，与语音/背屏/手触照料同步脉冲回应）
            ValueListenableBuilder<LinkagePulseState>(
              valueListenable: choreographer.pulse,
              builder: (context, pulse, _) => LivingRoomCareBar(
                stats: snapshot.stats,
                inventory: snapshot.inventory,
                poopCount: snapshot.events.poopCount,
                pulseActionKey: pulse.careActionKey,
                pulseSeq: pulse.careBarSeq,
                onAction: onCareAction,
              ),
            ),
            const SizedBox(height: 6),

            // 4. 按需浮现的克制毛玻璃决策预览条（平滑滑入弹性落位 + 新决策到达脉冲呼应）
            ValueListenableBuilder<LinkagePulseState>(
              valueListenable: choreographer.pulse,
              builder: (context, pulse, _) => LivingRoomDecisionPreviewBar(
                decision: topDecision,
                pulseSeq: pulse.decisionBarSeq,
                highRiskPulse: pulse.decisionBarHighRisk,
                onTap: onOpenInbox,
              ),
            ),
          ],
        ),
      ),
    );

    final showDesktopSidebar =
        useDesktopWideLayout && MediaQuery.sizeOf(context).width >= 880;
    if (!showDesktopSidebar) {
      return mainStage;
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: mainStage),
        DesktopCompanionSidebar(
          snapshot: snapshot,
          connectionState: bridgeConnectionState,
          activeAgents: activeAgents,
          alwaysOnTop: alwaysOnTop,
          petOverlayVisible: petOverlayVisible,
          onAutoConnectLocal: onAutoConnectLocal,
          onOpenConsole: onOpenConsole,
          onOpenInbox: onOpenInbox,
          onOpenSettings: onOpenSettings,
          onOpenQuickSetup: onOpenQuickSetup,
          onSyncSnapshotNow: onSyncSnapshotNow,
          onToggleMiniMode: onToggleMiniMode,
          onToggleAlwaysOnTop: onToggleAlwaysOnTop,
        ),
      ],
    );
  }
}

/// 客厅按需浮现的未读明信片信封提示条
class _LivingRoomPostcardBanner extends StatelessWidget {
  const _LivingRoomPostcardBanner({
    super.key,
    required this.card,
    required this.onTapCard,
    required this.onTapAlbum,
    required this.onDismiss,
  });

  final TravelPostcard card;
  final VoidCallback onTapCard;
  final VoidCallback onTapAlbum;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GestureDetector(
        key: const ValueKey('living_room_postcard_banner'),
        onTap: onTapCard,
        child: FrostedSurface(
          borderRadius: 20,
          padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
          opacity: 0.9,
          child: Row(
            children: [
              PostcardMiniThumbnail(destinationId: card.destinationId),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '带回新明信片 · ${card.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: DirectionATokens.graphiteInk,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      card.note,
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
              const SizedBox(width: 8),
              GestureDetector(
                onTap: onTapAlbum,
                behavior: HitTestBehavior.opaque,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: DirectionATokens.warmAmberSoft,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: const Text(
                    '相册',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: DirectionATokens.warmAmber,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 2),
              GestureDetector(
                onTap: onDismiss,
                behavior: HitTestBehavior.opaque,
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(
                    Icons.close_rounded,
                    size: 15,
                    color: DirectionATokens.mutedStone,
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
