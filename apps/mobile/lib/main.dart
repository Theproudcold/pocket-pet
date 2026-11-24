import 'dart:async';

import 'package:flutter/material.dart';

import 'engine/pet_engine.dart';
import 'protocol/models.dart';
import 'screens/care_drawer_sheet.dart';
import 'screens/decision_inbox_sheet.dart';
import 'screens/device_sync_sheet.dart';
import 'services/haptic_director.dart';
import 'services/native_bridge.dart';
import 'services/notification_coordinator.dart';
import 'services/notification_models.dart';
import 'services/notification_planner.dart';
import 'storage/pet_repository.dart';
import 'theme/direction_a_theme.dart';
import 'widgets/floating_tab_dock.dart';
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

class _LivingRoomScreenState extends State<LivingRoomScreen>
    with WidgetsBindingObserver {
  final PetRepository _repository = PetRepository();
  late final NotificationCoordinator _notificationCoordinator;
  NotificationPreferences _notificationPrefs = const NotificationPreferences();
  NotificationPermissionStatus _notificationPermission =
      NotificationPermissionStatus.unsupported;
  List<ScheduledNotificationItem> _scheduledNotifications = const [];
  bool _notificationBaselineReady = false;
  NativeDeviceCapabilities _capabilities = NativeDeviceCapabilities.fallbackWeb;
  late PocketPetSnapshot _snapshot;
  final List<DecisionHistoryEntry> _history = [];
  PocketPetTab _currentTab = PocketPetTab.livingRoom;
  bool _iosLiveActivityEnabled = true;
  bool _hapticsEnabled = true;
  String? _whisperBanner;
  Timer? _whisperTimer;
  Timer? _hapticBadgeTimer;
  HapticPulseEvent? _visibleHapticPulse;
  int _fxSeq = 0;
  PetFxTrigger? _fxTrigger;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HapticDirector.instance.lastPulse.removeListener(_onHapticPulse);
    NativeBridge.instance.setNotificationTapHandler(null);
    _whisperTimer?.cancel();
    _hapticBadgeTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 每次从后台或息屏恢复前台时，自动合并小米背屏离线期间写入的动作队列并推进离线结算
    if (state == AppLifecycleState.resumed) {
      unawaited(_hydrateFromStorage());
    }
  }

  void _onHapticPulse() {
    final pulse = HapticDirector.instance.lastPulse.value;
    if (pulse == null || !mounted) return;
    _hapticBadgeTimer?.cancel();
    setState(() => _visibleHapticPulse = pulse);
    _hapticBadgeTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted && _visibleHapticPulse?.sequenceId == pulse.sequenceId) {
        setState(() => _visibleHapticPulse = null);
      }
    });
  }

  void _emitFx(PetFxKind kind, {String? caption}) {
    _fxSeq++;
    _fxTrigger = PetFxTrigger(kind: kind, id: _fxSeq, caption: caption);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HapticDirector.instance.enabled = _hapticsEnabled;
    HapticDirector.instance.lastPulse.addListener(_onHapticPulse);
    _notificationCoordinator = NotificationCoordinator();
    NativeBridge.instance.setNotificationTapHandler(_handleNotificationRoute);
    NativeBridge.instance.setRearActionHandler((_) {
      unawaited(_hydrateFromStorage());
    });
    final now = DateTime.now().millisecondsSinceEpoch;
    _snapshot = _buildDefaultSnapshot(now);
    unawaited(_hydrateFromStorage());
  }

  PocketPetSnapshot _buildDefaultSnapshot(int now) {
    final initial = createInitialSnapshot(now);
    // 首次开箱内置 1 条贴近真实工作流的演示待拍板；持久化落盘后以真实存档为准
    final withDemo = initial.copyWith(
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
    return withDemo.copyWith(expression: deriveExpression(withDemo));
  }

  Future<void> _hydrateFromStorage() async {
    final caps = await NativeBridge.instance.getDeviceCapabilities();
    final hydrated = await _repository.hydrate(
      DateTime.now().millisecondsSinceEpoch,
      fallbackBuilder: _buildDefaultSnapshot,
    );
    final prefs = await _repository.loadNotificationPreferences();
    final permission = await _notificationCoordinator.refreshPermissionStatus();
    final initialRoute =
        await NativeBridge.instance.consumeInitialNotificationRoute();
    if (!mounted) return;
    setState(() {
      _capabilities = caps;
      _snapshot = hydrated.snapshot;
      _history
        ..clear()
        ..addAll(hydrated.history);
      _notificationPrefs = prefs;
      _notificationPermission = permission;
    });
    // 冷启动 / 回前台只重排计划，不追发存量待办，避免一打开 App 就弹窗
    await _syncNotifications(emitNewDecisionAlerts: false);
    if (initialRoute != null && initialRoute.isNotEmpty) {
      _handleNotificationRoute(initialRoute);
    }
    if (hydrated.mergedRearActionCount > 0) {
      _showWhisper('已同步背屏离线互动 ×${hydrated.mergedRearActionCount}');
    }
  }

  Future<void> _syncNotifications({bool emitNewDecisionAlerts = true}) async {
    // 首次同步只登记基线，绝不因开箱演示待办在启动瞬间弹窗
    final allowEmit = emitNewDecisionAlerts && _notificationBaselineReady;
    await _notificationCoordinator.syncWithSnapshot(
      _snapshot,
      _notificationPrefs,
      emitNewDecisionAlerts: allowEmit,
    );
    _notificationBaselineReady = true;
    if (!mounted) return;
    setState(() {
      _scheduledNotifications = _notificationCoordinator.lastScheduled;
    });
  }

  void _persistSnapshot() {
    unawaited(_repository.saveSnapshot(_snapshot));
    if (_iosLiveActivityEnabled) {
      unawaited(
        NativeBridge.instance.syncIosLiveActivity(
          enabled: true,
          snapshot: _snapshot,
        ),
      );
    }
    unawaited(_syncNotifications());
  }

  void _handleUpdateNotificationPreferences(NotificationPreferences prefs) {
    if (prefs == _notificationPrefs) return;
    setState(() => _notificationPrefs = prefs);
    unawaited(_repository.saveNotificationPreferences(prefs));
    // 偏好变更只重排计划并清理失效通知，不追发存量待办
    unawaited(_syncNotifications(emitNewDecisionAlerts: false));
  }

  Future<void> _handleRequestNotificationPermission() async {
    final status = await _notificationCoordinator.requestPermission();
    if (!mounted) return;
    setState(() => _notificationPermission = status);
    _showWhisper(
      status == NotificationPermissionStatus.granted
          ? '系统通知权限已开启'
          : '未获得通知权限，可稍后在系统设置中开启',
    );
    await _syncNotifications(emitNewDecisionAlerts: false);
  }

  Future<bool> _handleSendTestNotification() async {
    final delivered =
        await _notificationCoordinator.sendTestNotification(_snapshot.pet.name);
    if (!mounted) return delivered;
    _showWhisper(
      delivered ? '测试通知已发送，请查看通知栏' : '测试通知未送达，请先开启系统通知权限',
    );
    return delivered;
  }

  /// 系统通知点击的 Deep Link 路由：切换对应一级 Tab 并给出轻声反馈
  void _handleNotificationRoute(String route) {
    // 处理完立即清空原生暂存路由，避免「即时回传 + 冷启动消费」重复投递
    unawaited(NativeBridge.instance.consumeInitialNotificationRoute());
    final target = NotificationPlanner.parseNotificationRoute(route);
    if (target == null || !mounted) return;

    final tab = switch (target.kind) {
      NotificationRouteKind.inbox => PocketPetTab.inbox,
      NotificationRouteKind.care => PocketPetTab.care,
      NotificationRouteKind.livingRoom => PocketPetTab.livingRoom,
    };
    if (_currentTab != tab) {
      setState(() => _currentTab = tab);
    }
    final petName = _snapshot.pet.name;
    final hint = switch (target.kind) {
      NotificationRouteKind.inbox => target.decisionId == null
          ? '已回到决策信箱'
          : '已为你定位到待拍板决策',
      NotificationRouteKind.care => '已回到照料页，看看$petName吧',
      NotificationRouteKind.livingRoom => '欢迎回到$petName身边',
    };
    _showWhisper(hint);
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

  void _dispatch(PetAction action, {String? whisper, bool emitTapFx = false}) {
    final prevLevel = _snapshot.pet.level;
    final prevFood = _snapshot.inventory.food;
    final prevSnack = _snapshot.inventory.snack;
    final prevMedicine = _snapshot.inventory.medicine;
    final next = applyAction(
      _snapshot,
      action,
      DateTime.now().millisecondsSinceEpoch,
    );

    setState(() {
      _snapshot = next;
      if (next.pet.level > prevLevel) {
        HapticDirector.instance.play(PetHapticPattern.levelUp);
        _emitFx(PetFxKind.levelUp, caption: '升级 LV.${next.pet.level}');
      } else {
        switch (action) {
          case FeedAction():
            if (next.inventory.food < prevFood) {
              HapticDirector.instance.play(PetHapticPattern.careFeed);
              _emitFx(PetFxKind.feed, caption: '+30 饱食');
            } else {
              HapticDirector.instance.play(PetHapticPattern.decisionDeny);
            }
          case SnackAction():
            if (next.inventory.snack < prevSnack) {
              HapticDirector.instance.play(PetHapticPattern.careFeed);
              _emitFx(PetFxKind.feed, caption: '+15 心情');
            } else {
              HapticDirector.instance.play(PetHapticPattern.decisionDeny);
            }
          case CleanAction():
            HapticDirector.instance.play(PetHapticPattern.careClean);
            _emitFx(PetFxKind.clean, caption: '焕然一新');
          case MedicineAction():
            if (next.inventory.medicine < prevMedicine) {
              HapticDirector.instance.play(PetHapticPattern.careFeed);
              _emitFx(PetFxKind.heal, caption: '+40 健康');
            } else {
              HapticDirector.instance.play(PetHapticPattern.decisionDeny);
            }
          case CollectCoinsAction():
            HapticDirector.instance.play(PetHapticPattern.coinDrop);
            _emitFx(PetFxKind.coinReward, caption: '金币入袋');
          case PetTapAction():
            if (emitTapFx) {
              HapticDirector.instance.play(PetHapticPattern.petTap);
              _emitFx(PetFxKind.tap, caption: '+3 EXP');
            }
          default:
            break;
        }
      }
    });
    if (next.pet.level > prevLevel) {
      _showWhisper('糯米升到 LV.${next.pet.level} 了');
    } else if (whisper != null) {
      _showWhisper(whisper);
    }
    _persistSnapshot();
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

    final entry = DecisionHistoryEntry(
      decision: decision,
      outcome: resolution.outcome,
      resolvedAt: resolution.resolvedAt,
      selectedOptionLabel: optionLabel,
    );

    setState(() {
      final prevLevel = _snapshot.pet.level;
      _snapshot = applyAction(
        _snapshot,
        ResolveDecisionAction(resolution),
        DateTime.now().millisecondsSinceEpoch,
      );
      _history.insert(0, entry);
      if (resolution.outcome == 'denied') {
        HapticDirector.instance.play(PetHapticPattern.decisionDeny);
      } else if (_snapshot.pet.level > prevLevel) {
        HapticDirector.instance.play(PetHapticPattern.levelUp);
        _emitFx(PetFxKind.levelUp, caption: '升级 LV.${_snapshot.pet.level}');
      } else if (resolution.outcome != 'deferred') {
        HapticDirector.instance.play(PetHapticPattern.coinDrop);
        _emitFx(PetFxKind.coinReward, caption: '+20 金币');
      }
    });
    unawaited(_repository.appendDecisionHistory(entry));
    _persistSnapshot();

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
    _persistSnapshot();
  }

  void _handleFastForward(int hours) {
    setState(() {
      _snapshot = settleState(
        _snapshot,
        _snapshot.events.lastTickAt + hours * 3600000,
      );
    });
    _showWhisper('已按时间戳结算离线 $hours 小时');
    _persistSnapshot();
  }

  void _selectTab(PocketPetTab tab) {
    if (_currentTab == tab) return;
    setState(() => _currentTab = tab);
  }

  void _handleInjectDemoDecision(String kind) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final demo = _createDemoDecision(kind, now);
    setState(() {
      final next = _snapshot.copyWith(
        pendingDecisions: [demo, ..._snapshot.pendingDecisions],
      );
      _snapshot = next.copyWith(expression: deriveExpression(next));
    });
    _showWhisper('收到来自 ${demo.source} 的待拍板请求');
    _persistSnapshot();
  }

  void _handleCareAction(PetAction action) {
    final msg = switch (action) {
      FeedAction() => _snapshot.inventory.food > 0
          ? '喂食完成 · 饱食 +30'
          : '食物用完了，去小店补货吧',
      SnackAction() => _snapshot.inventory.snack > 0
          ? '吃下小零食 · 心情 +15'
          : '零食已经吃光了',
      CleanAction() => '已经焕然一新',
      MedicineAction() => _snapshot.inventory.medicine > 0
          ? '服药休息中 · 健康 +40'
          : '药剂用完了，去小店补货吧',
      StartActivityAction(label: final label) => label ?? '日程已开始',
      CancelActivityAction() => '已提前召回糯米',
      _ => null,
    };
    _dispatch(action, whisper: msg);
  }

  void _handleUpdateCalibration(RearScreenCalibration cal) {
    setState(() => _snapshot = _snapshot.copyWith(calibration: cal));
    _persistSnapshot();
  }

  void _handleToggleIosLiveActivity(bool enabled) {
    setState(() => _iosLiveActivityEnabled = enabled);
    unawaited(
      NativeBridge.instance.syncIosLiveActivity(
        enabled: enabled,
        snapshot: _snapshot,
      ),
    );
  }

  void _handleToggleHaptics(bool enabled) {
    setState(() {
      _hapticsEnabled = enabled;
      HapticDirector.instance.enabled = enabled;
    });
    if (enabled) {
      HapticDirector.instance.play(PetHapticPattern.petTap);
    }
  }

  void _handleToggleMacBridge() {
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
    _persistSnapshot();
  }

  void _handleToggleSilentSubtitle(bool silent) {
    setState(() {
      _snapshot = _snapshot.copyWith(
        voice: VoiceState(
          status: _snapshot.voice.status,
          route: _snapshot.voice.route,
          silentSubtitleOnly: silent,
          transcript: _snapshot.voice.transcript,
          replyText: _snapshot.voice.replyText,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    });
    _persistSnapshot();
  }

  void _handleRenamePet(String rawName) {
    final trimmed = rawName.trim();
    if (trimmed.isEmpty || trimmed == _snapshot.pet.name) return;
    setState(() {
      _snapshot = _snapshot.copyWith(
        pet: _snapshot.pet.copyWith(name: trimmed),
      );
    });
    _showWhisper('已改名为 $trimmed');
    _persistSnapshot();
  }

  void _openVoiceOverlay() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => VoiceOverlaySheet(
        snapshot: _snapshot,
        onToggleSilentMode: _handleToggleSilentSubtitle,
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

  Widget _buildLivingRoomTab(BuildContext context) {
    final topDecision = _snapshot.pendingDecisions.isNotEmpty
        ? _snapshot.pendingDecisions.first
        : null;
    final needsQuickFeed =
        _snapshot.stats.hunger <= 45 && _snapshot.inventory.food > 0;
    final needsQuickMedicine =
        _snapshot.stats.isSick && _snapshot.inventory.medicine > 0;
    final hasContextualChips = _snapshot.events.poopCount > 0 ||
        _snapshot.events.coinDrop > 0 ||
        needsQuickFeed ||
        needsQuickMedicine;

    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return SafeArea(
      bottom: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(22, 14, 22, 92 + bottomInset),
        child: Column(
          children: [
            // 1. 极简顶部栏（大量留白 + 可点击设备联动状态胶囊）
            Row(
              children: [
                Expanded(
                  child: Text(
                    _snapshot.pet.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                ),
                const SizedBox(width: 12),
                GestureDetector(
                  onTap: () => _selectTab(PocketPetTab.settings),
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

            // 2. 70% 主角留白舞台（自适应矮屏与大字号，防垂直溢出）
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final stageSize =
                      (constraints.maxHeight * 0.56).clamp(156.0, 244.0);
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
                                expression: _snapshot.expression,
                                stage: _snapshot.pet.stage,
                                fxTrigger: _fxTrigger,
                                size: stageSize,
                                onTap: () => _dispatch(
                                  const PetTapAction(),
                                  whisper: '糯米蹭了蹭你 · 心情 +6',
                                ),
                                onComboTap: () => _showWhisper('糯米很开心 · 咕噜连击'),
                              ),

                              // 按需浮现的微事件拾取与紧急照料胶囊（常态饱满时完全隐身）
                              if (hasContextualChips) ...[
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  alignment: WrapAlignment.center,
                                  children: [
                                    if (_snapshot.events.coinDrop > 0)
                                      ActionChip(
                                        backgroundColor:
                                            DirectionATokens.warmAmberSoft,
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
                                        backgroundColor: Colors.white
                                            .withValues(alpha: 0.85),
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
                                    if (needsQuickFeed)
                                      ActionChip(
                                        backgroundColor: Colors.white
                                            .withValues(alpha: 0.88),
                                        side: const BorderSide(
                                          color: DirectionATokens.subtleLine,
                                        ),
                                        label: const Text(
                                          '喂一顿正餐',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: DirectionATokens.graphiteInk,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                        onPressed: () => _handleCareAction(
                                          const FeedAction(),
                                        ),
                                      ),
                                    if (needsQuickMedicine)
                                      ActionChip(
                                        backgroundColor:
                                            DirectionATokens.warmAmberSoft,
                                        side: BorderSide(
                                          color: DirectionATokens.warmAmber
                                              .withValues(alpha: 0.35),
                                        ),
                                        label: const Text(
                                          '轻声用药恢复',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: DirectionATokens.warmAmber,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        onPressed: () => _handleCareAction(
                                          const MedicineAction(),
                                        ),
                                      ),
                                  ],
                                ),
                              ],

                              const SizedBox(height: 14),
                              GestureDetector(
                                onTap: () => _selectTab(PocketPetTab.care),
                                child: Column(
                                  children: [
                                    Text(
                                      _statusHeadline(),
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w500,
                                        color: DirectionATokens.graphiteInk,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      'LV.${_snapshot.pet.level.toString().padLeft(2, '0')}  ·  饱食 ${_snapshot.stats.hunger}  ·  清洁 ${_snapshot.stats.hygiene}',
                                      textAlign: TextAlign.center,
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
                    ),
                  );
                },
              ),
            ),

            // 3. 按需浮现的克制毛玻璃决策预览条（无待办时完全隐去）
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 280),
              child: topDecision == null
                  ? const SizedBox.shrink()
                  : Padding(
                      key: ValueKey(topDecision.decisionId),
                      padding: const EdgeInsets.only(bottom: 6),
                      child: GestureDetector(
                        onTap: () => _selectTab(PocketPetTab.inbox),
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
                                                        DecisionRiskLevel
                                                            .high ||
                                                    topDecision.riskLevel ==
                                                        DecisionRiskLevel
                                                            .critical
                                                ? DirectionATokens.dangerCrimson
                                                : DirectionATokens.warmAmber,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                        const SizedBox(width: 7),
                                        Expanded(
                                          child: Text(
                                            '${topDecision.source} · 需要你拍板',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w500,
                                              color:
                                                  DirectionATokens.mutedStone,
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
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasHighRiskDecision = _snapshot.pendingDecisions.any(
      (d) =>
          d.riskLevel == DecisionRiskLevel.high ||
          d.riskLevel == DecisionRiskLevel.critical,
    );
    final careNeedsAttention = _snapshot.stats.isSick ||
        _snapshot.stats.hunger <= 35 ||
        _snapshot.stats.hygiene <= 35 ||
        _snapshot.events.poopCount > 0;
    final showWhisper = _whisperBanner != null || _visibleHapticPulse != null;

    return Scaffold(
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: DirectionATokens.livingRoomGradient,
        ),
        child: Stack(
          children: [
            // 四大一级 Tab 视图（保留各页滚动位置与局部状态）
            IndexedStack(
              index: _currentTab.index,
              children: [
                _buildLivingRoomTab(context),
                CareDrawerSheet(
                  embedded: true,
                  snapshot: _snapshot,
                  onAction: _handleCareAction,
                  onBuyItem: _handleBuyItem,
                  onFastForwardHours: _handleFastForward,
                ),
                DecisionInboxSheet(
                  embedded: true,
                  pendingDecisions: _snapshot.pendingDecisions,
                  history: _history,
                  onResolve: _handleResolveDecision,
                  onInjectDemo: _handleInjectDemoDecision,
                ),
                DeviceSyncSheet(
                  embedded: true,
                  snapshot: _snapshot,
                  iosLiveActivityEnabled: _iosLiveActivityEnabled,
                  hapticsEnabled: _hapticsEnabled,
                  capabilities: _capabilities,
                  notificationPreferences: _notificationPrefs,
                  notificationPermission: _notificationPermission,
                  scheduledNotifications: _scheduledNotifications,
                  onUpdateNotificationPreferences:
                      _handleUpdateNotificationPreferences,
                  onRequestNotificationPermission:
                      _handleRequestNotificationPermission,
                  onSendTestNotification: _handleSendTestNotification,
                  onUpdateCalibration: _handleUpdateCalibration,
                  onToggleIosLiveActivity: _handleToggleIosLiveActivity,
                  onToggleHaptics: _handleToggleHaptics,
                  onToggleMacBridge: _handleToggleMacBridge,
                  onToggleSilentSubtitle: _handleToggleSilentSubtitle,
                  onRenamePet: _handleRenamePet,
                  onFastForwardHours: _handleFastForward,
                  onInjectDemoDecision: _handleInjectDemoDecision,
                  onExportRearScreen: (cal, {required preferShizuku}) =>
                      _repository.exportRearScreenPackage(
                    cal,
                    preferShizuku: preferShizuku,
                  ),
                ),
              ],
            ),

            // 全局轻声反馈 / 线性马达触觉波形微胶囊（跨所有 Tab 统一展示，交互完自动隐退）
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: IgnorePointer(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: AnimatedOpacity(
                        opacity: showWhisper ? 1 : 0,
                        duration: const Duration(milliseconds: 220),
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 30),
                          margin: const EdgeInsets.only(top: 12),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.88),
                            borderRadius: BorderRadius.circular(99),
                            boxShadow: DirectionATokens.softCardShadow,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_visibleHapticPulse != null) ...[
                                _HapticWaveformDots(
                                  timelineMs:
                                      _visibleHapticPulse!.pattern.timelineMs,
                                ),
                                const SizedBox(width: 8),
                              ],
                              Flexible(
                                child: Text(
                                  _whisperBanner ??
                                      (_visibleHapticPulse != null
                                          ? '触觉 · ${_visibleHapticPulse!.pattern.label}'
                                          : ''),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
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
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // 底部对称悬浮 Tab 栏（客厅 · 照料 · 语音胶囊 · 信箱 · 设备）
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                  child: FloatingTabDock(
                    currentTab: _currentTab,
                    onSelectTab: _selectTab,
                    onVoiceTap: _openVoiceOverlay,
                    pendingDecisionCount: _snapshot.pendingDecisions.length,
                    hasHighRiskDecision: hasHighRiskDecision,
                    careNeedsAttention: careNeedsAttention,
                    deviceConnected: _snapshot.agentBridge.connected,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// 极简触觉波形脉冲微标（按真实毫秒脉冲长度比例渲染 1~4 根细竖线）
class _HapticWaveformDots extends StatelessWidget {
  const _HapticWaveformDots({required this.timelineMs});

  final List<int> timelineMs;

  @override
  Widget build(BuildContext context) {
    final pulses = <int>[];
    for (var i = 0; i < timelineMs.length; i += 2) {
      pulses.add(timelineMs[i]);
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: pulses.map((ms) {
        final h = (5.0 + (ms / 28.0) * 8.0).clamp(5.0, 13.0);
        return Container(
          width: 2.4,
          height: h,
          margin: const EdgeInsets.symmetric(horizontal: 1.3),
          decoration: BoxDecoration(
            color: DirectionATokens.warmAmber,
            borderRadius: BorderRadius.circular(2),
          ),
        );
      }).toList(),
    );
  }
}
