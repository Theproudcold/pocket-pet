import '../pet_ceramic_painter.dart';

/// 宠物舞台专属克制光效事件类型（全部遵循方向 A 暖琥珀 + 象牙柔光 + 仅高危朱红色系）
enum PetFxKind {
  tap,
  comboTap,
  feed,
  clean,
  heal,
  coinReward,
  levelUp,
  alert,
  highRiskAlert,
  syncPulse,
  dressUp,
}

/// 宠物舞台可演绎的物理互动与自主随机动作（与背屏 PetReactionKind 对齐并扩展桌面/移动随机生活动作）
enum PetReactionKind {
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
  stretch,
  dance,
  roll,
  bow,
  fluff,
  peek,
  yawn,
  doze,
  sneeze,
  hum,
  flutter,
  lookAround,
  wander,
  ponder,
  nuzzle,
  twirl,
}

/// 外部状态机或自主动作触发的舞台一次性反应载荷
class PetFxTrigger {
  const PetFxTrigger({
    required this.kind,
    required this.id,
    this.caption,
    this.reaction,
    this.faceOverride,
    this.faceDurationMs = 1050,
    this.showFxOverlay = true,
  });

  final PetFxKind kind;
  final int id;
  final String? caption;
  final PetReactionKind? reaction;
  final PetFaceOverride? faceOverride;
  final int faceDurationMs;

  /// 是否播放扩散光环粒子；自主随机动作可置为 false，保持方向 A 轻盈安静
  final bool showFxOverlay;
}
