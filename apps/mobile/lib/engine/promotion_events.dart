import '../protocol/growth_catalog.dart';
import '../protocol/models.dart';

// 晋升事件检测（纯函数，便于单测）：阶段跃迁优先，其次为阶位晋升
class PetPromotionEvent {
  const PetPromotionEvent({
    required this.fromStage,
    required this.toStage,
    required this.fromTier,
    required this.toTier,
    required this.evolutionPath,
    this.fromEvolutionPath = 0,
    this.isReplay = false,
  });

  final PetStage fromStage;
  final PetStage toStage;
  final int fromTier;
  final int toTier;

  /// 晋升后的窑变路径（回放时用于渲染新形态）
  final int evolutionPath;

  /// 晋升前的窑变路径（阶段跃迁时通常沿用同一路径）
  final int fromEvolutionPath;

  /// 由成长档案「重温晋升演出」触发的回放，不改变任何状态
  final bool isReplay;

  bool get isStageChange => toStage.index > fromStage.index;
  bool get isAscensionOnly => !isStageChange;

  String get headline {
    if (isReplay) {
      if (toStage == PetStage.adult && toTier > 0) {
        return '重温 · ${GrowthCatalog.tierName(toTier)}';
      }
      return toStage == PetStage.adult
          ? '重温 · ${GrowthCatalog.pathName(evolutionPath)}'
          : '重温 · ${GrowthCatalog.stageName(toStage.riveIndex)}';
    }
    if (isStageChange) {
      return switch (toStage) {
        PetStage.baby => '破壳 · 初生雏雀',
        PetStage.teen => '振羽 · 少年团雀',
        PetStage.adult => '窑变 · ${GrowthCatalog.pathName(evolutionPath)}',
        PetStage.egg => '沉睡 · 暖釉瓷蛋',
      };
    }
    return '器成 · ${GrowthCatalog.tierName(toTier)}';
  }

  String get narration {
    if (isStageChange) {
      return switch (toStage) {
        PetStage.baby => '瓷蛋裂开一线暖光，糯米探出湿漉漉的圆眼，第一次认真看着你。',
        PetStage.teen => '呆毛悄悄长了出来，它开始学着自己安排一整天的安静日程。',
        PetStage.adult =>
          '釉色在窑火里慢慢定形。${GrowthCatalog.pathName(evolutionPath)}，是这段相处留下的样子。',
        PetStage.egg => '它把小小的心跳收拢回瓷壳里，安静地等你。',
      };
    }
    return switch (toTier) {
      1 => '釉面浮起一层温润的暖琥珀光，照料与陪伴开始留下可见的痕迹。',
      2 => '器韵初成，它可以沿着已解锁的窑变图鉴，重新选择自己的样子。',
      _ => '器物终有传世时。它记得每一次投喂、每一次深夜拍板，也记得你一直在。',
    };
  }

  List<String> get abilityTags {
    if (isStageChange) {
      return switch (toStage) {
        PetStage.baby => const ['破壳初见', '撒娇轻蹭', '心情共鸣'],
        PetStage.teen => const ['单缕呆毛', '更长日程', '连击撒娇'],
        PetStage.adult => const ['窑变成年', '成长档案', '阶位光韵'],
        PetStage.egg => const ['暖釉沉睡'],
      };
    }
    return switch (toTier) {
      1 => const ['釉华光韵', '暖琥珀微光'],
      2 => const ['窑变重塑', '器灵微星尘'],
      _ => const ['传世光晕', '全图鉴共鸣'],
    };
  }
}

/// 从前后两份档案检测是否需要播放晋升演出；无变化返回 null
PetPromotionEvent? detectPetPromotion(PetProfile previous, PetProfile next) {
  final stageUp = next.stage.index > previous.stage.index;
  final tierUp = next.ascensionTier > previous.ascensionTier;
  if (!stageUp && !tierUp) return null;
  return PetPromotionEvent(
    fromStage: previous.stage,
    toStage: next.stage,
    fromTier: previous.ascensionTier,
    toTier: next.ascensionTier,
    evolutionPath: next.evolutionPath,
    fromEvolutionPath: previous.evolutionPath,
  );
}

/// 构造「重温晋升演出」事件：回放到当前形态的前一个形态，
/// 让成长档案能精准重放对应阶位的那一套专属分镜。
PetPromotionEvent buildReplayPromotion(PetProfile current) {
  final (fromStage, fromTier) = switch (current.stage) {
    PetStage.egg => (PetStage.egg, current.ascensionTier),
    PetStage.baby => (PetStage.egg, current.ascensionTier),
    PetStage.teen => (PetStage.baby, current.ascensionTier),
    PetStage.adult => current.ascensionTier == 0
        ? (PetStage.teen, 0)
        : (PetStage.adult, current.ascensionTier - 1),
  };
  return PetPromotionEvent(
    fromStage: fromStage,
    toStage: current.stage,
    fromTier: fromTier,
    toTier: current.ascensionTier,
    evolutionPath: current.evolutionPath,
    fromEvolutionPath: current.evolutionPath,
    isReplay: true,
  );
}
