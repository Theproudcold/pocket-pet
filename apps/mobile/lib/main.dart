import 'dart:async';

import 'package:flutter/material.dart';

import 'engine/pet_engine.dart';
import 'protocol/models.dart';
import 'screens/care_drawer_sheet.dart';
import 'screens/decision_inbox_sheet.dart';
import 'screens/device_sync_sheet.dart';
import 'theme/direction_a_theme.dart';
import 'widgets/frosted_surface.dart';
import 'widgets/pet_stage_view.dart';
import 'widgets/voice_overlay_sheet.dart';

void main() {
  runApp(const PocketPetApp());
}

// Pocket Pet 跨端主屏 App（Android + iOS，方向 A · 温润极简）
class PocketPetApp extends StatelessWidget {
  const PocketPetApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Pocket Pet',
      debugShowCheckedModeBanner: false,
      theme: buildDirectionATheme(),
      home: const LivingRoomScreen(),
    );
  }
}

// 主屏客厅视图：70% 瓷白留白 + 磨砂微立体主角 + 按需浮现决策与照料抽屉
class LivingRoomScreen extends StatefulWidget {
  const LivingRoomScreen({super.key});

  @override
  State<LivingRoomScreen> createState() => _LivingRoomScreenState();
}

class _LivingRoomScreenState extends State<LivingRoomScreen> {
  late PocketPetSnapshot _snapshot;
  final List<DecisionHistoryEntry> _history = [];
  bool _iosLiveActivityEnabled = true;
  String? _whisperBanner;
  Timer? _whisperTimer;

  @override
  void dispose() {
    _whisperTimer?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    final now = DateTime.now().millisecondsSinceEpoch;
    final initial = createInitialSnapshot(now);
    // 默认内置 1 条贴近真实工作流的演示待拍板，呈现方向 A 客厅完整层级；拍板后自动退场回归纯留白
    _snapshot = initial.copyWith(
      agentBridge: AgentBridgeStatus(
        connected: true,
        activeCount: 1,
        currentTaskSummary: 'Codex · 正在构建发布包',
        earnedCoinsThisSession: 20,
        updatedAt: now,
      ),
      pendingDecisions: [
        _createDemoDecision('high_diff', now),
      ],
    );
    _snapshot = _snapshot.copyWith(expression: deriveExpression(_snapshot));
  }

  PendingDecision _createDemoDecision(String kind, int nowMs) {
    if (kind == 'choice') {
      return PendingDecision(
        decisionId: 'dec-choice-$nowMs',
        source: 'T3 Code',
        kind: DecisionKind.choice,
        riskLevel: DecisionRiskLevel.medium,
        title: '选择背屏状态刷新策略',
        summary: '亮屏瞬间拉取快照，请确认一种节能策略：',
        options: const [
          DecisionOption(
            id: 'opt-resume',
            label: '仅亮屏触发刷新',
            detail: '零后台轮询，息屏功耗最低',
            recommended: true,
          ),
          DecisionOption(
            id: 'opt-push',
            label: '决策到达时唤醒',
            detail: '有待办立刻推送，略有额外唤醒',
          ),
          DecisionOption(
            id: 'opt-manual',
            label: '仅手动轻触刷新',
            detail: '最保守策略，需点击背屏同步',
          ),
        ],
        createdAt: nowMs,
        expiresAt: nowMs + 3600000,
      );
    }

    return PendingDecision(
      decisionId: 'dec-diff-$nowMs',
      source: 'Codex',
      kind: DecisionKind.approval,
      riskLevel: DecisionRiskLevel.high,
      title: '推送 main 分支并触发构建？',
      summary: '包含 3 个已通过测试的提交，将同步发布背屏单文件包。',
      commandPreview: 'git push origin main && pnpm --filter @pocket-pet/rearscreen build',
      diffPreview:
          '@@ apps/rearscreen/maml/manifest.template.xml @@\n'
          '- <Lockscreen frameRate="60">\n'
          '+ <Lockscreen frameRate="30">\n'
          '+   <ContentProviderBinder uri="content://com.pocketpet.provider/state" />',
      createdAt: nowMs,
      expiresAt: nowMs + 3600000,
    );
  }

  void _showWhisper(String text) {
    _whisperTimer?.cancel();
    setState(() => _whisperBanner = text);
    _whisperTimer = Timer(const Duration(milliseconds: 2200), () {
      if (mounted && _whisperBanner == text) {
        setState(() => _whisperBanner = null);
      }
    });
  }

  void _dispatch(PetAction action, {String? whisper}) {
    setState(() {
      _snapshot = applyAction(
        _snapshot,
        action,
        DateTime.now().millisecondsSinceEpoch,
      );
    });
    if (whisper != null) {
      _showWhisper(whisper);
    }
  }

  void _handleResolveDecision(
    PendingDecision decision,
    DecisionResolution resolution,
  ) {
    String? optionLabel;
    if (resolution.selectedOptionId != null && decision.options != null) {
      for (final opt in decision.options!) {
        if (opt.id == resolution.selectedOptionId) {
          optionLabel = opt.label;
          break;
        }
      }
    }

    setState(() {
      _snapshot = applyAction(
        _snapshot,
        ResolveDecisionAction(resolution),
        DateTime.now().millisecondsSinceEpoch,
      );
      _history.insert(
        0,
        DecisionHistoryEntry(
          decision: decision,
          outcome: resolution.outcome,
          resolvedAt: resolution.resolvedAt,
          selectedOptionLabel: optionLabel,
        ),
      );
    });

    final hint = switch (resolution.outcome) {
      'approved' => '已批准执行 · 糯米获得 +20 金币',
      'denied' => '已拒绝操作 · 已同步回传电脑端',
      'selected' => '已选定方案 · 糯米获得 +20 金币',
      _ => '已延后处理',
    };
    _showWhisper(hint);
  }

  void _handleBuyItem(ShopItemKind item) {
    if (_snapshot.pet.coins < item.price) return;
    setState(() {
      final inv = _snapshot.inventory;
      final nextInv = switch (item) {
        ShopItemKind.food => inv.copyWith(food: inv.food + 1),
        ShopItemKind.snack => inv.copyWith(snack: inv.snack + 1),
        ShopItemKind.medicine => inv.copyWith(medicine: inv.medicine + 1),
      };
      _snapshot = _snapshot.copyWith(
        pet: _snapshot.pet.copyWith(coins: _snapshot.pet.coins - item.price),
        inventory: nextInv,
      );
    });
    _showWhisper('已购入 ${item.title}');
  }

  void _handleFastForward(int hours) {
    setState(() {
      _snapshot = settleState(
        _snapshot,
        _snapshot.events.lastTickAt + hours * 3600000,
      );
    });
    _showWhisper('已按时间戳结算离线 $hours 小时');
  }

  void _openDecisionInbox() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DecisionInboxSheet(
        pendingDecisions: _snapshot.pendingDecisions,
        history: _history,
        onResolve: _handleResolveDecision,
        onInjectDemo: (kind) {
          final now = DateTime.now().millisecondsSinceEpoch;
          final demo = _createDemoDecision(kind, now);
          setState(() {
            final next = _snapshot.copyWith(
              pendingDecisions: [demo, ..._snapshot.pendingDecisions],
            );
            _snapshot = next.copyWith(expression: deriveExpression(next));
          });
          _showWhisper('收到来自 ${demo.source} 的待拍板请求');
        },
      ),
    );
  }

  void _openCareDrawer() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => CareDrawerSheet(
        snapshot: _snapshot,
        onAction: (action) {
          final msg = switch (action) {
            FeedAction() => '喂食完成 · 饱食 +30',
            SnackAction() => '吃下小零食 · 心情 +15',
            CleanAction() => '已经焕然一新',
            MedicineAction() => '服药休息中 · 健康 +40',
            StartActivityAction(label: final label) => label ?? '日程已开始',
            CancelActivityAction() => '已提前召回糯米',
            _ => null,
          };
          _dispatch(action, whisper: msg);
        },
        onBuyItem: _handleBuyItem,
        onFastForwardHours: _handleFastForward,
      ),
    );
  }

  void _openDeviceSync() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DeviceSyncSheet(
        snapshot: _snapshot,
        iosLiveActivityEnabled: _iosLiveActivityEnabled,
        onUpdateCalibration: (cal) {
          setState(() => _snapshot = _snapshot.copyWith(calibration: cal));
        },
        onToggleIosLiveActivity: (enabled) {
          setState(() => _iosLiveActivityEnabled = enabled);
        },
        onToggleMacBridge: () {
          final nextConnected = !_snapshot.agentBridge.connected;
          setState(() {
            final next = _snapshot.copyWith(
              agentBridge: AgentBridgeStatus(
                connected: nextConnected,
                activeCount: nextConnected ? 1 : 0,
                currentTaskSummary: nextConnected ? 'Codex · 正在构建发布包' : null,
                earnedCoinsThisSession: _snapshot.agentBridge.earnedCoinsThisSession,
                updatedAt: DateTime.now().millisecondsSinceEpoch,
              ),
            );
            _snapshot = next.copyWith(expression: deriveExpression(next));
          });
        },
      ),
    );
  }

  void _openVoiceOverlay() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => VoiceOverlaySheet(
        snapshot: _snapshot,
        onToggleSilentMode: (silent) {
          setState(() {
            _snapshot = _snapshot.copyWith(
              voice: VoiceState(
                status: _snapshot.voice.status,
                route: _snapshot.voice.route,
                silentSubtitleOnly: silent,
                updatedAt: DateTime.now().millisecondsSinceEpoch,
              ),
            );
          });
        },
        onSimulatedCommand: (kind, spoken) {
          if (kind == 'approve_top' && _snapshot.pendingDecisions.isNotEmpty) {
            final top = _snapshot.pendingDecisions.first;
            _handleResolveDecision(
              top,
              DecisionResolution(
                decisionId: top.decisionId,
                outcome: top.kind == DecisionKind.choice ? 'selected' : 'approved',
                selectedOptionId: top.options?.first.id,
                voiceNote: spoken,
                resolvedFrom: 'mobile_app',
                resolvedAt: DateTime.now().millisecondsSinceEpoch,
              ),
            );
          } else if (kind == 'feed') {
            _dispatch(const FeedAction(), whisper: '口头照料：已喂食正餐');
          } else if (kind == 'work') {
            _dispatch(
              const StartActivityAction(
                activityType: PetActivityType.working,
                label: '咖啡馆安静打工中',
                durationHours: 2,
              ),
              whisper: '口头日程：开始 2 小时打工',
            );
          }
        },
      ),
    );
  }

  String _statusHeadline() {
    if (_snapshot.pendingDecisions.isNotEmpty) {
      return '正在等你拍板 · 状态饱满';
    }
    if (_snapshot.stats.isSick) {
      return '有点虚弱 · 需要轻声照料';
    }
    if (_snapshot.agentBridge.connected && _snapshot.agentBridge.activeCount > 0) {
      return '正在帮你盯进度 · 状态饱满';
    }
    if (_snapshot.activity.type != PetActivityType.idle) {
      return _snapshot.activity.label ?? '外出日程进行中';
    }
    if (_snapshot.stats.hunger <= 35) {
      return '肚子咕咕叫了 · 想吃顿热饭';
    }
    return '今天很安静 · 状态饱满';
  }

  @override
  Widget build(BuildContext context) {
    final topDecision =
        _snapshot.pendingDecisions.isNotEmpty ? _snapshot.pendingDecisions.first : null;
    final hasMicroDrops =
        _snapshot.events.poopCount > 0 || _snapshot.events.coinDrop > 0;

    return Scaffold(
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: DirectionATokens.livingRoomGradient,
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 14, 22, 18),
            child: Column(
              children: [
                // 1. 极简顶部栏（大量留白 + 可点击设备联动状态胶囊）
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _snapshot.pet.name,
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    GestureDetector(
                      onTap: _openDeviceSync,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.9),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: _snapshot.agentBridge.connected
                                    ? DirectionATokens.warmAmber
                                    : DirectionATokens.mutedStone,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 7),
                            Text(
                              _snapshot.agentBridge.connected ? '背屏在线' : '独立模式',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: DirectionATokens.charcoalSub,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),

                // 2. 70% 主角留白舞台
                Expanded(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // 轻声反馈提示条（交互完 2.2 秒自动隐退）
                        AnimatedOpacity(
                          opacity: _whisperBanner != null ? 1 : 0,
                          duration: const Duration(milliseconds: 220),
                          child: Container(
                            height: 28,
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.78),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Center(
                              widthFactor: 1,
                              child: Text(
                                _whisperBanner ?? '',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: DirectionATokens.charcoalSub,
                                ),
                              ),
                            ),
                          ),
                        ),

                        PetStageView(
                          expression: _snapshot.expression,
                          stage: _snapshot.pet.stage,
                          size: 244,
                          onTap: () => _dispatch(
                            const PetTapAction(),
                            whisper: '糯米蹭了蹭你 · 心情 +6',
                          ),
                        ),

                        // 按需浮现的微事件拾取胶囊（平时完全隐身）
                        if (hasMicroDrops) ...[
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            children: [
                              if (_snapshot.events.coinDrop > 0)
                                ActionChip(
                                  backgroundColor: DirectionATokens.warmAmberSoft,
                                  side: BorderSide.none,
                                  label: Text(
                                    '拾取 +${_snapshot.events.coinDrop} 金币',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: DirectionATokens.warmAmber,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  onPressed: () => _dispatch(
                                    const CollectCoinsAction(),
                                    whisper: '已收入零钱袋',
                                  ),
                                ),
                              if (_snapshot.events.poopCount > 0)
                                ActionChip(
                                  backgroundColor: Colors.white.withValues(alpha: 0.85),
                                  side: const BorderSide(
                                    color: DirectionATokens.subtleLine,
                                  ),
                                  label: Text(
                                    '待清理 ×${_snapshot.events.poopCount}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: DirectionATokens.charcoalSub,
                                    ),
                                  ),
                                  onPressed: () => _dispatch(
                                    const CleanAction(),
                                    whisper: '清理完成 · 客厅焕然一新',
                                  ),
                                ),
                            ],
                          ),
                        ],

                        const SizedBox(height: 16),
                        GestureDetector(
                          onTap: _openCareDrawer,
                          child: Column(
                            children: [
                              Text(
                                _statusHeadline(),
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  color: DirectionATokens.graphiteInk,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'LV.${_snapshot.pet.level.toString().padLeft(2, '0')}  ·  饱食 ${_snapshot.stats.hunger}  ·  清洁 ${_snapshot.stats.hygiene}',
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 11.5,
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

                // 3. 按需浮现的克制毛玻璃决策预览条（无待办时完全隐去）
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 280),
                  child: topDecision == null
                      ? const SizedBox.shrink()
                      : Padding(
                          key: ValueKey(topDecision.decisionId),
                          padding: const EdgeInsets.only(bottom: 14),
                          child: GestureDetector(
                            onTap: _openDecisionInbox,
                            child: FrostedSurface(
                              borderRadius: 24,
                              padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
                              opacity: 0.88,
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Container(
                                              width: 7,
                                              height: 7,
                                              decoration: BoxDecoration(
                                                color: topDecision.riskLevel ==
                                                            DecisionRiskLevel.high ||
                                                        topDecision.riskLevel ==
                                                            DecisionRiskLevel.critical
                                                    ? DirectionATokens.dangerCrimson
                                                    : DirectionATokens.warmAmber,
                                                shape: BoxShape.circle,
                                              ),
                                            ),
                                            const SizedBox(width: 7),
                                            Text(
                                              '${topDecision.source} · 需要你拍板',
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w500,
                                                color: DirectionATokens.mutedStone,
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
                                            color: DirectionATokens.graphiteInk,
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

                // 4. 底部单色通透胶囊操作坞（呼应 style-tile-a.html）
                FrostedSurface(
                  borderRadius: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  opacity: 0.92,
                  child: Row(
                    children: [
                      Expanded(
                        child: _DockTextButton(
                          label: '喂食',
                          onTap: () => _dispatch(
                            const FeedAction(),
                            whisper: _snapshot.inventory.food > 0
                                ? '喂食完成 · 余 ${_snapshot.inventory.food - 1} 份'
                                : '食物用完了，去照料小店补货吧',
                          ),
                        ),
                      ),
                      Expanded(
                        child: _DockTextButton(
                          label: '照料',
                          onTap: _openCareDrawer,
                        ),
                      ),
                      // 中央深石墨极简语音胶囊
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: GestureDetector(
                          onTap: _openVoiceOverlay,
                          child: Container(
                            width: 78,
                            height: 44,
                            decoration: BoxDecoration(
                              color: DirectionATokens.graphiteInk,
                              borderRadius: BorderRadius.circular(22),
                            ),
                            child: const Icon(
                              Icons.mic_none_rounded,
                              color: DirectionATokens.canvasTop,
                              size: 21,
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: _DockTextButton(
                          label: '信箱',
                          showDot: _snapshot.pendingDecisions.isNotEmpty,
                          onTap: _openDecisionInbox,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DockTextButton extends StatelessWidget {
  const _DockTextButton({
    required this.label,
    required this.onTap,
    this.showDot = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool showDot;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: SizedBox(
        height: 44,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: DirectionATokens.charcoalSub,
              ),
            ),
            if (showDot) ...[
              const SizedBox(width: 4),
              Container(
                width: 6,
                height: 6,
                decoration: const BoxDecoration(
                  color: DirectionATokens.warmAmber,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
