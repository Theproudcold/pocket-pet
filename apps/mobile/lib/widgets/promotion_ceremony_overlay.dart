import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../engine/promotion_events.dart';
import '../protocol/models.dart';
import '../services/haptic_director.dart';
import '../services/sound_director.dart';
import '../services/sound_models.dart';
import '../theme/direction_a_theme.dart';
import 'frosted_surface.dart';
import 'level_crest_badge.dart';
import 'pet_3d_body_layer.dart';
import 'pet_accessory_layer.dart';
import 'pet_ceramic_painter.dart';

/// 6 套完全独立的现代晋升分镜，与 design/pet-concepts/promotion-modern-v4.html 对齐。
enum PromotionAct {
  /// LV.1 → LV.2 晨光破壳
  dawnHatch,

  /// LV.2 → LV.5 丝绸气流
  silkCurrent,

  /// LV.5 → LV.10 棚拍流釉（唯一暗房剧场）
  kilnDarkroom,

  /// LV.10 → LV.15 珠光扫面
  pearlSweep,

  /// LV.15 → LV.20 精密仪轨
  astralOrrery,

  /// LV.20 → LV.30 现代典藏
  heirloomVault,
}

extension PromotionActInfo on PromotionAct {
  String get id => switch (this) {
        PromotionAct.dawnHatch => 'lv2',
        PromotionAct.silkCurrent => 'lv5',
        PromotionAct.kilnDarkroom => 'lv10',
        PromotionAct.pearlSweep => 'lv15',
        PromotionAct.astralOrrery => 'lv20',
        PromotionAct.heirloomVault => 'lv30',
      };

  String get styleLabel => switch (this) {
        PromotionAct.dawnHatch => '晨光破壳 · 柔光叠化',
        PromotionAct.silkCurrent => '丝绸气流 · 羽化伸展',
        PromotionAct.kilnDarkroom => '棚拍流釉 · 液态窑变',
        PromotionAct.pearlSweep => '珠光扫面 · 高光镀釉',
        PromotionAct.astralOrrery => '精密仪轨 · 3D 星轨',
        PromotionAct.heirloomVault => '现代典藏 · 无字金环',
      };

  String get openingPhase => switch (this) {
        PromotionAct.dawnHatch => '晨光微晃 · 暖意渐生',
        PromotionAct.silkCurrent => '丝绸气流 · 轻盈伸展',
        PromotionAct.kilnDarkroom => '棚拍暗房 · 液态流釉',
        PromotionAct.pearlSweep => '柔焦扫面 · 珍珠釉华',
        PromotionAct.astralOrrery => '失重微浮 · 仪轨展开',
        PromotionAct.heirloomVault => '精密光轮 · 典藏加冕',
      };

  String get closingPhase => switch (this) {
        PromotionAct.dawnHatch => '柔雾破壳 · 初生雏雀',
        PromotionAct.silkCurrent => '落地弹冠 · 少年团雀',
        PromotionAct.kilnDarkroom => '窑变初成 · 釉色定形',
        PromotionAct.pearlSweep => '釉华初绽 · 温润珠光',
        PromotionAct.astralOrrery => '器灵觉醒 · 双轨共鸣',
        PromotionAct.heirloomVault => '器成传世 · 现代典藏',
      };
}

/// 根据晋升事件解析对应的专属分镜：阶位晋升优先（更高的里程碑），
/// 其次按阶段跃迁落到破壳 / 丝绸气流 / 棚拍流釉三套分镜。
PromotionAct resolvePromotionAct(PetPromotionEvent event) {
  if (event.toTier > 0) {
    return switch (event.toTier) {
      1 => PromotionAct.pearlSweep,
      2 => PromotionAct.astralOrrery,
      _ => PromotionAct.heirloomVault,
    };
  }
  return switch (event.toStage) {
    PetStage.egg || PetStage.baby => PromotionAct.dawnHatch,
    PetStage.teen => PromotionAct.silkCurrent,
    PetStage.adult => PromotionAct.kilnDarkroom,
  };
}

// 主屏 6 阶现代晋升演出：真实釉丸本体 + 连续缓动 / 阻尼弹簧 + 350ms 柔光叠化。
class PromotionCeremonyOverlay extends StatefulWidget {
  const PromotionCeremonyOverlay({
    super.key,
    required this.event,
    required this.petName,
    required this.onDismiss,
    required this.onOpenArchive,
    this.fromPath,
    this.toPath,
    this.toTier,
    this.accessories = const PetAccessories(),
  });

  final PetPromotionEvent event;
  final String petName;
  final VoidCallback onDismiss;
  final VoidCallback onOpenArchive;

  /// 前后形态的窑变路径（未传时回落到事件字段）
  final int? fromPath;
  final int? toPath;
  final int? toTier;

  /// 新形态佩戴的 3D 微配饰
  final PetAccessories accessories;

  @override
  State<PromotionCeremonyOverlay> createState() =>
      _PromotionCeremonyOverlayState();
}

class _PromotionCeremonyOverlayState extends State<PromotionCeremonyOverlay>
    with TickerProviderStateMixin {
  static const int _timelineMs = 3200;

  late final AnimationController _timeline;
  late final AnimationController _breathe;
  late final PromotionAct _act;
  bool _hapticPlayed = false;

  @override
  void initState() {
    super.initState();
    _act = resolvePromotionAct(widget.event);
    _timeline = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: _timelineMs),
    );
    _timeline.addListener(_maybePlayBurstHaptic);
    _timeline.forward();
    // 定格后新形态保持活体呼吸与光场流转
    _breathe = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3000),
    )..repeat(reverse: true);
  }

  void _maybePlayBurstHaptic() {
    if (!_hapticPlayed && _timeline.value * _timelineMs >= 1050) {
      _hapticPlayed = true;
      HapticDirector.instance.play(PetHapticPattern.levelUp);
      SoundDirector.instance.play(PetSoundCue.levelUp);
    }
  }

  @override
  void dispose() {
    _timeline.removeListener(_maybePlayBurstHaptic);
    _timeline.dispose();
    _breathe.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final event = widget.event;
    final act = _act;
    final fromPath = widget.fromPath ?? event.fromEvolutionPath;
    final toPath = widget.toPath ?? event.evolutionPath;
    final toTier = widget.toTier ?? event.toTier;

    return Positioned.fill(
      key: const ValueKey('promotion_ceremony_overlay'),
      child: Material(
        color: Colors.transparent,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final safePadding = MediaQuery.paddingOf(context);
            final topInset = safePadding.top;
            final bottomInset = safePadding.bottom;
            final safeHeight = math.max(
              0.0,
              constraints.maxHeight - topInset - bottomInset,
            );
            final petSize = math
                .min(constraints.maxWidth * 0.68, safeHeight * 0.46)
                .clamp(150.0, 252.0)
                .toDouble();
            // 顶部相位字幕、传世浮空勋章与舞台主体均严格避让系统状态栏安全区
            final phaseTop = topInset + math.max(12.0, safeHeight * 0.02);
            final medalTop = phaseTop + 26.0;
            final basePetTop = topInset + safeHeight * 0.13;
            final petTop = act == PromotionAct.heirloomVault
                ? math.max(basePetTop, medalTop + 64.0 + 12.0)
                : math.max(basePetTop, phaseTop + 36.0);
            final plaqueBottom = math.max(24.0, bottomInset + 16.0);
            return AnimatedBuilder(
              animation: Listenable.merge([_timeline, _breathe]),
              builder: (context, _) {
                final t = _timeline.value * _timelineMs / 1000;
                final breathe = Curves.easeInOut.transform(_breathe.value);
                final timing = _timingFor(act);
                final morphRaw = ((t - timing.morphStart) /
                        (timing.morphEnd - timing.morphStart))
                    .clamp(0.0, 1.0);
                final morph = Curves.easeInOutCubic.transform(morphRaw);
                final darkAmount = act == PromotionAct.kilnDarkroom
                    ? Curves.easeInOutCubic.transform((t / 0.55).clamp(0.0, 1.0)) *
                        (1 -
                            Curves.easeInOutCubic.transform(
                              ((t - 1.55) / 0.65).clamp(0.0, 1.0),
                            ))
                    : 0.0;
                final pose = _poseFor(act, t, morph, breathe);
                final isDarkPet = darkAmount > 0.4;
                final effectCenter = Offset(
                  constraints.maxWidth / 2,
                  petTop + petSize * 0.54,
                );

                return KeyedSubtree(
                  key: ValueKey('promotion_act_${act.id}'),
                  child: Stack(
                    children: [
                      // 分镜一层：底色 / 暗房 / 光晕 / 星轨后半环
                      Positioned.fill(
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: _CeremonyAtmospherePainter(
                              act: act,
                              t: t,
                              breathe: breathe,
                              darkAmount: darkAmount,
                              petCenter: effectCenter,
                              foreground: false,
                            ),
                          ),
                        ),
                      ),

                      // 真实釉丸本体（旧形态柔光淡出 → 新形态阻尼弹簧浮现）
                      Positioned(
                        top: petTop,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: _buildPet(
                            petSize: petSize,
                            event: event,
                            fromPath: fromPath,
                            toPath: toPath,
                            toTier: toTier,
                            pose: pose,
                            breathe: breathe,
                          ),
                        ),
                      ),

                      // 传世专属：上方弹簧浮现的 3D 八角黑陶传世勋章
                      if (act == PromotionAct.heirloomVault)
                        Positioned(
                          top: medalTop,
                          left: 0,
                          right: 0,
                          child: IgnorePointer(
                            child: Center(
                              child: _floatingHeirloomMedal(
                                t: t,
                                stage: event.toStage,
                                tier: toTier,
                                size: 64,
                              ),
                            ),
                          ),
                        ),

                      // 分镜二层：流釉波 / 母贝扫光 / 星轨前半环
                      Positioned.fill(
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: _CeremonyAtmospherePainter(
                              act: act,
                              t: t,
                              breathe: breathe,
                              darkAmount: darkAmount,
                              petCenter: effectCenter,
                              foreground: true,
                            ),
                          ),
                        ),
                      ),

                      // 分镜相位字幕：随分镜推进自然切换（避让状态栏刘海与系统图标）
                      Positioned(
                        top: phaseTop,
                        left: 20,
                        right: 20,
                        child: IgnorePointer(
                          child: Center(
                            child: Opacity(
                              opacity:
                                  (1 - (morph - 0.6).clamp(0.0, 0.4)).clamp(0.0, 1.0),
                              child: Text(
                                morph < 0.5
                                    ? act.openingPhase
                                    : act.closingPhase,
                                key: ValueKey('ceremony_phase_${act.id}'),
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 1.2,
                                  color: isDarkPet
                                      ? const Color(0xFFF3C38E)
                                      : DirectionATokens.mutedStone,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),

                      // 底部陶瓷铭牌：easeOutExpo 平滑浮现，携带 3D 实体勋章
                      AnimatedBuilder(
                        animation: _timeline,
                        builder: (context, child) {
                          final reveal =
                              ((t - timing.plaqueStart) / 0.75).clamp(0.0, 1.0);
                          final eased = Curves.easeOutExpo.transform(reveal);
                          return Positioned(
                            left: 20,
                            right: 20,
                            bottom: plaqueBottom,
                            child: IgnorePointer(
                              ignoring: reveal < 0.9,
                              child: Opacity(
                                opacity: eased.clamp(0.0, 1.0),
                                child: Transform.translate(
                                  offset: Offset(0, 28 * (1 - eased)),
                                  child: child,
                                ),
                              ),
                            ),
                          );
                        },
                        child: _CeremonyPlaque(
                          event: event,
                          petName: widget.petName,
                          act: act,
                          toPath: toPath,
                          toTier: toTier,
                          onDismiss: widget.onDismiss,
                          onOpenArchive: widget.onOpenArchive,
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _buildPet({
    required double petSize,
    required PetPromotionEvent event,
    required int fromPath,
    required int toPath,
    required int toTier,
    required _PetPose pose,
    required double breathe,
  }) {
    Widget layer({
      required PetStage stage,
      required int path,
      required int tier,
      required double alpha,
      required double sx,
      required double sy,
      required double dy,
      required double rotate,
      required bool withAccessories,
    }) {
      if (alpha <= 0.004) return const SizedBox.shrink();
      return Opacity(
        opacity: alpha.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, dy),
          child: Transform.rotate(
            angle: rotate,
            child: Transform(
              alignment: Alignment.center,
              transform: Matrix4.diagonal3Values(sx, sy, 1),
              child: SizedBox.square(
                dimension: petSize,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: MatteCeramicPetPainter(
                          expression: PetMoodExpression.happy,
                          stage: stage,
                          isDarkCanvas: false,
                          isBlinking: false,
                          pulsePhase: breathe,
                          evolutionPath: path,
                          ascensionTier: tier,
                          layer: CeramicPetPaintLayer.dynamicBack,
                          use3dBodyBackdrop: true,
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: Pet3dBodyLayer(
                        stage: stage,
                        expression: PetMoodExpression.happy,
                        size: petSize,
                        evolutionPath: path,
                        isDarkCanvas: false,
                      ),
                    ),
                    if (stage != PetStage.egg)
                      Positioned.fill(
                        child: CustomPaint(
                          painter: MatteCeramicPetPainter(
                            expression: PetMoodExpression.happy,
                            stage: stage,
                            isDarkCanvas: false,
                            isBlinking: false,
                            pulsePhase: 0,
                            evolutionPath: path,
                            ascensionTier: tier,
                            layer: CeramicPetPaintLayer.faceOnly,
                          ),
                        ),
                      ),
                    if (withAccessories)
                      PetAccessoryLayer(
                        accessories: widget.accessories,
                        stage: stage,
                        size: petSize,
                        evolutionPath: path,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return SizedBox.square(
      dimension: petSize,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          // 旧形态：连续阻尼摇摆 / 腾空拉伸后柔光淡出
          layer(
            stage: event.fromStage,
            path: fromPath,
            tier: event.fromTier,
            alpha: pose.fromAlpha,
            sx: pose.fromSx,
            sy: pose.fromSy,
            dy: pose.fromDy,
            rotate: pose.fromRotate,
            withAccessories: false,
          ),
          // 新形态：350ms 柔光叠化 + 二阶阻尼弹簧无缝承接
          layer(
            stage: event.toStage,
            path: toPath,
            tier: toTier,
            alpha: pose.toAlpha,
            sx: pose.toSx,
            sy: pose.toSy,
            dy: pose.toDy,
            rotate: 0,
            withAccessories: true,
          ),
        ],
      ),
    );
  }

  Widget _floatingHeirloomMedal({
    required double t,
    required PetStage stage,
    required int tier,
    required double size,
  }) {
    final spring = _springOut(math.max(0, t - 0.55), 8.5, 5.2);
    if (spring <= 0.01) return const SizedBox.shrink();
    return Transform.scale(
      scale: spring.clamp(0.0, 1.15),
      child: Opacity(
        opacity: spring.clamp(0.0, 1.0),
        child: LevelCrestBadge(
          key: const ValueKey('ceremony_floating_medal'),
          stage: stage,
          ascensionTier: tier,
          size: size,
        ),
      ),
    );
  }
}

/// 每套分镜的形态叠化窗口与铭牌浮现时机（单位：秒）
class _ActTiming {
  const _ActTiming({
    required this.morphStart,
    required this.morphEnd,
    required this.plaqueStart,
  });

  final double morphStart;
  final double morphEnd;
  final double plaqueStart;
}

_ActTiming _timingFor(PromotionAct act) => switch (act) {
      PromotionAct.dawnHatch =>
        const _ActTiming(morphStart: 1.05, morphEnd: 1.47, plaqueStart: 1.75),
      PromotionAct.silkCurrent =>
        const _ActTiming(morphStart: 0.55, morphEnd: 0.97, plaqueStart: 1.60),
      PromotionAct.kilnDarkroom =>
        const _ActTiming(morphStart: 0.68, morphEnd: 1.13, plaqueStart: 1.90),
      PromotionAct.pearlSweep =>
        const _ActTiming(morphStart: 0.55, morphEnd: 0.95, plaqueStart: 1.55),
      PromotionAct.astralOrrery =>
        const _ActTiming(morphStart: 0.65, morphEnd: 1.05, plaqueStart: 1.60),
      PromotionAct.heirloomVault =>
        const _ActTiming(morphStart: 0.65, morphEnd: 1.05, plaqueStart: 1.55),
    };

/// 单个形态的动画姿态（旧 / 新形态各一份）
class _PetPose {
  const _PetPose({
    this.fromAlpha = 1,
    this.fromSx = 1,
    this.fromSy = 1,
    this.fromDy = 0,
    this.fromRotate = 0,
    this.toAlpha = 1,
    this.toSx = 1,
    this.toSy = 1,
    this.toDy = 0,
  });

  final double fromAlpha;
  final double fromSx;
  final double fromSy;
  final double fromDy;
  final double fromRotate;
  final double toAlpha;
  final double toSx;
  final double toSy;
  final double toDy;
}

_PetPose _poseFor(
  PromotionAct act,
  double t,
  double morph,
  double breathe,
) {
  // 活体呼吸位移（定格后持续）
  final breathDy = (breathe - 0.5) * 8;
  switch (act) {
    case PromotionAct.dawnHatch:
      // 瓷蛋阻尼衰减摇摆 → 雏雀阻尼弹簧蹦出
      final spring = _springOut(math.max(0, t - 1.05), 9.5, 5.8);
      final toScale = 0.78 + spring * 0.22;
      final hatchT = math.max(0, t - 1.05);
      final wingFlap =
          math.sin(hatchT * 10) * math.exp(-hatchT * 2.5) * 0.045;
      return _PetPose(
        fromAlpha: 1 - morph,
        fromRotate: math.sin(t * 9.5) *
            0.16 *
            math.exp(-t * 0.65) *
            (1 - morph),
        fromSx: 1 + morph * 0.08,
        fromSy: 1 + morph * 0.08,
        toAlpha: morph,
        toSx: toScale * (1 - wingFlap),
        toSy: toScale * (1 + wingFlap),
        toDy: breathDy,
      );

    case PromotionAct.silkCurrent:
      // 抛物线腾空 → 半空柔光叠化 → 落地呆毛回弹收敛
      final jump = (t / 1.35).clamp(0.0, 1.0);
      final airY = -math.sin(
            Curves.easeInOutCubic.transform(jump) * math.pi,
          ) *
          84;
      final stretch = math.sin(jump * math.pi) * 0.09;
      final landBreathe = t > 1.35 ? breathDy : 0.0;
      return _PetPose(
        fromAlpha: 1 - morph,
        fromSx: 1 - stretch,
        fromSy: 1 + stretch,
        fromDy: airY + landBreathe,
        toAlpha: morph,
        toSx: 1 - stretch * 0.6,
        toSy: 1 + stretch * 0.6,
        toDy: airY + landBreathe,
      );

    case PromotionAct.kilnDarkroom:
      // 暗房沉降 + 液态流釉波自下而上漫过身体完成窑变
      final floatY = math.sin(t * 2.1) * 3.5;
      return _PetPose(
        fromAlpha: 1 - morph,
        toAlpha: morph,
        fromDy: floatY,
        toDy: floatY,
      );

    case PromotionAct.pearlSweep:
      final enter = Curves.easeOutQuint.transform((t / 1.25).clamp(0.0, 1.0));
      final scale = 0.94 + enter * 0.06;
      final floatY = math.sin(t * 2) * 3 + breathDy * 0.5;
      return _PetPose(
        fromAlpha: 1 - morph,
        fromSx: scale,
        fromSy: scale,
        fromDy: floatY,
        toAlpha: morph,
        toSx: scale,
        toSy: scale,
        toDy: floatY,
      );

    case PromotionAct.astralOrrery:
      // 失重轻浮 + 双倾角星轨展开
      final enter = Curves.easeOutQuint.transform((t / 1.25).clamp(0.0, 1.0));
      final floatY = -enter * 16 + math.sin(t * 2.2) * 5.5;
      return _PetPose(
        fromAlpha: 1 - morph,
        toAlpha: morph,
        fromDy: floatY,
        toDy: floatY,
      );

    case PromotionAct.heirloomVault:
      // 现代典藏展柜定格：新形态带极轻弹簧落位
      final settle = _springOut(math.max(0, t - 0.65), 7.5, 6.0);
      final scale = 0.94 + settle * 0.06;
      final floatY = math.sin(t * 2) * 3 + breathDy * 0.4;
      return _PetPose(
        fromAlpha: 1 - morph,
        toAlpha: morph,
        toSx: scale,
        toSy: scale,
        fromDy: floatY,
        toDy: floatY,
      );
  }
}

/// 二阶阻尼弹簧（欠阻尼回摆后收敛）
double _springOut(double t, double freq, double damp) {
  if (t <= 0) return 0;
  return 1 - math.exp(-damp * t) * math.cos(freq * t);
}

/// 晋升铭牌：3D 实体勋章 + 阶段标题 + 能力标签 + 双按钮
class _CeremonyPlaque extends StatelessWidget {
  const _CeremonyPlaque({
    required this.event,
    required this.petName,
    required this.act,
    required this.toPath,
    required this.toTier,
    required this.onDismiss,
    required this.onOpenArchive,
  });

  final PetPromotionEvent event;
  final String petName;
  final PromotionAct act;
  final int toPath;
  final int toTier;
  final VoidCallback onDismiss;
  final VoidCallback onOpenArchive;

  @override
  Widget build(BuildContext context) {
    final kindLabel = event.isReplay
        ? '重温晋升演出'
        : (event.isStageChange ? '阶段晋升' : '阶位晋升');
    return FrostedSurface(
      borderRadius: 28,
      opacity: 0.94,
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LevelCrestBadge(
                key: const ValueKey('ceremony_plaque_medal'),
                stage: event.toStage,
                evolutionPath: toPath,
                ascensionTier: toTier,
                size: 46,
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: const BoxDecoration(
                            color: DirectionATokens.warmAmber,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '$kindLabel · $petName',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              letterSpacing: 0.4,
                              color: DirectionATokens.mutedStone,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          act.styleLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w500,
                            color: DirectionATokens.warmAmber
                                .withValues(alpha: 0.85),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 7),
                    Text(
                      event.headline,
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(fontSize: 22),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Text(
            event.narration,
            style: const TextStyle(
              fontSize: 12.5,
              height: 1.55,
              color: DirectionATokens.charcoalSub,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              for (final tag in event.abilityTags)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: DirectionATokens.warmAmberSoft,
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(
                      color: DirectionATokens.warmAmber.withValues(alpha: 0.22),
                    ),
                  ),
                  child: Text(
                    tag,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: DirectionATokens.warmAmber,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const ValueKey('promotion_archive_button'),
                  onPressed: onOpenArchive,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    side: const BorderSide(color: DirectionATokens.subtleLine),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                  child: const Text(
                    '成长档案',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: DirectionATokens.graphiteInk,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  key: const ValueKey('promotion_accept_button'),
                  onPressed: onDismiss,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    backgroundColor: DirectionATokens.graphiteInk,
                    foregroundColor: DirectionATokens.canvasPorcelain,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                  child: const Text(
                    '收下',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 分镜氛围层：前 / 后两层由同一绘制器按 [foreground] 分工，
/// 让星轨、扫光与流釉波能自然地前后包住宠物本体。
class _CeremonyAtmospherePainter extends CustomPainter {
  _CeremonyAtmospherePainter({
    required this.act,
    required this.t,
    required this.breathe,
    required this.darkAmount,
    required this.petCenter,
    required this.foreground,
  });

  final PromotionAct act;
  final double t;
  final double breathe;
  final double darkAmount;

  /// 与真实宠物本体对齐的视觉中心（全屏坐标）
  final Offset petCenter;
  final bool foreground;

  static const Color _amber = DirectionATokens.warmAmber;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final center = petCenter;
    final unit = math.min(size.width, size.height) / 420;

    if (!foreground) {
      _paintBase(canvas, rect);
      switch (act) {
        case PromotionAct.dawnHatch:
          _paintDawnGlow(canvas, rect, center, unit);
        case PromotionAct.silkCurrent:
          _paintSilkCurrent(canvas, center, unit);
        case PromotionAct.kilnDarkroom:
          _paintDarkroom(canvas, rect, center, unit);
        case PromotionAct.pearlSweep:
          _paintPearlHalo(canvas, center, unit);
        case PromotionAct.astralOrrery:
          _paintOrbits(canvas, center, unit, front: false);
        case PromotionAct.heirloomVault:
          _paintHeirloomWheel(canvas, center, unit);
      }
      return;
    }

    switch (act) {
      case PromotionAct.kilnDarkroom:
        _paintGlazeWave(canvas, center, unit);
      case PromotionAct.pearlSweep:
        _paintPearlSweep(canvas, size, center);
      case PromotionAct.astralOrrery:
        _paintOrbits(canvas, center, unit, front: true);
      case PromotionAct.dawnHatch:
      case PromotionAct.silkCurrent:
      case PromotionAct.heirloomVault:
        break;
    }
  }

  void _paintBase(Canvas canvas, Rect rect) {
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(0, -0.34),
          radius: 1.15,
          colors: [
            DirectionATokens.canvasTop,
            DirectionATokens.canvasPorcelain,
            DirectionATokens.warmMist,
          ],
          stops: [0.0, 0.55, 1.0],
        ).createShader(rect),
    );
  }

  // LV.2 晨光破壳：暖晨光晕由弱渐强，再柔雾沉降
  void _paintDawnGlow(Canvas canvas, Rect rect, Offset center, double unit) {
    final bloom = math.sin(
      ((t - 0.65) / 1.1).clamp(0.0, 1.0) * math.pi,
    );
    final radius = 240 * unit;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          colors: [
            const Color(0xFFFFE8C2).withValues(alpha: 0.14 + bloom * 0.55),
            _amber.withValues(alpha: bloom * 0.13),
            _amber.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );
    // 晨光中缓慢上浮的暖微尘
    for (var i = 0; i < 7; i++) {
      final phase = i * (math.pi * 2 / 7) + t * 0.6;
      final pos = center +
          Offset(
            math.cos(phase) * (90 + (i % 3) * 18) * unit,
            math.sin(phase) * 62 * unit - t * 8,
          );
      canvas.drawCircle(
        pos,
        (1.6 + (i % 2) * 0.7) * unit,
        Paint()..color = const Color(0xFFF3C38E).withValues(alpha: 0.5),
      );
    }
  }

  // LV.5 丝绸气流：两条渐变半透明玻璃丝绸绕身盘升
  void _paintSilkCurrent(Canvas canvas, Offset center, double unit) {
    final jump = (t / 1.35).clamp(0.0, 1.0);
    final windAlpha = math.sin(jump * math.pi);
    if (windAlpha <= 0.01) return;
    for (var w = 0; w < 2; w++) {
      final path = Path();
      for (var k = 0; k <= 44; k++) {
        final u = k / 44;
        final angle = u * math.pi * 2.4 + t * 5.2 + w * math.pi;
        final radius = (128 - u * 44) * unit;
        final x = center.dx + math.cos(angle) * radius;
        final y = center.dy + (120 - u * 270) * unit;
        if (k == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      final band = Rect.fromLTRB(
        center.dx - 140 * unit,
        center.dy - 150 * unit,
        center.dx + 140 * unit,
        center.dy + 120 * unit,
      );
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = (w == 0 ? 5.5 : 3.0) * unit
          ..strokeCap = StrokeCap.round
          ..shader = LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [
              _amber.withValues(alpha: 0),
              _amber.withValues(alpha: 0.36 * windAlpha),
              Colors.white.withValues(alpha: 0),
            ],
          ).createShader(band),
      );
    }
  }

  // LV.10 棚拍流釉：丝滑沉入深石墨暗房，再柔光提亮回瓷白
  void _paintDarkroom(
    Canvas canvas,
    Rect rect,
    Offset center,
    double unit,
  ) {
    if (darkAmount > 0.005) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            center: const Alignment(0, -0.3),
            radius: 1.0,
            colors: [
              const Color(0xFF2A221C).withValues(alpha: darkAmount * 0.94),
              const Color(0xFF151311).withValues(alpha: darkAmount * 0.97),
              const Color(0xFF0B0A09).withValues(alpha: darkAmount * 0.99),
            ],
            stops: const [0.0, 0.58, 1.0],
          ).createShader(rect),
      );
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            colors: [
              const Color(0xFFF2CEA6).withValues(alpha: 0.22 * darkAmount),
              Colors.transparent,
            ],
          ).createShader(
            Rect.fromCircle(center: center, radius: 220 * unit),
          ),
      );
    }
  }

  // LV.10 自下而上漫过的液态暖琥珀流釉波（绘制在宠物之前之上）
  void _paintGlazeWave(Canvas canvas, Offset center, double unit) {
    final waveP = Curves.easeInOutCubic
        .transform(((t - 0.35) / 1.05).clamp(0.0, 1.0));
    final waveY = center.dy + (165 - waveP * 330) * unit;
    final waveAlpha = math.sin(waveP * math.pi);
    if (waveAlpha <= 0.01) return;

    final band = Rect.fromLTRB(
      center.dx - 160 * unit,
      waveY - 40 * unit,
      center.dx + 160 * unit,
      waveY + 40 * unit,
    );
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(center.dx, waveY),
        width: 292 * unit,
        height: 52 * unit,
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5 * unit
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            _amber.withValues(alpha: 0),
            const Color(0xFFF7C98A).withValues(alpha: 0.75 * waveAlpha),
            _amber.withValues(alpha: 0),
          ],
        ).createShader(band),
    );
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(center.dx, waveY),
        width: 286 * unit,
        height: 46 * unit,
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 18 * unit
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 14 * unit)
        ..color = _amber.withValues(alpha: 0.18 * waveAlpha),
    );
  }

  // LV.15 珠光扫面：多层呼吸珠光微光晕
  void _paintPearlHalo(Canvas canvas, Offset center, double unit) {
    final haloIn = Curves.easeOutQuint
        .transform(((t - 0.35) / 1.1).clamp(0.0, 1.0));
    final breath = 0.88 + breathe * 0.12;
    canvas.drawCircle(
      center,
      198 * unit,
      Paint()
        ..shader = RadialGradient(
          colors: [
            const Color(0xFFFFF0D6).withValues(alpha: 0.55 * haloIn * breath),
            _amber.withValues(alpha: 0.12 * haloIn * breath),
            _amber.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.65, 1.0],
        ).createShader(
          Rect.fromCircle(center: center, radius: 198 * unit),
        ),
    );
    for (final ring in const [148.0, 164.0]) {
      canvas.drawCircle(
        center,
        (ring + (1 - haloIn) * 20) * unit,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6 * unit
          ..color = _amber.withValues(alpha: 0.24 * haloIn * breath),
      );
    }
  }

  // LV.15 宽幅 45° 柔焦珍珠母贝暖金扫光（绘制在宠物之上）
  void _paintPearlSweep(Canvas canvas, Size size, Offset center) {
    final sweep = Curves.easeInOutCubic.transform((t / 1.55).clamp(0.0, 1.0));
    if (sweep <= 0 || sweep >= 1) return;
    final bandWidth = size.width * 0.24;
    final bandHeight = size.height * 1.5;
    canvas.save();
    canvas.translate(-size.width * 0.5 + sweep * size.width * 2.0, center.dy);
    canvas.rotate(0.48);
    final band = Rect.fromCenter(
      center: Offset.zero,
      width: bandWidth,
      height: bandHeight,
    );
    canvas.drawRect(
      band,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            Colors.white.withValues(alpha: 0),
            const Color(0xFFFFF8EC).withValues(alpha: 0.68),
            const Color(0xFFEBAC6C).withValues(alpha: 0.26),
            Colors.white.withValues(alpha: 0),
          ],
          stops: const [0.0, 0.45, 0.58, 1.0],
        ).createShader(band),
    );
    canvas.restore();
  }

  // LV.20 双倾角 3D 透视玻璃星轨（后 / 前两半分别绘制）
  void _paintOrbits(
    Canvas canvas,
    Offset center,
    double unit, {
    required bool front,
  }) {
    final enter = Curves.easeOutQuint.transform((t / 1.25).clamp(0.0, 1.0));
    if (enter <= 0.01) return;

    final specs = <({double tilt, double dir, Color color})>[
      (tilt: -0.38, dir: 1, color: _amber.withValues(alpha: front ? 0.56 : 0.34)),
      (
        tilt: 0.38,
        dir: -1,
        color: DirectionATokens.graphiteInk
            .withValues(alpha: front ? 0.28 : 0.18),
      ),
    ];

    for (final spec in specs) {
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(spec.tilt);
      final orbit = Rect.fromCenter(
        center: Offset.zero,
        width: 356 * unit * enter,
        height: 108 * unit * enter,
      );
      canvas.drawArc(
        orbit,
        front ? 0 : math.pi,
        math.pi,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0 * unit
          ..color = spec.color,
      );

      // 柔光拖尾光点（只在对应半环出现，形成前后景深）
      const twoPi = math.pi * 2;
      final rawAngle = spec.dir * t * 1.65 + (spec.tilt > 0 ? 4.2 : 1.1);
      final angle = ((rawAngle % twoPi) + twoPi) % twoPi;
      final isFront = angle < math.pi;
      if (isFront == front && enter > 0.4) {
        final bx = math.cos(angle) * 178 * unit * enter;
        final by = math.sin(angle) * 54 * unit * enter;
        final glowRect = Rect.fromCircle(
          center: Offset(bx, by),
          radius: 14 * unit,
        );
        canvas.drawCircle(
          Offset(bx, by),
          14 * unit,
          Paint()
            ..shader = RadialGradient(
              colors: [
                const Color(0xFFFFE8C4).withValues(alpha: 0.95),
                _amber.withValues(alpha: 0.55),
                _amber.withValues(alpha: 0.0),
              ],
              stops: const [0.0, 0.45, 1.0],
            ).createShader(glowRect),
        );
      }
      canvas.restore();
    }
  }

  // LV.30 现代典藏：24 道精密刻度的拉丝香槟金表盘光轮
  void _paintHeirloomWheel(Canvas canvas, Offset center, double unit) {
    final enter = Curves.easeOutQuint.transform((t / 1.2).clamp(0.0, 1.0));
    if (enter <= 0.01) return;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(t * 0.14);
    canvas.drawCircle(
      Offset.zero,
      166 * unit * enter,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8 * unit
        ..color = _amber.withValues(alpha: 0.34 * enter),
    );
    canvas.drawCircle(
      Offset.zero,
      146 * unit * enter,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2 * unit
        ..color = DirectionATokens.graphiteInk.withValues(alpha: 0.12 * enter),
    );
    for (var i = 0; i < 24; i++) {
      final angle = i / 24 * math.pi * 2;
      final major = i % 6 == 0;
      final r1 = (major ? 148 : 155) * unit * enter;
      final r2 = 166 * unit * enter;
      canvas.drawLine(
        Offset(math.cos(angle) * r1, math.sin(angle) * r1),
        Offset(math.cos(angle) * r2, math.sin(angle) * r2),
        Paint()
          ..strokeWidth = (major ? 2.4 : 1.3) * unit
          ..color = major
              ? _amber.withValues(alpha: 0.72 * enter)
              : DirectionATokens.graphiteInk
                  .withValues(alpha: 0.22 * enter),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CeremonyAtmospherePainter oldDelegate) =>
      oldDelegate.act != act ||
      oldDelegate.t != t ||
      oldDelegate.breathe != breathe ||
      oldDelegate.darkAmount != darkAmount ||
      oldDelegate.petCenter != petCenter ||
      oldDelegate.foreground != foreground;
}
