// Pocket Pet 跨端共享数据契约（Dart 实现）
// 与 packages/protocol/types.ts 保持字段和枚举值 1:1 严格一致。

enum PetStage {
  egg('egg', 0),
  baby('baby', 1),
  teen('teen', 2),
  adult('adult', 3);

  const PetStage(this.wireValue, this.riveIndex);
  final String wireValue;
  final int riveIndex;

  static PetStage fromWire(String value) =>
      PetStage.values.firstWhere((e) => e.wireValue == value);
}

enum PetMoodExpression {
  idle('idle', 0),
  happy('happy', 1),
  hungry('hungry', 2),
  sleepy('sleepy', 3),
  sick('sick', 4),
  working('working', 5),
  waitingDecision('waiting_decision', 6),
  listening('listening', 7),
  speaking('speaking', 8);

  const PetMoodExpression(this.wireValue, this.riveIndex);
  final String wireValue;
  final int riveIndex;

  static PetMoodExpression fromWire(String value) =>
      PetMoodExpression.values.firstWhere((e) => e.wireValue == value);
}

enum PetActivityType {
  idle('idle'),
  working('working'),
  studying('studying'),
  traveling('traveling');

  const PetActivityType(this.wireValue);
  final String wireValue;

  static PetActivityType fromWire(String value) =>
      PetActivityType.values.firstWhere((e) => e.wireValue == value);
}

enum DecisionRiskLevel {
  low('low'),
  medium('medium'),
  high('high'),
  critical('critical');

  const DecisionRiskLevel(this.wireValue);
  final String wireValue;

  static DecisionRiskLevel fromWire(String value) =>
      DecisionRiskLevel.values.firstWhere((e) => e.wireValue == value);
}

enum DecisionKind {
  approval('approval'),
  choice('choice');

  const DecisionKind(this.wireValue);
  final String wireValue;

  static DecisionKind fromWire(String value) =>
      DecisionKind.values.firstWhere((e) => e.wireValue == value);
}

/// 配饰提前购支持的支付币种 wire 值（与 TS AccessoryCurrency 严格一致）
const String accessoryCurrencyCoins = 'coins';
const String accessoryCurrencyKilnShards = 'kiln_shards';

/// 单件 3D 配饰的双轨解锁规则（达阶位免费解锁，或用釉币 / 青釉窑晶提前购入）
class AccessoryShopRule {
  const AccessoryShopRule({
    required this.slot,
    required this.value,
    required this.requiredTier,
    required this.price,
    required this.shardPrice,
  });

  /// 'head' | 'face' | 'neck'
  final String slot;
  final int value;
  final int requiredTier;
  final int price;
  final int shardPrice;

  String get key => '$slot:$value';
}

/// 全部 12 件 3D 服饰与微配饰双轨解锁目录（与 packages/protocol/types.ts 严格一致）
const Map<String, AccessoryShopRule> accessoryShopCatalog = {
  'head:1': AccessoryShopRule(slot: 'head', value: 1, requiredTier: 1, price: 120, shardPrice: 6),
  'head:2': AccessoryShopRule(slot: 'head', value: 2, requiredTier: 2, price: 180, shardPrice: 9),
  'head:3': AccessoryShopRule(slot: 'head', value: 3, requiredTier: 0, price: 0, shardPrice: 0),
  'head:4': AccessoryShopRule(slot: 'head', value: 4, requiredTier: 3, price: 280, shardPrice: 13),
  'face:1': AccessoryShopRule(slot: 'face', value: 1, requiredTier: 2, price: 180, shardPrice: 9),
  'face:2': AccessoryShopRule(slot: 'face', value: 2, requiredTier: 1, price: 140, shardPrice: 7),
  'face:3': AccessoryShopRule(slot: 'face', value: 3, requiredTier: 2, price: 180, shardPrice: 9),
  'neck:1': AccessoryShopRule(slot: 'neck', value: 1, requiredTier: 1, price: 120, shardPrice: 6),
  'neck:2': AccessoryShopRule(slot: 'neck', value: 2, requiredTier: 2, price: 160, shardPrice: 8),
  'neck:3': AccessoryShopRule(slot: 'neck', value: 3, requiredTier: 3, price: 260, shardPrice: 12),
  'neck:4': AccessoryShopRule(slot: 'neck', value: 4, requiredTier: 0, price: 0, shardPrice: 0),
  'neck:5': AccessoryShopRule(slot: 'neck', value: 5, requiredTier: 1, price: 130, shardPrice: 6),
};

/// 槽位序号（0 head / 1 face / 2 neck）转协议槽位名
String accessorySlotWireName(int slotIndex) => switch (slotIndex) {
      0 => 'head',
      1 => 'face',
      _ => 'neck',
    };

/// 构造配饰槽位唯一键（如 head:1 / face:1 / neck:2）
String accessoryKeyFor(int slotIndex, int value) =>
    '${accessorySlotWireName(slotIndex)}:$value';

/// 每日暖灶签到单日梯度奖励（与 TS DAILY_CHECKIN_REWARDS 严格一致）
class DailyCheckInReward {
  const DailyCheckInReward({
    required this.coins,
    required this.exp,
    this.snack = 0,
    this.kilnShards = 0,
  });

  final int coins;
  final int exp;
  final int snack;
  final int kilnShards;
}

const List<DailyCheckInReward> dailyCheckInRewards = [
  DailyCheckInReward(coins: 30, exp: 10),
  DailyCheckInReward(coins: 35, exp: 12),
  DailyCheckInReward(coins: 40, exp: 15),
  DailyCheckInReward(coins: 45, exp: 15),
  DailyCheckInReward(coins: 50, exp: 18),
  DailyCheckInReward(coins: 55, exp: 20),
  DailyCheckInReward(coins: 70, exp: 25, snack: 1, kilnShards: 3),
];

/// 每日签到与经验节律固定东八区日界偏移（毫秒），保证 TS 与 Dart 跨时区确定性一致
const int dailyCheckInTzOffsetMs = 8 * 3600000;

/// 轻成就三币组合赏金
class AchievementRewardBundle {
  const AchievementRewardBundle({
    required this.coins,
    required this.kilnShards,
    this.travelStamps = 0,
  });

  final int coins;
  final int kilnShards;
  final int travelStamps;
}

/// 日常轻成就一次性金币赏金表（12 项，向后兼容旧读取点；全量三币赏金见 achievementRewardBundles）
const Map<String, int> achievementRewards = {
  'first_care': 25,
  'combo_25': 35,
  'adult_kiln': 60,
  'travel_card': 45,
  'ai_partner': 40,
  'tier_spirit': 80,
  'streak_7': 65,
  'combo_99': 60,
  'postcard_6': 90,
  'paths_all': 100,
  'work_25': 95,
  'tier_master': 160,
};

/// 日常轻成就三币组合赏金表（12 项，与 TS ACHIEVEMENT_REWARD_BUNDLES 严格一致）
const Map<String, AchievementRewardBundle> achievementRewardBundles = {
  'first_care': AchievementRewardBundle(coins: 25, kilnShards: 2),
  'combo_25': AchievementRewardBundle(coins: 35, kilnShards: 2),
  'adult_kiln': AchievementRewardBundle(coins: 60, kilnShards: 4),
  'travel_card':
      AchievementRewardBundle(coins: 45, kilnShards: 3, travelStamps: 1),
  'ai_partner': AchievementRewardBundle(coins: 40, kilnShards: 3),
  'tier_spirit': AchievementRewardBundle(coins: 80, kilnShards: 5),
  'streak_7': AchievementRewardBundle(coins: 65, kilnShards: 4),
  'combo_99': AchievementRewardBundle(coins: 60, kilnShards: 4),
  'postcard_6':
      AchievementRewardBundle(coins: 90, kilnShards: 5, travelStamps: 2),
  'paths_all': AchievementRewardBundle(coins: 100, kilnShards: 6),
  'work_25': AchievementRewardBundle(coins: 95, kilnShards: 6),
  'tier_master':
      AchievementRewardBundle(coins: 160, kilnShards: 10, travelStamps: 2),
};

/// 旅途邮戳驿站兑换项规则（与 TS STAMP_SHOP_CATALOG 严格一致）
class StampShopItemRule {
  const StampShopItemRule({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.costStamps,
    this.food = 0,
    this.snack = 0,
    this.medicine = 0,
    this.coins = 0,
    this.exp = 0,
    this.kilnShards = 0,
  });

  final String id;
  final String title;
  final String subtitle;
  final int costStamps;
  final int food;
  final int snack;
  final int medicine;
  final int coins;
  final int exp;
  final int kilnShards;
}

const Map<String, StampShopItemRule> stampShopCatalog = {
  'stamp_ration': StampShopItemRule(
    id: 'stamp_ration',
    title: '驿站干粮包',
    subtitle: '温热主食 ×2 · 琥珀小零食 ×2',
    costStamps: 1,
    food: 2,
    snack: 2,
  ),
  'stamp_tea': StampShopItemRule(
    id: 'stamp_tea',
    title: '旅途茶歇礼',
    subtitle: '+80 釉币 · +45 经验（享元气加成）',
    costStamps: 2,
    coins: 80,
    exp: 45,
  ),
  'stamp_shard': StampShopItemRule(
    id: 'stamp_shard',
    title: '窑口纪念玉',
    subtitle: '+3 青釉窑晶 · 恢复药剂 ×1',
    costStamps: 3,
    medicine: 1,
    kilnShards: 3,
  ),
};

/// 窑火灵感茶消耗与收益常量（与 TS KILN_TEA_RULE 严格一致）
const int kilnTeaCostShards = 3;
const int kilnTeaBaseExp = 60;
const int kilnTeaMoodBonus = 30;

/// LV.10~19 成年阶段提前窑变重塑所需青釉窑晶（LV.20 器灵起永久免费）
const int earlyEvolutionSwitchShards = 5;

/// 单日纯抚摸连点经验上限（防机械刷级，超限仍涨心情与连击纪录）
const int dailyTapExpCap = 60;

/// 清洁动作可获得经验的清洁度门槛（无便便且高于此值时仅播清洁动画，不发经验）
const int cleanExpHygieneThreshold = 85;

/// 出游带回常规明信片与深度稀有明信片的最短排班小时数
const int minPostcardTravelHours = 4;
const int deepPostcardTravelHours = 6;

/// 每周窑口手札三项轻量目标（与 TS WEEKLY_JOURNAL_TARGETS 严格一致）
const int weeklyJournalTargetFeed = 5;
const int weeklyJournalTargetTravel = 2;
const int weeklyJournalTargetWork = 3;

/// 每周窑口手札完结礼盒（窑晶匣）奖励（与 TS WEEKLY_JOURNAL_REWARD 严格一致）
const int weeklyJournalRewardCoins = 120;
const int weeklyJournalRewardShards = 5;
const int weeklyJournalRewardStamps = 2;
const int weeklyJournalRewardBaseExp = 50;

/// 客厅陶瓷茶托底座币种 wire 常量
const String coasterCurrencyCoins = 'coins';
const String coasterCurrencyKilnShards = 'kiln_shards';
const String coasterCurrencyTravelStamps = 'travel_stamps';

/// 客厅陶瓷茶托底座目录条目（与 TS COASTER_CATALOG 严格一致）
class CoasterRule {
  const CoasterRule({
    required this.id,
    required this.title,
    required this.subtitle,
    this.priceCoins = 0,
    this.priceShards = 0,
    this.priceStamps = 0,
  });

  final String id;
  final String title;
  final String subtitle;
  final int priceCoins;
  final int priceShards;
  final int priceStamps;
}

const Map<String, CoasterRule> coasterCatalog = {
  'none': CoasterRule(
    id: 'none',
    title: '素瓷微影',
    subtitle: '极简瓷白留白接触影（默认）',
  ),
  'celadon_mat': CoasterRule(
    id: 'celadon_mat',
    title: '青石茶托',
    subtitle: '冷青瓷薄盘 · 温润弧光衬底',
    priceCoins: 220,
    priceShards: 8,
  ),
  'walnut_tray': CoasterRule(
    id: 'walnut_tray',
    title: '胡桃木座',
    subtitle: '暖褐胡桃木圆托 · 静雅桌席感',
    priceCoins: 260,
    priceShards: 10,
  ),
  'kintsugi_disc': CoasterRule(
    id: 'kintsugi_disc',
    title: '金缮云盘',
    subtitle: '墨玉圆盘缀暖琥珀金缮细脉',
    priceShards: 14,
    priceStamps: 6,
  ),
};

/// 常规升级基础回馈（每跨 1 级固定发放）
const int levelUpBaseCoins = 15;
const int levelUpBaseShards = 1;

/// 关键成长里程碑额外贺礼（与 TS LEVEL_UP_MILESTONE_BONUS 严格一致）
const Map<int, ({int coins, int kilnShards})> levelUpMilestoneBonus = {
  2: (coins: 25, kilnShards: 2),
  5: (coins: 40, kilnShards: 3),
  10: (coins: 60, kilnShards: 4),
  15: (coins: 80, kilnShards: 5),
  20: (coins: 100, kilnShards: 6),
  30: (coins: 150, kilnShards: 10),
};

/// LV.30 传世之后每级追加余韵奖励（叠加基础回馈合计 +50 釉币、+2 窑晶）
const int masterOverflowCoins = 35;
const int masterOverflowShards = 1;

class PetProfile {
  const PetProfile({
    required this.name,
    required this.species,
    required this.stage,
    required this.level,
    required this.exp,
    required this.coins,
    required this.skinId,
    this.evolutionPath = 0,
    this.ascensionTier = 0,
    this.growthTraits = const PetGrowthTraits(),
    this.unlockedPaths = const [],
    this.accessories = const PetAccessories(),
    this.maxTapCombo = 0,
    this.lastCheckInDay,
    this.checkInStreak = 0,
    this.claimedAchievements = const [],
    this.ownedAccessories = const [],
    this.kilnShards = 0,
    this.travelStamps = 0,
    this.dailyExpDay,
    this.dailyFirstFeedClaimed = false,
    this.dailyFirstDecisionClaimed = false,
    this.dailyTapExpEarned = 0,
    this.weeklyJournalWeek,
    this.weeklyFeedCount = 0,
    this.weeklyTravelCount = 0,
    this.weeklyWorkCount = 0,
    this.weeklyRewardClaimed = false,
    this.equippedCoaster = 'none',
    this.ownedCoasters = const [],
  });

  final String name;
  final String species;
  final PetStage stage;
  final int level;
  final int exp;
  final int coins;
  final String skinId;

  /// 成年窑变路径 0~3；旧存档缺省按 0 处理
  final int evolutionPath;

  /// 阶位 0 初成 / 1 LV.15 釉华 / 2 LV.20 器灵 / 3 LV.30 传世
  final int ascensionTier;

  /// 行为倾向累计，决定成年后自然窑变到哪一条分支
  final PetGrowthTraits growthTraits;

  /// 已解锁的窑变图鉴分支（按解锁先后去重）
  final List<int> unlockedPaths;

  /// 模块化微配饰佩戴槽位
  final PetAccessories accessories;

  /// 历史最高单轮连击（非负整数；旧存档缺省按 0 处理）
  final int maxTapCombo;

  /// 上次领取每日暖灶签到的日序编号（东八区确定性日号；未签过为 null）
  final int? lastCheckInDay;

  /// 当前连续签到天数（非负整数；旧存档缺省按 0 处理）
  final int checkInStreak;

  /// 已领取金币赏金的轻成就 ID 列表（幂等防重放）
  final List<String> claimedAchievements;

  /// 通过釉币或窑晶提前购入永久拥有的配饰 key 列表（如 head:1）
  final List<String> ownedAccessories;

  /// 第二货币：青釉窑晶（稀缺匠心币；旧存档缺省按 0 处理）
  final int kilnShards;

  /// 第三货币：旅途邮戳（出游与明信片专属兑换印记；旧存档缺省按 0 处理）
  final int travelStamps;

  /// 每日经验节律所属东八区日序（跨日自动复位）
  final int? dailyExpDay;

  /// 当日首餐双倍灵感是否已触发
  final bool dailyFirstFeedClaimed;

  /// 当日首次 AI 拍板双倍灵感是否已触发
  final bool dailyFirstDecisionClaimed;

  /// 当日 pet_tap 已累计经验（上限 dailyTapExpCap）
  final int dailyTapExpEarned;

  /// 每周窑口手札所属周序（东八区周一零点起算，跨周自动清零）
  final int? weeklyJournalWeek;

  /// 本周喂食或小零食累计次数（目标 5）
  final int weeklyFeedCount;

  /// 本周完成出游累计次数（目标 2）
  final int weeklyTravelCount;

  /// 本周完成 AI 拍板 / 打工 / 学习累计次数（目标 3）
  final int weeklyWorkCount;

  /// 本周窑口手札大礼盒是否已领取
  final bool weeklyRewardClaimed;

  /// 当前客厅陈列的茶托底座（缺省 'none'）
  final String equippedCoaster;

  /// 已永久拥有的茶托底座 ID 列表（'none' 默认免费拥有）
  final List<String> ownedCoasters;

  /// 判断某款茶托底座是否已拥有
  bool isCoasterOwned(String coasterId) =>
      coasterId == 'none' || ownedCoasters.contains(coasterId);

  /// 判断某件配饰是否已解锁（达阶位免费解锁，或已用釉币 / 青釉窑晶提前购入）
  bool isAccessoryUnlocked(int slotIndex, int value) {
    if (value <= 0) return true;
    final key = accessoryKeyFor(slotIndex, value);
    final rule = accessoryShopCatalog[key];
    if (rule == null) return false;
    return ascensionTier >= rule.requiredTier || ownedAccessories.contains(key);
  }

  PetProfile copyWith({
    String? name,
    String? species,
    PetStage? stage,
    int? level,
    int? exp,
    int? coins,
    String? skinId,
    int? evolutionPath,
    int? ascensionTier,
    PetGrowthTraits? growthTraits,
    List<int>? unlockedPaths,
    PetAccessories? accessories,
    int? maxTapCombo,
    int? lastCheckInDay,
    bool clearLastCheckInDay = false,
    int? checkInStreak,
    List<String>? claimedAchievements,
    List<String>? ownedAccessories,
    int? kilnShards,
    int? travelStamps,
    int? dailyExpDay,
    bool clearDailyExpDay = false,
    bool? dailyFirstFeedClaimed,
    bool? dailyFirstDecisionClaimed,
    int? dailyTapExpEarned,
    int? weeklyJournalWeek,
    bool clearWeeklyJournalWeek = false,
    int? weeklyFeedCount,
    int? weeklyTravelCount,
    int? weeklyWorkCount,
    bool? weeklyRewardClaimed,
    String? equippedCoaster,
    List<String>? ownedCoasters,
  }) =>
      PetProfile(
        name: name ?? this.name,
        species: species ?? this.species,
        stage: stage ?? this.stage,
        level: level ?? this.level,
        exp: exp ?? this.exp,
        coins: coins ?? this.coins,
        skinId: skinId ?? this.skinId,
        evolutionPath: evolutionPath ?? this.evolutionPath,
        ascensionTier: ascensionTier ?? this.ascensionTier,
        growthTraits: growthTraits ?? this.growthTraits,
        unlockedPaths: unlockedPaths ?? this.unlockedPaths,
        accessories: accessories ?? this.accessories,
        maxTapCombo: maxTapCombo ?? this.maxTapCombo,
        lastCheckInDay:
            clearLastCheckInDay ? null : (lastCheckInDay ?? this.lastCheckInDay),
        checkInStreak: checkInStreak ?? this.checkInStreak,
        claimedAchievements: claimedAchievements ?? this.claimedAchievements,
        ownedAccessories: ownedAccessories ?? this.ownedAccessories,
        kilnShards: kilnShards ?? this.kilnShards,
        travelStamps: travelStamps ?? this.travelStamps,
        dailyExpDay: clearDailyExpDay ? null : (dailyExpDay ?? this.dailyExpDay),
        dailyFirstFeedClaimed:
            dailyFirstFeedClaimed ?? this.dailyFirstFeedClaimed,
        dailyFirstDecisionClaimed:
            dailyFirstDecisionClaimed ?? this.dailyFirstDecisionClaimed,
        dailyTapExpEarned: dailyTapExpEarned ?? this.dailyTapExpEarned,
        weeklyJournalWeek: clearWeeklyJournalWeek
            ? null
            : (weeklyJournalWeek ?? this.weeklyJournalWeek),
        weeklyFeedCount: weeklyFeedCount ?? this.weeklyFeedCount,
        weeklyTravelCount: weeklyTravelCount ?? this.weeklyTravelCount,
        weeklyWorkCount: weeklyWorkCount ?? this.weeklyWorkCount,
        weeklyRewardClaimed: weeklyRewardClaimed ?? this.weeklyRewardClaimed,
        equippedCoaster: equippedCoaster ?? this.equippedCoaster,
        ownedCoasters: ownedCoasters ?? this.ownedCoasters,
      );

  factory PetProfile.fromJson(Map<String, dynamic> json) => PetProfile(
        name: json['name'] as String,
        species: json['species'] as String,
        stage: PetStage.fromWire(json['stage'] as String),
        level: (json['level'] as num).toInt(),
        exp: (json['exp'] as num).toInt(),
        coins: (json['coins'] as num).toInt(),
        skinId: json['skinId'] as String,
        // 旧存档缺省字段全部回落到 M1 基线默认值，不破坏既有快照
        evolutionPath: _clampJsonInt(json['evolutionPath'], 0, 3),
        ascensionTier: _clampJsonInt(json['ascensionTier'], 0, 3),
        growthTraits:
            PetGrowthTraits.fromJson(json['growthTraits'] as Map<String, dynamic>?),
        unlockedPaths: _parseUnlockedPaths(json['unlockedPaths']),
        accessories:
            PetAccessories.fromJson(json['accessories'] as Map<String, dynamic>?),
        // 旧存档无该字段时回落 0；负数或非法值同样按 0 归一化
        maxTapCombo: _clampJsonInt(json['maxTapCombo'], 0, 9007199254740991),
        lastCheckInDay: _parseOptionalNonNegativeInt(json['lastCheckInDay']),
        checkInStreak: _clampJsonInt(json['checkInStreak'], 0, 9007199254740991),
        claimedAchievements: _parseStringWhitelist(
          json['claimedAchievements'],
          achievementRewards.keys,
        ),
        ownedAccessories: _parseStringWhitelist(
          json['ownedAccessories'],
          accessoryShopCatalog.keys,
        ),
        kilnShards: _clampJsonInt(json['kilnShards'], 0, 9007199254740991),
        travelStamps: _clampJsonInt(json['travelStamps'], 0, 9007199254740991),
        dailyExpDay: _parseOptionalNonNegativeInt(json['dailyExpDay']),
        dailyFirstFeedClaimed: json['dailyFirstFeedClaimed'] == true,
        dailyFirstDecisionClaimed: json['dailyFirstDecisionClaimed'] == true,
        dailyTapExpEarned: _clampJsonInt(json['dailyTapExpEarned'], 0, dailyTapExpCap),
        weeklyJournalWeek: _parseOptionalNonNegativeInt(json['weeklyJournalWeek']),
        weeklyFeedCount: _clampJsonInt(json['weeklyFeedCount'], 0, 9999),
        weeklyTravelCount: _clampJsonInt(json['weeklyTravelCount'], 0, 9999),
        weeklyWorkCount: _clampJsonInt(json['weeklyWorkCount'], 0, 9999),
        weeklyRewardClaimed: json['weeklyRewardClaimed'] == true,
        equippedCoaster: coasterCatalog.containsKey(json['equippedCoaster'])
            ? json['equippedCoaster'] as String
            : 'none',
        ownedCoasters: _parseStringWhitelist(
          json['ownedCoasters'],
          coasterCatalog.keys.where((id) => id != 'none'),
        ),
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'species': species,
        'stage': stage.wireValue,
        'level': level,
        'exp': exp,
        'coins': coins,
        'skinId': skinId,
        'evolutionPath': evolutionPath,
        'ascensionTier': ascensionTier,
        'growthTraits': growthTraits.toJson(),
        'unlockedPaths': unlockedPaths,
        'accessories': accessories.toJson(),
        'maxTapCombo': maxTapCombo,
        if (lastCheckInDay != null) 'lastCheckInDay': lastCheckInDay,
        'checkInStreak': checkInStreak,
        'claimedAchievements': claimedAchievements,
        'ownedAccessories': ownedAccessories,
        'kilnShards': kilnShards,
        'travelStamps': travelStamps,
        if (dailyExpDay != null) 'dailyExpDay': dailyExpDay,
        'dailyFirstFeedClaimed': dailyFirstFeedClaimed,
        'dailyFirstDecisionClaimed': dailyFirstDecisionClaimed,
        'dailyTapExpEarned': dailyTapExpEarned,
        if (weeklyJournalWeek != null) 'weeklyJournalWeek': weeklyJournalWeek,
        'weeklyFeedCount': weeklyFeedCount,
        'weeklyTravelCount': weeklyTravelCount,
        'weeklyWorkCount': weeklyWorkCount,
        'weeklyRewardClaimed': weeklyRewardClaimed,
        'equippedCoaster': equippedCoaster,
        'ownedCoasters': ownedCoasters,
      };
}

int? _parseOptionalNonNegativeInt(Object? raw) {
  if (raw is! num || !raw.isFinite) return null;
  final rounded = raw.round();
  return rounded < 0 ? null : rounded;
}

List<String> _parseStringWhitelist(Object? raw, Iterable<String> allowed) {
  if (raw is! List) return const [];
  final allowedSet = allowed.toSet();
  final seen = <String>{};
  final result = <String>[];
  for (final item in raw) {
    if (item is! String) continue;
    if (allowedSet.contains(item) && seen.add(item)) {
      result.add(item);
    }
  }
  return List<String>.unmodifiable(result);
}

int _clampJsonInt(Object? raw, int minValue, int maxValue) {
  if (raw is! num) return minValue;
  final rounded = raw.round();
  if (rounded < minValue) return minValue;
  if (rounded > maxValue) return maxValue;
  return rounded;
}

List<int> _parseUnlockedPaths(Object? raw) {
  if (raw is! List) return const [];
  final seen = <int>{};
  final paths = <int>[];
  for (final entry in raw) {
    if (entry is! num) continue;
    final value = entry.round();
    if (value < 0 || value > 3 || seen.contains(value)) continue;
    seen.add(value);
    paths.add(value);
  }
  return List<int>.unmodifiable(paths);
}

/// 行为倾向累计（照料 / 伴工 / 离线挂机小时）
class PetGrowthTraits {
  const PetGrowthTraits({
    this.careCount = 0,
    this.workCount = 0,
    this.idleHours = 0,
  });

  final int careCount;
  final int workCount;
  final int idleHours;

  PetGrowthTraits copyWith({
    int? careCount,
    int? workCount,
    int? idleHours,
  }) =>
      PetGrowthTraits(
        careCount: careCount ?? this.careCount,
        workCount: workCount ?? this.workCount,
        idleHours: idleHours ?? this.idleHours,
      );

  factory PetGrowthTraits.fromJson(Map<String, dynamic>? json) =>
      PetGrowthTraits(
        careCount: _nonNegativeInt(json?['careCount']),
        workCount: _nonNegativeInt(json?['workCount']),
        idleHours: _nonNegativeInt(json?['idleHours']),
      );

  Map<String, dynamic> toJson() => {
        'careCount': careCount,
        'workCount': workCount,
        'idleHours': idleHours,
      };
}

int _nonNegativeInt(Object? raw) {
  if (raw is! num) return 0;
  final value = raw.round();
  return value < 0 ? 0 : value;
}

/// 各服饰与微配饰槽位取值上限（与 packages/protocol/types.ts 的 ACCESSORY_SLOT_MAX 严格一致）
const int accessoryHeadMax = 4;
const int accessoryFaceMax = 3;
const int accessoryNeckMax = 5;

/// 模块化微配饰/服饰佩戴槽位（head 0~4 / face 0~3 / neck 0~5）
class PetAccessories {
  const PetAccessories({this.head = 0, this.face = 0, this.neck = 0});

  final int head;
  final int face;
  final int neck;

  PetAccessories copyWith({int? head, int? face, int? neck}) => PetAccessories(
        head: head ?? this.head,
        face: face ?? this.face,
        neck: neck ?? this.neck,
      );

  factory PetAccessories.fromJson(Map<String, dynamic>? json) => PetAccessories(
        head: _clampJsonInt(json?['head'], 0, accessoryHeadMax),
        face: _clampJsonInt(json?['face'], 0, accessoryFaceMax),
        neck: _clampJsonInt(json?['neck'], 0, accessoryNeckMax),
      );

  Map<String, dynamic> toJson() => {
        'head': head,
        'face': face,
        'neck': neck,
      };

  /// 当前佩戴的非零配饰件数
  int get equippedCount =>
      (head > 0 ? 1 : 0) + (face > 0 ? 1 : 0) + (neck > 0 ? 1 : 0);
}

class PetStats {
  const PetStats({
    required this.hunger,
    required this.hygiene,
    required this.mood,
    required this.health,
    required this.isSick,
  });

  final int hunger;
  final int hygiene;
  final int mood;
  final int health;
  final bool isSick;

  PetStats copyWith({
    int? hunger,
    int? hygiene,
    int? mood,
    int? health,
    bool? isSick,
  }) =>
      PetStats(
        hunger: hunger ?? this.hunger,
        hygiene: hygiene ?? this.hygiene,
        mood: mood ?? this.mood,
        health: health ?? this.health,
        isSick: isSick ?? this.isSick,
      );

  factory PetStats.fromJson(Map<String, dynamic> json) => PetStats(
        hunger: (json['hunger'] as num).toInt(),
        hygiene: (json['hygiene'] as num).toInt(),
        mood: (json['mood'] as num).toInt(),
        health: (json['health'] as num).toInt(),
        isSick: json['isSick'] as bool,
      );

  Map<String, dynamic> toJson() => {
        'hunger': hunger,
        'hygiene': hygiene,
        'mood': mood,
        'health': health,
        'isSick': isSick,
      };
}

class PetActivity {
  const PetActivity({
    required this.type,
    this.label,
    required this.startedAt,
    required this.endsAt,
    this.expPercent,
  });

  final PetActivityType type;
  final String? label;
  final int startedAt;
  final int endsAt;
  /// 日程开始时锁定的元气倍率，兼容旧档缺省值。
  final int? expPercent;

  factory PetActivity.fromJson(Map<String, dynamic> json) => PetActivity(
    type: PetActivityType.fromWire(json['type'] as String),
    label: json['label'] as String?,
    startedAt: (json['startedAt'] as num).toInt(),
    endsAt: (json['endsAt'] as num).toInt(),
    expPercent: (json['expPercent'] as num?)?.toInt(),
  );

  Map<String, dynamic> toJson() => {
    'type': type.wireValue,
    if (label != null) 'label': label,
    'startedAt': startedAt,
    'endsAt': endsAt,
    'expPercent': ?expPercent,
  };
}

class PetEvents {
  const PetEvents({
    required this.poopCount,
    required this.coinDrop,
    required this.lastTickAt,
    this.cycleMs = 0,
    this.hungerRemainder = 0,
    this.hygieneRemainder = 0,
    this.moodRemainder = 0,
    this.healthRemainder = 0,
  });

  final int poopCount;
  final int coinDrop;
  final int lastTickAt;

  /// 周期内毫秒数和四维有符号衰减余量，后者单位为 1/7,200,000 点。
  final int cycleMs;
  final int hungerRemainder;
  final int hygieneRemainder;
  final int moodRemainder;
  final int healthRemainder;

  PetEvents copyWith({
    int? poopCount,
    int? coinDrop,
    int? lastTickAt,
    int? cycleMs,
    int? hungerRemainder,
    int? hygieneRemainder,
    int? moodRemainder,
    int? healthRemainder,
  }) => PetEvents(
    poopCount: poopCount ?? this.poopCount,
    coinDrop: coinDrop ?? this.coinDrop,
    lastTickAt: lastTickAt ?? this.lastTickAt,
    cycleMs: cycleMs ?? this.cycleMs,
    hungerRemainder: hungerRemainder ?? this.hungerRemainder,
    hygieneRemainder: hygieneRemainder ?? this.hygieneRemainder,
    moodRemainder: moodRemainder ?? this.moodRemainder,
    healthRemainder: healthRemainder ?? this.healthRemainder,
  );

  factory PetEvents.fromJson(Map<String, dynamic> json) => PetEvents(
    poopCount: (json['poopCount'] as num).toInt(),
    coinDrop: (json['coinDrop'] as num).toInt(),
    lastTickAt: (json['lastTickAt'] as num).toInt(),
    cycleMs: (json['cycleMs'] as num?)?.toInt() ?? 0,
    hungerRemainder: (json['hungerRemainder'] as num?)?.toInt() ?? 0,
    hygieneRemainder: (json['hygieneRemainder'] as num?)?.toInt() ?? 0,
    moodRemainder: (json['moodRemainder'] as num?)?.toInt() ?? 0,
    healthRemainder: (json['healthRemainder'] as num?)?.toInt() ?? 0,
  );

  Map<String, dynamic> toJson() => {
    'poopCount': poopCount,
    'coinDrop': coinDrop,
    'lastTickAt': lastTickAt,
    if (cycleMs != 0) 'cycleMs': cycleMs,
    if (hungerRemainder != 0) 'hungerRemainder': hungerRemainder,
    if (hygieneRemainder != 0) 'hygieneRemainder': hygieneRemainder,
    if (moodRemainder != 0) 'moodRemainder': moodRemainder,
    if (healthRemainder != 0) 'healthRemainder': healthRemainder,
  };
}

class PetInventory {
  const PetInventory({
    required this.food,
    required this.snack,
    required this.medicine,
  });

  final int food;
  final int snack;
  final int medicine;

  PetInventory copyWith({int? food, int? snack, int? medicine}) => PetInventory(
        food: food ?? this.food,
        snack: snack ?? this.snack,
        medicine: medicine ?? this.medicine,
      );

  factory PetInventory.fromJson(Map<String, dynamic> json) => PetInventory(
        food: (json['food'] as num).toInt(),
        snack: (json['snack'] as num).toInt(),
        medicine: (json['medicine'] as num).toInt(),
      );

  Map<String, dynamic> toJson() => {
        'food': food,
        'snack': snack,
        'medicine': medicine,
      };
}

class DecisionOption {
  const DecisionOption({
    required this.id,
    required this.label,
    this.detail,
    this.recommended,
  });

  final String id;
  final String label;
  final String? detail;
  final bool? recommended;

  factory DecisionOption.fromJson(Map<String, dynamic> json) => DecisionOption(
        id: json['id'] as String,
        label: json['label'] as String,
        detail: json['detail'] as String?,
        recommended: json['recommended'] as bool?,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        if (detail != null) 'detail': detail,
        if (recommended != null) 'recommended': recommended,
      };
}

class PendingDecision {
  const PendingDecision({
    required this.decisionId,
    required this.source,
    required this.kind,
    required this.riskLevel,
    required this.title,
    required this.summary,
    this.commandPreview,
    this.diffPreview,
    this.options,
    required this.createdAt,
    required this.expiresAt,
  });

  final String decisionId;
  final String source;
  final DecisionKind kind;
  final DecisionRiskLevel riskLevel;
  final String title;
  final String summary;
  final String? commandPreview;
  final String? diffPreview;
  final List<DecisionOption>? options;
  final int createdAt;
  final int expiresAt;

  factory PendingDecision.fromJson(Map<String, dynamic> json) => PendingDecision(
        decisionId: json['decisionId'] as String,
        source: json['source'] as String,
        kind: DecisionKind.fromWire(json['kind'] as String),
        riskLevel: DecisionRiskLevel.fromWire(json['riskLevel'] as String),
        title: json['title'] as String,
        summary: json['summary'] as String,
        commandPreview: json['commandPreview'] as String?,
        diffPreview: json['diffPreview'] as String?,
        options: (json['options'] as List<dynamic>?)
            ?.map((e) => DecisionOption.fromJson(e as Map<String, dynamic>))
            .toList(),
        createdAt: (json['createdAt'] as num).toInt(),
        expiresAt: (json['expiresAt'] as num).toInt(),
      );

  Map<String, dynamic> toJson() => {
        'decisionId': decisionId,
        'source': source,
        'kind': kind.wireValue,
        'riskLevel': riskLevel.wireValue,
        'title': title,
        'summary': summary,
        if (commandPreview != null) 'commandPreview': commandPreview,
        if (diffPreview != null) 'diffPreview': diffPreview,
        if (options != null) 'options': options!.map((e) => e.toJson()).toList(),
        'createdAt': createdAt,
        'expiresAt': expiresAt,
      };
}

class DecisionResolution {
  const DecisionResolution({
    required this.decisionId,
    required this.outcome,
    this.selectedOptionId,
    this.voiceNote,
    required this.resolvedFrom,
    required this.resolvedAt,
  });

  final String decisionId;
  final String outcome;
  final String? selectedOptionId;
  final String? voiceNote;
  final String resolvedFrom;
  final int resolvedAt;

  factory DecisionResolution.fromJson(Map<String, dynamic> json) =>
      DecisionResolution(
        decisionId: json['decisionId'] as String,
        outcome: json['outcome'] as String,
        selectedOptionId: json['selectedOptionId'] as String?,
        voiceNote: json['voiceNote'] as String?,
        resolvedFrom: json['resolvedFrom'] as String,
        resolvedAt: (json['resolvedAt'] as num).toInt(),
      );

  Map<String, dynamic> toJson() => {
        'decisionId': decisionId,
        'outcome': outcome,
        if (selectedOptionId != null) 'selectedOptionId': selectedOptionId,
        if (voiceNote != null) 'voiceNote': voiceNote,
        'resolvedFrom': resolvedFrom,
        'resolvedAt': resolvedAt,
      };
}

class VoiceState {
  const VoiceState({
    required this.status,
    required this.route,
    required this.silentSubtitleOnly,
    this.transcript,
    this.replyText,
    required this.updatedAt,
  });

  final String status;
  final String route;
  final bool silentSubtitleOnly;
  final String? transcript;
  final String? replyText;
  final int updatedAt;

  factory VoiceState.fromJson(Map<String, dynamic> json) => VoiceState(
        status: json['status'] as String,
        route: json['route'] as String,
        silentSubtitleOnly: json['silentSubtitleOnly'] as bool,
        transcript: json['transcript'] as String?,
        replyText: json['replyText'] as String?,
        updatedAt: (json['updatedAt'] as num).toInt(),
      );

  Map<String, dynamic> toJson() => {
        'status': status,
        'route': route,
        'silentSubtitleOnly': silentSubtitleOnly,
        if (transcript != null) 'transcript': transcript,
        if (replyText != null) 'replyText': replyText,
        'updatedAt': updatedAt,
      };
}

/// 伴工动作只接受连接器的明确结果，不能从金币或任务数猜测成败。
class RearTaskResult {
  const RearTaskResult({required this.id, required this.state, required this.at});
  final String id;
  final String state;
  final int at;

  static RearTaskResult? parse(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final id = value['id'];
    final state = value['state'];
    final at = value['at'];
    if (id is! String || id.isEmpty || at is! int ||
        (state != 'completed' && state != 'error')) {
      return null;
    }
    return RearTaskResult(id: id, state: state as String, at: at);
  }

  Map<String, dynamic> toJson() => {'id': id, 'state': state, 'at': at};
}

class AgentBridgeStatus {
  const AgentBridgeStatus({
    required this.connected,
    required this.activeCount,
    this.currentTaskSummary,
    this.workStartedAt,
    this.taskResult,
    required this.earnedCoinsThisSession,
    required this.updatedAt,
  });

  final bool connected;
  final int activeCount;
  final String? currentTaskSummary;
  final int? workStartedAt;
  final RearTaskResult? taskResult;
  final int earnedCoinsThisSession;
  final int updatedAt;

  factory AgentBridgeStatus.fromJson(Map<String, dynamic> json) =>
      AgentBridgeStatus(
        connected: json['connected'] as bool,
        activeCount: (json['activeCount'] as num).toInt(),
        currentTaskSummary: json['currentTaskSummary'] as String?,
        workStartedAt: _parseOptionalNonNegativeInt(json['workStartedAt']),
        taskResult: RearTaskResult.parse(json['taskResult']),
        earnedCoinsThisSession: (json['earnedCoinsThisSession'] as num).toInt(),
        updatedAt: (json['updatedAt'] as num).toInt(),
      );

  Map<String, dynamic> toJson() => {
        'connected': connected,
        'activeCount': activeCount,
        if (workStartedAt != null) 'workStartedAt': workStartedAt,
        if (taskResult != null) 'taskResult': taskResult!.toJson(),
        if (currentTaskSummary != null)
          'currentTaskSummary': currentTaskSummary,
        'earnedCoinsThisSession': earnedCoinsThisSession,
        'updatedAt': updatedAt,
      };
}

/// 小米妙享背屏视觉样式模式（与 packages/protocol/types.ts 严格对齐）
enum RearScreenStyleMode {
  editorial('editorial', '杂志留白', '大字时钟 · 纯净留白'),
  zen('zen', '极简伴宠', '居中大宠 · 轻角标'),
  companion('companion', '伴工看板', '任务进度 · 待办提醒'),
  flip('flip', '翻页时钟', '机械双卡 · 桌面立屏');

  const RearScreenStyleMode(this.wireValue, this.label, this.subtitle);

  final String wireValue;
  final String label;
  final String subtitle;

  /// 解析共享协议中的样式标识，缺省或未知值统一回退默认杂志留白
  static RearScreenStyleMode fromWire(Object? raw) {
    if (raw is String) {
      for (final value in RearScreenStyleMode.values) {
        if (value.wireValue == raw) return value;
      }
    }
    return RearScreenStyleMode.editorial;
  }
}

class RearScreenCalibration {
  const RearScreenCalibration({
    required this.preset,
    required this.canvasWidth,
    required this.canvasHeight,
    required this.cutoutWidth,
    required this.cornerRadius,
    required this.offsetX,
    required this.offsetY,
    required this.aodEnabled,
    this.showTaskDetails = false,
    this.autoCompanion = false,
    this.ambientMotion = true,
    this.manualWorkStartedAt = 0,
    this.styleMode = RearScreenStyleMode.editorial,
  });

  final String preset;
  final int canvasWidth;
  final int canvasHeight;
  final int cutoutWidth;
  final int cornerRadius;
  final int offsetX;
  final int offsetY;
  final bool aodEnabled;
  final bool showTaskDetails;
  final bool autoCompanion;
  final bool ambientMotion;
  final int manualWorkStartedAt;
  final RearScreenStyleMode styleMode;

  static const mi17Pro = RearScreenCalibration(
    preset: 'mi17pro',
    canvasWidth: 904,
    canvasHeight: 572,
    cutoutWidth: 282,
    cornerRadius: 92,
    offsetX: 0,
    offsetY: 0,
    aodEnabled: true,
    styleMode: RearScreenStyleMode.editorial,
  );

  static const mi17ProMax = RearScreenCalibration(
    preset: 'mi17promax',
    canvasWidth: 976,
    canvasHeight: 596,
    cutoutWidth: 296,
    cornerRadius: 96,
    offsetX: 0,
    offsetY: 0,
    aodEnabled: true,
    styleMode: RearScreenStyleMode.editorial,
  );

  RearScreenCalibration copyWith({
    String? preset,
    int? canvasWidth,
    int? canvasHeight,
    int? cutoutWidth,
    int? cornerRadius,
    int? offsetX,
    int? offsetY,
    bool? aodEnabled,
    bool? showTaskDetails,
    bool? autoCompanion,
    bool? ambientMotion,
    int? manualWorkStartedAt,
    RearScreenStyleMode? styleMode,
  }) =>
      RearScreenCalibration(
        preset: preset ?? this.preset,
        canvasWidth: canvasWidth ?? this.canvasWidth,
        canvasHeight: canvasHeight ?? this.canvasHeight,
        cutoutWidth: cutoutWidth ?? this.cutoutWidth,
        cornerRadius: cornerRadius ?? this.cornerRadius,
        offsetX: offsetX ?? this.offsetX,
        offsetY: offsetY ?? this.offsetY,
        aodEnabled: aodEnabled ?? this.aodEnabled,
        showTaskDetails: showTaskDetails ?? this.showTaskDetails,
        autoCompanion: autoCompanion ?? this.autoCompanion,
        ambientMotion: ambientMotion ?? this.ambientMotion,
        manualWorkStartedAt: manualWorkStartedAt ?? this.manualWorkStartedAt,
        styleMode: styleMode ?? this.styleMode,
      );

  factory RearScreenCalibration.fromJson(Map<String, dynamic> json) =>
      RearScreenCalibration(
        preset: json['preset'] as String,
        canvasWidth: (json['canvasWidth'] as num).toInt(),
        canvasHeight: (json['canvasHeight'] as num).toInt(),
        cutoutWidth: (json['cutoutWidth'] as num).toInt(),
        cornerRadius: (json['cornerRadius'] as num).toInt(),
        offsetX: (json['offsetX'] as num).toInt(),
        offsetY: (json['offsetY'] as num).toInt(),
        aodEnabled: json['aodEnabled'] as bool,
        showTaskDetails: json['showTaskDetails'] == true,
        autoCompanion: json['autoCompanion'] == true,
        ambientMotion: json['ambientMotion'] != false,
        manualWorkStartedAt: _parseOptionalNonNegativeInt(json['manualWorkStartedAt']) ?? 0,
        styleMode: RearScreenStyleMode.fromWire(json['styleMode']),
      );

  Map<String, dynamic> toJson() => {
        'preset': preset,
        'canvasWidth': canvasWidth,
        'canvasHeight': canvasHeight,
        'cutoutWidth': cutoutWidth,
        'cornerRadius': cornerRadius,
        'offsetX': offsetX,
        'offsetY': offsetY,
        'aodEnabled': aodEnabled,
        if (showTaskDetails) 'showTaskDetails': true,
        if (autoCompanion) 'autoCompanion': true,
        if (!ambientMotion) 'ambientMotion': false,
        if (manualWorkStartedAt > 0) 'manualWorkStartedAt': manualWorkStartedAt,
        'styleMode': styleMode.wireValue,
      };
}

/// 出游带回的单张旅途明信片（与 packages/protocol/types.ts 严格一致）
class TravelPostcard {
  const TravelPostcard({
    required this.id,
    required this.destinationId,
    required this.title,
    required this.note,
    required this.collectedAt,
    required this.durationHours,
  });

  final String id;
  final String destinationId;
  final String title;
  final String note;
  final int collectedAt;
  final int durationHours;

  factory TravelPostcard.fromJson(Map<String, dynamic> json) => TravelPostcard(
        id: json['id'] as String,
        destinationId: json['destinationId'] as String,
        title: json['title'] as String,
        note: json['note'] as String,
        collectedAt: (json['collectedAt'] as num).toInt(),
        durationHours: (json['durationHours'] as num).toInt(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'destinationId': destinationId,
        'title': title,
        'note': note,
        'collectedAt': collectedAt,
        'durationHours': durationHours,
      };
}

class TravelPostcardTemplate {
  const TravelPostcardTemplate({
    required this.destinationId,
    required this.title,
    required this.note,
    this.minHours = 4,
  });

  final String destinationId;
  final String title;
  final String note;

  /// 触发该目的地所需最短出游小时数（4 = 常规 6 地；6 = 深度稀有 6 地）
  final int minHours;
}

const int maxTravelPostcards = 24;

/// 内置 12 张方向 A 陶瓷美学旅途明信片目录（前 6 张常规 4h+，后 6 张深度稀有 6h+；与 TS 严格同序）
const List<TravelPostcardTemplate> travelPostcardCatalog = [
  TravelPostcardTemplate(
    destinationId: 'jingdezhen_kiln',
    title: '景德镇 · 清晨柴窑',
    note: '天刚泛白时蹲在窑口听木柴轻响，带回一缕温润松烟气。',
    minHours: 4,
  ),
  TravelPostcardTemplate(
    destinationId: 'arashiyama_tea',
    title: '岚山 · 竹影茶寮',
    note: '在廊下晒着微风小憩，茶碗边落了一片很轻的竹叶。',
    minHours: 4,
  ),
  TravelPostcardTemplate(
    destinationId: 'hakone_mist',
    title: '箱根 · 雾中汤泉',
    note: '山岚把石阶润得发亮，暖雾里把绒羽理得蓬松又干净。',
    minHours: 4,
  ),
  TravelPostcardTemplate(
    destinationId: 'kamakura_tram',
    title: '镰仓 · 海风电车',
    note: '守在平交道口数过三趟绿皮车，海面碎金像暖琥珀。',
    minHours: 4,
  ),
  TravelPostcardTemplate(
    destinationId: 'chiangmai_clay',
    title: '清迈 · 陶土市集',
    note: '在手拉坯作坊旁看了一整个下午，收集到一枚素陶小铃。',
    minHours: 4,
  ),
  TravelPostcardTemplate(
    destinationId: 'hokkaido_snow',
    title: '小樽 · 初雪木屋',
    note: '窗台积起薄薄一层新雪，窝在暖灯下写完这张明信片。',
    minHours: 4,
  ),
  TravelPostcardTemplate(
    destinationId: 'longquan_celadon',
    title: '龙泉 · 青瓷古窑',
    note: '山间古窑炉火初熄，捧回一枚泛着雨后天青色的试片。',
    minHours: 6,
  ),
  TravelPostcardTemplate(
    destinationId: 'kyoto_moss',
    title: '京都 · 苔寺微雨',
    note: '细雨把青苔洗得温润，在檐下静坐一整个午后。',
    minHours: 6,
  ),
  TravelPostcardTemplate(
    destinationId: 'yixing_teapot',
    title: '宜兴 · 紫砂老巷',
    note: '青石巷里飘着老茶香，学着匠人把壶盖轻轻合上。',
    minHours: 6,
  ),
  TravelPostcardTemplate(
    destinationId: 'dunhuang_dune',
    title: '敦煌 · 鸣沙落日',
    note: '沙丘被暮光染成暖琥珀，远方驼铃像一声轻轻的提醒。',
    minHours: 6,
  ),
  TravelPostcardTemplate(
    destinationId: 'hallstatt_lake',
    title: '哈尔施塔特 · 晨雾湖畔',
    note: '木船划开静默的镜面湖水，山影落在瓷白杯沿。',
    minHours: 6,
  ),
  TravelPostcardTemplate(
    destinationId: 'reykjavik_aurora',
    title: '雷克雅未克 · 极夜暖窗',
    note: '窗外星霜低垂，屋里炉火正暖，给熬夜写代码的你留了一盏灯。',
    minHours: 6,
  ),
];

class PocketPetSnapshot {
  const PocketPetSnapshot({
    required this.schemaVersion,
    required this.pet,
    required this.stats,
    required this.expression,
    required this.activity,
    required this.events,
    required this.inventory,
    required this.agentBridge,
    required this.pendingDecisions,
    required this.voice,
    required this.calibration,
    this.postcards = const [],
  });

  final int schemaVersion;
  final PetProfile pet;
  final PetStats stats;
  final PetMoodExpression expression;
  final PetActivity activity;
  final PetEvents events;
  final PetInventory inventory;
  final AgentBridgeStatus agentBridge;
  final List<PendingDecision> pendingDecisions;
  final VoiceState voice;
  final RearScreenCalibration calibration;
  final List<TravelPostcard> postcards;

  PocketPetSnapshot copyWith({
    PetProfile? pet,
    PetStats? stats,
    PetMoodExpression? expression,
    PetActivity? activity,
    PetEvents? events,
    PetInventory? inventory,
    AgentBridgeStatus? agentBridge,
    List<PendingDecision>? pendingDecisions,
    VoiceState? voice,
    RearScreenCalibration? calibration,
    List<TravelPostcard>? postcards,
  }) =>
      PocketPetSnapshot(
        schemaVersion: schemaVersion,
        pet: pet ?? this.pet,
        stats: stats ?? this.stats,
        expression: expression ?? this.expression,
        activity: activity ?? this.activity,
        events: events ?? this.events,
        inventory: inventory ?? this.inventory,
        agentBridge: agentBridge ?? this.agentBridge,
        pendingDecisions: pendingDecisions ?? this.pendingDecisions,
        voice: voice ?? this.voice,
        calibration: calibration ?? this.calibration,
        postcards: postcards ?? this.postcards,
      );

  factory PocketPetSnapshot.fromJson(Map<String, dynamic> json) {
    if (json.containsKey('rearVersion')) {
      throw const FormatException('背屏投影不可用作主存档');
    }
    return PocketPetSnapshot(
        schemaVersion: (json['schemaVersion'] as num).toInt(),
        pet: PetProfile.fromJson(json['pet'] as Map<String, dynamic>),
        stats: PetStats.fromJson(json['stats'] as Map<String, dynamic>),
        expression: PetMoodExpression.fromWire(json['expression'] as String),
        activity: PetActivity.fromJson(json['activity'] as Map<String, dynamic>),
        events: PetEvents.fromJson(json['events'] as Map<String, dynamic>),
        inventory:
            PetInventory.fromJson(json['inventory'] as Map<String, dynamic>),
        agentBridge: AgentBridgeStatus.fromJson(
          json['agentBridge'] as Map<String, dynamic>,
        ),
        pendingDecisions: (json['pendingDecisions'] as List<dynamic>)
            .map((e) => PendingDecision.fromJson(e as Map<String, dynamic>))
            .toList(),
        voice: VoiceState.fromJson(json['voice'] as Map<String, dynamic>),
        calibration: RearScreenCalibration.fromJson(
          json['calibration'] as Map<String, dynamic>,
        ),
        postcards: (json['postcards'] as List<dynamic>?)
                ?.map((e) => TravelPostcard.fromJson(e as Map<String, dynamic>))
                .toList(growable: false) ??
            const [],
      );
  }

  Map<String, dynamic> toJson() => {
        'schemaVersion': schemaVersion,
        'pet': pet.toJson(),
        'stats': stats.toJson(),
        'expression': expression.wireValue,
        'activity': activity.toJson(),
        'events': events.toJson(),
        'inventory': inventory.toJson(),
        'agentBridge': agentBridge.toJson(),
        'pendingDecisions': pendingDecisions.map((e) => e.toJson()).toList(),
        'voice': voice.toJson(),
        'calibration': calibration.toJson(),
        if (postcards.isNotEmpty)
          'postcards': postcards.map((e) => e.toJson()).toList(),
      };
}

/// 跨端统一用户动作指令
sealed class PetAction {
  const PetAction();

  factory PetAction.fromJson(Map<String, dynamic> json) {
    final type = json['type'] as String;
    return switch (type) {
      'feed' => const FeedAction(),
      'snack' => const SnackAction(),
      'clean' => const CleanAction(),
      'medicine' => const MedicineAction(),
      'pet_tap' => PetTapAction(
          comboCount: (json['comboCount'] as num?)?.round(),
        ),
      'collect_coins' => const CollectCoinsAction(),
      'start_activity' => StartActivityAction(
          activityType: PetActivityType.fromWire(json['activityType'] as String),
          label: json['label'] as String?,
          durationHours: (json['durationHours'] as num?)?.toInt(),
        ),
      'cancel_activity' => const CancelActivityAction(),
      'resolve_decision' => ResolveDecisionAction(
          DecisionResolution.fromJson(
            json['resolution'] as Map<String, dynamic>,
          ),
        ),
      'equip_accessories' => EquipAccessoriesAction(
          head: (json['head'] as num?)?.round(),
          face: (json['face'] as num?)?.round(),
          neck: (json['neck'] as num?)?.round(),
        ),
      'switch_evolution_path' => SwitchEvolutionPathAction(
          (json['path'] as num?)?.round() ?? 0,
          payWithShards: json['payWithShards'] == true,
        ),
      'claim_daily_checkin' => const ClaimDailyCheckInAction(),
      'claim_achievement_reward' => ClaimAchievementRewardAction(
          (json['achievementId'] as String?) ?? '',
        ),
      'buy_accessory' => BuyAccessoryAction(
          slot: (json['slot'] as String?) ?? '',
          value: (json['value'] as num?)?.round() ?? 0,
          currency: (json['currency'] as String?) == 'kiln_shards'
              ? 'kiln_shards'
              : 'coins',
        ),
      'redeem_stamp_item' => RedeemStampItemAction(
          (json['itemId'] as String?) ?? '',
        ),
      'use_kiln_tea' => const UseKilnTeaAction(),
      'claim_weekly_journal' => const ClaimWeeklyJournalAction(),
      'buy_coaster' => BuyCoasterAction(
          coasterId: (json['coasterId'] as String?) ?? 'none',
          currency: (json['currency'] as String?) ?? coasterCurrencyCoins,
        ),
      'equip_coaster' => EquipCoasterAction(
          (json['coasterId'] as String?) ?? 'none',
        ),
      _ => throw ArgumentError('未知动作类型: $type'),
    };
  }
}

class FeedAction extends PetAction {
  const FeedAction();
}

class SnackAction extends PetAction {
  const SnackAction();
}

class CleanAction extends PetAction {
  const CleanAction();
}

class MedicineAction extends PetAction {
  const MedicineAction();
}

class PetTapAction extends PetAction {
  const PetTapAction({this.comboCount});

  /// 本轮连击当前击数；缺省（旧背屏包 / 旧快照）时保持原有单次收益语义
  final int? comboCount;
}

class CollectCoinsAction extends PetAction {
  const CollectCoinsAction();
}

class StartActivityAction extends PetAction {
  const StartActivityAction({
    required this.activityType,
    this.label,
    this.durationHours,
  });

  final PetActivityType activityType;
  final String? label;
  final int? durationHours;
}

class CancelActivityAction extends PetAction {
  const CancelActivityAction();
}

class ResolveDecisionAction extends PetAction {
  const ResolveDecisionAction(this.resolution);

  final DecisionResolution resolution;
}

/// 佩戴 / 卸下模块化微配饰（未提供的槽位保持原样，0 表示卸下）
class EquipAccessoriesAction extends PetAction {
  const EquipAccessoriesAction({this.head, this.face, this.neck});

  final int? head;
  final int? face;
  final int? neck;
}

/// 窑变重塑：LV.20 器灵及以上免费生效；LV.10~19 成年阶段传 payWithShards=true 可消耗 5 青釉窑晶提前重塑
class SwitchEvolutionPathAction extends PetAction {
  const SwitchEvolutionPathAction(this.path, {this.payWithShards = false});

  final int path;
  final bool payWithShards;
}

/// 领取每日暖灶签到釉币（按东八区确定性日序防重放）
class ClaimDailyCheckInAction extends PetAction {
  const ClaimDailyCheckInAction();
}

/// 领取已达成日常轻成就的一次性三币赏金
class ClaimAchievementRewardAction extends PetAction {
  const ClaimAchievementRewardAction(this.achievementId);

  final String achievementId;
}

/// 使用暖琥珀釉币或青釉窑晶提前购入永久拥有的 3D 微配饰
class BuyAccessoryAction extends PetAction {
  const BuyAccessoryAction({
    required this.slot,
    required this.value,
    this.currency = 'coins',
  });

  /// 'head' | 'face' | 'neck'
  final String slot;
  final int value;

  /// 'coins' | 'kiln_shards'
  final String currency;
}

/// 在旅途邮戳驿站消耗邮戳兑换专属补给/茶歇/窑晶
class RedeemStampItemAction extends PetAction {
  const RedeemStampItemAction(this.itemId);

  final String itemId;
}

/// 消耗青釉窑晶饮用「窑火灵感茶」，立即获得经验与心情
class UseKilnTeaAction extends PetAction {
  const UseKilnTeaAction();
}

/// 领取每周窑口手札三项任务完结大礼盒（窑晶匣）
class ClaimWeeklyJournalAction extends PetAction {
  const ClaimWeeklyJournalAction();
}

/// 购入客厅陶瓷茶托底座（支持釉币 / 青釉窑晶 / 旅途邮戳）
class BuyCoasterAction extends PetAction {
  const BuyCoasterAction({
    required this.coasterId,
    this.currency = coasterCurrencyCoins,
  });

  final String coasterId;
  final String currency;
}

/// 切换客厅已拥有的陶瓷茶托底座
class EquipCoasterAction extends PetAction {
  const EquipCoasterAction(this.coasterId);

  final String coasterId;
}


/// 用于 Provider 展示的单向数据，修订号由 SQLite 事务分配。不可作为主屏存档恢复。
class RearScreenSnapshotLite {
  const RearScreenSnapshotLite(this._fields);
  final Map<String, dynamic> _fields;

  Map<String, dynamic> toJson() => Map.unmodifiable(_fields);
}
