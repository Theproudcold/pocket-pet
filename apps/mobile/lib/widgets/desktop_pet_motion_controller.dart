import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../protocol/models.dart';
import '../services/desktop_pet_controller.dart';
import '../services/haptic_director.dart';
import '../services/pet_autonomy_engine.dart';
import '../services/sound_director.dart';
import '../services/sound_models.dart';
import 'pet_roam_motion.dart';
import 'pet_teleport_portal.dart';

/// 桌面自由桌宠运动控制器的原生窗口宿主适配接口
///
/// 分别由独立透明副窗（DesktopPetOverlayBridge）与单窗回落模式（NativeBridge）注入实现，
/// 使两套窗口宿主共用同一份物理拖拽、扩缩窗时序、自主漫步与两幕传送门编排逻辑。
class DesktopPetMotionHost {
  const DesktopPetMotionHost({
    required this.setWindowScale,
    required this.moveWindow,
    required this.beginDrag,
    required this.endDrag,
    required this.getScreenMetrics,
    required this.teleportWindow,
  });

  final Future<bool> Function(double scale) setWindowScale;
  final Future<bool> Function(double x, double y) moveWindow;
  final Future<bool> Function() beginDrag;
  final Future<void> Function() endDrag;
  final Future<DesktopScreenMetrics?> Function() getScreenMetrics;
  final Future<bool> Function(String anchor, {bool animated}) teleportWindow;
}

/// 桌面自由桌宠共享运动控制器
///
/// 统一托管：缩放扩缩窗时序、60fps 原生/兜底拖拽、全局视线追踪、悬停刹停、
/// 窑光裂隙两幕传送门与自主漫步循环；仅在离散交互态变化时通过 [onInteractionStateChanged]
/// 通知宿主刷新，逐帧漫步与传送门动画全部经由 ValueListenable 直通渲染层。
class DesktopPetMotionController {
  DesktopPetMotionController({
    required TickerProvider vsync,
    required this.host,
    required this.isActive,
    bool Function()? canStartRoamLoop,
    required this.readSnapshot,
    required this.readPreferences,
    required this.readRandomActionsEnabled,
    required this.onInteractionStateChanged,
    required this.onAutonomousAction,
    required this.onShowWhisper,
    List<String>? sharedRecentAutonomousActionIds,
    math.Random? random,
  })  : _canStartRoamLoop = canStartRoamLoop ?? isActive,
        _recentAutonomousActionIds = sharedRecentAutonomousActionIds ?? <String>[],
        _random = random ?? math.Random() {
    _teleportController = AnimationController(
      vsync: vsync,
      duration: TeleportPortalTimeline.departDuration,
    )..addListener(_onTeleportTick);
    _roamDriver = DesktopPetRoamDriver(
      vsync: vsync,
      canContinueMoving: () =>
          !_disposed &&
          isActive() &&
          readPreferences().roamingEnabled &&
          !_isDragging &&
          !_nativeHovering &&
          !_teleportState.value.isActive &&
          (readSnapshot()?.pendingDecisions.isEmpty ?? true),
      canContinueBraking: () =>
          !_disposed &&
          isActive() &&
          !_isDragging &&
          !_teleportState.value.isActive,
      onMoveWindow: (x, y) => unawaited(host.moveWindow(x, y)),
      onSettled: ({required bool arrivedNaturally}) {
        if (_disposed || !isActive()) return;
        if (arrivedNaturally) {
          _strollSeq++;
          if (_strollSeq.isEven) {
            triggerIdleBeat(avoidWander: true);
          }
          syncRoamLoop();
        } else if (!_nativeHovering &&
            !_isDragging &&
            readPreferences().roamingEnabled) {
          syncRoamLoop(initialDelaySec: 8);
        }
      },
    );
  }

  final DesktopPetMotionHost host;
  final bool Function() isActive;
  final bool Function() _canStartRoamLoop;
  final PocketPetSnapshot? Function() readSnapshot;
  final DesktopPetPreferences Function() readPreferences;
  final bool Function() readRandomActionsEnabled;
  final VoidCallback onInteractionStateChanged;
  final void Function(PetAutonomousAction action) onAutonomousAction;
  final void Function(String message) onShowWhisper;
  final List<String> _recentAutonomousActionIds;
  final math.Random _random;

  bool _disposed = false;
  bool _nativeHovering = false;
  bool _isDragging = false;
  bool _nativeDragActive = false;
  double _dragTiltRadians = 0.0;
  Offset _dragVelocity = Offset.zero;
  Offset _cursorLookOffset = Offset.zero;

  double? _nativeWindowScale;
  double? _pendingNativeShrinkScale;
  Timer? _scaleShrinkFallbackTimer;

  late final AnimationController _teleportController;
  final ValueNotifier<DesktopPetTeleportState> _teleportState =
      ValueNotifier<DesktopPetTeleportState>(DesktopPetTeleportState.idle);
  int _teleportSessionId = 0;
  bool _teleportMidCueFired = false;
  String _teleportTargetAnchor = 'bottom_right';

  Timer? _roamPauseTimer;
  late final DesktopPetRoamDriver _roamDriver;
  int _strollSeq = 0;

  bool get nativeHovering => _nativeHovering;
  bool get isDragging => _isDragging;
  double get dragTiltRadians => _dragTiltRadians;
  Offset get dragVelocity => _dragVelocity;
  Offset get cursorLookOffset => _cursorLookOffset;
  ValueListenable<DesktopPetTeleportState> get teleportState => _teleportState;
  ValueListenable<PetRoamMotionFrame> get roamMotionListenable =>
      _roamDriver.frameListenable;
  bool get isTeleportActive => _teleportState.value.isActive;
  bool get isRoamActive => _roamDriver.isActive;

  /// 将屏幕锚点键转换为中文提示名
  static String anchorLabel(String anchor) {
    return switch (anchor) {
      'top_left' => '左上角',
      'top_right' => '右上角',
      'bottom_left' => '左下角',
      'center' => '屏幕正中',
      _ => '右下角',
    };
  }

  void _notifyChanged() {
    if (!_disposed) {
      onInteractionStateChanged();
    }
  }

  /// 记录已记录的原生窗口缩放基准
  void syncNativeWindowScale(double scale) {
    _nativeWindowScale = scale;
  }

  /// 仅清零全局光标追随视线偏移；若宿主已在 setState 内调用可置 notify=false
  void clearCursorLook({bool notify = false}) {
    _cursorLookOffset = Offset.zero;
    if (notify) {
      _notifyChanged();
    }
  }

  /// 复位悬停、拖拽与视线状态（不自动停止漫步或传送门，由调用方按需配合）
  void resetInteractionState({bool notify = false}) {
    _nativeHovering = false;
    _isDragging = false;
    _nativeDragActive = false;
    _dragTiltRadians = 0.0;
    _dragVelocity = Offset.zero;
    _cursorLookOffset = Offset.zero;
    if (notify) {
      _notifyChanged();
    }
  }

  /// 取消尚未执行的缩窗兜底定时器与待缩尺基准
  void cancelPendingScaleShrink() {
    _scaleShrinkFallbackTimer?.cancel();
    _scaleShrinkFallbackTimer = null;
    _pendingNativeShrinkScale = null;
  }

  /// 立即执行挂起的窗口缩小操作，释放大画布占位
  void flushPendingScaleShrink() {
    final pendingScale = _pendingNativeShrinkScale;
    _scaleShrinkFallbackTimer?.cancel();
    _scaleShrinkFallbackTimer = null;
    _pendingNativeShrinkScale = null;
    if (_disposed || pendingScale == null) return;
    _nativeWindowScale = pendingScale;
    unawaited(host.setWindowScale(pendingScale));
  }

  /// 协调原生透明窗口与 Flutter 缩放动画时序：
  /// 放大时立刻扩窗防裁切；缩小时先保持大画布播完弹性缩小动画，再静默收窗实现 0px 跳变。
  void scheduleScaleWindowSync({
    required DesktopPetScalePreset prevPreset,
    required DesktopPetScalePreset nextPreset,
    bool playFeedback = false,
  }) {
    if (_disposed) return;
    if (!isActive()) {
      cancelPendingScaleShrink();
      _nativeWindowScale = nextPreset.scale;
      unawaited(host.setWindowScale(nextPreset.scale));
      return;
    }
    if (playFeedback) {
      HapticDirector.instance.play(PetHapticPattern.petTap);
      SoundDirector.instance.play(PetSoundCue.petTap);
    }
    if (_roamDriver.isActive) {
      stopRoamLoop();
    }
    final currentWindowScale = _nativeWindowScale ?? prevPreset.scale;
    if (nextPreset.scale > currentWindowScale + 0.001) {
      cancelPendingScaleShrink();
      _nativeWindowScale = nextPreset.scale;
      unawaited(host.setWindowScale(nextPreset.scale));
      return;
    }
    if (nextPreset.scale < currentWindowScale - 0.001) {
      _scaleShrinkFallbackTimer?.cancel();
      _pendingNativeShrinkScale = nextPreset.scale;
      _scaleShrinkFallbackTimer = Timer(
        DesktopPetScaleTransition.duration + const Duration(milliseconds: 140),
        flushPendingScaleShrink,
      );
      return;
    }
    cancelPendingScaleShrink();
  }

  /// 在桌面体型动画落定回调时立即冲刷挂起的缩窗操作
  void handleScaleTransitionComplete(DesktopPetScalePreset settledPreset) {
    final pendingScale = _pendingNativeShrinkScale;
    if (pendingScale != null &&
        (pendingScale - settledPreset.scale).abs() < 0.001) {
      flushPendingScaleShrink();
    }
  }

  /// 响应鼠标悬停进入/离开：进入时优雅刹停漫步，离开后恢复漫步计划
  void handleHoverChanged(bool hovering) {
    if (_disposed || !isActive()) return;
    if (_nativeHovering == hovering) return;
    _nativeHovering = hovering;
    _notifyChanged();
    if (hovering) {
      _roamPauseTimer?.cancel();
      _roamPauseTimer = null;
      _roamDriver.interruptAndBrake();
    } else if (readPreferences().roamingEnabled && !_isDragging) {
      syncRoamLoop(initialDelaySec: 8);
    }
  }

  /// 响应原生全局光标视线追随坐标（归一化 -1.0 ~ 1.0）
  void handleCursorLook(double nx, double ny) {
    if (_disposed || !isActive() || !readPreferences().followCursor) return;
    final next = Offset(
      nx.clamp(-1.0, 1.0) * 5.8,
      ny.clamp(-1.0, 1.0) * 4.2,
    );
    if ((next - _cursorLookOffset).distance < 0.25) return;
    _cursorLookOffset = next;
    _notifyChanged();
  }

  /// 响应原生 60fps 拖拽态、惯性倾角与二维速度遥测
  void handleDragStateChanged(
    bool dragging,
    double tilt,
    double vx,
    double vy,
  ) {
    if (_disposed) return;
    if (!dragging) {
      _completeDrag(notifyNative: false);
      return;
    }
    _roamDriver.stopImmediately();
    _isDragging = true;
    _nativeDragActive = true;
    _dragTiltRadians = tilt.clamp(-0.34, 0.34);
    _dragVelocity = Offset(vx.clamp(-80.0, 80.0), vy.clamp(-80.0, 80.0));
    _notifyChanged();
  }

  /// 用户按下开始拖曳桌宠
  void handleDragStart() {
    if (_disposed || !isActive() || _teleportState.value.isActive) return;
    stopRoamLoop();
    _isDragging = true;
    _nativeDragActive = false;
    _dragTiltRadians = 0.0;
    _dragVelocity = Offset.zero;
    _notifyChanged();
    HapticDirector.instance.play(PetHapticPattern.petTap);
    onShowWhisper('拎起来啦~ 拖到屏幕任意位置放手');
    unawaited(
      host.beginDrag().then((started) {
        if (_disposed || !_isDragging) return;
        _nativeDragActive = started;
      }),
    );
  }

  /// 原生拖拽未接管时的本地指针增量兜底
  void handleDragUpdate(Offset delta) {
    if (_disposed || !_isDragging || _nativeDragActive) return;
    final nextVel = Offset(
      (_dragVelocity.dx * 0.55 + delta.dx * 0.45).clamp(-80.0, 80.0),
      (_dragVelocity.dy * 0.55 + delta.dy * 0.45).clamp(-80.0, 80.0),
    );
    final nextTilt = (nextVel.dx * 0.017).clamp(-0.34, 0.34);
    _dragVelocity = nextVel;
    _dragTiltRadians = nextTilt;
    _notifyChanged();
  }

  /// 用户松手结束拖曳
  void handleDragEnd() {
    _completeDrag(notifyNative: true);
  }

  void _completeDrag({required bool notifyNative}) {
    final wasDragging = _isDragging;
    _nativeDragActive = false;
    if (!wasDragging) return;
    _isDragging = false;
    _dragTiltRadians = 0.0;
    _dragVelocity = Offset.zero;
    _notifyChanged();
    if (notifyNative) {
      unawaited(host.endDrag());
    }
    if (!_disposed && isActive()) {
      HapticDirector.instance.play(PetHapticPattern.petTap);
      SoundDirector.instance.play(PetSoundCue.petTap);
      onShowWhisper('安家在这里啦~');
      syncRoamLoop(initialDelaySec: 14);
    }
  }

  // MARK: - 窑光裂隙传送门瞬移编排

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

  /// 取消进行中的传送门演出并回到闲置态
  void cancelTeleport() {
    _teleportSessionId++;
    _teleportMidCueFired = false;
    if (_teleportController.isAnimating) {
      _teleportController.stop(canceled: true);
    }
    if (_teleportState.value.isActive) {
      _teleportState.value = DesktopPetTeleportState.idle;
    }
  }

  /// 触发或更新两幕窑光裂隙传送门瞬移至指定屏幕锚点
  void triggerTeleport(String anchor, {bool arriveOnly = false}) {
    if (_disposed) return;
    // 若门已打开且宠物正准备钻入，连续换目标时只需刷新落地锚点，避免门面闪烁重启
    if (!arriveOnly &&
        _teleportState.value.phase == DesktopPetTeleportPhase.departing) {
      _teleportTargetAnchor = anchor;
      return;
    }
    stopRoamLoop();
    flushPendingScaleShrink();
    if (_isDragging) {
      _isDragging = false;
      _nativeDragActive = false;
      _dragTiltRadians = 0.0;
      _dragVelocity = Offset.zero;
      _notifyChanged();
      unawaited(host.endDrag());
    }
    unawaited(_runTeleportSequence(anchor, arriveOnly: arriveOnly));
  }

  Future<void> _runTeleportSequence(
    String anchor, {
    required bool arriveOnly,
  }) async {
    cancelTeleport();
    final sessionId = ++_teleportSessionId;
    _teleportTargetAnchor = anchor;

    bool isSessionValid() =>
        !_disposed && sessionId == _teleportSessionId && isActive();

    double departSide;
    if (!arriveOnly) {
      final metrics = await host.getScreenMetrics();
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

      // 第一幕：在宠物面前裂开窑光传送门，宠物注视蓄力后纵身跃入，门收拢闭合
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

      // 幕间无痕迁移：宠物与入口门完全不可见时瞬移窗口至目标锚点
      final destination = _teleportTargetAnchor;
      _teleportState.value = DesktopPetTeleportState(
        phase: DesktopPetTeleportPhase.transit,
        progress: 0.0,
        portalSide: -departSide,
        targetAnchor: destination,
      );
      await host.teleportWindow(destination, animated: false);
      await Future<void>.delayed(const Duration(milliseconds: 36));
      if (!isSessionValid()) return;
    } else {
      departSide = TeleportPortalTimeline.resolveDepartSide(
        anchor: _teleportTargetAnchor,
      );
    }

    // 第二幕：在目标位置开启出口传送门（动量连贯位于来向侧），宠物跃出落地后门闭合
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
    syncRoamLoop(initialDelaySec: 12);
    onShowWhisper('穿过传送门来到${anchorLabel(_teleportTargetAnchor)}啦~');
  }

  // MARK: - 自主漫步与随机小插曲调度

  /// 仅立即复位漫步驱动器的步态帧（不取消等待计时器）
  void stopRoamImmediately() {
    _roamDriver.stopImmediately();
  }

  /// 取消自主漫步计时器并立即复位漫步驱动器
  void stopRoamLoop() {
    _roamPauseTimer?.cancel();
    _roamPauseTimer = null;
    _roamDriver.stopImmediately();
  }

  /// 按当前开关与宠物状态重新排布下一轮漫步或随机小插曲计时
  void syncRoamLoop({int? initialDelaySec}) {
    if (_disposed) return;
    final prefs = readPreferences();
    final canRoam = prefs.roamingEnabled;
    final canIdleAct = readRandomActionsEnabled();
    final snap = readSnapshot();
    if (!_canStartRoamLoop() || snap == null || (!canRoam && !canIdleAct)) {
      stopRoamLoop();
      return;
    }
    _roamPauseTimer?.cancel();
    final delaySec = initialDelaySec ??
        DesktopPetRoamPlanner.selectNextRoamDelaySec(
          snapshot: snap,
          random: _random,
        );
    _roamPauseTimer = Timer(Duration(seconds: delaySec), () {
      final currentSnap = readSnapshot();
      if (_disposed || !isActive() || currentSnap == null) return;
      final currentPrefs = readPreferences();
      final roamNow = currentPrefs.roamingEnabled;
      final actNow = readRandomActionsEnabled();
      if (!roamNow && !actNow) return;

      if (_isDragging ||
          _nativeHovering ||
          _teleportState.value.isActive ||
          _roamDriver.isActive ||
          currentSnap.pendingDecisions.isNotEmpty) {
        syncRoamLoop(initialDelaySec: 8);
        return;
      }
      // 生病时不乱跑，但仍可做轻柔的随机提醒小动作
      if (currentSnap.stats.isSick) {
        if (actNow) triggerIdleBeat();
        syncRoamLoop(initialDelaySec: 12);
        return;
      }
      // 开启漫步时：62% 跨屏漫步 + 38% 原地随机表演；关闭漫步时：原地继续随机小动作
      if (roamNow && (!actNow || _random.nextDouble() < 0.62)) {
        unawaited(_startStroll());
      } else if (actNow) {
        triggerIdleBeat();
        syncRoamLoop();
      } else {
        syncRoamLoop();
      }
    });
  }

  /// 触发一次待机随机小插曲（带最近动作去重），并按偏好透出轻语气泡
  void triggerIdleBeat({bool avoidWander = false}) {
    final snap = readSnapshot();
    if (_disposed || !isActive() || !readRandomActionsEnabled() || snap == null) {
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
    onAutonomousAction(action);
    if (readPreferences().showIdleWhispers) {
      onShowWhisper(action.whisper);
    }
  }

  Future<void> _startStroll() async {
    final metrics = await host.getScreenMetrics();
    final snap = readSnapshot();
    final prefs = readPreferences();
    if (_disposed ||
        !isActive() ||
        snap == null ||
        !prefs.roamingEnabled ||
        _isDragging ||
        _nativeHovering ||
        _teleportState.value.isActive ||
        snap.pendingDecisions.isNotEmpty) {
      return;
    }
    if (metrics == null) {
      // 无原生显示器宿主（例如无头测试环境）退化为原地生动小动作
      triggerIdleBeat();
      syncRoamLoop();
      return;
    }

    _roamDriver.startStroll(
      metrics: metrics,
      snapshot: snap,
      style: prefs.roamingStyle,
      random: _random,
    );
  }

  /// 释放计时器、Ticker 与动画控制器；必须在宿主 State.dispose 前调用
  void dispose() {
    _disposed = true;
    cancelPendingScaleShrink();
    cancelTeleport();
    stopRoamLoop();
    _roamDriver.dispose();
    _teleportController.removeListener(_onTeleportTick);
    _teleportController.dispose();
    _teleportState.dispose();
  }
}
