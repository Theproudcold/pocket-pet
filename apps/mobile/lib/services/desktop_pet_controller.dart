import 'dart:math' as math;
import 'dart:ui';

import '../protocol/models.dart';
import '../widgets/pet_ceramic_painter.dart';
import '../widgets/pet_stage_view.dart';
import 'pet_autonomy_engine.dart';

// 桌宠自主巡游模式：全屏自由漫步 / 贴近 Dock 底部漫步
enum DesktopRoamingStyle {
  freeScreen('free_screen', '全屏巡游'),
  dockStroll('dock_stroll', '贴底漫步');

  const DesktopRoamingStyle(this.wireValue, this.label);
  final String wireValue;
  final String label;

  static DesktopRoamingStyle fromWire(String? raw) {
    return raw == dockStroll.wireValue ? dockStroll : freeScreen;
  }
}

// 桌宠体型缩放档位（与 macOS 原生透明窗口画布严格等比对齐）
enum DesktopPetScalePreset {
  small(0.82, '小巧', Size(256, 292), 128),
  medium(1.00, '标准', Size(296, 332), 156),
  large(1.22, '大只', Size(336, 376), 190);

  const DesktopPetScalePreset(
    this.scale,
    this.label,
    this.windowSize,
    this.petStageSize,
  );

  final double scale;
  final String label;
  final Size windowSize;
  final double petStageSize;

  static DesktopPetScalePreset fromScale(double? scale) {
    if (scale == null || !scale.isFinite) return medium;
    if (scale <= 0.90) return small;
    if (scale >= 1.12) return large;
    return medium;
  }
}

// 桌面端 QQ 宠物行为与外观偏好（落盘本机 app_preferences，不侵入跨端存档快照）
class DesktopPetPreferences {
  const DesktopPetPreferences({
    this.roamingEnabled = true,
    this.roamingStyle = DesktopRoamingStyle.freeScreen,
    this.followCursor = true,
    this.petScale = 1.0,
    this.petAlwaysOnTop = true,
    this.closeWorkbenchToPet = true,
    this.showIdleWhispers = true,
    this.petWindowVisible = true,
  });

  final bool roamingEnabled;
  final DesktopRoamingStyle roamingStyle;
  final bool followCursor;
  final double petScale;
  final bool petAlwaysOnTop;
  final bool closeWorkbenchToPet;
  final bool showIdleWhispers;

  /// 双窗并存宿主上是否同时展示独立透明桌宠浮窗（持久化用户上次开关选择）
  final bool petWindowVisible;

  DesktopPetScalePreset get scalePreset =>
      DesktopPetScalePreset.fromScale(petScale);

  DesktopPetPreferences copyWith({
    bool? roamingEnabled,
    DesktopRoamingStyle? roamingStyle,
    bool? followCursor,
    double? petScale,
    bool? petAlwaysOnTop,
    bool? closeWorkbenchToPet,
    bool? showIdleWhispers,
    bool? petWindowVisible,
  }) {
    return DesktopPetPreferences(
      roamingEnabled: roamingEnabled ?? this.roamingEnabled,
      roamingStyle: roamingStyle ?? this.roamingStyle,
      followCursor: followCursor ?? this.followCursor,
      petScale: petScale ?? this.petScale,
      petAlwaysOnTop: petAlwaysOnTop ?? this.petAlwaysOnTop,
      closeWorkbenchToPet: closeWorkbenchToPet ?? this.closeWorkbenchToPet,
      showIdleWhispers: showIdleWhispers ?? this.showIdleWhispers,
      petWindowVisible: petWindowVisible ?? this.petWindowVisible,
    );
  }

  Map<String, dynamic> toJson() => {
    'roamingEnabled': roamingEnabled,
    'roamingStyle': roamingStyle.wireValue,
    'followCursor': followCursor,
    'petScale': scalePreset.scale,
    'petAlwaysOnTop': petAlwaysOnTop,
    'closeWorkbenchToPet': closeWorkbenchToPet,
    'showIdleWhispers': showIdleWhispers,
    'petWindowVisible': petWindowVisible,
  };

  factory DesktopPetPreferences.fromJson(Map<String, dynamic> json) {
    final rawScale = (json['petScale'] as num?)?.toDouble();
    return DesktopPetPreferences(
      roamingEnabled: (json['roamingEnabled'] as bool?) ?? true,
      roamingStyle: DesktopRoamingStyle.fromWire(
        json['roamingStyle'] as String?,
      ),
      followCursor: (json['followCursor'] as bool?) ?? true,
      petScale: DesktopPetScalePreset.fromScale(rawScale).scale,
      petAlwaysOnTop: (json['petAlwaysOnTop'] as bool?) ?? true,
      closeWorkbenchToPet: (json['closeWorkbenchToPet'] as bool?) ?? true,
      showIdleWhispers: (json['showIdleWhispers'] as bool?) ?? true,
      petWindowVisible: (json['petWindowVisible'] as bool?) ?? true,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is DesktopPetPreferences &&
        other.roamingEnabled == roamingEnabled &&
        other.roamingStyle == roamingStyle &&
        other.followCursor == followCursor &&
        (other.petScale - petScale).abs() < 0.001 &&
        other.petAlwaysOnTop == petAlwaysOnTop &&
        other.closeWorkbenchToPet == closeWorkbenchToPet &&
        other.showIdleWhispers == showIdleWhispers &&
        other.petWindowVisible == petWindowVisible;
  }

  @override
  int get hashCode => Object.hash(
    roamingEnabled,
    roamingStyle,
    followCursor,
    scalePreset,
    petAlwaysOnTop,
    closeWorkbenchToPet,
    showIdleWhispers,
    petWindowVisible,
  );
}

// 原生桌面坐标系下的矩形区域（Cocoa 坐标系：左下角原点，+X 向右，+Y 向上）
class DesktopScreenRect {
  const DesktopScreenRect({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  final double x;
  final double y;
  final double width;
  final double height;

  double get minX => x;
  double get minY => y;
  double get maxX => x + width;
  double get maxY => y + height;

  factory DesktopScreenRect.fromMap(Map<String, dynamic> map) {
    return DesktopScreenRect(
      x: (map['x'] as num?)?.toDouble() ?? 0,
      y: (map['y'] as num?)?.toDouble() ?? 0,
      width: (map['width'] as num?)?.toDouble() ?? 0,
      height: (map['height'] as num?)?.toDouble() ?? 0,
    );
  }
}

// 桌宠当前窗口与所在显示器可见区域几何快照
class DesktopScreenMetrics {
  const DesktopScreenMetrics({
    required this.windowFrame,
    required this.screenVisibleFrame,
    this.allScreens = const [],
  });

  final DesktopScreenRect windowFrame;
  final DesktopScreenRect screenVisibleFrame;
  final List<DesktopScreenRect> allScreens;

  factory DesktopScreenMetrics.fromMap(Map<String, dynamic> map) {
    final screensRaw = map['screens'];
    final screens = screensRaw is List
        ? screensRaw
              .whereType<Map<dynamic, dynamic>>()
              .map(
                (item) => DesktopScreenRect.fromMap(
                  item.map((k, v) => MapEntry(k.toString(), v)),
                ),
              )
              .toList(growable: false)
        : const <DesktopScreenRect>[];

    return DesktopScreenMetrics(
      windowFrame: DesktopScreenRect(
        x: (map['windowX'] as num?)?.toDouble() ?? 0,
        y: (map['windowY'] as num?)?.toDouble() ?? 0,
        width: (map['windowW'] as num?)?.toDouble() ?? 296,
        height: (map['windowH'] as num?)?.toDouble() ?? 332,
      ),
      screenVisibleFrame: DesktopScreenRect(
        x: (map['screenX'] as num?)?.toDouble() ?? 0,
        y: (map['screenY'] as num?)?.toDouble() ?? 0,
        width: (map['screenW'] as num?)?.toDouble() ?? 1440,
        height: (map['screenH'] as num?)?.toDouble() ?? 900,
      ),
      allScreens: screens,
    );
  }
}

// 桌宠漫步单步推进结果
class DesktopPetRoamStep {
  const DesktopPetRoamStep({
    required this.nextOrigin,
    required this.arrived,
    required this.facingRight,
    required this.distanceMoved,
  });

  final Offset nextOrigin;
  final bool arrived;
  final bool facingRight;
  final double distanceMoved;
}

// 桌宠漫步平滑微弧曲线规划结果（二次贝塞尔起止点与安全钳位控制点）
class DesktopPetRoamCurvePlan {
  const DesktopPetRoamCurvePlan({
    required this.startOrigin,
    required this.controlOrigin,
    required this.targetOrigin,
    required this.shouldMidPause,
    required this.midPauseProgress,
  });

  final Offset startOrigin;
  final Offset controlOrigin;
  final Offset targetOrigin;
  final bool shouldMidPause;
  final double midPauseProgress;
}

// 桌宠自主生活小插曲（伸懒腰 / 抖羽毛 / 好奇探头 / 轻声提醒等）
class DesktopPetIdleBeat {
  const DesktopPetIdleBeat({
    required this.reaction,
    required this.face,
    required this.whisper,
    this.fxKind = PetFxKind.tap,
  });

  final PetReactionKind reaction;
  final PetFaceOverride face;
  final String whisper;
  final PetFxKind fxKind;
}

// 纯函数桌宠漫步与自主生活规划器（与原生窗口解耦，100% 单元测试可验证）
abstract final class DesktopPetRoamPlanner {
  /// 计算透明窗口可允许贴边悬停的有效原点范围（允许透明留白微贴屏边，保持宠物本体完全可见）
  static ({double minX, double maxX, double minY, double maxY})
  playableOriginRange({
    required Size windowSize,
    required DesktopScreenRect screenVisibleFrame,
  }) {
    // 窗口左右约有 22% 透明缓冲、底部约有 16% 悬停栏缓冲，适当内收使釉丸能自然贴近 Dock 与屏边
    final insetX = windowSize.width * 0.14;
    final insetBottom = windowSize.height * 0.11;
    final insetTop = windowSize.height * 0.12;

    final rawMinX = screenVisibleFrame.minX - insetX;
    final rawMaxX = screenVisibleFrame.maxX - windowSize.width + insetX;
    final rawMinY = screenVisibleFrame.minY - insetBottom;
    final rawMaxY = screenVisibleFrame.maxY - windowSize.height + insetTop;

    final safeMinX = math.min(rawMinX, rawMaxX);
    final safeMaxX = math.max(rawMinX, rawMaxX);
    final safeMinY = math.min(rawMinY, rawMaxY);
    final safeMaxY = math.max(rawMinY, rawMaxY);

    return (
      minX: safeMinX,
      maxX: safeMaxX,
      minY: safeMinY,
      maxY: safeMaxY,
    );
  }

  /// 将任意窗口原点安全钳位在当前显示器可见范围内
  static Offset clampOriginToBounds({
    required Offset origin,
    required Size windowSize,
    required DesktopScreenRect screenVisibleFrame,
  }) {
    final range = playableOriginRange(
      windowSize: windowSize,
      screenVisibleFrame: screenVisibleFrame,
    );
    return Offset(
      origin.dx.clamp(range.minX, range.maxX),
      origin.dy.clamp(range.minY, range.maxY),
    );
  }

  /// 计算「瞬移到屏幕锚点」的目标坐标（支持四角与屏幕正中）
  static Offset computeAnchorOrigin({
    required String anchor,
    required Size windowSize,
    required DesktopScreenRect screenVisibleFrame,
  }) {
    final range = playableOriginRange(
      windowSize: windowSize,
      screenVisibleFrame: screenVisibleFrame,
    );
    final padX = 18.0;
    final padY = 16.0;
    final leftX = (range.minX + padX).clamp(range.minX, range.maxX);
    final rightX = (range.maxX - padX).clamp(range.minX, range.maxX);
    final bottomY = (range.minY + padY).clamp(range.minY, range.maxY);
    final topY = (range.maxY - padY).clamp(range.minY, range.maxY);
    final midX = (range.minX + range.maxX) * 0.5;
    final midY = (range.minY + range.maxY) * 0.5;

    return switch (anchor) {
      'top_left' => Offset(leftX, topY),
      'top_right' => Offset(rightX, topY),
      'bottom_left' => Offset(leftX, bottomY),
      'center' => Offset(midX, midY),
      _ => Offset(rightX, bottomY),
    };
  }

  /// 为下一次桌面自主漫步挑选自然、适中距离的目标航点
  /// [preferredHeadingX] 非空时轻微倾向延续当前前进方向（触近屏边则自然回折），避免原地来回抽搐
  static Offset pickNextWaypoint({
    required Offset currentOrigin,
    required Size windowSize,
    required DesktopScreenRect screenVisibleFrame,
    required DesktopRoamingStyle style,
    required math.Random random,
    double? preferredHeadingX,
  }) {
    final range = playableOriginRange(
      windowSize: windowSize,
      screenVisibleFrame: screenVisibleFrame,
    );
    final spanX = math.max(1.0, range.maxX - range.minX);
    final spanY = math.max(1.0, range.maxY - range.minY);
    final normX = ((currentOrigin.dx - range.minX) / spanX).clamp(0.0, 1.0);

    // 决定更自然的水平倾向：靠近边缘时主动向屏幕内侧折返，中部时偶尔延续上次漫步趋势
    int pickHorizontalSign() {
      if (normX < 0.16) return 1;
      if (normX > 0.84) return -1;
      if (preferredHeadingX != null &&
          preferredHeadingX.abs() > 0.1 &&
          random.nextDouble() < 0.62) {
        return preferredHeadingX >= 0 ? 1 : -1;
      }
      return random.nextBool() ? 1 : -1;
    }

    if (style == DesktopRoamingStyle.dockStroll) {
      // 贴底漫步：沿屏幕底部 Dock 上方自然左右踱步
      final baseDockY = (range.minY + 14.0).clamp(range.minY, range.maxY);
      var targetX = currentOrigin.dx;
      for (var i = 0; i < 6; i++) {
        final dir = i == 0 ? pickHorizontalSign() : (random.nextBool() ? 1 : -1);
        final step = dir * (150.0 + random.nextDouble() * 310.0);
        final candidate = (currentOrigin.dx + step).clamp(range.minX + 12, range.maxX - 12);
        if ((candidate - currentOrigin.dx).abs() >= 90.0 || spanX < 180) {
          targetX = candidate;
          break;
        }
      }
      if ((targetX - currentOrigin.dx).abs() < 60.0) {
        targetX = currentOrigin.dx > (range.minX + range.maxX) * 0.5
            ? range.minX + spanX * 0.25
            : range.minX + spanX * 0.75;
      }
      return Offset(targetX.clamp(range.minX, range.maxX), baseDockY);
    }

    // 全屏巡游：在整块屏幕任意位置挑选自然可达的下一站（优先步幅 160~440pt，避免单次横穿整个巨屏）
    final preferDir = pickHorizontalSign();
    for (var i = 0; i < 8; i++) {
      final double angle;
      if (i < 3) {
        // 前 3 次尝试柔和偏向自然水平巡游扇区，避免过于陡峭的纯垂直上下直飞
        final baseAngle = preferDir > 0 ? 0.0 : math.pi;
        angle = baseAngle + (random.nextDouble() - 0.5) * math.pi * 0.92;
      } else {
        angle = random.nextDouble() * math.pi * 2;
      }
      final dist = 160.0 + random.nextDouble() * 280.0;
      final cx = (currentOrigin.dx + math.cos(angle) * dist).clamp(
        range.minX + 14,
        range.maxX - 14,
      );
      final cy = (currentOrigin.dy + math.sin(angle) * dist).clamp(
        range.minY + 12,
        range.maxY - 14,
      );
      if ((Offset(cx, cy) - currentOrigin).distance >= 100.0) {
        return Offset(cx, cy);
      }
    }

    return Offset(
      range.minX + spanX * (0.18 + random.nextDouble() * 0.64),
      range.minY + spanY * (0.14 + random.nextDouble() * 0.68),
    );
  }

  /// 为起止航点规划带柔和侧向微弧的二次贝塞尔路径，确保控制点与整条路径始终落在屏幕安全区内
  static DesktopPetRoamCurvePlan planRoamCurve({
    required Offset startOrigin,
    required Offset targetOrigin,
    required Size windowSize,
    required DesktopScreenRect screenVisibleFrame,
    required DesktopRoamingStyle style,
    required math.Random random,
  }) {
    final range = playableOriginRange(
      windowSize: windowSize,
      screenVisibleFrame: screenVisibleFrame,
    );
    final mid = Offset(
      (startOrigin.dx + targetOrigin.dx) * 0.5,
      (startOrigin.dy + targetOrigin.dy) * 0.5,
    );
    final delta = targetOrigin - startOrigin;
    final dist = delta.distance;

    Offset control;
    if (dist < 40.0) {
      control = mid;
    } else if (style == DesktopRoamingStyle.dockStroll) {
      // 贴底漫步：紧守 Dock 底部基线，仅叠加极轻微向上拱弧（<= 6pt）增强灵动而不漂离底栏
      final gentleLift = (dist * 0.018).clamp(2.0, 6.0);
      control = Offset(
        mid.dx.clamp(range.minX, range.maxX),
        (mid.dy + gentleLift).clamp(range.minY, range.maxY),
      );
    } else {
      // 全屏巡游：垂直于连线偏移 10% ~ 18% 距离形成自然游走弧度，并钳位在屏幕可见范围
      final nx = -delta.dy / dist;
      final ny = delta.dx / dist;
      final bendSign = random.nextBool() ? 1.0 : -1.0;
      final bendMag = (dist * (0.10 + random.nextDouble() * 0.08)).clamp(
        18.0,
        74.0,
      );
      control = Offset(
        (mid.dx + nx * bendSign * bendMag).clamp(range.minX + 10, range.maxX - 10),
        (mid.dy + ny * bendSign * bendMag).clamp(range.minY + 10, range.maxY - 10),
      );
    }

    // 中长途约 36% 概率在中段插入一次自然停步好奇张望，打破机械点对点搬运感
    final shouldMidPause = dist >= 250.0 && random.nextDouble() < 0.36;
    final midPauseProgress = 0.42 + random.nextDouble() * 0.16;

    return DesktopPetRoamCurvePlan(
      startOrigin: startOrigin,
      controlOrigin: control,
      targetOrigin: targetOrigin,
      shouldMidPause: shouldMidPause,
      midPauseProgress: midPauseProgress,
    );
  }

  /// 结合宠物情绪与时段计算下一次漫步/小插曲前的自然停驻秒数
  static int selectNextRoamDelaySec({
    required PocketPetSnapshot snapshot,
    required math.Random random,
    int? hourOfDay,
  }) {
    final hour = hourOfDay ?? DateTime.now().hour;
    final isLateNight = hour >= 23 || hour < 6;
    if (isLateNight || snapshot.expression == PetMoodExpression.sleepy) {
      return 13 + random.nextInt(9); // 深夜/困倦：13~21 秒，舒缓安静
    }
    if (snapshot.expression == PetMoodExpression.happy ||
        snapshot.stats.mood >= 82) {
      return 7 + random.nextInt(8); // 开心活跃：7~14 秒，更有陪伴活力
    }
    return 9 + random.nextInt(10); // 常态：9~18 秒
  }

  /// 按恒定舒适步速推进单步坐标
  static DesktopPetRoamStep stepToward({
    required Offset currentOrigin,
    required Offset targetOrigin,
    required double speedPxPerSec,
    required double dtSec,
  }) {
    final delta = targetOrigin - currentOrigin;
    final dist = delta.distance;
    final maxStep = math.max(0.5, speedPxPerSec * dtSec.clamp(0.004, 0.1));
    if (dist <= maxStep || dist < 1.5) {
      return DesktopPetRoamStep(
        nextOrigin: targetOrigin,
        arrived: true,
        facingRight: delta.dx >= 0,
        distanceMoved: dist,
      );
    }
    final ratio = maxStep / dist;
    return DesktopPetRoamStep(
      nextOrigin: Offset(
        currentOrigin.dx + delta.dx * ratio,
        currentOrigin.dy + delta.dy * ratio,
      ),
      arrived: false,
      facingRight: delta.dx >= 0,
      distanceMoved: maxStep,
    );
  }

  /// 根据当前宠物快照状态，生成贴合情境的 QQ 宠物桌面小插曲（复用跨端统一随机动作引擎，绝不修改状态机数值）
  static DesktopPetIdleBeat pickIdleAutonomyBeat(
    PocketPetSnapshot snapshot,
    int seed, {
    List<String> recentIds = const [],
    int? hourOfDay,
  }) {
    final action = PetAutonomyEngine.pickNext(
      snapshot: snapshot,
      random: math.Random(seed),
      recentIds: recentIds,
      hourOfDay: hourOfDay,
    );
    return DesktopPetIdleBeat(
      reaction: action.reaction,
      face: action.face,
      whisper: action.whisper,
      fxKind: action.fxKind,
    );
  }
}

// 桌宠体型大小切换过渡单帧几何与弹性参数（100% 纯函数可单测）
class DesktopPetScaleFrame {
  const DesktopPetScaleFrame({
    required this.visualSize,
    required this.bottomSpace,
    required this.stretchX,
    required this.stretchY,
    required this.haloOpacity,
    required this.haloScale,
    required this.isAnimating,
  });

  /// 当前帧宠物视觉逻辑尺寸（含柔和过冲，用于驱动本体与周边气泡/微标平滑联动）
  final double visualSize;

  /// 当前帧宠物底边距窗口底边的逻辑像素距离（确保扩缩窗前后屏幕绝对坐标 0px 跳变）
  final double bottomSpace;

  /// 方向 A 果冻弹性横向微形变系数（起止点严格为 1.0）
  final double stretchX;

  /// 方向 A 果冻弹性纵向微形变系数（起止点严格为 1.0）
  final double stretchY;

  /// 过渡期暖琥珀微光环不透明度（0.0 ~ 0.24，常态为 0）
  final double haloOpacity;

  /// 暖琥珀微光环相对当前视觉尺寸的缩放比例
  final double haloScale;

  /// 是否正处于体型切换过渡期
  final bool isAnimating;

  /// 相对高清渲染基准 [renderBaseSize] 的横向 GPU 合成缩放比
  double renderScaleX(double renderBaseSize) =>
      renderBaseSize <= 0 ? 1.0 : (visualSize / renderBaseSize) * stretchX;

  /// 相对高清渲染基准 [renderBaseSize] 的纵向 GPU 合成缩放比
  double renderScaleY(double renderBaseSize) =>
      renderBaseSize <= 0 ? 1.0 : (visualSize / renderBaseSize) * stretchY;
}

// 纯函数桌宠体型大小过渡解算器：
// 以底部中心为稳定锚点，结合轻阻尼回弹与极克制陶瓷果冻拉伸，
// 配合原生透明窗口「放大先扩窗、缩小后缩窗」时序实现零闪烁、零裁切、零跳变缩放体验。
abstract final class DesktopPetScaleTransition {
  /// 体型缩放过渡总时长（干脆利落且能看清舒展回弹质感）
  static const Duration duration = Duration(milliseconds: 420);

  /// 桌宠底部悬停快捷栏预留高度（与 DesktopPetOverlayView 保持单一真相源）
  static const double bottomDockSpace = 52.0;

  /// 计算指定体型档位在其标称透明窗口中的宠物底边距窗口底边距离
  static double nominalBottomSpaceForPreset(DesktopPetScalePreset preset) {
    final canvasH = preset.windowSize.height;
    final petSize = preset.petStageSize;
    final petTop = ((canvasH - bottomDockSpace - petSize) * 0.78).clamp(
      68.0,
      canvasH - bottomDockSpace - petSize,
    );
    return canvasH - (petTop + petSize);
  }

  /// 计算实际画布约束下的宠物视觉矩形（以底部中心为稳定锚点，兼顾任意测试容器安全钳位）
  static Rect resolvePetRect({
    required Size canvasSize,
    required double petSize,
    required double bottomSpace,
  }) {
    final safeSize = petSize
        .clamp(
          84.0,
          math.max(
            84.0,
            math.min(canvasSize.width - 8.0, canvasSize.height - 40.0),
          ),
        )
        .toDouble();
    final minBottom = math.min(canvasSize.height - 40.0, safeSize + 8.0);
    final maxBottom = math.max(minBottom, canvasSize.height - 40.0);
    final petBottom = (canvasSize.height - bottomSpace).clamp(
      minBottom,
      maxBottom,
    );
    final petTop = petBottom - safeSize;
    final petLeft = (canvasSize.width - safeSize) * 0.5;
    return Rect.fromLTWH(petLeft, petTop, safeSize, safeSize);
  }

  /// 将缩放过渡进度 [progress]（0.0 ~ 1.0）解算为当前帧几何与弹性形变参数
  static DesktopPetScaleFrame evaluate({
    required double fromSize,
    required double toSize,
    required double fromBottomSpace,
    required double toBottomSpace,
    required double progress,
  }) {
    final t = progress.clamp(0.0, 1.0);
    final sizeDelta = toSize - fromSize;
    final bottomDelta = toBottomSpace - fromBottomSpace;

    if (t >= 1.0 || (sizeDelta.abs() < 0.01 && bottomDelta.abs() < 0.01)) {
      return DesktopPetScaleFrame(
        visualSize: toSize,
        bottomSpace: toBottomSpace,
        stretchX: 1.0,
        stretchY: 1.0,
        haloOpacity: 0.0,
        haloScale: 1.0,
        isAnimating: false,
      );
    }

    if (t <= 0.0) {
      return DesktopPetScaleFrame(
        visualSize: fromSize,
        bottomSpace: fromBottomSpace,
        stretchX: 1.0,
        stretchY: 1.0,
        haloOpacity: 0.0,
        haloScale: 1.0,
        isAnimating: true,
      );
    }

    // 1. 轻阻尼过冲主曲线：0~0.34 迅速响应，0.50 处柔和过冲 ~5.7%，1.00 处平滑零残差落定
    final springProgress =
        1.0 -
        math.pow(1.0 - t, 3.5).toDouble() * math.cos(t * math.pi * 1.45);
    final visualSize = (fromSize + sizeDelta * springProgress).clamp(
      84.0,
      240.0,
    );

    // 2. 底部锚点单调平滑过渡（cubic ease-out），避免双脚上下漂移
    final easeOutCubic = 1.0 - math.pow(1.0 - t, 3.0).toDouble();
    final bottomSpace = fromBottomSpace + bottomDelta * easeOutCubic;

    // 3. 方向 A 磨砂陶瓷果冻微拉伸：放大时舒展拔高再回弹，缩小时轻压收拢再回圆
    final growing = sizeDelta >= 0;
    final intensity = (sizeDelta.abs() / 62.0).clamp(0.45, 1.0);
    final wave =
        math.sin(t * math.pi * 2.0) * math.pow(1.0 - t, 1.6).toDouble();
    final stretchX = growing
        ? 1.0 - wave * 0.055 * intensity
        : 1.0 + wave * 0.050 * intensity;
    final stretchY = growing
        ? 1.0 + wave * 0.065 * intensity
        : 1.0 - wave * 0.055 * intensity;

    // 4. 极克制暖琥珀尺寸呼吸光环（峰值不透明度 <= 0.24）
    final haloEnvelope = math.sin(t * math.pi) * (1.0 - t * 0.25);
    final haloOpacity = (haloEnvelope * 0.24 * intensity).clamp(0.0, 0.24);
    final haloScale = growing
        ? 0.86 + 0.26 * easeOutCubic
        : 1.12 - 0.22 * easeOutCubic;

    return DesktopPetScaleFrame(
      visualSize: visualSize,
      bottomSpace: bottomSpace,
      stretchX: stretchX,
      stretchY: stretchY,
      haloOpacity: haloOpacity,
      haloScale: haloScale,
      isAnimating: true,
    );
  }
}
