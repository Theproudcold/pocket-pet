part of 'living_room_screen.dart';

/// 负责通知调度/路由跳转、AI 决策拍板/撤单、双路语音采音与意图执行
extension _VoiceDecisionCoordinator on _LivingRoomScreenState {
  bool _scheduledListEquals(
    List<ScheduledNotificationItem> a,
    List<ScheduledNotificationItem> b,
  ) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id || a[i].triggerAtMs != b[i].triggerAtMs) {
        return false;
      }
    }
    return true;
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
    final latest = _notificationCoordinator.lastScheduled;
    if (!_scheduledListEquals(_scheduledNotifications, latest)) {
      _updateState(() {
        _scheduledNotifications = latest;
      });
    }
  }

  void _handleUpdateNotificationPreferences(NotificationPreferences prefs) {
    if (prefs == _notificationPrefs) return;
    final turningOn = !_notificationPrefs.enabled && prefs.enabled;
    _updateState(() => _notificationPrefs = prefs);
    SoundDirector.instance.updateNotificationPreferences(prefs);
    unawaited(_repository.saveNotificationPreferences(prefs));
    // 偏好变更只重排计划并清理失效通知，不追发存量待办
    unawaited(_syncNotifications(emitNewDecisionAlerts: false));
    // 用户重新开启总开关时若尚未获系统授权，主动拉起权限申请
    if (turningOn &&
        (_notificationPermission == NotificationPermissionStatus.notDetermined ||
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
    _updateState(() => _notificationPermission = status);
    if (status == NotificationPermissionStatus.granted) {
      _showWhisper(
        '系统通知权限已开启',
        tone: WhisperTone.sync,
        targets: const [LinkageTarget.dockSettings],
      );
    } else if (!silentIfDismissed) {
      _showWhisper(
        before == NotificationPermissionStatus.denied
            ? '请在系统通知设置中允许 Pocket Pet 发送通知'
            : '未获得通知权限，可在设置中随时开启',
        tone: WhisperTone.notice,
      );
    }
    await _syncNotifications(emitNewDecisionAlerts: false);
  }

  Future<bool> _handleSendTestNotification() async {
    final outcome = await _notificationCoordinator
        .sendTestNotificationWithPermissionCheck(_snapshot.pet.name);
    if (!mounted) return outcome.delivered;
    _updateState(() {
      _notificationPermission = outcome.permission;
      if (outcome.delivered) {
        _emitFx(PetFxKind.syncPulse, caption: '通知已就绪');
      }
    });
    if (outcome.delivered) {
      _showWhisper(
        '测试通知已发送，请查看通知栏',
        tone: WhisperTone.sync,
        targets: const [LinkageTarget.statusBadge, LinkageTarget.dockSettings],
      );
    } else if (outcome.permission == NotificationPermissionStatus.denied ||
        outcome.permission == NotificationPermissionStatus.notDetermined) {
      _showWhisper(
        '未开启系统通知权限，请在弹窗或系统设置中允许通知',
        tone: WhisperTone.notice,
      );
    } else {
      _showWhisper(
        '测试通知未送达，请先开启系统通知权限',
        tone: WhisperTone.notice,
      );
    }
    return outcome.delivered;
  }

  /// 面向小米手环 9 的高优震动提醒测试（走 pocket_pet_decisions 渠道，避免静默渠道被穿戴端过滤）
  Future<bool> _handleSendBandTestNotification() async {
    final outcome = await _notificationCoordinator
        .sendBandTestNotificationWithPermissionCheck(_snapshot.pet.name);
    if (!mounted) return outcome.delivered;
    _updateState(() {
      _notificationPermission = outcome.permission;
      if (outcome.delivered) {
        _emitFx(PetFxKind.syncPulse, caption: '手环测试已发出');
      }
    });
    if (outcome.delivered) {
      _showWhisper(
        '已走高优渠道发送手环提醒，请看手环是否震动',
        tone: WhisperTone.sync,
        targets: const [LinkageTarget.statusBadge, LinkageTarget.dockSettings],
      );
    } else {
      _showWhisper(
        '未开启系统通知权限，请先允许 Pocket Pet 发送通知',
        tone: WhisperTone.notice,
      );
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
        _showWhisper(
          '正在配对并连接 Mac 协同桥接…',
          tone: WhisperTone.sync,
          targets: const [LinkageTarget.statusBadge, LinkageTarget.dockSettings],
        );
        unawaited(_handleSaveMacBridgeConfig(parsed));
      } else {
        _showWhisper('配对链接格式无效，请重新扫码', tone: WhisperTone.notice);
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
    _updateState(() {
      _currentTab = tab;
      if (tab == PocketPetTab.livingRoom) {
        _emitFx(PetFxKind.syncPulse, caption: '回来啦');
      }
    });
    final petName = _snapshot.pet.name;
    final hint = switch (target.kind) {
      NotificationRouteKind.inbox =>
        target.decisionId == null ? '已回到决策信箱' : '已为你定位到待拍板决策',
      NotificationRouteKind.care => '已回到客厅，看看$petName吧',
      NotificationRouteKind.livingRoom => '欢迎回到$petName身边',
    };
    _showWhisper(
      hint,
      tone: target.kind == NotificationRouteKind.inbox
          ? WhisperTone.decision
          : WhisperTone.sync,
      targets: target.kind == NotificationRouteKind.inbox
          ? const [LinkageTarget.dockInbox, LinkageTarget.decisionBar]
          : const [LinkageTarget.statusBadge],
    );
  }

  Future<void> _handleResolveDecision(
    PendingDecision decision,
    DecisionResolution resolution, {
    bool announceWhisper = true,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final current = settleState(_snapshot, now).pendingDecisions.where(
      (d) => d.decisionId == resolution.decisionId && d.createdAt == decision.createdAt &&
          d.expiresAt == decision.expiresAt && d.riskLevel == decision.riskLevel && d.kind == decision.kind,
    ).firstOrNull;
    if (current == null || now < current.createdAt ||
        (resolution.outcome == 'approved' && current.kind != DecisionKind.approval) ||
        (resolution.outcome == 'selected' && (current.kind != DecisionKind.choice ||
            !(current.options?.any((o) => o.id == resolution.selectedOptionId) ?? false)))) {
      _showWhisper('待办已变化，请重新审阅');
      return;
    }
    if (!_demoDecisionIds.contains(current.decisionId)) {
      if (!_submittingDecisions.add(current.decisionId)) return;
      try {
        _showWhisper('正在同步');
        final result = await _bridgeClient.confirmDecision(current, resolution);
        if (!mounted) return;
        await _enqueueSession(() {
          if (_history.any((e) => e.decision.decisionId == current.decisionId)) return;
          if (result == null) {
            _showWhisper('尚未确认，请检查连接后再查看');
            return;
          }
          _applyMacBridgeEvent(MacBridgeDecisionResolvedEvent(
            decision: current, resolution: result, deferredForMainScreen: false,
          ));
          if (announceWhisper) {
            _showWhisper(result.resolvedFrom != resolution.resolvedFrom ||
                result.outcome != resolution.outcome || result.selectedOptionId != resolution.selectedOptionId
                ? '已在其他设备处理' : '决策已确认');
          }
        });
      } finally {
        _submittingDecisions.remove(current.decisionId);
      }
      return;
    }
    // 只有本机会话主动生成的演示单允许离线演示。
    _demoDecisionIds.remove(current.decisionId);
    final entry = DecisionHistoryEntry.fromResolution(
      decision: decision,
      resolution: resolution,
    );

    _updateState(() {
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
        SoundDirector.instance.play(PetSoundCue.decisionDeny);
      } else if (_snapshot.pet.level > prevLevel) {
        HapticDirector.instance.play(PetHapticPattern.levelUp);
        SoundDirector.instance.play(PetSoundCue.levelUp);
        _emitFx(PetFxKind.levelUp, caption: '升级 LV.${_snapshot.pet.level}');
      } else if (resolution.outcome != 'deferred') {
        HapticDirector.instance.play(PetHapticPattern.coinDrop);
        SoundDirector.instance.play(PetSoundCue.coinDrop);
        _emitFx(PetFxKind.coinReward, caption: '+20 金币');
      }
    });
    _persistSnapshot(confirmed: [entry]);

    if (!announceWhisper) return;
    final hint = switch (resolution.outcome) {
      'approved' => '已批准执行 · ${_snapshot.pet.name}获得 +20 金币',
      'denied' => '演示任务已拒绝',
      'selected' => '已选定方案 · ${_snapshot.pet.name}获得 +20 金币',
      _ => '已延后处理',
    };
    final rewarded =
        resolution.outcome == 'approved' || resolution.outcome == 'selected';
    _showWhisper(
      hint,
      tone: rewarded ? WhisperTone.celebrate : WhisperTone.notice,
      targets: rewarded
          ? const [LinkageTarget.levelStrip, LinkageTarget.dockInbox]
          : const [LinkageTarget.dockInbox],
    );
  }

  /// 低/中危命令「批准并加白」：先向连接器写入白名单规则，成功后再正式拍板批准，绝不误批
  Future<BridgeApprovalRuleMutationResult> _handleApproveAndWhitelist(
    PendingDecision decision,
    DecisionResolution resolution,
    ApprovalRuleDraft draft,
  ) async {
    if (!isDecisionEligibleForWhitelist(decision)) {
      return const BridgeApprovalRuleMutationResult(
        ok: false,
        message: '高危、极高危或含串联符的命令禁止加入免打扰白名单。',
      );
    }
    final created = await _bridgeClient.createApprovalRule(draft);
    if (!created.ok) {
      return created;
    }
    await _handleResolveDecision(decision, resolution, announceWhisper: false);
    if (mounted) {
      _showWhisper(
        '已添加免打扰规则 · ${draft.commandPrefix}',
        tone: WhisperTone.celebrate,
        targets: const [LinkageTarget.levelStrip, LinkageTarget.dockInbox],
      );
    }
    return created;
  }

  /// 静默撤销一条尚未拍板的待办（不触发批准/拒绝，不发放金币，并同步通知 Mac 桥接消除背屏/手环待办）
  void _handleDismissDecision(PendingDecision decision) {
    final existed = _snapshot.pendingDecisions.any(
      (d) => d.decisionId == decision.decisionId,
    );
    if (!existed) return;
    _updateState(() {
      final next = _snapshot.copyWith(
        pendingDecisions: _snapshot.pendingDecisions
            .where((d) => d.decisionId != decision.decisionId)
            .toList(),
      );
      _snapshot = next.copyWith(expression: deriveExpression(next));
    });
    _persistSnapshot();
    unawaited(_bridgeClient.dismissDecision(decision.decisionId));
    _showWhisper('已忽略「${decision.title}」');
  }

  void _handleInjectDemoDecision(String kind) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final demo = createDemoDecision(kind, now);
    _demoDecisionIds.add(demo.decisionId);
    final isHighRisk = demo.riskLevel == DecisionRiskLevel.high ||
        demo.riskLevel == DecisionRiskLevel.critical;
    _updateState(() {
      final next = _snapshot.copyWith(
        pendingDecisions: [demo, ..._snapshot.pendingDecisions],
      );
      _snapshot = next.copyWith(expression: deriveExpression(next));
      _emitFx(
        isHighRisk ? PetFxKind.highRiskAlert : PetFxKind.alert,
        caption: isHighRisk ? '高危待拍板' : '等你拍板',
      );
    });
    HapticDirector.instance.play(
      isHighRisk ? PetHapticPattern.holdTickStrong : PetHapticPattern.petTap,
    );
    SoundDirector.instance.play(
      isHighRisk ? PetSoundCue.decisionHighRisk : PetSoundCue.decisionArrive,
    );
    _showWhisper(
      '收到来自 ${demo.source} 的待拍板请求',
      tone: isHighRisk ? WhisperTone.highRisk : WhisperTone.decision,
      action: WhisperAction(
        label: isHighRisk ? '去审阅' : '去拍板',
        onTap: () => _selectTab(PocketPetTab.inbox),
      ),
      targets: const [LinkageTarget.decisionBar, LinkageTarget.dockInbox],
    );
    _persistSnapshot();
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

  Future<VoiceIntentOutcome> _resolveVoiceUtteranceOutcome(
    String text, {
    required String route,
  }) async {
    final connected =
        _bridgeConnectionState == MacBridgeConnectionState.connected;
    if (connected) {
      return _bridgeClient.submitVoiceText(
        text: text,
        pendingDecisions: _snapshot.pendingDecisions,
        petName: _snapshot.pet.name,
        route: route,
      );
    }
    // 未连上桌面连接器但本机已启用 AI 大模型时，直接走 OpenAI 兼容接口并严守高危红线
    if (_aiModelConfig.isReady) {
      final directOutcome = await _aiModelClient.routeUtterance(
        config: _aiModelConfig,
        utterance: text,
        pendingDecisions: _snapshot.pendingDecisions,
        petName: _snapshot.pet.name,
      );
      if (directOutcome != null) {
        return directOutcome;
      }
    }
    return MacBridgeClient.routeVoiceLocally(
      utterance: text,
      pendingDecisions: _snapshot.pendingDecisions,
      petName: _snapshot.pet.name,
    );
  }

  Future<VoiceIntentOutcome> _handleSubmitVoiceUtterance(String text) async {
    final connected =
        _bridgeConnectionState == MacBridgeConnectionState.connected;
    final route = connected ? 'mac_mic' : 'phone_mic';
    final outcome = await _resolveVoiceUtteranceOutcome(text, route: route);
    _applyVoiceOutcome(outcome, route: route);
    return outcome;
  }

  Future<VoiceIntentOutcome?> _handleCaptureMacVoice() async {
    final outcome = await _bridgeClient.captureMacVoice(
      durationSec: 4,
      petName: _snapshot.pet.name,
    );
    if (outcome != null) {
      _applyVoiceOutcome(outcome, route: 'mac_mic');
    }
    return outcome;
  }

  /// 离桌本机原生语音直采（Android RecognizerIntent / iOS SFSpeechRecognizer）
  Future<({VoiceIntentOutcome? outcome, String? message})>
      _handleCapturePhoneVoice() async {
    final captured = await NativeBridge.instance.capturePhoneVoice(
      prompt: _snapshot.pendingDecisions.isNotEmpty
          ? '请说出决策意见或选择方案'
          : '和${_snapshot.pet.name}说点什么吧',
      maxDurationSec: 4,
    );
    if (!captured.ok || captured.transcript.isEmpty) {
      return (outcome: null, message: captured.message);
    }
    final outcome = await _resolveVoiceUtteranceOutcome(
      captured.transcript,
      route: 'phone_mic',
    );
    _applyVoiceOutcome(outcome, route: 'phone_mic');
    return (outcome: outcome, message: null);
  }

  /// 启动原生 16kHz Mono PCM 录音（供内置 Sherpa-ONNX 离线或自定义 OpenAI 兼容 STT 使用）
  Future<AudioRecordingStartResult> _handleStartPcmVoiceRecording() async {
    if (_sttConfig.mode == SttMode.localSherpa) {
      final overrideDir = _sttConfig.trimmedModelDirOverride;
      final status = await _sttCoordinator.modelManager.inspectStatus(
        overrideDir: overrideDir.isNotEmpty ? overrideDir : null,
      );
      if (!mounted) {
        return const AudioRecordingStartResult(
          ok: false,
          errorCode: 'cancelled',
        );
      }
      if (status != _sttModelStatus) {
        _updateState(() => _sttModelStatus = status);
      }
      if (!status.ready) {
        return const AudioRecordingStartResult(
          ok: false,
          errorCode: 'model_not_downloaded',
          message: '内置离线语音模型尚未下载，请点击下方按钮前往一键下载，或切换自定义 STT 接口。',
        );
      }
    } else if (_sttConfig.mode == SttMode.customOpenAi &&
        !_sttConfig.hasValidCustomCredentials) {
      return const AudioRecordingStartResult(
        ok: false,
        errorCode: 'invalid_config',
        message: '自定义 STT 接口配置未完成，请先在「设置 → 语音识别」填写模型与 API Key。',
      );
    }
    return NativeBridge.instance.startAudioRecording(maxDurationSec: 15);
  }

  /// 停止原生录音并执行 STT 转写 -> 意图分流 -> 安全决策校验
  Future<({VoiceIntentOutcome? outcome, String? message, String? errorCode})>
      _handleStopPcmVoiceRecording({bool cancel = false}) async {
    final stopped = await NativeBridge.instance.stopAudioRecording(
      cancel: cancel,
    );
    if (cancel || stopped.cancelled) {
      return (outcome: null, message: '已取消录音', errorCode: 'cancelled');
    }
    final wavBytes = stopped.wavBytes;
    if (!stopped.ok || wavBytes == null || wavBytes.isEmpty) {
      return (
        outcome: null,
        message: stopped.message.isNotEmpty ? stopped.message : '未采集到有效音频。',
        errorCode: stopped.errorCode ?? 'empty',
      );
    }

    final sttRes = await _sttCoordinator.transcribeCapturedWav(
      config: _sttConfig,
      wavBytes: wavBytes,
    );
    if (!sttRes.ok || sttRes.text.trim().isEmpty) {
      return (
        outcome: null,
        message: sttRes.message.isNotEmpty ? sttRes.message : '没有听清刚才的内容，请再试一次。',
        errorCode: sttRes.errorCode ?? 'empty',
      );
    }

    final outcome = await _resolveVoiceUtteranceOutcome(
      sttRes.text,
      route: 'phone_mic',
    );
    _applyVoiceOutcome(outcome, route: 'phone_mic');
    return (outcome: outcome, message: null, errorCode: null);
  }

  void _handleClearVoiceTimeline() {
    _updateState(() => _voiceTimeline = const []);
    unawaited(_repository.saveVoiceTimeline(const []));
  }

  /// 统一回写语音意图分流结果（文本输入、Mac 麦与本机麦实采共用），关闭静音字幕时触发原生 TTS
  void _applyVoiceOutcome(
    VoiceIntentOutcome outcome, {
    required String route,
  }) {
    if (!mounted) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final entry = VoiceTimelineEntry(
      id: 'voice-$now',
      route: route,
      transcript: outcome.transcript,
      replyText: outcome.replyText,
      intent: outcome.intent,
      action: outcome.action,
      timestampMs: now,
      blockedByRiskPolicy: outcome.blockedByRiskPolicy,
    );
    final updatedTimeline = appendVoiceTimelineEntry(_voiceTimeline, entry);

    _updateState(() {
      _voiceTimeline = updatedTimeline;
      final next = _snapshot.copyWith(
        voice: VoiceState(
          status: 'idle',
          route: route,
          silentSubtitleOnly: _snapshot.voice.silentSubtitleOnly,
          transcript: outcome.transcript,
          replyText: outcome.replyText,
          updatedAt: now,
        ),
      );
      _snapshot = next.copyWith(expression: deriveExpression(next));
    });
    unawaited(_repository.saveVoiceTimeline(updatedTimeline));

    if (!_snapshot.voice.silentSubtitleOnly &&
        outcome.replyText.trim().isNotEmpty) {
      NativeBridge.instance.speakText(outcome.replyText);
    }

    if (outcome.intent == 'pet') {
      _applyPetVoiceAction(outcome.action, replyText: outcome.replyText);
    } else if (outcome.intent == 'decision' && !outcome.handledRemotely) {
      // 本地语音命中待办也走同一确认路径，不能凭识别结果结算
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
        if (target != null && !outcome.blockedByRiskPolicy &&
            target.riskLevel != DecisionRiskLevel.critical &&
            (target.riskLevel != DecisionRiskLevel.high || outcome.action == 'deny')) {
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
              resolvedFrom: _clientDeviceSource,
              resolvedAt: DateTime.now().millisecondsSinceEpoch,
            ),
          );
        }
      } else {
        _showWhisper(
          outcome.replyText,
          tone: outcome.blockedByRiskPolicy
              ? WhisperTone.highRisk
              : WhisperTone.decision,
          targets: const [LinkageTarget.dockVoice],
        );
        _persistSnapshot();
      }
    } else {
      _showWhisper(
        outcome.replyText,
        tone: WhisperTone.calm,
        targets: const [LinkageTarget.dockVoice],
      );
      _persistSnapshot();
    }
  }
}
