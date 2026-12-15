part of 'living_room_screen.dart';

/// 负责宠物状态水合、离线动作结算、防抖落盘、舞台动效反馈与商店/档案/备份操作协调
extension _PetSessionCoordinator on _LivingRoomScreenState {
  Future<void> _loadRivAssetManifest() async {
    final manifest = await PetRivAssetManifest.loadFromBundle();
    if (!mounted) return;
    _updateState(() {
      _rivAssetManifest = manifest;
    });
  }

  PocketPetSnapshot _buildDefaultSnapshot(int now) {
    final initial = createInitialSnapshot(now);
    // 首次开箱内置 1 条贴近真实工作流的演示待拍板；持久化落盘后以真实存档为准
    final demo = createDemoDecision('high_diff', now);
    _demoDecisionIds.add(demo.decisionId);
    final withDemo = initial.copyWith(
      agentBridge: AgentBridgeStatus(
        connected: true,
        activeCount: 1,
        currentTaskSummary: 'Codex · 正在构建发布包',
        earnedCoinsThisSession: 20,
        updatedAt: now,
      ),
      pendingDecisions: [demo],
    );
    return withDemo.copyWith(expression: deriveExpression(withDemo));
  }

  Future<void> _enqueueSession(FutureOr<void> Function() operation) {
    final next = _hydrationQueue.then<void>((_) async {
      if (mounted) await operation();
    });
    _hydrationQueue = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<void> _hydrateFromStorage({
    String? liveRearActionType,
    bool retry = false,
  }) async {
    // 广播与恢复前台可能同时到达，后一次仍需处理新入队的行。
    await _enqueueSession(() async {
      // 读失败后等待用户重试，切回前台或迟到的广播不得自行解除写保护。
      if (!mounted || (_storageFailure != null && !retry)) return;
      try {
        if (_retrySnapshotWrite) {
          await _repository.saveSnapshot(_snapshot, confirmed: List.of(_retryHistory));
          _retryHistory.clear();
          _retrySnapshotWrite = false;
        }
        await _restoreSession(liveRearActionType);
      } on PetStoreFailure catch (error) {
        if (mounted) _updateState(() => _storageFailure = error);
      } on DatabaseException {
        if (mounted) {
          _updateState(
            () => _storageFailure = _retrySnapshotWrite
                ? PetStoreFailure.write
                : PetStoreFailure.read,
          );
        }
      }
    });
  }

  Future<void> _restoreSession(String? liveRearActionType) async {
    // 确认存档可读后再并行读取偏好，避免失败分支触发设备 ID 写入。
    final hydrated = await _repository.hydrate(
      DateTime.now().millisecondsSinceEpoch,
      fallbackBuilder: _buildDefaultSnapshot,
    );
    final capsFuture = NativeBridge.instance.getDeviceCapabilities();
    final prefsFuture = _repository.loadNotificationPreferences();
    final soundPrefsFuture = _repository.loadSoundPreferences();
    final desktopPetPrefsFuture = _repository.loadDesktopPetPreferences();
    final randomActionsFuture = _repository.loadRandomActionsEnabled();
    final bridgeCfgFuture = _repository.loadMacBridgeConfig();
    final aiModelCfgFuture = _repository.loadAiModelConfig();
    final sttCfgFuture = _repository.loadSttConfig();
    final voiceTimelineFuture = _repository.loadVoiceTimeline();
    final permissionFuture = _notificationCoordinator.refreshPermissionStatus();
    final initialRouteFuture =
        NativeBridge.instance.consumeInitialNotificationRoute();
    final deviceIdFuture =
        _repository.loadOrCreateDeviceId(_petSyncPlatformTag);
    final logDirFuture = NativeBridge.instance.getAppLogDirectory();
    final debugLogFuture = _repository.loadDebugLogEnabled();

    // 先为并发读写统一挂接错误处理，密钥迁移或首次设备 ID 落盘失败同样可重试。
    await Future.wait<Object?>([
      capsFuture,
      prefsFuture,
      soundPrefsFuture,
      desktopPetPrefsFuture,
      randomActionsFuture,
      bridgeCfgFuture,
      aiModelCfgFuture,
      sttCfgFuture,
      voiceTimelineFuture,
      permissionFuture,
      initialRouteFuture,
      deviceIdFuture,
      logDirFuture,
      debugLogFuture,
    ]);
    final caps = await capsFuture;
    final prefs = await prefsFuture;
    final soundPrefs = await soundPrefsFuture;
    final desktopPetPrefs = await desktopPetPrefsFuture;
    final randomActionsEnabled = await randomActionsFuture;
    final bridgeCfg = await bridgeCfgFuture;
    final aiModelCfg = await aiModelCfgFuture;
    final sttCfg = await sttCfgFuture;
    final voiceTimeline = await voiceTimelineFuture;
    final permission = await permissionFuture;
    final initialRoute = await initialRouteFuture;
    final deviceId = await deviceIdFuture;
    final nativeLogDir = await logDirFuture;
    final debugLogEnabled = await debugLogFuture;
    final resolvedLogDir =
        nativeLogDir ?? await _repository.resolveFallbackAppLogDirectory();
    if (resolvedLogDir != null) {
      AppLogger.instance.initializeFileSink(directoryPath: resolvedLogDir);
    }
    AppLogger.instance.setDebugEnabled(debugLogEnabled);
    if (!mounted) return;
    _clientDeviceId = deviceId;
    if (!_loggedColdStart) {
      _loggedColdStart = true;
      AppLogger.instance.info(
        'app',
        '状态水合就绪',
        fields: {
          'platform': caps.platform,
          'mergedRearActions': hydrated.mergedRearActionCount,
          'bridgeConfigured': bridgeCfg?.isConfigured ?? false,
          'bandStatus': caps.bandConnectionStatus,
        },
      );
    }
    SoundDirector.instance.updateNotificationPreferences(prefs);
    SoundDirector.instance.updatePreferences(soundPrefs);
    _updateState(() {
      _storageFailure = null;
      _capabilities = caps;
      _debugLogEnabled = debugLogEnabled;
      // 冷启动 / 回前台与背屏动作合并后，跨阶段变化需补播晋升演出
      _maybeDetectPromotion(hydrated.snapshot);
      _snapshot = hydrated.snapshot;
      _history
        ..clear()
        ..addAll(hydrated.history);
      _notificationPrefs = prefs;
      _soundPrefs = soundPrefs;
      _desktopPetPrefs = desktopPetPrefs;
      _petRandomActionsEnabled = randomActionsEnabled;
      _notificationPermission = permission;
      _bridgeConfig = bridgeCfg;
      _aiModelConfig = aiModelCfg;
      _sttConfig = sttCfg;
      _voiceTimeline = voiceTimeline;
      if (hydrated.mergedRearActionCount > 0) {
        final hardwareName =
            hydrated.hasBandResolvedDecision ? '小米手环' : '背屏';
        final (fxKind, caption) = switch (liveRearActionType) {
          'feed' => (PetFxKind.feed, hydrated.rearFeedback ?? '$hardwareName喂食'),
          'clean' => (PetFxKind.clean, '$hardwareName清洁'),
          'medicine' => (PetFxKind.heal, hydrated.rearFeedback ?? '$hardwareName用药'),
          'collect_coins' => (PetFxKind.coinReward, '$hardwareName金币入袋'),
          'resolve_decision' => (PetFxKind.coinReward, '$hardwareName决策已同步'),
          _ => (PetFxKind.tap, hydrated.rearFeedback ?? '$hardwareName互动'),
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
        if (_isDesktopHost &&
            (bridgeCfg.normalizedBaseUrl.contains('127.0.0.1') ||
                bridgeCfg.normalizedBaseUrl.contains('localhost'))) {
          unawaited(_autoBootstrapDesktopBridge(existingCfg: bridgeCfg));
        } else {
          unawaited(_bridgeClient.connect(bridgeCfg));
        }
      }
    } else if (_isDesktopHost) {
      // 桌面版首次打开未手动配对时，零终端命令后台自动检测/拉起本机连接器并建连
      unawaited(_autoBootstrapDesktopBridge());
    }
    if (_isDesktopHost) {
      unawaited(
        NativeBridge.instance.syncDesktopPetNativeConfig(
          followCursor: desktopPetPrefs.followCursor,
          closeWorkbenchToPet: desktopPetPrefs.closeWorkbenchToPet,
          roamingEnabled: desktopPetPrefs.roamingEnabled,
          petAlwaysOnTop: desktopPetPrefs.petAlwaysOnTop,
        ),
      );
      // macOS 双窗口并存宿主：冷启动按用户上次开关状态自动放出独立桌宠，与控制台工作台同时可见
      if (caps.desktopMultiWindowSupported && !_hasBootstrappedDualPet) {
        _hasBootstrappedDualPet = true;
        if (desktopPetPrefs.petWindowVisible) {
          _updateState(() => _desktopPetWindowVisible = true);
          unawaited(
            NativeBridge.instance.setDesktopPetVisible(
              visible: true,
              petScale: desktopPetPrefs.petScale,
              petAlwaysOnTop: desktopPetPrefs.petAlwaysOnTop,
            ),
          );
          _pushDesktopPetOverlayStateNow(force: true);
        }
      } else if (caps.desktopMultiWindowSupported && _desktopPetWindowVisible) {
        _schedulePushDesktopPetOverlayState();
      }
    }
    unawaited(_handleRefreshSttModelStatus());
    _syncLivingRoomAutonomyLoop();
    // 背屏离线拍板回流后幂等补发给 Mac 桥接，防止网络抖动丢回执
    if (bridgeCfg?.enabled == true) unawaited(_deliverRearDecisions());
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
      final careKey = switch (liveRearActionType) {
        'feed' => 'feed',
        'snack' => 'snack',
        'clean' => 'clean',
        'medicine' => 'medicine',
        _ => null,
      };
      final syncSource =
          hydrated.hasBandResolvedDecision ? '小米手环' : '背屏';
      _showWhisper(
        '已同步$syncSource离线互动 ×${hydrated.mergedRearActionCount}',
        tone: WhisperTone.sync,
        targets: [
          LinkageTarget.statusBadge,
          LinkageTarget.levelStrip,
          if (careKey != null) LinkageTarget.careBar,
        ],
        careActionKey: careKey,
      );
    }
  }

  Future<void> _deliverRearDecisions() async {
    final List<DecisionHistoryEntry> changes;
    try {
      changes = await _repository.deliverRearDecisions(
        _bridgeClient.reconcileLegacyDecision,
      );
    } on DatabaseException {
      AppLogger.instance.warn('storage', '回执状态未保存，下次恢复时重试');
      return;
    }
    if (!mounted || changes.isEmpty) return;
    _updateState(() {
      for (final change in changes) {
        final index = _history.indexWhere(
          (e) =>
              e.decision.decisionId == change.decision.decisionId &&
              e.outcome == 'pending',
        );
        if (index >= 0) _history[index] = change;
      }
    });
  }

  void _onHapticPulse() {
    final pulse = HapticDirector.instance.lastPulse.value;
    if (pulse == null || !mounted || _ceremony != null) return;
    _choreographer.handleHapticPulse(pulse);
  }

  void _emitFx(
    PetFxKind kind, {
    String? caption,
    PetReactionKind? reaction,
    PetFaceOverride? faceOverride,
    int faceDurationMs = 1050,
    bool showFxOverlay = true,
  }) {
    _fxSeq++;
    _fxTrigger = PetFxTrigger(
      kind: kind,
      id: _fxSeq,
      caption: caption,
      reaction: reaction,
      faceOverride: faceOverride,
      faceDurationMs: faceDurationMs,
      showFxOverlay: showFxOverlay,
    );
  }

  /// 对比前后快照：统一检测晋升演出、新签发明信片与新解锁轻成就（所有状态跃迁共享）
  void _maybeDetectPromotion(PocketPetSnapshot next) {
    final event = detectPetPromotion(_snapshot.pet, next.pet);
    if (event != null) {
      _ceremony = event;
      _choreographer.dismissWhisper();
      _choreographer.emitPulse(
        const [LinkageTarget.levelStrip],
        isLevelUp: true,
      );
    }

    if (next.postcards.length > _snapshot.postcards.length) {
      _unreadPostcard = next.postcards.last;
      HapticDirector.instance.play(PetHapticPattern.coinDrop);
      SoundDirector.instance.play(PetSoundCue.coinDrop);
      _emitFx(PetFxKind.coinReward, caption: '带回新明信片');
      _choreographer.emitPulse(const [LinkageTarget.levelStrip]);
    }

    final newlyUnlocked = detectNewlyUnlockedAchievements(_snapshot, next);
    if (newlyUnlocked.isNotEmpty) {
      _activeAchievementBanner = newlyUnlocked.first;
      _extraAchievementCount = newlyUnlocked.length - 1;
      _choreographer.emitPulse(
        const [LinkageTarget.levelStrip],
        isLevelUp: true,
      );
      if (event == null) {
        HapticDirector.instance.play(PetHapticPattern.levelUp);
        SoundDirector.instance.play(PetSoundCue.levelUp);
        _emitFx(PetFxKind.coinReward, caption: '成就达成');
      }
    }
  }

  Future<void> _saveCurrentSnapshot(List<DecisionHistoryEntry> confirmed) async {
    try {
      await _repository.saveSnapshot(_snapshot, confirmed: confirmed);
    } on PetStoreFailure catch (error) {
      _retryHistory.addAll(confirmed);
      _showSaveFailure(error);
    } on DatabaseException {
      _retryHistory.addAll(confirmed);
      _showSaveFailure(PetStoreFailure.write);
    }
  }

  void _showSaveFailure(PetStoreFailure error) {
    if (!mounted) return;
    _updateState(() {
      _retrySnapshotWrite = error == PetStoreFailure.write;
      _storageFailure = error;
    });
  }

  void _persistSnapshot({bool pushToBridge = true, List<DecisionHistoryEntry> confirmed = const []}) {
    unawaited(_saveCurrentSnapshot(confirmed));
    // 仅在 iOS 平台下序列化并同步灵动岛/小组件，避免 Android 端重复 JSON 编解码
    if (_iosLiveActivityEnabled &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.iOS) {
      unawaited(
        NativeBridge.instance.syncIosLiveActivity(
          enabled: true,
          snapshot: _snapshot,
        ),
      );
    }
    if (pushToBridge) {
      _scheduleRemoteSnapshotSync();
    }
    unawaited(_syncNotifications());
  }

  /// 高频连点期间合并落盘：停手约 450ms 后统一持久化，避免每击写盘与通知重排
  void _scheduleTapPersist() {
    _tapPersistTimer?.cancel();
    _tapPersistTimer = Timer(const Duration(milliseconds: 450), () {
      _tapPersistTimer = null;
      _persistSnapshot();
    });
  }

  /// 校准滑块防抖落盘：拖动 offsetX/offsetY 期间不每像素写盘与重排闹钟
  void _scheduleCalibrationPersist() {
    _calibrationPersistTimer?.cancel();
    _calibrationPersistTimer = Timer(const Duration(milliseconds: 220), () {
      _calibrationPersistTimer = null;
      _persistSnapshot();
    });
  }

  /// 立即冲刷尚未合并落盘的连击收益与校准微调（切 Tab、退后台、退出页面时调用）
  void _flushPendingPersists() {
    var shouldPersist = false;
    if (_tapPersistTimer != null) {
      _tapPersistTimer!.cancel();
      _tapPersistTimer = null;
      shouldPersist = true;
    }
    if (_calibrationPersistTimer != null) {
      _calibrationPersistTimer!.cancel();
      _calibrationPersistTimer = null;
      shouldPersist = true;
    }
    if (shouldPersist) {
      _persistSnapshot();
    }
  }

  void _showWhisper(
    String text, {
    WhisperTone tone = WhisperTone.calm,
    WhisperAction? action,
    Duration? duration,
    Iterable<LinkageTarget> targets = const [],
    String? careActionKey,
    bool isLevelUp = false,
  }) {
    // 晋升仪式进行期间不以底部胶囊抢镜
    if (_ceremony != null) return;
    final wrappedAction = action == null
        ? null
        : WhisperAction(
            label: action.label,
            onTap: () {
              _choreographer.dismissWhisper();
              action.onTap();
            },
          );
    _choreographer.showWhisper(
      text,
      tone: tone,
      action: wrappedAction,
      duration: duration,
      targets: targets,
      careActionKey: careActionKey,
      isLevelUp: isLevelUp,
    );
  }

  String? _careActionKeyFor(PetAction action) => switch (action) {
        FeedAction() => 'feed',
        SnackAction() => 'snack',
        CleanAction() => 'clean',
        MedicineAction() => 'medicine',
        _ => null,
      };

  void _dispatch(
    PetAction action, {
    String? whisper,
    WhisperTone tone = WhisperTone.calm,
    bool emitTapFx = false,
    bool persist = true,
  }) {
    final prevLevel = _snapshot.pet.level;
    final prevExp = _snapshot.pet.exp;
    final prevCoins = _snapshot.pet.coins;
    final prevKilnShards = _snapshot.pet.kilnShards;
    final prevTravelStamps = _snapshot.pet.travelStamps;
    final prevOwnedCount = _snapshot.pet.ownedAccessories.length;
    final prevOwnedCoasterCount = _snapshot.pet.ownedCoasters.length;
    final prevFood = _snapshot.inventory.food;
    final prevSnack = _snapshot.inventory.snack;
    final prevMedicine = _snapshot.inventory.medicine;
    final next = applyAction(
      _snapshot,
      action,
      DateTime.now().millisecondsSinceEpoch,
    );

    final careKey = _careActionKeyFor(action);
    var careSucceeded = false;

    _updateState(() {
      _maybeDetectPromotion(next);
      _snapshot = next;
      if (next.pet.level > prevLevel) {
        HapticDirector.instance.play(PetHapticPattern.levelUp);
        SoundDirector.instance.play(PetSoundCue.levelUp);
        _emitFx(PetFxKind.levelUp, caption: '升级 LV.${next.pet.level}');
      } else {
        switch (action) {
          case FeedAction():
            if (next.inventory.food < prevFood) {
              careSucceeded = true;
              HapticDirector.instance.play(PetHapticPattern.careFeed);
              SoundDirector.instance.play(PetSoundCue.careFeed);
              _emitFx(PetFxKind.feed, caption: '+30 饱食');
            } else {
              HapticDirector.instance.play(PetHapticPattern.decisionDeny);
              SoundDirector.instance.play(PetSoundCue.decisionDeny);
            }
          case SnackAction():
            if (next.inventory.snack < prevSnack) {
              careSucceeded = true;
              HapticDirector.instance.play(PetHapticPattern.careFeed);
              SoundDirector.instance.play(PetSoundCue.careFeed);
              _emitFx(PetFxKind.feed, caption: '+15 心情');
            } else {
              HapticDirector.instance.play(PetHapticPattern.decisionDeny);
              SoundDirector.instance.play(PetSoundCue.decisionDeny);
            }
          case CleanAction():
            careSucceeded = true;
            HapticDirector.instance.play(PetHapticPattern.careClean);
            SoundDirector.instance.play(PetSoundCue.careClean);
            _emitFx(PetFxKind.clean, caption: '焕然一新');
          case MedicineAction():
            if (next.inventory.medicine < prevMedicine) {
              careSucceeded = true;
              HapticDirector.instance.play(PetHapticPattern.careFeed);
              SoundDirector.instance.play(PetSoundCue.careFeed);
              _emitFx(PetFxKind.heal, caption: '+40 健康');
            } else {
              HapticDirector.instance.play(PetHapticPattern.decisionDeny);
              SoundDirector.instance.play(PetSoundCue.decisionDeny);
            }
          case CollectCoinsAction():
            HapticDirector.instance.play(PetHapticPattern.coinDrop);
            SoundDirector.instance.play(PetSoundCue.coinDrop);
            _emitFx(PetFxKind.coinReward, caption: '金币入袋');
          case ClaimDailyCheckInAction():
            if (next.pet.coins > prevCoins) {
              HapticDirector.instance.play(PetHapticPattern.coinDrop);
              SoundDirector.instance.play(PetSoundCue.coinDrop);
              _emitFx(
                PetFxKind.coinReward,
                caption: '+${next.pet.coins - prevCoins} 金币',
              );
            }
          case ClaimAchievementRewardAction():
            if (next.pet.coins > prevCoins) {
              HapticDirector.instance.play(PetHapticPattern.coinDrop);
              SoundDirector.instance.play(PetSoundCue.coinDrop);
              _emitFx(
                PetFxKind.coinReward,
                caption: '+${next.pet.coins - prevCoins} 金币',
              );
            }
          case BuyAccessoryAction():
            if (next.pet.ownedAccessories.length > prevOwnedCount) {
              HapticDirector.instance.play(PetHapticPattern.coinDrop);
              SoundDirector.instance.play(PetSoundCue.coinDrop);
              _emitFx(PetFxKind.coinReward, caption: '解锁新配饰');
            }
          case RedeemStampItemAction():
            if (next.pet.travelStamps < prevTravelStamps) {
              HapticDirector.instance.play(PetHapticPattern.coinDrop);
              SoundDirector.instance.play(PetSoundCue.coinDrop);
              _emitFx(PetFxKind.coinReward, caption: '邮戳兑换完成');
            }
          case UseKilnTeaAction():
            if (next.pet.kilnShards < prevKilnShards ||
                next.pet.exp > prevExp) {
              HapticDirector.instance.play(PetHapticPattern.careFeed);
              SoundDirector.instance.play(PetSoundCue.careFeed);
              _emitFx(
                PetFxKind.feed,
                caption: '+${next.pet.exp - prevExp} 经验',
              );
            }
          case ClaimWeeklyJournalAction():
            if (next.pet.weeklyRewardClaimed &&
                next.pet.coins > prevCoins) {
              HapticDirector.instance.play(PetHapticPattern.levelUp);
              SoundDirector.instance.play(PetSoundCue.levelUp);
              _emitFx(PetFxKind.coinReward, caption: '本周窑晶匣入袋');
            }
          case BuyCoasterAction():
            if (next.pet.ownedCoasters.length > prevOwnedCoasterCount) {
              HapticDirector.instance.play(PetHapticPattern.coinDrop);
              SoundDirector.instance.play(PetSoundCue.coinDrop);
              _emitFx(PetFxKind.dressUp, caption: '已换上新茶托');
            }
          case EquipCoasterAction():
            HapticDirector.instance.play(PetHapticPattern.petTap);
            SoundDirector.instance.play(PetSoundCue.petTap);
            _emitFx(PetFxKind.dressUp, caption: '茶托已切换');
          case PetTapAction():
            if (emitTapFx) {
              HapticDirector.instance.play(PetHapticPattern.petTap);
              SoundDirector.instance.play(PetSoundCue.petTap);
              final gained = next.pet.exp - prevExp;
              _emitFx(
                PetFxKind.tap,
                caption: gained > 0 ? '+$gained EXP' : '心情 +6',
              );
            }
          default:
            break;
        }
      }
    });

    final linkedTargets = <LinkageTarget>[
      if (careSucceeded && careKey != null) LinkageTarget.careBar,
      if (next.pet.level > prevLevel || next.pet.exp > prevExp)
        LinkageTarget.levelStrip,
    ];
    final effectiveTone = next.pet.level > prevLevel
        ? WhisperTone.celebrate
        : (action is CollectCoinsAction ||
                action is ClaimDailyCheckInAction ||
                action is ClaimAchievementRewardAction
            ? WhisperTone.celebrate
            : tone);

    if (next.pet.level > prevLevel) {
      final levelBonus = computeLevelUpBonus(prevLevel, next.pet.level);
      final rewardNote = levelBonus.coins > 0 || levelBonus.kilnShards > 0
          ? ' · 贺礼 +${levelBonus.coins}釉币 +${levelBonus.kilnShards}窑晶'
          : '';
      _showWhisper(
        '${next.pet.name}升到 LV.${next.pet.level} 了$rewardNote',
        tone: WhisperTone.celebrate,
        action: WhisperAction(label: '档案', onTap: _openGrowthArchive),
        targets: linkedTargets,
        careActionKey: careKey,
        isLevelUp: true,
      );
    } else if (whisper != null) {
      _showWhisper(
        whisper,
        tone: effectiveTone,
        targets: linkedTargets,
        careActionKey: careKey,
      );
    } else if (linkedTargets.isNotEmpty) {
      _choreographer.emitPulse(linkedTargets, careActionKey: careKey);
    }
    if (persist) {
      _persistSnapshot();
    } else {
      _scheduleTapPersist();
    }
    // 用户刚刚主动互动过，顺延下一次客厅随机动作，避免抢戏打断手感
    if (!_desktopMiniMode && _currentTab == PocketPetTab.livingRoom) {
      _syncLivingRoomAutonomyLoop(initialDelaySec: 11);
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
        1 => '${_snapshot.pet.name}蹭了蹭你 · 心情 +6',
        _ when bonusCoins > 0 => '连击 ×$comboCount · 金币 +$bonusCoins',
        _ => null,
      },
      tone: bonusCoins > 0 ? WhisperTone.celebrate : WhisperTone.calm,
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
      tone: WhisperTone.celebrate,
    );
  }

  void _handleCareAction(PetAction action) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final msg = switch (action) {
      FeedAction() =>
        _snapshot.inventory.food > 0 ? '喂食完成 · 饱食 +30' : '食物用完了，去商场补货吧',
      SnackAction() =>
        _snapshot.inventory.snack > 0 ? '吃下小零食 · 心情 +15' : '零食已经吃光了，去商场补货吧',
      CleanAction() =>
        _snapshot.events.poopCount > 0 ||
                _snapshot.stats.hygiene <= cleanExpHygieneThreshold
            ? '已经焕然一新'
            : '毛发本来就很干净，轻刷了一下',
      MedicineAction() =>
        _snapshot.inventory.medicine > 0 ? '服药休息中 · 健康 +40' : '药剂用完了，去商场补货吧',
      CollectCoinsAction() =>
        _snapshot.events.coinDrop > 0
            ? '拾取 +${_snapshot.events.coinDrop} 金币入袋'
            : null,
      ClaimDailyCheckInAction() => () {
          final preview = previewDailyCheckIn(_snapshot.pet, nowMs);
          if (!preview.canClaimToday) return '今日暖灶已签过啦';
          final shardSuffix = preview.reward.kilnShards > 0
              ? ' · +${preview.reward.kilnShards} 窑晶'
              : '';
          final snackSuffix = preview.reward.snack > 0
              ? ' · 附赠小零食 ×${preview.reward.snack}'
              : '';
          return '连签第 ${preview.nextStreak} 天 · +${preview.reward.coins} 金币$shardSuffix$snackSuffix';
        }(),
      ClaimAchievementRewardAction(achievementId: final id) => () {
          final bundle = achievementRewardBundles[id];
          final badge = evaluateAchievements(_snapshot)
              .where((b) => b.id == id)
              .firstOrNull;
          if (badge == null || !badge.claimable || bundle == null) return null;
          final shardPart =
              bundle.kilnShards > 0 ? ' +${bundle.kilnShards} 窑晶' : '';
          final stampPart =
              bundle.travelStamps > 0 ? ' +${bundle.travelStamps} 邮戳' : '';
          return '已领「${badge.title}」赏金 · +${bundle.coins} 金币$shardPart$stampPart';
        }(),
      RedeemStampItemAction(itemId: final id) => () {
          final item = stampShopCatalog[id];
          if (item == null || _snapshot.pet.travelStamps < item.costStamps) {
            return '旅途邮戳不足，先安排一次出游吧';
          }
          return '已兑换 ${item.title} · ${item.subtitle}';
        }(),
      UseKilnTeaAction() => _snapshot.pet.kilnShards >= kilnTeaCostShards
          ? '饮下窑火灵感茶 · 经验 +${scaleExpByStats(kilnTeaBaseExp, _snapshot.stats)} · 心情 +$kilnTeaMoodBonus'
          : '青釉窑晶不足（需 $kilnTeaCostShards 枚）',
      ClaimWeeklyJournalAction() => () {
          final journal = previewWeeklyJournal(_snapshot.pet, nowMs);
          if (!journal.canClaim) return '本周手札三项任务齐备后可领窑晶匣';
          return '已领本周窑晶匣 · +$weeklyJournalRewardCoins 金币 +$weeklyJournalRewardShards 窑晶 +$weeklyJournalRewardStamps 邮戳';
        }(),
      BuyCoasterAction(coasterId: final id) => () {
          final rule = coasterCatalog[id];
          if (rule == null) return null;
          return '已收藏并陈列「${rule.title}」';
        }(),
      EquipCoasterAction(coasterId: final id) => () {
          final rule = coasterCatalog[id];
          if (rule == null) return null;
          return '客厅底座已切换为「${rule.title}」';
        }(),
      StartActivityAction(label: final label) => label ?? '日程已开始',
      CancelActivityAction() => '已提前召回${_snapshot.pet.name}',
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
      _showWhisper(
        restockHint,
        tone: WhisperTone.notice,
        targets: const [LinkageTarget.dockShop],
      );
      _selectTab(PocketPetTab.shop);
      return;
    }
    _handleCareAction(action);
  }

  void _handleBuyItem(ShopItemKind item, [int quantity = 1]) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final result = purchaseShopItem(
      _snapshot,
      unitPrice: item.price,
      quantity: quantity,
      applyInventory: (inv, qty) => switch (item) {
        ShopItemKind.food => inv.copyWith(food: inv.food + qty),
        ShopItemKind.snack => inv.copyWith(snack: inv.snack + qty),
        ShopItemKind.medicine => inv.copyWith(medicine: inv.medicine + qty),
      },
      nowMs: now,
    );

    _updateState(() {
      _maybeDetectPromotion(result.snapshot);
      _snapshot = result.snapshot;
    });

    if (!result.purchased) {
      final deficit = result.totalCost - result.snapshot.pet.coins;
      _showWhisper(
        '金币还差 $deficit 枚，去外出打工赚一点吧',
        tone: WhisperTone.notice,
        targets: const [LinkageTarget.dockShop],
      );
      _persistSnapshot();
      return;
    }

    HapticDirector.instance.play(PetHapticPattern.coinDrop);
    SoundDirector.instance.play(PetSoundCue.coinDrop);
    final stats = result.snapshot.stats;
    final needsCareNow = switch (item) {
      ShopItemKind.food => stats.hunger <= 70,
      ShopItemKind.snack => stats.mood <= 65,
      ShopItemKind.medicine => stats.isSick || stats.health <= 75,
    };
    final qtySuffix = quantity > 1 ? ' ×$quantity' : '';
    _showWhisper(
      '已购入 ${item.title}$qtySuffix',
      tone: WhisperTone.celebrate,
      action: needsCareNow
          ? WhisperAction(
              label: item == ShopItemKind.medicine ? '回客厅用药' : '回客厅喂它',
              onTap: () => _selectTab(PocketPetTab.livingRoom),
            )
          : null,
      targets: const [LinkageTarget.dockShop],
    );
    _persistSnapshot();
  }

  void _handleBuyBundle(ShopBundleKind bundle) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final result = purchaseShopItem(
      _snapshot,
      unitPrice: bundle.price,
      quantity: 1,
      applyInventory: (inv, _) => inv.copyWith(
        food: inv.food + bundle.foodCount,
        snack: inv.snack + bundle.snackCount,
        medicine: inv.medicine + bundle.medicineCount,
      ),
      nowMs: now,
    );

    _updateState(() {
      _maybeDetectPromotion(result.snapshot);
      _snapshot = result.snapshot;
    });

    if (!result.purchased) {
      final deficit = result.totalCost - result.snapshot.pet.coins;
      _showWhisper(
        '金币还差 $deficit 枚，去暖灶签到或打工赚一点吧',
        tone: WhisperTone.notice,
        targets: const [LinkageTarget.dockShop],
      );
      _persistSnapshot();
      return;
    }

    HapticDirector.instance.play(PetHapticPattern.coinDrop);
    SoundDirector.instance.play(PetSoundCue.coinDrop);
    _showWhisper(
      '已购入 ${bundle.title} · 立省 ${bundle.savedCoins} 金币',
      tone: WhisperTone.celebrate,
      action: WhisperAction(
        label: '回客厅照料',
        onTap: () => _selectTab(PocketPetTab.livingRoom),
      ),
      targets: const [LinkageTarget.dockShop],
    );
    _persistSnapshot();
  }

  void _handleBuyAccessory(
    String slot,
    int value, {
    String currency = accessoryCurrencyCoins,
  }) {
    final key = '$slot:$value';
    final rule = accessoryShopCatalog[key];
    if (rule == null) return;
    final slotIndex = switch (slot) {
      'head' => 0,
      'face' => 1,
      _ => 2,
    };
    final name = GrowthCatalog.accessoryName(slotIndex, value);
    final beforeOwned = _snapshot.pet.ownedAccessories.contains(key);

    if (beforeOwned || _snapshot.pet.ascensionTier >= rule.requiredTier) {
      _showWhisper('$name 已解锁，轻触配饰即可试戴');
      return;
    }
    if (currency == accessoryCurrencyKilnShards) {
      if (_snapshot.pet.kilnShards < rule.shardPrice) {
        final deficit = rule.shardPrice - _snapshot.pet.kilnShards;
        _showWhisper(
          '购入 $name 还差 $deficit 窑晶',
          tone: WhisperTone.notice,
        );
        return;
      }
    } else if (_snapshot.pet.coins < rule.price) {
      final deficit = rule.price - _snapshot.pet.coins;
      _showWhisper(
        '购入 $name 还差 $deficit 金币',
        tone: WhisperTone.notice,
      );
      return;
    }

    _dispatch(BuyAccessoryAction(slot: slot, value: value, currency: currency));

    // 购入成功后，若已破壳且佩戴槽位未满 2 件，顺手自动试戴让反馈更即时
    final canAutoEquip = _snapshot.pet.stage != PetStage.egg &&
        _snapshot.pet.accessories.equippedCount < 2;
    if (canAutoEquip) {
      _dispatch(
        EquipAccessoriesAction(
          head: slotIndex == 0 ? value : null,
          face: slotIndex == 1 ? value : null,
          neck: slotIndex == 2 ? value : null,
        ),
        whisper: '已购入 $name 并为你试戴',
        tone: WhisperTone.celebrate,
      );
    } else {
      _showWhisper(
        '已购入 $name，随时可在配饰馆试戴',
        tone: WhisperTone.celebrate,
      );
    }
  }

  void _handleShopEquipAccessories(int? head, int? face, int? neck) {
    final before = _snapshot.pet.accessories;
    final caption = _describeAccessoryToggle(before, head, face, neck);
    final equippedNew = (head != null && head > 0) ||
        (face != null && face > 0) ||
        (neck != null && neck > 0);
    _dispatch(
      EquipAccessoriesAction(head: head, face: face, neck: neck),
      whisper: caption,
    );
    if (equippedNew) {
      _updateState(() => _emitFx(PetFxKind.dressUp, caption: caption));
    }
    HapticDirector.instance.play(
      equippedNew ? PetHapticPattern.petCombo : PetHapticPattern.petTap,
    );
    SoundDirector.instance.play(
      equippedNew ? PetSoundCue.petCombo : PetSoundCue.petTap,
    );
  }

  String _describeAccessoryToggle(
    PetAccessories before,
    int? head,
    int? face,
    int? neck,
  ) {
    if (head != null) {
      return head == 0
          ? '已卸下 ${GrowthCatalog.accessoryName(0, before.head)}'
          : '已试戴 ${GrowthCatalog.accessoryName(0, head)}';
    }
    if (face != null) {
      return face == 0
          ? '已卸下 ${GrowthCatalog.accessoryName(1, before.face)}'
          : '已试戴 ${GrowthCatalog.accessoryName(1, face)}';
    }
    if (neck != null) {
      return neck == 0
          ? '已卸下 ${GrowthCatalog.accessoryName(2, before.neck)}'
          : '已试戴 ${GrowthCatalog.accessoryName(2, neck)}';
    }
    return '已更新配饰';
  }

  void _handleLockedAccessoryTap(String accessoryName, int requiredTier) {
    final hint = GrowthCatalog.tierLevelHints[
        requiredTier.clamp(0, GrowthCatalog.tierLevelHints.length - 1)];
    _showWhisper(
      '$accessoryName 需达到 $hint 解锁',
      tone: WhisperTone.notice,
      action: WhisperAction(label: '成长档案', onTap: _openGrowthArchive),
    );
  }

  void _handleFastForward(int hours) {
    _updateState(() {
      final next = settleState(
        _snapshot,
        _snapshot.events.lastTickAt + hours * 3600000,
      );
      // 离线挂机补播：日程完成或跨过门槛时同样弹出晋升演出
      _maybeDetectPromotion(next);
      _snapshot = next;
    });
    _showWhisper(
      '已按时间戳结算离线 $hours 小时',
      tone: WhisperTone.sync,
      targets: const [LinkageTarget.levelStrip],
    );
    _persistSnapshot();
  }

  void _selectTab(PocketPetTab tab) {
    if (_currentTab == tab) return;
    // 离开当前 Tab 前把连击收益与校准微调合并落盘，连击会话由 PetStageView 自动复位
    _flushPendingPersists();
    _updateState(() => _currentTab = tab);
    _syncLivingRoomAutonomyLoop();
  }

  void _handleRenamePet(String rawName) {
    final trimmed = rawName.trim();
    if (trimmed.isEmpty || trimmed == _snapshot.pet.name) return;
    _updateState(() {
      _snapshot = _snapshot.copyWith(
        pet: _snapshot.pet.copyWith(name: trimmed),
      );
    });
    _showWhisper('已改名为 $trimmed');
    _persistSnapshot();
  }

  String _handleExportBackupJson() {
    return PetBackupCodec.encode(
      snapshot: _snapshot,
      history: _history,
      voiceTimeline: _voiceTimeline,
    );
  }

  Future<({bool ok, String message})> _handleRestoreBackupJson(
    String rawJson,
  ) async {
    try {
      final backup = PetBackupCodec.decode(
        rawJson,
        settleAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      await _repository.replaceAllFromBackup(backup);
      if (_storageFailure != null) {
        _retrySnapshotWrite = false;
        await _hydrateFromStorage(retry: true);
        if (_storageFailure != null) {
          return (ok: false, message: '已写入备份，重新加载失败，请关闭后重试。');
        }
        return (ok: true, message: '存档恢复成功');
      }
      if (!mounted) return (ok: true, message: '已恢复存档');
      _updateState(() {
        _snapshot = backup.snapshot;
        _history
          ..clear()
          ..addAll(backup.history);
        _voiceTimeline = backup.voiceTimeline;
        _unreadPostcard = null;
      });
      await _syncNotifications(emitNewDecisionAlerts: false);
      _showWhisper(
        '已恢复「${backup.snapshot.pet.name}」LV.${backup.snapshot.pet.level} 存档',
      );
      _scheduleRemoteSnapshotSync(force: true);
      return (ok: true, message: '存档恢复成功');
    } on FormatException catch (e) {
      AppLogger.instance.warn('backup', '存档备份格式校验失败', error: e);
      return (ok: false, message: e.message);
    } catch (err, st) {
      AppLogger.instance.error(
        'backup',
        '存档恢复失败',
        error: err,
        stackTrace: st,
      );
      return (ok: false, message: '恢复存档失败，请确认备份内容完整无误。');
    }
  }
}
