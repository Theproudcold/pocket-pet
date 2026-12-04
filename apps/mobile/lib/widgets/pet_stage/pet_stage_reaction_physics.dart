import 'dart:math' as math;

import '../pet_roam_motion.dart';
import 'pet_stage_models.dart';

/// 宠物反应动作在单帧上的位置、旋转与弹性缩放变换参数（纯数值模型）
class PetReactionTransform {
  const PetReactionTransform({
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

/// 查询每种交互与自主随机动作对应的挤压动画时长（毫秒）
int petReactionDurationMs(PetReactionKind reaction) {
  return switch (reaction) {
    PetReactionKind.doze => 2050,
    PetReactionKind.lookAround => 1900,
    PetReactionKind.wander => PetWanderReactionEvaluator.durationMs,
    PetReactionKind.hum => 1800,
    PetReactionKind.ponder => 1700,
    PetReactionKind.yawn => 1550,
    PetReactionKind.nuzzle => 1450,
    PetReactionKind.flutter => 1350,
    PetReactionKind.twirl => 1150,
    PetReactionKind.stretch => 1050,
    PetReactionKind.sneeze => 1050,
    PetReactionKind.dance => 1020,
    PetReactionKind.roll => 940,
    PetReactionKind.fluff => 880,
    PetReactionKind.bow => 860,
    PetReactionKind.peek => 900,
    _ => 660,
  };
}

/// 纯函数解算指定反应动作在归一化进度 [progress]（0~1）下的挤压位移与旋转参数
PetReactionTransform computePetReactionTransform({
  required PetReactionKind reaction,
  required double progress,
  double wanderDirSign = 1.0,
}) {
  final t = progress;
  if (t <= 0 || t >= 1) return const PetReactionTransform();
  final decay = 1.0 - t;
  return switch (reaction) {
    PetReactionKind.headpat => PetReactionTransform(
      dy: math.sin(t * math.pi) * 9.0 * decay,
      sx: 1.0 + math.sin(t * math.pi * 2) * 0.10 * decay,
      sy: 1.0 - math.sin(t * math.pi * 2) * 0.12 * decay,
    ),
    PetReactionKind.cheekLeft => PetReactionTransform(
      dx: math.sin(t * math.pi * 1.5) * 11.0 * decay,
      rotate: math.sin(t * math.pi * 1.5) * 0.19 * decay,
      sx: 1.0 - math.sin(t * math.pi) * 0.04 * decay,
      sy: 1.0 + math.sin(t * math.pi) * 0.04 * decay,
    ),
    PetReactionKind.cheekRight => PetReactionTransform(
      dx: -math.sin(t * math.pi * 1.5) * 11.0 * decay,
      rotate: -math.sin(t * math.pi * 1.5) * 0.19 * decay,
      sx: 1.0 - math.sin(t * math.pi) * 0.04 * decay,
      sy: 1.0 + math.sin(t * math.pi) * 0.04 * decay,
    ),
    PetReactionKind.belly => PetReactionTransform(
      dy: -math.sin(t * math.pi) * 10.0 * decay,
      sx: 1.0 + math.sin(t * math.pi * 2.4) * 0.13 * decay,
      sy: 1.0 - math.sin(t * math.pi * 2.4) * 0.13 * decay,
    ),
    PetReactionKind.hop || PetReactionKind.coin => PetReactionTransform(
      dy: -math.sin(t * math.pi) * 26.0,
      rotate: math.sin(t * math.pi * 2) * -0.09 * decay,
      sx: 1.0 - math.sin(t * math.pi) * 0.06,
      sy: 1.0 + math.sin(t * math.pi) * 0.08,
    ),
    PetReactionKind.spin => PetReactionTransform(
      dy: -math.sin(t * math.pi) * 24.0,
      rotate: math.sin(t * math.pi * 3) * 0.24 * decay,
      sx: 1.0 + math.sin(t * math.pi) * 0.06,
      sy: 1.0 + math.sin(t * math.pi) * 0.06,
    ),
    PetReactionKind.purr => PetReactionTransform(
      dx: math.sin(t * math.pi * 3) * 6.0 * decay,
      rotate: math.sin(t * math.pi * 3) * 0.13 * decay,
      sx: 1.0 + math.sin(t * math.pi) * 0.05,
      sy: 1.0 - math.sin(t * math.pi) * 0.04,
    ),
    PetReactionKind.toss => PetReactionTransform(
      dy: -math.sin(t * math.pi) * 38.0,
      rotate: math.sin(t * math.pi * 2) * 0.11 * decay,
      sx: 1.0 - math.sin(t * math.pi) * 0.07,
      sy: 1.0 + math.sin(t * math.pi) * 0.10,
    ),
    PetReactionKind.feed => PetReactionTransform(
      dy: math.sin(t * math.pi * 3) * 3.5 * decay,
      sx: 1.0 + math.sin(t * math.pi * 3) * 0.08 * decay,
      sy: 1.0 - math.sin(t * math.pi * 3) * 0.06 * decay,
    ),
    PetReactionKind.clean => PetReactionTransform(
      dx: math.sin(t * math.pi * 4) * 6.5 * decay,
      rotate: math.sin(t * math.pi * 4) * 0.14 * decay,
    ),
    // 伸懒腰：先压扁蓄力再舒展拔高回落
    PetReactionKind.stretch => PetReactionTransform(
      dy: (t < 0.35
          ? math.sin(t / 0.35 * math.pi) * 7.0
          : -math.sin((t - 0.35) / 0.65 * math.pi) * 14.0),
      sx: t < 0.35
          ? 1.0 + math.sin(t / 0.35 * math.pi) * 0.12
          : 1.0 - math.sin((t - 0.35) / 0.65 * math.pi) * 0.09,
      sy: t < 0.35
          ? 1.0 - math.sin(t / 0.35 * math.pi) * 0.11
          : 1.0 + math.sin((t - 0.35) / 0.65 * math.pi) * 0.15,
    ),
    // 开心小舞步：三拍左右轻快摇摆配交替小弹跳
    PetReactionKind.dance => PetReactionTransform(
      dx: math.sin(t * math.pi * 3) * 10.5 * (0.4 + 0.6 * decay),
      dy: -math.sin(t * math.pi * 3).abs() * 14.0,
      rotate: math.sin(t * math.pi * 3) * 0.16 * (0.4 + 0.6 * decay),
      sx: 1.0 + math.cos(t * math.pi * 6) * 0.05 * decay,
      sy: 1.0 - math.cos(t * math.pi * 6) * 0.05 * decay,
    ),
    // 俏皮打滚：轻跃侧倾翻滚再Q弹回正
    PetReactionKind.roll => PetReactionTransform(
      dx: math.sin(t * math.pi * 2) * 15.0 * decay,
      dy: -math.sin(t * math.pi) * 18.0,
      rotate: math.sin(t * math.pi) * 0.56 * (t < 0.5 ? 1.0 : -0.45),
      sx: 1.0 + math.sin(t * math.pi * 2) * 0.07 * decay,
      sy: 1.0 - math.sin(t * math.pi * 2) * 0.06 * decay,
    ),
    // 礼貌鞠躬：优雅前倾顿首再轻快抬头
    PetReactionKind.bow => PetReactionTransform(
      dy: math.sin(t * math.pi) * 11.0,
      rotate: math.sin(t * math.pi) * 0.22,
      sx: 1.0 + math.sin(t * math.pi) * 0.06,
      sy: 1.0 - math.sin(t * math.pi) * 0.09,
    ),
    // 蓬松抖羽毛：高频轻颤抖松，尾段嘭一下蓬开
    PetReactionKind.fluff => PetReactionTransform(
      dx: t < 0.65 ? math.sin(t * math.pi * 10) * 5.2 * (1.0 - t) : 0,
      rotate: t < 0.65 ? math.sin(t * math.pi * 10) * 0.12 * (1.0 - t) : 0,
      sx: t >= 0.65
          ? 1.0 + math.sin((t - 0.65) / 0.35 * math.pi) * 0.13
          : 1.0,
      sy: t >= 0.65
          ? 1.0 + math.sin((t - 0.65) / 0.35 * math.pi) * 0.11
          : 1.0,
    ),
    // 好奇探头张望：左右微倾探看
    PetReactionKind.peek => PetReactionTransform(
      dx: math.sin(t * math.pi * 2) * 12.0,
      dy: -math.sin(t * math.pi) * 7.0,
      rotate: math.sin(t * math.pi * 2) * 0.15,
      sx: 1.0 - math.sin(t * math.pi) * 0.03,
      sy: 1.0 + math.sin(t * math.pi) * 0.05,
    ),
    // 犯困大哈欠：缓慢吸气舒展张嘴，再慵懒软糯回落
    PetReactionKind.yawn => PetReactionTransform(
      dy: t < 0.55
          ? -math.sin((t / 0.55) * math.pi * 0.5) * 9.0
          : -math.cos(((t - 0.55) / 0.45) * math.pi * 0.5) * 9.0 +
              math.sin(((t - 0.55) / 0.45) * math.pi) * 4.0,
      rotate: math.sin(t * math.pi) * -0.08,
      sx: 1.0 - math.sin(t * math.pi) * 0.06,
      sy: 1.0 + math.sin(t * math.pi) * 0.12,
    ),
    // 打盹小憩：缓慢低头两次点头犯困，尾段 0.72 起忽然小惊醒弹回
    PetReactionKind.doze => () {
      if (t < 0.72) {
        final p = t / 0.72;
        final nod = math.sin(p * math.pi * 2).abs();
        return PetReactionTransform(
          dy: 6.0 * p + nod * 6.5,
          rotate: 0.13 * p + nod * 0.09,
          sx: 1.0 + 0.05 * p,
          sy: 1.0 - 0.07 * p,
        );
      }
      final wake = (t - 0.72) / 0.28;
      return PetReactionTransform(
        dy: -math.sin(wake * math.pi) * 14.0,
        rotate: -math.sin(wake * math.pi * 2) * 0.08 * (1 - wake),
        sx: 1.0 - math.sin(wake * math.pi) * 0.05,
        sy: 1.0 + math.sin(wake * math.pi) * 0.09,
      );
    }(),
    // 小喷嚏：0~0.44 吸气缩紧微微发颤，0.44~1.0 啊啾一声猛然弹出再 Q 弹复位
    PetReactionKind.sneeze => () {
      if (t < 0.44) {
        final p = t / 0.44;
        return PetReactionTransform(
          dx: math.sin(p * math.pi * 8) * 1.8 * p,
          dy: -5.5 * p,
          rotate: -0.11 * p,
          sx: 1.0 - 0.08 * p,
          sy: 1.0 + 0.08 * p,
        );
      }
      final p = (t - 0.44) / 0.56;
      final impulse = math.sin(p * math.pi) * (1.0 - p * 0.45);
      return PetReactionTransform(
        dx: -impulse * 11.0,
        dy: impulse * 12.0,
        rotate: impulse * 0.26,
        sx: 1.0 + impulse * 0.16,
        sy: 1.0 - impulse * 0.14,
      );
    }(),
    // 哼着小曲：四拍柔和左右摇摆配轻盈小律动
    PetReactionKind.hum => PetReactionTransform(
      dx: math.sin(t * math.pi * 4) * 8.5 * math.sin(t * math.pi),
      dy: -math.sin(t * math.pi * 4).abs() * 6.5 * math.sin(t * math.pi),
      rotate: math.sin(t * math.pi * 4) * 0.14 * math.sin(t * math.pi),
      sx: 1.0 + math.cos(t * math.pi * 8) * 0.035 * decay,
      sy: 1.0 - math.cos(t * math.pi * 8) * 0.035 * decay,
    ),
    // 扑棱小飞：先微蹲蓄力，再连拍短翼原地悬空轻浮，柔和落地回弹
    PetReactionKind.flutter => () {
      if (t < 0.18) {
        final p = t / 0.18;
        return PetReactionTransform(
          dy: math.sin(p * math.pi) * 6.0,
          sx: 1.0 + math.sin(p * math.pi) * 0.10,
          sy: 1.0 - math.sin(p * math.pi) * 0.10,
        );
      }
      final air = (t - 0.18) / 0.82;
      final lift = math.sin(air * math.pi);
      final flap = math.sin(air * math.pi * 10);
      return PetReactionTransform(
        dx: math.sin(air * math.pi * 2) * 5.0 * lift,
        dy: -(lift * 24.0 + flap.abs() * 4.5 * lift),
        rotate: flap * 0.06 * lift,
        sx: 1.0 + flap * 0.045 * lift,
        sy: 1.0 - flap * 0.04 * lift,
      );
    }(),
    // 好奇东张西望：先向左倾看，再向右倾看，最后轻快回正
    PetReactionKind.lookAround => () {
      final wave = math.sin(t * math.pi * 2) * math.sin(t * math.pi);
      return PetReactionTransform(
        dx: wave * 11.0,
        dy: -math.sin(t * math.pi * 2).abs() * 4.0,
        rotate: wave * 0.13,
        sx: 1.0 - wave.abs() * 0.03,
        sy: 1.0 + wave.abs() * 0.04,
      );
    }(),
    // 客厅/原地小踱步：五段故事化弹性漫步（微蹲蓄力 → 去程 3 小蹦 → 侧边停驻张望 → 回程 3 小蹦 → Q 弹收势）
    PetReactionKind.wander => () {
      final wf = PetWanderReactionEvaluator.evaluate(
        t,
        dirSign: wanderDirSign,
      );
      return PetReactionTransform(
        dx: wf.dx,
        dy: wf.dy,
        rotate: wf.rotate,
        sx: wf.sx,
        sy: wf.sy,
      );
    }(),
    // 歪头沉思发呆：柔和单侧歪头定格片刻，尾段轻点一下头回正
    PetReactionKind.ponder => () {
      final envelope = math.sin(t * math.pi);
      final hold = math.pow(envelope, 0.55).toDouble();
      return PetReactionTransform(
        dx: hold * 5.5,
        dy: -hold * 3.0,
        rotate: hold * 0.21,
        sx: 1.0 - hold * 0.02,
        sy: 1.0 + hold * 0.03,
      );
    }(),
    // 暖心蹭蹭撒娇：柔和下沉伴随甜蜜左右轻蹭
    PetReactionKind.nuzzle => PetReactionTransform(
      dx: math.sin(t * math.pi * 4) * 7.5 * math.sin(t * math.pi),
      dy: math.sin(t * math.pi) * 5.5,
      rotate: math.sin(t * math.pi * 4) * 0.14 * math.sin(t * math.pi),
      sx: 1.0 + math.sin(t * math.pi) * 0.08,
      sy: 1.0 - math.sin(t * math.pi) * 0.06,
    ),
    // 开心旋风转圈：轻盈腾空配顺滑水平压扁翻面错觉，Q 弹落地
    PetReactionKind.twirl => () {
      final spinCos = math.cos(t * math.pi * 2);
      final squeezeX = 0.62 + 0.42 * spinCos.abs();
      return PetReactionTransform(
        dy: -math.sin(t * math.pi) * 24.0,
        rotate: math.sin(t * math.pi * 2) * 0.16,
        sx: squeezeX,
        sy: 1.0 + math.sin(t * math.pi) * 0.09,
      );
    }(),
    PetReactionKind.none => const PetReactionTransform(),
  };
}
