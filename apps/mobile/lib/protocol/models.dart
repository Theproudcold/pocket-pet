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
      };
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

/// 模块化微配饰佩戴槽位（head 0~2 / face 0~1 / neck 0~3）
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
        head: _clampJsonInt(json?['head'], 0, 2),
        face: _clampJsonInt(json?['face'], 0, 1),
        neck: _clampJsonInt(json?['neck'], 0, 3),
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
  });

  final PetActivityType type;
  final String? label;
  final int startedAt;
  final int endsAt;

  factory PetActivity.fromJson(Map<String, dynamic> json) => PetActivity(
        type: PetActivityType.fromWire(json['type'] as String),
        label: json['label'] as String?,
        startedAt: (json['startedAt'] as num).toInt(),
        endsAt: (json['endsAt'] as num).toInt(),
      );

  Map<String, dynamic> toJson() => {
        'type': type.wireValue,
        if (label != null) 'label': label,
        'startedAt': startedAt,
        'endsAt': endsAt,
      };
}

class PetEvents {
  const PetEvents({
    required this.poopCount,
    required this.coinDrop,
    required this.lastTickAt,
  });

  final int poopCount;
  final int coinDrop;
  final int lastTickAt;

  PetEvents copyWith({int? poopCount, int? coinDrop, int? lastTickAt}) =>
      PetEvents(
        poopCount: poopCount ?? this.poopCount,
        coinDrop: coinDrop ?? this.coinDrop,
        lastTickAt: lastTickAt ?? this.lastTickAt,
      );

  factory PetEvents.fromJson(Map<String, dynamic> json) => PetEvents(
        poopCount: (json['poopCount'] as num).toInt(),
        coinDrop: (json['coinDrop'] as num).toInt(),
        lastTickAt: (json['lastTickAt'] as num).toInt(),
      );

  Map<String, dynamic> toJson() => {
        'poopCount': poopCount,
        'coinDrop': coinDrop,
        'lastTickAt': lastTickAt,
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

class AgentBridgeStatus {
  const AgentBridgeStatus({
    required this.connected,
    required this.activeCount,
    this.currentTaskSummary,
    required this.earnedCoinsThisSession,
    required this.updatedAt,
  });

  final bool connected;
  final int activeCount;
  final String? currentTaskSummary;
  final int earnedCoinsThisSession;
  final int updatedAt;

  factory AgentBridgeStatus.fromJson(Map<String, dynamic> json) =>
      AgentBridgeStatus(
        connected: json['connected'] as bool,
        activeCount: (json['activeCount'] as num).toInt(),
        currentTaskSummary: json['currentTaskSummary'] as String?,
        earnedCoinsThisSession: (json['earnedCoinsThisSession'] as num).toInt(),
        updatedAt: (json['updatedAt'] as num).toInt(),
      );

  Map<String, dynamic> toJson() => {
        'connected': connected,
        'activeCount': activeCount,
        if (currentTaskSummary != null)
          'currentTaskSummary': currentTaskSummary,
        'earnedCoinsThisSession': earnedCoinsThisSession,
        'updatedAt': updatedAt,
      };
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
  });

  final String preset;
  final int canvasWidth;
  final int canvasHeight;
  final int cutoutWidth;
  final int cornerRadius;
  final int offsetX;
  final int offsetY;
  final bool aodEnabled;

  static const mi17Pro = RearScreenCalibration(
    preset: 'mi17pro',
    canvasWidth: 904,
    canvasHeight: 572,
    cutoutWidth: 282,
    cornerRadius: 92,
    offsetX: 0,
    offsetY: 0,
    aodEnabled: true,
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
      };
}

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
      );

  factory PocketPetSnapshot.fromJson(Map<String, dynamic> json) =>
      PocketPetSnapshot(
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
      );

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

/// 窑变重塑：仅 LV.20 器灵及以上生效
class SwitchEvolutionPathAction extends PetAction {
  const SwitchEvolutionPathAction(this.path);

  final int path;
}
