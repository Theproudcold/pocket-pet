part of 'living_room_screen.dart';

/// 负责设备校准、音效/触感开关、应用更新检查、诊断日志管理与设置视图数据拼装
extension _SettingsDiagnosticsCoordinator on _LivingRoomScreenState {
  /// 统一构建设置主屏与快捷向导弹窗共享的单一视图快照，避免双份构造透传
  SettingsViewData _buildSettingsViewData({bool? isActive}) => SettingsViewData(
        isActive: isActive ?? (_currentTab == PocketPetTab.settings),
        isDesktopMode: _isDesktopHost,
        desktopCoexistenceSupported: _supportsIndependentPetWindow,
        desktopMiniMode: _supportsIndependentPetWindow
            ? _desktopPetWindowVisible
            : _desktopMiniMode,
        desktopAlwaysOnTop: _supportsIndependentPetWindow
            ? _desktopPetPrefs.petAlwaysOnTop
            : _desktopAlwaysOnTop,
        desktopPetPreferences: _desktopPetPrefs,
        onToggleDesktopMiniMode: _isDesktopHost
            ? () => unawaited(_handleToggleDesktopMiniMode())
            : null,
        onToggleDesktopAlwaysOnTop: _isDesktopHost
            ? (v) => unawaited(
                  _handleToggleDesktopAlwaysOnTop(
                    v,
                    target: _supportsIndependentPetWindow ? 'pet' : null,
                  ),
                )
            : null,
        onUpdateDesktopPetPreferences: _isDesktopHost
            ? (prefs) => _handleUpdateDesktopPetPreferences(prefs)
            : null,
        onTeleportDesktopPet:
            _isDesktopHost ? _handleTeleportDesktopPet : null,
        onAutoDiscoverLocalBridge:
            _isDesktopHost ? _handleAutoDiscoverLocalBridge : null,
        onOpenBridgeConsole: _handleOpenBridgeConsole,
        onSyncPetSnapshotNow: _handleSyncPetSnapshotNow,
        onFetchBridgeIntegrations: _bridgeClient.fetchIntegrations,
        onApplyBridgeIntegration: _bridgeClient.applyIntegration,
        onInstallDesktopService: _bridgeClient.installDesktopService,
        onUninstallDesktopService: _bridgeClient.uninstallDesktopService,
        aiModelConfig: _aiModelConfig,
        onSaveAiModelConfig: _handleSaveAiModelConfig,
        onTestAiModelConfig: _handleTestAiModelConfig,
        onFetchBridgeAiConfig: _bridgeClient.fetchAiConfig,
        onDiscoverAiProviders: _handleDiscoverAiProviders,
        sttConfig: _sttConfig,
        sttModelStatus: _sttModelStatus,
        sttDownloadProgressListenable: _sttDownloadProgress,
        onSaveSttConfig: _handleSaveSttConfig,
        onTestSttConfig: _handleTestSttConfig,
        onDownloadSttModel: _handleDownloadSttModel,
        onCancelSttModelDownload: _handleCancelSttModelDownload,
        onDeleteSttModel: _handleDeleteSttModel,
        onImportSttModelDir: _handleImportSttModelDir,
        onRefreshSttModelStatus: _handleRefreshSttModelStatus,
        onFetchBridgeSttConfig: _bridgeClient.fetchSttConfig,
        onFetchPairingDetails: _bridgeClient.fetchPairingDetails,
        onRunBridgeQuickstart:
            _isDesktopHost ? _handleRunBridgeQuickstart : null,
        onFetchApprovalRules: _bridgeClient.fetchApprovalRules,
        onCreateApprovalRule: _bridgeClient.createApprovalRule,
        onToggleApprovalRule: (ruleId, enabled) =>
            _bridgeClient.updateApprovalRule(ruleId, enabled: enabled),
        onDeleteApprovalRule: _bridgeClient.deleteApprovalRule,
        latestUpdateResult: _latestUpdateResult,
        onCheckAppUpdate: _handleCheckAppUpdate,
        onOpenExternalUrl: _handleOpenExternalUrl,
        debugLogEnabled: _debugLogEnabled,
        onToggleDebugLog: _handleToggleDebugLog,
        onExportDiagnosticBundle: _handleExportDiagnosticBundle,
        onCopyDiagnosticSummary: _handleCopyDiagnosticSummary,
        onRevealDiagnosticFile: _handleRevealDiagnosticFile,
        onClearDiagnosticLogs: _handleClearDiagnosticLogs,
        onLoadDiagnosticLogs: _handleLoadDiagnosticLogs,
        snapshot: _snapshot,
        iosLiveActivityEnabled: _iosLiveActivityEnabled,
        hapticsEnabled: _hapticsEnabled,
        capabilities: _capabilities,
        notificationPreferences: _notificationPrefs,
        notificationPermission: _notificationPermission,
        scheduledNotifications: _scheduledNotifications,
        onUpdateNotificationPreferences: _handleUpdateNotificationPreferences,
        onRequestNotificationPermission: _handleRequestNotificationPermission,
        onSendTestNotification: _handleSendTestNotification,
        onSendBandTestNotification: _handleSendBandTestNotification,
        onUpdateCalibration: _handleUpdateCalibration,
        onToggleIosLiveActivity: _handleToggleIosLiveActivity,
        onToggleHaptics: _handleToggleHaptics,
        soundPreferences: _soundPrefs,
        onUpdateSoundPreferences: _handleUpdateSoundPreferences,
        randomActionsEnabled: _petRandomActionsEnabled,
        onToggleRandomActions: _handleToggleRandomActions,
        onToggleMacBridge: _handleToggleMacBridge,
        macBridgeConfig: _bridgeConfig,
        macBridgeConnectionState: _bridgeConnectionState,
        macBridgeError: _bridgeError,
        onSaveMacBridgeConfig: _handleSaveMacBridgeConfig,
        onProbeMacBridge: _bridgeClient.probe,
        onFetchMacBridgeDiagnostics: _bridgeClient.fetchDiagnostics,
        onRotateMacBridgeToken: _handleRotateMacBridgeToken,
        onDisconnectMacBridge: _handleDisconnectMacBridge,
        onSwitchSttProvider: _handleSwitchSttProvider,
        onToggleSilentSubtitle: _handleToggleSilentSubtitle,
        onRenamePet: _handleRenamePet,
        rivAssetManifest: _rivAssetManifest,
        onExportBackupJson: _handleExportBackupJson,
        onRestoreBackupJson: _handleRestoreBackupJson,
        onPetTap: () => _dispatch(
          const PetTapAction(),
          whisper: '${_snapshot.pet.name}蹭了蹭你 · 心情 +6',
        ),
        petFxTrigger: _fxTrigger,
        onFastForwardHours: _handleFastForward,
        onInjectDemoDecision: _handleInjectDemoDecision,
        onExportRearScreen: (cal, {required preferShizuku, slotId}) =>
            _repository.exportRearScreenPackage(
          cal,
          preferShizuku: preferShizuku,
          slotId: slotId,
        ),
      );

  Future<AppUpdateCheckResult> _handleCheckAppUpdate() async {
    final platformName = switch (defaultTargetPlatform) {
      TargetPlatform.android => 'android',
      TargetPlatform.iOS => 'ios',
      TargetPlatform.macOS => 'macos',
      TargetPlatform.windows => 'windows',
      TargetPlatform.linux => 'linux',
      TargetPlatform.fuchsia => 'unknown',
    };
    final result = await _updateService.checkForUpdate(platform: platformName);
    if (mounted) {
      _updateState(() => _latestUpdateResult = result);
    }
    return result;
  }

  Future<bool> _handleOpenExternalUrl(String url) async {
    return NativeBridge.instance.openExternalUrl(url);
  }

  DiagnosticBundleContext _buildDiagnosticContext() => DiagnosticBundleContext(
        capabilities: _capabilities,
        snapshot: _snapshot,
        rivAssetManifest: _rivAssetManifest,
        bridgeConnectionState: _bridgeConnectionState,
        bridgeConfig: _bridgeConfig,
        bridgeError: _bridgeError,
        clientDeviceId: _clientDeviceId,
        fetchRemoteBridgeBundle:
            _bridgeConnectionState == MacBridgeConnectionState.connected
                ? _bridgeClient.fetchDiagnosticExport
                : null,
      );

  Future<void> _handleToggleDebugLog(bool enabled) async {
    if (mounted) {
      _updateState(() => _debugLogEnabled = enabled);
    }
    AppLogger.instance.setDebugEnabled(enabled);
    await _repository.saveDebugLogEnabled(enabled);
    if (_bridgeConnectionState == MacBridgeConnectionState.connected) {
      unawaited(
        _bridgeClient.setRemoteLogLevel(enabled ? 'debug' : 'info'),
      );
    }
  }

  Future<DiagnosticExportResult> _handleExportDiagnosticBundle({
    bool includeRemoteBridge = true,
  }) async {
    return _diagnosticService.exportBundleToDevice(
      _buildDiagnosticContext(),
      includeRemoteBridge: includeRemoteBridge,
      preferShareSheet: defaultTargetPlatform == TargetPlatform.iOS,
    );
  }

  Future<void> _handleCopyDiagnosticSummary({
    bool includeRemoteBridge = true,
  }) async {
    await _diagnosticService.copySummaryToClipboard(
      _buildDiagnosticContext(),
      includeRemoteBridge: includeRemoteBridge,
    );
  }

  Future<bool> _handleRevealDiagnosticFile(String filePath) async {
    return NativeBridge.instance.revealFileInExplorer(filePath);
  }

  Future<void> _handleClearDiagnosticLogs() async {
    await AppLogger.instance.clear();
    await NativeBridge.instance.clearNativeLogs();
  }

  Future<List<AppLogEntry>> _handleLoadDiagnosticLogs() async {
    final results = await Future.wait<Object?>([
      AppLogger.instance.listEntries(limit: 200, includePersisted: true),
      NativeBridge.instance.readNativeLogs(limit: 120),
    ]);
    final flutterEntries = results[0] as List<AppLogEntry>;
    final rawNative = results[1] as List<Map<String, dynamic>>;
    final merged = List<AppLogEntry>.from(flutterEntries);
    for (final raw in rawNative) {
      final parsed = AppLogEntry.tryFromJson(raw);
      if (parsed != null) {
        merged.add(parsed);
      }
    }
    merged.sort((a, b) => b.ts.compareTo(a.ts));
    return merged;
  }

  void _handleUpdateCalibration(RearScreenCalibration cal) {
    final privacyChanged = cal.showTaskDetails != _snapshot.calibration.showTaskDetails;
    _updateState(() => _snapshot = _snapshot.copyWith(calibration: cal));
    if (privacyChanged) {
      // 隐私开关不等待校准滑块的防抖，也不单独触发向电脑同步。
      _calibrationPersistTimer?.cancel();
      _calibrationPersistTimer = null;
      _persistSnapshot(pushToBridge: false);
    } else {
      _scheduleCalibrationPersist();
    }
  }

  void _handleToggleIosLiveActivity(bool enabled) {
    _updateState(() => _iosLiveActivityEnabled = enabled);
    unawaited(
      NativeBridge.instance.syncIosLiveActivity(
        enabled: enabled,
        snapshot: _snapshot,
      ),
    );
  }

  void _handleToggleHaptics(bool enabled) {
    _updateState(() {
      _hapticsEnabled = enabled;
      HapticDirector.instance.enabled = enabled;
    });
    if (enabled) {
      HapticDirector.instance.play(PetHapticPattern.petTap);
    }
  }

  void _handleUpdateSoundPreferences(SoundPreferences prefs) {
    if (prefs == _soundPrefs) return;
    _updateState(() => _soundPrefs = prefs);
    SoundDirector.instance.updatePreferences(prefs);
    unawaited(_repository.saveSoundPreferences(prefs));
  }
}
