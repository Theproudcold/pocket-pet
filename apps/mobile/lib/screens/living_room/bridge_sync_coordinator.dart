part of 'living_room_screen.dart';

/// 负责桌面连接器自举/发现/配对/密钥轮换、WebSocket 事件路由、跨端宠物快照语义合并与 AI 模型配置
extension _BridgeSyncCoordinator on _LivingRoomScreenState {
  /// 连上桌面连接器时防抖同步本端宠物快照，实现手机主屏 <-> 连接器 <-> 桌面版双向陪伴
  void _scheduleRemoteSnapshotSync({bool force = false}) {
    if (_bridgeConnectionState != MacBridgeConnectionState.connected) return;
    _remoteSnapshotSyncTimer?.cancel();
    _remoteSnapshotSyncTimer = Timer(const Duration(milliseconds: 600), () {
      _remoteSnapshotSyncTimer = null;
      if (!mounted ||
          _bridgeConnectionState != MacBridgeConnectionState.connected) {
        return;
      }
      final encoded = jsonEncode(_snapshot.toJson());
      if (!force && encoded == _lastRemoteSyncedSnapshotJson) return;
      _lastRemoteSyncedSnapshotJson = encoded;
      unawaited(
        _bridgeClient.syncPetSnapshot(
          _snapshot,
          source: _petSyncPlatformTag,
          deviceId: _clientDeviceId.isEmpty ? null : _clientDeviceId,
          force: force,
        ),
      );
    });
  }

  /// 语义安全合并来自另一端（手机主屏 / 桌面版）的最新宠物快照：
  /// 保留离线新增明信片/成就/连击并经 settleState 归一化，同时跳过同设备回显与无差异推送防止乒乓循环。
  bool _applyRemotePetSnapshot(
    RemotePetSnapshotRecord remote, {
    required bool announce,
  }) {
    if (remote.deviceId != null &&
        remote.deviceId!.isNotEmpty &&
        _clientDeviceId.isNotEmpty &&
        remote.deviceId == _clientDeviceId) {
      return false;
    }

    final merged = mergeRemoteSnapshot(_snapshot, remote.snapshot);
    final mergedKey = canonicalPetSyncKey(merged);
    if (mergedKey == canonicalPetSyncKey(_snapshot)) {
      return false;
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final settled = settleState(merged, now);
    final encoded = jsonEncode(settled.toJson());
    if (encoded == _lastRemoteSyncedSnapshotJson) return false;

    final remoteNeedsMergedPush =
        mergedKey != canonicalPetSyncKey(remote.snapshot);
    if (!remoteNeedsMergedPush) {
      _lastRemoteSyncedSnapshotJson = encoded;
    }

    _updateState(() {
      _maybeDetectPromotion(settled);
      _snapshot = settled;
    });
    _persistSnapshot(pushToBridge: false);
    if (remoteNeedsMergedPush) {
      _scheduleRemoteSnapshotSync();
    }
    if (announce) {
      final fromLabel = _formatSyncSourceLabel(remote.source);
      _showWhisper(
        '已同步$fromLabel宠物进度 · ${settled.pet.name} LV.${settled.pet.level}',
        tone: WhisperTone.sync,
        targets: const [LinkageTarget.statusBadge, LinkageTarget.levelStrip],
      );
    }
    return true;
  }

  /// 桌面端冷启动后台静默自举：若连接器未运行则自动拉起，已有配置或新配置就绪即自动建连
  Future<void> _autoBootstrapDesktopBridge({MacBridgeConfig? existingCfg}) async {
    final launch = await NativeBridge.instance.ensureLocalBridgeRunning();
    if (!mounted) return;
    if (launch.ok && launch.config != null) {
      final cfg = MacBridgeConfig(
        baseUrl: launch.config!.baseUrl,
        bearerToken: launch.config!.bearerToken,
        bridgeId: launch.config!.bridgeId ?? existingCfg?.bridgeId,
        sttProvider: existingCfg?.sttProvider ?? 'cloud',
        enabled: true,
      );
      await _handleSaveMacBridgeConfig(cfg);
      return;
    }
    if (existingCfg != null && existingCfg.enabled) {
      await _bridgeClient.connect(existingCfg);
      return;
    }
    final discovered = await NativeBridge.instance.readLocalBridgeConfig();
    if (discovered != null && mounted) {
      final autoCfg = MacBridgeConfig(
        baseUrl: discovered.baseUrl,
        bearerToken: discovered.bearerToken,
        bridgeId: discovered.bridgeId,
        enabled: true,
      );
      await _handleSaveMacBridgeConfig(autoCfg);
    }
  }

  Future<({bool ok, String message})> _handleAutoDiscoverLocalBridge() async {
    final launch = await NativeBridge.instance.ensureLocalBridgeRunning();
    if (launch.ok && launch.config != null) {
      final cfg = MacBridgeConfig(
        baseUrl: launch.config!.baseUrl,
        bearerToken: launch.config!.bearerToken,
        bridgeId: launch.config!.bridgeId,
        enabled: true,
      );
      await _handleSaveMacBridgeConfig(cfg);
      return (
        ok: true,
        message: launch.started
            ? '已自动启动并连接本机桌面连接器（${launch.config!.baseUrl}）'
            : '已自动连接本机桌面连接器（${launch.config!.baseUrl}）',
      );
    }
    final discovered = await NativeBridge.instance.readLocalBridgeConfig();
    if (discovered != null) {
      final cfg = MacBridgeConfig(
        baseUrl: discovered.baseUrl,
        bearerToken: discovered.bearerToken,
        bridgeId: discovered.bridgeId,
        enabled: true,
      );
      await _handleSaveMacBridgeConfig(cfg);
      return (
        ok: true,
        message: '已读取配置并连接本机桌面连接器（${discovered.baseUrl}）',
      );
    }
    return (
      ok: false,
      message: launch.message.isNotEmpty
          ? launch.message
          : '未能自动启动本机连接器，可在终端运行一次 `pnpm quickstart`',
    );
  }

  /// 探测本机免 Key AI 模型（Ollama / LM Studio）与连接器侧环境变量就绪态
  Future<List<DiscoveredAiProvider>> _handleDiscoverAiProviders() async {
    final results = <DiscoveredAiProvider>[];
    final seenIds = <String>{};
    if (_bridgeConnectionState == MacBridgeConnectionState.connected) {
      final fromBridge = await _bridgeClient.discoverBridgeAiProviders();
      for (final item in fromBridge) {
        if (seenIds.add(item.id)) results.add(item);
      }
    }
    if (_isDesktopHost) {
      final direct = await _aiModelClient.discoverLocalProviders();
      for (final item in direct) {
        if (seenIds.add(item.id)) results.add(item);
      }
    }
    return results;
  }

  /// 一键开箱初始化：先确保本机连接器在线，再调用 POST /v1/quickstart 接入已装 AI 工具并同步免 Key 本地模型
  Future<BridgeQuickstartResult> _handleRunBridgeQuickstart({
    bool installService = false,
  }) async {
    if (_bridgeConnectionState != MacBridgeConnectionState.connected) {
      final auto = await _handleAutoDiscoverLocalBridge();
      if (!auto.ok) {
        return BridgeQuickstartResult(ok: false, message: auto.message);
      }
    }
    final res = await _bridgeClient.runQuickstart(
      applyDetectedIntegrations: true,
      installService: installService,
      autoSelectLocalAi: !_aiModelConfig.isReady,
    );
    if (res.ok &&
        res.aiAutoConfigured &&
        res.aiConfig != null &&
        res.aiConfig!.llmReady &&
        !_aiModelConfig.isReady &&
        mounted) {
      final autoAi = AiModelConfig(
        baseUrl: res.aiConfig!.baseUrl,
        model: res.aiConfig!.model,
        apiKey: '',
        enabled: true,
      );
      _updateState(() => _aiModelConfig = autoAi);
      unawaited(_repository.saveAiModelConfig(autoAi));
    }
    return res;
  }

  Future<bool> _handleOpenBridgeConsole() async {
    final url = _bridgeClient.consoleUrl ?? 'http://127.0.0.1:18765/console';
    final opened = await NativeBridge.instance.openExternalUrl(url);
    if (!mounted) return opened;
    if (opened) {
      _showWhisper('已在浏览器打开连接器控制中心', tone: WhisperTone.sync);
    } else {
      _showWhisper('请在浏览器访问 $url', tone: WhisperTone.notice);
    }
    return opened;
  }

  Future<({bool ok, String message})> _handleSyncPetSnapshotNow() async {
    if (_bridgeConnectionState != MacBridgeConnectionState.connected) {
      return (ok: false, message: '桌面连接器尚未连线');
    }
    final remote = await _bridgeClient.fetchRemotePetSnapshot();
    var localChanged = false;
    if (remote != null) {
      final merged = mergeRemoteSnapshot(_snapshot, remote.snapshot);
      final mergedKey = canonicalPetSyncKey(merged);
      localChanged = mergedKey != canonicalPetSyncKey(_snapshot);
      final remoteNeedsUpdate =
          mergedKey != canonicalPetSyncKey(remote.snapshot);
      if (localChanged) {
        _applyRemotePetSnapshot(remote, announce: false);
      }
      if (localChanged && !remoteNeedsUpdate) {
        return (
          ok: true,
          message: '已拉取最新跨端宠物存档（LV.${_snapshot.pet.level}）',
        );
      }
    }
    final pushed = await _bridgeClient.syncPetSnapshot(
      _snapshot,
      source: _petSyncPlatformTag,
      deviceId: _clientDeviceId.isEmpty ? null : _clientDeviceId,
      preferHttp: true,
    );
    if (pushed) {
      _lastRemoteSyncedSnapshotJson = jsonEncode(_snapshot.toJson());
      return (
        ok: true,
        message: localChanged
            ? '已双向合并并同步「${_snapshot.pet.name}」最新进度'
            : '已将「${_snapshot.pet.name}」最新进度同步至连接器',
      );
    }
    return (ok: false, message: '同步失败，请检查桌面连接器连通性');
  }

  void _handleMacBridgeConnectionChanged(
    MacBridgeConnectionState state,
    String? error,
  ) {
    if (error != null && error.isNotEmpty) {
      AppLogger.instance.warn(
        'bridge',
        'Mac 桥接状态切换：${state.name}',
        fields: {'error': error},
      );
    } else {
      AppLogger.instance.info('bridge', 'Mac 桥接状态切换：${state.name}');
    }
    if (!mounted) return;
    _updateState(() {
      _bridgeConnectionState = state;
      _bridgeError = error;
      if (state != MacBridgeConnectionState.connected) {
        _activeAgents.clear();
      }
      if (_bridgeConfig != null && _bridgeConfig!.isConfigured) {
        final connected = state == MacBridgeConnectionState.connected;
        final next = _snapshot.copyWith(
          agentBridge: AgentBridgeStatus(
            connected: connected,
            activeCount: connected ? _snapshot.agentBridge.activeCount : 0,
            workStartedAt: connected ? _snapshot.agentBridge.workStartedAt : null,
            taskResult: connected ? _snapshot.agentBridge.taskResult : null,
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
      _updateState(() => _emitFx(PetFxKind.syncPulse, caption: '已连线 Mac'));
      SoundDirector.instance.play(PetSoundCue.syncPulse);
      _showWhisper(
        '已连线 Mac 协同桥接',
        tone: WhisperTone.sync,
        targets: const [LinkageTarget.statusBadge, LinkageTarget.dockSettings],
      );
      unawaited(_deliverRearDecisions());
      unawaited(NativeBridge.instance.reconcileRearDecisions());
      unawaited(_syncRemoteHistoryAndAgents());
      if (_sttConfig.mode == SttMode.customOpenAi &&
          _sttConfig.hasValidCustomCredentials) {
        unawaited(
          _bridgeClient.updateSttConfig(
            provider: 'cloud',
            cloudBaseUrl: _sttConfig.normalizedBaseUrl,
            cloudModel: _sttConfig.trimmedModel,
            cloudApiKey: _sttConfig.trimmedApiKey.isEmpty
                ? null
                : _sttConfig.trimmedApiKey,
            language: _sttConfig.trimmedLanguage,
          ),
        );
      }
    }
    _persistSnapshot();
  }

  /// 拉取并按 decisionId 去重合并 Mac 端决策历史与当前活跃 Agent 列表
  Future<void> _syncRemoteHistoryAndAgents() async {
    final remote = await _bridgeClient.fetchDecisionHistory(limit: 30);
    if (remote == null || !mounted) return;
    await _enqueueSession(() {
      final added = _mergeRemoteResolutions(remote.resolutions);
      _updateState(() {
        _activeAgents
          ..clear()
          ..addAll(remote.activeAgents);
      });
      if (added.isNotEmpty) _persistSnapshot(confirmed: added);
    });
  }

  List<DecisionHistoryEntry> _mergeRemoteResolutions(
    List<RemoteDecisionHistoryItem> items,
  ) {
    if (items.isEmpty) return const [];
    final existingIds = _history.map((e) => e.decision.decisionId).toSet();
    final newlyAdded = <DecisionHistoryEntry>[];
    for (final item in items) {
      if (existingIds.contains(item.decision.decisionId)) continue;
      final entry = DecisionHistoryEntry.fromResolution(
        decision: item.decision,
        resolution: item.resolution,
      );
      // 断线期间由另一端完成的待办，仅在本机仍持有同一目标时结算一次。
      if (_snapshot.pendingDecisions.any((d) => d.decisionId == item.decision.decisionId &&
          d.expiresAt == item.decision.expiresAt) &&
          item.resolution.resolvedAt >= item.decision.createdAt &&
          item.resolution.resolvedAt < item.decision.expiresAt) {
        _snapshot = applyAction(_snapshot, ResolveDecisionAction(item.resolution), item.resolution.resolvedAt);
      }
      existingIds.add(item.decision.decisionId);
      newlyAdded.add(entry);
    }
    if (newlyAdded.isNotEmpty) {
      _history
        ..addAll(newlyAdded)
        ..sort((a, b) => b.resolvedAt.compareTo(a.resolvedAt));
      if (_history.length > 50) {
        _history.removeRange(50, _history.length);
      }
    }
    return newlyAdded;
  }

  void _handleMacBridgeEvent(MacBridgeEvent event) {
    // 与硬件恢复串行，先完成的一路已经消费的目标不再二次发奖。
    unawaited(_enqueueSession(() => _applyMacBridgeEvent(event)));
  }

  void _applyMacBridgeEvent(MacBridgeEvent event) {
    if (!mounted) return;
    switch (event) {
      case MacBridgeStateSyncedEvent():
        for (final decision in event.pendingDecisions) {
          _demoDecisionIds.remove(decision.decisionId);
        }
        final mergedHistory = _mergeRemoteResolutions(event.recentResolutions);
        _updateState(() {
          if (_bridgeConfig != null) {
            _bridgeConfig = _bridgeConfig!.copyWith(
              sttProvider: event.sttProvider,
            );
          }
          _activeAgents
            ..clear()
            ..addAll(event.activeAgents);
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
        if (mergedHistory.isNotEmpty) {
          unawaited(_saveCurrentSnapshot(mergedHistory));
        }
        final remotePet = event.petSnapshot;
        if (remotePet != null) {
          final applied = _applyRemotePetSnapshot(remotePet, announce: true);
          if (!applied) {
            _persistSnapshot(pushToBridge: false);
            final merged = mergeRemoteSnapshot(_snapshot, remotePet.snapshot);
            if (canonicalPetSyncKey(merged) !=
                canonicalPetSyncKey(remotePet.snapshot)) {
              _scheduleRemoteSnapshotSync();
            }
          }
        } else {
          _persistSnapshot();
        }

      case MacBridgePetSnapshotEvent(record: final record):
        _applyRemotePetSnapshot(record, announce: true);

      case MacBridgeDecisionCreatedEvent(decision: final decision):
        _demoDecisionIds.remove(decision.decisionId);
        final isHighRisk = decision.riskLevel == DecisionRiskLevel.high ||
            decision.riskLevel == DecisionRiskLevel.critical;
        _updateState(() {
          final existing = _snapshot.pendingDecisions
              .where((d) => d.decisionId != decision.decisionId)
              .toList();
          final next = _snapshot.copyWith(
            pendingDecisions: [decision, ...existing],
          );
          _snapshot = next.copyWith(expression: deriveExpression(next));
          _emitFx(
            isHighRisk ? PetFxKind.highRiskAlert : PetFxKind.alert,
            caption: isHighRisk ? '高危待拍板' : '等你拍板',
          );
        });
        HapticDirector.instance.play(
          isHighRisk
              ? PetHapticPattern.holdTickStrong
              : PetHapticPattern.petTap,
        );
        SoundDirector.instance.play(
          isHighRisk
              ? PetSoundCue.decisionHighRisk
              : PetSoundCue.decisionArrive,
        );
        _showWhisper(
          '收到 ${decision.source} 待拍板：${decision.title}',
          tone: isHighRisk ? WhisperTone.highRisk : WhisperTone.decision,
          action: WhisperAction(
            label: isHighRisk ? '去审阅' : '去拍板',
            onTap: () => _selectTab(PocketPetTab.inbox),
          ),
          targets: const [LinkageTarget.decisionBar, LinkageTarget.dockInbox],
        );
        _persistSnapshot();

      case MacBridgeDecisionResolvedEvent(
          decision: final decision,
          resolution: final resolution,
          deferredForMainScreen: final deferredForMainScreen,
        ):
        if (deferredForMainScreen) {
          _showWhisper(
            '背屏已将「${decision.title}」转回主屏审阅',
            tone: WhisperTone.decision,
            action: WhisperAction(
              label: '去审阅',
              onTap: () => _selectTab(PocketPetTab.inbox),
            ),
            targets: const [
              LinkageTarget.statusBadge,
              LinkageTarget.decisionBar,
              LinkageTarget.dockInbox,
            ],
          );
          return;
        }
        final stillPending = _snapshot.pendingDecisions.any(
          (d) => d.decisionId == resolution.decisionId &&
              d.createdAt == decision.createdAt && d.expiresAt == decision.expiresAt,
        );
        if (!stillPending || decision.decisionId != resolution.decisionId ||
            resolution.resolvedAt < decision.createdAt || resolution.resolvedAt >= decision.expiresAt ||
            _history.any((e) => e.decision.decisionId == resolution.decisionId)) {
          return;
        }
        final entry = DecisionHistoryEntry.fromResolution(
          decision: decision,
          resolution: resolution,
        );
        _updateState(() {
          final next = settleState(
            applyAction(_snapshot, ResolveDecisionAction(resolution), resolution.resolvedAt),
            DateTime.now().millisecondsSinceEpoch,
          );
          _maybeDetectPromotion(next);
          _snapshot = next;
          _history.insert(0, entry);
        });
        _persistSnapshot(confirmed: [entry]);

      case MacBridgeDecisionExpiredEvent(decisionId: final id):
        _updateState(() {
          final next = _snapshot.copyWith(
            pendingDecisions: _snapshot.pendingDecisions
                .where((d) => d.decisionId != id)
                .toList(),
          );
          _snapshot = next.copyWith(expression: deriveExpression(next));
        });
        _persistSnapshot();

      case MacBridgeAgentStatusEvent(
          agentBridge: final status,
          activeAgents: final agents,
        ):
        _updateState(() {
          if (agents != null) {
            _activeAgents
              ..clear()
              ..addAll(agents);
          }
          final next = _snapshot.copyWith(agentBridge: status);
          _snapshot = next.copyWith(expression: deriveExpression(next));
        });
        _persistSnapshot();

      case MacBridgeVoiceStateEvent(voice: final voice, intent: final intent):
        _updateState(() {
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

  Future<void> _handleSaveMacBridgeConfig(MacBridgeConfig config) async {
    _updateState(() => _bridgeConfig = config);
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
    _updateState(() {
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
    final nextCfg = (_bridgeConfig ??
            const MacBridgeConfig(
              baseUrl: '',
              bearerToken: '',
              enabled: false,
            ))
        .copyWith(sttProvider: normalized);
    _updateState(() => _bridgeConfig = nextCfg);
    unawaited(_repository.saveMacBridgeConfig(nextCfg));
    unawaited(_bridgeClient.updateVoiceConfig(sttProvider: normalized));
    _showWhisper(
      normalized == 'mlx_whisper'
          ? '已切换为 Mac 本地 mlx-whisper 离线转写'
          : '已切换为云端 Whisper API 转写',
    );
  }

  Future<({bool ok, String message})> _handleSaveAiModelConfig(
    AiModelConfig config, {
    bool clearApiKey = false,
  }) async {
    final nextConfig = clearApiKey ? config.copyWith(apiKey: '') : config;
    _updateState(() => _aiModelConfig = nextConfig);
    await _repository.saveAiModelConfig(nextConfig);

    if (_bridgeConnectionState == MacBridgeConnectionState.connected) {
      final synced = await _bridgeClient.updateAiConfig(
        baseUrl: nextConfig.normalizedBaseUrl,
        model: nextConfig.trimmedModel,
        apiKey: clearApiKey ? null : nextConfig.trimmedApiKey,
        clearApiKey: clearApiKey,
      );
      if (synced.ok) {
        _showWhisper(
          clearApiKey
              ? '已清除 AI 密钥并同步桌面连接器'
              : '已保存 AI 模型 ${nextConfig.trimmedModel} 并同步连接器',
          tone: WhisperTone.sync,
        );
        return (
          ok: true,
          message: clearApiKey
              ? '已清除本地与桌面连接器中的 API Key'
              : '已保存并同步至桌面连接器（${nextConfig.trimmedModel}）',
        );
      }
      return (
        ok: true,
        message: '本机配置已保存（桌面连接器同步未完成：${synced.message}）',
      );
    }

    _showWhisper(
      clearApiKey
          ? '已清除本机 AI 密钥'
          : (nextConfig.isReady
              ? '已启用直连 AI 模型 · ${nextConfig.trimmedModel}'
              : '已保存 AI 模型配置'),
      tone: WhisperTone.sync,
    );
    return (
      ok: true,
      message: clearApiKey
          ? '已清除本机 API Key'
          : (nextConfig.isReady
              ? '已保存并启用桌面直连 AI（${nextConfig.trimmedModel}）'
              : '已保存配置（启用开关后生效）'),
    );
  }

  Future<AiModelTestResult> _handleTestAiModelConfig(
    AiModelConfig config,
  ) async {
    if (_bridgeConnectionState == MacBridgeConnectionState.connected) {
      final res = await _bridgeClient.testAiConfig(
        baseUrl: config.normalizedBaseUrl,
        model: config.trimmedModel,
        apiKey: config.trimmedApiKey.isEmpty ? null : config.trimmedApiKey,
      );
      return AiModelTestResult(
        ok: res.ok,
        message: res.message,
        latencyMs: res.latencyMs,
        replyPreview: res.replyPreview,
      );
    }
    return _aiModelClient.testConnection(config);
  }

  Future<void> _handleRefreshSttModelStatus() async {
    final overrideDir = _sttConfig.trimmedModelDirOverride;
    final status = await _sttCoordinator.modelManager.inspectStatus(
      overrideDir: overrideDir.isNotEmpty ? overrideDir : null,
    );
    if (!mounted) return;
    _updateState(() => _sttModelStatus = status);
  }

  Future<({bool ok, String message})> _handleSaveSttConfig(
    SttConfig config, {
    bool clearApiKey = false,
  }) async {
    final nextConfig = clearApiKey ? config.copyWith(customApiKey: '') : config;
    _updateState(() => _sttConfig = nextConfig);
    await _repository.saveSttConfig(nextConfig);
    await _handleRefreshSttModelStatus();

    if (_bridgeConnectionState == MacBridgeConnectionState.connected &&
        (nextConfig.mode == SttMode.customOpenAi || clearApiKey)) {
      final synced = await _bridgeClient.updateSttConfig(
        provider: 'cloud',
        cloudBaseUrl: nextConfig.normalizedBaseUrl,
        cloudModel: nextConfig.trimmedModel,
        cloudApiKey: clearApiKey ? null : nextConfig.trimmedApiKey,
        clearApiKey: clearApiKey,
        language: nextConfig.trimmedLanguage,
      );
      if (synced.ok) {
        _showWhisper(
          clearApiKey
              ? '已清除 STT 密钥并同步桌面连接器'
              : '已保存语音识别配置并同步桌面连接器',
          tone: WhisperTone.sync,
        );
        return (
          ok: true,
          message: clearApiKey
              ? '已清除本机与桌面连接器中的 STT API Key'
              : '已保存并同步至桌面连接器（${nextConfig.trimmedModel}）',
        );
      }
    }

    final summary = nextConfig.summaryLabel(
      localModelReady: _sttModelStatus.ready,
    );
    _showWhisper(
      clearApiKey ? '已清除本机 STT 密钥' : '语音识别已切换为：$summary',
      tone: WhisperTone.sync,
    );
    return (
      ok: true,
      message: clearApiKey ? '已清除本机 STT API Key' : '已保存语音识别配置（$summary）',
    );
  }

  Future<SttTestResult> _handleTestSttConfig(SttConfig config) async {
    if (_bridgeConnectionState == MacBridgeConnectionState.connected &&
        config.trimmedApiKey.isEmpty &&
        !config.isLoopback) {
      final res = await _bridgeClient.testSttConfig(
        cloudBaseUrl: config.normalizedBaseUrl,
        cloudModel: config.trimmedModel,
        language: config.trimmedLanguage,
      );
      return SttTestResult(
        ok: res.ok,
        message: res.message,
        latencyMs: res.latencyMs,
      );
    }
    return _sttCoordinator.openAiClient.testConnection(config);
  }

  Future<({bool ok, String message})> _handleDownloadSttModel(
    SttModelMirror mirror,
  ) async {
    _sttCancelToken?.cancel();
    final token = SttDownloadCancelToken();
    _sttCancelToken = token;

    if (_sttConfig.modelDownloadMirror != mirror) {
      final updated = _sttConfig.copyWith(modelDownloadMirror: mirror);
      _updateState(() => _sttConfig = updated);
      unawaited(_repository.saveSttConfig(updated));
    }

    _sttDownloadProgress.value = SttModelDownloadProgress(
      receivedBytes: 0,
      totalBytes: SenseVoiceModelSpec.totalExpectedBytes,
      currentFileName: SenseVoiceModelSpec.modelFile.fileName,
      stageLabel: '正在连接下载源…',
    );

    try {
      final status = await _sttCoordinator.modelManager.downloadModel(
        mirror: mirror,
        onProgress: (progress) {
          if (mounted) {
            _sttDownloadProgress.value = progress;
          }
        },
        cancelToken: token,
      );
      if (!mounted) {
        return (ok: false, message: '页面已关闭');
      }
      _updateState(() => _sttModelStatus = status);
      _showWhisper('内置离线语音模型已下载并校验就绪', tone: WhisperTone.sync);
      return (ok: true, message: '离线模型已下载并完成 SHA-256 校验，可随时离线使用。');
    } on SttModelDownloadCancelledException {
      return (ok: false, message: '已取消下载离线语音模型。');
    } catch (err) {
      return (
        ok: false,
        message: '下载离线模型失败（可尝试切换国内/官方下载源）：$err',
      );
    } finally {
      if (_sttCancelToken == token) {
        _sttCancelToken = null;
      }
      _sttDownloadProgress.value = null;
    }
  }

  void _handleCancelSttModelDownload() {
    _sttCancelToken?.cancel();
  }

  Future<void> _handleDeleteSttModel() async {
    await _sttCoordinator.modelManager.deleteModel();
    await _handleRefreshSttModelStatus();
  }

  Future<({bool ok, String message})> _handleImportSttModelDir(
    String dirPath,
  ) async {
    try {
      final status = await _sttCoordinator.modelManager.importFromDirectory(
        dirPath,
      );
      final nextCfg = _sttConfig.copyWith(
        mode: SttMode.localSherpa,
        localModelDirOverride: status.directoryPath,
      );
      _updateState(() {
        _sttConfig = nextCfg;
        _sttModelStatus = status;
      });
      await _repository.saveSttConfig(nextCfg);
      return (ok: true, message: '已导入并校验本地离线模型目录（${status.formattedSizeMb}）');
    } catch (err) {
      return (ok: false, message: '导入目录失败：$err');
    }
  }

  /// 远程轮换 Mac 桥接 Bearer Token，并自动落盘到本机安全存储后无缝重连
  Future<({bool ok, String message})> _handleRotateMacBridgeToken() async {
    final current = _bridgeConfig;
    if (current == null || !current.isConfigured) {
      return (ok: false, message: '尚未配置 Mac 协同连接');
    }
    final rotated = await _bridgeClient.rotateBearerToken();
    if (rotated == null) {
      return (ok: false, message: '密钥轮换失败，请确认 Mac 桥接在线且当前密钥有效');
    }
    final nextConfig = current.copyWith(
      bearerToken: rotated.bearerToken,
      enabled: true,
    );
    await _handleSaveMacBridgeConfig(nextConfig);
    return (
      ok: true,
      message: '密钥已轮换并自动重连，其他旧设备需重新扫码配对',
    );
  }

  void _handleToggleMacBridge() {
    final cfg = _bridgeConfig;
    if (cfg != null && cfg.isConfigured) {
      final enable = !cfg.enabled;
      final updated = cfg.copyWith(enabled: enable);
      _updateState(() => _bridgeConfig = updated);
      unawaited(_repository.saveMacBridgeConfig(updated));
      if (enable) {
        unawaited(_bridgeClient.connect(updated));
      } else {
        unawaited(_bridgeClient.disconnect());
      }
      return;
    }

    final nextConnected = !_snapshot.agentBridge.connected;
    final now = DateTime.now().millisecondsSinceEpoch;
    _updateState(() {
      final next = _snapshot.copyWith(
        agentBridge: AgentBridgeStatus(
          connected: nextConnected,
          activeCount: nextConnected ? 1 : 0,
          workStartedAt: nextConnected ? now : null,
          currentTaskSummary: nextConnected ? 'Codex · 正在构建发布包' : null,
          earnedCoinsThisSession: _snapshot.agentBridge.earnedCoinsThisSession,
          updatedAt: now,
        ),
      );
      _snapshot = next.copyWith(expression: deriveExpression(next));
    });
    _persistSnapshot();
  }

  void _handleToggleSilentSubtitle(bool silent) {
    _updateState(() {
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
}
