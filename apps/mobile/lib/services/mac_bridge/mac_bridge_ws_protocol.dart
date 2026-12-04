part of '../mac_bridge_client.dart';

/// 负责 WebSocket 长连接、代次防抢占重连与下行实时事件解析
mixin _MacBridgeWsProtocolMixin on _MacBridgeClientBase {
  /// 使用当前配置建立 WebSocket 长连接（优先局域网，失败自动回退 Tailscale）
  Future<void> connect(MacBridgeConfig config) async {
    final myEpoch = ++_connectEpoch;
    _config = config;
    _reconnectTimer?.cancel();
    await _closeSocketOnly();
    if (_disposed || myEpoch != _connectEpoch) return;

    if (!config.isConfigured || !config.enabled) {
      _setState(MacBridgeConnectionState.disconnected);
      return;
    }

    _setState(
      _reconnectAttempt == 0
          ? MacBridgeConnectionState.connecting
          : MacBridgeConnectionState.reconnecting,
    );

    Object? lastErr;
    for (final candidateBase in _candidateBaseUrls(config)) {
      if (_disposed || myEpoch != _connectEpoch) return;
      try {
        final wsUri = _buildWsUri(candidateBase);
        final session = await _transport.connectWebSocket(
          uri: wsUri,
          headers: {'Authorization': 'Bearer ${config.bearerToken}'},
        );
        // 若握手期间已被更新代次的 connect / disconnect / dispose 抢占，立即关闭过期连接防孤儿泄漏
        if (_disposed || myEpoch != _connectEpoch) {
          await session.close();
          return;
        }
        await _closeSocketOnly();
        if (_disposed || myEpoch != _connectEpoch) {
          await session.close();
          return;
        }
        _ws = session;
        _activeBaseUrl = candidateBase;
        _reconnectAttempt = 0;
        AppLogger.instance.info(
          'bridge',
          'WebSocket 已连接桌面连接器',
          fields: {'baseUrl': candidateBase},
        );
        _setState(MacBridgeConnectionState.connected);

        _wsSub = session.messages.listen(
          _handleRawWsMessage,
          onError: (Object err) {
            if (myEpoch == _connectEpoch) {
              AppLogger.instance.warn(
                'bridge',
                'WebSocket 会话出错，准备重连',
                error: err,
                fields: {'baseUrl': candidateBase},
              );
              _scheduleReconnect('连接中断，正在尝试重连');
            }
          },
          onDone: () {
            if (myEpoch == _connectEpoch) {
              AppLogger.instance.warn(
                'bridge',
                'WebSocket 连接已关闭，准备重连',
                fields: {'baseUrl': candidateBase},
              );
              _scheduleReconnect('连接已断开，正在尝试重连');
            }
          },
        );
        return;
      } catch (err) {
        lastErr = err;
        AppLogger.instance.warn(
          'bridge',
          '尝试连接桌面连接器候选地址失败',
          error: err,
          fields: {'baseUrl': candidateBase},
        );
      }
    }

    if (_disposed || myEpoch != _connectEpoch) return;
    _scheduleReconnect(_friendlyError(lastErr));
  }

  /// 主动断开连接并停止自动重连
  Future<void> disconnect() async {
    _connectEpoch++;
    _reconnectTimer?.cancel();
    _reconnectAttempt = 0;
    await _closeSocketOnly();
    _setState(MacBridgeConnectionState.disconnected);
  }

  void _handleRawWsMessage(String raw) {
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(raw) as Map<String, dynamic>;
    } catch (err) {
      AppLogger.instance.warn('bridge', '解析 WebSocket 下行 JSON 失败', error: err);
      return;
    }

    final type = msg['type'] as String?;
    switch (type) {
      case 'bridge.state':
        final payload = msg['payload'] as Map<String, dynamic>?;
        if (payload == null) return;
        final voiceCfg = payload['voiceConfig'] as Map<String, dynamic>?;
        final rawAgents = (payload['activeAgents'] as List<dynamic>?) ?? const [];
        final rawRecent =
            (payload['recentResolutions'] as List<dynamic>?) ?? const [];
        onEvent?.call(
          MacBridgeStateSyncedEvent(
            agentBridge: AgentBridgeStatus.fromJson(
              payload['agentBridge'] as Map<String, dynamic>,
            ),
            pendingDecisions: (payload['pendingDecisions'] as List<dynamic>)
                .map((e) => PendingDecision.fromJson(e as Map<String, dynamic>))
                .toList(),
            voice: VoiceState.fromJson(payload['voice'] as Map<String, dynamic>),
            sttProvider: (voiceCfg?['sttProvider'] as String?) ?? 'cloud',
            silentSubtitleOnly:
                (voiceCfg?['silentSubtitleOnly'] as bool?) ?? true,
            activeAgents: rawAgents
                .whereType<Map<String, dynamic>>()
                .map(ActiveAgentInfo.fromJson)
                .toList(growable: false),
            recentResolutions: rawRecent
                .whereType<Map<String, dynamic>>()
                .map(RemoteDecisionHistoryItem.fromJson)
                .toList(growable: false),
            petSnapshot: RemotePetSnapshotRecord.tryFromJson(
              payload['petSnapshot'] as Map<String, dynamic>?,
            ),
          ),
        );

      case 'pet.snapshot':
        final record = RemotePetSnapshotRecord.tryFromJson(
          msg['record'] as Map<String, dynamic>?,
        );
        if (record != null) {
          onEvent?.call(MacBridgePetSnapshotEvent(record));
        }

      case 'decision.created':
        final rawDec = msg['decision'] as Map<String, dynamic>?;
        if (rawDec == null) return;
        onEvent?.call(
          MacBridgeDecisionCreatedEvent(PendingDecision.fromJson(rawDec)),
        );

      case 'decision.resolved':
        final record = msg['record'] as Map<String, dynamic>?;
        if (record == null) return;
        onEvent?.call(
          MacBridgeDecisionResolvedEvent(
            decision: PendingDecision.fromJson(
              record['decision'] as Map<String, dynamic>,
            ),
            resolution: DecisionResolution.fromJson(
              record['resolution'] as Map<String, dynamic>,
            ),
            deferredForMainScreen:
                (msg['deferredForMainScreen'] as bool?) ?? false,
          ),
        );

      case 'decision.expired':
        final id = msg['decisionId'] as String?;
        if (id != null && id.isNotEmpty) {
          onEvent?.call(MacBridgeDecisionExpiredEvent(id));
        }

      case 'agent.status':
        final rawStatus = msg['agentBridge'] as Map<String, dynamic>?;
        if (rawStatus == null) return;
        final rawAgents = msg['activeAgents'] as List<dynamic>?;
        onEvent?.call(
          MacBridgeAgentStatusEvent(
            AgentBridgeStatus.fromJson(rawStatus),
            activeAgents: rawAgents
                ?.whereType<Map<String, dynamic>>()
                .map(ActiveAgentInfo.fromJson)
                .toList(growable: false),
          ),
        );

      case 'voice.state':
        final rawVoice = msg['voice'] as Map<String, dynamic>?;
        if (rawVoice == null) return;
        final voice = VoiceState.fromJson(rawVoice);
        final rawIntent = msg['intent'] as Map<String, dynamic>?;
        onEvent?.call(
          MacBridgeVoiceStateEvent(
            voice,
            intent: rawIntent == null
                ? null
                : VoiceIntentOutcome.fromRemoteJson(
                    rawIntent,
                    fallbackTranscript: voice.transcript ?? '',
                  ),
          ),
        );
    }
  }

  void _scheduleReconnect(String reason) {
    if (_disposed) return;
    final cfg = _config;
    if (cfg == null || !cfg.isConfigured || !cfg.enabled) {
      _setState(MacBridgeConnectionState.disconnected);
      return;
    }
    _ws = null;
    _wsSub?.cancel();
    _wsSub = null;
    _setState(MacBridgeConnectionState.reconnecting, error: reason);

    final delaySec = math.min(15, 1 << math.min(_reconnectAttempt, 4));
    _reconnectAttempt++;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(seconds: delaySec), () {
      if (!_disposed && _config != null) {
        unawaited(connect(_config!));
      }
    });
  }

  Future<void> _closeSocketOnly() async {
    await _wsSub?.cancel();
    _wsSub = null;
    try {
      await _ws?.close();
    } catch (_) {
      // 忽略关闭异常
    }
    _ws = null;
  }

  Uri _buildWsUri(String httpBase) {
    final parsed = Uri.parse(httpBase);
    final scheme = parsed.scheme == 'https' ? 'wss' : 'ws';
    return parsed.replace(scheme: scheme, path: '/ws');
  }
}
