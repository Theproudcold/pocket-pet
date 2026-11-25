import 'dart:async';

import 'package:flutter/material.dart';

import 'engine/pet_engine.dart';
import 'engine/promotion_events.dart';
import 'protocol/growth_catalog.dart';
import 'protocol/models.dart';
import 'screens/decision_inbox_sheet.dart';
import 'screens/device_sync_sheet.dart';
import 'screens/growth_archive_sheet.dart';
import 'screens/shop_sheet.dart';
import 'services/haptic_director.dart';
import 'services/mac_bridge_client.dart';
import 'services/native_bridge.dart';
import 'services/notification_coordinator.dart';
import 'services/notification_models.dart';
import 'services/notification_planner.dart';
import 'storage/pet_repository.dart';
import 'theme/direction_a_theme.dart';
import 'widgets/combo_badge_overlay.dart';
import 'widgets/floating_tab_dock.dart';
import 'widgets/frosted_surface.dart';
import 'widgets/living_room_care_bar.dart';
import 'widgets/living_room_level_strip.dart';
import 'widgets/pet_stage_view.dart';
import 'widgets/promotion_ceremony_overlay.dart';
import 'widgets/voice_overlay_sheet.dart';
import 'widgets/whisper_toast.dart';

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

// 主屏客厅视图：70% 瓷白留白 + 磨砂微立体主角 + 底部即时照料栏 + 按需浮现决策预览
class LivingRoomScreen extends StatefulWidget {
  const LivingRoomScreen({super.key});

  @override
  State<LivingRoomScreen> createState() => _LivingRoomScreenState();
}

class _LivingRoomScreenState extends State<LivingRoomScreen>
    with WidgetsBindingObserver {
  final PetRepository _repository = PetRepository();
  late final NotificationCoordinator _notificationCoordinator;
  late final MacBridgeClient _bridgeClient;
  MacBridgeConfig? _bridgeConfig;
  MacBridgeConnectionState _bridgeConnectionState =
      MacBridgeConnectionState.disconnected;
  String? _bridgeError;
  NotificationPreferences _notificationPrefs = const NotificationPreferences();
  NotificationPermissionStatus _notificationPermission =
      NotificationPermissionStatus.unsupported;
  List<ScheduledNotificationItem> _scheduledNotifications = const [];
  bool _notificationBaselineReady = false;
  bool _autoPermissionPrompted = false;
  NativeDeviceCapabilities _capabilities = NativeDeviceCapabilities.fallbackWeb;
  late PocketPetSnapshot _snapshot;
  final List<DecisionHistoryEntry> _history = [];
  PocketPetTab _currentTab = PocketPetTab.livingRoom;
  bool _iosLiveActivityEnabled = true;
  bool _hapticsEnabled = true;
  String? _whisperBanner;
  int _whisperRevision = 0;
  Timer? _whisperTimer;
  Timer? _hapticBadgeTimer;
  Timer? _tapPersistTimer;
  HapticPulseEvent? _visibleHapticPulse;
  int _fxSeq = 0;
  PetFxTrigger? _fxTrigger;
  PetPromotionEvent? _ceremony;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HapticDirector.instance.lastPulse.removeListener(_onHapticPulse);
    NativeBridge.instance.setNotificationTapHandler(null);
    unawaited(_bridgeClient.dispose());
    _whisperTimer?.cancel();
    _hapticBadgeTimer?.cancel();
    // 退出前把尚未合并落盘的连击收益立即写入，避免丢最后一轮互动
    _flushTapPersist();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 进入后台前先合并落盘本轮连击收益，再在恢复前台时合并背屏离线队列
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _flushTapPersist();
    }
    // 每次从后台或息屏恢复前台时，自动合并小米背屏离线期间写入的动作队列并推进离线结算
    if (state == AppLifecycleState.resumed) {
      unawaited(_hydrateFromStorage());
    }
  }

  void _onHapticPulse() {
    final pulse = HapticDirector.instance.lastPulse.value;
    if (pulse == null || !mounted) return;
    _hapticBadgeTimer?.cancel();
    setState(() {
      _visibleHapticPulse = pulse;
      _whisperRevision++;
    });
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

  /// 对比前后档案，跨阶段或跨阶位时入队一次晋升演出（App 恢复 / 离线挂机 / 背屏回流同样生效）
  void _maybeDetectPromotion(PocketPetSnapshot next) {
    final event = detectPetPromotion(_snapshot.pet, next.pet);
    if (event != null) {
      _ceremony = event;
    }
  }

  /// 从主屏等级胶囊打开成长与窑变档案
  Future<void> _openGrowthArchive() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => GrowthArchiveSheet(
          snapshot: _snapshot,
          onEquipAccessories: (head, face, neck) {
            _dispatch(
              EquipAccessoriesAction(head: head, face: face, neck: neck),
            );
            setSheetState(() {});
          },
          onSwitchEvolutionPath: (path) {
            if (_snapshot.pet.ascensionTier < 2) {
              _showWhisper('LV.20 器灵后才可窑变重塑');
              return;
            }
            _dispatch(
              SwitchEvolutionPathAction(path),
              whisper: '已完成窑变重塑 · ${GrowthCatalog.pathName(path)}',
            );
            setSheetState(() {});
          },
          onReplayCeremony: () {
            Navigator.of(sheetContext).pop();
            setState(() => _ceremony = buildReplayPromotion(_snapshot.pet));
          },
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HapticDirector.instance.enabled = _hapticsEnabled;
    HapticDirector.instance.lastPulse.addListener(_onHapticPulse);
    _notificationCoordinator = NotificationCoordinator();
    _bridgeClient = MacBridgeClient(
      onEvent: _handleMacBridgeEvent,
      onConnectionChanged: _handleMacBridgeConnectionChanged,
    );
    NativeBridge.instance.setNotificationTapHandler(_handleNotificationRoute);
    NativeBridge.instance.setRearActionHandler((actionType) {
      unawaited(_hydrateFromStorage(liveRearActionType: actionType));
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
      pendingDecisions: [_createDemoDecision('high_diff', now)],
    );
    return withDemo.copyWith(expression: deriveExpression(withDemo));
  }

  Future<void> _hydrateFromStorage({String? liveRearActionType}) async {
    final caps = await NativeBridge.instance.getDeviceCapabilities();
    final hydrated = await _repository.hydrate(
      DateTime.now().millisecondsSinceEpoch,
      fallbackBuilder: _buildDefaultSnapshot,
    );
    final prefs = await _repository.loadNotificationPreferences();
    final bridgeCfg = await _repository.loadMacBridgeConfig();
    final permission = await _notificationCoordinator.refreshPermissionStatus();
    final initialRoute = await NativeBridge.instance
        .consumeInitialNotificationRoute();
    if (!mounted) return;
    setState(() {
      _capabilities = caps;
      // 冷启动 / 回前台与背屏动作合并后，跨阶段变化需补播晋升演出
      _maybeDetectPromotion(hydrated.snapshot);
      _snapshot = hydrated.snapshot;
      _history
        ..clear()
        ..addAll(hydrated.history);
      _notificationPrefs = prefs;
      _notificationPermission = permission;
      _bridgeConfig = bridgeCfg;
      if (hydrated.mergedRearActionCount > 0 || liveRearActionType != null) {
        final (fxKind, caption) = switch (liveRearActionType) {
          'feed' => (PetFxKind.feed, '背屏喂食 +30'),
          'clean' => (PetFxKind.clean, '背屏清洁'),
          'medicine' => (PetFxKind.heal, '背屏用药 +40'),
          'collect_coins' => (PetFxKind.coinReward, '背屏金币入袋'),
          'resolve_decision' => (PetFxKind.coinReward, '背屏已拍板'),
          _ => (PetFxKind.tap, '背屏互动 +3 EXP'),
        };
        _emitFx(fxKind, caption: caption);
      }
    });
    if (bridgeCfg != null && bridgeCfg.isConfigured) {
      unawaited(
        NativeBridge.instance.saveBridgeCredentials(
          baseUrl: bridgeCfg.normalizedBaseUrl,
          bearerToken: bridgeCfg.bearerToken,
        ),
      );
      if (bridgeCfg.enabled &&
          _bridgeConnectionState == MacBridgeConnectionState.disconnected) {
        unawaited(_bridgeClient.connect(bridgeCfg));
      }
    }
    // 背屏离线拍板回流后幂等补发给 Mac 桥接，防止网络抖动丢回执
    for (final resolution in hydrated.resolvedRearDecisions) {
      unawaited(_bridgeClient.sendDecisionResolution(resolution));
    }
    // 冷启动 / 回前台只重排计划，不追发存量待办，避免一打开 App 就弹窗
    await _syncNotifications(emitNewDecisionAlerts: false);
    if (initialRoute != null && initialRoute.isNotEmpty) {
      _handleNotificationRoute(initialRoute);
    }
    // 首次进入且尚未询问过系统通知权限时，主动弹出系统授权框
    if (!_autoPermissionPrompted &&
        prefs.enabled &&
        permission == NotificationPermissionStatus.notDetermined) {
      _autoPermissionPrompted = true;
      await _handleRequestNotificationPermission(silentIfDismissed: true);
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
    final turningOn = !_notificationPrefs.enabled && prefs.enabled;
    setState(() => _notificationPrefs = prefs);
    unawaited(_repository.saveNotificationPreferences(prefs));
    // 偏好变更只重排计划并清理失效通知，不追发存量待办
    unawaited(_syncNotifications(emitNewDecisionAlerts: false));
    // 用户重新开启总开关时若尚未获系统授权，主动拉起权限申请
    if (turningOn &&
        (_notificationPermission ==
                NotificationPermissionStatus.notDetermined ||
            _notificationPermission == NotificationPermissionStatus.denied)) {
      unawaited(_handleRequestNotificationPermission());
    }
  }

  Future<void> _handleRequestNotificationPermission({
    bool silentIfDismissed = false,
  }) async {
    final before = _notificationPermission;
    final status = await _notificationCoordinator.requestPermission();
    if (!mounted) return;
    setState(() => _notificationPermission = status);
    if (status == NotificationPermissionStatus.granted) {
      _showWhisper('系统通知权限已开启');
    } else if (!silentIfDismissed) {
      _showWhisper(
        before == NotificationPermissionStatus.denied
            ? '请在系统通知设置中允许 Pocket Pet 发送通知'
            : '未获得通知权限，可在设置中随时开启',
      );
    }
    await _syncNotifications(emitNewDecisionAlerts: false);
  }

  Future<bool> _handleSendTestNotification() async {
    final outcome = await _notificationCoordinator
        .sendTestNotificationWithPermissionCheck(_snapshot.pet.name);
    if (!mounted) return outcome.delivered;
    setState(() => _notificationPermission = outcome.permission);
    if (outcome.delivered) {
      _showWhisper('测试通知已发送，请查看通知栏');
    } else if (outcome.permission == NotificationPermissionStatus.denied ||
        outcome.permission == NotificationPermissionStatus.notDetermined) {
      _showWhisper('未开启系统通知权限，请在弹窗或系统设置中允许通知');
    } else {
      _showWhisper('测试通知未送达，请先开启系统通知权限');
    }
    return outcome.delivered;
  }

  /// 系统通知与扫码 Deep Link 路由：支持 pocketpet://pair 一键配对与 Tab 跳转
  void _handleNotificationRoute(String route) {
    // 处理完立即清空原生暂存路由，避免「即时回传 + 冷启动消费」重复投递
    unawaited(NativeBridge.instance.consumeInitialNotificationRoute());
    if (!mounted) return;

    if (route.startsWith('pocketpet://pair')) {
      final parsed = MacBridgeConfig.tryParsePairingInput(route);
      if (parsed != null) {
        _showWhisper('正在配对并连接 Mac 协同桥接…');
        unawaited(_handleSaveMacBridgeConfig(parsed));
      } else {
        _showWhisper('配对链接格式无效，请重新扫码');
      }
      return;
    }

    final target = NotificationPlanner.parseNotificationRoute(route);
    if (target == null) return;

    // 温和照料提醒统一落地客厅：回到主角舞台即可直接喂食 / 清洁 / 用药
    final tab = switch (target.kind) {
      NotificationRouteKind.inbox => PocketPetTab.inbox,
      NotificationRouteKind.care => PocketPetTab.livingRoom,
      NotificationRouteKind.livingRoom => PocketPetTab.livingRoom,
    };
    if (_currentTab != tab) {
      setState(() => _currentTab = tab);
    }
    final petName = _snapshot.pet.name;
    final hint = switch (target.kind) {
      NotificationRouteKind.inbox =>
        target.decisionId == null ? '已回到决策信箱' : '已为你定位到待拍板决策',
      NotificationRouteKind.care => '已回到客厅，看看$petName吧',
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
      commandPreview:
          'git push origin main && pnpm --filter @pocket-pet/rearscreen build',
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
    setState(() {
      _whisperBanner = text;
      _whisperRevision++;
    });
    _whisperTimer = Timer(const Duration(milliseconds: 2200), () {
      if (mounted && _whisperBanner == text) {
        setState(() => _whisperBanner = null);
      }
    });
  }

  void _dispatch(
    PetAction action, {
    String? whisper,
    bool emitTapFx = false,
    bool persist = true,
  }) {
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
      _maybeDetectPromotion(next);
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
    if (persist) {
      _persistSnapshot();
    } else {
      _scheduleTapPersist();
    }
  }

  /// 连击结算回调：前 3 击与里程碑逐次结算 pet_tap，落盘统一合并延迟
  void _handlePetTapSettled(int comboCount) {
    // 单次轻点不算「连击」，仅在 ×2 起携带 comboCount，避免把历史最高连击记成 1
    final countedCombo =
        comboCount >= kComboBadgeMinCount ? comboCount : null;
    // 先记录派发前的历史纪录，用于判断本次是否为「刷新纪录的里程碑」
    final prevMaxCombo = _snapshot.pet.maxTapCombo;
    final bonusCoins = countedCombo != null && countedCombo > prevMaxCombo
        ? (tapComboMilestoneCoins[countedCombo] ?? 0)
        : 0;
    _dispatch(
      PetTapAction(comboCount: countedCombo),
      whisper: switch (comboCount) {
        1 => '糯米蹭了蹭你 · 心情 +6',
        _ when bonusCoins > 0 => '连击 ×$comboCount · 金币 +$bonusCoins',
        _ => null,
      },
      persist: false,
    );
    if (bonusCoins > 0) {
      // 克制的暖琥珀金币飘字，与庆祝动效分层，不叠加新色块
      _emitFx(PetFxKind.coinReward, caption: '+$bonusCoins 金币');
    }
  }

  /// 一轮连击结束：仅在刷新历史最高纪录且尚未结算时补一次 pet_tap，落盘纪录
  void _handleComboEnd(int finalCount) {
    if (finalCount < kComboBadgeMinCount) return;
    if (finalCount <= _snapshot.pet.maxTapCombo) return;
    _dispatch(
      PetTapAction(comboCount: finalCount),
      whisper: '连击新纪录 ×$finalCount',
    );
  }

  /// 高频连点期间合并落盘：停手约 450ms 后统一持久化，避免每击写盘与通知重排
  void _scheduleTapPersist() {
    _tapPersistTimer?.cancel();
    _tapPersistTimer = Timer(const Duration(milliseconds: 450), () {
      _tapPersistTimer = null;
      _persistSnapshot();
    });
  }

  /// 立即冲刷尚未合并落盘的连击收益（切 Tab、退后台、退出页面时调用）
  void _flushTapPersist() {
    if (_tapPersistTimer == null) return;
    _tapPersistTimer!.cancel();
    _tapPersistTimer = null;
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
      final next = applyAction(
        _snapshot,
        ResolveDecisionAction(resolution),
        DateTime.now().millisecondsSinceEpoch,
      );
      _maybeDetectPromotion(next);
      _snapshot = next;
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
    unawaited(_bridgeClient.sendDecisionResolution(resolution));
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
      final next = settleState(
        _snapshot,
        _snapshot.events.lastTickAt + hours * 3600000,
      );
      // 离线挂机补播：日程完成或跨过门槛时同样弹出晋升演出
      _maybeDetectPromotion(next);
      _snapshot = next;
    });
    _showWhisper('已按时间戳结算离线 $hours 小时');
    _persistSnapshot();
  }

  void _selectTab(PocketPetTab tab) {
    if (_currentTab == tab) return;
    // 离开当前 Tab 前把连击收益合并落盘，连击会话由 PetStageView 自动复位
    _flushTapPersist();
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
      FeedAction() =>
        _snapshot.inventory.food > 0 ? '喂食完成 · 饱食 +30' : '食物用完了，去商场补货吧',
      SnackAction() =>
        _snapshot.inventory.snack > 0 ? '吃下小零食 · 心情 +15' : '零食已经吃光了，去商场补货吧',
      CleanAction() => '已经焕然一新',
      MedicineAction() =>
        _snapshot.inventory.medicine > 0 ? '服药休息中 · 健康 +40' : '药剂用完了，去商场补货吧',
      StartActivityAction(label: final label) => label ?? '日程已开始',
      CancelActivityAction() => '已提前召回糯米',
      _ => null,
    };
    _dispatch(action, whisper: msg);
  }

  /// 客厅照料栏入口：补给耗尽时不死灰静默，轻声提示后顺滑切到商场补货
  void _handleLivingRoomCare(PetAction action) {
    final (outOfStock, restockHint) = switch (action) {
      FeedAction() => (_snapshot.inventory.food <= 0, '温热主食已用完，去商场补货'),
      SnackAction() => (_snapshot.inventory.snack <= 0, '琥珀小零食吃光了，去商场补货'),
      MedicineAction() => (_snapshot.inventory.medicine <= 0, '恢复药剂已用完，去商场补货'),
      _ => (false, ''),
    };
    if (outOfStock) {
      _showWhisper(restockHint);
      _selectTab(PocketPetTab.shop);
      return;
    }
    _handleCareAction(action);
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

  void _handleMacBridgeConnectionChanged(
    MacBridgeConnectionState state,
    String? error,
  ) {
    if (!mounted) return;
    setState(() {
      _bridgeConnectionState = state;
      _bridgeError = error;
      if (_bridgeConfig != null && _bridgeConfig!.isConfigured) {
        final connected = state == MacBridgeConnectionState.connected;
        final next = _snapshot.copyWith(
          agentBridge: AgentBridgeStatus(
            connected: connected,
            activeCount: connected ? _snapshot.agentBridge.activeCount : 0,
            currentTaskSummary: connected
                ? _snapshot.agentBridge.currentTaskSummary
                : null,
            earnedCoinsThisSession:
                _snapshot.agentBridge.earnedCoinsThisSession,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        _snapshot = next.copyWith(expression: deriveExpression(next));
      }
    });
    if (state == MacBridgeConnectionState.connected) {
      _showWhisper('已连线 Mac 协同桥接');
    }
    _persistSnapshot();
  }

  void _handleMacBridgeEvent(MacBridgeEvent event) {
    if (!mounted) return;
    switch (event) {
      case MacBridgeStateSyncedEvent():
        setState(() {
          if (_bridgeConfig != null) {
            _bridgeConfig = _bridgeConfig!.copyWith(
              sttProvider: event.sttProvider,
            );
          }
          final next = _snapshot.copyWith(
            agentBridge: event.agentBridge,
            pendingDecisions: event.pendingDecisions,
            voice: VoiceState(
              status: event.voice.status,
              route: event.voice.route,
              silentSubtitleOnly: event.silentSubtitleOnly,
              transcript: event.voice.transcript,
              replyText: event.voice.replyText,
              updatedAt: event.voice.updatedAt,
            ),
          );
          _snapshot = next.copyWith(expression: deriveExpression(next));
        });
        _persistSnapshot();

      case MacBridgeDecisionCreatedEvent(decision: final decision):
        setState(() {
          final existing = _snapshot.pendingDecisions
              .where((d) => d.decisionId != decision.decisionId)
              .toList();
          final next = _snapshot.copyWith(
            pendingDecisions: [decision, ...existing],
          );
          _snapshot = next.copyWith(expression: deriveExpression(next));
        });
        HapticDirector.instance.play(
          decision.riskLevel == DecisionRiskLevel.high ||
                  decision.riskLevel == DecisionRiskLevel.critical
              ? PetHapticPattern.holdTickStrong
              : PetHapticPattern.petTap,
        );
        _showWhisper('收到 ${decision.source} 待拍板：${decision.title}');
        _persistSnapshot();

      case MacBridgeDecisionResolvedEvent(
        decision: final decision,
        resolution: final resolution,
        deferredForMainScreen: final deferredForMainScreen,
      ):
        if (deferredForMainScreen) {
          _showWhisper('背屏已将「${decision.title}」转回主屏审阅');
          return;
        }
        final stillPending = _snapshot.pendingDecisions.any(
          (d) => d.decisionId == resolution.decisionId,
        );
        if (!stillPending) return;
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
          final next = applyAction(
            _snapshot,
            ResolveDecisionAction(resolution),
            DateTime.now().millisecondsSinceEpoch,
          );
          _maybeDetectPromotion(next);
          _snapshot = next;
          _history.insert(0, entry);
        });
        unawaited(_repository.appendDecisionHistory(entry));
        _persistSnapshot();

      case MacBridgeDecisionExpiredEvent(decisionId: final id):
        setState(() {
          final next = _snapshot.copyWith(
            pendingDecisions: _snapshot.pendingDecisions
                .where((d) => d.decisionId != id)
                .toList(),
          );
          _snapshot = next.copyWith(expression: deriveExpression(next));
        });
        _persistSnapshot();

      case MacBridgeAgentStatusEvent(agentBridge: final status):
        setState(() {
          final next = _snapshot.copyWith(agentBridge: status);
          _snapshot = next.copyWith(expression: deriveExpression(next));
        });
        _persistSnapshot();

      case MacBridgeVoiceStateEvent(voice: final voice, intent: final intent):
        setState(() {
          final next = _snapshot.copyWith(voice: voice);
          _snapshot = next.copyWith(expression: deriveExpression(next));
        });
        if (intent != null && intent.intent == 'pet') {
          _applyPetVoiceAction(intent.action, replyText: intent.replyText);
        } else {
          _persistSnapshot();
        }
    }
  }

  void _applyPetVoiceAction(String action, {String? replyText}) {
    switch (action) {
      case 'feed':
        _dispatch(const FeedAction(), whisper: replyText ?? '口头照料：已喂食正餐');
      case 'snack':
        _dispatch(const SnackAction(), whisper: replyText ?? '口头照料：已递上小零食');
      case 'clean':
        _dispatch(const CleanAction(), whisper: replyText ?? '口头照料：客厅已清理');
      case 'medicine':
        _dispatch(const MedicineAction(), whisper: replyText ?? '口头照料：已轻声服药');
      case 'work':
        _dispatch(
          const StartActivityAction(
            activityType: PetActivityType.working,
            label: '咖啡馆安静打工中',
            durationHours: 2,
          ),
          whisper: replyText ?? '口头日程：开始 2 小时打工',
        );
      case 'study':
        _dispatch(
          const StartActivityAction(
            activityType: PetActivityType.studying,
            label: '窗边安静学习中',
            durationHours: 2,
          ),
          whisper: replyText ?? '口头日程：开始 2 小时学习',
        );
      case 'travel':
        _dispatch(
          const StartActivityAction(
            activityType: PetActivityType.traveling,
            label: '轻装出门小旅行',
            durationHours: 3,
          ),
          whisper: replyText ?? '口头日程：开始小旅行',
        );
      default:
        if (replyText != null && replyText.isNotEmpty) {
          _showWhisper(replyText);
        }
        _persistSnapshot();
    }
  }

  Future<void> _handleSaveMacBridgeConfig(MacBridgeConfig config) async {
    setState(() => _bridgeConfig = config);
    await _repository.saveMacBridgeConfig(config);
    await NativeBridge.instance.saveBridgeCredentials(
      baseUrl: config.normalizedBaseUrl,
      bearerToken: config.bearerToken,
    );
    await _bridgeClient.connect(config);
  }

  Future<void> _handleDisconnectMacBridge() async {
    await _bridgeClient.disconnect();
    await _repository.saveMacBridgeConfig(null);
    await NativeBridge.instance.saveBridgeCredentials(
      baseUrl: '',
      bearerToken: '',
    );
    if (!mounted) return;
    setState(() {
      _bridgeConfig = null;
      _bridgeError = null;
      final next = _snapshot.copyWith(
        agentBridge: AgentBridgeStatus(
          connected: false,
          activeCount: 0,
          earnedCoinsThisSession: _snapshot.agentBridge.earnedCoinsThisSession,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      _snapshot = next.copyWith(expression: deriveExpression(next));
    });
    _showWhisper('已解除 Mac 桥接配对');
    _persistSnapshot();
  }

  void _handleSwitchSttProvider(String provider) {
    final normalized = provider == 'mlx_whisper' ? 'mlx_whisper' : 'cloud';
    final nextCfg =
        (_bridgeConfig ??
                const MacBridgeConfig(
                  baseUrl: '',
                  bearerToken: '',
                  enabled: false,
                ))
            .copyWith(sttProvider: normalized);
    setState(() => _bridgeConfig = nextCfg);
    unawaited(_repository.saveMacBridgeConfig(nextCfg));
    unawaited(_bridgeClient.updateVoiceConfig(sttProvider: normalized));
    _showWhisper(
      normalized == 'mlx_whisper'
          ? '已切换为 Mac 本地 mlx-whisper 离线转写'
          : '已切换为云端 Whisper API 转写',
    );
  }

  Future<VoiceIntentOutcome> _handleSubmitVoiceUtterance(String text) async {
    final connected =
        _bridgeConnectionState == MacBridgeConnectionState.connected;
    final outcome = await _bridgeClient.submitVoiceText(
      text: text,
      pendingDecisions: _snapshot.pendingDecisions,
      petName: _snapshot.pet.name,
      route: connected ? 'mac_mic' : 'phone_mic',
    );
    if (!mounted) return outcome;

    setState(() {
      final next = _snapshot.copyWith(
        voice: VoiceState(
          status: 'idle',
          route: connected ? 'mac_mic' : 'phone_mic',
          silentSubtitleOnly: _snapshot.voice.silentSubtitleOnly,
          transcript: outcome.transcript,
          replyText: outcome.replyText,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      _snapshot = next.copyWith(expression: deriveExpression(next));
    });

    if (outcome.intent == 'pet') {
      _applyPetVoiceAction(outcome.action, replyText: outcome.replyText);
    } else if (outcome.intent == 'decision' && !outcome.handledRemotely) {
      // 离线本地规则命中低/中风险审批或方案选择时，直接结算本端待办
      if (outcome.decisionId != null &&
          (outcome.action == 'approve' ||
              outcome.action == 'deny' ||
              outcome.action == 'select')) {
        PendingDecision? target;
        for (final d in _snapshot.pendingDecisions) {
          if (d.decisionId == outcome.decisionId) {
            target = d;
            break;
          }
        }
        if (target != null) {
          final resolvedOutcome = switch (outcome.action) {
            'approve' => 'approved',
            'deny' => 'denied',
            _ => 'selected',
          };
          _handleResolveDecision(
            target,
            DecisionResolution(
              decisionId: target.decisionId,
              outcome: resolvedOutcome,
              selectedOptionId: outcome.optionId,
              voiceNote: outcome.note ?? outcome.transcript,
              resolvedFrom: 'mobile_app',
              resolvedAt: DateTime.now().millisecondsSinceEpoch,
            ),
          );
        }
      } else {
        _showWhisper(outcome.replyText);
        _persistSnapshot();
      }
    } else {
      _showWhisper(outcome.replyText);
      _persistSnapshot();
    }
    return outcome;
  }

  void _handleToggleMacBridge() {
    final cfg = _bridgeConfig;
    if (cfg != null && cfg.isConfigured) {
      final enable = !cfg.enabled;
      final updated = cfg.copyWith(enabled: enable);
      setState(() => _bridgeConfig = updated);
      unawaited(_repository.saveMacBridgeConfig(updated));
      if (enable) {
        unawaited(_bridgeClient.connect(updated));
      } else {
        unawaited(_bridgeClient.disconnect());
      }
      return;
    }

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
    unawaited(_bridgeClient.updateVoiceConfig(silentSubtitleOnly: silent));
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
        sttProvider: _bridgeConfig?.sttProvider ?? 'cloud',
        bridgeConnected:
            _bridgeConnectionState == MacBridgeConnectionState.connected,
        onToggleSilentMode: _handleToggleSilentSubtitle,
        onSubmitUtterance: _handleSubmitVoiceUtterance,
        onSimulatedCommand: (kind, spoken) {
          if (kind == 'approve_top' && _snapshot.pendingDecisions.isNotEmpty) {
            final top = _snapshot.pendingDecisions.first;
            _handleResolveDecision(
              top,
              DecisionResolution(
                decisionId: top.decisionId,
                outcome: top.kind == DecisionKind.choice
                    ? 'selected'
                    : 'approved',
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
    if (_snapshot.agentBridge.connected &&
        _snapshot.agentBridge.activeCount > 0) {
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
    // 客厅微事件区只保留金币拾取；喂食 / 清洁 / 用药统一收敛到下方照料栏
    final hasCoinDrop = _snapshot.events.coinDrop > 0;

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
                                expression: _snapshot.expression,
                                stage: _snapshot.pet.stage,
                                evolutionPath: _snapshot.pet.evolutionPath,
                                ascensionTier: _snapshot.pet.ascensionTier,
                                accessories: _snapshot.pet.accessories,
                                fxTrigger: _fxTrigger,
                                size: stageSize,
                                isActive:
                                    _currentTab == PocketPetTab.livingRoom,
                                onTapSettled: _handlePetTapSettled,
                                onComboMilestone: (count) {
                                  // 满格与后续每 50 击里程碑给一次轻声提示
                                  if (count >= 99 && count % 50 == 0) {
                                    _showWhisper('糯米满格心动 ×$count');
                                  }
                                },
                                onComboEnd: _handleComboEnd,
                              ),

                              // 微事件区仅保留金币拾取胶囊（常态无事件时完全隐身）
                              if (hasCoinDrop) ...[
                                const SizedBox(height: 8),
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
                              ],

                              const SizedBox(height: 14),
                              // 状态文案保持干净静态，直接照料请使用底部照料栏
                              Text(
                                _statusHeadline(),
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  color: DirectionATokens.graphiteInk,
                                ),
                              ),
                              const SizedBox(height: 8),
                              // 客厅等级条（成长胶囊卡）直达成长与窑变档案
                              LivingRoomLevelStrip(
                                key: const ValueKey('growth_level_capsule'),
                                level: _snapshot.pet.level,
                                exp: _snapshot.pet.exp,
                                stage: _snapshot.pet.stage,
                                evolutionPath: _snapshot.pet.evolutionPath,
                                ascensionTier: _snapshot.pet.ascensionTier,
                                onTap: _openGrowthArchive,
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

            // 3. 客厅即时照料栏（单行低权重磨砂胶囊，原地触发喂食 / 零食 / 清洁 / 用药）
            LivingRoomCareBar(
              stats: _snapshot.stats,
              inventory: _snapshot.inventory,
              poopCount: _snapshot.events.poopCount,
              onAction: _handleLivingRoomCare,
            ),
            const SizedBox(height: 6),

            // 4. 按需浮现的克制毛玻璃决策预览条（无待办时完全隐去）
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
                                            color:
                                                topDecision.riskLevel ==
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
    // 商场轻提示只在「金币够补紧缺补给」时出现，客厅的照料状态不再挂在商场 Tab 上
    final shopNeedsRestock =
        (_snapshot.inventory.food == 0 && _snapshot.pet.coins >= 25) ||
        (_snapshot.stats.isSick &&
            _snapshot.inventory.medicine == 0 &&
            _snapshot.pet.coins >= 45);
    final showWhisper = _whisperBanner != null || _visibleHapticPulse != null;
    final whisperMessage =
        _whisperBanner ??
        (_visibleHapticPulse != null
            ? '触觉 · ${_visibleHapticPulse!.pattern.label}'
            : '');
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final hasLivingRoomDecisionBar =
        _currentTab == PocketPetTab.livingRoom &&
        _snapshot.pendingDecisions.isNotEmpty;
    // 悬浮在底部 Tab 栏正上方；客厅照料栏与待拍板预览条会依次让它平滑上移避让
    final whisperBottomOffset =
        bottomInset +
        (hasLivingRoomDecisionBar
            ? 244.0
            : (_currentTab == PocketPetTab.livingRoom ? 160.0 : 90.0));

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
                ShopSheet(
                  embedded: true,
                  snapshot: _snapshot,
                  onAction: _handleCareAction,
                  onBuyItem: _handleBuyItem,
                  onFastForwardHours: _handleFastForward,
                  onOpenGrowthArchive: _openGrowthArchive,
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
                  macBridgeConfig: _bridgeConfig,
                  macBridgeConnectionState: _bridgeConnectionState,
                  macBridgeError: _bridgeError,
                  onSaveMacBridgeConfig: _handleSaveMacBridgeConfig,
                  onProbeMacBridge: _bridgeClient.probe,
                  onDisconnectMacBridge: _handleDisconnectMacBridge,
                  onSwitchSttProvider: _handleSwitchSttProvider,
                  onToggleSilentSubtitle: _handleToggleSilentSubtitle,
                  onRenamePet: _handleRenamePet,
                  onPetTap: () => _dispatch(
                    const PetTapAction(),
                    whisper: '${_snapshot.pet.name}蹭了蹭你 · 心情 +6',
                  ),
                  petFxTrigger: _fxTrigger,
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

            // 全局轻声反馈 / 线性马达触觉波形微胶囊（位于底部悬浮 Dock 正上方，避免压住顶栏）
            AnimatedPositioned(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              left: 20,
              right: 20,
              bottom: whisperBottomOffset,
              child: IgnorePointer(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: WhisperToast(
                    key: const ValueKey('whisper_toast'),
                    visible: showWhisper,
                    message: whisperMessage,
                    revision: _whisperRevision,
                    hapticTimelineMs: _visibleHapticPulse?.pattern.timelineMs,
                  ),
                ),
              ),
            ),

            // 底部对称悬浮 Tab 栏（客厅 · 商场 · 语音胶囊 · 信箱 · 设置）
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
                    shopNeedsRestock: shopNeedsRestock,
                    deviceConnected: _snapshot.agentBridge.connected,
                  ),
                ),
              ),
            ),

            // 分幕晋升演出：层级最高，确保盖住底部 Dock 与轻语胶囊
            if (_ceremony != null)
              PromotionCeremonyOverlay(
                key: ValueKey(
                  'ceremony_${_ceremony!.headline}_${_ceremony!.isReplay}',
                ),
                event: _ceremony!,
                petName: _snapshot.pet.name,
                onDismiss: () => setState(() => _ceremony = null),
                onOpenArchive: () {
                  setState(() => _ceremony = null);
                  unawaited(_openGrowthArchive());
                },
              ),
          ],
        ),
      ),
    );
  }
}
