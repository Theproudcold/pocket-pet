import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../protocol/models.dart';
import '../services/desktop_pet_controller.dart';
import '../theme/direction_a_theme.dart';
import 'pet_ceramic_painter.dart';

/// 釉丸自主漫步步态风格（随成长阶段、当前情绪、时段与巡游方式自然切换）
enum PetRoamGait {
  /// 雏蛋专属：圆滚滚不倒翁摇摆挪步（低蹦幅、舒缓大摆角）
  eggRoll,

  /// 银喉团雀经典轻快小蹦步：蹬地微蹲 → 腾空拔高冲刺 → 落地缓冲
  hop,

  /// 呆萌左右摇摆小碎步：交替重心轻摆，贴底漫步最具生活感
  waddle,

  /// 慵懒缓步：深夜、困倦或微饿时的柔和低幅踱步
  stroll,

  /// 雀跃小跑：心情极好时的轻快高步频冲刺，带微弱暖金风痕
  scurry,
}

/// 桌宠自主漫步五幕生命周期阶段
enum PetRoamMotionPhase {
  /// 静止待机（舞台零漫步绘制、零 Ticker 空转）
  idle,

  /// 起步前摇：先转眼看向目标方向并轻微下蹲蓄力
  anticipating,

  /// 沿柔和曲线按步态脉冲推进
  moving,

  /// 中长途偶发停步好奇张望，随后继续后半程
  midPause,

  /// 抵达航点或被悬停打断后的丝滑落地 Q 弹收势
  braking,
}

/// 漫步步态单帧物理参数（100% 纯数据，供 60/120fps 合成通道与单测共用）
class PetRoamMotionFrame {
  const PetRoamMotionFrame({
    required this.isActive,
    required this.phase,
    required this.gait,
    required this.facingSign,
    required this.offsetX,
    required this.offsetY,
    required this.rotation,
    required this.scaleX,
    required this.scaleY,
    required this.stridePhase,
    required this.stepImpact,
    required this.stepSequence,
    required this.launchRipple,
    required this.brakeRipple,
    required this.hopHeightNorm,
    required this.speedNorm,
    required this.shadowScale,
    required this.shadowOpacity,
    required this.shadowOffsetX,
    required this.lookOverride,
    required this.faceOverride,
    this.windowOrigin,
  });

  static const rest = PetRoamMotionFrame(
    isActive: false,
    phase: PetRoamMotionPhase.idle,
    gait: PetRoamGait.hop,
    facingSign: 1.0,
    offsetX: 0.0,
    offsetY: 0.0,
    rotation: 0.0,
    scaleX: 1.0,
    scaleY: 1.0,
    stridePhase: 0.0,
    stepImpact: 0.0,
    stepSequence: 0,
    launchRipple: 0.0,
    brakeRipple: 0.0,
    hopHeightNorm: 0.0,
    speedNorm: 0.0,
    shadowScale: 1.0,
    shadowOpacity: 1.0,
    shadowOffsetX: 0.0,
    lookOverride: null,
    faceOverride: null,
    windowOrigin: null,
  );

  /// 是否处于漫步完整生命周期内（含起步前摇、行进、中途停顿与刹车收势）
  final bool isActive;

  /// 当前漫步阶段
  final PetRoamMotionPhase phase;

  /// 当前选用的步态风格
  final PetRoamGait gait;

  /// 平滑阻尼插值后的水平朝向（-1.0 向左 ~ +1.0 向右）
  final double facingSign;

  /// 相对舞台中心的水平重心微摆偏移（逻辑像素）
  final double offsetX;

  /// 相对舞台中心的垂直弹跳 / 蓄力下沉偏移（逻辑像素，负值向上腾空）
  final double offsetY;

  /// 底部支点旋转角（弧度：含行进前倾、左右踩步摇摆与蓄力反倾）
  final double rotation;

  /// 体积守恒陶瓷果冻横向缩放（含 2.5D 转身微透视压缩）
  final double scaleX;

  /// 体积守恒陶瓷果冻纵向缩放
  final double scaleY;

  /// 累计步态相位（每 +1.0 代表迈完一个完整步伐）
  final double stridePhase;

  /// 当前步落地触地冲击消散进度（0.0 不可见，0~1 扩散消散）
  final double stepImpact;

  /// 已迈步序号（用于左右脚交替重心与尘粒种子）
  final int stepSequence;

  /// 起步蹬地瞬间脚底微尘进度（0.0 不可见，0~1 消散）
  final double launchRipple;

  /// 抵达/急停收势脚底缓冲微弧进度（0.0 不可见，0~1 消散）
  final double brakeRipple;

  /// 当前离地高度归一化值（0.0 贴地 ~ 1.0 最高点）
  final double hopHeightNorm;

  /// 当前瞬时推进速度归一化值（0.0 静止 ~ 1.0+ 雀跃冲刺）
  final double speedNorm;

  /// 脱离主体的贴地柔影缩放比（跃起缩轻、落地舒展）
  final double shadowScale;

  /// 脱离主体的贴地柔影不透明度系数
  final double shadowOpacity;

  /// 脱离主体的贴地柔影水平偏移
  final double shadowOffsetX;

  /// 漫步期视线引导（提前看路 / 停顿好奇扫视 / 收势回中）
  final Offset? lookOverride;

  /// 极克制的步态微表情（常态为 null，不抢夺主状态表情）
  final PetFaceOverride? faceOverride;

  /// 当前步计算出的窗口世界坐标（Cocoa 原点，仅桌面跨屏漫步有效）
  final Offset? windowOrigin;

  /// 兼容仅传入传统 isWalking / walkPhase / leanRadians 的调用方，自动升级为团雀弹性步态
  static PetRoamMotionFrame fromLegacyWalk({
    required bool isWalking,
    required double walkPhase,
    required double leanRadians,
    PetStage stage = PetStage.adult,
  }) {
    if (!isWalking) return rest;
    final gait = stage == PetStage.egg ? PetRoamGait.eggRoll : PetRoamGait.hop;
    final dir = leanRadians < -0.001 ? -1.0 : 1.0;
    final cycle = (walkPhase / math.pi).abs();
    final stepSeq = cycle.floor();
    final u = cycle - stepSeq;
    return _evaluateGaitStride(
      gait: gait,
      u: u,
      stepSequence: stepSeq,
      facingSign: dir,
      visualDirY: 0.0,
      envelope: 1.0,
      phase: PetRoamMotionPhase.moving,
      stridePhase: cycle,
      launchRipple: 0.0,
      brakeRipple: 0.0,
      speedNorm: 0.72,
      windowOrigin: null,
    );
  }
}

/// 各步态运动学参数配方（保持集中表驱动，避免散落魔法数字）
class _GaitRecipe {
  const _GaitRecipe({
    required this.baseSpeedPxPerSec,
    required this.stepsPerSec,
    required this.hopHeightPx,
    required this.waddleRad,
    required this.leanRad,
    required this.swayPx,
    required this.squashAmp,
    required this.stretchAmp,
    required this.takeoffEnd,
    required this.airEnd,
    required this.groundSpeedMul,
    required this.airSpeedMul,
  });

  final double baseSpeedPxPerSec;
  final double stepsPerSec;
  final double hopHeightPx;
  final double waddleRad;
  final double leanRad;
  final double swayPx;
  final double squashAmp;
  final double stretchAmp;
  final double takeoffEnd;
  final double airEnd;
  final double groundSpeedMul;
  final double airSpeedMul;
}

const Map<PetRoamGait, _GaitRecipe> _kGaitRecipes = {
  PetRoamGait.eggRoll: _GaitRecipe(
    baseSpeedPxPerSec: 46.0,
    stepsPerSec: 1.50,
    hopHeightPx: 3.6,
    waddleRad: 0.155,
    leanRad: 0.028,
    swayPx: 2.6,
    squashAmp: 0.048,
    stretchAmp: 0.036,
    takeoffEnd: 0.22,
    airEnd: 0.76,
    groundSpeedMul: 0.68,
    airSpeedMul: 1.24,
  ),
  PetRoamGait.hop: _GaitRecipe(
    baseSpeedPxPerSec: 76.0,
    stepsPerSec: 2.15,
    hopHeightPx: 12.8,
    waddleRad: 0.056,
    leanRad: 0.072,
    swayPx: 1.8,
    squashAmp: 0.095,
    stretchAmp: 0.088,
    takeoffEnd: 0.18,
    airEnd: 0.78,
    groundSpeedMul: 0.42,
    airSpeedMul: 1.44,
  ),
  PetRoamGait.waddle: _GaitRecipe(
    baseSpeedPxPerSec: 64.0,
    stepsPerSec: 2.85,
    hopHeightPx: 5.8,
    waddleRad: 0.112,
    leanRad: 0.052,
    swayPx: 3.4,
    squashAmp: 0.058,
    stretchAmp: 0.046,
    takeoffEnd: 0.16,
    airEnd: 0.80,
    groundSpeedMul: 0.78,
    airSpeedMul: 1.16,
  ),
  PetRoamGait.stroll: _GaitRecipe(
    baseSpeedPxPerSec: 48.0,
    stepsPerSec: 1.85,
    hopHeightPx: 4.4,
    waddleRad: 0.076,
    leanRad: 0.038,
    swayPx: 2.2,
    squashAmp: 0.045,
    stretchAmp: 0.038,
    takeoffEnd: 0.18,
    airEnd: 0.78,
    groundSpeedMul: 0.80,
    airSpeedMul: 1.14,
  ),
  PetRoamGait.scurry: _GaitRecipe(
    baseSpeedPxPerSec: 96.0,
    stepsPerSec: 3.40,
    hopHeightPx: 9.4,
    waddleRad: 0.082,
    leanRad: 0.105,
    swayPx: 2.4,
    squashAmp: 0.076,
    stretchAmp: 0.074,
    takeoffEnd: 0.15,
    airEnd: 0.80,
    groundSpeedMul: 0.62,
    airSpeedMul: 1.32,
  ),
};

/// 单步弹性步态评估器（蹬地蓄力 → 腾空推进 → 落地缓冲 + 脱离柔影 + 视线引导）
PetRoamMotionFrame _evaluateGaitStride({
  required PetRoamGait gait,
  required double u,
  required int stepSequence,
  required double facingSign,
  required double visualDirY,
  required double envelope,
  required PetRoamMotionPhase phase,
  required double stridePhase,
  required double launchRipple,
  required double brakeRipple,
  required double speedNorm,
  required Offset? windowOrigin,
  PetFaceOverride? faceOverride,
}) {
  final recipe = _kGaitRecipes[gait]!;
  final stepSign = stepSequence.isEven ? 1.0 : -1.0;
  // 每步引入极细微自然韵律波动（奇偶步错落，避免机械节拍器感）
  final cadenceVar = 0.94 + ((stepSequence * 37) % 5) * 0.03;
  final env = envelope.clamp(0.0, 1.0);

  double offsetY = 0.0;
  double hopNorm = 0.0;
  double squash = 0.0; // > 0 表示压扁变宽，< 0 表示腾空拉长
  double stepImpact = 0.0;
  double forwardBoost = 0.0;

  if (u < recipe.takeoffEnd) {
    // 1. 蹬地蓄力相：贴地柔和压扁，为起跳蓄力
    final p = (u / recipe.takeoffEnd).clamp(0.0, 1.0);
    final crouch = math.sin(p * math.pi);
    squash = recipe.squashAmp * crouch * env;
    offsetY = crouch * 2.4 * env;
    hopNorm = 0.0;
    forwardBoost = -0.25 * crouch;
  } else if (u < recipe.airEnd) {
    // 2. 腾空推进相：柔和抛物线跃起 + 起跳拉长、顶点舒展、下落微收
    final a = ((u - recipe.takeoffEnd) / (recipe.airEnd - recipe.takeoffEnd))
        .clamp(0.0, 1.0);
    final arc = math.sin(a * math.pi);
    // 用略微尖顶化的抛物线增强团雀轻盈离地感
    final hopCurve = math.pow(arc, 0.88).toDouble();
    offsetY = -hopCurve * recipe.hopHeightPx * cadenceVar * env;
    hopNorm = (hopCurve * env).clamp(0.0, 1.0);
    // 起跳前半程与下落前微微纵向拉长，顶点回归饱满圆润
    final stretchWave = math.sin(a * math.pi * 2.0).abs() * 0.45 + arc * 0.55;
    squash = -recipe.stretchAmp * stretchWave * env;
    forwardBoost = arc;
  } else {
    // 3. 落地缓冲相：触地瞬间触发微尘并 Q 弹压扁回圆
    final l = ((u - recipe.airEnd) / (1.0 - recipe.airEnd)).clamp(0.0, 1.0);
    final cushion = math.sin(l * math.pi);
    squash = recipe.squashAmp * 0.82 * cushion * env;
    offsetY = cushion * 2.1 * env;
    hopNorm = 0.0;
    stepImpact = l;
    forwardBoost = 0.15 * (1.0 - l);
  }

  // 左右重心交替摇摆（waddle / eggRoll 明显，hop 轻盈克制）
  final waddleWave = math.sin(u * math.pi) * stepSign * env;
  final offsetX =
      waddleWave * recipe.swayPx + facingSign * forwardBoost * 1.6 * env;

  // 2.5D 转身透视收窄：当朝向平滑穿越 0 点时产生极自然的立体侧转感
  final turnNarrow = 1.0 - (1.0 - facingSign.abs()).clamp(0.0, 1.0) * 0.14;
  final scaleX = ((1.0 + squash * 0.92) * turnNarrow).clamp(0.84, 1.15);
  final scaleY = (1.0 - squash).clamp(0.86, 1.15);

  // 底部支点旋转角 = 行进前倾 + 踩步左右摇摆
  final lean = facingSign * recipe.leanRad * (0.65 + 0.35 * forwardBoost) * env;
  final waddle = waddleWave * recipe.waddleRad;
  final rotation = (lean + waddle).clamp(-0.24, 0.24);

  // 脱离主体的底面贴地柔影：跃起时自然缩轻，落地压扁时略微铺宽饱满
  final shadowScale =
      (1.0 - hopNorm * 0.24 + (scaleX - 1.0) * 0.55).clamp(0.68, 1.12);
  final shadowOpacity = (1.0 - hopNorm * 0.38).clamp(0.46, 1.0);
  final shadowOffsetX = offsetX * 0.65;

  // 行进中视线始终认真看向前方目标，随小蹦轻快微抬微落
  final lookX = (facingSign * (4.2 + speedNorm * 1.4)).clamp(-6.2, 6.2);
  final lookY = (visualDirY * 2.6 - hopNorm * 1.1 + 0.3).clamp(-4.0, 3.6);

  return PetRoamMotionFrame(
    isActive: true,
    phase: phase,
    gait: gait,
    facingSign: facingSign,
    offsetX: offsetX,
    offsetY: offsetY,
    rotation: rotation,
    scaleX: scaleX,
    scaleY: scaleY,
    stridePhase: stridePhase,
    stepImpact: stepImpact,
    stepSequence: stepSequence,
    launchRipple: launchRipple,
    brakeRipple: brakeRipple,
    hopHeightNorm: hopNorm,
    speedNorm: speedNorm,
    shadowScale: shadowScale,
    shadowOpacity: shadowOpacity,
    shadowOffsetX: shadowOffsetX,
    lookOverride: Offset(lookX, lookY),
    faceOverride: faceOverride,
    windowOrigin: windowOrigin,
  );
}

/// 纯 Dart 桌面跨屏/贴底漫步物理与曲线会话控制器
///
/// 统一服务独立透明桌宠副窗与单窗回落模式：
/// - 五幕完整衔接：起步前摇蓄力 → 二次贝塞尔微弧 + 步态脉冲推进 → 偶发中段停步好奇张望 → 优雅落地 Q 弹收势；
/// - 悬停/打断不闪回：支持平滑刹车收势（[interruptAndBrake]），拖拽/传送门则干脆复位（[reset]）；
/// - 100% 确定性纯函数推进，与 Flutter Ticker / macOS 原生窗口完全解耦。
class PetRoamSessionController {
  static const double _anticipateDurationSec = 0.26;
  static const double _midPauseDurationSec = 0.56;
  static const double _brakeDurationSec = 0.38;
  static const double _launchRippleDurationSec = 0.32;
  static const double _maxSubStepSec = 0.016;

  PetRoamMotionPhase _phase = PetRoamMotionPhase.idle;
  PetRoamGait _gait = PetRoamGait.hop;
  Offset _startOrigin = Offset.zero;
  Offset _controlOrigin = Offset.zero;
  Offset _targetOrigin = Offset.zero;
  Offset _currentOrigin = Offset.zero;
  double _arcLength = 1.0;
  double _arcProgress = 0.0;
  double _phaseElapsed = 0.0;
  double _movingElapsed = 0.0;
  double _strideCycle = 0.0;
  double _smoothedFacing = 1.0;
  double _targetFacing = 1.0;
  double _visualDirY = 0.0;
  Offset _lastTangentDir = const Offset(1.0, 0.0);
  double _lastSpeedNorm = 0.0;

  bool _enableMidPause = false;
  double _midPauseProgress = 0.5;
  bool _midPauseConsumed = false;
  bool _interruptedBrake = false;
  bool _arrivedNaturally = false;
  double _brakeFromY = 0.0;
  double _brakeFromRot = 0.0;
  double _brakeFromOffsetX = 0.0;

  PetRoamMotionFrame _frame = PetRoamMotionFrame.rest;

  PetRoamMotionFrame get frame => _frame;
  bool get isActive => _phase != PetRoamMotionPhase.idle;
  bool get isMovingWindow =>
      _phase == PetRoamMotionPhase.moving ||
      (_phase == PetRoamMotionPhase.braking && !_interruptedBrake);
  bool get arrivedNaturally => _arrivedNaturally;
  double get lastHeadingX => _targetFacing;

  /// 根据当前宠物阶段、心情、时段与巡游风格挑选最契合的自然步态
  static PetRoamGait selectGait({
    required PocketPetSnapshot snapshot,
    required bool isDockStroll,
    required math.Random random,
    PetRoamGait? previousGait,
    int? hourOfDay,
  }) {
    if (snapshot.pet.stage == PetStage.egg) {
      return PetRoamGait.eggRoll;
    }

    final hour = hourOfDay ?? DateTime.now().hour;
    final isLateNight = hour >= 23 || hour < 6;
    if (snapshot.expression == PetMoodExpression.sleepy ||
        isLateNight ||
        snapshot.stats.hunger <= 35) {
      return PetRoamGait.stroll;
    }

    final weighted = <({PetRoamGait gait, int weight})>[];
    if (snapshot.pet.stage == PetStage.baby) {
      weighted.addAll(const [
        (gait: PetRoamGait.hop, weight: 6),
        (gait: PetRoamGait.waddle, weight: 3),
        (gait: PetRoamGait.scurry, weight: 2),
      ]);
    } else if (snapshot.expression == PetMoodExpression.happy ||
        snapshot.stats.mood >= 82) {
      weighted.addAll([
        const (gait: PetRoamGait.hop, weight: 5),
        const (gait: PetRoamGait.scurry, weight: 4),
        (gait: PetRoamGait.waddle, weight: isDockStroll ? 5 : 3),
      ]);
    } else if (isDockStroll) {
      weighted.addAll(const [
        (gait: PetRoamGait.waddle, weight: 5),
        (gait: PetRoamGait.hop, weight: 4),
        (gait: PetRoamGait.stroll, weight: 2),
      ]);
    } else {
      weighted.addAll(const [
        (gait: PetRoamGait.hop, weight: 5),
        (gait: PetRoamGait.waddle, weight: 4),
        (gait: PetRoamGait.stroll, weight: 2),
        (gait: PetRoamGait.scurry, weight: 2),
      ]);
    }

    // 尽量避免连续两次完全同一种步态，保持桌面陪伴新鲜感
    final varied = previousGait != null && weighted.length > 1
        ? weighted.where((e) => e.gait != previousGait).toList(growable: false)
        : weighted;
    final pool = varied.isNotEmpty ? varied : weighted;
    final total = pool.fold<int>(0, (sum, e) => sum + e.weight);
    var cursor = random.nextInt(math.max(1, total));
    for (final item in pool) {
      cursor -= item.weight;
      if (cursor < 0) return item.gait;
    }
    return pool.last.gait;
  }

  /// 开启一段新的自主漫步会话
  void start({
    required Offset startOrigin,
    required Offset targetOrigin,
    Offset? controlOrigin,
    required PetRoamGait gait,
    bool enableMidPause = false,
    double midPauseProgress = 0.5,
  }) {
    _startOrigin = startOrigin;
    _targetOrigin = targetOrigin;
    _controlOrigin =
        controlOrigin ??
        Offset(
          (startOrigin.dx + targetOrigin.dx) * 0.5,
          (startOrigin.dy + targetOrigin.dy) * 0.5,
        );
    _currentOrigin = startOrigin;
    _gait = gait;
    _arcLength = _estimateQuadraticArcLength(
      _startOrigin,
      _controlOrigin,
      _targetOrigin,
    );
    _arcProgress = 0.0;
    _phase = PetRoamMotionPhase.anticipating;
    _phaseElapsed = 0.0;
    _movingElapsed = 0.0;
    _strideCycle = 0.0;
    _midPauseConsumed = false;
    _interruptedBrake = false;
    _arrivedNaturally = false;
    _enableMidPause =
        enableMidPause && gait != PetRoamGait.eggRoll && _arcLength >= 240.0;
    _midPauseProgress = midPauseProgress.clamp(0.38, 0.62);

    final initialTan = _evalQuadraticTangent(0.0);
    final tanLen = initialTan.distance;
    if (tanLen > 0.001) {
      _lastTangentDir = Offset(initialTan.dx / tanLen, initialTan.dy / tanLen);
      if (initialTan.dx.abs() > 0.05) {
        _targetFacing = initialTan.dx >= 0 ? 1.0 : -1.0;
        _smoothedFacing = _targetFacing;
      }
      _visualDirY = (-_lastTangentDir.dy).clamp(-1.0, 1.0);
    } else {
      final dx = targetOrigin.dx - startOrigin.dx;
      _targetFacing = dx >= 0 ? 1.0 : -1.0;
      _smoothedFacing = _targetFacing;
      _lastTangentDir = Offset(_targetFacing, 0.0);
      _visualDirY = 0.0;
    }
    _lastSpeedNorm = 0.0;
    _frame = _buildFrame();
  }

  /// 温和打断（如鼠标靠近悬停）：不瞬间硬闪回原位，而是立刻切入丝滑刹停收势
  void interruptAndBrake() {
    if (_phase == PetRoamMotionPhase.idle ||
        _phase == PetRoamMotionPhase.braking) {
      return;
    }
    _enterBraking(interrupted: true);
    _frame = _buildFrame();
  }

  /// 强制复位至静止（如开始拖拽、触发传送门、隐藏窗口或关闭漫步）
  void reset() {
    _phase = PetRoamMotionPhase.idle;
    _phaseElapsed = 0.0;
    _movingElapsed = 0.0;
    _arcProgress = 0.0;
    _strideCycle = 0.0;
    _midPauseConsumed = false;
    _interruptedBrake = false;
    _arrivedNaturally = false;
    _lastSpeedNorm = 0.0;
    _frame = PetRoamMotionFrame.rest;
  }

  /// 按时间增量 [dtSec] 推进物理与曲线积分，自动子步进防大帧率抖动
  PetRoamMotionFrame step(double dtSec) {
    if (_phase == PetRoamMotionPhase.idle) return _frame;
    final clampedDt = dtSec.clamp(0.001, 0.06);
    final subSteps = math.max(1, (clampedDt / _maxSubStepSec).ceil());
    final h = clampedDt / subSteps;

    for (var i = 0; i < subSteps; i++) {
      _integrateSubStep(h);
      if (_phase == PetRoamMotionPhase.idle) {
        return _frame;
      }
    }

    _frame = _buildFrame();
    return _frame;
  }

  void _integrateSubStep(double h) {
    final recipe = _kGaitRecipes[_gait]!;
    _phaseElapsed += h;

    switch (_phase) {
      case PetRoamMotionPhase.idle:
        return;

      case PetRoamMotionPhase.anticipating:
        if (_phaseElapsed >= _anticipateDurationSec) {
          _phase = PetRoamMotionPhase.moving;
          _phaseElapsed = 0.0;
          _movingElapsed = 0.0;
          // 跳过蓄力段直接进入第一步蹬离起跳，无缝承接前摇蹲伏
          _strideCycle = recipe.takeoffEnd * 0.85;
        }

      case PetRoamMotionPhase.moving:
        _movingElapsed += h;
        final prevU = _strideCycle - _strideCycle.floor();
        final stepDelta = recipe.stepsPerSec * h;
        _strideCycle += stepDelta;
        final curU = _strideCycle - _strideCycle.floor();

        // 计算步态脉冲速度倍率：腾空推进加速、贴地缓冲略顿
        final bool inAir = curU >= recipe.takeoffEnd && curU < recipe.airEnd;
        final double gaitPulse;
        if (inAir) {
          final airU =
              ((curU - recipe.takeoffEnd) /
                      (recipe.airEnd - recipe.takeoffEnd))
                  .clamp(0.0, 1.0);
          gaitPulse =
              recipe.groundSpeedMul +
              (recipe.airSpeedMul - recipe.groundSpeedMul) *
                  math.sin(airU * math.pi);
        } else {
          gaitPulse = recipe.groundSpeedMul;
        }

        // 整段行程起止平滑加速/减速包络（起步柔和起速，临近终点优雅减速）
        final accelEnv = (_arcProgress / 0.12).clamp(0.0, 1.0);
        final decelEnv = ((1.0 - _arcProgress) / 0.16).clamp(0.0, 1.0);
        final cruiseEnvelope =
            (0.54 + 0.46 * math.min(accelEnv, decelEnv)).clamp(0.45, 1.0);

        final instantSpeed =
            recipe.baseSpeedPxPerSec * cruiseEnvelope * gaitPulse;
        _lastSpeedNorm = (instantSpeed / 100.0).clamp(0.0, 1.4);

        final distStep = instantSpeed * h;
        _arcProgress = (_arcProgress + distStep / _arcLength).clamp(0.0, 1.0);
        _currentOrigin = _evalQuadraticPoint(_arcProgress);

        // 更新切线朝向并平滑阻尼插值，避免竖直段抖动翻面
        final tan = _evalQuadraticTangent(_arcProgress);
        final tanLen = tan.distance;
        if (tanLen > 0.001) {
          _lastTangentDir = Offset(tan.dx / tanLen, tan.dy / tanLen);
          if (_lastTangentDir.dx.abs() > 0.12) {
            _targetFacing = _lastTangentDir.dx >= 0 ? 1.0 : -1.0;
          }
          _visualDirY = (-_lastTangentDir.dy).clamp(-1.0, 1.0);
        }
        final faceBlend = 1.0 - math.exp(-h * 11.5);
        _smoothedFacing += (_targetFacing - _smoothedFacing) * faceBlend;

        // 抵达终点 → 切入自然落地收势
        if (_arcProgress >= 0.998) {
          _arcProgress = 1.0;
          _currentOrigin = _targetOrigin;
          _arrivedNaturally = true;
          _enterBraking(interrupted: false);
          return;
        }

        // 中长途偶发停步张望：趁刚落地（跨过 airEnd）时机停下，绝不在半空中硬停
        if (_enableMidPause &&
            !_midPauseConsumed &&
            _arcProgress >= _midPauseProgress &&
            (prevU < recipe.airEnd && curU >= recipe.airEnd ||
                _arcProgress >= _midPauseProgress + 0.10)) {
          _midPauseConsumed = true;
          _phase = PetRoamMotionPhase.midPause;
          _phaseElapsed = 0.0;
          _lastSpeedNorm = 0.0;
        }

      case PetRoamMotionPhase.midPause:
        if (_phaseElapsed >= _midPauseDurationSec) {
          _phase = PetRoamMotionPhase.moving;
          _phaseElapsed = 0.0;
          _strideCycle = _strideCycle.ceilToDouble() + recipe.takeoffEnd * 0.7;
        }

      case PetRoamMotionPhase.braking:
        if (_phaseElapsed >= _brakeDurationSec) {
          _phase = PetRoamMotionPhase.idle;
          _frame = PetRoamMotionFrame.rest;
          return;
        }
    }
  }

  void _enterBraking({required bool interrupted}) {
    final snapshotFrame = _buildFrame();
    _brakeFromY = snapshotFrame.offsetY;
    _brakeFromRot = snapshotFrame.rotation;
    _brakeFromOffsetX = snapshotFrame.offsetX;
    _interruptedBrake = interrupted;
    _phase = PetRoamMotionPhase.braking;
    _phaseElapsed = 0.0;
    _lastSpeedNorm = 0.0;
  }

  PetRoamMotionFrame _buildFrame() {
    switch (_phase) {
      case PetRoamMotionPhase.idle:
        return PetRoamMotionFrame.rest;

      case PetRoamMotionPhase.anticipating:
        final p = (_phaseElapsed / _anticipateDurationSec).clamp(0.0, 1.0);
        // 经典预备动作：先望向目标，后半段柔和下蹲并略向后倾蓄力
        final crouch = math.sin(p * math.pi);
        final lookBlend = Curves.easeOutCubic.transform(
          (p / 0.55).clamp(0.0, 1.0),
        );
        final sx = 1.0 + 0.072 * crouch;
        final sy = 1.0 - 0.082 * crouch;
        return PetRoamMotionFrame(
          isActive: true,
          phase: PetRoamMotionPhase.anticipating,
          gait: _gait,
          facingSign: _smoothedFacing,
          offsetX: -_smoothedFacing * 2.8 * crouch,
          offsetY: 3.4 * crouch,
          rotation: -_smoothedFacing * 0.068 * crouch,
          scaleX: sx,
          scaleY: sy,
          stridePhase: 0.0,
          stepImpact: 0.0,
          stepSequence: 0,
          launchRipple: p > 0.65 ? ((p - 0.65) / 0.35).clamp(0.0, 0.4) : 0.0,
          brakeRipple: 0.0,
          hopHeightNorm: 0.0,
          speedNorm: 0.0,
          shadowScale: (1.0 + 0.06 * crouch).clamp(0.95, 1.10),
          shadowOpacity: 1.0,
          shadowOffsetX: -_smoothedFacing * 1.8 * crouch,
          lookOverride: Offset(
            _smoothedFacing * 5.2 * lookBlend,
            (_visualDirY * 2.4 - 0.5 * lookBlend).clamp(-3.8, 3.4),
          ),
          faceOverride: null,
          windowOrigin: _currentOrigin,
        );

      case PetRoamMotionPhase.moving:
        final stepSeq = _strideCycle.floor();
        final u = _strideCycle - stepSeq;
        final launchRipple = _movingElapsed < _launchRippleDurationSec
            ? (_movingElapsed / _launchRippleDurationSec).clamp(0.0, 1.0)
            : 0.0;
        // 雀跃小跑或轻快小蹦在平稳巡航段偶露开心神情，日常步态保持自然原表情
        final PetFaceOverride? walkFace =
            _gait == PetRoamGait.scurry && _arcProgress > 0.15 && _arcProgress < 0.85
                ? PetFaceOverride.happySquint
                : null;
        return _evaluateGaitStride(
          gait: _gait,
          u: u,
          stepSequence: stepSeq,
          facingSign: _smoothedFacing,
          visualDirY: _visualDirY,
          envelope: 1.0,
          phase: PetRoamMotionPhase.moving,
          stridePhase: _strideCycle,
          launchRipple: launchRipple,
          brakeRipple: 0.0,
          speedNorm: _lastSpeedNorm,
          windowOrigin: _currentOrigin,
          faceOverride: walkFace,
        );

      case PetRoamMotionPhase.midPause:
        final p = (_phaseElapsed / _midPauseDurationSec).clamp(0.0, 1.0);
        // 停顿三拍：0~0.22 稳稳落地缓冲，0.22~0.80 好奇歪头左右张望，0.80~1.0 微蹲再启程
        double dy = 0.0;
        double rot = 0.0;
        double sx = 1.0;
        double sy = 1.0;
        Offset look = Offset(_smoothedFacing * 3.8, -0.8);
        if (p < 0.22) {
          final q = p / 0.22;
          final cushion = math.sin(q * math.pi);
          dy = cushion * 2.2;
          sx = 1.0 + 0.055 * cushion;
          sy = 1.0 - 0.060 * cushion;
          rot = _smoothedFacing * 0.03 * (1.0 - q);
        } else if (p < 0.80) {
          final q = (p - 0.22) / 0.58;
          final curiosity = math.sin(q * math.pi);
          final glance = math.sin(q * math.pi * 2.0);
          dy = -curiosity * 1.4;
          rot = (-_smoothedFacing * 0.095 * curiosity) + glance * 0.03;
          sx = 1.0 - curiosity * 0.02;
          sy = 1.0 + curiosity * 0.03;
          look = Offset(
            (_smoothedFacing * 2.2 - glance * 4.2).clamp(-5.8, 5.8),
            (-1.8 * curiosity).clamp(-3.2, 1.0),
          );
        } else {
          final q = (p - 0.80) / 0.20;
          final crouch = math.sin(q * math.pi);
          dy = crouch * 2.6;
          sx = 1.0 + 0.062 * crouch;
          sy = 1.0 - 0.068 * crouch;
          rot = -_smoothedFacing * 0.05 * crouch;
          look = Offset(_smoothedFacing * 5.0, (_visualDirY * 2.2).clamp(-3.5, 3.5));
        }
        return PetRoamMotionFrame(
          isActive: true,
          phase: PetRoamMotionPhase.midPause,
          gait: _gait,
          facingSign: _smoothedFacing,
          offsetX: 0.0,
          offsetY: dy,
          rotation: rot,
          scaleX: sx,
          scaleY: sy,
          stridePhase: _strideCycle,
          stepImpact: 0.0,
          stepSequence: _strideCycle.floor(),
          launchRipple: 0.0,
          brakeRipple: p < 0.35 ? (p / 0.35).clamp(0.0, 1.0) : 0.0,
          hopHeightNorm: 0.0,
          speedNorm: 0.0,
          shadowScale: (1.0 + (sx - 1.0) * 0.55).clamp(0.92, 1.08),
          shadowOpacity: 1.0,
          shadowOffsetX: 0.0,
          lookOverride: look,
          faceOverride: p >= 0.22 && p <= 0.78 ? PetFaceOverride.sparkle : null,
          windowOrigin: _currentOrigin,
        );

      case PetRoamMotionPhase.braking:
        final p = (_phaseElapsed / _brakeDurationSec).clamp(0.0, 1.0);
        final ease = Curves.easeOutCubic.transform(p);
        // 落地压扁再柔和回弹（Squash & Settle）
        final settleWave = math.sin(p * math.pi * 1.35) * math.pow(1.0 - p, 1.4);
        final squash = settleWave * (_interruptedBrake ? 0.065 : 0.088);
        final offsetX =
            _brakeFromOffsetX * (1.0 - ease) +
            _smoothedFacing * math.sin(p * math.pi) * (_interruptedBrake ? 1.5 : 3.2);
        final offsetY = _brakeFromY * (1.0 - ease) + math.max(0.0, squash) * 28.0;
        final rot =
            _brakeFromRot * (1.0 - ease) +
            _smoothedFacing * math.sin(p * math.pi * 1.5) * 0.045 * (1.0 - p);
        final sx = (1.0 + squash).clamp(0.92, 1.12);
        final sy = (1.0 - squash).clamp(0.90, 1.10);
        final hopNorm = offsetY < 0 ? (-offsetY / 12.0).clamp(0.0, 1.0) : 0.0;
        // 若被鼠标悬停打断，立刻放弃视线锁定以便无缝看回鼠标光标
        final lookOverride = _interruptedBrake
            ? null
            : Offset(
                _smoothedFacing * 4.0 * (1.0 - ease),
                (_visualDirY * 1.5 * (1.0 - ease)).clamp(-2.5, 2.5),
              );
        final faceOverride = !_interruptedBrake && p < 0.72
            ? PetFaceOverride.happySquint
            : null;
        return PetRoamMotionFrame(
          isActive: true,
          phase: PetRoamMotionPhase.braking,
          gait: _gait,
          facingSign: _smoothedFacing,
          offsetX: offsetX,
          offsetY: offsetY,
          rotation: rot,
          scaleX: sx,
          scaleY: sy,
          stridePhase: _strideCycle,
          stepImpact: 0.0,
          stepSequence: _strideCycle.floor(),
          launchRipple: 0.0,
          brakeRipple: p,
          hopHeightNorm: hopNorm,
          speedNorm: 0.0,
          shadowScale:
              (1.0 - hopNorm * 0.22 + (sx - 1.0) * 0.55).clamp(0.74, 1.10),
          shadowOpacity: (1.0 - hopNorm * 0.32).clamp(0.56, 1.0),
          shadowOffsetX: offsetX * 0.6,
          lookOverride: lookOverride,
          faceOverride: faceOverride,
          windowOrigin: _currentOrigin,
        );
    }
  }

  Offset _evalQuadraticPoint(double t) {
    final mt = 1.0 - t;
    final x =
        mt * mt * _startOrigin.dx +
        2.0 * mt * t * _controlOrigin.dx +
        t * t * _targetOrigin.dx;
    final y =
        mt * mt * _startOrigin.dy +
        2.0 * mt * t * _controlOrigin.dy +
        t * t * _targetOrigin.dy;
    return Offset(x, y);
  }

  Offset _evalQuadraticTangent(double t) {
    final dx =
        2.0 * (1.0 - t) * (_controlOrigin.dx - _startOrigin.dx) +
        2.0 * t * (_targetOrigin.dx - _controlOrigin.dx);
    final dy =
        2.0 * (1.0 - t) * (_controlOrigin.dy - _startOrigin.dy) +
        2.0 * t * (_targetOrigin.dy - _controlOrigin.dy);
    return Offset(dx, dy);
  }

  static double _estimateQuadraticArcLength(
    Offset p0,
    Offset p1,
    Offset p2,
  ) {
    const segments = 16;
    var length = 0.0;
    var prev = p0;
    for (var i = 1; i <= segments; i++) {
      final t = i / segments;
      final mt = 1.0 - t;
      final next = Offset(
        mt * mt * p0.dx + 2.0 * mt * t * p1.dx + t * t * p2.dx,
        mt * mt * p0.dy + 2.0 * mt * t * p1.dy + t * t * p2.dy,
      );
      length += (next - prev).distance;
      prev = next;
    }
    return math.max(1.0, length);
  }
}

/// 客厅/移动端原地随机漫步（PetReactionKind.wander）单帧物理与故事节奏参数
class PetWanderReactionFrame {
  const PetWanderReactionFrame({
    required this.dx,
    required this.dy,
    required this.rotate,
    required this.sx,
    required this.sy,
    required this.hopHeightNorm,
    required this.shadowScale,
    required this.shadowOpacity,
    required this.shadowOffsetX,
    required this.stepImpact,
    required this.stepOriginX,
    required this.facingSign,
    required this.isPausing,
    required this.pauseProgress,
  });

  static const rest = PetWanderReactionFrame(
    dx: 0.0,
    dy: 0.0,
    rotate: 0.0,
    sx: 1.0,
    sy: 1.0,
    hopHeightNorm: 0.0,
    shadowScale: 1.0,
    shadowOpacity: 1.0,
    shadowOffsetX: 0.0,
    stepImpact: 0.0,
    stepOriginX: 0.0,
    facingSign: 1.0,
    isPausing: false,
    pauseProgress: 0.0,
  );

  final double dx;
  final double dy;
  final double rotate;
  final double sx;
  final double sy;
  final double hopHeightNorm;
  final double shadowScale;
  final double shadowOpacity;
  final double shadowOffsetX;
  final double stepImpact;
  final double stepOriginX;
  final double facingSign;
  final bool isPausing;
  final double pauseProgress;
}

/// 纯函数五段式客厅原地踱步解算器（蓄力起步 → 去程 3 小蹦 → 侧边好奇停顿 → 回程 3 小蹦 → Q 弹收势）
abstract final class PetWanderReactionEvaluator {
  static const int durationMs = 2450;
  static const double maxTravelPx = 30.0;

  static PetWanderReactionFrame evaluate(
    double t, {
    required double dirSign,
  }) {
    if (t <= 0.0 || t >= 1.0) return PetWanderReactionFrame.rest;
    final dir = dirSign >= 0 ? 1.0 : -1.0;

    // 1. 0.00 ~ 0.11：微蹲蓄力准备出发
    if (t < 0.11) {
      final p = (t / 0.11).clamp(0.0, 1.0);
      final crouch = math.sin(p * math.pi);
      final sx = 1.0 + 0.075 * crouch;
      final sy = 1.0 - 0.085 * crouch;
      return PetWanderReactionFrame(
        dx: -dir * 2.5 * crouch,
        dy: 3.2 * crouch,
        rotate: -dir * 0.065 * crouch,
        sx: sx,
        sy: sy,
        hopHeightNorm: 0.0,
        shadowScale: 1.0 + 0.06 * crouch,
        shadowOpacity: 1.0,
        shadowOffsetX: -dir * 2.0 * crouch,
        stepImpact: 0.0,
        stepOriginX: 0.0,
        facingSign: dir,
        isPausing: false,
        pauseProgress: 0.0,
      );
    }

    // 2. 0.11 ~ 0.44：去程 3 个弹性团雀小蹦（每步蹬地蓄力 → 腾空加速推进 → 落地缓冲）
    if (t < 0.44) {
      final legP = ((t - 0.11) / 0.33).clamp(0.0, 1.0);
      return _evalHopLeg(
        legProgress: legP,
        fromX: 0.0,
        toX: dir * maxTravelPx,
        travelSign: dir,
        steps: 3,
      );
    }

    // 3. 0.44 ~ 0.62：抵达侧边停半拍好奇张望（歪头 + 轻柔起伏）
    if (t < 0.62) {
      final p = ((t - 0.44) / 0.18).clamp(0.0, 1.0);
      final curiosity = math.sin(p * math.pi);
      final lookSway = math.sin(p * math.pi * 2.0);
      final settle = p < 0.25 ? math.sin((p / 0.25) * math.pi) : 0.0;
      final sx = 1.0 + settle * 0.06 - curiosity * 0.018;
      final sy = 1.0 - settle * 0.06 + curiosity * 0.028;
      final dx = dir * maxTravelPx + lookSway * 1.4;
      return PetWanderReactionFrame(
        dx: dx,
        dy: settle * 2.0 - curiosity * 1.6,
        rotate: -dir * 0.10 * curiosity + lookSway * 0.035,
        sx: sx,
        sy: sy,
        hopHeightNorm: 0.0,
        shadowScale: 1.0 + (sx - 1.0) * 0.55,
        shadowOpacity: 1.0,
        shadowOffsetX: dx,
        stepImpact: 0.0,
        stepOriginX: dx,
        facingSign: dir,
        isPausing: true,
        pauseProgress: p,
      );
    }

    // 4. 0.62 ~ 0.91：转身欢快 3 小蹦回到中心
    if (t < 0.91) {
      final legP = ((t - 0.62) / 0.29).clamp(0.0, 1.0);
      return _evalHopLeg(
        legProgress: legP,
        fromX: dir * maxTravelPx,
        toX: 0.0,
        travelSign: -dir,
        steps: 3,
      );
    }

    // 5. 0.91 ~ 1.00：回到原点 Q 弹压扁收势
    final p = ((t - 0.91) / 0.09).clamp(0.0, 1.0);
    final cushion = math.sin(p * math.pi);
    final sx = 1.0 + 0.085 * cushion;
    final sy = 1.0 - 0.088 * cushion;
    return PetWanderReactionFrame(
      dx: -dir * 1.8 * math.sin(p * math.pi) * (1.0 - p),
      dy: 3.0 * cushion,
      rotate: -dir * 0.045 * cushion,
      sx: sx,
      sy: sy,
      hopHeightNorm: 0.0,
      shadowScale: 1.0 + 0.07 * cushion,
      shadowOpacity: 1.0,
      shadowOffsetX: 0.0,
      stepImpact: p,
      stepOriginX: 0.0,
      facingSign: -dir,
      isPausing: false,
      pauseProgress: 0.0,
    );
  }

  static PetWanderReactionFrame _evalHopLeg({
    required double legProgress,
    required double fromX,
    required double toX,
    required double travelSign,
    required int steps,
  }) {
    final scaled = legProgress * steps;
    final stepIdx = scaled.floor().clamp(0, steps - 1);
    final u = (scaled - stepIdx).clamp(0.0, 1.0);
    final stepSpan = (toX - fromX) / steps;
    final stepStartX = fromX + stepSpan * stepIdx;

    // 步进式脉冲位移：蹬地(0~0.16)几乎不移动，腾空(0.16~0.80)平滑冲刺，落地(0.80~1.0)微滑稳住
    final double advanceInStep;
    double dy = 0.0;
    double squash = 0.0;
    double hopNorm = 0.0;
    double stepImpact = 0.0;
    if (u < 0.16) {
      final p = u / 0.16;
      advanceInStep = 0.06 * p;
      final crouch = math.sin(p * math.pi);
      squash = 0.085 * crouch;
      dy = 2.2 * crouch;
    } else if (u < 0.80) {
      final a = (u - 0.16) / 0.64;
      advanceInStep = 0.06 + 0.88 * Curves.easeOutCubic.transform(a);
      final arc = math.sin(a * math.pi);
      final hopCurve = math.pow(arc, 0.88).toDouble();
      dy = -hopCurve * (10.5 + (stepIdx == 1 ? 1.8 : 0.0));
      hopNorm = hopCurve;
      squash = -0.078 * arc;
    } else {
      final l = (u - 0.80) / 0.20;
      advanceInStep = 0.94 + 0.06 * l;
      final cushion = math.sin(l * math.pi);
      squash = 0.072 * cushion;
      dy = 1.9 * cushion;
      stepImpact = l;
    }

    final dx = stepStartX + stepSpan * advanceInStep;
    final sx = (1.0 + squash * 0.90).clamp(0.88, 1.12);
    final sy = (1.0 - squash).clamp(0.88, 1.12);
    final waddleSign = stepIdx.isEven ? 1.0 : -1.0;
    final rotate =
        travelSign * (0.065 + hopNorm * 0.045) +
        waddleSign * math.sin(u * math.pi) * 0.045;
    final shadowScale =
        (1.0 - hopNorm * 0.24 + (sx - 1.0) * 0.55).clamp(0.70, 1.10);
    final shadowOpacity = (1.0 - hopNorm * 0.36).clamp(0.50, 1.0);

    return PetWanderReactionFrame(
      dx: dx,
      dy: dy,
      rotate: rotate,
      sx: sx,
      sy: sy,
      hopHeightNorm: hopNorm,
      shadowScale: shadowScale,
      shadowOpacity: shadowOpacity,
      shadowOffsetX: dx,
      stepImpact: stepImpact,
      stepOriginX: dx,
      facingSign: travelSign,
      isPausing: false,
      pauseProgress: 0.0,
    );
  }
}

/// 方向 A 克制漫步地面微反馈绘制器（仅使用暖琥珀 / 香槟金 / 暖石色，零杂乱贴纸感）
///
/// 覆盖：起步蹬地细尘、单步落地极柔触地痕与小尘粒、雀跃小跑轻风纹、中段好奇微星与刹停缓冲弧。
class PetRoamMotionFxPainter extends CustomPainter {
  const PetRoamMotionFxPainter({
    required this.frame,
    required this.isDarkCanvas,
  });

  final PetRoamMotionFrame frame;
  final bool isDarkCanvas;

  @override
  void paint(Canvas canvas, Size size) {
    if (!frame.isActive) return;

    final unit = size.width / 220.0;
    final centerX = size.width * 0.5 + frame.shadowOffsetX;
    final footY = size.height * 0.79;
    final dir = frame.facingSign >= 0 ? 1.0 : -1.0;
    final stoneColor = isDarkCanvas
        ? const Color(0xFFE7DFD4)
        : DirectionATokens.mutedStone;

    // 1. 起步蹬地瞬间：脚后轻扬 3 粒极细暖石/香槟金微尘
    if (frame.launchRipple > 0.01 && frame.launchRipple < 1.0) {
      final p = frame.launchRipple;
      final eased = Curves.easeOutCubic.transform(p);
      final fade = (1.0 - p).clamp(0.0, 1.0);
      for (var i = 0; i < 3; i++) {
        final backDist = (16.0 + eased * (22.0 + i * 7.0)) * unit;
        final lift = (2.0 + eased * (10.0 + i * 4.5)) * unit;
        final pos = Offset(
          centerX - dir * backDist,
          footY - lift + (i == 1 ? 2.5 * unit : 0.0),
        );
        canvas.drawCircle(
          pos,
          (2.2 - p * 0.9 - i * 0.25).clamp(0.8, 2.4) * unit,
          Paint()
            ..color = (i == 0 ? DirectionATokens.warmAmber : stoneColor)
                .withValues(alpha: fade * (i == 0 ? 0.52 : 0.36)),
        );
      }
    }

    // 2. 单步落地瞬间：脚底泛起极柔触地扁椭圆弧 + 1~2 粒向后飘散微尘
    if (frame.stepImpact > 0.01 && frame.stepImpact < 1.0) {
      final p = frame.stepImpact;
      final eased = Curves.easeOutCubic.transform(p);
      final fade = (1.0 - p).clamp(0.0, 1.0);
      final isStrongHop =
          frame.gait == PetRoamGait.hop || frame.gait == PetRoamGait.scurry;
      final ringW = (34.0 + eased * (isStrongHop ? 36.0 : 22.0)) * unit;
      final ringH = (8.0 + eased * (isStrongHop ? 9.0 : 6.0)) * unit;
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(centerX, footY + 1.5 * unit),
          width: ringW,
          height: ringH,
        ),
        Paint()
          ..color = (isStrongHop ? DirectionATokens.warmAmber : stoneColor)
              .withValues(alpha: fade * (isStrongHop ? 0.36 : 0.26))
          ..style = PaintingStyle.stroke
          ..strokeWidth = (1.35 * (1.0 - p * 0.35)) * unit,
      );

      final puffCount = isStrongHop ? 2 : 1;
      for (var i = 0; i < puffCount; i++) {
        final spread = (i == 0 ? 1.0 : 0.62);
        final px =
            centerX - dir * (14.0 + eased * 24.0 * spread) * unit;
        final py =
            footY - math.sin(p * math.pi) * (6.5 + i * 3.5) * unit;
        canvas.drawCircle(
          Offset(px, py),
          (2.0 * (1.0 - p * 0.45)) * unit,
          Paint()
            ..color = (i == 0 ? const Color(0xFFF3C38E) : stoneColor)
                .withValues(alpha: fade * 0.56),
        );
      }
    }

    // 3. 雀跃小跑（scurry）：身侧后方两条极克制短流线风纹，传递轻快小冲刺质感
    if (frame.phase == PetRoamMotionPhase.moving &&
        frame.gait == PetRoamGait.scurry &&
        frame.speedNorm > 0.45) {
      final alpha = ((frame.speedNorm - 0.45) / 0.65).clamp(0.0, 1.0) * 0.42;
      final bodyY = size.height * 0.52 + frame.offsetY;
      for (var i = 0; i < 2; i++) {
        final phase = (frame.stridePhase * 0.6 + i * 0.5) % 1.0;
        final lineAlpha = math.sin(phase * math.pi) * alpha;
        if (lineAlpha <= 0.01) continue;
        final startX = centerX - dir * (40.0 + phase * 14.0) * unit;
        final endX = startX - dir * (16.0 + (1 - i) * 6.0) * unit;
        final y = bodyY + (i == 0 ? -12.0 : 10.0) * unit;
        canvas.drawLine(
          Offset(startX, y),
          Offset(endX, y),
          Paint()
            ..color = (i == 0 ? DirectionATokens.warmAmber : stoneColor)
                .withValues(alpha: lineAlpha)
            ..strokeWidth = (i == 0 ? 1.55 : 1.2) * unit
            ..strokeCap = StrokeCap.round,
        );
      }
    }

    // 4. 中段停步好奇张望：头侧浮现一粒极轻巧的香槟金好奇星点
    if (frame.phase == PetRoamMotionPhase.midPause && frame.faceOverride != null) {
      final pulse = 0.55 + 0.45 * math.sin(frame.stridePhase * math.pi * 2.0);
      final starCenter = Offset(
        size.width * 0.5 + dir * 40.0 * unit,
        size.height * 0.28 + frame.offsetY,
      );
      final r = 3.8 * unit;
      final starPaint = Paint()
        ..color = DirectionATokens.warmAmber.withValues(alpha: 0.68 * pulse)
        ..strokeWidth = 1.45 * unit
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(
        Offset(starCenter.dx - r, starCenter.dy),
        Offset(starCenter.dx + r, starCenter.dy),
        starPaint,
      );
      canvas.drawLine(
        Offset(starCenter.dx, starCenter.dy - r),
        Offset(starCenter.dx, starCenter.dy + r),
        starPaint,
      );
    }

    // 5. 抵达或轻刹收势：脚底暖琥珀缓冲细环 + 前侧 2 粒轻尘
    if (frame.brakeRipple > 0.01 && frame.brakeRipple < 1.0) {
      final p = frame.brakeRipple;
      final eased = Curves.easeOutCubic.transform(p);
      final fade = (1.0 - p).clamp(0.0, 1.0);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(centerX, footY + 2.0 * unit),
          width: (48.0 + eased * 44.0) * unit,
          height: (11.0 + eased * 11.0) * unit,
        ),
        Paint()
          ..color = DirectionATokens.warmAmber.withValues(alpha: fade * 0.38)
          ..style = PaintingStyle.stroke
          ..strokeWidth = (1.45 * (1.0 - p * 0.4)) * unit,
      );
      for (var i = 0; i < 2; i++) {
        final px = centerX + dir * (18.0 + eased * (20.0 + i * 9.0)) * unit;
        final py = footY - math.sin(p * math.pi) * (5.5 + i * 3.0) * unit;
        canvas.drawCircle(
          Offset(px, py),
          (1.9 * (1.0 - p * 0.5)) * unit,
          Paint()
            ..color = (i == 0 ? DirectionATokens.warmAmber : stoneColor)
                .withValues(alpha: fade * 0.52),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant PetRoamMotionFxPainter oldDelegate) =>
      oldDelegate.frame != frame || oldDelegate.isDarkCanvas != isDarkCanvas;
}

/// 桌面自由桌宠 60/120fps 自主漫步驱动器（统一复用在独立副窗与单窗回落宿主）
///
/// - 仅在漫步活跃期间启动 Ticker，落定后立刻停表，保证静态零空转；
/// - 形变与步态动画通过 [frameListenable] 直通舞台合成层，避免外层 Widget 树逐帧 setState；
/// - 原生窗口位移按像素位移阈值节流发送，抵达终点保证精准落位。
class DesktopPetRoamDriver {
  DesktopPetRoamDriver({
    required TickerProvider vsync,
    required this.canContinueMoving,
    required this.canContinueBraking,
    required this.onMoveWindow,
    required this.onSettled,
  }) {
    _ticker = vsync.createTicker(_onTick);
  }

  final bool Function() canContinueMoving;
  final bool Function() canContinueBraking;
  final void Function(double x, double y) onMoveWindow;
  final void Function({required bool arrivedNaturally}) onSettled;

  final PetRoamSessionController _session = PetRoamSessionController();
  final ValueNotifier<PetRoamMotionFrame> _frameNotifier =
      ValueNotifier<PetRoamMotionFrame>(PetRoamMotionFrame.rest);
  late final Ticker _ticker;
  Duration? _lastElapsed;
  Offset? _lastSentWindowOrigin;
  PetRoamGait? _lastGait;
  double? _lastHeadingX;

  ValueListenable<PetRoamMotionFrame> get frameListenable => _frameNotifier;
  bool get isActive => _session.isActive;
  PetRoamGait? get lastGait => _lastGait;

  /// 按当前显示器几何与宠物状态规划曲线并启动一段自主漫步
  void startStroll({
    required DesktopScreenMetrics metrics,
    required PocketPetSnapshot snapshot,
    required DesktopRoamingStyle style,
    required math.Random random,
    int? hourOfDay,
  }) {
    final current = Offset(metrics.windowFrame.x, metrics.windowFrame.y);
    final size = Size(metrics.windowFrame.width, metrics.windowFrame.height);
    final target = DesktopPetRoamPlanner.pickNextWaypoint(
      currentOrigin: current,
      windowSize: size,
      screenVisibleFrame: metrics.screenVisibleFrame,
      style: style,
      random: random,
      preferredHeadingX: _lastHeadingX,
    );
    final curve = DesktopPetRoamPlanner.planRoamCurve(
      startOrigin: current,
      targetOrigin: target,
      windowSize: size,
      screenVisibleFrame: metrics.screenVisibleFrame,
      style: style,
      random: random,
    );
    final gait = PetRoamSessionController.selectGait(
      snapshot: snapshot,
      isDockStroll: style == DesktopRoamingStyle.dockStroll,
      random: random,
      previousGait: _lastGait,
      hourOfDay: hourOfDay,
    );

    _lastGait = gait;
    _lastSentWindowOrigin = current;
    _session.start(
      startOrigin: curve.startOrigin,
      targetOrigin: curve.targetOrigin,
      controlOrigin: curve.controlOrigin,
      gait: gait,
      enableMidPause: curve.shouldMidPause,
      midPauseProgress: curve.midPauseProgress,
    );
    _lastHeadingX = _session.lastHeadingX;
    _frameNotifier.value = _session.frame;
    _ensureTickerRunning();
  }

  /// 温和打断（如鼠标悬停靠近）：立刻原地丝滑刹车收势，避免生硬闪停
  void interruptAndBrake() {
    if (!_session.isActive) return;
    _session.interruptAndBrake();
    _frameNotifier.value = _session.frame;
    _ensureTickerRunning();
  }

  /// 立即硬复位（如开始拖拽、触发传送门、隐藏窗口或关闭漫步）
  void stopImmediately() {
    if (_ticker.isActive) {
      _ticker.stop();
    }
    _lastElapsed = null;
    _lastSentWindowOrigin = null;
    _session.reset();
    if (_frameNotifier.value.isActive) {
      _frameNotifier.value = PetRoamMotionFrame.rest;
    }
  }

  void dispose() {
    _ticker.dispose();
    _frameNotifier.dispose();
  }

  void _ensureTickerRunning() {
    if (!_session.isActive) return;
    if (!_ticker.isActive) {
      _lastElapsed = null;
      _ticker.start();
    }
  }

  void _onTick(Duration elapsed) {
    final prev = _lastElapsed;
    _lastElapsed = elapsed;
    final dtSec = prev == null
        ? (1.0 / 60.0)
        : ((elapsed - prev).inMicroseconds / 1000000.0).clamp(0.002, 0.05);

    if (!canContinueBraking()) {
      stopImmediately();
      return;
    }

    if (_session.frame.phase != PetRoamMotionPhase.braking &&
        !canContinueMoving()) {
      _session.interruptAndBrake();
    }

    final wasNaturalArrive = _session.arrivedNaturally;
    final nextFrame = _session.step(dtSec);
    _frameNotifier.value = nextFrame;

    // 仅当窗口坐标实质推进（>= 0.45pt）或刚好抵达终点时通知原生移动窗口，降低跨桥开销
    final origin = nextFrame.windowOrigin;
    if (origin != null && _session.isMovingWindow) {
      final last = _lastSentWindowOrigin;
      if (last == null ||
          (origin - last).distance >= 0.45 ||
          (_session.arrivedNaturally && !wasNaturalArrive)) {
        _lastSentWindowOrigin = origin;
        onMoveWindow(origin.dx, origin.dy);
      }
    }

    if (!nextFrame.isActive) {
      final arrived = _session.arrivedNaturally;
      if (_ticker.isActive) {
        _ticker.stop();
      }
      _lastElapsed = null;
      _lastSentWindowOrigin = null;
      onSettled(arrivedNaturally: arrived);
    }
  }
}
