import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/direction_a_theme.dart';
import 'pet_ceramic_painter.dart';

/// 桌宠传送门瞬移的阶段状态
enum DesktopPetTeleportPhase {
  idle,
  departing,
  transit,
  arriving,
}

/// 桌宠传送门当前帧的状态快照（由上层 AnimationController 驱动）
class DesktopPetTeleportState {
  const DesktopPetTeleportState({
    this.phase = DesktopPetTeleportPhase.idle,
    this.progress = 0.0,
    this.portalSide = 1.0,
    this.targetAnchor,
  });

  static const idle = DesktopPetTeleportState();

  /// 当前阶段：空闲 / 原位开门进入 / 窗口瞬间迁移 / 新位开门跃出
  final DesktopPetTeleportPhase phase;

  /// 当前阶段归一化进度（0.0 ~ 1.0）
  final double progress;

  /// 传送门位于宠物中心的哪一侧：+1.0 表示右侧前方，-1.0 表示左侧前方
  final double portalSide;

  /// 本次瞬移的目标屏幕锚点标识
  final String? targetAnchor;

  bool get isActive => phase != DesktopPetTeleportPhase.idle;
}

/// 传送门单帧解算后的几何与运动学参数（100% 纯函数可单测）
class TeleportPortalFrame {
  const TeleportPortalFrame({
    required this.portalVisible,
    required this.portalSide,
    required this.portalOpenX,
    required this.portalOpenY,
    required this.portalGlow,
    required this.vortexPhase,
    required this.rippleProgress,
    required this.sparkProgress,
    required this.petOffset,
    required this.petScaleX,
    required this.petScaleY,
    required this.petRotation,
    required this.petOpacity,
    required this.clipActive,
    required this.lookOverride,
    required this.faceOverride,
  });

  static const rest = TeleportPortalFrame(
    portalVisible: false,
    portalSide: 1.0,
    portalOpenX: 0.0,
    portalOpenY: 0.0,
    portalGlow: 0.0,
    vortexPhase: 0.0,
    rippleProgress: 0.0,
    sparkProgress: 0.0,
    petOffset: Offset.zero,
    petScaleX: 1.0,
    petScaleY: 1.0,
    petRotation: 0.0,
    petOpacity: 1.0,
    clipActive: false,
    lookOverride: null,
    faceOverride: null,
  );

  final bool portalVisible;

  /// +1.0 右侧门 / -1.0 左侧门
  final double portalSide;

  /// 门洞横向张开系数（0.0 ~ 1.0+，带轻弹性过冲）
  final double portalOpenX;

  /// 门洞纵向张开系数（0.0 ~ 1.0+，先竖向裂开再横向撑起）
  final double portalOpenY;

  /// 暖琥珀光晕与地面反光强度（0.0 ~ 1.0）
  final double portalGlow;

  /// 门内涡旋流丝旋转角（弧度）
  final double vortexPhase;

  /// 宠物穿门瞬间触发的门面涟漪进度（0.0 表示无涟漪，0~1 扩散消散）
  final double rippleProgress;

  /// 传送门开合 / 穿门微尘粒子进度（0.0 ~ 1.0）
  final double sparkProgress;

  /// 宠物相对舞台中心的位移（逻辑像素）
  final Offset petOffset;

  /// 宠物横向缩放（含起跳/落地 Q 弹挤压与入洞微缩）
  final double petScaleX;

  /// 宠物纵向缩放
  final double petScaleY;

  /// 宠物前倾/落地旋转角（弧度）
  final double petRotation;

  /// 宠物整体不透明度（0.0 ~ 1.0）
  final double petOpacity;

  /// 是否启用椭圆门缝 3D 遮挡裁切
  final bool clipActive;

  /// 传送过程中强制锁定的视线偏移（开门时注视面前的传送门）
  final Offset? lookOverride;

  /// 传送过程中同步的表情覆盖
  final PetFaceOverride? faceOverride;
}

/// 纯函数传送门方向与帧时序解算器（与 Flutter Widget 树解耦，便于单元测试全覆盖）
abstract final class TeleportPortalTimeline {
  /// 出发演出总时长（裂隙开启 → 宠物瞩目蓄力 → 纵身跃入 → 门闭合）
  static const Duration departDuration = Duration(milliseconds: 960);

  /// 抵达演出总时长（出口门裂开 → 宠物跃出落地 → 门柔和闭合）
  static const Duration arriveDuration = Duration(milliseconds: 900);

  /// 根据起点与目标点位置决定出发传送门的方位（+1.0 右侧 / -1.0 左侧）
  static double resolveDepartSide({
    required String anchor,
    Offset? currentOrigin,
    Offset? targetOrigin,
  }) {
    if (currentOrigin != null && targetOrigin != null) {
      final dx = targetOrigin.dx - currentOrigin.dx;
      if (dx.abs() >= 12.0) {
        return dx >= 0 ? 1.0 : -1.0;
      }
    }
    return switch (anchor) {
      'top_left' || 'bottom_left' => -1.0,
      _ => 1.0,
    };
  }

  /// 计算传送门中心距宠物中心的水平距离及椭圆尺寸（三档体型自适应，零边缘裁切）
  static ({double offsetX, double radiusX, double radiusY}) computeGeometry({
    required Size canvasSize,
    required double petSize,
  }) {
    final radiusX = (petSize * 0.175).clamp(20.0, 36.0);
    final radiusY = (petSize * 0.455).clamp(54.0, 92.0);
    final maxOffsetX = math.max(
      petSize * 0.28,
      canvasSize.width * 0.5 - radiusX - 18.0,
    );
    final desiredOffsetX = petSize * 0.41;
    return (
      offsetX: math.min(desiredOffsetX, maxOffsetX),
      radiusX: radiusX,
      radiusY: radiusY,
    );
  }

  /// 将阶段状态与进度解算为当前帧完整渲染参数
  static TeleportPortalFrame evaluate({
    required DesktopPetTeleportState state,
    required double petSize,
    required double portalOffsetX,
    required double portalRadiusX,
  }) {
    final side = state.portalSide >= 0 ? 1.0 : -1.0;
    final t = state.progress.clamp(0.0, 1.0);

    return switch (state.phase) {
      DesktopPetTeleportPhase.idle => TeleportPortalFrame.rest,
      DesktopPetTeleportPhase.transit => TeleportPortalFrame(
        portalVisible: false,
        portalSide: side,
        portalOpenX: 0.0,
        portalOpenY: 0.0,
        portalGlow: 0.0,
        vortexPhase: 0.0,
        rippleProgress: 0.0,
        sparkProgress: 0.0,
        petOffset: Offset.zero,
        petScaleX: 0.6,
        petScaleY: 0.6,
        petRotation: 0.0,
        petOpacity: 0.0,
        clipActive: false,
        lookOverride: null,
        faceOverride: null,
      ),
      DesktopPetTeleportPhase.departing => _evaluateDeparting(
        t: t,
        side: side,
        petSize: petSize,
        portalOffsetX: portalOffsetX,
        portalRadiusX: portalRadiusX,
      ),
      DesktopPetTeleportPhase.arriving => _evaluateArriving(
        t: t,
        side: side,
        petSize: petSize,
        portalOffsetX: portalOffsetX,
        portalRadiusX: portalRadiusX,
      ),
    };
  }

  static TeleportPortalFrame _evaluateDeparting({
    required double t,
    required double side,
    required double petSize,
    required double portalOffsetX,
    required double portalRadiusX,
  }) {
    // 门完全跨越距离：宠物中心必须越过门外侧弧线外加半个身宽，才算彻底没入门内
    final disappearTravel = portalOffsetX + portalRadiusX + petSize * 0.36;

    // 1. 传送门开合曲线：0~0.28 先裂竖缝再弹性撑开，0.28~0.76 稳定呼吸，0.76~1.00 急收闭合
    final double openY;
    final double openX;
    final double glow;
    if (t < 0.28) {
      final p = (t / 0.28).clamp(0.0, 1.0);
      openY = Curves.easeOutBack.transform(p).clamp(0.0, 1.08);
      final px = ((p - 0.14) / 0.86).clamp(0.0, 1.0);
      openX = Curves.easeOutCubic.transform(px);
      glow = Curves.easeOut.transform(p);
    } else if (t < 0.76) {
      final breath = math.sin((t - 0.28) / 0.48 * math.pi * 2.0) * 0.035;
      openY = 1.0 + breath;
      openX = 1.0 + breath * 1.15;
      glow = 1.0;
    } else {
      final p = ((t - 0.76) / 0.24).clamp(0.0, 1.0);
      final ease = Curves.easeInCubic.transform(p);
      // 先收宽度变成竖直金缝，再纵向合拢消散
      openX = (1.0 - Curves.easeInQuad.transform((p * 1.25).clamp(0.0, 1.0)))
          .clamp(0.0, 1.0);
      openY = (1.0 - ease).clamp(0.0, 1.0);
      glow = (1.0 - p).clamp(0.0, 1.0);
    }

    // 2. 宠物动作曲线：0~0.28 注视传送门并后撤微蹲蓄力；0.28~0.76 欢快跃入门洞被门框弧线吞没；0.76~1.0 已隐身
    double dx = 0.0;
    double dy = 0.0;
    double sx = 1.0;
    double sy = 1.0;
    double rot = 0.0;
    double opacity = 1.0;
    bool clipActive = false;
    PetFaceOverride? face = PetFaceOverride.sparkle;
    Offset? look = Offset(side * 6.0, -0.8);

    if (t < 0.28) {
      final p = (t / 0.28).clamp(0.0, 1.0);
      // 柔和的蓄力波峰（Anticipation）：在 p=0.65 处轻微后撤蹲伏准备起跳
      final crouch = math.sin(p * math.pi);
      dx = -side * 6.5 * crouch;
      dy = 5.0 * crouch;
      sx = 1.0 + 0.08 * crouch;
      sy = 1.0 - 0.09 * crouch;
      rot = -side * 0.09 * crouch;
      face = p < 0.55 ? PetFaceOverride.sparkle : PetFaceOverride.wow;
    } else if (t < 0.76) {
      final u = ((t - 0.28) / 0.48).clamp(0.0, 1.0);
      final travel = Curves.easeInOutCubic.transform(u);
      dx = side * disappearTravel * travel;
      // 轻盈小跃弧线：前半程跃起扑向门心，后半程顺着门心平稳钻入
      dy = -math.sin(u * math.pi) * (petSize * 0.16);
      // 空间拉伸后顺着门心引力略微收缩
      final stretch = math.sin(u * math.pi);
      final shrink = u > 0.45
          ? 1.0 - 0.36 * Curves.easeInQuad.transform((u - 0.45) / 0.55)
          : 1.0;
      sx = (1.0 + 0.09 * stretch) * shrink;
      sy = (1.0 - 0.06 * stretch) * shrink;
      rot = side * (0.14 * stretch + 0.14 * u);
      clipActive = true;
      // 最后 15% 彻底淡出兜底，防止残影
      opacity = u > 0.84 ? (1.0 - (u - 0.84) / 0.16).clamp(0.0, 1.0) : 1.0;
      face = u < 0.5 ? PetFaceOverride.wow : PetFaceOverride.happySquint;
      look = Offset(side * 6.5, -1.2);
    } else {
      dx = side * disappearTravel;
      opacity = 0.0;
      clipActive = true;
      face = null;
      look = null;
    }

    // 3. 宠物接触门洞时激起的暖琥珀涟漪与火花
    final rippleProgress = t >= 0.42 && t <= 0.86
        ? ((t - 0.42) / 0.44).clamp(0.0, 1.0)
        : 0.0;

    return TeleportPortalFrame(
      portalVisible: openY > 0.01 && glow > 0.01,
      portalSide: side,
      portalOpenX: openX,
      portalOpenY: openY,
      portalGlow: glow,
      vortexPhase: t * math.pi * 3.8,
      rippleProgress: rippleProgress,
      sparkProgress: t,
      petOffset: Offset(dx, dy),
      petScaleX: sx,
      petScaleY: sy,
      petRotation: rot,
      petOpacity: opacity,
      clipActive: clipActive,
      lookOverride: look,
      faceOverride: face,
    );
  }

  static TeleportPortalFrame _evaluateArriving({
    required double t,
    required double side,
    required double petSize,
    required double portalOffsetX,
    required double portalRadiusX,
  }) {
    // 宠物出发时隐身在出口门后侧（side 方向为门所在侧，故跃出方向为 -side 指向中心 0）
    final startDistance = portalOffsetX + portalRadiusX + petSize * 0.34;
    final exitDir = -side;

    // 1. 出口门开合：0~0.24 迅速裂开，0.24~0.68 敞开迎接，0.68~1.00 柔光收拢
    final double openY;
    final double openX;
    final double glow;
    if (t < 0.24) {
      final p = (t / 0.24).clamp(0.0, 1.0);
      openY = Curves.easeOutBack.transform(p).clamp(0.0, 1.08);
      final px = ((p - 0.12) / 0.88).clamp(0.0, 1.0);
      openX = Curves.easeOutCubic.transform(px);
      glow = Curves.easeOut.transform(p);
    } else if (t < 0.68) {
      final breath = math.sin((t - 0.24) / 0.44 * math.pi * 1.5) * 0.03;
      openY = 1.0 + breath;
      openX = 1.0 + breath * 1.1;
      glow = 1.0;
    } else {
      final p = ((t - 0.68) / 0.32).clamp(0.0, 1.0);
      openX = (1.0 - Curves.easeInQuad.transform((p * 1.25).clamp(0.0, 1.0)))
          .clamp(0.0, 1.0);
      openY = (1.0 - Curves.easeInCubic.transform(p)).clamp(0.0, 1.0);
      glow = (1.0 - p).clamp(0.0, 1.0);
    }

    // 2. 宠物跃出与 Q 弹落地：0~0.20 藏身门后，0.20~0.64 跃向中心，0.64~0.88 落地缓冲回弹
    double dx = side * startDistance;
    double dy = 0.0;
    double sx = 0.68;
    double sy = 0.68;
    double rot = exitDir * 0.18;
    double opacity = 0.0;
    bool clipActive = true;
    PetFaceOverride? face = PetFaceOverride.sparkle;
    Offset? look = Offset(exitDir * 5.2, 0.0);

    if (t < 0.20) {
      opacity = 0.0;
      clipActive = true;
    } else if (t < 0.64) {
      final u = ((t - 0.20) / 0.44).clamp(0.0, 1.0);
      final ease = Curves.easeOutCubic.transform(u);
      dx = side * startDistance * (1.0 - ease);
      dy = -math.sin(u * math.pi) * (petSize * 0.19);
      final grow = 0.66 + 0.34 * Curves.easeOutBack.transform(u).clamp(0.0, 1.04);
      final stretch = math.sin(u * math.pi);
      sx = grow * (1.0 - 0.05 * stretch);
      sy = grow * (1.0 + 0.07 * stretch);
      rot = exitDir * (0.20 * (1.0 - ease));
      opacity = (u / 0.14).clamp(0.0, 1.0);
      clipActive = u < 0.85;
      face = u < 0.55 ? PetFaceOverride.wow : PetFaceOverride.happySquint;
      look = Offset(exitDir * 4.5 * (1.0 - ease), -0.6);
    } else {
      // 稳稳落地后的果冻缓冲回弹（Squash & Settle）
      final settle = ((t - 0.64) / 0.36).clamp(0.0, 1.0);
      final bounce = settle >= 0.999
          ? 0.0
          : math.sin(settle * math.pi) * (1.0 - settle * 0.65);
      dx = 0.0;
      dy = 5.5 * bounce;
      sx = 1.0 + 0.11 * bounce;
      sy = 1.0 - 0.11 * bounce;
      rot = -exitDir * 0.04 * bounce;
      opacity = 1.0;
      clipActive = false;
      face = settle < 0.78 ? PetFaceOverride.happySquint : null;
      look = null;
    }

    final rippleProgress = t >= 0.22 && t <= 0.68
        ? ((t - 0.22) / 0.46).clamp(0.0, 1.0)
        : 0.0;

    return TeleportPortalFrame(
      portalVisible: openY > 0.01 && glow > 0.01,
      portalSide: side,
      portalOpenX: openX,
      portalOpenY: openY,
      portalGlow: glow,
      vortexPhase: t * math.pi * 3.6 + 1.2,
      rippleProgress: rippleProgress,
      sparkProgress: t,
      petOffset: Offset(dx, dy),
      petScaleX: sx,
      petScaleY: sy,
      petRotation: rot,
      petOpacity: opacity,
      clipActive: clipActive,
      lookOverride: look,
      faceOverride: face,
    );
  }
}

/// 传送门宠物子组件构建器（将当前帧视线与表情覆盖透传给 PetStageView，避免重复解算）
typedef TeleportPetChildBuilder = Widget Function(
  BuildContext context,
  TeleportPortalFrame frame,
);

/// 方向 A「窑光裂隙传送门」三明治合成舞台：
/// 底层（地面暖光 + 深曜石涡旋内核 + 后缘半弧）
/// → 中层（按椭圆门缝弧线精准裁切的宠物本体）
/// → 顶层（前缘暖琥珀亮环 + 穿门涟漪与流金微尘）
class PetTeleportPortalStage extends StatelessWidget {
  const PetTeleportPortalStage({
    super.key,
    required this.canvasSize,
    required this.petRect,
    required this.teleportState,
    required this.petBuilder,
  });

  final Size canvasSize;
  final Rect petRect;
  final DesktopPetTeleportState teleportState;
  final TeleportPetChildBuilder petBuilder;

  @override
  Widget build(BuildContext context) {
    final geom = TeleportPortalTimeline.computeGeometry(
      canvasSize: canvasSize,
      petSize: petRect.width,
    );
    final frame = TeleportPortalTimeline.evaluate(
      state: teleportState,
      petSize: petRect.width,
      portalOffsetX: geom.offsetX,
      portalRadiusX: geom.radiusX,
    );

    // 传送门中心（位于宠物前方侧面，脚底与宠物站立基线协调对齐）
    final portalCenter = Offset(
      petRect.center.dx + frame.portalSide * geom.offsetX,
      petRect.center.dy + petRect.height * 0.02,
    );
    final activeRx = geom.radiusX * frame.portalOpenX;
    final activeRy = geom.radiusY * frame.portalOpenY;

    // 固定 Widget 树层级，确保 idle / departing / arriving 切换期间
    // PetStageView 的 State 与呼吸/纹理缓存始终保活，零重建闪烁。
    final clippedPetLayer = Positioned.fill(
      child: ClipPath(
        key: const ValueKey('pet_teleport_portal_clip'),
        clipBehavior: frame.clipActive ? Clip.antiAlias : Clip.none,
        clipper: frame.clipActive
            ? _PortalEntranceClipper(
                portalCenter: portalCenter,
                radiusX: math.max(1.0, activeRx),
                radiusY: math.max(1.0, activeRy),
                portalSide: frame.portalSide,
              )
            : null,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: petRect.left,
              top: petRect.top,
              width: petRect.width,
              height: petRect.height,
              child: Opacity(
                opacity: frame.petOpacity.clamp(0.0, 1.0),
                child: Transform.translate(
                  offset: frame.petOffset,
                  child: Transform.rotate(
                    angle: frame.petRotation,
                    child: Transform(
                      alignment: Alignment.center,
                      transform: Matrix4.diagonal3Values(
                        frame.petScaleX,
                        frame.petScaleY,
                        1.0,
                      ),
                      child: petBuilder(context, frame),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    return Stack(
      key: const ValueKey('pet_teleport_portal_stage'),
      clipBehavior: Clip.none,
      children: [
        // 1. 底层：传送门深邃涡旋内核、地面倒影与远侧半环（位于宠物身后）
        if (frame.portalVisible)
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                key: const ValueKey('pet_teleport_portal_back'),
                painter: _PortalBackPainter(
                  center: portalCenter,
                  radiusX: activeRx,
                  radiusY: activeRy,
                  frame: frame,
                ),
              ),
            ),
          ),

        // 2. 中层：宠物本体（穿门瞬间沿椭圆前缘门框弧线被精准遮挡裁切）
        clippedPetLayer,

        // 3. 顶层：面向镜头侧的前缘暖琥珀发光门框、穿门涟漪与飞散金粉微尘
        if (frame.portalVisible)
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                key: const ValueKey('pet_teleport_portal_front'),
                painter: _PortalFrontRimPainter(
                  center: portalCenter,
                  radiusX: activeRx,
                  radiusY: activeRy,
                  frame: frame,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 精准椭圆门缝裁剪器：
/// - 当门在右侧（portalSide > 0）时，保留「门中心左侧全画布 + 门洞右半椭圆」，
///   使宠物向右穿出右半弧线后平滑没入门内，并与顶层右半弧发光门框严丝合缝。
/// - 当门在左侧（portalSide < 0）时对称镜像。
class _PortalEntranceClipper extends CustomClipper<Path> {
  const _PortalEntranceClipper({
    required this.portalCenter,
    required this.radiusX,
    required this.radiusY,
    required this.portalSide,
  });

  final Offset portalCenter;
  final double radiusX;
  final double radiusY;
  final double portalSide;

  @override
  Path getClip(Size size) {
    final pad = 160.0;
    final ovalRect = Rect.fromCenter(
      center: portalCenter,
      width: radiusX * 2.0,
      height: radiusY * 2.0,
    );
    final path = Path();
    if (portalSide >= 0) {
      // 门在右侧：保留门中心以左的全部区域 + 椭圆右半弧内部
      path.moveTo(-pad, -pad);
      path.lineTo(portalCenter.dx, -pad);
      path.lineTo(portalCenter.dx, portalCenter.dy - radiusY);
      path.arcTo(ovalRect, -math.pi / 2, math.pi, false);
      path.lineTo(portalCenter.dx, size.height + pad);
      path.lineTo(-pad, size.height + pad);
      path.close();
    } else {
      // 门在左侧：保留门中心以右的全部区域 + 椭圆左半弧内部
      path.moveTo(size.width + pad, -pad);
      path.lineTo(portalCenter.dx, -pad);
      path.lineTo(portalCenter.dx, portalCenter.dy - radiusY);
      path.arcTo(ovalRect, -math.pi / 2, -math.pi, false);
      path.lineTo(portalCenter.dx, size.height + pad);
      path.lineTo(size.width + pad, size.height + pad);
      path.close();
    }
    return path;
  }

  @override
  bool shouldReclip(covariant _PortalEntranceClipper oldClipper) {
    return oldClipper.portalCenter != portalCenter ||
        oldClipper.radiusX != radiusX ||
        oldClipper.radiusY != radiusY ||
        oldClipper.portalSide != portalSide;
  }
}

/// 传送门底层绘制：地面暖琥珀投射光斑、外圈柔晕、深曜石涡旋空间与后缘光丝
class _PortalBackPainter extends CustomPainter {
  const _PortalBackPainter({
    required this.center,
    required this.radiusX,
    required this.radiusY,
    required this.frame,
  });

  final Offset center;
  final double radiusX;
  final double radiusY;
  final TeleportPortalFrame frame;

  @override
  void paint(Canvas canvas, Size size) {
    final glow = frame.portalGlow.clamp(0.0, 1.0);
    if (glow <= 0.01 || radiusY <= 1.0) return;

    // 1. 地面投射的温润暖琥珀倒影（强化“传送门立在宠物面前的地面上”的空间感）
    final groundCenter = Offset(center.dx, center.dy + radiusY + 7.0);
    final groundRect = Rect.fromCenter(
      center: groundCenter,
      width: math.max(18.0, radiusX * 2.55),
      height: 14.0,
    );
    canvas.drawOval(
      groundRect,
      Paint()
        ..shader = RadialGradient(
          colors: [
            DirectionATokens.warmAmber.withValues(alpha: 0.34 * glow),
            const Color(0xFFF3C38E).withValues(alpha: 0.14 * glow),
            Colors.transparent,
          ],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(groundRect),
    );

    // 2. 外层空气感暖琥珀柔光晕（无硬边，在浅色/深色桌面上皆自然通透）
    final auraRect = Rect.fromCenter(
      center: center,
      width: math.max(14.0, radiusX * 2.0 + 30.0),
      height: radiusY * 2.0 + 28.0,
    );
    canvas.drawOval(
      auraRect,
      Paint()
        ..shader = RadialGradient(
          colors: [
            DirectionATokens.warmAmber.withValues(alpha: 0.32 * glow),
            const Color(0xFFF7CE9B).withValues(alpha: 0.12 * glow),
            Colors.transparent,
          ],
          stops: const [0.25, 0.68, 1.0],
        ).createShader(auraRect),
    );

    // 初始极细光缝态：横向宽度还很小时，先画出温润璀璨的竖向裂隙光束
    if (radiusX < 2.2) {
      final slitPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.transparent,
            DirectionATokens.warmAmber.withValues(alpha: 0.9 * glow),
            const Color(0xFFFFF8EC).withValues(alpha: 0.96 * glow),
            DirectionATokens.warmAmber.withValues(alpha: 0.9 * glow),
            Colors.transparent,
          ],
          stops: const [0.0, 0.2, 0.5, 0.8, 1.0],
        ).createShader(
          Rect.fromCenter(center: center, width: 6, height: radiusY * 2),
        )
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(
        Offset(center.dx, center.dy - radiusY),
        Offset(center.dx, center.dy + radiusY),
        slitPaint,
      );
      return;
    }

    final portalRect = Rect.fromCenter(
      center: center,
      width: radiusX * 2.0,
      height: radiusY * 2.0,
    );

    // 3. 深邃曜石窑夜内核（暗部居中 + 边缘暖琥珀内反射）
    final coreShader = RadialGradient(
      center: Alignment(frame.portalSide * -0.15, -0.08),
      radius: 0.95,
      colors: [
        const Color(0xFF151311).withValues(alpha: 0.95 * glow),
        const Color(0xFF281D15).withValues(alpha: 0.93 * glow),
        const Color(0xFF6B3E1F).withValues(alpha: 0.88 * glow),
        DirectionATokens.warmAmber.withValues(alpha: 0.82 * glow),
      ],
      stops: const [0.0, 0.48, 0.80, 1.0],
    ).createShader(portalRect);
    canvas.drawOval(portalRect, Paint()..shader = coreShader);

    // 4. 门洞内部的旋转流金星轨（裁剪在椭圆内部，呈现温润空间景深）
    canvas.save();
    canvas.clipPath(Path()..addOval(portalRect.deflate(1.2)));

    // 同心缩进的 3 道旋转暖金光弧
    for (var ring = 0; ring < 3; ring++) {
      final ratio = 0.82 - ring * 0.22;
      final rRect = Rect.fromCenter(
        center: center,
        width: radiusX * 2.0 * ratio,
        height: radiusY * 2.0 * ratio,
      );
      final spin = frame.vortexPhase * (ring.isEven ? 1.0 : -1.25) + ring * 1.4;
      final arcColor = ring == 0
          ? const Color(0xFFF7CE9B)
          : ring == 1
          ? DirectionATokens.warmAmber
          : const Color(0xFFFFF6E5);
      canvas.drawArc(
        rRect,
        spin,
        math.pi * 0.85,
        false,
        Paint()
          ..color = arcColor.withValues(alpha: (0.48 - ring * 0.1) * glow)
          ..style = PaintingStyle.stroke
          ..strokeWidth = (2.1 - ring * 0.45).clamp(0.9, 2.2)
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawArc(
        rRect,
        spin + math.pi,
        math.pi * 0.58,
        false,
        Paint()
          ..color = arcColor.withValues(alpha: (0.34 - ring * 0.08) * glow)
          ..style = PaintingStyle.stroke
          ..strokeWidth = (1.5 - ring * 0.3).clamp(0.8, 1.6)
          ..strokeCap = StrokeCap.round,
      );
    }

    // 向门心盘旋汇聚的星点微尘
    const dotCount = 8;
    for (var i = 0; i < dotCount; i++) {
      final seed = (i / dotCount + frame.sparkProgress * 0.85) % 1.0;
      final radial = (1.0 - seed) * 0.84;
      final angle = frame.vortexPhase * 1.15 + i * (math.pi * 2 / dotCount);
      final pos = Offset(
        center.dx + math.cos(angle) * radiusX * radial,
        center.dy + math.sin(angle) * radiusY * radial,
      );
      final dotAlpha = math.sin(seed * math.pi).clamp(0.0, 1.0) * glow * 0.82;
      canvas.drawCircle(
        pos,
        (1.3 + (1.0 - radial) * 1.3).clamp(1.0, 2.6),
        Paint()
          ..color = (i.isEven
                  ? const Color(0xFFFFF5E1)
                  : const Color(0xFFF3C38E))
              .withValues(alpha: dotAlpha),
      );
    }
    canvas.restore();

    // 5. 后缘半弧光环（位于宠物后方，宠物从它前面走过进入门内）
    final backStartAngle = frame.portalSide >= 0 ? math.pi / 2 : -math.pi / 2;
    canvas.drawArc(
      portalRect,
      backStartAngle,
      math.pi,
      false,
      Paint()
        ..color = DirectionATokens.warmAmber.withValues(alpha: 0.72 * glow)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawArc(
      portalRect.deflate(0.8),
      backStartAngle,
      math.pi,
      false,
      Paint()
        ..color = const Color(0xFFFFF6E6).withValues(alpha: 0.58 * glow)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _PortalBackPainter oldDelegate) {
    return oldDelegate.center != center ||
        oldDelegate.radiusX != radiusX ||
        oldDelegate.radiusY != radiusY ||
        oldDelegate.frame.vortexPhase != frame.vortexPhase ||
        oldDelegate.frame.portalGlow != frame.portalGlow;
  }
}

/// 传送门顶层绘制（盖在宠物穿门切口最前方）：前缘发光唇边、穿门光波涟漪与流金星屑
class _PortalFrontRimPainter extends CustomPainter {
  const _PortalFrontRimPainter({
    required this.center,
    required this.radiusX,
    required this.radiusY,
    required this.frame,
  });

  final Offset center;
  final double radiusX;
  final double radiusY;
  final TeleportPortalFrame frame;

  @override
  void paint(Canvas canvas, Size size) {
    final glow = frame.portalGlow.clamp(0.0, 1.0);
    if (glow <= 0.01 || radiusY <= 1.0) return;

    final portalRect = Rect.fromCenter(
      center: center,
      width: math.max(2.0, radiusX * 2.0),
      height: radiusY * 2.0,
    );

    // 前缘半弧方位：与裁剪弧线完全一致，严丝合缝盖住宠物没入/探出时的边缘
    final frontStartAngle = frame.portalSide >= 0 ? -math.pi / 2 : math.pi / 2;

    if (radiusX >= 2.2) {
      // 外柔和光晕边
      canvas.drawArc(
        portalRect,
        frontStartAngle,
        math.pi,
        false,
        Paint()
          ..color = DirectionATokens.warmAmber.withValues(alpha: 0.38 * glow)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 7.5
          ..strokeCap = StrokeCap.round,
      );
      // 暖琥珀主光环
      canvas.drawArc(
        portalRect,
        frontStartAngle,
        math.pi,
        false,
        Paint()
          ..color = DirectionATokens.warmAmber.withValues(alpha: 0.94 * glow)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2
          ..strokeCap = StrokeCap.round,
      );
      // 象牙白瓷质高光唇线
      canvas.drawArc(
        portalRect.deflate(0.8),
        frontStartAngle + 0.12,
        math.pi - 0.24,
        false,
        Paint()
          ..color = const Color(0xFFFFFAF0).withValues(alpha: 0.90 * glow)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.35
          ..strokeCap = StrokeCap.round,
      );
    }

    // 宠物穿门瞬间在门框向外扩散的暖琥珀涟漪
    final rp = frame.rippleProgress;
    if (rp > 0.0 && rp < 1.0) {
      final eased = Curves.easeOutCubic.transform(rp);
      final fade = (1.0 - rp).clamp(0.0, 1.0);
      final rippleRect = Rect.fromCenter(
        center: center,
        width: math.max(6.0, radiusX * 2.0 + eased * 24.0),
        height: radiusY * 2.0 + eased * 22.0,
      );
      canvas.drawOval(
        rippleRect,
        Paint()
          ..color = const Color(0xFFF7CE9B).withValues(alpha: fade * 0.65)
          ..style = PaintingStyle.stroke
          ..strokeWidth = (2.4 * (1.0 - eased * 0.55)).clamp(0.9, 2.4),
      );
    }

    // 沿门框环绕与飞散的 7 颗暖金釉光微尘 + 极简星芒
    const sparkCount = 7;
    for (var i = 0; i < sparkCount; i++) {
      final angle =
          frontStartAngle + (i + 0.5) / sparkCount * math.pi +
          math.sin(frame.vortexPhase + i) * 0.14;
      final drift = 5.0 + (i % 3) * 4.5 + frame.rippleProgress * 14.0;
      final sx = center.dx + math.cos(angle) * (radiusX + drift);
      final sy =
          center.dy + math.sin(angle) * (radiusY + drift * 0.6) -
          frame.sparkProgress * 8.0;
      final pulse =
          (0.45 + 0.55 * math.sin(frame.vortexPhase * 1.4 + i * 1.1).abs()) *
          glow;
      if (i % 3 == 0) {
        _drawMinimalStar(
          canvas,
          Offset(sx, sy),
          3.4 + frame.rippleProgress * 1.8,
          const Color(0xFFFFF6E6).withValues(alpha: pulse * 0.92),
        );
      } else {
        canvas.drawCircle(
          Offset(sx, sy),
          1.7 + (i % 2) * 0.7,
          Paint()
            ..color =
                (i.isEven
                        ? DirectionATokens.warmAmber
                        : const Color(0xFFF3C38E))
                    .withValues(alpha: pulse * 0.85),
        );
      }
    }
  }

  void _drawMinimalStar(Canvas canvas, Offset center, double radius, Color color) {
    final path = Path()
      ..moveTo(center.dx, center.dy - radius)
      ..quadraticBezierTo(center.dx, center.dy, center.dx + radius, center.dy)
      ..quadraticBezierTo(center.dx, center.dy, center.dx, center.dy + radius)
      ..quadraticBezierTo(center.dx, center.dy, center.dx - radius, center.dy)
      ..quadraticBezierTo(center.dx, center.dy, center.dx, center.dy - radius)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _PortalFrontRimPainter oldDelegate) {
    return oldDelegate.center != center ||
        oldDelegate.radiusX != radiusX ||
        oldDelegate.radiusY != radiusY ||
        oldDelegate.frame.vortexPhase != frame.vortexPhase ||
        oldDelegate.frame.rippleProgress != frame.rippleProgress ||
        oldDelegate.frame.portalGlow != frame.portalGlow;
  }
}
