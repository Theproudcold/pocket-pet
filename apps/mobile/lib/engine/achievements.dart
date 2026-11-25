import '../protocol/models.dart';

/// 单枚日常轻成就定义（纯快照推导，三币赏金对齐 protocol/models.dart 唯一真相源）
class PetAchievement {
  const PetAchievement({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.unlocked,
    this.rewardCoins = 0,
    this.rewardShards = 0,
    this.rewardStamps = 0,
    this.claimed = false,
  });

  final String id;
  final String title;
  final String subtitle;
  final bool unlocked;
  final int rewardCoins;
  final int rewardShards;
  final int rewardStamps;
  final bool claimed;

  /// 已达成但尚未领取赏金
  bool get claimable =>
      unlocked &&
      !claimed &&
      (rewardCoins > 0 || rewardShards > 0 || rewardStamps > 0);
}

/// 根据当前快照计算全部 12 枚日常与进阶轻成就状态（成长档案、商场赏金与客厅提醒共用唯一真相源）
List<PetAchievement> evaluateAchievements(PocketPetSnapshot snapshot) {
  final pet = snapshot.pet;
  final claimed = pet.claimedAchievements.toSet();
  final uniquePostcards =
      snapshot.postcards.map((e) => e.destinationId).toSet().length;
  PetAchievement item({
    required String id,
    required String title,
    required String subtitle,
    required bool unlocked,
  }) {
    final bundle = achievementRewardBundles[id];
    return PetAchievement(
      id: id,
      title: title,
      subtitle: subtitle,
      unlocked: unlocked,
      rewardCoins: bundle?.coins ?? (achievementRewards[id] ?? 0),
      rewardShards: bundle?.kilnShards ?? 0,
      rewardStamps: bundle?.travelStamps ?? 0,
      claimed: claimed.contains(id),
    );
  }

  return [
    item(
      id: 'first_care',
      title: '初遇照料',
      subtitle: '完成第一次抚摸或日常照料',
      unlocked: pet.growthTraits.careCount >= 1,
    ),
    item(
      id: 'combo_25',
      title: '连击 ×25',
      subtitle: '单轮互动连击达到 25 次',
      unlocked: pet.maxTapCombo >= 25,
    ),
    item(
      id: 'adult_kiln',
      title: '窑变初成',
      subtitle: '陪伴釉丸成长至成年窑变阶段',
      unlocked: pet.stage == PetStage.adult,
    ),
    item(
      id: 'travel_card',
      title: '旅途拾光',
      subtitle: '收到第一张出游纪念明信片',
      unlocked: snapshot.postcards.isNotEmpty,
    ),
    item(
      id: 'ai_partner',
      title: '并肩拍板',
      subtitle: '完成一次 AI 决策拍板或伴工日程',
      unlocked: pet.growthTraits.workCount >= 1,
    ),
    item(
      id: 'tier_spirit',
      title: '器灵破境',
      subtitle: '达到 LV.20 器灵阶位解锁免费窑变重塑',
      unlocked: pet.ascensionTier >= 2,
    ),
    item(
      id: 'streak_7',
      title: '七日暖灶',
      subtitle: '连续每日暖灶签到满 7 天',
      unlocked: pet.checkInStreak >= 7,
    ),
    item(
      id: 'combo_99',
      title: '满格心动',
      subtitle: '单轮互动连击达到 99 次',
      unlocked: pet.maxTapCombo >= 99,
    ),
    item(
      id: 'postcard_6',
      title: '山海行囊',
      subtitle: '收集 6 个不同目的地的旅途明信片',
      unlocked: uniquePostcards >= 6,
    ),
    item(
      id: 'paths_all',
      title: '四相窑变',
      subtitle: '集齐全部 4 条成年窑变图鉴形态',
      unlocked: pet.unlockedPaths.length >= 4,
    ),
    item(
      id: 'work_25',
      title: '默契搭档',
      subtitle: '累计完成 25 次伴工日程或 AI 拍板',
      unlocked: pet.growthTraits.workCount >= 25,
    ),
    item(
      id: 'tier_master',
      title: '传世器韵',
      subtitle: '达到 LV.30 传世阶位，历久弥新',
      unlocked: pet.ascensionTier >= 3,
    ),
  ];
}

/// 对比前后快照，返回本次状态变更刚刚解锁的新成就列表
List<PetAchievement> detectNewlyUnlockedAchievements(
  PocketPetSnapshot prev,
  PocketPetSnapshot next,
) {
  final prevUnlocked = {
    for (final item in evaluateAchievements(prev))
      if (item.unlocked) item.id,
  };
  return evaluateAchievements(next)
      .where((item) => item.unlocked && !prevUnlocked.contains(item.id))
      .toList(growable: false);
}
