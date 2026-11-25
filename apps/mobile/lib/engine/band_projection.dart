// 小米手环腕上精简快照投影（Dart 1:1 实现，与 packages/engine/src/bandProjection.ts 严格一致）
// 供 Flutter 主屏每次落盘权威快照时同步预序列化，供 Android 原生 Interconnect 零引擎唤醒直读。

import '../protocol/models.dart';
import 'pet_engine.dart';

/// 小米手环精简快照序列化体积红线（字节）
const int bandSnapshotMaxBytes = 1200;

/// 腕上精简投影文本码点截断上限（与 packages/protocol/types.ts 严格同步）
abstract final class BandTextLimits {
  static const int petName = 8;
  static const int decisionSource = 12;
  static const int decisionTitle = 18;
  static const int decisionSummary = 36;
  static const int optionLabel = 10;
  static const int maxOptions = 3;
  static const int agentTask = 20;
  static const int voiceSubtitle = 48;
}

class BandDecisionOptionLite {
  const BandDecisionOptionLite({
    required this.id,
    required this.label,
    this.rec = false,
  });

  final String id;
  final String label;
  final bool rec;

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        if (rec) 'rec': true,
      };
}

class BandDecisionLite {
  const BandDecisionLite({
    required this.id,
    required this.src,
    required this.kind,
    required this.risk,
    required this.title,
    required this.summary,
    this.options,
    required this.expAt,
  });

  final String id;
  final String src;
  final DecisionKind kind;
  final DecisionRiskLevel risk;
  final String title;
  final String summary;
  final List<BandDecisionOptionLite>? options;
  final int expAt;

  Map<String, dynamic> toJson() => {
        'id': id,
        'src': src,
        'kind': kind.wireValue,
        'risk': risk.wireValue,
        'title': title,
        'summary': summary,
        if (options != null && options!.isNotEmpty)
          'options': options!.map((e) => e.toJson()).toList(growable: false),
        'expAt': expAt,
      };
}

class BandSnapshotLite {
  const BandSnapshotLite({
    required this.rev,
    required this.ts,
    required this.petName,
    required this.stageIndex,
    required this.moodIndex,
    required this.evolutionPath,
    required this.ascensionTier,
    required this.level,
    required this.coins,
    required this.isSick,
    required this.hunger,
    required this.hygiene,
    required this.mood,
    required this.health,
    required this.foodCount,
    required this.medicineCount,
    required this.activityType,
    required this.activityEndsAt,
    required this.agentConnected,
    required this.agentActiveCount,
    this.agentTask,
    required this.pendingCount,
    this.topDecision,
    required this.voiceStatus,
    this.voiceSubtitle,
    required this.voiceUpdatedAt,
  });

  final int rev;
  final int ts;
  final String petName;
  final int stageIndex;
  final int moodIndex;
  final int evolutionPath;
  final int ascensionTier;
  final int level;
  final int coins;
  final bool isSick;
  final int hunger;
  final int hygiene;
  final int mood;
  final int health;
  final int foodCount;
  final int medicineCount;
  final PetActivityType activityType;
  final int activityEndsAt;
  final bool agentConnected;
  final int agentActiveCount;
  final String? agentTask;
  final int pendingCount;
  final BandDecisionLite? topDecision;
  final String voiceStatus;
  final String? voiceSubtitle;
  final int voiceUpdatedAt;

  Map<String, dynamic> toJson() => {
        'v': 1,
        'rev': rev,
        'ts': ts,
        'pet': {
          'name': petName,
          'stage': stageIndex,
          'mood': moodIndex,
          'path': evolutionPath,
          'tier': ascensionTier,
          'lv': level,
          'coins': coins,
          'sick': isSick,
        },
        'stats': {
          'h': hunger,
          'c': hygiene,
          'm': mood,
          'hp': health,
        },
        'inv': {
          'food': foodCount,
          'med': medicineCount,
        },
        'act': {
          'type': activityType.wireValue,
          'endsAt': activityEndsAt,
        },
        'agent': {
          'on': agentConnected,
          'cnt': agentActiveCount,
          if (agentTask != null && agentTask!.isNotEmpty) 'task': agentTask,
        },
        'pendingCount': pendingCount,
        if (topDecision != null) 'topDecision': topDecision!.toJson(),
        'voice': {
          'st': voiceStatus,
          if (voiceSubtitle != null && voiceSubtitle!.isNotEmpty)
            'sub': voiceSubtitle,
          'at': voiceUpdatedAt,
        },
      };
}

/// 按 Unicode 码点安全截断文本，与 TS 端 Array.from 切片完全等价。
String truncateCodePoints(String raw, int maxLen) {
  final trimmed = raw.trim();
  final points = trimmed.runes.toList(growable: false);
  if (points.length <= maxLen) return trimmed;
  if (maxLen <= 1) return '…';
  return '${String.fromCharCodes(points.take(maxLen - 1))}…';
}

int _riskPriority(DecisionRiskLevel level) => switch (level) {
      DecisionRiskLevel.critical => 3,
      DecisionRiskLevel.high => 2,
      DecisionRiskLevel.medium => 1,
      DecisionRiskLevel.low => 0,
    };

int _compareDecisionsForBand(PendingDecision a, PendingDecision b) {
  final riskDiff = _riskPriority(b.riskLevel) - _riskPriority(a.riskLevel);
  if (riskDiff != 0) return riskDiff;
  if (a.createdAt != b.createdAt) return a.createdAt.compareTo(b.createdAt);
  return a.decisionId.compareTo(b.decisionId);
}

BandDecisionLite _projectDecision(PendingDecision decision) {
  List<BandDecisionOptionLite>? options;
  final rawOptions = decision.options;
  if (decision.kind == DecisionKind.choice &&
      rawOptions != null &&
      rawOptions.isNotEmpty) {
    options = rawOptions
        .take(BandTextLimits.maxOptions)
        .map(
          (opt) => BandDecisionOptionLite(
            id: opt.id,
            label: truncateCodePoints(opt.label, BandTextLimits.optionLabel),
            rec: opt.recommended == true,
          ),
        )
        .toList(growable: false);
  }
  return BandDecisionLite(
    id: decision.decisionId,
    src: truncateCodePoints(decision.source, BandTextLimits.decisionSource),
    kind: decision.kind,
    risk: decision.riskLevel,
    title: truncateCodePoints(decision.title, BandTextLimits.decisionTitle),
    summary: truncateCodePoints(
      decision.summary,
      BandTextLimits.decisionSummary,
    ),
    options: options,
    expAt: decision.expiresAt,
  );
}

/// 纯函数：先调用 settleState 推进至 nowMs，再投影为小米手环精简快照（≤ 1.2 KB）。
BandSnapshotLite projectBandSnapshot(PocketPetSnapshot snapshot, int nowMs) {
  final settled = settleState(snapshot, nowMs);
  final activeDecisions = settled.pendingDecisions
      .where((item) => item.expiresAt > nowMs)
      .toList(growable: false)
    ..sort(_compareDecisionsForBand);

  final agentTaskRaw = settled.agentBridge.currentTaskSummary?.trim() ?? '';
  final agentTask = agentTaskRaw.isEmpty
      ? null
      : truncateCodePoints(agentTaskRaw, BandTextLimits.agentTask);

  final replyRaw = settled.voice.replyText?.trim() ?? '';
  final transcriptRaw = settled.voice.transcript?.trim() ?? '';
  final rawSub = replyRaw.isNotEmpty ? replyRaw : transcriptRaw;
  final voiceSub = rawSub.isEmpty
      ? null
      : truncateCodePoints(rawSub, BandTextLimits.voiceSubtitle);

  var rev = settled.events.lastTickAt;
  if (settled.agentBridge.updatedAt > rev) rev = settled.agentBridge.updatedAt;
  if (settled.voice.updatedAt > rev) rev = settled.voice.updatedAt;

  return BandSnapshotLite(
    rev: rev,
    ts: settled.events.lastTickAt,
    petName: truncateCodePoints(settled.pet.name, BandTextLimits.petName),
    stageIndex: settled.pet.stage.riveIndex,
    moodIndex: settled.expression.riveIndex,
    evolutionPath: settled.pet.evolutionPath.clamp(0, 3),
    ascensionTier: settled.pet.ascensionTier.clamp(0, 3),
    level: settled.pet.level < 1 ? 1 : settled.pet.level,
    coins: settled.pet.coins < 0 ? 0 : settled.pet.coins,
    isSick: settled.stats.isSick,
    hunger: settled.stats.hunger,
    hygiene: settled.stats.hygiene,
    mood: settled.stats.mood,
    health: settled.stats.health,
    foodCount: settled.inventory.food < 0 ? 0 : settled.inventory.food,
    medicineCount:
        settled.inventory.medicine < 0 ? 0 : settled.inventory.medicine,
    activityType: settled.activity.type,
    activityEndsAt: settled.activity.endsAt,
    agentConnected: settled.agentBridge.connected,
    agentActiveCount:
        settled.agentBridge.activeCount < 0 ? 0 : settled.agentBridge.activeCount,
    agentTask: agentTask,
    pendingCount: activeDecisions.length,
    topDecision: activeDecisions.isEmpty
        ? null
        : _projectDecision(activeDecisions.first),
    voiceStatus: settled.voice.status,
    voiceSubtitle: voiceSub,
    voiceUpdatedAt: settled.voice.updatedAt,
  );
}
