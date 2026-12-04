part of 'living_room_screen.dart';

/// 负责桌面自由桌宠（双窗并存与单窗回落）、拖拽、全局视线追踪、漫步调度、传送门与自主随机动作
extension _DesktopPetCoordinator on _LivingRoomScreenState {
  void _onWhisperChangedForOverlay() {
    if (!mounted ||
        !_supportsIndependentPetWindow ||
        !_desktopPetWindowVisible) {
      return;
    }
    _schedulePushDesktopPetOverlayState();
  }

  void _schedulePushDesktopPetOverlayState() {
    if (!_supportsIndependentPetWindow ||
        !_desktopPetWindowVisible ||
        _overlayPushScheduled) {
      return;
    }
    _overlayPushScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _overlayPushScheduled = false;
      if (!mounted ||
          !_supportsIndependentPetWindow ||
          !_desktopPetWindowVisible) {
        return;
      }
      _pushDesktopPetOverlayStateNow();
    });
  }

  void _pushDesktopPetOverlayStateNow({bool force = false}) {
    if (!_supportsIndependentPetWindow || !_desktopPetWindowVisible) return;
    final whisper = _choreographer.whisper.value;
    final payload = DesktopPetOverlayStatePayload(
      snapshot: _snapshot,
      preferences: _desktopPetPrefs,
      alwaysOnTop: _desktopPetPrefs.petAlwaysOnTop,
      workbenchVisible: _desktopWorkbenchVisible,
      randomActionsEnabled: _petRandomActionsEnabled,
      hapticsEnabled: _hapticsEnabled,
      soundPreferences: _soundPrefs,
      notificationPreferences: _notificationPrefs,
      whisperMessage: whisper.visible ? whisper.message : null,
      whisperTone: whisper.tone,
      whisperRevision: whisper.revision,
      fxTrigger: _fxTrigger,
    );
    final signature = jsonEncode(payload.toJson());
    if (!force && signature == _lastPushedOverlaySignature) return;
    _lastPushedOverlaySignature = signature;
    unawaited(NativeBridge.instance.pushDesktopPetOverlayState(payload));
  }

  void _setDesktopPetWindowVisible(
    bool visible, {
    required bool syncNativeWindow,
    bool announce = true,
  }) {
    final prevVisible = _desktopPetWindowVisible;
    final nextPrefs = _desktopPetPrefs.copyWith(petWindowVisible: visible);
    _updateState(() {
      _desktopPetWindowVisible = visible;
      _desktopPetPrefs = nextPrefs;
      if (visible) {
        _lastPushedOverlaySignature = null;
      }
    });
    unawaited(_repository.saveDesktopPetPreferences(nextPrefs));
    if (syncNativeWindow) {
      unawaited(
        NativeBridge.instance.setDesktopPetVisible(
          visible: visible,
          petScale: nextPrefs.petScale,
          petAlwaysOnTop: nextPrefs.petAlwaysOnTop,
        ),
      );
    }
    if (visible) {
      _pushDesktopPetOverlayStateNow(force: true);
      if (announce && !prevVisible) {
        _showWhisper(
          '自由桌宠已放出，可与控制台同时使用~ 拖我可放到屏幕任意位置',
          tone: WhisperTone.calm,
        );
      }
    } else if (announce && prevVisible) {
      _showWhisper('已收起桌面自由桌宠', tone: WhisperTone.calm);
    }
  }

  /// 处理独立透明桌宠副引擎回传的用户交互事件（拍拍、照料、拍板、打开控制台/信箱/语音等）
  void _handleDesktopPetOverlayEvent(DesktopPetOverlayEvent event) {
    if (!mounted) return;
    switch (event) {
      case DesktopPetOverlayReadyEvent():
        _lastPushedOverlaySignature = null;
        if (_desktopPetWindowVisible) {
          _pushDesktopPetOverlayStateNow(force: true);
        }
      case DesktopPetOverlayTapSettledEvent(comboCount: final combo):
        _handlePetTapSettled(combo);
      case DesktopPetOverlayComboMilestoneEvent(count: final count):
        if (count >= 99 && count % 50 == 0) {
          _showWhisper(
            '${_snapshot.pet.name}满格心动 ×$count',
            tone: WhisperTone.celebrate,
            targets: const [LinkageTarget.levelStrip],
          );
        }
      case DesktopPetOverlayComboEndEvent(finalCount: final finalCount):
        _handleComboEnd(finalCount);
      case DesktopPetOverlayCareActionEvent(action: final action):
        _handleDesktopPetCareAction(action);
      case DesktopPetOverlayResolveDecisionEvent(
          decisionId: final decisionId,
          resolution: final resolution,
        ):
        PendingDecision? target;
        for (final d in _snapshot.pendingDecisions) {
          if (d.decisionId == decisionId) {
            target = d;
            break;
          }
        }
        if (target != null) {
          _handleResolveDecision(target, resolution);
        }
      case DesktopPetOverlayOpenWorkbenchEvent():
        _updateState(() => _desktopWorkbenchVisible = true);
        unawaited(NativeBridge.instance.showDesktopWorkbench());
      case DesktopPetOverlayOpenInboxEvent():
        _updateState(() => _desktopWorkbenchVisible = true);
        unawaited(NativeBridge.instance.showDesktopWorkbench());
        _selectTab(PocketPetTab.inbox);
      case DesktopPetOverlayOpenVoiceEvent():
        _updateState(() => _desktopWorkbenchVisible = true);
        unawaited(NativeBridge.instance.showDesktopWorkbench());
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _openVoiceOverlay();
        });
      case DesktopPetOverlayToggleRoamingEvent():
        _handleUpdateDesktopPetPreferences(
          _desktopPetPrefs.copyWith(
            roamingEnabled: !_desktopPetPrefs.roamingEnabled,
          ),
          whisper: !_desktopPetPrefs.roamingEnabled
              ? '开始在屏幕上自由漫步啦~'
              : '已暂停自主漫步',
        );
      case DesktopPetOverlayRequestContextMenuEvent():
        unawaited(_handleOpenDesktopPetContextMenu());
      case DesktopPetOverlayHidePetEvent():
        _setDesktopPetWindowVisible(
          false,
          syncNativeWindow: true,
          announce: true,
        );
    }
  }

  /// 响应 macOS 顶部菜单栏、关闭窗口与原生 QQ 宠物右键菜单指令
  void _handleDesktopCommand(String command) {
    if (!mounted) return;
    switch (command) {
      case 'pet_visible_on':
        if (_supportsIndependentPetWindow) {
          _setDesktopPetWindowVisible(
            true,
            syncNativeWindow: false,
            announce: false,
          );
        } else {
          _applyDesktopPetModeLocal(enabled: true, syncNativeWindow: false);
        }
      case 'pet_visible_off':
        if (_supportsIndependentPetWindow) {
          _setDesktopPetWindowVisible(
            false,
            syncNativeWindow: false,
            announce: false,
          );
        } else {
          _applyDesktopPetModeLocal(enabled: false, syncNativeWindow: false);
        }
      case 'workbench_shown':
        _updateState(() => _desktopWorkbenchVisible = true);
      case 'workbench_hidden':
        _updateState(() => _desktopWorkbenchVisible = false);
      case 'open_workbench':
        _updateState(() => _desktopWorkbenchVisible = true);
        if (!_supportsIndependentPetWindow && _desktopMiniMode) {
          _applyDesktopPetModeLocal(enabled: false, syncNativeWindow: false);
        }
      case 'window_mode_pet':
      case 'window_mode_mini':
        if (_supportsIndependentPetWindow) {
          _setDesktopPetWindowVisible(
            true,
            syncNativeWindow: false,
            announce: false,
          );
        } else {
          _applyDesktopPetModeLocal(enabled: true, syncNativeWindow: false);
        }
      case 'window_mode_standard':
        if (_supportsIndependentPetWindow) {
          _updateState(() => _desktopWorkbenchVisible = true);
        } else {
          _applyDesktopPetModeLocal(enabled: false, syncNativeWindow: false);
        }
      case 'pet_always_on_top_on':
        _updateState(() {
          _desktopPetPrefs = _desktopPetPrefs.copyWith(petAlwaysOnTop: true);
          if (!_supportsIndependentPetWindow && _desktopMiniMode) {
            _desktopAlwaysOnTop = true;
          }
        });
        unawaited(_repository.saveDesktopPetPreferences(_desktopPetPrefs));
        _schedulePushDesktopPetOverlayState();
      case 'pet_always_on_top_off':
        _updateState(() {
          _desktopPetPrefs = _desktopPetPrefs.copyWith(petAlwaysOnTop: false);
          if (!_supportsIndependentPetWindow && _desktopMiniMode) {
            _desktopAlwaysOnTop = false;
          }
        });
        unawaited(_repository.saveDesktopPetPreferences(_desktopPetPrefs));
        _schedulePushDesktopPetOverlayState();
      case 'workbench_always_on_top_on':
        _updateState(() {
          _desktopStandardAlwaysOnTop = true;
          _desktopAlwaysOnTop = true;
        });
      case 'workbench_always_on_top_off':
        _updateState(() {
          _desktopStandardAlwaysOnTop = false;
          _desktopAlwaysOnTop = false;
        });
      case 'always_on_top_on':
        _updateState(() {
          _desktopAlwaysOnTop = true;
          if (_desktopMiniMode) {
            _desktopPetPrefs = _desktopPetPrefs.copyWith(petAlwaysOnTop: true);
          } else {
            _desktopStandardAlwaysOnTop = true;
          }
        });
        unawaited(_repository.saveDesktopPetPreferences(_desktopPetPrefs));
      case 'always_on_top_off':
        _updateState(() {
          _desktopAlwaysOnTop = false;
          if (_desktopMiniMode) {
            _desktopPetPrefs = _desktopPetPrefs.copyWith(petAlwaysOnTop: false);
          } else {
            _desktopStandardAlwaysOnTop = false;
          }
        });
        unawaited(_repository.saveDesktopPetPreferences(_desktopPetPrefs));
      case 'pet_roam_on':
        _handleUpdateDesktopPetPreferences(
          _desktopPetPrefs.copyWith(roamingEnabled: true),
          whisper: '桌宠自主漫步已开启',
        );
      case 'pet_roam_off':
        _handleUpdateDesktopPetPreferences(
          _desktopPetPrefs.copyWith(roamingEnabled: false),
          whisper: '已暂停自主漫步，会乖乖待在这里',
        );
      case 'pet_follow_cursor_on':
        _handleUpdateDesktopPetPreferences(
          _desktopPetPrefs.copyWith(followCursor: true),
          whisper: '目光会跟着你的光标走喔',
        );
      case 'pet_follow_cursor_off':
        _handleUpdateDesktopPetPreferences(
          _desktopPetPrefs.copyWith(followCursor: false),
          whisper: '已关闭全局目光追随',
        );
      case 'pet_feed':
        _handleDesktopPetCareAction(const FeedAction());
      case 'pet_snack':
        _handleDesktopPetCareAction(const SnackAction());
      case 'pet_clean':
        _handleDesktopPetCareAction(const CleanAction());
      case 'pet_medicine':
        _handleDesktopPetCareAction(const MedicineAction());
      case 'pet_collect_coins':
        _handleDesktopPetCareAction(const CollectCoinsAction());
      case 'pet_activity_cancel':
        _handleCareAction(const CancelActivityAction());
      case 'open_inbox':
        if (!_supportsIndependentPetWindow && _desktopMiniMode) {
          _applyDesktopPetModeLocal(enabled: false, syncNativeWindow: true);
        }
        _selectTab(PocketPetTab.inbox);
      case 'open_settings':
        if (!_supportsIndependentPetWindow && _desktopMiniMode) {
          _applyDesktopPetModeLocal(enabled: false, syncNativeWindow: true);
        }
        _selectTab(PocketPetTab.settings);
      case 'open_voice':
        if (!_supportsIndependentPetWindow && _desktopMiniMode) {
          _applyDesktopPetModeLocal(enabled: false, syncNativeWindow: true);
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _openVoiceOverlay();
        });
      case 'open_archive':
        if (!_supportsIndependentPetWindow && _desktopMiniMode) {
          _applyDesktopPetModeLocal(enabled: false, syncNativeWindow: true);
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_openGrowthArchive());
        });
      case 'open_console':
        unawaited(_handleOpenBridgeConsole());
      default:
        if (command.startsWith('pet_roam_style:')) {
          final raw = command.substring('pet_roam_style:'.length);
          final style = DesktopRoamingStyle.fromWire(raw);
          _handleUpdateDesktopPetPreferences(
            _desktopPetPrefs.copyWith(
              roamingEnabled: true,
              roamingStyle: style,
            ),
            whisper: '漫步方式：${style.label}',
          );
        } else if (command.startsWith('pet_scale:')) {
          final parsed = double.tryParse(
            command.substring('pet_scale:'.length),
          );
          if (parsed != null) {
            final preset = DesktopPetScalePreset.fromScale(parsed);
            _handleUpdateDesktopPetPreferences(
              _desktopPetPrefs.copyWith(petScale: preset.scale),
              whisper: '桌宠体型已调整为${preset.label}',
            );
          }
        } else if (command.startsWith('pet_teleport:')) {
          final anchor = command.substring('pet_teleport:'.length);
          _handleTeleportDesktopPet(anchor);
        } else if (command.startsWith('pet_teleport_arrive:')) {
          final anchor = command.substring('pet_teleport_arrive:'.length);
          _handleTeleportDesktopPet(anchor, arriveOnly: true);
        } else if (command.startsWith('pet_trick:')) {
          _performDesktopPetTrick(command.substring('pet_trick:'.length));
        } else if (command.startsWith('pet_activity:')) {
          _startDesktopPetActivity(command.substring('pet_activity:'.length));
        }
    }
  }

  void _recordAutonomousActionId(String id) {
    _recentAutonomousActionIds.remove(id);
    _recentAutonomousActionIds.add(id);
    while (_recentAutonomousActionIds.length > 4) {
      _recentAutonomousActionIds.removeAt(0);
    }
  }

  void _performDesktopPetTrick(String trickKey) {
    final action = trickKey == 'random'
        ? PetAutonomyEngine.pickRandomTrick(
            random: _roamRandom,
            recentIds: _recentAutonomousActionIds,
          )
        : (PetAutonomyEngine.findById(trickKey) ??
            PetAutonomyEngine.trickCatalog.first);
    _recordAutonomousActionId(action.id);
    final cue = switch (action.reaction) {
      PetReactionKind.dance ||
      PetReactionKind.roll ||
      PetReactionKind.twirl =>
        PetSoundCue.petCombo,
      PetReactionKind.toss => PetSoundCue.coinDrop,
      _ => PetSoundCue.petTap,
    };
    SoundDirector.instance.play(cue);
    HapticDirector.instance.play(PetHapticPattern.petTap);
    _updateState(() {
      _emitFx(
        action.fxKind,
        caption: action.caption,
        reaction: action.reaction,
        faceOverride: action.face,
        faceDurationMs: action.faceDurationMs,
        showFxOverlay: action.showFxOverlay,
      );
    });
    _showWhisper(action.whisper, tone: WhisperTone.calm);
  }

  void _startDesktopPetActivity(String kind) {
    switch (kind) {
      case 'work':
        _handleCareAction(
          const StartActivityAction(
            activityType: PetActivityType.working,
            label: '咖啡馆安静打工中',
            durationHours: 2,
          ),
        );
      case 'study':
        _handleCareAction(
          const StartActivityAction(
            activityType: PetActivityType.studying,
            label: '窗边安静学习中',
            durationHours: 2,
          ),
        );
      case 'travel':
        _handleCareAction(
          const StartActivityAction(
            activityType: PetActivityType.traveling,
            label: '轻装出门小旅行',
            durationHours: 3,
          ),
        );
    }
  }

  /// 桌宠浮窗上的照料入口：缺货时在气泡温和提醒，不强行切走桌宠形态
  void _handleDesktopPetCareAction(PetAction action) {
    final (outOfStock, hint) = switch (action) {
      FeedAction() => (_snapshot.inventory.food <= 0, '正餐用完啦，点「工作台」去商场补货~'),
      SnackAction() => (_snapshot.inventory.snack <= 0, '零食吃光啦，点「工作台」去商场补货~'),
      MedicineAction() => (
          _snapshot.inventory.medicine <= 0,
          '药剂用完啦，点「工作台」去商场补货~',
        ),
      _ => (false, ''),
    };
    if (outOfStock) {
      _showWhisper(hint, tone: WhisperTone.notice);
      return;
    }
    _handleCareAction(action);
  }

  Future<void> _handleOpenDesktopPetContextMenu() async {
    final pet = _snapshot.pet;
    final stats = _snapshot.stats;
    final summary =
        '${pet.name} · LV.${pet.level} · 饱食 ${stats.hunger}% · 心情 ${stats.mood}% · ${pet.coins} 釉币';
    await NativeBridge.instance.showDesktopPetContextMenu({
      'summary': summary,
      'foodCount': _snapshot.inventory.food,
      'snackCount': _snapshot.inventory.snack,
      'medicineCount': _snapshot.inventory.medicine,
      'poopCount': _snapshot.events.poopCount,
      'coinDrop': _snapshot.events.coinDrop,
      'isSick': stats.isSick,
      'isBusyActivity': _snapshot.activity.type != PetActivityType.idle,
      'activityLabel': _snapshot.activity.label ?? '',
      'roamingEnabled': _desktopPetPrefs.roamingEnabled,
      'roamingStyle': _desktopPetPrefs.roamingStyle.wireValue,
      'followCursorEnabled': _desktopPetPrefs.followCursor,
      'alwaysOnTop': _supportsIndependentPetWindow
          ? _desktopPetPrefs.petAlwaysOnTop
          : _desktopAlwaysOnTop,
      'scale': _desktopPetPrefs.petScale,
      'pendingDecisionCount': _snapshot.pendingDecisions.length,
    });
  }

  void _applyDesktopPetModeLocal({
    required bool enabled,
    required bool syncNativeWindow,
  }) {
    _updateState(() {
      _desktopMiniMode = enabled;
      if (enabled) {
        _currentTab = PocketPetTab.livingRoom;
        _desktopAlwaysOnTop = _desktopPetPrefs.petAlwaysOnTop;
      } else {
        _desktopAlwaysOnTop = _desktopStandardAlwaysOnTop;
        _desktopPetMotion.resetInteractionState();
      }
    });
    if (syncNativeWindow) {
      unawaited(
        NativeBridge.instance.setDesktopWindowMode(
          enabled ? DesktopWindowMode.pet : DesktopWindowMode.standard,
          petScale: _desktopPetPrefs.petScale,
          petAlwaysOnTop: _desktopPetPrefs.petAlwaysOnTop,
        ),
      );
    }
    _desktopPetMotion.cancelPendingScaleShrink();
    _desktopPetMotion.syncNativeWindowScale(_desktopPetPrefs.scalePreset.scale);
    if (enabled) {
      _stopLivingRoomAutonomyLoop();
      _desktopPetMotion.syncRoamLoop(initialDelaySec: 8);
      _showWhisper(
        '到桌面上陪你啦~ 拖我可放到屏幕任意位置，右键打开菜单',
        tone: WhisperTone.calm,
      );
    } else {
      _desktopPetMotion.cancelTeleport();
      _desktopPetMotion.stopRoamLoop();
      _syncLivingRoomAutonomyLoop(initialDelaySec: 9);
      _showWhisper('已展开桌面工作台', tone: WhisperTone.calm);
    }
  }

  Future<void> _handleToggleDesktopMiniMode() async {
    if (_supportsIndependentPetWindow) {
      _setDesktopPetWindowVisible(
        !_desktopPetWindowVisible,
        syncNativeWindow: true,
        announce: true,
      );
      return;
    }
    final nextPet = !_desktopMiniMode;
    _applyDesktopPetModeLocal(enabled: nextPet, syncNativeWindow: true);
  }

  Future<void> _handleToggleDesktopAlwaysOnTop(
    bool enabled, {
    String? target,
  }) async {
    if (_supportsIndependentPetWindow) {
      final effectiveTarget = target ?? 'workbench';
      if (effectiveTarget == 'pet') {
        _updateState(() {
          _desktopPetPrefs = _desktopPetPrefs.copyWith(petAlwaysOnTop: enabled);
        });
        unawaited(_repository.saveDesktopPetPreferences(_desktopPetPrefs));
        await NativeBridge.instance.setDesktopAlwaysOnTop(
          enabled,
          target: 'pet',
        );
        _schedulePushDesktopPetOverlayState();
        if (!mounted) return;
        _showWhisper(
          enabled ? '桌宠已始终置顶，浮于其他应用之上' : '已取消桌宠始终置顶',
          tone: WhisperTone.calm,
        );
        return;
      }
      _updateState(() {
        _desktopStandardAlwaysOnTop = enabled;
        _desktopAlwaysOnTop = enabled;
      });
      await NativeBridge.instance.setDesktopAlwaysOnTop(
        enabled,
        target: 'workbench',
      );
      if (!mounted) return;
      _showWhisper(
        enabled ? '控制台已始终置顶' : '已取消控制台置顶',
        tone: WhisperTone.calm,
      );
      return;
    }

    _updateState(() {
      _desktopAlwaysOnTop = enabled;
      if (_desktopMiniMode) {
        _desktopPetPrefs = _desktopPetPrefs.copyWith(petAlwaysOnTop: enabled);
      } else {
        _desktopStandardAlwaysOnTop = enabled;
      }
    });
    unawaited(_repository.saveDesktopPetPreferences(_desktopPetPrefs));
    await NativeBridge.instance.setDesktopAlwaysOnTop(enabled);
    if (!mounted) return;
    _showWhisper(
      enabled ? '已始终置顶，浮于其他应用之上' : '已取消窗口置顶',
      tone: WhisperTone.calm,
    );
  }

  void _handleUpdateDesktopPetPreferences(
    DesktopPetPreferences next, {
    String? whisper,
  }) {
    final prev = _desktopPetPrefs;
    if (prev == next) return;
    _updateState(() {
      _desktopPetPrefs = next;
      if (!next.followCursor) {
        _desktopPetMotion.clearCursorLook();
      }
      if (!next.roamingEnabled) {
        _desktopPetMotion.stopRoamImmediately();
      }
    });
    unawaited(_repository.saveDesktopPetPreferences(next));
    unawaited(
      NativeBridge.instance.syncDesktopPetNativeConfig(
        followCursor: next.followCursor,
        closeWorkbenchToPet: next.closeWorkbenchToPet,
        roamingEnabled: next.roamingEnabled,
        petAlwaysOnTop: next.petAlwaysOnTop,
      ),
    );
    if ((prev.petScale - next.petScale).abs() > 0.001) {
      if (_supportsIndependentPetWindow) {
        if (_desktopPetWindowVisible) {
          // 双窗并存时由独立桌宠浮窗自身编排「放大先扩窗、缩小后缩窗」动画时序
          HapticDirector.instance.play(PetHapticPattern.petTap);
          SoundDirector.instance.play(PetSoundCue.petTap);
        } else {
          unawaited(
            NativeBridge.instance.setDesktopPetScale(next.scalePreset.scale),
          );
        }
      } else {
        _desktopPetMotion.scheduleScaleWindowSync(
          prevPreset: prev.scalePreset,
          nextPreset: next.scalePreset,
          playFeedback: true,
        );
      }
    }
    if (_supportsIndependentPetWindow) {
      _schedulePushDesktopPetOverlayState();
    } else if (next.roamingEnabled || _petRandomActionsEnabled) {
      _desktopPetMotion.syncRoamLoop(
        initialDelaySec: next.roamingEnabled ? 4 : 9,
      );
    } else {
      _desktopPetMotion.stopRoamLoop();
    }
    if (whisper != null && whisper.isNotEmpty) {
      _showWhisper(whisper, tone: WhisperTone.calm);
    }
  }

  void _handleToggleRandomActions(bool enabled) {
    if (_petRandomActionsEnabled == enabled) return;
    _updateState(() => _petRandomActionsEnabled = enabled);
    unawaited(_repository.saveRandomActionsEnabled(enabled));
    if (_desktopMiniMode) {
      _desktopPetMotion.syncRoamLoop(initialDelaySec: 7);
    } else {
      _syncLivingRoomAutonomyLoop(initialDelaySec: 6);
    }
    _showWhisper(
      enabled ? '已开启自主随机动作，待机时会自己玩耍喔' : '已关闭自主随机动作，保持安静陪伴',
      tone: WhisperTone.calm,
    );
  }

  void _stopLivingRoomAutonomyLoop() {
    _livingRoomAutonomyTimer?.cancel();
    _livingRoomAutonomyTimer = null;
  }

  /// 移动端与桌面工作台客厅统一自主随机动作循环：
  /// 仅在前台且停留在客厅时低频自然触发，绝不修改状态机数值、绝不打断用户连击互动。
  void _syncLivingRoomAutonomyLoop({int? initialDelaySec}) {
    final shouldRun = _petRandomActionsEnabled &&
        _appInForeground &&
        !_desktopMiniMode &&
        _currentTab == PocketPetTab.livingRoom;
    if (!shouldRun) {
      _stopLivingRoomAutonomyLoop();
      return;
    }
    _livingRoomAutonomyTimer?.cancel();
    final delaySec = initialDelaySec ?? (7 + _roamRandom.nextInt(7));
    _livingRoomAutonomyTimer = Timer(Duration(seconds: delaySec), () {
      if (!mounted ||
          !_petRandomActionsEnabled ||
          !_appInForeground ||
          _desktopMiniMode ||
          _currentTab != PocketPetTab.livingRoom) {
        return;
      }
      if (_ceremony == null) {
        _triggerLivingRoomRandomAction();
      }
      _syncLivingRoomAutonomyLoop();
    });
  }

  void _triggerLivingRoomRandomAction() {
    final action = PetAutonomyEngine.pickNext(
      snapshot: _snapshot,
      random: _roamRandom,
      recentIds: _recentAutonomousActionIds,
    );
    _recordAutonomousActionId(action.id);
    _updateState(() {
      _emitFx(
        action.fxKind,
        caption: action.caption,
        reaction: action.reaction,
        faceOverride: action.face,
        faceDurationMs: action.faceDurationMs,
        showFxOverlay: action.showFxOverlay,
      );
    });
  }

  void _handleTeleportDesktopPet(String anchor, {bool arriveOnly = false}) {
    if (_supportsIndependentPetWindow) {
      if (!_desktopPetWindowVisible) {
        _setDesktopPetWindowVisible(
          true,
          syncNativeWindow: true,
          announce: false,
        );
      } else {
        _pushDesktopPetOverlayStateNow();
      }
      unawaited(
        NativeBridge.instance.triggerDesktopPetTeleport(
          anchor,
          arriveOnly: arriveOnly,
        ),
      );
      return;
    }
    if (!_desktopMiniMode) {
      _applyDesktopPetModeLocal(enabled: true, syncNativeWindow: true);
    }
    _desktopPetMotion.triggerTeleport(anchor, arriveOnly: arriveOnly);
  }
}
