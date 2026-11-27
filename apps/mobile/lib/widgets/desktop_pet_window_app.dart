import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../protocol/models.dart';
import '../services/desktop_pet_controller.dart';
import '../services/desktop_pet_overlay_bridge.dart';
import '../services/feedback_choreographer.dart';
import '../services/haptic_director.dart';
import '../services/pet_autonomy_engine.dart';
import '../services/sound_director.dart';
import '../services/sound_models.dart';
import '../theme/direction_a_theme.dart';
import 'desktop_pet_overlay.dart';
import 'pet_roam_motion.dart';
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

  PocketPetSnapshot? _snapshot;
  DesktopPetPreferences _preferences = const DesktopPetPreferences();
  bool _alwaysOnTop = true;
  bool _randomActionsEnabled = true;
  bool _windowVisible = true;
  bool _lifecycleRecoveryQueued = false;

  bool _nativeHovering = false;
  bool _isDragging = false;
  bool _nativeDragActive = false;
  double _dragTiltRadians = 0.0;
  Offset _dragVelocity = Offset.zero;
  Offset _cursorLookOffset = Offset.zero;

  // 单调自增展示 FX 序列号，确保主窗口推入 FX 与桌宠本地随机动作互不撞 ID
  int _displayFxSeq = 0;
  int _lastPushedFxId = 0;
  PetFxTrigger? _fxTrigger;

  int _lastPushedWhisperRevision = 0;
  String? _whisperMessage;
  WhisperTone _whisperTone = WhisperTone.calm;
  Timer? _whisperHideTimer;

  // 体型缩放与原生透明窗口时序协调（放大先扩窗，缩小待动画落定后再收窗）
  double? _nativeWindowScale;
  double? _pendingNativeShrinkScale;
  Timer? _scaleShrinkFallbackTimer;

  // 窑光裂隙传送门瞬移动画控制
  late final AnimationController _teleportController;
  final ValueNotifier<DesktopPetTeleportState> _teleportState =
      ValueNotifier<DesktopPetTeleportState>(DesktopPetTeleportState.idle);
  int _teleportSessionId = 0;
  bool _teleportMidCueFired = false;
  String _teleportTargetAnchor = 'bottom_right';

  // 自主漫步与随机生活小插曲循环（60/120fps 曲线步态驱动，零外层逐帧 setState）
  Timer? _roamPauseTimer;
  late final DesktopPetRoamDriver _roamDriver;
  int _strollSeq = 0;
  final List<String> _recentAutonomousActionIds = [];
  final math.Random _random = math.Random();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsBridge = widget.bridge == null;
    _bridge = widget.bridge ?? DesktopPetOverlayBridge();
    _teleportController = AnimationController(
      vsync: this,
      duration: TeleportPortalTimeline.departDuration,
    )..addListener(_onTeleportTick);
    _roamDriver = DesktopPetRoamDriver(
      vsync: this,
      canContinueMoving: () =>
          mounted &&
          _windowVisible &&
          _preferences.roamingEnabled &&
          !_isDragging &&
          !_nativeHovering &&
          !_teleportState.value.isActive &&
          (_snapshot == null || _snapshot!.pendingDecisions.isEmpty),
      canContinueBraking: () =>
          mounted &&
          _windowVisible &&
          !_isDragging &&
          !_teleportState.value.isActive,
      onMoveWindow: (x, y) => unawaited(_bridge.moveWindow(x, y)),
      onSettled: ({required bool arrivedNaturally}) {
        if (!mounted || !_windowVisible) return;
        if (arrivedNaturally) {
          _strollSeq++;
          if (_strollSeq.isEven) {
            _triggerLocalIdleBeat(avoidWander: true);
          }
          _syncRoamLoop();
        } else if (!_nativeHovering &&
            !_isDragging &&
            _preferences.roamingEnabled) {
          _syncRoamLoop(initialDelaySec: 8);
        }
      },
    );

    _bridge.onStateSynced = _handleStateSynced;
    _bridge.onHoverChanged = _handleHoverChanged;
    _bridge.onCursorLook = _handleCursorLook;
    _bridge.onDragStateChanged = _handleDragStateChanged;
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
    _scaleShrinkFallbackTimer?.cancel();
    _stopRoamLoop();
    _roamDriver.dispose();
    _teleportController.removeListener(_onTeleportTick);
    _teleportController.dispose();
    _teleportState.dispose();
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
        _cursorLookOffset = Offset.zero;
      }
      if (!nextPrefs.roamingEnabled) {
        _roamDriver.stopImmediately();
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
      _nativeWindowScale = nextPrefs.scalePreset.scale;
      _syncRoamLoop(initialDelaySec: 8);
      return;
    }

    if ((prevPrefs.petScale - nextPrefs.petScale).abs() > 0.001) {
      _scheduleScaleWindowSync(
        prevPreset: prevPrefs.scalePreset,
        nextPreset: nextPrefs.scalePreset,
      );
    }
    if (prevPrefs.roamingEnabled != nextPrefs.roamingEnabled ||
        prevPrefs.roamingStyle != nextPrefs.roamingStyle ||
        prevRandomActions != payload.randomActionsEnabled) {
      if (nextPrefs.roamingEnabled || _randomActionsEnabled) {
        _syncRoamLoop(initialDelaySec: nextPrefs.roamingEnabled ? 4 : 9);
      } else {
        _stopRoamLoop();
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

  void _cancelPendingScaleShrink() {
    _scaleShrinkFallbackTimer?.cancel();
    _scaleShrinkFallbackTimer = null;
    _pendingNativeShrinkScale = null;
  }

  void _flushPendingScaleShrink() {
    final pendingScale = _pendingNativeShrinkScale;
    _scaleShrinkFallbackTimer?.cancel();
    _scaleShrinkFallbackTimer = null;
    _pendingNativeShrinkScale = null;
    if (pendingScale == null) return;
    _nativeWindowScale = pendingScale;
    unawaited(_bridge.setWindowScale(pendingScale));
  }

  void _scheduleScaleWindowSync({
    required DesktopPetScalePreset prevPreset,
    required DesktopPetScalePreset nextPreset,
  }) {
    if (!_windowVisible) {
      _cancelPendingScaleShrink();
      _nativeWindowScale = nextPreset.scale;
      unawaited(_bridge.setWindowScale(nextPreset.scale));
      return;
    }
    if (_roamDriver.isActive) {
      _stopRoamLoop();
    }
    final currentWindowScale = _nativeWindowScale ?? prevPreset.scale;
    if (nextPreset.scale > currentWindowScale + 0.001) {
      _cancelPendingScaleShrink();
      _nativeWindowScale = nextPreset.scale;
      unawaited(_bridge.setWindowScale(nextPreset.scale));
      return;
    }
    if (nextPreset.scale < currentWindowScale - 0.001) {
      _scaleShrinkFallbackTimer?.cancel();
      _pendingNativeShrinkScale = nextPreset.scale;
      _scaleShrinkFallbackTimer = Timer(
        DesktopPetScaleTransition.duration + const Duration(milliseconds: 140),
        _flushPendingScaleShrink,
      );
      return;
    }
    _cancelPendingScaleShrink();
  }

  void _handleScaleTransitionComplete(DesktopPetScalePreset settledPreset) {
    final pendingScale = _pendingNativeShrinkScale;
    if (pendingScale != null &&
        (pendingScale - settledPreset.scale).abs() < 0.001) {
      _flushPendingScaleShrink();
    }
  }

  void _handleHoverChanged(bool hovering) {
    if (!mounted || !_windowVisible) return;
    if (_nativeHovering == hovering) return;
    setState(() {
      _nativeHovering = hovering;
    });
    if (hovering) {
      _roamPauseTimer?.cancel();
      _roamPauseTimer = null;
      _roamDriver.interruptAndBrake();
    } else if (_preferences.roamingEnabled && !_isDragging) {
      _syncRoamLoop(initialDelaySec: 8);
    }
  }

  void _handleCursorLook(double nx, double ny) {
    if (!mounted || !_windowVisible || !_preferences.followCursor) return;
    final next = Offset(
      nx.clamp(-1.0, 1.0) * 5.8,
      ny.clamp(-1.0, 1.0) * 4.2,
    );
    if ((next - _cursorLookOffset).distance < 0.25) return;
    setState(() => _cursorLookOffset = next);
  }

  void _handleDragStateChanged(
    bool dragging,
    double tilt,
    double vx,
    double vy,
  ) {
    if (!mounted) return;
    if (!dragging) {
      _completeDrag(notifyNative: false);
      return;
    }
    _roamDriver.stopImmediately();
    setState(() {
      _isDragging = true;
      _nativeDragActive = true;
      _dragTiltRadians = tilt.clamp(-0.34, 0.34);
      _dragVelocity = Offset(vx.clamp(-80.0, 80.0), vy.clamp(-80.0, 80.0));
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
      _roamDriver.stopImmediately();
    }
    setState(() {
      _windowVisible = visible;
      if (!visible) {
        _nativeHovering = false;
        _isDragging = false;
        _nativeDragActive = false;
        _dragTiltRadians = 0.0;
        _dragVelocity = Offset.zero;
        _cursorLookOffset = Offset.zero;
      }
    });
    if (visible) {
      _syncRoamLoop(initialDelaySec: 8);
    } else {
      _cancelTeleport();
      _cancelPendingScaleShrink();
      _stopRoamLoop();
    }
  }

  void _handleDragStart() {
    if (!_windowVisible || _teleportState.value.isActive) return;
    _stopRoamLoop();
    setState(() {
      _isDragging = true;
      _nativeDragActive = false;
      _dragTiltRadians = 0.0;
      _dragVelocity = Offset.zero;
    });
    HapticDirector.instance.play(PetHapticPattern.petTap);
    _showLocalWhisper('拎起来啦~ 拖到屏幕任意位置放手');
    unawaited(
      _bridge.beginDrag().then((started) {
        if (!mounted || !_isDragging) return;
        _nativeDragActive = started;
      }),
    );
  }

  void _handleDragUpdate(Offset delta) {
    // 原生 60fps 拖拽运行期间由全局屏幕坐标遥测驱动速度；测试或非原生环境由本地增量兜底
    if (!_isDragging || _nativeDragActive) return;
    final nextVel = Offset(
      (_dragVelocity.dx * 0.55 + delta.dx * 0.45).clamp(-80.0, 80.0),
      (_dragVelocity.dy * 0.55 + delta.dy * 0.45).clamp(-80.0, 80.0),
    );
    final nextTilt = (nextVel.dx * 0.017).clamp(-0.34, 0.34);
    setState(() {
      _dragVelocity = nextVel;
      _dragTiltRadians = nextTilt;
    });
  }

  void _handleDragEnd() {
    _completeDrag(notifyNative: true);
  }

  void _completeDrag({required bool notifyNative}) {
    final wasDragging = _isDragging;
    _nativeDragActive = false;
    if (!wasDragging) return;
    setState(() {
      _isDragging = false;
      _dragTiltRadians = 0.0;
      _dragVelocity = Offset.zero;
    });
    if (notifyNative) {
      unawaited(_bridge.endDrag());
    }
    if (_windowVisible) {
      HapticDirector.instance.play(PetHapticPattern.petTap);
      SoundDirector.instance.play(PetSoundCue.petTap);
      _showLocalWhisper('安家在这里啦~');
      _syncRoamLoop(initialDelaySec: 14);
    }
  }

  // MARK: - 窑光裂隙传送门瞬移编排

  String _anchorLabel(String anchor) {
    return switch (anchor) {
      'top_left' => '左上角',
      'top_right' => '右上角',
      'bottom_left' => '左下角',
      'center' => '屏幕正中',
      _ => '右下角',
    };
  }

  void _onTeleportTick() {
    final current = _teleportState.value;
    if (current.phase != DesktopPetTeleportPhase.departing &&
        current.phase != DesktopPetTeleportPhase.arriving) {
      return;
    }
    final progress = _teleportController.value;
    _teleportState.value = DesktopPetTeleportState(
      phase: current.phase,
      progress: progress,
      portalSide: current.portalSide,
      targetAnchor: current.targetAnchor,
    );
    if (!_teleportMidCueFired) {
      if (current.phase == DesktopPetTeleportPhase.departing &&
          progress >= 0.44) {
        _teleportMidCueFired = true;
        SoundDirector.instance.play(PetSoundCue.careClean);
      } else if (current.phase == DesktopPetTeleportPhase.arriving &&
          progress >= 0.64) {
        _teleportMidCueFired = true;
        SoundDirector.instance.play(PetSoundCue.petTap);
        HapticDirector.instance.play(PetHapticPattern.petTap);
      }
    }
  }

  void _cancelTeleport() {
    _teleportSessionId++;
    _teleportMidCueFired = false;
    if (_teleportController.isAnimating) {
      _teleportController.stop(canceled: true);
    }
    if (_teleportState.value.isActive) {
      _teleportState.value = DesktopPetTeleportState.idle;
    }
  }

  void _handleTriggerTeleport(String anchor, bool arriveOnly) {
    if (!mounted) return;
    if (!arriveOnly &&
        _teleportState.value.phase == DesktopPetTeleportPhase.departing) {
      _teleportTargetAnchor = anchor;
      return;
    }
    _stopRoamLoop();
    _flushPendingScaleShrink();
    if (_isDragging) {
      setState(() {
        _isDragging = false;
        _nativeDragActive = false;
        _dragTiltRadians = 0.0;
        _dragVelocity = Offset.zero;
      });
      unawaited(_bridge.endDrag());
    }
    unawaited(_runTeleportSequence(anchor, arriveOnly: arriveOnly));
  }

  Future<void> _runTeleportSequence(
    String anchor, {
    required bool arriveOnly,
  }) async {
    _cancelTeleport();
    final sessionId = ++_teleportSessionId;
    _teleportTargetAnchor = anchor;

    bool isSessionValid() =>
        mounted && sessionId == _teleportSessionId && _windowVisible;

    double departSide;
    if (!arriveOnly) {
      final metrics = await _bridge.getScreenMetrics();
      if (!isSessionValid()) return;

      Offset? curOrigin;
      Offset? dstOrigin;
      if (metrics != null) {
        curOrigin = Offset(metrics.windowFrame.x, metrics.windowFrame.y);
        dstOrigin = DesktopPetRoamPlanner.computeAnchorOrigin(
          anchor: _teleportTargetAnchor,
          windowSize: Size(
            metrics.windowFrame.width,
            metrics.windowFrame.height,
          ),
          screenVisibleFrame: metrics.screenVisibleFrame,
        );
      }
      departSide = TeleportPortalTimeline.resolveDepartSide(
        anchor: _teleportTargetAnchor,
        currentOrigin: curOrigin,
        targetOrigin: dstOrigin,
      );

      SoundDirector.instance.play(PetSoundCue.syncPulse);
      HapticDirector.instance.play(PetHapticPattern.petTap);
      _teleportMidCueFired = false;
      _teleportState.value = DesktopPetTeleportState(
        phase: DesktopPetTeleportPhase.departing,
        progress: 0.0,
        portalSide: departSide,
        targetAnchor: _teleportTargetAnchor,
      );
      _teleportController.duration = TeleportPortalTimeline.departDuration;
      try {
        await _teleportController.forward(from: 0.0).orCancel;
      } on TickerCanceled {
        return;
      }
      if (!isSessionValid()) return;

      final destination = _teleportTargetAnchor;
      _teleportState.value = DesktopPetTeleportState(
        phase: DesktopPetTeleportPhase.transit,
        progress: 0.0,
        portalSide: -departSide,
        targetAnchor: destination,
      );
      await _bridge.teleportWindow(destination, animated: false);
      await Future<void>.delayed(const Duration(milliseconds: 36));
      if (!isSessionValid()) return;
    } else {
      departSide = TeleportPortalTimeline.resolveDepartSide(
        anchor: _teleportTargetAnchor,
      );
    }

    final arriveSide = -departSide;
    SoundDirector.instance.play(PetSoundCue.syncPulse);
    _teleportMidCueFired = false;
    _teleportState.value = DesktopPetTeleportState(
      phase: DesktopPetTeleportPhase.arriving,
      progress: 0.0,
      portalSide: arriveSide,
      targetAnchor: _teleportTargetAnchor,
    );
    _teleportController.duration = TeleportPortalTimeline.arriveDuration;
    try {
      await _teleportController.forward(from: 0.0).orCancel;
    } on TickerCanceled {
      return;
    }
    if (!isSessionValid()) return;

    _teleportState.value = DesktopPetTeleportState.idle;
    _syncRoamLoop(initialDelaySec: 12);
    _showLocalWhisper('穿过传送门来到${_anchorLabel(_teleportTargetAnchor)}啦~');
  }

  // MARK: - 独立桌宠自主漫步与随机小插曲

  void _stopRoamLoop() {
    _roamPauseTimer?.cancel();
    _roamPauseTimer = null;
    _roamDriver.stopImmediately();
  }

  void _syncRoamLoop({int? initialDelaySec}) {
    final canRoam = _preferences.roamingEnabled;
    final canIdleAct = _randomActionsEnabled;
    final snap = _snapshot;
    if (!_windowVisible || snap == null || (!canRoam && !canIdleAct)) {
      _stopRoamLoop();
      return;
    }
    _roamPauseTimer?.cancel();
    final delaySec =
        initialDelaySec ??
        DesktopPetRoamPlanner.selectNextRoamDelaySec(
          snapshot: snap,
          random: _random,
        );
    _roamPauseTimer = Timer(Duration(seconds: delaySec), () {
      if (!mounted || !_windowVisible || _snapshot == null) return;
      final roamNow = _preferences.roamingEnabled;
      final actNow = _randomActionsEnabled;
      if (!roamNow && !actNow) return;

      if (_isDragging ||
          _nativeHovering ||
          _teleportState.value.isActive ||
          _roamDriver.isActive ||
          _snapshot!.pendingDecisions.isNotEmpty) {
        _syncRoamLoop(initialDelaySec: 8);
        return;
      }
      if (_snapshot!.stats.isSick) {
        if (actNow) _triggerLocalIdleBeat();
        _syncRoamLoop(initialDelaySec: 12);
        return;
      }
      if (roamNow && (!actNow || _random.nextDouble() < 0.62)) {
        unawaited(_startStroll());
      } else if (actNow) {
        _triggerLocalIdleBeat();
        _syncRoamLoop();
      } else {
        _syncRoamLoop();
      }
    });
  }

  void _triggerLocalIdleBeat({bool avoidWander = false}) {
    final snap = _snapshot;
    if (!mounted || !_windowVisible || !_randomActionsEnabled || snap == null) {
      return;
    }
    final recentIds = avoidWander
        ? [..._recentAutonomousActionIds, 'wander']
        : _recentAutonomousActionIds;
    final action = PetAutonomyEngine.pickNext(
      snapshot: snap,
      random: _random,
      recentIds: recentIds,
    );
    _recentAutonomousActionIds.remove(action.id);
    _recentAutonomousActionIds.add(action.id);
    while (_recentAutonomousActionIds.length > 4) {
      _recentAutonomousActionIds.removeAt(0);
    }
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
    if (_preferences.showIdleWhispers) {
      _showLocalWhisper(action.whisper);
    }
  }

  Future<void> _startStroll() async {
    final metrics = await _bridge.getScreenMetrics();
    final snap = _snapshot;
    if (!mounted ||
        !_windowVisible ||
        snap == null ||
        !_preferences.roamingEnabled ||
        _isDragging ||
        _nativeHovering ||
        _teleportState.value.isActive ||
        snap.pendingDecisions.isNotEmpty) {
      return;
    }
    if (metrics == null) {
      _triggerLocalIdleBeat();
      _syncRoamLoop();
      return;
    }

    _roamDriver.startStroll(
      metrics: metrics,
      snapshot: snap,
      style: _preferences.roamingStyle,
      random: _random,
    );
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
        valueListenable: _teleportState,
        builder: (context, teleportState, _) => DesktopPetOverlayView(
          snapshot: snapshot,
          preferences: _preferences,
          alwaysOnTop: _alwaysOnTop,
          isActive: _windowVisible,
          nativeHovering: _nativeHovering,
          isDragging: _isDragging,
          dragTiltRadians: _isDragging ? _dragTiltRadians : 0.0,
          dragVelocity: _isDragging ? _dragVelocity : Offset.zero,
          isWalking: false,
          walkPhase: 0.0,
          roamMotionListenable: _roamDriver.frameListenable,
          externalLookOffset: _cursorLookOffset,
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
          onDragStart: _handleDragStart,
          onDragUpdate: _handleDragUpdate,
          onDragEnd: _handleDragEnd,
          onHitRegionsChanged: (rects) => unawaited(
            _bridge.setHitRegions(rects),
          ),
          onScaleTransitionComplete: _handleScaleTransitionComplete,
        ),
      ),
    );
  }
}
