import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../protocol/models.dart';
import '../services/desktop_pet_controller.dart';
import '../services/desktop_pet_overlay_bridge.dart';
import '../services/feedback_choreographer.dart';
import '../services/haptic_director.dart';
import '../services/sound_director.dart';
import '../theme/direction_a_theme.dart';
import 'desktop_pet_motion_controller.dart';
import 'desktop_pet_overlay.dart';
import 'pet_stage_view.dart';
import 'pet_teleport_portal.dart';

/// 独立无边框透明桌宠窗口应用（运行于 macOS 副 FlutterEngine，与主工作台/控制台窗口完全并存）
/// 仅承接桌宠渲染、传送门瞬移、体型过渡、自主漫步与交互转发；全部权威状态、SQLite 与连接器由主工作台单源管理。
class DesktopPetWindowApp extends StatelessWidget {
  const DesktopPetWindowApp({
    super.key,
    this.bridge,
    this.initialState,
  });

  final DesktopPetOverlayBridge? bridge;
  final DesktopPetOverlayStatePayload? initialState;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Pocket Pet · 桌宠',
      debugShowCheckedModeBanner: false,
      theme: buildDirectionATheme(),
      home: _DesktopPetWindowHost(
        bridge: bridge,
        initialState: initialState,
      ),
    );
  }
}

class _DesktopPetWindowHost extends StatefulWidget {
  const _DesktopPetWindowHost({
    this.bridge,
    this.initialState,
  });

  final DesktopPetOverlayBridge? bridge;
  final DesktopPetOverlayStatePayload? initialState;

  @override
  State<_DesktopPetWindowHost> createState() => _DesktopPetWindowHostState();
}

class _DesktopPetWindowHostState extends State<_DesktopPetWindowHost>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final DesktopPetOverlayBridge _bridge;
  late final bool _ownsBridge;
  late final DesktopPetMotionController _motion;

  PocketPetSnapshot? _snapshot;
  DesktopPetPreferences _preferences = const DesktopPetPreferences();
  bool _alwaysOnTop = true;
  bool _randomActionsEnabled = true;
  bool _windowVisible = true;
  bool _lifecycleRecoveryQueued = false;

  // 单调自增展示 FX 序列号，确保主窗口推入 FX 与桌宠本地随机动作互不撞 ID
  int _displayFxSeq = 0;
  int _lastPushedFxId = 0;
  PetFxTrigger? _fxTrigger;

  int _lastPushedWhisperRevision = 0;
  String? _whisperMessage;
  WhisperTone _whisperTone = WhisperTone.calm;
  Timer? _whisperHideTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsBridge = widget.bridge == null;
    _bridge = widget.bridge ?? DesktopPetOverlayBridge();
    _motion = DesktopPetMotionController(
      vsync: this,
      host: DesktopPetMotionHost(
        setWindowScale: _bridge.setWindowScale,
        moveWindow: (x, y) => _bridge.moveWindow(x, y),
        beginDrag: _bridge.beginDrag,
        endDrag: _bridge.endDrag,
        getScreenMetrics: _bridge.getScreenMetrics,
        teleportWindow: _bridge.teleportWindow,
      ),
      isActive: () => mounted && _windowVisible,
      readSnapshot: () => _snapshot,
      readPreferences: () => _preferences,
      readRandomActionsEnabled: () => _randomActionsEnabled,
      onInteractionStateChanged: () {
        if (mounted) {
          setState(() {});
        }
      },
      onAutonomousAction: (action) {
        if (!mounted) return;
        setState(() {
          _displayFxSeq++;
          _fxTrigger = PetFxTrigger(
            kind: action.fxKind,
            id: _displayFxSeq,
            caption: action.caption,
            reaction: action.reaction,
            faceOverride: action.face,
            faceDurationMs: action.faceDurationMs,
            showFxOverlay: action.showFxOverlay,
          );
        });
      },
      onShowWhisper: _showLocalWhisper,
    );

    _bridge.onStateSynced = _handleStateSynced;
    _bridge.onHoverChanged = _motion.handleHoverChanged;
    _bridge.onCursorLook = _motion.handleCursorLook;
    _bridge.onDragStateChanged = _motion.handleDragStateChanged;
    _bridge.onVisibilityChanged = _handleVisibilityChanged;
    _bridge.onTriggerTeleport = _handleTriggerTeleport;
    _bridge.attach();

    if (widget.initialState != null) {
      _applyPayload(widget.initialState!, isInitial: true);
    }

    unawaited(_bridge.notifyReady());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _whisperHideTimer?.cancel();
    _motion.dispose();
    if (_ownsBridge) {
      _bridge.detach();
    } else {
      _bridge.onStateSynced = null;
      _bridge.onHoverChanged = null;
      _bridge.onCursorLook = null;
      _bridge.onDragStateChanged = null;
      _bridge.onVisibilityChanged = null;
      _bridge.onTriggerTeleport = null;
    }
    super.dispose();
  }

  void _handleStateSynced(DesktopPetOverlayStatePayload payload) {
    if (!mounted) return;
    _applyPayload(payload, isInitial: _snapshot == null);
  }

  void _applyPayload(
    DesktopPetOverlayStatePayload payload, {
    required bool isInitial,
  }) {
    final prevPrefs = _preferences;
    final prevRandomActions = _randomActionsEnabled;
    final nextPrefs = payload.preferences;

    HapticDirector.instance.enabled = payload.hapticsEnabled;
    SoundDirector.instance.updatePreferences(payload.soundPreferences);
    SoundDirector.instance.updateNotificationPreferences(
      payload.notificationPreferences,
    );

    PetFxTrigger? incomingFx;
    final pushedFx = payload.fxTrigger;
    if (pushedFx != null && pushedFx.id != _lastPushedFxId) {
      _lastPushedFxId = pushedFx.id;
      if (!isInitial) {
        _displayFxSeq++;
        incomingFx = PetFxTrigger(
          kind: pushedFx.kind,
          id: _displayFxSeq,
          caption: pushedFx.caption,
          reaction: pushedFx.reaction,
          faceOverride: pushedFx.faceOverride,
          faceDurationMs: pushedFx.faceDurationMs,
          showFxOverlay: pushedFx.showFxOverlay,
        );
      }
    }

    var applyPushedWhisper = false;
    if (payload.whisperRevision != _lastPushedWhisperRevision) {
      _lastPushedWhisperRevision = payload.whisperRevision;
      applyPushedWhisper = !isInitial;
    }

    setState(() {
      _snapshot = payload.snapshot;
      _preferences = nextPrefs;
      _alwaysOnTop = payload.alwaysOnTop;
      _randomActionsEnabled = payload.randomActionsEnabled;
      if (!nextPrefs.followCursor) {
        _motion.clearCursorLook();
      }
      if (!nextPrefs.roamingEnabled) {
        _motion.stopRoamImmediately();
      }
      if (incomingFx != null) {
        _fxTrigger = incomingFx;
      }
      if (applyPushedWhisper) {
        final msg = payload.whisperMessage?.trim();
        if (msg != null && msg.isNotEmpty) {
          _whisperMessage = msg;
          _whisperTone = payload.whisperTone;
        } else {
          _whisperMessage = null;
        }
      }
    });

    if (applyPushedWhisper) {
      _scheduleWhisperAutoHide(_whisperMessage != null);
    }

    if (isInitial) {
      _motion.syncNativeWindowScale(nextPrefs.scalePreset.scale);
      _motion.syncRoamLoop(initialDelaySec: 8);
      return;
    }

    if ((prevPrefs.petScale - nextPrefs.petScale).abs() > 0.001) {
      _motion.scheduleScaleWindowSync(
        prevPreset: prevPrefs.scalePreset,
        nextPreset: nextPrefs.scalePreset,
      );
    }
    if (prevPrefs.roamingEnabled != nextPrefs.roamingEnabled ||
        prevPrefs.roamingStyle != nextPrefs.roamingStyle ||
        prevRandomActions != payload.randomActionsEnabled) {
      if (nextPrefs.roamingEnabled || _randomActionsEnabled) {
        _motion.syncRoamLoop(initialDelaySec: nextPrefs.roamingEnabled ? 4 : 9);
      } else {
        _motion.stopRoamLoop();
      }
    }
  }

  void _showLocalWhisper(
    String message, {
    WhisperTone tone = WhisperTone.calm,
    Duration duration = const Duration(milliseconds: 2600),
  }) {
    if (!mounted) return;
    setState(() {
      _whisperMessage = message;
      _whisperTone = tone;
    });
    _scheduleWhisperAutoHide(true, duration: duration);
  }

  void _scheduleWhisperAutoHide(
    bool visible, {
    Duration duration = const Duration(milliseconds: 2600),
  }) {
    _whisperHideTimer?.cancel();
    if (!visible) return;
    _whisperHideTimer = Timer(duration, () {
      if (!mounted) return;
      setState(() => _whisperMessage = null);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 独立浮窗桌宠在可见期间不受主应用失焦引发的 hidden/paused 影响，防止副引擎帧调度被锁死在 0 FPS
    if (!_windowVisible) return;
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _scheduleLifecycleFrameRecovery();
    }
  }

  void _scheduleLifecycleFrameRecovery() {
    if (_lifecycleRecoveryQueued) return;
    _lifecycleRecoveryQueued = true;
    scheduleMicrotask(() {
      _lifecycleRecoveryQueued = false;
      if (!mounted || !_windowVisible) return;
      final binding = WidgetsBinding.instance;
      if (binding.framesEnabled &&
          binding.lifecycleState != AppLifecycleState.hidden &&
          binding.lifecycleState != AppLifecycleState.paused) {
        return;
      }
      final payload = const StringCodec().encodeMessage(
        'AppLifecycleState.resumed',
      );
      ServicesBinding.instance.channelBuffers.push(
        SystemChannels.lifecycle.name,
        payload,
        (_) {},
      );
      SchedulerBinding.instance.scheduleFrame();
    });
  }

  void _handleVisibilityChanged(bool visible) {
    if (!mounted) return;
    if (visible) {
      _scheduleLifecycleFrameRecovery();
    }
    if (_windowVisible == visible) return;
    if (!visible) {
      _motion.stopRoamImmediately();
    }
    setState(() {
      _windowVisible = visible;
      if (!visible) {
        _motion.resetInteractionState();
      }
    });
    if (visible) {
      _motion.syncRoamLoop(initialDelaySec: 8);
    } else {
      _motion.cancelTeleport();
      _motion.cancelPendingScaleShrink();
      _motion.stopRoamLoop();
    }
  }

  void _handleTriggerTeleport(String anchor, bool arriveOnly) {
    if (!mounted) return;
    _motion.triggerTeleport(anchor, arriveOnly: arriveOnly);
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    if (snapshot == null) {
      return const Scaffold(
        backgroundColor: Colors.transparent,
        body: SizedBox.shrink(),
      );
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: ValueListenableBuilder<DesktopPetTeleportState>(
        valueListenable: _motion.teleportState,
        builder: (context, teleportState, _) => DesktopPetOverlayView(
          snapshot: snapshot,
          preferences: _preferences,
          alwaysOnTop: _alwaysOnTop,
          isActive: _windowVisible,
          nativeHovering: _motion.nativeHovering,
          isDragging: _motion.isDragging,
          dragTiltRadians: _motion.isDragging ? _motion.dragTiltRadians : 0.0,
          dragVelocity: _motion.isDragging ? _motion.dragVelocity : Offset.zero,
          isWalking: false,
          walkPhase: 0.0,
          roamMotionListenable: _motion.roamMotionListenable,
          externalLookOffset: _motion.cursorLookOffset,
          teleportState: teleportState,
          fxTrigger: _fxTrigger,
          whisperMessage: _whisperMessage,
          whisperTone: _whisperTone,
          onTapSettled: (combo) => unawaited(
            _bridge.emitEvent(DesktopPetOverlayTapSettledEvent(combo)),
          ),
          onComboMilestone: (count) => unawaited(
            _bridge.emitEvent(DesktopPetOverlayComboMilestoneEvent(count)),
          ),
          onComboEnd: (finalCount) => unawaited(
            _bridge.emitEvent(DesktopPetOverlayComboEndEvent(finalCount)),
          ),
          onCareAction: (action) => unawaited(
            _bridge.emitEvent(DesktopPetOverlayCareActionEvent(action)),
          ),
          onResolveDecision: (decision, resolution) => unawaited(
            _bridge.emitEvent(
              DesktopPetOverlayResolveDecisionEvent(
                decisionId: decision.decisionId,
                resolution: resolution,
              ),
            ),
          ),
          onOpenInbox: () => unawaited(
            _bridge.emitEvent(const DesktopPetOverlayOpenInboxEvent()),
          ),
          onOpenVoice: () => unawaited(
            _bridge.emitEvent(const DesktopPetOverlayOpenVoiceEvent()),
          ),
          onToggleRoaming: () => unawaited(
            _bridge.emitEvent(const DesktopPetOverlayToggleRoamingEvent()),
          ),
          onExpandWorkbench: () => unawaited(
            _bridge.emitEvent(const DesktopPetOverlayOpenWorkbenchEvent()),
          ),
          onRequestContextMenu: () => unawaited(
            _bridge.emitEvent(const DesktopPetOverlayRequestContextMenuEvent()),
          ),
          onDragStart: _motion.handleDragStart,
          onDragUpdate: _motion.handleDragUpdate,
          onDragEnd: _motion.handleDragEnd,
          onHitRegionsChanged: (rects) => unawaited(
            _bridge.setHitRegions(rects),
          ),
          onScaleTransitionComplete: _motion.handleScaleTransitionComplete,
        ),
      ),
    );
  }
}
