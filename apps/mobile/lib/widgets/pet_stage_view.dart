import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../protocol/models.dart';
import '../services/haptic_director.dart';
import '../services/sound_director.dart';
import '../services/sound_models.dart';
import '../theme/direction_a_theme.dart';
import 'combo_badge_overlay.dart';
import 'pet_3d_body_layer.dart';
import 'pet_accessory_layer.dart';
import 'pet_ceramic_painter.dart';
import 'pet_coaster_layer.dart';
import 'pet_drag_motion.dart';
import 'pet_roam_motion.dart';
import 'pet_stage/pet_stage_fx_painters.dart';
import 'pet_stage/pet_stage_models.dart';
import 'pet_stage/pet_stage_reaction_physics.dart';

export 'pet_stage/pet_stage_models.dart';

part 'pet_stage/pet_stage_gestures.dart';

// 方向 A 磨砂微立体宠物舞台组件（含呼吸、眨眼、连戳物理弹性、虚弱微颤与专属光效粒子层）
// 对外保持标准状态契约，待并行会话产出 pet.riv 后直接切换 Rive Runtime，业务层零改动。
class PetStageView extends StatefulWidget {
  const PetStageView({
    super.key,
    required this.expression,
    required this.stage,
    this.onTap,
    this.onTapSettled,
    this.onComboMilestone,
    this.onComboEnd,
    this.fxTrigger,
    this.isDarkCanvas = false,
    this.transparentCanvas = false,
    this.disablePanGestures = false,
    this.externalLookOffset,
    this.externalFaceOverride,
    this.isDragging = false,
    this.dragTiltRadians = 0.0,
    this.dragVelocity = Offset.zero,
    this.isWalking = false,
    this.walkPhase = 0.0,
    this.roamMotionListenable,
    this.isActive = true,
    this.size = 240,
    this.evolutionPath = 0,
    this.ascensionTier = 0,
    this.accessories = const PetAccessories(),
    this.equippedCoaster = 'none',
  });

  final PetMoodExpression expression;
  final PetStage stage;

  /// 每一击都会回调的轻量视觉钩子（不用于状态机结算，避免整页 setState）
  final VoidCallback? onTap;

  /// 本轮连击中需要真正结算 pet_tap 收益的击数（前 3 击 + 里程碑）
  final ValueChanged<int>? onTapSettled;

  /// 五档庆祝里程碑（×10 / ×25 / ×50 / ×99 等），供外层做轻声提示
  final ValueChanged<int>? onComboMilestone;

  /// 一轮连击结束（超时 / 切 Tab / 失焦）时回传本轮最终击数，供外层落盘历史纪录
  final ValueChanged<int>? onComboEnd;

  final PetFxTrigger? fxTrigger;
  final bool isDarkCanvas;

  /// 桌面端透明无边框桌宠画布：关闭背景瓷白光晕，保留纯透明 3D 陶瓷轮廓与落地柔影
  final bool transparentCanvas;

  /// 桌面端自由桌宠模式下禁用内部轻抚拖拽，将左键拖拽交由外层执行跨屏自由移动
  final bool disablePanGestures;

  /// 桌面端全局鼠标光标追随视线偏移（本地点击互动期间自动让位于触点注视）
  final Offset? externalLookOffset;

  /// 外部流程（如传送门瞬移）临时同步的表情覆盖，优先让位于本地点击反应表情
  final PetFaceOverride? externalFaceOverride;

  /// 桌面端正在被主人拎起拖拽时的物理悬空态
  final bool isDragging;

  /// 桌面端拖拽惯性或漫步转向倾角（弧度）
  final double dragTiltRadians;

  /// 桌面端拖拽二维实时速度向量（pt/frame，+X 向右，+Y 向下）
  final Offset dragVelocity;

  /// 桌面端自主漫步进行态与步伐相位（兼容传统调用；优先推荐使用 [roamMotionListenable] 走 60/120fps 零重建通道）
  final bool isWalking;
  final double walkPhase;

  /// 桌面端自主漫步实时物理帧监听源（支持多步态、起停收势、脱离柔影与视线联动）
  final ValueListenable<PetRoamMotionFrame>? roamMotionListenable;

  /// 所在页面是否处于前台（切走 Tab 时立刻复位连击，避免角标残留）
  final bool isActive;
  final double size;

  /// 成年窑变路径 0~3（雏蛋 / 雏雀 / 少年阶段自动按素釉渲染）
  final int evolutionPath;

  /// 阶位 0~3，用于叠加克制的釉华 / 器灵 / 传世光韵
  final int ascensionTier;

  /// 模块化微配饰佩戴槽位
  final PetAccessories accessories;

  /// 当前客厅陈列的陶瓷茶托底座（none / celadon_mat / walnut_tray / kintsugi_disc）
  final String equippedCoaster;

  @override
  State<PetStageView> createState() => _PetStageViewState();
}

class _TapBurstEntry {
  _TapBurstEntry({
    required this.id,
    required this.originNorm,
    required this.tierIndex,
    required this.seed,
    required this.controller,
  });

  final int id;
  final Offset originNorm;
  final int tierIndex;
  final int seed;
  final AnimationController controller;
}

class _PetStageViewState extends State<PetStageView>
    with TickerProviderStateMixin {
  late final AnimationController _breatheController;
  late final AnimationController _squishController;
  late final AnimationController _fxController;
  late final AnimationController _stageScaleController;
  late final AnimationController _localPanReleaseController;
  final PetDragMotionController _dragMotion = PetDragMotionController();
  final ValueNotifier<PetDragMotionFrame> _dragFrameNotifier =
      ValueNotifier<PetDragMotionFrame>(PetDragMotionFrame.rest);
  late final Ticker _dragTicker;
  Duration? _lastDragTickElapsed;
  late double _stageScaleFrom;
  late double _stageScaleTo;
  Timer? _blinkTimer;
  Timer? _blinkEndTimer;
  Timer? _comboResetTimer;
  Timer? _faceOverrideTimer;
  Timer? _lookResetTimer;
  final List<Timer> _reactionSequenceTimers = [];
  bool _isBlinking = false;
  bool _isPressing = false;
  int _tapComboCount = 0;
  int _comboPulseSeed = 0;
  int _activeComboBurst = 0;
  int _playfulGestureSeq = 0;
  int _wanderSeq = 0;
  double _wanderDirSign = 1.0;
  bool _roamLastActive = false;
  PetFaceOverride? _roamLastFace;
  Offset? _roamLastLook;
  ComboAnchorPlacement? _comboAnchor;
  PetFxKind _activeFxKind = PetFxKind.tap;
  PetReactionKind _activeReaction = PetReactionKind.none;
  PetFaceOverride? _faceOverride;
  PetFaceOverride? _localPanFace;
  Offset _lookOffset = Offset.zero;
  Offset? _pointerDownLocal;
  Offset? _panStartLocal;
  Offset _localPanOffset = Offset.zero;
  Offset _localPanDecayFrom = Offset.zero;
  List<Offset> _localPanTrail = const [];
  int _captionSeq = 0;
  final List<PetStageFloatingCaptionEntry> _floatingCaptions = [];
  int _burstSeq = 0;
  final List<_TapBurstEntry> _tapBursts = [];
  Offset _tapOriginNorm = const Offset(0.5, 0.5);

  /// 同库 part 扩展统一通过该辅助方法触发界面刷新，避免直接调用 @protected setState
  void _updateState(VoidCallback fn) {
    setState(fn);
  }

  static double _stageScaleFor(PetStage stage) => 0.88 + stage.riveIndex * 0.06;

  double _currentStageScale() {
    final t = _stageScaleController.value;
    if (t >= 1.0 || (_stageScaleTo - _stageScaleFrom).abs() < 0.0001) {
      return _stageScaleTo;
    }
    final eased = Curves.easeOutBack.transform(t);
    return (_stageScaleFrom + (_stageScaleTo - _stageScaleFrom) * eased).clamp(
      0.75,
      1.25,
    );
  }

  @override
  void initState() {
    super.initState();
    _breatheController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3400),
    );

    _squishController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 660),
    )..addStatusListener((status) {
      if (status == AnimationStatus.completed &&
          _activeReaction == PetReactionKind.wander &&
          mounted) {
        setState(() => _activeReaction = PetReactionKind.none);
      }
    });

    _fxController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 820),
    );

    _stageScaleFrom = _stageScaleFor(widget.stage);
    _stageScaleTo = _stageScaleFrom;
    _stageScaleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
      value: 1.0,
    );

    _localPanReleaseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    )..addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(() {
          _localPanDecayFrom = Offset.zero;
          _localPanTrail = const [];
        });
      }
    });

    _dragTicker = createTicker(_onDragTick);
    if (widget.isDragging) {
      _dragMotion.beginDrag(
        velocity: widget.dragVelocity,
        tiltRadians: widget.dragTiltRadians,
      );
      _dragFrameNotifier.value = _dragMotion.frame;
    }

    _attachRoamListener(widget.roamMotionListenable);
    _syncActiveAnimations(widget.isActive);
  }

  void _attachRoamListener(ValueListenable<PetRoamMotionFrame>? listenable) {
    if (listenable == null) {
      _roamLastActive = false;
      _roamLastFace = null;
      _roamLastLook = null;
      return;
    }
    final initial = listenable.value;
    _roamLastActive = initial.isActive;
    _roamLastFace = initial.faceOverride;
    _roamLastLook = initial.lookOverride;
    listenable.addListener(_onRoamMotionChanged);
  }

  void _detachRoamListener(ValueListenable<PetRoamMotionFrame>? listenable) {
    listenable?.removeListener(_onRoamMotionChanged);
  }

  void _onRoamMotionChanged() {
    final listenable = widget.roamMotionListenable;
    if (listenable == null || !mounted) return;
    final next = listenable.value;
    final activeChanged = next.isActive != _roamLastActive;
    final faceChanged = next.faceOverride != _roamLastFace;
    final lookChanged = _dragLookChanged(_roamLastLook, next.lookOverride);
    if (activeChanged || faceChanged || lookChanged) {
      _roamLastActive = next.isActive;
      _roamLastFace = next.faceOverride;
      _roamLastLook = next.lookOverride;
      setState(() {});
    }
  }

  PetRoamMotionFrame _resolveCurrentRoamFrame() {
    final listenable = widget.roamMotionListenable;
    if (listenable != null) {
      return listenable.value;
    }
    if (!widget.isWalking) {
      return PetRoamMotionFrame.rest;
    }
    return PetRoamMotionFrame.fromLegacyWalk(
      isWalking: true,
      walkPhase: widget.walkPhase,
      leanRadians: widget.isDragging ? 0.0 : widget.dragTiltRadians,
      stage: widget.stage,
    );
  }

  void _ensureDragTickerRunning() {
    if (!widget.isActive || !_dragMotion.isActive) return;
    if (!_dragTicker.isActive) {
      _lastDragTickElapsed = null;
      _dragTicker.start();
    }
  }

  static bool _dragLookChanged(Offset? a, Offset? b) {
    if (a == null && b == null) return false;
    if (a == null || b == null) return true;
    return (a - b).distance >= 0.40;
  }

  void _onDragTick(Duration elapsed) {
    final prev = _lastDragTickElapsed;
    _lastDragTickElapsed = elapsed;
    final dt = prev == null
        ? (1.0 / 60.0)
        : ((elapsed - prev).inMicroseconds / 1000000.0).clamp(0.001, 0.05);
    final prevFrame = _dragFrameNotifier.value;
    final nextFrame = _dragMotion.step(dt);
    _dragFrameNotifier.value = nextFrame;

    // 仅在拖拽表情档位、离地开关或显著视线偏移变化时刷新静态缓存层，60/120fps 形变走合成通道
    final faceChanged = prevFrame.faceOverride != nextFrame.faceOverride;
    final activeChanged = prevFrame.isActive != nextFrame.isActive;
    final lookChanged = _dragLookChanged(
      prevFrame.lookOverride,
      nextFrame.lookOverride,
    );
    if ((faceChanged || activeChanged || lookChanged) && mounted) {
      setState(() {});
    }

    if (!nextFrame.isActive && _dragTicker.isActive) {
      _dragTicker.stop();
      _lastDragTickElapsed = null;
    }
  }

  /// 仅在舞台处于当前可见前台时运行呼吸 Ticker 与眨眼定时器，杜绝后台 Tab 空转耗电
  void _syncActiveAnimations(bool active) {
    if (active) {
      if (!_breatheController.isAnimating) {
        _breatheController.repeat(reverse: true);
      }
      if (_blinkTimer == null) {
        _scheduleBlink();
      }
      if (_dragMotion.isActive) {
        _ensureDragTickerRunning();
      }
    } else {
      if (_breatheController.isAnimating) {
        _breatheController.stop(canceled: false);
      }
      if (_dragTicker.isActive) {
        _dragTicker.stop();
        _lastDragTickElapsed = null;
      }
      _blinkTimer?.cancel();
      _blinkTimer = null;
      _blinkEndTimer?.cancel();
      _blinkEndTimer = null;
      _isBlinking = false;
    }
  }

  @override
  void didUpdateWidget(covariant PetStageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.roamMotionListenable != oldWidget.roamMotionListenable) {
      _detachRoamListener(oldWidget.roamMotionListenable);
      _attachRoamListener(widget.roamMotionListenable);
    }
    if (widget.isActive != oldWidget.isActive) {
      _syncActiveAnimations(widget.isActive);
    }
    if (widget.isDragging && !oldWidget.isDragging) {
      _dragMotion.beginDrag(
        velocity: widget.dragVelocity,
        tiltRadians: widget.dragTiltRadians,
      );
      _dragFrameNotifier.value = _dragMotion.frame;
      _ensureDragTickerRunning();
    } else if (!widget.isDragging && oldWidget.isDragging) {
      _dragMotion.endDrag();
      _dragFrameNotifier.value = _dragMotion.frame;
      _ensureDragTickerRunning();
    } else if (widget.isDragging &&
        (widget.dragVelocity != oldWidget.dragVelocity ||
            widget.dragTiltRadians != oldWidget.dragTiltRadians)) {
      _dragMotion.updateTelemetry(
        velocity: widget.dragVelocity,
        tiltRadians: widget.dragTiltRadians,
      );
      _ensureDragTickerRunning();
    }
    if (widget.stage != oldWidget.stage) {
      _stageScaleFrom = _currentStageScale();
      _stageScaleTo = _stageScaleFor(widget.stage);
      _stageScaleController.forward(from: 0.0);
    }
    if (widget.fxTrigger != null &&
        widget.fxTrigger?.id != oldWidget.fxTrigger?.id) {
      final trigger = widget.fxTrigger!;
      final kind = trigger.kind;
      final (defaultReaction, defaultFace) = switch (kind) {
        PetFxKind.feed => (PetReactionKind.feed, PetFaceOverride.chomp),
        PetFxKind.clean => (
          PetReactionKind.fluff,
          PetFaceOverride.cozy,
        ),
        PetFxKind.heal => (
          PetReactionKind.headpat,
          PetFaceOverride.cozy,
        ),
        PetFxKind.coinReward => (
          PetReactionKind.coin,
          PetFaceOverride.sparkle,
        ),
        PetFxKind.levelUp => (
          PetReactionKind.spin,
          PetFaceOverride.proud,
        ),
        PetFxKind.comboTap => (
          PetReactionKind.hop,
          PetFaceOverride.happySquint,
        ),
        PetFxKind.alert || PetFxKind.highRiskAlert => (
          PetReactionKind.peek,
          PetFaceOverride.wow,
        ),
        PetFxKind.syncPulse => (
          PetReactionKind.bow,
          PetFaceOverride.happySquint,
        ),
        PetFxKind.dressUp => (
          PetReactionKind.dance,
          PetFaceOverride.sparkle,
        ),
        PetFxKind.tap => (PetReactionKind.belly, PetFaceOverride.happySquint),
      };
      _playReaction(
        reaction: trigger.reaction ?? defaultReaction,
        fxKind: kind,
        face: trigger.faceOverride ?? defaultFace,
        faceDurationMs: trigger.faceDurationMs,
        caption: trigger.caption,
        showFxOverlay: trigger.showFxOverlay,
      );
    }
    if (widget.expression == PetMoodExpression.sick &&
        oldWidget.expression != PetMoodExpression.sick) {
      HapticDirector.instance.play(PetHapticPattern.sickShiver);
      SoundDirector.instance.play(PetSoundCue.sickShiver);
    }
    // 切换 Tab / 离开客厅时立刻干净复位连击，避免角标与倒计时残留
    if (oldWidget.isActive && !widget.isActive && _tapComboCount > 0) {
      _resetCombo();
    }
  }

  @override
  void dispose() {
    _detachRoamListener(widget.roamMotionListenable);
    _blinkTimer?.cancel();
    _blinkEndTimer?.cancel();
    _comboResetTimer?.cancel();
    _faceOverrideTimer?.cancel();
    _lookResetTimer?.cancel();
    _cancelReactionSequenceTimers();
    _dragTicker.dispose();
    _dragFrameNotifier.dispose();
    _breatheController.dispose();
    _squishController.dispose();
    _fxController.dispose();
    _stageScaleController.dispose();
    _localPanReleaseController.dispose();
    for (final entry in _floatingCaptions) {
      entry.controller.dispose();
    }
    _floatingCaptions.clear();
    for (final burst in _tapBursts) {
      burst.controller.dispose();
    }
    _tapBursts.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tiltRadians = switch (widget.expression) {
      PetMoodExpression.waitingDecision => 0.14,
      PetMoodExpression.sick => 0.07,
      PetMoodExpression.listening => -0.10,
      _ => 0.0,
    };
    final petDimension = widget.size * 0.84;
    final comboTierIndex = comboTierFor(_tapComboCount).index;
    final comboPalette = comboPaletteFor(comboTierFor(_tapComboCount));
    final anchor =
        _comboAnchor ??
        computeComboAnchorPlacement(
          const Offset(0.75, 0.35),
          widget.size,
        );

    final currentDragFrame = _dragFrameNotifier.value;
    final currentRoamFrame = _resolveCurrentRoamFrame();
    final isWanderActive =
        _activeReaction == PetReactionKind.wander &&
        _squishController.value > 0 &&
        _squishController.value < 1;
    final effectiveLookOffset =
        currentDragFrame.lookOverride ??
        (_lookOffset != Offset.zero
            ? _lookOffset
            : (currentRoamFrame.lookOverride ??
                  widget.externalLookOffset ??
                  Offset.zero));
    final effectiveFaceOverride =
        _faceOverride ??
        widget.externalFaceOverride ??
        _localPanFace ??
        currentDragFrame.faceOverride ??
        currentRoamFrame.faceOverride;

    // 静态 3D 棚拍陶瓷主体、活体动态五官与 3D 配饰层：包入 RepaintBoundary 并作为
    // AnimatedBuilder.child 缓存，呼吸动画 60/120fps 运行期间完全不重建 Widget 树与贴图。
    final staticPetOverlay = RepaintBoundary(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 1. 3D 棚拍透明底陶瓷主体（7 态全覆盖，缺失时自动降级矢量体）
          Positioned.fill(
            child: Pet3dBodyLayer(
              stage: widget.stage,
              expression: widget.expression,
              size: petDimension,
              evolutionPath: widget.evolutionPath,
              isDarkCanvas: widget.isDarkCanvas,
              showGroundShadow:
                  !currentDragFrame.isActive &&
                  !currentRoamFrame.isActive &&
                  !isWanderActive,
            ),
          ),
          // 2. 活体动态五官层（眼窝 AO + 黑曜石玻璃瞳 + 暖琥珀雕塑喙 + 9 表情 + 眨眼 + 视线视差）
          if (widget.stage != PetStage.egg)
            Positioned.fill(
              child: CustomPaint(
                painter: MatteCeramicPetPainter(
                  expression: widget.expression,
                  stage: widget.stage,
                  isDarkCanvas: widget.isDarkCanvas,
                  isBlinking: _isBlinking,
                  pulsePhase: 0,
                  faceOverride: effectiveFaceOverride,
                  lookOffset: effectiveLookOffset,
                  evolutionPath: widget.evolutionPath,
                  ascensionTier: widget.ascensionTier,
                  layer: CeramicPetPaintLayer.faceOnly,
                ),
              ),
            ),
          // 3. 3D 透明配饰分件叠加层：与本体共享同一棵变换树，
          //    呼吸 / 果冻挤压 / 头部微倾 / 注视视差全部自动同步。
          PetAccessoryLayer(
            accessories: widget.accessories,
            stage: widget.stage,
            size: petDimension,
            evolutionPath: widget.evolutionPath,
            lookOffset: effectiveLookOffset,
            isDarkCanvas: widget.isDarkCanvas,
          ),
        ],
      ),
    );

    return RepaintBoundary(
      child: GestureDetector(
        dragStartBehavior: DragStartBehavior.down,
        onTapDown: _handleTapDown,
        onTapCancel: _handleTapCancel,
        onTap: _handleTap,
        onPanStart: widget.disablePanGestures ? null : _handlePanStart,
        onPanUpdate: widget.disablePanGestures ? null : _handlePanUpdate,
        onPanEnd: widget.disablePanGestures ? null : _handlePanEnd,
        onPanCancel: widget.disablePanGestures ? null : _handlePanCancel,
        behavior: widget.transparentCanvas
            ? HitTestBehavior.translucent
            : HitTestBehavior.opaque,
        child: SizedBox(
          width: widget.size,
          height: widget.size,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              // 1. 空气感柔光晕 + 磨砂微立体主体（仅此子树响应呼吸、挤压、拖拽与漫步动画）
              AnimatedBuilder(
                animation: Listenable.merge([
                  _breatheController,
                  _squishController,
                  _fxController,
                  _stageScaleController,
                  _dragFrameNotifier,
                  _localPanReleaseController,
                  if (widget.roamMotionListenable != null)
                    widget.roamMotionListenable!,
                ]),
                child: staticPetOverlay,
                builder: (context, cachedStaticPet) {
                  final stageScale = _currentStageScale();
                  final dragFrame = _dragFrameNotifier.value;
                  final roamFrame = _resolveCurrentRoamFrame();
                  final breathe = Curves.easeInOut.transform(
                    _breatheController.value,
                  );
                  // 漫步期间柔和收减静态呼吸上下浮动，避免与弹性步态起跳相干叠加
                  final dy =
                      (breathe - 0.5) * (roamFrame.isActive ? -2.2 : -7.0);

                  // 虚弱态间歇性克制轻颤（呼应 PRD 虚弱发抖状态）
                  final isSickShiverWindow =
                      widget.expression == PetMoodExpression.sick &&
                      breathe > 0.72 &&
                      breathe < 0.88;
                  final sickJitterX = isSickShiverWindow
                      ? math.sin(breathe * math.pi * 34) * 2.2
                      : 0.0;

                  final rt = computePetReactionTransform(
                    reaction: _activeReaction,
                    progress: _squishController.value,
                    wanderDirSign: _wanderDirSign,
                  );
                  // 高连击时小幅增强 Q 弹形变幅度，越连越有弹性
                  final comboEnergy = _tapComboCount >= kComboBadgeMinCount
                      ? 1.0 + comboTierIndex * 0.07
                      : 1.0;
                  final reactSx = 1.0 + (rt.sx - 1.0) * comboEnergy;
                  final reactSy = 1.0 + (rt.sy - 1.0) * comboEnergy;
                  final reactDx = rt.dx * comboEnergy;
                  final reactDy = rt.dy * comboEnergy;
                  final reactRotate = rt.rotate * comboEnergy;
                  final pressSx = _isPressing ? 1.06 : 1.0;
                  final pressSy = _isPressing ? 0.925 : 1.0;
                  final pressDy = _isPressing ? 3.5 : 0.0;

                  // 客厅原地轻抚 / 拽动弹性跟随与回弹
                  final panDecay = _localPanReleaseController.isAnimating
                      ? (1.0 -
                            Curves.easeOutBack
                                .transform(_localPanReleaseController.value)
                                .clamp(0.0, 1.08))
                      : 0.0;
                  final activePanOffset = _panStartLocal != null
                      ? _localPanOffset
                      : Offset(
                          _localPanDecayFrom.dx * panDecay,
                          _localPanDecayFrom.dy * panDecay,
                        );
                  final localPanDx = activePanOffset.dx;
                  final localPanDy = activePanOffset.dy;
                  final localPanRotate = (localPanDx * 0.011).clamp(
                    -0.16,
                    0.16,
                  );
                  final localPanSx =
                      (1.0 +
                              (localPanDx.abs() - localPanDy.abs()) * 0.0045)
                          .clamp(0.93, 1.08);
                  final localPanSy =
                      (1.0 +
                              (localPanDy.abs() - localPanDx.abs()) * 0.0045)
                          .clamp(0.92, 1.09);

                  // 桌面自由桌宠：二阶弹簧钟摆拎起悬空与 Q 弹落地；自主漫步五幕弹性步态与脱离贴地柔影
                  final nonDragTilt =
                      widget.isDragging || roamFrame.isActive
                          ? 0.0
                          : widget.dragTiltRadians;
                  final roamActiveForStage =
                      roamFrame.isActive && !dragFrame.isActive;
                  final wanderFrame =
                      _activeReaction == PetReactionKind.wander &&
                              _squishController.value > 0 &&
                              _squishController.value < 1
                          ? PetWanderReactionEvaluator.evaluate(
                              _squishController.value,
                              dirSign: _wanderDirSign,
                            )
                          : null;
                  final sx =
                      reactSx *
                      pressSx *
                      dragFrame.scaleX *
                      localPanSx *
                      (roamActiveForStage ? roamFrame.scaleX : 1.0) *
                      stageScale;
                  final sy =
                      reactSy *
                      pressSy *
                      dragFrame.scaleY *
                      localPanSy *
                      (roamActiveForStage ? roamFrame.scaleY : 1.0) *
                      stageScale;

                  final spec = Pet3dBodySpec.of(
                    stage: widget.stage,
                    evolutionPath: widget.evolutionPath,
                  );
                  final shadowUnit = petDimension / 172.0;
                  final shadowScaledUnit =
                      shadowUnit * spec.stageScale * stageScale;
                  final detachedShadowW =
                      (widget.stage == PetStage.egg ? 82.0 : 106.0) *
                      shadowScaledUnit;
                  final detachedShadowH =
                      (widget.stage == PetStage.egg ? 18.0 : 21.0) *
                      shadowUnit *
                      stageScale;
                  final detachedShadowTop =
                      widget.size / 2 +
                      petDimension * 0.04 +
                      (widget.stage == PetStage.egg ? 57.0 : 56.0) *
                          shadowUnit *
                          stageScale -
                      detachedShadowH / 2;

                  final fxT = _fxController.value;
                  final fxVisible = fxT > 0 && fxT < 1;
                  // 高连击档位同步切换窑火色系光晕（暖琥珀 → 赤陶 → 绯釉 → 曜紫 → 天青流金）
                  final comboGlowBoost = _tapComboCount >= kComboBadgeMinCount
                      ? 0.06 +
                            0.055 * comboTierIndex +
                            (comboTierIndex >= 4 ? breathe * 0.08 : 0)
                      : 0.0;
                  final haloDim =
                      widget.size *
                      (0.96 +
                          (fxVisible ? fxT * 0.12 : 0) +
                          comboTierIndex * 0.03);
                  final showAmbientHalo =
                      !widget.transparentCanvas ||
                      _tapComboCount >= kComboBadgeMinCount;

                  return Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      // 空气感柔光晕（透明桌面桌宠模式下仅在连击期间浮现克制窑火柔光，常态保持 0 白边透明轮廓）
                      if (showAmbientHalo)
                        Container(
                          width: haloDim,
                          height: haloDim,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: RadialGradient(
                              colors: widget.transparentCanvas
                                  ? [
                                      comboPalette.haloColor.withValues(
                                        alpha: (0.14 + comboGlowBoost * 0.6)
                                            .clamp(0.0, 0.34),
                                      ),
                                      comboPalette.primary.withValues(
                                        alpha: (0.04 + comboGlowBoost * 0.35)
                                            .clamp(0.0, 0.18),
                                      ),
                                      Colors.transparent,
                                    ]
                                  : widget.isDarkCanvas
                                  ? [
                                      (_tapComboCount >= kComboBadgeMinCount
                                              ? comboPalette.haloColor
                                              : const Color(0xFFF7CE9B))
                                          .withValues(
                                            alpha: (0.19 + comboGlowBoost)
                                                .clamp(0.0, 0.54),
                                          ),
                                      (_tapComboCount >= kComboBadgeMinCount
                                              ? comboPalette.primary
                                              : DirectionATokens.warmAmber)
                                          .withValues(
                                            alpha: (0.05 + comboGlowBoost * 0.65)
                                                .clamp(0.0, 0.32),
                                          ),
                                      Colors.transparent,
                                    ]
                                  : [
                                      Colors.white.withValues(alpha: 0.94),
                                      // 连击时在瓷白画布上染出柔和对应窑火色光晕，层次分明
                                      _tapComboCount >= kComboBadgeMinCount
                                          ? comboPalette.haloColor.withValues(
                                              alpha:
                                                  (0.16 + comboGlowBoost * 0.88)
                                                      .clamp(0.0, 0.46),
                                            )
                                          : Colors.white.withValues(alpha: 0.36),
                                      Colors.transparent,
                                    ],
                              stops: const [0.0, 0.58, 1.0],
                            ),
                          ),
                        ),

                      // 拖拽悬空、自主漫步与原地踱步期间脱离主体的底面贴地柔影（跃起缩轻、落地舒展）
                      if (dragFrame.isActive ||
                          roamActiveForStage ||
                          wanderFrame != null)
                        Positioned(
                          key: ValueKey(
                            dragFrame.isActive
                                ? 'pet_drag_detached_shadow'
                                : 'pet_roam_detached_shadow',
                          ),
                          left: (widget.size - detachedShadowW) * 0.5,
                          top: detachedShadowTop,
                          width: detachedShadowW,
                          height: detachedShadowH,
                          child: IgnorePointer(
                            child: Transform.translate(
                              offset: Offset(
                                dragFrame.isActive
                                    ? dragFrame.shadowOffsetX
                                    : roamActiveForStage
                                    ? roamFrame.shadowOffsetX
                                    : wanderFrame!.shadowOffsetX,
                                0.0,
                              ),
                              child: Transform.scale(
                                scale: dragFrame.isActive
                                    ? dragFrame.shadowScale
                                    : roamActiveForStage
                                    ? roamFrame.shadowScale
                                    : wanderFrame!.shadowScale,
                                child: Opacity(
                                  opacity: dragFrame.isActive
                                      ? dragFrame.shadowOpacity
                                      : roamActiveForStage
                                      ? roamFrame.shadowOpacity
                                      : wanderFrame!.shadowOpacity,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: RadialGradient(
                                        colors: widget.isDarkCanvas
                                            ? const [
                                                Color(0x3DE39D63),
                                                Color(0x12D97736),
                                                Color(0x00000000),
                                              ]
                                            : const [
                                                Color(0x428B7E6F),
                                                Color(0x148B7E6F),
                                                Color(0x008B7E6F),
                                              ],
                                        stops: const [0.0, 0.65, 1.0],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),

                      // 客厅陶瓷茶托底座（安静承托于釉丸之下，被拎起或漫步时柔和淡隐，避免硬切闪烁）
                      if (widget.equippedCoaster != 'none')
                        Positioned(
                          bottom: widget.size * 0.03,
                          child: AnimatedOpacity(
                            duration: const Duration(milliseconds: 180),
                            curve: Curves.easeOutCubic,
                            opacity:
                                (!widget.isDragging &&
                                        !dragFrame.isActive &&
                                        !roamFrame.isActive &&
                                        !widget.isWalking)
                                    ? 1.0
                                    : 0.0,
                            child: PetCoasterLayer(
                              coasterId: widget.equippedCoaster,
                              stageSize: widget.size,
                              isDarkCanvas: widget.isDarkCanvas,
                            ),
                          ),
                        ),

                      // 磨砂微立体主体：外层顶部锚定拖拽钟摆 + 底部脚底支点漫步摇摆 + 内层居中表情/动作变换
                      Transform.translate(
                        key: const ValueKey('pet_drag_motion_transform'),
                        offset: Offset(
                          sickJitterX +
                              reactDx +
                              dragFrame.offsetX +
                              (roamActiveForStage ? roamFrame.offsetX : 0.0) +
                              localPanDx,
                          dy +
                              reactDy +
                              pressDy +
                              dragFrame.offsetY +
                              (roamActiveForStage ? roamFrame.offsetY : 0.0) +
                              localPanDy,
                        ),
                        child: Transform.rotate(
                          key: const ValueKey('pet_drag_pendulum_rotate'),
                          alignment: const Alignment(0.0, -0.56),
                          angle: dragFrame.rotation,
                          child: Transform.rotate(
                            key: const ValueKey('pet_roam_pivot_rotate'),
                            alignment: const Alignment(0.0, 0.56),
                            angle: roamActiveForStage
                                ? roamFrame.rotation
                                : 0.0,
                            child: Transform.rotate(
                              angle:
                                  tiltRadians +
                                  reactRotate +
                                  nonDragTilt +
                                  localPanRotate,
                              child: Transform(
                                alignment: Alignment.center,
                                transform: Matrix4.diagonal3Values(sx, sy, 1),
                                child: SizedBox.square(
                                  dimension: petDimension,
                                  child: Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      Positioned.fill(
                                        child: CustomPaint(
                                          painter: MatteCeramicPetPainter(
                                            expression: widget.expression,
                                            stage: widget.stage,
                                            isDarkCanvas: widget.isDarkCanvas,
                                            isBlinking: _isBlinking,
                                            pulsePhase: breathe,
                                            faceOverride: effectiveFaceOverride,
                                            lookOffset: effectiveLookOffset,
                                            evolutionPath: widget.evolutionPath,
                                            ascensionTier: widget.ascensionTier,
                                            layer:
                                                CeramicPetPaintLayer.dynamicBack,
                                            use3dBodyBackdrop: true,
                                          ),
                                        ),
                                      ),
                                      Positioned.fill(child: cachedStaticPet!),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),

              // 1.5 拖拽专属方向 A 动效层（拎起暖琥珀环 / 悬空风纹 / 高速拖尾 / 晕眩微弧 / 落地缓冲环）
              IgnorePointer(
                child: AnimatedBuilder(
                  animation: _dragFrameNotifier,
                  builder: (context, _) {
                    final df = _dragFrameNotifier.value;
                    if (!df.isActive) return const SizedBox.shrink();
                    return CustomPaint(
                      key: const ValueKey('pet_drag_motion_fx'),
                      size: Size.square(widget.size),
                      painter: PetDragMotionFxPainter(
                        frame: df,
                        isDarkCanvas: widget.isDarkCanvas,
                      ),
                    );
                  },
                ),
              ),

              // 1.55 自主漫步方向 A 地面微反馈层（起步轻尘 / 落地极柔微痕 / 小跑风纹 / 收势缓冲环，常态零绘制）
              IgnorePointer(
                child: AnimatedBuilder(
                  animation: Listenable.merge([
                    _dragFrameNotifier,
                    if (widget.roamMotionListenable != null)
                      widget.roamMotionListenable!,
                  ]),
                  builder: (context, _) {
                    if (_dragFrameNotifier.value.isActive) {
                      return const SizedBox.shrink();
                    }
                    final rf = _resolveCurrentRoamFrame();
                    if (!rf.isActive) return const SizedBox.shrink();
                    return CustomPaint(
                      key: const ValueKey('pet_roam_motion_fx'),
                      size: Size.square(widget.size),
                      painter: PetRoamMotionFxPainter(
                        frame: rf,
                        isDarkCanvas: widget.isDarkCanvas,
                      ),
                    );
                  },
                ),
              ),

              // 1.6 客厅原地轻抚拖动丝带柔光层（常态零绘制）
              if (_localPanTrail.length >= 2)
                IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _localPanReleaseController,
                    builder: (context, _) {
                      final opacity = _panStartLocal != null
                          ? 1.0
                          : (1.0 - _localPanReleaseController.value)
                              .clamp(0.0, 1.0);
                      if (opacity <= 0.01) return const SizedBox.shrink();
                      return CustomPaint(
                        key: const ValueKey('pet_local_pan_trail'),
                        size: Size.square(widget.size),
                        painter: PetLocalPanTrailPainter(
                          points: _localPanTrail,
                          opacity: opacity,
                          isDarkCanvas: widget.isDarkCanvas,
                        ),
                      );
                    },
                  ),
                ),

              // 2. 并发点击冲击波与暖金火花层（独立动画，不随呼吸帧重建）
              for (final burst in _tapBursts)
                IgnorePointer(
                  key: ValueKey('tap_burst_${burst.id}'),
                  child: RepaintBoundary(
                    child: AnimatedBuilder(
                      animation: burst.controller,
                      builder: (context, _) => CustomPaint(
                        size: Size.square(widget.size),
                        painter: PetStageTapBurstPainter(
                          progress: burst.controller.value,
                          originNorm: burst.originNorm,
                          tierIndex: burst.tierIndex,
                          seed: burst.seed,
                          isDarkCanvas: widget.isDarkCanvas,
                        ),
                      ),
                    ),
                  ),
                ),

              // 3. 方向 A 克制暖光微粒与光环特效层（仅在 _fxController 运行时绘制）
              IgnorePointer(
                child: AnimatedBuilder(
                  animation: _fxController,
                  builder: (context, _) {
                    final fxT = _fxController.value;
                    if (fxT <= 0 || fxT >= 1) return const SizedBox.shrink();
                    return CustomPaint(
                      size: Size.square(widget.size),
                      painter: PetStageDirectionAFxPainter(
                        kind: _activeFxKind,
                        progress: fxT,
                        originNorm: _tapOriginNorm,
                        isDarkCanvas: widget.isDarkCanvas,
                        comboBurst: _activeComboBurst,
                      ),
                    );
                  },
                ),
              ),

              // 3.5 方向 A 极简随机动作微情绪符号层（打盹 zZ / 哼歌音符 / 沉思三点 / 喷嚏气流 / 悬空风纹 / 贴贴微心）
              IgnorePointer(
                child: AnimatedBuilder(
                  animation: _squishController,
                  builder: (context, _) {
                    final t = _squishController.value;
                    if (t <= 0 || t >= 1) return const SizedBox.shrink();
                    if (!PetStageReactionEmotePainter.supports(
                      _activeReaction,
                    )) {
                      return const SizedBox.shrink();
                    }
                    return CustomPaint(
                      size: Size.square(widget.size),
                      painter: PetStageReactionEmotePainter(
                        reaction: _activeReaction,
                        progress: t,
                        isDarkCanvas: widget.isDarkCanvas,
                        wanderDirSign: _wanderDirSign,
                      ),
                    );
                  },
                ),
              ),

              // 4. 并发弧线弹性数值微浮标（脱离呼吸循环，独立动画）
              for (final entry in _floatingCaptions)
                PetStageFloatingCaptionBubble(
                  key: ValueKey('pet_caption_${entry.id}'),
                  entry: entry,
                  stageSize: widget.size,
                  isDarkCanvas: widget.isDarkCanvas,
                ),

              // 5. 连击角标：跟随点击位置并智能推离手指与五官，平滑滑动不遮挡主体
              AnimatedPositioned(
                duration: const Duration(milliseconds: 150),
                curve: Curves.easeOutCubic,
                left: anchor.x,
                top: anchor.y,
                child: FractionalTranslation(
                  translation: Offset(anchor.alignRight ? -1.0 : 0.0, 0.0),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: ScaleTransition(
                        scale: Tween<double>(
                          begin: 0.88,
                          end: 1.0,
                        ).animate(animation),
                        child: child,
                      ),
                    ),
                    child: _tapComboCount >= kComboBadgeMinCount
                        ? ComboBadgeOverlay(
                            key: const ValueKey('combo_badge'),
                            count: _tapComboCount,
                            pulseSeed: _comboPulseSeed,
                            isDarkCanvas: widget.isDarkCanvas,
                            alignRight: anchor.alignRight,
                            onExpired: _resetCombo,
                          )
                        : const SizedBox.shrink(
                            key: ValueKey('combo_badge_hidden'),
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
