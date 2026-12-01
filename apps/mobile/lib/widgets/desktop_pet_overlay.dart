import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../protocol/models.dart';
import '../services/desktop_pet_controller.dart';
import '../services/feedback_choreographer.dart';
import '../services/haptic_director.dart';
import '../services/sound_director.dart';
import '../services/sound_models.dart';
import '../theme/direction_a_theme.dart';
import 'glaze_coin_icon.dart';
import 'pet_roam_motion.dart';
import 'pet_stage_view.dart';
import 'pet_teleport_portal.dart';

// 方向 A · 真正 QQ 宠物无边框透明自由桌宠视图
// 浮于桌面任意位置与其他应用之上：常态零边框纯 3D 釉丸，悬停浮现精简照料/工作台胶囊，
// 拖拽可跨屏自由移动，右键唤出 macOS 原生 QQ 宠物菜单，AI 待拍板直接浮现合规轻决策气泡。
class DesktopPetOverlayView extends StatefulWidget {
  const DesktopPetOverlayView({
    super.key,
    required this.snapshot,
    required this.preferences,
    required this.alwaysOnTop,
    this.isActive = true,
    required this.nativeHovering,
    required this.isDragging,
    required this.dragTiltRadians,
    this.dragVelocity = Offset.zero,
    required this.isWalking,
    required this.walkPhase,
    this.roamMotionListenable,
    required this.externalLookOffset,
    this.teleportState = DesktopPetTeleportState.idle,
    this.fxTrigger,
    this.whisperMessage,
    this.whisperTone = WhisperTone.calm,
    required this.onTapSettled,
    required this.onComboMilestone,
    required this.onComboEnd,
    required this.onCareAction,
    required this.onResolveDecision,
    required this.onOpenInbox,
    required this.onOpenVoice,
    required this.onToggleRoaming,
    required this.onExpandWorkbench,
    required this.onRequestContextMenu,
    required this.onDragStart,
    this.onDragUpdate,
    required this.onDragEnd,
    required this.onHitRegionsChanged,
    this.onScaleTransitionComplete,
  });

  final PocketPetSnapshot snapshot;
  final DesktopPetPreferences preferences;
  final bool alwaysOnTop;

  /// 独立桌宠窗口当前是否可见（隐藏时暂停呼吸/连击动画并清理残留悬停栏）
  final bool isActive;
  final bool nativeHovering;
  final bool isDragging;
  final double dragTiltRadians;
  final Offset dragVelocity;
  final bool isWalking;
  final double walkPhase;
  final ValueListenable<PetRoamMotionFrame>? roamMotionListenable;
  final Offset externalLookOffset;
  final DesktopPetTeleportState teleportState;
  final PetFxTrigger? fxTrigger;
  final String? whisperMessage;
  final WhisperTone whisperTone;
  final ValueChanged<int> onTapSettled;
  final ValueChanged<int> onComboMilestone;
  final ValueChanged<int> onComboEnd;
  final ValueChanged<PetAction> onCareAction;
  final void Function(PendingDecision decision, DecisionResolution resolution)
  onResolveDecision;
  final VoidCallback onOpenInbox;
  final VoidCallback onOpenVoice;
  final VoidCallback onToggleRoaming;
  final VoidCallback onExpandWorkbench;
  final VoidCallback onRequestContextMenu;
  final VoidCallback onDragStart;
  final ValueChanged<Offset>? onDragUpdate;
  final VoidCallback onDragEnd;
  final ValueChanged<List<Rect>> onHitRegionsChanged;

  /// 体型大小过渡动画自然落定后的回调（用于缩小体型后静默收缩透明窗口）
  final ValueChanged<DesktopPetScalePreset>? onScaleTransitionComplete;

  @override
  State<DesktopPetOverlayView> createState() => _DesktopPetOverlayViewState();
}

class _DesktopPetOverlayViewState extends State<DesktopPetOverlayView>
    with SingleTickerProviderStateMixin {
  bool _localHovering = false;
  bool _dockGraceVisible = false;
  Timer? _hoverHideTimer;
  String _lastHitSignature = '';

  late final AnimationController _scaleController;
  late DesktopPetScalePreset _activeTargetPreset;
  late double _fromPetSize;
  late double _toPetSize;
  late double _fromBottomSpace;
  late double _toBottomSpace;
  late double _renderBaseSize;

  bool get _effectiveHover =>
      widget.nativeHovering || _localHovering || _dockGraceVisible;

  @override
  void initState() {
    super.initState();
    final preset = widget.preferences.scalePreset;
    _activeTargetPreset = preset;
    _fromPetSize = preset.petStageSize;
    _toPetSize = preset.petStageSize;
    _fromBottomSpace = DesktopPetScaleTransition.nominalBottomSpaceForPreset(
      preset,
    );
    _toBottomSpace = _fromBottomSpace;
    _renderBaseSize = preset.petStageSize;
    _scaleController = AnimationController(
      vsync: this,
      duration: DesktopPetScaleTransition.duration,
      value: 1.0,
    );
    _scaleController.addStatusListener(_handleScaleStatusChanged);
  }

  DesktopPetScaleFrame _currentScaleFrame() {
    return DesktopPetScaleTransition.evaluate(
      fromSize: _fromPetSize,
      toSize: _toPetSize,
      fromBottomSpace: _fromBottomSpace,
      toBottomSpace: _toBottomSpace,
      progress: _scaleController.value,
    );
  }

  void _handleScaleStatusChanged(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;
    final settledPreset = _activeTargetPreset;
    setState(() {
      _fromPetSize = _toPetSize;
      _fromBottomSpace = _toBottomSpace;
      _renderBaseSize = _toPetSize;
    });
    widget.onScaleTransitionComplete?.call(settledPreset);
  }

  @override
  void didUpdateWidget(covariant DesktopPetOverlayView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextPreset = widget.preferences.scalePreset;
    if (nextPreset != _activeTargetPreset) {
      final currentFrame = _currentScaleFrame();
      _activeTargetPreset = nextPreset;
      _fromPetSize = currentFrame.visualSize;
      _toPetSize = nextPreset.petStageSize;
      _fromBottomSpace = currentFrame.bottomSpace;
      _toBottomSpace = DesktopPetScaleTransition.nominalBottomSpaceForPreset(
        nextPreset,
      );
      // 过渡期间始终以更大那档作为高清基准尺寸，确保缩放全程锐利且 RepaintBoundary 零重建
      _renderBaseSize = math.max(
        _renderBaseSize,
        math.max(_fromPetSize, _toPetSize),
      );
      _scaleController.forward(from: 0.0);
    }
    if (!widget.isActive && oldWidget.isActive) {
      _hoverHideTimer?.cancel();
      _localHovering = false;
      _dockGraceVisible = false;
    } else if (widget.nativeHovering && !oldWidget.nativeHovering) {
      _hoverHideTimer?.cancel();
      if (!_dockGraceVisible) {
        setState(() => _dockGraceVisible = true);
      }
    } else if (!widget.nativeHovering &&
        oldWidget.nativeHovering &&
        !_localHovering) {
      _scheduleHideHoverDock();
    }
  }

  @override
  void dispose() {
    _hoverHideTimer?.cancel();
    _scaleController.removeStatusListener(_handleScaleStatusChanged);
    _scaleController.dispose();
    super.dispose();
  }

  void _handleLocalHoverChange(bool inside) {
    if (_localHovering == inside) return;
    _hoverHideTimer?.cancel();
    if (inside) {
      setState(() {
        _localHovering = true;
        _dockGraceVisible = true;
      });
    } else {
      setState(() => _localHovering = false);
      if (!widget.nativeHovering) {
        _scheduleHideHoverDock();
      }
    }
  }

  void _scheduleHideHoverDock() {
    _hoverHideTimer?.cancel();
    _hoverHideTimer = Timer(const Duration(milliseconds: 280), () {
      if (!mounted) return;
      if (!widget.nativeHovering && !_localHovering) {
        setState(() => _dockGraceVisible = false);
      }
    });
  }

  void _syncHitRegionsIfNeeded({
    required Size canvasSize,
    required Rect petRect,
    required bool hasTopCard,
    required bool showHoverDock,
    required bool hasCoinDrop,
    required bool hasCareHint,
  }) {
    final signature =
        '${canvasSize.width.round()}x${canvasSize.height.round()}|'
        '${petRect.width.round()}x${petRect.top.round()}|'
        '${hasTopCard ? 1 : 0}|${showHoverDock ? 1 : 0}|'
        '${hasCoinDrop ? 1 : 0}|${hasCareHint ? 1 : 0}';
    if (signature == _lastHitSignature) return;
    _lastHitSignature = signature;

    final rects = <Rect>[
      // 1. 宠物主体可交互热区（带轻微边缘容错）
      petRect.inflate(10),
    ];

    if (hasTopCard) {
      // 2. 顶部气泡 / 待拍板卡片 + 向下无缝衔接桥接区
      final topRect = Rect.fromLTWH(
        10,
        4,
        (canvasSize.width - 20).clamp(120.0, canvasSize.width),
        (petRect.top + 12).clamp(64.0, canvasSize.height),
      );
      rects.add(topRect);
    }

    if (showHoverDock) {
      // 3. 底部悬停快捷栏 + 向上无缝衔接桥接区（防止移向按钮途中掉出悬停态）
      final dockTop = (petRect.bottom - 18).clamp(0.0, canvasSize.height);
      final dockRect = Rect.fromLTWH(
        10,
        dockTop,
        (canvasSize.width - 20).clamp(160.0, canvasSize.width),
        (canvasSize.height - dockTop - 2).clamp(44.0, canvasSize.height),
      );
      rects.add(dockRect);
    }

    if (hasCoinDrop) {
      rects.add(
        Rect.fromLTWH(
          (petRect.right - 22).clamp(0.0, canvasSize.width - 72),
          (petRect.top - 4).clamp(0.0, canvasSize.height - 32),
          78,
          36,
        ),
      );
    }

    if (hasCareHint) {
      rects.add(
        Rect.fromLTWH(
          (petRect.left - 24).clamp(0.0, canvasSize.width - 44),
          (petRect.top + 8).clamp(0.0, canvasSize.height - 40),
          44,
          44,
        ),
      );
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onHitRegionsChanged(rects);
    });
  }

  @override
  Widget build(BuildContext context) {
    final isTeleporting = widget.teleportState.isActive;
    final topDecision = widget.snapshot.pendingDecisions.isNotEmpty
        ? widget.snapshot.pendingDecisions.first
        : null;
    final showWhisper =
        !isTeleporting &&
        topDecision == null &&
        widget.whisperMessage != null &&
        widget.whisperMessage!.trim().isNotEmpty;
    final hasTopCard = !isTeleporting && (topDecision != null || showWhisper);
    final showHoverDock = _effectiveHover && !widget.isDragging && !isTeleporting;
    final hasCoinDrop = !isTeleporting && widget.snapshot.events.coinDrop > 0;
    final careQuickHint = _resolveCareQuickHint(widget.snapshot);
    final hasCareHint =
        !isTeleporting && careQuickHint != null && topDecision == null;

    final isWindowsMiniSurface =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

    final Widget overlayContent = Material(
      key: const ValueKey('desktop_pet_overlay'),
      type: MaterialType.transparency,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final canvasW = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : widget.preferences.scalePreset.windowSize.width;
          final canvasH = constraints.maxHeight.isFinite
              ? constraints.maxHeight
              : widget.preferences.scalePreset.windowSize.height;
          final canvasSize = Size(canvasW, canvasH);

          return AnimatedBuilder(
            animation: _scaleController,
            builder: (context, _) {
              final scaleFrame = _currentScaleFrame();
              final petRect = DesktopPetScaleTransition.resolvePetRect(
                canvasSize: canvasSize,
                petSize: scaleFrame.visualSize,
                bottomSpace: scaleFrame.bottomSpace,
              );
              final petTop = petRect.top;
              final petSize = petRect.width;

              // 过渡动画期间保持 renderSize 恒定为更大那档，配合底部中心 GPU Transform 实现零重建零闪烁弹性缩放
              final renderSize = scaleFrame.isAnimating
                  ? _renderBaseSize
                  : petSize;
              final renderPetRect = Rect.fromLTWH(
                (canvasW - renderSize) * 0.5,
                petRect.bottom - renderSize,
                renderSize,
                renderSize,
              );
              final renderScaleX = scaleFrame.isAnimating
                  ? (petSize / renderSize) * scaleFrame.stretchX
                  : 1.0;
              final renderScaleY = scaleFrame.isAnimating
                  ? (petSize / renderSize) * scaleFrame.stretchY
                  : 1.0;

              // 避免缩放过渡期间 60Hz 频繁跨桥刷新穿透热区，待落定后立即上报精准热区
              if (!scaleFrame.isAnimating) {
                _syncHitRegionsIfNeeded(
                  canvasSize: canvasSize,
                  petRect: petRect,
                  hasTopCard: hasTopCard,
                  showHoverDock: showHoverDock,
                  hasCoinDrop: hasCoinDrop,
                  hasCareHint: hasCareHint,
                );
              }

              return Stack(
                clipBehavior: Clip.none,
                children: [
                  // 0. 体型切换过渡期暖琥珀微光涟漪（方向 A 克制光泽，常态零绘制）
                  if (!isTeleporting && scaleFrame.haloOpacity > 0.005)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          key: const ValueKey('desktop_pet_scale_halo'),
                          painter: _DesktopPetScaleHaloPainter(
                            center: Offset(
                              petRect.center.dx,
                              petRect.bottom - petRect.height * 0.44,
                            ),
                            radius: petRect.width * 0.46 * scaleFrame.haloScale,
                            opacity: scaleFrame.haloOpacity,
                          ),
                        ),
                      ),
                    ),

                  // 1. 顶部按需气泡层：优先展示 AI 待拍板轻卡片，其次展示轻语对话气泡（瞬移穿门期间自动收起防穿帮）
                  Positioned(
                    left: 10,
                    right: 10,
                    bottom: (canvasH - petTop - 8).clamp(petSize, canvasH - 8),
                    child: IgnorePointer(
                      ignoring: isTeleporting,
                      child: MouseRegion(
                        onEnter: (_) => _handleLocalHoverChange(true),
                        onExit: (_) => _handleLocalHoverChange(false),
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          switchInCurve: Curves.easeOutBack,
                          switchOutCurve: Curves.easeInCubic,
                          child: !isTeleporting && topDecision != null
                              ? _DesktopPetDecisionBubble(
                                  key: ValueKey(
                                    'pet_decision_${topDecision.decisionId}',
                                  ),
                                  decision: topDecision,
                                  onResolve: (res) => widget.onResolveDecision(
                                    topDecision,
                                    res,
                                  ),
                                  onOpenWorkbenchInbox: widget.onOpenInbox,
                                )
                              : showWhisper
                              ? _DesktopPetSpeechBubble(
                                  key: ValueKey(
                                    'pet_whisper_${widget.whisperMessage}',
                                  ),
                                  message: widget.whisperMessage!,
                                  tone: widget.whisperTone,
                                )
                              : const SizedBox.shrink(
                                  key: ValueKey('pet_top_bubble_empty'),
                                ),
                        ),
                      ),
                    ),
                  ),

                  // 2. 中央无边框 3D 陶瓷桌宠主体 + 窑光裂隙传送门三明治舞台（底部中心锚定平滑缩放）
                  Positioned.fill(
                    child: PetTeleportPortalStage(
                      canvasSize: canvasSize,
                      petRect: renderPetRect,
                      teleportState: widget.teleportState,
                      petBuilder: (context, portalFrame) => Transform(
                        key: const ValueKey('desktop_pet_scale_transform'),
                        alignment: Alignment.bottomCenter,
                        transform: Matrix4.diagonal3Values(
                          renderScaleX,
                          renderScaleY,
                          1.0,
                        ),
                        child: IgnorePointer(
                          ignoring: isTeleporting,
                          child: MouseRegion(
                            cursor: widget.isDragging
                                ? SystemMouseCursors.grabbing
                                : SystemMouseCursors.grab,
                            onEnter: (_) => _handleLocalHoverChange(true),
                            onExit: (_) => _handleLocalHoverChange(false),
                            child: GestureDetector(
                              key: const ValueKey('desktop_pet_drag_surface'),
                              behavior: HitTestBehavior.translucent,
                              onSecondaryTapUp: (_) =>
                                  widget.onRequestContextMenu(),
                              onPanStart: (_) => widget.onDragStart(),
                              onPanUpdate: (details) =>
                                  widget.onDragUpdate?.call(details.delta),
                              onPanEnd: (_) => widget.onDragEnd(),
                              onPanCancel: widget.onDragEnd,
                              child: PetStageView(
                                expression: widget.snapshot.expression,
                                stage: widget.snapshot.pet.stage,
                                evolutionPath: widget.snapshot.pet.evolutionPath,
                                ascensionTier: widget.snapshot.pet.ascensionTier,
                                accessories: widget.snapshot.pet.accessories,
                                equippedCoaster: isTeleporting
                                    ? 'none'
                                    : widget.snapshot.pet.equippedCoaster,
                                fxTrigger: widget.fxTrigger,
                                size: renderSize,
                                transparentCanvas: true,
                                disablePanGestures: true,
                                externalLookOffset:
                                    portalFrame.lookOverride ??
                                    widget.externalLookOffset,
                                externalFaceOverride: portalFrame.faceOverride,
                                isDragging: widget.isDragging,
                                dragTiltRadians: widget.dragTiltRadians,
                                dragVelocity: widget.dragVelocity,
                                isWalking: widget.isWalking,
                                walkPhase: widget.walkPhase,
                                roamMotionListenable:
                                    widget.roamMotionListenable,
                                isActive: widget.isActive,
                                onTapSettled: widget.onTapSettled,
                                onComboMilestone: widget.onComboMilestone,
                                onComboEnd: widget.onComboEnd,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),

                  // 3. 按需浮现的掉落釉币微胶囊（右肩侧，单击直收）
                  if (hasCoinDrop)
                    Positioned(
                      left: (petRect.right - 22).clamp(8.0, canvasW - 86),
                      top: (petRect.top + 4).clamp(6.0, canvasH - 42),
                      child: MouseRegion(
                        onEnter: (_) => _handleLocalHoverChange(true),
                        onExit: (_) => _handleLocalHoverChange(false),
                        child: _DesktopPetCoinChip(
                          amount: widget.snapshot.events.coinDrop,
                          onTap: () =>
                              widget.onCareAction(const CollectCoinsAction()),
                        ),
                      ),
                    ),

                  // 4. 轻量状态提醒微标（仅生病 / 饥饿 / 需清理时浮现于左肩，单击立即照料）
                  if (hasCareHint)
                    Positioned(
                      left: (petRect.left - 12).clamp(8.0, canvasW - 44),
                      top: (petRect.top + 12).clamp(6.0, canvasH - 44),
                      child: MouseRegion(
                        onEnter: (_) => _handleLocalHoverChange(true),
                        onExit: (_) => _handleLocalHoverChange(false),
                        child: Tooltip(
                          message: careQuickHint.tooltip,
                          child: InkWell(
                            key: const ValueKey('desktop_pet_care_hint_badge'),
                            borderRadius: BorderRadius.circular(99),
                            onTap: () =>
                                widget.onCareAction(careQuickHint.action),
                            child: Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.94),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: DirectionATokens.warmAmber.withValues(
                                    alpha: 0.45,
                                  ),
                                ),
                                boxShadow: DirectionATokens.softCardShadow,
                              ),
                              child: Icon(
                                careQuickHint.icon,
                                size: 15,
                                color: DirectionATokens.warmAmber,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),

                  // 5. 底部悬停轻浮胶囊栏（鼠标移开后完全隐身且透明穿透）
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: 6,
                    child: IgnorePointer(
                      ignoring: !showHoverDock,
                      child: MouseRegion(
                        onEnter: (_) => _handleLocalHoverChange(true),
                        onExit: (_) => _handleLocalHoverChange(false),
                        child: AnimatedOpacity(
                          duration: const Duration(milliseconds: 160),
                          curve: Curves.easeOutCubic,
                          opacity: showHoverDock ? 1.0 : 0.0,
                          child: AnimatedScale(
                            duration: const Duration(milliseconds: 170),
                            curve: Curves.easeOutCubic,
                            scale: showHoverDock ? 1.0 : 0.92,
                            child: Center(
                              child: _DesktopPetHoverDock(
                                snapshot: widget.snapshot,
                                roamingEnabled:
                                    widget.preferences.roamingEnabled,
                                onCareAction: widget.onCareAction,
                                onToggleRoaming: widget.onToggleRoaming,
                                onOpenInbox: widget.onOpenInbox,
                                onOpenVoice: widget.onOpenVoice,
                                onExpandWorkbench: widget.onExpandWorkbench,
                                onOpenContextMenu: widget.onRequestContextMenu,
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
          );
        },
      ),
    );

    if (isWindowsMiniSurface) {
      // 标准 Windows Flutter 宿主采用不透明 D3D SwapChain，无边框迷你窗需铺设方向 A 瓷白圆角卡片防黑底
      return ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: DecoratedBox(
          key: const ValueKey('windows_mini_pet_surface'),
          decoration: BoxDecoration(
            gradient: DirectionATokens.livingRoomGradient,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: DirectionATokens.subtleLine),
          ),
          child: overlayContent,
        ),
      );
    }

    return overlayContent;
  }

  ({IconData icon, String tooltip, PetAction action})? _resolveCareQuickHint(
    PocketPetSnapshot snapshot,
  ) {
    if (snapshot.stats.isSick) {
      return (
        icon: Icons.medication_outlined,
        tooltip: '釉丸有点虚弱，点击用药',
        action: const MedicineAction(),
      );
    }
    if (snapshot.events.poopCount > 0) {
      return (
        icon: Icons.cleaning_services_outlined,
        tooltip: '桌边有 ${snapshot.events.poopCount} 处待清理',
        action: const CleanAction(),
      );
    }
    if (snapshot.stats.hunger <= 35) {
      return (
        icon: Icons.rice_bowl_outlined,
        tooltip: '肚子饿了，点击喂一顿正餐',
        action: const FeedAction(),
      );
    }
    return null;
  }
}

/// 方向 A 克制暖琥珀尺寸呼吸光环（仅在体型过渡期间柔和荡开或收拢，常态完全不绘制）
class _DesktopPetScaleHaloPainter extends CustomPainter {
  const _DesktopPetScaleHaloPainter({
    required this.center,
    required this.radius,
    required this.opacity,
  });

  final Offset center;
  final double radius;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    if (opacity <= 0.005 || radius <= 2.0) return;

    final glowRect = Rect.fromCircle(center: center, radius: radius * 1.18);
    canvas.drawCircle(
      center,
      radius * 1.18,
      Paint()
        ..shader = RadialGradient(
          colors: [
            DirectionATokens.warmAmber.withValues(alpha: opacity * 0.28),
            const Color(0xFFF7CE9B).withValues(alpha: opacity * 0.12),
            Colors.transparent,
          ],
          stops: const [0.45, 0.78, 1.0],
        ).createShader(glowRect),
    );

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = DirectionATokens.warmAmber.withValues(alpha: opacity * 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.25,
    );
  }

  @override
  bool shouldRepaint(covariant _DesktopPetScaleHaloPainter oldDelegate) =>
      oldDelegate.center != center ||
      oldDelegate.radius != radius ||
      oldDelegate.opacity != opacity;
}

class _DesktopPetCoinChip extends StatelessWidget {
  const _DesktopPetCoinChip({required this.amount, required this.onTap});

  final int amount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const ValueKey('desktop_pet_collect_coins'),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.95),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: DirectionATokens.warmAmber.withValues(alpha: 0.45),
          ),
          boxShadow: DirectionATokens.softCardShadow,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const GlazeCoinIcon(size: 13),
            const SizedBox(width: 4),
            Text(
              '+$amount',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: DirectionATokens.warmAmber,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DesktopPetSpeechBubble extends StatelessWidget {
  const _DesktopPetSpeechBubble({
    super.key,
    required this.message,
    required this.tone,
  });

  final String message;
  final WhisperTone tone;

  @override
  Widget build(BuildContext context) {
    final accentColor = switch (tone) {
      WhisperTone.highRisk => DirectionATokens.dangerCrimson,
      WhisperTone.decision ||
      WhisperTone.celebrate ||
      WhisperTone.sync ||
      WhisperTone.notice => DirectionATokens.warmAmber,
      WhisperTone.calm => DirectionATokens.graphiteInk,
    };

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          key: const ValueKey('desktop_pet_speech_bubble'),
          constraints: const BoxConstraints(maxWidth: 252),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xF5FAF9F6),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: tone == WhisperTone.calm
                  ? DirectionATokens.subtleLine
                  : accentColor.withValues(alpha: 0.35),
              width: 1,
            ),
            boxShadow: const [
              BoxShadow(
                color: Color(0x1F1C1B1A),
                blurRadius: 16,
                offset: Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (tone != WhisperTone.calm) ...[
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: accentColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 7),
              ],
              Flexible(
                child: Text(
                  message,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 11.5,
                    height: 1.35,
                    fontWeight: FontWeight.w500,
                    color: DirectionATokens.graphiteInk,
                  ),
                ),
              ),
            ],
          ),
        ),
        CustomPaint(
          size: const Size(12, 6),
          painter: _BubbleTailPainter(
            fillColor: const Color(0xF5FAF9F6),
            borderColor: tone == WhisperTone.calm
                ? DirectionATokens.subtleLine
                : accentColor.withValues(alpha: 0.35),
          ),
        ),
      ],
    );
  }
}

// 桌宠顶部悬浮 AI 轻决策气泡（严格遵守 AGENTS.md §7 安全分级红线：
// low/medium 可直批；high 严禁单击批准，强制 1000ms 长按蓄力；critical 禁直批仅跳工作台看 Diff）
class _DesktopPetDecisionBubble extends StatefulWidget {
  const _DesktopPetDecisionBubble({
    super.key,
    required this.decision,
    required this.onResolve,
    required this.onOpenWorkbenchInbox,
  });

  final PendingDecision decision;
  final ValueChanged<DecisionResolution> onResolve;
  final VoidCallback onOpenWorkbenchInbox;

  @override
  State<_DesktopPetDecisionBubble> createState() =>
      _DesktopPetDecisionBubbleState();
}

class _DesktopPetDecisionBubbleState extends State<_DesktopPetDecisionBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _holdController;

  @override
  void initState() {
    super.initState();
    _holdController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    );
    _holdController.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        HapticDirector.instance.play(PetHapticPattern.holdConfirm);
        SoundDirector.instance.play(PetSoundCue.holdConfirm);
        _submit('approved');
      }
    });
  }

  @override
  void dispose() {
    _holdController.dispose();
    super.dispose();
  }

  void _submit(String outcome, {String? optionId}) {
    widget.onResolve(
      DecisionResolution(
        decisionId: widget.decision.decisionId,
        outcome: outcome,
        selectedOptionId: optionId,
        resolvedFrom: 'mac',
        resolvedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.decision;
    final isCritical = d.riskLevel == DecisionRiskLevel.critical;
    final isHigh = d.riskLevel == DecisionRiskLevel.high;
    final accent = (isCritical || isHigh)
        ? DirectionATokens.dangerCrimson
        : DirectionATokens.warmAmber;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          key: const ValueKey('desktop_pet_decision_bubble'),
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(11, 9, 11, 9),
          decoration: BoxDecoration(
            color: const Color(0xFAFAF9F6),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: accent.withValues(alpha: 0.42),
              width: 1.1,
            ),
            boxShadow: const [
              BoxShadow(
                color: Color(0x241C1B1A),
                blurRadius: 18,
                offset: Offset(0, 7),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${d.source} · ${d.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: (isCritical || isHigh)
                            ? DirectionATokens.dangerCrimson
                            : DirectionATokens.graphiteInk,
                      ),
                    ),
                  ),
                  InkWell(
                    key: const ValueKey('desktop_pet_decision_open_inbox'),
                    borderRadius: BorderRadius.circular(99),
                    onTap: widget.onOpenWorkbenchInbox,
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                      child: Icon(
                        Icons.open_in_full_rounded,
                        size: 13,
                        color: DirectionATokens.mutedStone,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                d.summary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 10.5,
                  color: DirectionATokens.mutedStone,
                ),
              ),
              const SizedBox(height: 7),
              if (isCritical)
                SizedBox(
                  width: double.infinity,
                  height: 28,
                  child: FilledButton(
                    key: const ValueKey('desktop_pet_decision_critical_review'),
                    onPressed: widget.onOpenWorkbenchInbox,
                    style: FilledButton.styleFrom(
                      backgroundColor: DirectionATokens.dangerCrimson,
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: Size.zero,
                    ),
                    child: const Text(
                      '极高危 · 去工作台审阅 Diff',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                    ),
                  ),
                )
              else if (d.kind == DecisionKind.choice &&
                  (d.options?.isNotEmpty ?? false))
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: d.options!.take(3).map((opt) {
                    return InkWell(
                      key: ValueKey('desktop_pet_choice_${opt.id}'),
                      borderRadius: BorderRadius.circular(99),
                      onTap: () => _submit('selected', optionId: opt.id),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: DirectionATokens.warmMist,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          opt.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: DirectionATokens.graphiteInk,
                          ),
                        ),
                      ),
                    );
                  }).toList(growable: false),
                )
              else if (isHigh)
                Row(
                  children: [
                    SizedBox(
                      height: 28,
                      child: OutlinedButton(
                        key: const ValueKey('desktop_pet_decision_deny'),
                        onPressed: () => _submit('denied'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: DirectionATokens.charcoalSub,
                          side: const BorderSide(
                            color: DirectionATokens.subtleLine,
                          ),
                          shape: const StadiumBorder(),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          minimumSize: Size.zero,
                        ),
                        child: const Text('拒绝', style: TextStyle(fontSize: 11)),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Listener(
                        key: const ValueKey('desktop_pet_decision_high_hold'),
                        behavior: HitTestBehavior.opaque,
                        onPointerDown: (event) {
                          if (event.buttons != 0 &&
                              (event.buttons & kPrimaryButton) == 0) {
                            return;
                          }
                          HapticDirector.instance.play(
                            PetHapticPattern.holdTickLight,
                          );
                          _holdController.forward(from: 0);
                        },
                        onPointerUp: (_) {
                          if (_holdController.status !=
                              AnimationStatus.completed) {
                            _holdController.reverse();
                          }
                        },
                        onPointerCancel: (_) {
                          if (_holdController.status !=
                              AnimationStatus.completed) {
                            _holdController.reverse();
                          }
                        },
                        child: AnimatedBuilder(
                          animation: _holdController,
                          builder: (context, _) {
                            final p = _holdController.value;
                            return ClipRRect(
                              borderRadius: BorderRadius.circular(99),
                              child: Container(
                                height: 28,
                                color: DirectionATokens.dangerSoft,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    FractionallySizedBox(
                                      alignment: Alignment.centerLeft,
                                      widthFactor: p,
                                      child: Container(
                                        color: DirectionATokens.dangerCrimson,
                                      ),
                                    ),
                                    Center(
                                      child: Text(
                                        p > 0.05 ? '蓄力确认中…' : '长按 1s 批准',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: p > 0.45
                                              ? Colors.white
                                              : DirectionATokens.dangerCrimson,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                )
              else
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 28,
                        child: OutlinedButton(
                          key: const ValueKey('desktop_pet_decision_deny'),
                          onPressed: () => _submit('denied'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: DirectionATokens.charcoalSub,
                            side: const BorderSide(
                              color: DirectionATokens.subtleLine,
                            ),
                            shape: const StadiumBorder(),
                            padding: EdgeInsets.zero,
                            minimumSize: Size.zero,
                          ),
                          child: const Text('拒绝', style: TextStyle(fontSize: 11)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: SizedBox(
                        height: 28,
                        child: FilledButton(
                          key: const ValueKey('desktop_pet_decision_approve'),
                          onPressed: () => _submit('approved'),
                          style: FilledButton.styleFrom(
                            backgroundColor: DirectionATokens.graphiteInk,
                            shape: const StadiumBorder(),
                            padding: EdgeInsets.zero,
                            minimumSize: Size.zero,
                          ),
                          child: const Text(
                            '确认执行',
                            style: TextStyle(fontSize: 11),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        CustomPaint(
          size: const Size(12, 6),
          painter: _BubbleTailPainter(
            fillColor: const Color(0xFAFAF9F6),
            borderColor: accent.withValues(alpha: 0.42),
          ),
        ),
      ],
    );
  }
}

class _BubbleTailPainter extends CustomPainter {
  const _BubbleTailPainter({
    required this.fillColor,
    required this.borderColor,
  });

  final Color fillColor;
  final Color borderColor;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width * 0.5, size.height)
      ..lineTo(size.width, 0)
      ..close();
    canvas.drawPath(path, Paint()..color = fillColor);

    final edgePath = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width * 0.5, size.height)
      ..lineTo(size.width, 0);
    canvas.drawPath(
      edgePath,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(covariant _BubbleTailPainter oldDelegate) =>
      oldDelegate.fillColor != fillColor ||
      oldDelegate.borderColor != borderColor;
}

class _DesktopPetHoverDock extends StatelessWidget {
  const _DesktopPetHoverDock({
    required this.snapshot,
    required this.roamingEnabled,
    required this.onCareAction,
    required this.onToggleRoaming,
    required this.onOpenInbox,
    required this.onOpenVoice,
    required this.onExpandWorkbench,
    required this.onOpenContextMenu,
  });

  final PocketPetSnapshot snapshot;
  final bool roamingEnabled;
  final ValueChanged<PetAction> onCareAction;
  final VoidCallback onToggleRoaming;
  final VoidCallback onOpenInbox;
  final VoidCallback onOpenVoice;
  final VoidCallback onExpandWorkbench;
  final VoidCallback onOpenContextMenu;

  @override
  Widget build(BuildContext context) {
    final isSick = snapshot.stats.isSick;
    final pendingCount = snapshot.pendingDecisions.length;
    final hasHighRisk = snapshot.pendingDecisions.any(
      (d) =>
          d.riskLevel == DecisionRiskLevel.high ||
          d.riskLevel == DecisionRiskLevel.critical,
    );

    return Container(
      key: const ValueKey('desktop_pet_hover_dock'),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xF2FAF9F6),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: DirectionATokens.subtleLine),
        boxShadow: const [
          BoxShadow(
            color: Color(0x221C1B1A),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
          _HoverDockIconBtn(
            key: const ValueKey('desktop_pet_action_feed'),
            icon: Icons.rice_bowl_outlined,
            tooltip: '喂一顿正餐（余 ${snapshot.inventory.food}）',
            highlighted: snapshot.stats.hunger <= 45,
            onTap: () => onCareAction(const FeedAction()),
          ),
          _HoverDockIconBtn(
            key: const ValueKey('desktop_pet_action_clean'),
            icon: Icons.cleaning_services_outlined,
            tooltip: snapshot.events.poopCount > 0
                ? '清理打理（待清理 ×${snapshot.events.poopCount}）'
                : '轻刷打理',
            highlighted:
                snapshot.events.poopCount > 0 || snapshot.stats.hygiene <= 45,
            onTap: () => onCareAction(const CleanAction()),
          ),
          _HoverDockIconBtn(
            key: const ValueKey('desktop_pet_action_snack_or_med'),
            icon: isSick ? Icons.medication_outlined : Icons.cookie_outlined,
            tooltip: isSick
                ? '轻声用药（余 ${snapshot.inventory.medicine}）'
                : '递颗小零食（余 ${snapshot.inventory.snack}）',
            highlighted: isSick || snapshot.stats.mood <= 35,
            onTap: () => onCareAction(
              isSick ? const MedicineAction() : const SnackAction(),
            ),
          ),
          _HoverDockIconBtn(
            key: const ValueKey('desktop_pet_action_roam'),
            icon: roamingEnabled
                ? Icons.directions_walk_rounded
                : Icons.pause_circle_outline_rounded,
            tooltip: roamingEnabled ? '暂停自主漫步' : '开启桌面自主漫步',
            highlighted: roamingEnabled,
            onTap: onToggleRoaming,
          ),
          _HoverDockIconBtn(
            key: const ValueKey('desktop_pet_action_voice_or_inbox'),
            icon: pendingCount > 0
                ? Icons.inbox_rounded
                : Icons.mic_none_rounded,
            tooltip: pendingCount > 0 ? '审阅待拍板（$pendingCount）' : '桌边语音对话',
            highlighted: pendingCount > 0,
            badgeCount: pendingCount,
            badgeColor: hasHighRisk
                ? DirectionATokens.dangerCrimson
                : DirectionATokens.warmAmber,
            onTap: pendingCount > 0 ? onOpenInbox : onOpenVoice,
          ),
          _HoverDockIconBtn(
            key: const ValueKey('desktop_pet_action_menu'),
            icon: Icons.more_horiz_rounded,
            tooltip: '更多 QQ 宠物菜单（也可右键点击宠物）',
            onTap: onOpenContextMenu,
          ),
          const SizedBox(width: 2),
          Tooltip(
            message: '展开完整桌面工作台',
            child: InkWell(
              key: const ValueKey('desktop_expand_workbench_button'),
              borderRadius: BorderRadius.circular(99),
              onTap: onExpandWorkbench,
              child: Container(
                height: 30,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: DirectionATokens.graphiteInk,
                  borderRadius: BorderRadius.circular(99),
                ),
                alignment: Alignment.center,
                child: const Text(
                  '工作台',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
          ],
        ),
      ),
    );
  }
}

class _HoverDockIconBtn extends StatelessWidget {
  const _HoverDockIconBtn({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.highlighted = false,
    this.badgeCount = 0,
    this.badgeColor = DirectionATokens.warmAmber,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool highlighted;
  final int badgeCount;
  final Color badgeColor;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(99),
        onTap: onTap,
        child: Container(
          width: 30,
          height: 30,
          margin: const EdgeInsets.symmetric(horizontal: 1),
          decoration: BoxDecoration(
            color: highlighted
                ? DirectionATokens.warmAmberSoft
                : Colors.transparent,
            shape: BoxShape.circle,
          ),
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              Icon(
                icon,
                size: 16,
                color: highlighted
                    ? DirectionATokens.warmAmber
                    : DirectionATokens.charcoalSub,
              ),
              if (badgeCount > 0)
                Positioned(
                  right: 1,
                  top: 1,
                  child: Container(
                    constraints: const BoxConstraints(
                      minWidth: 13,
                      minHeight: 13,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    decoration: BoxDecoration(
                      color: badgeColor,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      badgeCount > 9 ? '9+' : '$badgeCount',
                      style: const TextStyle(
                        fontSize: 8.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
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
