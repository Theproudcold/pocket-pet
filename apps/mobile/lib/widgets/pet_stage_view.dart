import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../protocol/models.dart';
import '../services/haptic_director.dart';
import '../theme/direction_a_theme.dart';
import 'combo_badge_overlay.dart';
import 'pet_ceramic_painter.dart';

// 宠物舞台专属克制光效事件类型（全部遵循方向 A 暖琥珀 + 象牙柔光色系）
enum PetFxKind { tap, comboTap, feed, clean, heal, coinReward, levelUp }

class PetFxTrigger {
  const PetFxTrigger({required this.kind, required this.id, this.caption});

  final PetFxKind kind;
  final int id;
  final String? caption;
}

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
    this.isActive = true,
    this.size = 240,
    this.evolutionPath = 0,
    this.ascensionTier = 0,
    this.accessories = const PetAccessories(),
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

  /// 所在页面是否处于前台（切走 Tab 时立刻复位连击，避免角标残留）
  final bool isActive;
  final double size;

  /// 成年窑变路径 0~3（雏蛋 / 雏雀 / 少年阶段自动按素釉渲染）
  final int evolutionPath;

  /// 阶位 0~3，用于叠加克制的釉华 / 器灵 / 传世光韵
  final int ascensionTier;

  /// 模块化微配饰佩戴槽位
  final PetAccessories accessories;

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

class _FloatingCaptionEntry {
  _FloatingCaptionEntry({
    required this.id,
    required this.text,
    required this.kind,
    required this.laneOffsetX,
    required this.driftX,
    required this.controller,
  });

  final int id;
  final String text;
  final PetFxKind kind;
  final double laneOffsetX;
  final double driftX;
  final AnimationController controller;
}

enum _PetReactionKind {
  none,
  headpat,
  cheekLeft,
  cheekRight,
  belly,
  hop,
  spin,
  purr,
  toss,
  feed,
  clean,
  coin,
}

class _ReactionTransform {
  const _ReactionTransform({
    this.dx = 0,
    this.dy = 0,
    this.rotate = 0,
    this.sx = 1,
    this.sy = 1,
  });

  final double dx;
  final double dy;
  final double rotate;
  final double sx;
  final double sy;
}

class _PetStageViewState extends State<PetStageView>
    with TickerProviderStateMixin {
  late final AnimationController _breatheController;
  late final AnimationController _squishController;
  late final AnimationController _fxController;
  Timer? _blinkTimer;
  Timer? _comboResetTimer;
  Timer? _faceOverrideTimer;
  Timer? _lookResetTimer;
  bool _isBlinking = false;
  bool _isPressing = false;
  int _tapComboCount = 0;
  int _comboPulseSeed = 0;
  int _activeComboBurst = 0;
  PetFxKind _activeFxKind = PetFxKind.tap;
  _PetReactionKind _activeReaction = _PetReactionKind.none;
  PetFaceOverride? _faceOverride;
  Offset _lookOffset = Offset.zero;
  Offset? _panStartLocal;
  int _captionSeq = 0;
  final List<_FloatingCaptionEntry> _floatingCaptions = [];
  int _burstSeq = 0;
  final List<_TapBurstEntry> _tapBursts = [];
  Offset _tapOriginNorm = const Offset(0.5, 0.5);

  @override
  void initState() {
    super.initState();
    _breatheController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3400),
    )..repeat(reverse: true);

    _squishController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 660),
    );

    _fxController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 820),
    );

    _scheduleBlink();
  }

  @override
  void didUpdateWidget(covariant PetStageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.fxTrigger != null &&
        widget.fxTrigger?.id != oldWidget.fxTrigger?.id) {
      final kind = widget.fxTrigger!.kind;
      final (reaction, face) = switch (kind) {
        PetFxKind.feed => (_PetReactionKind.feed, PetFaceOverride.chomp),
        PetFxKind.clean => (
          _PetReactionKind.clean,
          PetFaceOverride.happySquint,
        ),
        PetFxKind.heal => (
          _PetReactionKind.headpat,
          PetFaceOverride.happySquint,
        ),
        PetFxKind.coinReward => (
          _PetReactionKind.coin,
          PetFaceOverride.happySquint,
        ),
        PetFxKind.levelUp => (
          _PetReactionKind.spin,
          PetFaceOverride.happySquint,
        ),
        PetFxKind.comboTap => (
          _PetReactionKind.hop,
          PetFaceOverride.happySquint,
        ),
        PetFxKind.tap => (_PetReactionKind.belly, PetFaceOverride.happySquint),
      };
      _playReaction(
        reaction: reaction,
        fxKind: kind,
        face: face,
        faceDurationMs: 1000,
        caption: widget.fxTrigger!.caption,
      );
    }
    if (widget.expression == PetMoodExpression.sick &&
        oldWidget.expression != PetMoodExpression.sick) {
      HapticDirector.instance.play(PetHapticPattern.sickShiver);
    }
    // 切换 Tab / 离开客厅时立刻干净复位连击，避免角标与倒计时残留
    if (oldWidget.isActive && !widget.isActive && _tapComboCount > 0) {
      _resetCombo();
    }
  }

  void _playReaction({
    required _PetReactionKind reaction,
    required PetFxKind fxKind,
    PetFaceOverride? face,
    int faceDurationMs = 950,
    String? caption,
    int comboBurst = 0,
  }) {
    _faceOverrideTimer?.cancel();
    setState(() {
      _activeReaction = reaction;
      _activeFxKind = fxKind;
      _faceOverride = face;
      _activeComboBurst = comboBurst;
    });
    if (face != null) {
      _faceOverrideTimer = Timer(Duration(milliseconds: faceDurationMs), () {
        if (!mounted) return;
        setState(() => _faceOverride = null);
      });
    }
    if (caption != null && caption.isNotEmpty) {
      _spawnFloatingCaption(caption, fxKind);
    }
    _squishController.forward(from: 0);
    _fxController.forward(from: 0);
  }

  void _spawnFloatingCaption(String text, PetFxKind kind) {
    // 最多同时展示 4 条并发飘字，超出时清理最早一条避免视觉杂乱
    while (_floatingCaptions.length >= 4) {
      final oldest = _floatingCaptions.removeAt(0);
      oldest.controller.dispose();
    }

    _captionSeq++;
    final seq = _captionSeq;
    // 左右交替微错位，连点时呈自然弧线错峰上飘
    final lanePattern = const [-18.0, 18.0, -8.0, 12.0];
    final laneOffsetX = lanePattern[seq % lanePattern.length];
    final driftX = laneOffsetX >= 0 ? 10.0 : -10.0;

    final controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 920),
    );
    final entry = _FloatingCaptionEntry(
      id: seq,
      text: text,
      kind: kind,
      laneOffsetX: laneOffsetX,
      driftX: driftX,
      controller: controller,
    );

    controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        if (mounted) {
          setState(() {
            _floatingCaptions.removeWhere((item) => item.id == entry.id);
          });
        }
        controller.dispose();
      }
    });

    setState(() {
      _floatingCaptions.add(entry);
    });
    controller.forward();
  }

  void _scheduleBlink() {
    _blinkTimer?.cancel();
    _blinkTimer = Timer(const Duration(milliseconds: 3600), () {
      if (!mounted) return;
      setState(() => _isBlinking = true);
      Timer(const Duration(milliseconds: 140), () {
        if (!mounted) return;
        setState(() => _isBlinking = false);
        _scheduleBlink();
      });
    });
  }

  @override
  void dispose() {
    _blinkTimer?.cancel();
    _comboResetTimer?.cancel();
    _faceOverrideTimer?.cancel();
    _lookResetTimer?.cancel();
    _breatheController.dispose();
    _squishController.dispose();
    _fxController.dispose();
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

  void _updateLookFromLocal(Offset local) {
    final normX = ((local.dx / widget.size) - 0.5).clamp(-0.5, 0.5) * 2;
    final normY = ((local.dy / widget.size) - 0.5).clamp(-0.5, 0.5) * 2;
    setState(() {
      _lookOffset = Offset(normX * 6.5, normY * 4.5);
    });
    _lookResetTimer?.cancel();
    _lookResetTimer = Timer(const Duration(milliseconds: 1800), () {
      if (!mounted) return;
      setState(() => _lookOffset = Offset.zero);
    });
  }

  void _handleTapDown(TapDownDetails details) {
    final local = details.localPosition;
    _tapOriginNorm = Offset(
      (local.dx / widget.size).clamp(0.0, 1.0),
      (local.dy / widget.size).clamp(0.0, 1.0),
    );
    setState(() => _isPressing = true);
    _updateLookFromLocal(local);
  }

  void _handleTapCancel() {
    if (_isPressing) {
      setState(() => _isPressing = false);
    }
  }

  void _spawnTapBurst(Offset originNorm, int tierIndex) {
    // 最多保留 5 组并发点击爆发，高速连点时波纹与火花叠层飞散、互不掐断
    while (_tapBursts.length >= 5) {
      final oldest = _tapBursts.removeAt(0);
      oldest.controller.dispose();
    }
    _burstSeq++;
    final seq = _burstSeq;
    final controller = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: 520 + tierIndex * 45),
    );
    final entry = _TapBurstEntry(
      id: seq,
      originNorm: originNorm,
      tierIndex: tierIndex,
      seed: seq,
      controller: controller,
    );
    controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        if (mounted) {
          setState(() {
            _tapBursts.removeWhere((item) => item.id == entry.id);
          });
        }
        controller.dispose();
      }
    });
    setState(() {
      _tapBursts.add(entry);
    });
    controller.forward();
  }

  void _handleTap() {
    if (_isPressing) {
      setState(() => _isPressing = false);
    }
    final comboCount = _registerComboTap();
    final isSettleTap = shouldSettlePetTap(comboCount);
    final tierIndex = comboTierFor(comboCount).index;

    // 每一击独立生成并发冲击波与暖金火花，高速连点不互相覆盖
    _spawnTapBurst(_tapOriginNorm, tierIndex);

    // 视觉与触感对每一击 0 延迟响应；状态机收益交由外层节流结算
    widget.onTap?.call();
    if (isSettleTap) {
      widget.onTapSettled?.call(comboCount);
    }

    final celebration = comboCelebrationFor(comboCount);
    if (celebration != ComboCelebration.none) {
      widget.onComboMilestone?.call(comboCount);
      _playComboCelebration(celebration, comboCount);
      return;
    }

    // 与小米 17 Pro 背屏完全统一的连击与分部位动作语义
    final relX = _tapOriginNorm.dx;
    final relY = _tapOriginNorm.dy;
    // 仅在前 3 击（真实结算收益）飘出 EXP 文案，高频连点保持轻量涟漪不打断节奏
    final captionSuffix = isSettleTap ? ' +3 EXP' : '';
    // 按连击档位逐级增强触觉脉冲（T1 → T5）
    HapticDirector.instance.play(comboTapHapticFor(comboCount));
    if (relY < 0.36) {
      _playReaction(
        reaction: _PetReactionKind.headpat,
        fxKind: comboCount >= 10 ? PetFxKind.comboTap : PetFxKind.tap,
        face: PetFaceOverride.happySquint,
        faceDurationMs: 950,
        caption: '摸摸头$captionSuffix',
        comboBurst: tierIndex,
      );
    } else if (relY > 0.68) {
      _playReaction(
        reaction: _PetReactionKind.belly,
        fxKind: comboCount >= 10 ? PetFxKind.comboTap : PetFxKind.tap,
        face: PetFaceOverride.wow,
        faceDurationMs: 900,
        caption: '痒痒的~$captionSuffix',
        comboBurst: tierIndex,
      );
    } else {
      _playReaction(
        reaction: relX < 0.5
            ? _PetReactionKind.cheekLeft
            : _PetReactionKind.cheekRight,
        fxKind: comboCount >= 10 ? PetFxKind.comboTap : PetFxKind.tap,
        face: PetFaceOverride.shy,
        faceDurationMs: 900,
        caption: '别戳脸啦$captionSuffix',
        comboBurst: tierIndex,
      );
    }
  }

  /// 累加本轮连击并按当前击数重置动态窗口，返回最新击数。
  int _registerComboTap() {
    final count = _tapComboCount + 1;
    _comboPulseSeed += 1;
    _comboResetTimer?.cancel();
    _comboResetTimer = Timer(
      Duration(milliseconds: comboWindowMsFor(count)),
      _resetCombo,
    );
    setState(() => _tapComboCount = count);
    return count;
  }

  /// 干净复位连击：角标随 AnimatedSwitcher 柔和缩放淡出，计数与庆祝层级归零。
  void _resetCombo() {
    _comboResetTimer?.cancel();
    _comboResetTimer = null;
    if (!mounted || _tapComboCount == 0) return;
    final finalCount = _tapComboCount;
    setState(() {
      _tapComboCount = 0;
      _activeComboBurst = 0;
    });
    // 复位可能发生在 didUpdateWidget（父级构建期）中，回调延迟到帧末避免嵌套 setState
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onComboEnd?.call(finalCount);
    });
  }

  /// 五档递进庆祝：跳跃 / 暖金微尘 / 环状光波 / 满格窑光，全程只用暖琥珀与象牙色。
  void _playComboCelebration(ComboCelebration celebration, int count) {
    switch (celebration) {
      case ComboCelebration.warmHop:
        HapticDirector.instance.play(PetHapticPattern.petCombo);
        _playReaction(
          reaction: _PetReactionKind.hop,
          fxKind: PetFxKind.comboTap,
          face: PetFaceOverride.happySquint,
          faceDurationMs: 1100,
          comboBurst: 2,
        );
      case ComboCelebration.sparkBurst:
        HapticDirector.instance.play(PetHapticPattern.coinDrop);
        _playReaction(
          reaction: _PetReactionKind.hop,
          fxKind: PetFxKind.comboTap,
          face: PetFaceOverride.happySquint,
          faceDurationMs: 1100,
          comboBurst: 3,
        );
      case ComboCelebration.ringSpin:
        HapticDirector.instance.play(PetHapticPattern.levelUp);
        _playReaction(
          reaction: _PetReactionKind.spin,
          fxKind: PetFxKind.comboTap,
          face: PetFaceOverride.happySquint,
          faceDurationMs: 1300,
          comboBurst: 4,
        );
      case ComboCelebration.fullGlow:
        HapticDirector.instance.play(PetHapticPattern.levelUp);
        _playReaction(
          reaction: _PetReactionKind.spin,
          fxKind: PetFxKind.comboTap,
          face: PetFaceOverride.happySquint,
          faceDurationMs: 1500,
          caption: '满格心动 ×$count',
          comboBurst: 5,
        );
      case ComboCelebration.none:
        break;
    }
  }

  void _handlePanStart(DragStartDetails details) {
    _panStartLocal = details.localPosition;
    _tapOriginNorm = Offset(
      (details.localPosition.dx / widget.size).clamp(0.15, 0.85),
      (details.localPosition.dy / widget.size).clamp(0.15, 0.85),
    );
    setState(() => _isPressing = true);
    _updateLookFromLocal(details.localPosition);
  }

  void _handlePanUpdate(DragUpdateDetails details) {
    _updateLookFromLocal(details.localPosition);
  }

  void _handlePanEnd(DragEndDetails details) {
    final start = _panStartLocal;
    _panStartLocal = null;
    if (_isPressing) {
      setState(() => _isPressing = false);
    }
    if (start == null) return;
    final velocity = details.velocity.pixelsPerSecond;
    final vx = velocity.dx;
    final vy = velocity.dy;

    // 水平轻抚 / 撸宠蹭蹭
    if (vx.abs() >= 140 && vx.abs() > vy.abs() * 1.1) {
      HapticDirector.instance.play(PetHapticPattern.careClean);
      _playReaction(
        reaction: _PetReactionKind.purr,
        fxKind: PetFxKind.comboTap,
        face: PetFaceOverride.purr,
        faceDurationMs: 1300,
        caption: '呼噜呼噜~ 心情 UP',
      );
      // 轻抚属于独立互动，按单次结算收益（不参与连击计数）
      widget.onTapSettled?.call(1);
      return;
    }

    // 向上轻抛
    if (vy <= -160 && vy.abs() > vx.abs() * 1.1) {
      HapticDirector.instance.play(PetHapticPattern.coinDrop);
      _playReaction(
        reaction: _PetReactionKind.toss,
        fxKind: PetFxKind.coinReward,
        face: PetFaceOverride.wow,
        faceDurationMs: 1100,
        caption: '起飞啦!',
      );
      widget.onTapSettled?.call(1);
    }
  }

  void _handlePanCancel() {
    _panStartLocal = null;
    if (_isPressing) {
      setState(() => _isPressing = false);
    }
  }

  _ReactionTransform _computeReactionTransform(double t) {
    if (t <= 0 || t >= 1) return const _ReactionTransform();
    final decay = 1.0 - t;
    return switch (_activeReaction) {
      _PetReactionKind.headpat => _ReactionTransform(
        dy: math.sin(t * math.pi) * 9.0 * decay,
        sx: 1.0 + math.sin(t * math.pi * 2) * 0.10 * decay,
        sy: 1.0 - math.sin(t * math.pi * 2) * 0.12 * decay,
      ),
      _PetReactionKind.cheekLeft => _ReactionTransform(
        dx: math.sin(t * math.pi * 1.5) * 11.0 * decay,
        rotate: math.sin(t * math.pi * 1.5) * 0.19 * decay,
        sx: 1.0 - math.sin(t * math.pi) * 0.04 * decay,
        sy: 1.0 + math.sin(t * math.pi) * 0.04 * decay,
      ),
      _PetReactionKind.cheekRight => _ReactionTransform(
        dx: -math.sin(t * math.pi * 1.5) * 11.0 * decay,
        rotate: -math.sin(t * math.pi * 1.5) * 0.19 * decay,
        sx: 1.0 - math.sin(t * math.pi) * 0.04 * decay,
        sy: 1.0 + math.sin(t * math.pi) * 0.04 * decay,
      ),
      _PetReactionKind.belly => _ReactionTransform(
        dy: -math.sin(t * math.pi) * 10.0 * decay,
        sx: 1.0 + math.sin(t * math.pi * 2.4) * 0.13 * decay,
        sy: 1.0 - math.sin(t * math.pi * 2.4) * 0.13 * decay,
      ),
      _PetReactionKind.hop || _PetReactionKind.coin => _ReactionTransform(
        dy: -math.sin(t * math.pi) * 26.0,
        rotate: math.sin(t * math.pi * 2) * -0.09 * decay,
        sx: 1.0 - math.sin(t * math.pi) * 0.06,
        sy: 1.0 + math.sin(t * math.pi) * 0.08,
      ),
      _PetReactionKind.spin => _ReactionTransform(
        dy: -math.sin(t * math.pi) * 24.0,
        rotate: math.sin(t * math.pi * 3) * 0.24 * decay,
        sx: 1.0 + math.sin(t * math.pi) * 0.06,
        sy: 1.0 + math.sin(t * math.pi) * 0.06,
      ),
      _PetReactionKind.purr => _ReactionTransform(
        dx: math.sin(t * math.pi * 3) * 6.0 * decay,
        rotate: math.sin(t * math.pi * 3) * 0.13 * decay,
        sx: 1.0 + math.sin(t * math.pi) * 0.05,
        sy: 1.0 - math.sin(t * math.pi) * 0.04,
      ),
      _PetReactionKind.toss => _ReactionTransform(
        dy: -math.sin(t * math.pi) * 38.0,
        rotate: math.sin(t * math.pi * 2) * 0.11 * decay,
        sx: 1.0 - math.sin(t * math.pi) * 0.07,
        sy: 1.0 + math.sin(t * math.pi) * 0.10,
      ),
      _PetReactionKind.feed => _ReactionTransform(
        dy: math.sin(t * math.pi * 3) * 3.5 * decay,
        sx: 1.0 + math.sin(t * math.pi * 3) * 0.08 * decay,
        sy: 1.0 - math.sin(t * math.pi * 3) * 0.06 * decay,
      ),
      _PetReactionKind.clean => _ReactionTransform(
        dx: math.sin(t * math.pi * 4) * 6.5 * decay,
        rotate: math.sin(t * math.pi * 4) * 0.14 * decay,
      ),
      _PetReactionKind.none => const _ReactionTransform(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final stageScale = 0.88 + widget.stage.riveIndex * 0.06;
    final tiltRadians = switch (widget.expression) {
      PetMoodExpression.waitingDecision => 0.14,
      PetMoodExpression.sick => 0.07,
      PetMoodExpression.listening => -0.10,
      _ => 0.0,
    };

    return GestureDetector(
      onTapDown: _handleTapDown,
      onTapCancel: _handleTapCancel,
      onTap: _handleTap,
      onPanStart: _handlePanStart,
      onPanUpdate: _handlePanUpdate,
      onPanEnd: _handlePanEnd,
      onPanCancel: _handlePanCancel,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: AnimatedBuilder(
          animation: Listenable.merge([
            _breatheController,
            _squishController,
            _fxController,
          ]),
          builder: (context, _) {
            final breathe = Curves.easeInOut.transform(
              _breatheController.value,
            );
            final dy = (breathe - 0.5) * -7.0;

            // 虚弱态间歇性克制轻颤（呼应 PRD 虚弱发抖状态）
            final isSickShiverWindow =
                widget.expression == PetMoodExpression.sick &&
                breathe > 0.72 &&
                breathe < 0.88;
            final sickJitterX = isSickShiverWindow
                ? math.sin(breathe * math.pi * 34) * 2.2
                : 0.0;

            final rt = _computeReactionTransform(_squishController.value);
            final comboTierIndex = comboTierFor(_tapComboCount).index;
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
            final sx = reactSx * pressSx * stageScale;
            final sy = reactSy * pressSy * stageScale;

            final fxT = _fxController.value;
            final fxVisible = fxT > 0 && fxT < 1;
            // 高连击档位显著增亮舞台暖金光晕，瓷白与纯黑双底色下均清晰可感
            final comboGlowBoost = _tapComboCount >= kComboBadgeMinCount
                ? 0.06 + 0.055 * comboTierIndex +
                      (comboTierIndex >= 4 ? breathe * 0.08 : 0)
                : 0.0;

            return Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                // 空气感柔光晕（触发光效与高连击时明显扩张增亮）
                Container(
                  width: widget.size * (0.96 + (fxVisible ? fxT * 0.12 : 0) + comboTierIndex * 0.03),
                  height: widget.size * (0.96 + (fxVisible ? fxT * 0.12 : 0) + comboTierIndex * 0.03),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: widget.isDarkCanvas
                          ? [
                              const Color(
                                0xFFF7CE9B,
                              ).withValues(alpha: (0.19 + comboGlowBoost).clamp(0.0, 0.52)),
                              DirectionATokens.warmAmber.withValues(
                                alpha: (0.05 + comboGlowBoost * 0.65).clamp(0.0, 0.30),
                              ),
                              Colors.transparent,
                            ]
                          : [
                              Colors.white.withValues(alpha: 0.94),
                              // 连击 T2 起在瓷白画布上即呈现温润暖金呼吸光环
                              _tapComboCount >= kComboBadgeMinCount
                                  ? const Color(0xFFF3C38E).withValues(
                                      alpha: (0.14 + comboGlowBoost * 0.85).clamp(0.0, 0.44),
                                    )
                                  : Colors.white.withValues(alpha: 0.36),
                              Colors.transparent,
                            ],
                      stops: const [0.0, 0.58, 1.0],
                    ),
                  ),
                ),

                // 磨砂微立体主体
                Transform.translate(
                  offset: Offset(sickJitterX + reactDx, dy + reactDy + pressDy),
                  child: Transform.rotate(
                    angle: tiltRadians + reactRotate,
                    child: Transform(
                      alignment: Alignment.center,
                      transform: Matrix4.diagonal3Values(sx, sy, 1),
                      child: CustomPaint(
                        size: Size.square(widget.size * 0.84),
                        painter: MatteCeramicPetPainter(
                          expression: widget.expression,
                          stage: widget.stage,
                          isDarkCanvas: widget.isDarkCanvas,
                          isBlinking: _isBlinking,
                          pulsePhase: breathe,
                          faceOverride: _faceOverride,
                          lookOffset: _lookOffset,
                          evolutionPath: widget.evolutionPath,
                          ascensionTier: widget.ascensionTier,
                          accessories: widget.accessories,
                        ),
                      ),
                    ),
                  ),
                ),

                // 并发点击冲击波与暖金火花层（高速连点叠加飞散、互不掐断）
                for (final burst in _tapBursts)
                  IgnorePointer(
                    key: ValueKey('tap_burst_${burst.id}'),
                    child: AnimatedBuilder(
                      animation: burst.controller,
                      builder: (context, _) => CustomPaint(
                        size: Size.square(widget.size),
                        painter: _TapBurstPainter(
                          progress: burst.controller.value,
                          originNorm: burst.originNorm,
                          tierIndex: burst.tierIndex,
                          seed: burst.seed,
                          isDarkCanvas: widget.isDarkCanvas,
                        ),
                      ),
                    ),
                  ),

                // 方向 A 克制暖光微粒与光环特效层
                if (fxVisible)
                  IgnorePointer(
                    child: CustomPaint(
                      size: Size.square(widget.size),
                      painter: _DirectionAFxPainter(
                        kind: _activeFxKind,
                        progress: fxT,
                        originNorm: _tapOriginNorm,
                        isDarkCanvas: widget.isDarkCanvas,
                        comboBurst: _activeComboBurst,
                      ),
                    ),
                  ),

                // 并发弧线弹性数值微浮标（如 +3 EXP / +15 心情 / +30 饱食，连点不打断）
                for (final entry in _floatingCaptions)
                  _FloatingCaptionBubble(
                    key: ValueKey('pet_caption_${entry.id}'),
                    entry: entry,
                    stageSize: widget.size,
                    isDarkCanvas: widget.isDarkCanvas,
                  ),

                // 连击角标：锚定舞台右上角外缘，与顶部正中飘字错开且不遮挡五官
                Positioned(
                  top: widget.size * 0.02,
                  right: -2,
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
                            onExpired: _resetCombo,
                          )
                        : const SizedBox.shrink(
                            key: ValueKey('combo_badge_hidden'),
                          ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _FloatingCaptionBubble extends StatelessWidget {
  const _FloatingCaptionBubble({
    super.key,
    required this.entry,
    required this.stageSize,
    required this.isDarkCanvas,
  });

  final _FloatingCaptionEntry entry;
  final double stageSize;
  final bool isDarkCanvas;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: entry.controller,
      builder: (context, _) {
        final t = entry.controller.value;
        // 0%~22% 弹性弹出，22%~68% 舒缓上浮，68%~100% 柔和消散
        final fadeIn = (t / 0.18).clamp(0.0, 1.0);
        final fadeOut = t < 0.65 ? 1.0 : ((1.0 - t) / 0.35).clamp(0.0, 1.0);
        final opacity = (fadeIn * fadeOut).clamp(0.0, 1.0);

        final scale = t < 0.22
            ? 0.72 + 0.34 * Curves.easeOutBack.transform(t / 0.22)
            : 1.06 - 0.06 * ((t - 0.22) / 0.78).clamp(0.0, 1.0);

        final rise = Curves.easeOutCubic.transform(t) * 38.0;
        final arcX =
            entry.laneOffsetX +
            math.sin(t * math.pi) * entry.driftX * 0.75 +
            entry.driftX * 0.25 * t;

        final accentColor = entry.kind == PetFxKind.clean
            ? DirectionATokens.mutedStone
            : DirectionATokens.warmAmber;

        return Positioned(
          top: stageSize * 0.04 - rise,
          child: IgnorePointer(
            child: Transform.translate(
              offset: Offset(arcX, 0),
              child: Opacity(
                opacity: opacity,
                child: Transform.scale(
                  scale: scale,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: isDarkCanvas
                          ? const Color(0xFF1F1D1B).withValues(alpha: 0.86)
                          : Colors.white.withValues(alpha: 0.88),
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(
                        color: accentColor.withValues(alpha: 0.22),
                        width: 0.8,
                      ),
                      boxShadow: isDarkCanvas
                          ? null
                          : DirectionATokens.softCardShadow,
                    ),
                    child: Text(
                      entry.text,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.2,
                        color: accentColor,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _DirectionAFxPainter extends CustomPainter {
  _DirectionAFxPainter({
    required this.kind,
    required this.progress,
    required this.originNorm,
    required this.isDarkCanvas,
    this.comboBurst = 0,
  });

  final PetFxKind kind;
  final double progress;
  final Offset originNorm;
  final bool isDarkCanvas;

  /// 连击庆祝层级：0 普通 / 2 小跳 / 3 暖金微尘 / 4 环状光波 / 5 满格双层窑光
  final int comboBurst;

  @override
  void paint(Canvas canvas, Size size) {
    final eased = Curves.easeOutCubic.transform(progress);
    final fade = (1.0 - progress).clamp(0.0, 1.0);
    final center = Offset(size.width / 2, size.height / 2);

    switch (kind) {
      case PetFxKind.tap:
      case PetFxKind.comboTap:
        final origin = Offset(
          size.width * originNorm.dx,
          size.height * originNorm.dy,
        );
        // 双层细圆暖琥珀涟漪
        final ringPaint = Paint()
          ..color = DirectionATokens.warmAmber.withValues(alpha: fade * 0.42)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5;
        canvas.drawCircle(origin, 14 + eased * 44, ringPaint);
        if (kind == PetFxKind.comboTap) {
          canvas.drawCircle(
            center,
            size.width * (0.28 + eased * 0.24),
            Paint()
              ..color = DirectionATokens.warmAmber.withValues(
                alpha: fade * 0.28,
              )
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.2,
          );
        }
        // T4 起追加环状暖光波，T5 再叠一层象牙柔光，形成满格窑光
        if (comboBurst >= 4) {
          canvas.drawCircle(
            center,
            size.width * (0.18 + eased * 0.34),
            Paint()
              ..color = const Color(0xFFF3C38E).withValues(alpha: fade * 0.36)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.6,
          );
        }
        if (comboBurst >= 5) {
          canvas.drawCircle(
            center,
            size.width * (0.30 + eased * 0.30),
            Paint()
              ..color = Colors.white.withValues(alpha: fade * 0.22)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.0,
          );
        }
        // 上浮暖光微尘
        final count = kind == PetFxKind.comboTap ? 6 : 4;
        for (var i = 0; i < count; i++) {
          final angle = -math.pi / 2 + (i - (count - 1) / 2) * 0.52;
          final dist = 22 + eased * (kind == PetFxKind.comboTap ? 66 : 46);
          final pos = Offset(
            origin.dx + math.cos(angle) * dist * 0.72,
            origin.dy + math.sin(angle) * dist - eased * 12,
          );
          final radius =
              (kind == PetFxKind.comboTap ? 3.2 : 2.5) * (1 - progress * 0.5);
          canvas.drawCircle(
            pos,
            radius,
            Paint()
              ..color =
                  (i.isEven
                          ? DirectionATokens.warmAmber
                          : const Color(0xFFF3C38E))
                      .withValues(alpha: fade * 0.8),
          );
        }

      case PetFxKind.feed:
        // 暖光微粒向主体汇聚（满足感）
        for (var i = 0; i < 6; i++) {
          final angle = i * (math.pi * 2 / 6) + 0.3;
          final dist = (1.0 - eased) * (size.width * 0.38);
          final pos =
              center + Offset(math.cos(angle) * dist, math.sin(angle) * dist);
          canvas.drawCircle(
            pos,
            3.0 * (1 - progress * 0.35),
            Paint()
              ..color = DirectionATokens.warmAmber.withValues(
                alpha: fade * 0.85,
              ),
          );
        }
        canvas.drawCircle(
          center,
          size.width * (0.26 + eased * 0.16),
          Paint()
            ..color = const Color(0xFFF7BE82).withValues(alpha: fade * 0.26)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0,
        );

      case PetFxKind.clean:
        // 三颗极简象牙白星芒闪耀
        const offsets = [
          Offset(-0.24, -0.22),
          Offset(0.28, -0.14),
          Offset(-0.18, 0.24),
        ];
        for (var i = 0; i < offsets.length; i++) {
          final pos = Offset(
            center.dx + offsets[i].dx * size.width,
            center.dy + offsets[i].dy * size.height - eased * 12,
          );
          final r = (8.0 + i * 2.0) * math.sin(progress * math.pi);
          if (r > 0.5) {
            _drawMinimalStar(
              canvas,
              pos,
              r,
              (isDarkCanvas ? Colors.white : const Color(0xFFD97736))
                  .withValues(alpha: fade * 0.85),
            );
          }
        }

      case PetFxKind.heal:
        // 自下而上扫过的温润治愈光环
        final y = size.height * (0.76 - eased * 0.56);
        final rect = Rect.fromCenter(
          center: Offset(center.dx, y),
          width: size.width * 0.62,
          height: 18,
        );
        canvas.drawOval(
          rect,
          Paint()
            ..color = const Color(0xFFF5C78E).withValues(alpha: fade * 0.65)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.2,
        );

      case PetFxKind.coinReward:
      case PetFxKind.levelUp:
        // 抛物线轻盈跃起的暖琥珀光点
        final dots = kind == PetFxKind.levelUp ? 8 : 5;
        for (var i = 0; i < dots; i++) {
          final spread = (i - (dots - 1) / 2) * 18.0;
          final x = center.dx + spread * (0.6 + eased);
          final y = center.dy - 10 - eased * 92 + math.pow(progress, 2) * 28;
          canvas.drawCircle(
            Offset(x, y),
            kind == PetFxKind.levelUp ? 3.8 : 3.2,
            Paint()
              ..color = DirectionATokens.warmAmber.withValues(
                alpha: fade * 0.9,
              ),
          );
        }
    }
  }

  void _drawMinimalStar(Canvas canvas, Offset c, double r, Color color) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(c.dx - r, c.dy), Offset(c.dx + r, c.dy), paint);
    canvas.drawLine(Offset(c.dx, c.dy - r), Offset(c.dx, c.dy + r), paint);
  }

  @override
  bool shouldRepaint(covariant _DirectionAFxPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.kind != kind ||
        oldDelegate.comboBurst != comboBurst;
  }
}

/// 并发点击冲击波、暖金火花与极简四角星芒绘制器（随连击档位 T1 → T5 逐级强化）
class _TapBurstPainter extends CustomPainter {
  _TapBurstPainter({
    required this.progress,
    required this.originNorm,
    required this.tierIndex,
    required this.seed,
    required this.isDarkCanvas,
  });

  final double progress;
  final Offset originNorm;
  final int tierIndex;
  final int seed;
  final bool isDarkCanvas;

  @override
  void paint(Canvas canvas, Size size) {
    final eased = Curves.easeOutCubic.transform(progress);
    final fade = (1.0 - progress).clamp(0.0, 1.0);
    final origin = Offset(
      size.width * originNorm.dx,
      size.height * originNorm.dy,
    );

    // 1. 触点主冲击环（档位越高，线宽、半径与透明度越具张力）
    final maxRingRadius = 48.0 + tierIndex * 14.0;
    canvas.drawCircle(
      origin,
      12.0 + eased * maxRingRadius,
      Paint()
        ..color = DirectionATokens.warmAmber.withValues(
          alpha: fade * (0.48 + tierIndex * 0.08).clamp(0.0, 0.82),
        )
        ..style = PaintingStyle.stroke
        ..strokeWidth = (1.8 + tierIndex * 0.35) * (1.0 - progress * 0.45),
    );

    // 2. T3 起追加外圈暖金扩散波纹
    if (tierIndex >= 2) {
      canvas.drawCircle(
        origin,
        20.0 + eased * (maxRingRadius + 24.0),
        Paint()
          ..color = const Color(0xFFF3C38E).withValues(alpha: fade * 0.42)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
    }

    // 3. 放射状暖琥珀微尘与四角星芒（粒子数量随档位 5 → 13 递增）
    final count = 5 + tierIndex * 2;
    final phaseOffset = (seed % 7) * 0.43;
    for (var i = 0; i < count; i++) {
      final angle = phaseOffset + (math.pi * 2 * i) / count;
      final speedScale = 0.78 + ((i * 37 + seed * 13) % 10) * 0.055;
      final dist = (18.0 + eased * (56.0 + tierIndex * 14.0)) * speedScale;
      final pos = Offset(
        origin.dx + math.cos(angle) * dist,
        origin.dy + math.sin(angle) * dist - eased * 10.0,
      );
      final color = (i.isEven
              ? DirectionATokens.warmAmber
              : (isDarkCanvas
                  ? const Color(0xFFFFDFB0)
                  : const Color(0xFFF0B272)))
          .withValues(alpha: fade * 0.92);

      // T2 起混入极简四角星芒，高连击质感更通透锐利
      if (tierIndex >= 1 && i % 3 == 0) {
        final r = (4.2 + tierIndex * 0.7) * (1.0 - progress * 0.45);
        final starPaint = Paint()
          ..color = color
          ..strokeWidth = 1.6
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(
          Offset(pos.dx - r, pos.dy),
          Offset(pos.dx + r, pos.dy),
          starPaint,
        );
        canvas.drawLine(
          Offset(pos.dx, pos.dy - r),
          Offset(pos.dx, pos.dy + r),
          starPaint,
        );
      } else {
        final radius = (2.6 + tierIndex * 0.4) * (1.0 - progress * 0.5);
        canvas.drawCircle(pos, radius, Paint()..color = color);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TapBurstPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.tierIndex != tierIndex;
  }
}
