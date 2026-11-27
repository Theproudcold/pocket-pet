import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/direction_a_theme.dart';
import 'pet_ceramic_painter.dart';

/// 拖拽过程对应的自适应微表情档位（与方向 A 黑曜石动态五官契约对齐）
enum PetDragExpressionTier {
  /// 常态静止（不覆盖基础表情）
  none,

  /// 刚拎起或温和悬停（圆眼微张，好奇悬空感）
  lifted,

  /// 快速拖行迎风态（> < 轻眯迎风）
  breezy,

  /// 剧烈左右甩动晕眩态（阿基米德双旋涡眼）
  dizzy,

  /// 松手稳落桌面瞬间（轻舒一口气弯月笑眼）
  landed,
}

/// 拖拽与落地回弹单帧解算结果（100% 纯数据，便于零耦合单测与 60/120fps 合成）
class PetDragMotionFrame {
  const PetDragMotionFrame({
    required this.isActive,
    required this.isDragging,
    required this.liftProgress,
    required this.offsetX,
    required this.offsetY,
    required this.rotation,
    required this.scaleX,
    required this.scaleY,
    required this.velocity,
    required this.speed,
    required this.pickupRipple,
    required this.landingRipple,
    required this.airWavePhase,
    required this.windIntensity,
    required this.shakeIntensity,
    required this.expressionTier,
    required this.lookOverride,
    required this.shadowScale,
    required this.shadowOpacity,
    required this.shadowOffsetX,
  });

  static const rest = PetDragMotionFrame(
    isActive: false,
    isDragging: false,
    liftProgress: 0.0,
    offsetX: 0.0,
    offsetY: 0.0,
    rotation: 0.0,
    scaleX: 1.0,
    scaleY: 1.0,
    velocity: Offset.zero,
    speed: 0.0,
    pickupRipple: 0.0,
    landingRipple: 0.0,
    airWavePhase: 0.0,
    windIntensity: 0.0,
    shakeIntensity: 0.0,
    expressionTier: PetDragExpressionTier.none,
    lookOverride: null,
    shadowScale: 1.0,
    shadowOpacity: 1.0,
    shadowOffsetX: 0.0,
  );

  /// 是否仍处于拖拽中或松手后的 Q 弹落地收尾期（false 时舞台立即暂停拖拽 Ticker）
  final bool isActive;

  /// 是否正被主人拎在半空
  final bool isDragging;

  /// 悬空高度归一化进度（0.0 贴地 ~ 1.0+ 拎起过冲）
  final double liftProgress;

  /// 拖拽惯性滞后水平偏移（逻辑像素）
  final double offsetX;

  /// 悬空拎起、垂直惯性与落地回弹的垂直偏移（逻辑像素）
  final double offsetY;

  /// 顶部锚定钟摆倾角（弧度；右拖惯性使下腹向左摆，呈顺时针正角）
  final double rotation;

  /// 陶瓷果冻弹性横向缩放
  final double scaleX;

  /// 陶瓷果冻弹性纵向缩放
  final double scaleY;

  /// 当前平滑后的 2D 拖拽速度向量（pt/frame，+X 向右，+Y 向下）
  final Offset velocity;

  /// 当前拖拽速度标量
  final double speed;

  /// 拎起瞬间脚底暖琥珀起升涟漪进度（0.0 表示不可见，0~1 扩散消散）
  final double pickupRipple;

  /// 松手落地瞬间脚底缓冲涟漪进度（0.0 表示不可见，0~1 扩散消散）
  final double landingRipple;

  /// 悬空期风纹与微晃连续相位
  final double airWavePhase;

  /// 迎风尾迹强度（0.0 ~ 1.0，低速克制隐去，高速柔和浮现）
  final double windIntensity;

  /// 左右剧烈晃动累计眩晕能量（0.0 ~ 1.0）
  final double shakeIntensity;

  /// 当前拖拽微表情档位
  final PetDragExpressionTier expressionTier;

  /// 拖拽期视线追随（平静拎起时微微抬头看指针，高速拖行时望向行进方向）
  final Offset? lookOverride;

  /// 脱离本体独立落于底面的悬空柔影缩放比
  final double shadowScale;

  /// 脱离本体独立落于底面的悬空柔影不透明度系数
  final double shadowOpacity;

  /// 随钟摆微偏的底面柔影水平偏移
  final double shadowOffsetX;

  /// 映射至黑曜石动态五官覆盖枚举
  PetFaceOverride? get faceOverride => switch (expressionTier) {
    PetDragExpressionTier.none => null,
    PetDragExpressionTier.lifted => PetFaceOverride.wow,
    PetDragExpressionTier.breezy => PetFaceOverride.shy,
    PetDragExpressionTier.dizzy => PetFaceOverride.dizzy,
    PetDragExpressionTier.landed => PetFaceOverride.happySquint,
  };
}

/// 纯 Dart 二阶弹簧钟摆拖拽物理引擎（与 Flutter Ticker 解耦，支持任意 dt 确定性单测）
///
/// 负责编排四段完整手感：
/// 1. 拎起瞬间：弹性抬升 + 提颈微拉长 + 脚底起升涟漪；
/// 2. 悬空静止：柔缓浮力微晃，杜绝僵硬定格；
/// 3. 2D 拖行与甩动：顶部锚定钟摆滞后摆动 + 纵横果冻形变 + 速度风痕 + 剧烈晃动眩晕；
/// 4. 松手落地：携带角动量不倒翁回正 + Q 弹压扁回弹 + 落地柔环。
class PetDragMotionController {
  static const double _pickupRippleDurationSec = 0.38;
  static const double _landingRippleDurationSec = 0.44;
  static const double _landingFaceDurationSec = 0.52;
  static const double _dizzyLandingFaceDurationSec = 0.78;
  static const double _maxSubStepSec = 0.016;

  bool _isDragging = false;
  bool _hasActiveSimulation = false;
  double _dragElapsed = 0.0;
  double _settleElapsed = 0.0;

  // 外部遥测（原生 60fps 全局坐标速度 / 兼容旧版单轴 tilt）
  Offset _inputVelocity = Offset.zero;
  double _inputTilt = 0.0;
  Offset _smoothedVelocity = Offset.zero;
  double _prevVelocityX = 0.0;
  double _telemetryQuietSec = 0.0;

  // 二阶弹簧状态变量
  double _lift = 0.0;
  double _liftVel = 0.0;
  double _angle = 0.0;
  double _angleVel = 0.0;
  double _lagX = 0.0;
  double _lagY = 0.0;
  double _lagVx = 0.0;
  double _lagVy = 0.0;
  double _squash = 0.0;
  double _squashVel = 0.0;

  // 剧烈晃动眩晕能量
  double _shakeEnergy = 0.0;
  bool _landedDizzy = false;

  PetDragMotionFrame _frame = PetDragMotionFrame.rest;

  PetDragMotionFrame get frame => _frame;
  bool get isActive => _hasActiveSimulation;
  bool get isDragging => _isDragging;

  /// 主人拎起桌宠：注入轻脆起升与提颈拉长初速度
  void beginDrag({
    Offset velocity = Offset.zero,
    double tiltRadians = 0.0,
  }) {
    _isDragging = true;
    _hasActiveSimulation = true;
    _dragElapsed = 0.0;
    _settleElapsed = 0.0;
    _landedDizzy = false;
    _inputVelocity = _sanitizeOffset(velocity);
    _inputTilt = _sanitizeDouble(tiltRadians).clamp(-0.34, 0.34);
    _prevVelocityX = _inputVelocity.dx;
    _telemetryQuietSec = 0.0;

    // 拎起刹那注入向上的弹性提拉脉冲（起跳轻快但不夸张）
    _liftVel = math.max(_liftVel, 4.6);
    _squashVel = math.max(_squashVel, 2.4);
    _frame = _buildFrame();
  }

  /// 更新 2D 拖拽速度与倾角遥测（兼容仅传 tiltRadians 的旧调用方）
  void updateTelemetry({
    Offset velocity = Offset.zero,
    double tiltRadians = 0.0,
  }) {
    if (!_isDragging) return;
    final cleanVel = _sanitizeOffset(velocity);
    final cleanTilt = _sanitizeDouble(tiltRadians).clamp(-0.34, 0.34);

    // 若调用方仅提供旧版 tilt 而未提供 vx，自动由 tilt 反推等效水平速度以驱动完整动效
    final effectiveVel = cleanVel == Offset.zero && cleanTilt.abs() > 0.005
        ? Offset(cleanTilt / 0.017, 0.0)
        : cleanVel;

    // 检测快速左右折返甩动，累计眩晕能量
    if ((_prevVelocityX > 5.0 && effectiveVel.dx < -5.0) ||
        (_prevVelocityX < -5.0 && effectiveVel.dx > 5.0)) {
      final swingImpulse =
          ((_prevVelocityX - effectiveVel.dx).abs() / 24.0).clamp(0.18, 0.58);
      _shakeEnergy = (_shakeEnergy + swingImpulse).clamp(0.0, 1.6);
    }
    _prevVelocityX = effectiveVel.dx;
    _inputVelocity = effectiveVel;
    _inputTilt = cleanTilt;
    _telemetryQuietSec = 0.0;
  }

  /// 主人松手放下桌宠：保留当前摆角动量，注入 Q 弹落地压扁脉冲
  void endDrag() {
    if (!_isDragging) return;
    final releaseSpeed = _smoothedVelocity.distance;
    _isDragging = false;
    _settleElapsed = 0.0;
    _landedDizzy = _shakeEnergy >= 0.85;
    _inputVelocity = Offset.zero;
    _inputTilt = 0.0;

    // 根据释放瞬间的悬空与速度注入落地压扁回弹冲量
    final impactBoost = (releaseSpeed * 0.055).clamp(0.0, 1.3);
    _liftVel = math.min(_liftVel, -3.6 - impactBoost * 0.6);
    _squashVel = -4.2 - impactBoost;
    _frame = _buildFrame();
  }

  /// 强制重置至静止态（如切入传送门或隐藏窗口时避免残余动画）
  void reset() {
    _isDragging = false;
    _hasActiveSimulation = false;
    _dragElapsed = 0.0;
    _settleElapsed = 0.0;
    _inputVelocity = Offset.zero;
    _inputTilt = 0.0;
    _smoothedVelocity = Offset.zero;
    _prevVelocityX = 0.0;
    _telemetryQuietSec = 0.0;
    _lift = 0.0;
    _liftVel = 0.0;
    _angle = 0.0;
    _angleVel = 0.0;
    _lagX = 0.0;
    _lagY = 0.0;
    _lagVx = 0.0;
    _lagVy = 0.0;
    _squash = 0.0;
    _squashVel = 0.0;
    _shakeEnergy = 0.0;
    _landedDizzy = false;
    _frame = PetDragMotionFrame.rest;
  }

  /// 按时间步长 [dtSec] 推进物理积分，采用子步进保证高帧率与低帧率下均稳定不发散
  PetDragMotionFrame step(double dtSec) {
    if (!_hasActiveSimulation) return _frame;
    final clampedDt = dtSec.clamp(0.001, 0.06);
    final subSteps = math.max(1, (clampedDt / _maxSubStepSec).ceil());
    final h = clampedDt / subSteps;

    for (var i = 0; i < subSteps; i++) {
      _integrateSubStep(h);
    }

    if (!_isDragging && _isSettledAtRest()) {
      reset();
      return _frame;
    }

    _frame = _buildFrame();
    return _frame;
  }

  void _integrateSubStep(double h) {
    if (_isDragging) {
      _dragElapsed += h;
      _telemetryQuietSec += h;

      // 若短时间内无新遥测事件（例如鼠标按住停稳），自动平滑衰减速度至 0
      if (_telemetryQuietSec > 0.055) {
        final decay = math.exp(-h * 11.0);
        _inputVelocity = Offset(
          _inputVelocity.dx * decay,
          _inputVelocity.dy * decay,
        );
        _inputTilt *= decay;
      }
    } else {
      _settleElapsed += h;
    }

    // 1. 速度低通滤波，避免单帧鼠标采样尖刺
    final velBlend = 1.0 - math.exp(-h * (_isDragging ? 18.0 : 14.0));
    _smoothedVelocity = Offset(
      _smoothedVelocity.dx + (_inputVelocity.dx - _smoothedVelocity.dx) * velBlend,
      _smoothedVelocity.dy + (_inputVelocity.dy - _smoothedVelocity.dy) * velBlend,
    );
    if (_smoothedVelocity.distance < 0.08) {
      _smoothedVelocity = Offset.zero;
    }

    // 2. 悬空抬升弹簧（拎起轻盈跃升，松手干脆落位）
    final targetLift = _isDragging ? 1.0 : 0.0;
    final kLift = _isDragging ? 175.0 : 210.0;
    final dLift = _isDragging ? 15.5 : 17.0;
    _liftVel += ((targetLift - _lift) * kLift - _liftVel * dLift) * h;
    _lift = (_lift + _liftVel * h).clamp(-0.18, 1.32);

    // 3. 顶部锚定钟摆倾角弹簧（右拖下腹向左滞后摆动；静止悬空时叠加柔和浮力微晃）
    final double targetAngle;
    if (_isDragging) {
      final rawFromVel = (_smoothedVelocity.dx * 0.017).clamp(-0.34, 0.34);
      final baseTilt = rawFromVel.abs() > 0.004
          ? rawFromVel
          : _inputTilt.clamp(-0.32, 0.32);
      final idleSwayWeight = (1.0 - (_smoothedVelocity.distance / 8.0)).clamp(
        0.18,
        1.0,
      );
      final idleSway = math.sin(_dragElapsed * 4.6) * 0.046 * idleSwayWeight;
      targetAngle = (baseTilt + idleSway).clamp(-0.36, 0.36);
    } else {
      targetAngle = 0.0;
    }
    final kAngle = _isDragging ? 148.0 : 185.0;
    final dAngle = _isDragging ? 10.6 : 13.8;
    _angleVel += ((targetAngle - _angle) * kAngle - _angleVel * dAngle) * h;
    _angle = (_angle + _angleVel * h).clamp(-0.42, 0.42);

    // 4. 2D 拖拽惯性滞后位移（反方向柔和拖曳，增添瓷偶分量感）
    final targetLagX = _isDragging
        ? (-_smoothedVelocity.dx * 0.40).clamp(-10.5, 10.5)
        : 0.0;
    final targetLagY = _isDragging
        ? (-_smoothedVelocity.dy * 0.34).clamp(-9.0, 9.0)
        : 0.0;
    final kLag = _isDragging ? 140.0 : 195.0;
    final dLag = _isDragging ? 14.5 : 17.5;
    _lagVx += ((targetLagX - _lagX) * kLag - _lagVx * dLag) * h;
    _lagVy += ((targetLagY - _lagY) * kLag - _lagVy * dLag) * h;
    _lagX = (_lagX + _lagVx * h).clamp(-13.0, 13.0);
    _lagY = (_lagY + _lagVy * h).clamp(-11.0, 11.0);

    // 5. 陶瓷果冻拉伸/压扁弹簧（+ 拉长变窄，- 压扁变宽）
    final double targetSquash;
    if (_isDragging) {
      // 向上快提（vy < 0）重力拉长，向下快压（vy > 0）浮力微蓬，静止悬空轻柔提拉
      final verticalStretch = (-_smoothedVelocity.dy * 0.0044).clamp(
        -0.055,
        0.068,
      );
      final danglePulse = math.sin(_dragElapsed * 6.0) * 0.014;
      targetSquash = (0.068 + verticalStretch + danglePulse).clamp(-0.04, 0.14);
    } else {
      targetSquash = 0.0;
    }
    final kSquash = _isDragging ? 165.0 : 190.0;
    final dSquash = _isDragging ? 14.0 : 13.5;
    _squashVel += ((targetSquash - _squash) * kSquash - _squashVel * dSquash) * h;
    _squash = (_squash + _squashVel * h).clamp(-0.16, 0.18);

    // 6. 高速角动量也会缓慢积累眩晕能量，平缓拖动时自然消退
    if (_isDragging) {
      final angularEnergy = (_angleVel.abs() - 1.9).clamp(0.0, 3.0) * 0.24 * h;
      final highSpeedEnergy =
          (_smoothedVelocity.distance - 26.0).clamp(0.0, 40.0) * 0.012 * h;
      _shakeEnergy = (_shakeEnergy + angularEnergy + highSpeedEnergy).clamp(
        0.0,
        1.6,
      );
      _shakeEnergy *= math.exp(-h * 1.15);
    } else {
      _shakeEnergy *= math.exp(-h * 2.4);
    }
  }

  bool _isSettledAtRest() {
    final faceWindow = _landedDizzy
        ? _dizzyLandingFaceDurationSec
        : _landingFaceDurationSec;
    if (_settleElapsed < math.max(_landingRippleDurationSec, faceWindow)) {
      return false;
    }
    return _lift.abs() < 0.006 &&
        _liftVel.abs() < 0.02 &&
        _angle.abs() < 0.004 &&
        _angleVel.abs() < 0.02 &&
        _lagX.abs() < 0.08 &&
        _lagY.abs() < 0.08 &&
        _squash.abs() < 0.004 &&
        _squashVel.abs() < 0.02;
  }

  PetDragMotionFrame _buildFrame() {
    final speed = _smoothedVelocity.distance;
    final liftClamped = _lift.clamp(0.0, 1.3);

    // 悬空微浮 + 落地压扁贴地偏移
    final floatBob = _isDragging
        ? math.sin(_dragElapsed * 5.2) * 1.6 * liftClamped.clamp(0.0, 1.0)
        : 0.0;
    final landingSink = !_isDragging && _squash < 0 ? (-_squash) * 34.0 : 0.0;
    final offsetY = -10.5 * _lift + _lagY + floatBob + landingSink;

    // 体积守恒果冻形变：纵向拉长时横向轻微收窄，落地压扁时横向舒展
    final scaleY = (1.0 + _squash).clamp(0.84, 1.16);
    final scaleX = (1.0 - _squash * 0.78).clamp(0.87, 1.15);

    final pickupRipple =
        _isDragging && _dragElapsed < _pickupRippleDurationSec
            ? (_dragElapsed / _pickupRippleDurationSec).clamp(0.0, 1.0)
            : 0.0;
    final landingRipple =
        !_isDragging && _settleElapsed < _landingRippleDurationSec
            ? (_settleElapsed / _landingRippleDurationSec).clamp(0.0, 1.0)
            : 0.0;

    final windIntensity = _isDragging
        ? ((speed - 5.5) / 22.0).clamp(0.0, 1.0)
        : 0.0;
    final shakeNormalized = (_shakeEnergy / 1.0).clamp(0.0, 1.0);

    // 动态微表情分级：眩晕 > 迎风 > 悬空惊奇 / 落地轻笑
    final PetDragExpressionTier tier;
    if (_isDragging) {
      if (_shakeEnergy >= 0.85) {
        tier = PetDragExpressionTier.dizzy;
      } else if (speed >= 13.5 || _angle.abs() >= 0.21) {
        tier = PetDragExpressionTier.breezy;
      } else {
        tier = PetDragExpressionTier.lifted;
      }
    } else if (_landedDizzy && _settleElapsed < _dizzyLandingFaceDurationSec) {
      tier = PetDragExpressionTier.dizzy;
    } else if (_settleElapsed < _landingFaceDurationSec) {
      tier = PetDragExpressionTier.landed;
    } else {
      tier = PetDragExpressionTier.none;
    }

    // 拖拽期视线：被温和拎起时微微抬头看指针；高速拖行时望向行进方向
    Offset? lookOverride;
    if (_isDragging) {
      if (speed >= 3.5) {
        final nx = (_smoothedVelocity.dx / (speed + 8.0)).clamp(-1.0, 1.0);
        final ny = (_smoothedVelocity.dy / (speed + 8.0)).clamp(-1.0, 1.0);
        lookOverride = Offset(nx * 5.4, (ny * 3.4 - 1.1).clamp(-4.2, 3.8));
      } else {
        lookOverride = Offset((-_angle * 10.0).clamp(-3.2, 3.2), -2.6);
      }
    }

    // 脱离本体的底面悬空柔影：越拎高越轻巧柔和，落地压扁瞬间略微铺宽
    final shadowScale =
        (1.0 - liftClamped * 0.28 + (scaleX - 1.0) * 0.75).clamp(0.60, 1.14);
    final shadowOpacity = (1.0 - liftClamped * 0.46).clamp(0.36, 1.0);
    final shadowOffsetX = _lagX * 0.55 - _angle * 14.0;

    return PetDragMotionFrame(
      isActive: _hasActiveSimulation,
      isDragging: _isDragging,
      liftProgress: liftClamped,
      offsetX: _lagX,
      offsetY: offsetY,
      rotation: _angle,
      scaleX: scaleX,
      scaleY: scaleY,
      velocity: _smoothedVelocity,
      speed: speed,
      pickupRipple: pickupRipple,
      landingRipple: landingRipple,
      airWavePhase: _dragElapsed * 5.4,
      windIntensity: windIntensity,
      shakeIntensity: shakeNormalized,
      expressionTier: tier,
      lookOverride: lookOverride,
      shadowScale: shadowScale,
      shadowOpacity: shadowOpacity,
      shadowOffsetX: shadowOffsetX,
    );
  }

  static Offset _sanitizeOffset(Offset offset) {
    final dx = offset.dx.isFinite ? offset.dx.clamp(-80.0, 80.0) : 0.0;
    final dy = offset.dy.isFinite ? offset.dy.clamp(-80.0, 80.0) : 0.0;
    return Offset(dx, dy);
  }

  static double _sanitizeDouble(double value) => value.isFinite ? value : 0.0;
}

/// 方向 A 克制拖拽动效绘制器（仅使用暖琥珀 / 香槟金 / 暖石色，零杂乱贴纸感）
///
/// 覆盖：拎起脚底暖琥珀细环、悬空轻盈气流弧、高速拖行风痕与窑尘尾迹、剧烈甩动眩晕微弧、落地 Q 弹缓冲环。
class PetDragMotionFxPainter extends CustomPainter {
  const PetDragMotionFxPainter({
    required this.frame,
    required this.isDarkCanvas,
  });

  final PetDragMotionFrame frame;
  final bool isDarkCanvas;

  @override
  void paint(Canvas canvas, Size size) {
    if (!frame.isActive) return;

    final unit = size.width / 220.0;
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final footY = size.height * 0.80;
    final stoneColor = isDarkCanvas
        ? const Color(0xFFE7DFD4)
        : DirectionATokens.mutedStone;

    // 1. 拎起瞬间：脚底柔和荡开一圈暖琥珀起升环 + 4 粒轻飘窑尘
    if (frame.pickupRipple > 0.001 && frame.pickupRipple < 1.0) {
      final p = frame.pickupRipple;
      final eased = Curves.easeOutCubic.transform(p);
      final fade = (1.0 - p).clamp(0.0, 1.0);
      final ringRect = Rect.fromCenter(
        center: Offset(center.dx, footY),
        width: (54.0 + eased * 66.0) * unit,
        height: (14.0 + eased * 18.0) * unit,
      );
      canvas.drawOval(
        ringRect,
        Paint()
          ..color = DirectionATokens.warmAmber.withValues(alpha: fade * 0.48)
          ..style = PaintingStyle.stroke
          ..strokeWidth = (1.8 * (1.0 - p * 0.35)) * unit,
      );
      for (var i = 0; i < 4; i++) {
        final side = (i - 1.5) * 20.0 * unit;
        final pos = Offset(
          center.dx + side * (0.7 + eased * 0.65),
          footY - (6.0 + eased * 28.0 + (i.isEven ? 4.0 : 0.0)) * unit,
        );
        canvas.drawCircle(
          pos,
          (2.2 * (1.0 - p * 0.45)) * unit,
          Paint()
            ..color = (i.isEven
                    ? DirectionATokens.warmAmber
                    : const Color(0xFFF3C38E))
                .withValues(alpha: fade * 0.78),
        );
      }
    }

    // 2. 悬空期：脚下两道极细托浮风纹，传达轻盈离地感
    if (frame.isDragging && frame.liftProgress > 0.30) {
      final liftAlpha = ((frame.liftProgress - 0.30) / 0.70).clamp(0.0, 1.0);
      final pulse = 0.65 + 0.35 * math.sin(frame.airWavePhase);
      final arcPaint = Paint()
        ..color = DirectionATokens.warmAmber.withValues(
          alpha: liftAlpha * pulse * 0.34,
        )
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.45 * unit
        ..strokeCap = StrokeCap.round;

      for (var i = 0; i < 2; i++) {
        final w =
            (40.0 + i * 18.0 + math.sin(frame.airWavePhase + i * 1.4) * 5.0) *
            unit;
        final y = footY - (4.0 - i * 8.5) * unit;
        canvas.drawArc(
          Rect.fromCenter(
            center: Offset(center.dx + frame.shadowOffsetX * 0.5, y),
            width: w,
            height: 11.0 * unit,
          ),
          0.22,
          math.pi - 0.44,
          false,
          arcPaint,
        );
      }
    }

    // 3. 高速拖行：反速度方向 3 道克制流线风痕 + 暖琥珀微尘拖尾
    if (frame.windIntensity > 0.08 && frame.speed > 1.0) {
      final w = frame.windIntensity;
      final dir = Offset(
        -frame.velocity.dx / frame.speed,
        -frame.velocity.dy / frame.speed,
      );
      final perp = Offset(-dir.dy, dir.dx);
      final bodyCenter = Offset(
        center.dx + frame.offsetX,
        center.dy + frame.offsetY,
      );

      for (var i = -1; i <= 1; i++) {
        final lateral = i * 24.0 * unit;
        final startDist = (44.0 + (i == 0 ? 6.0 : 0.0)) * unit;
        final streakLen = (22.0 + w * 32.0 - i.abs() * 6.0) * unit;
        final start =
            bodyCenter + perp * lateral + dir * startDist;
        final end = start + dir * streakLen;
        final streakColor = i == 0
            ? DirectionATokens.warmAmber
            : (isDarkCanvas ? const Color(0xFFF3C38E) : stoneColor);
        final streakPaint = Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              streakColor.withValues(alpha: w * (i == 0 ? 0.58 : 0.40)),
              streakColor.withValues(alpha: 0.0),
            ],
          ).createShader(Rect.fromPoints(start, end).inflate(2.0))
          ..strokeWidth = (i == 0 ? 2.0 : 1.45) * unit
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(start, end, streakPaint);
      }

      // 沿尾流飘散的 3 颗极细暖金微尘
      for (var i = 0; i < 3; i++) {
        final phase = (frame.airWavePhase * 0.35 + i * 0.33) % 1.0;
        final dist = (46.0 + phase * 38.0) * unit;
        final spread = (i - 1) * 16.0 * unit * (0.6 + phase * 0.5);
        final pos = bodyCenter + dir * dist + perp * spread;
        final dotAlpha = math.sin(phase * math.pi).clamp(0.0, 1.0) * w * 0.82;
        canvas.drawCircle(
          pos,
          (2.4 - phase * 1.1).clamp(0.9, 2.5) * unit,
          Paint()
            ..color = (i.isEven
                    ? DirectionATokens.warmAmber
                    : const Color(0xFFF3C38E))
                .withValues(alpha: dotAlpha),
        );
      }
    }

    // 4. 剧烈左右晃动：头顶克制香槟金晕眩细环与双游动微珠
    if (frame.shakeIntensity > 0.65) {
      final dizzyAlpha =
          ((frame.shakeIntensity - 0.65) / 0.35).clamp(0.0, 1.0);
      final crownCenter = Offset(
        center.dx + frame.offsetX * 0.7,
        size.height * 0.16 + frame.offsetY * 0.6,
      );
      final haloRect = Rect.fromCenter(
        center: crownCenter,
        width: 58.0 * unit,
        height: 15.0 * unit,
      );
      canvas.drawArc(
        haloRect,
        frame.airWavePhase * 1.2,
        math.pi * 1.25,
        false,
        Paint()
          ..color = const Color(0xFFF3C38E).withValues(alpha: dizzyAlpha * 0.72)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5 * unit
          ..strokeCap = StrokeCap.round,
      );
      for (var i = 0; i < 2; i++) {
        final theta = frame.airWavePhase * 1.5 + i * math.pi;
        final beadPos = Offset(
          crownCenter.dx + math.cos(theta) * 29.0 * unit,
          crownCenter.dy + math.sin(theta) * 7.5 * unit,
        );
        canvas.drawCircle(
          beadPos,
          2.4 * unit,
          Paint()
            ..color = DirectionATokens.warmAmber.withValues(
              alpha: dizzyAlpha * 0.88,
            ),
        );
      }
    }

    // 5. 松手落地瞬间：脚底双层 Q 弹缓冲环 + 4 粒贴地散开暖尘
    if (frame.landingRipple > 0.001 && frame.landingRipple < 1.0) {
      final p = frame.landingRipple;
      final eased = Curves.easeOutCubic.transform(p);
      final fade = (1.0 - p).clamp(0.0, 1.0);
      final innerRect = Rect.fromCenter(
        center: Offset(center.dx, footY + 2.0 * unit),
        width: (64.0 + eased * 78.0) * unit,
        height: (15.0 + eased * 18.0) * unit,
      );
      canvas.drawOval(
        innerRect,
        Paint()
          ..color = DirectionATokens.warmAmber.withValues(alpha: fade * 0.50)
          ..style = PaintingStyle.stroke
          ..strokeWidth = (1.85 * (1.0 - p * 0.4)) * unit,
      );
      if (p > 0.12) {
        final p2 = ((p - 0.12) / 0.88).clamp(0.0, 1.0);
        final eased2 = Curves.easeOutCubic.transform(p2);
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(center.dx, footY + 2.0 * unit),
            width: (52.0 + eased2 * 96.0) * unit,
            height: (12.0 + eased2 * 22.0) * unit,
          ),
          Paint()
            ..color = stoneColor.withValues(alpha: (1.0 - p2) * 0.30)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2 * unit,
        );
      }
      for (var i = 0; i < 4; i++) {
        final dirSign = i < 2 ? -1.0 : 1.0;
        final lane = (i % 2 == 0) ? 1.0 : 0.62;
        final px = center.dx + dirSign * (28.0 + eased * 44.0 * lane) * unit;
        final py =
            footY +
            2.0 * unit -
            math.sin(p * math.pi) * (8.0 + lane * 4.0) * unit;
        canvas.drawCircle(
          Offset(px, py),
          (2.3 * (1.0 - p * 0.5)) * unit,
          Paint()
            ..color = (i.isEven
                    ? DirectionATokens.warmAmber
                    : const Color(0xFFF3C38E))
                .withValues(alpha: fade * 0.76),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant PetDragMotionFxPainter oldDelegate) =>
      oldDelegate.frame != frame || oldDelegate.isDarkCanvas != isDarkCanvas;
}

/// 客厅原地拖动轻抚时的暖琥珀柔和丝带轨迹（极克制透明流光，松手柔和消散）
class PetLocalPanTrailPainter extends CustomPainter {
  const PetLocalPanTrailPainter({
    required this.points,
    required this.opacity,
    required this.isDarkCanvas,
  });

  final List<Offset> points;
  final double opacity;
  final bool isDarkCanvas;

  @override
  void paint(Canvas canvas, Size size) {
    if (opacity <= 0.01 || points.length < 2) return;

    for (var i = 1; i < points.length; i++) {
      final t = i / (points.length - 1);
      final segAlpha = (t * t * opacity * 0.42).clamp(0.0, 0.52);
      final stroke = (1.6 + t * 4.2).clamp(1.2, 6.0);
      canvas.drawLine(
        points[i - 1],
        points[i],
        Paint()
          ..color = (isDarkCanvas
                  ? const Color(0xFFF7CE9B)
                  : DirectionATokens.warmAmber)
              .withValues(alpha: segAlpha)
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round,
      );
    }

    final tip = points.last;
    canvas.drawCircle(
      tip,
      5.2,
      Paint()
        ..color = const Color(0xFFF3C38E).withValues(alpha: opacity * 0.36),
    );
    canvas.drawCircle(
      tip,
      2.3,
      Paint()
        ..color = DirectionATokens.warmAmber.withValues(alpha: opacity * 0.72),
    );
  }

  @override
  bool shouldRepaint(covariant PetLocalPanTrailPainter oldDelegate) =>
      oldDelegate.opacity != opacity ||
      oldDelegate.isDarkCanvas != isDarkCanvas ||
      oldDelegate.points != points;
}
