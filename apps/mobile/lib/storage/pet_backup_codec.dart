import 'dart:convert';

import '../engine/pet_engine.dart';
import '../protocol/decision_history.dart';
import '../protocol/models.dart';
import '../services/voice_timeline.dart';

/// 宠物完整存档备份负载（严禁包含任何 Bearer Token 或 API Key 等敏感凭据）
class PetBackupPayload {
  const PetBackupPayload({
    required this.exportedAt,
    required this.snapshot,
    this.history = const [],
    this.voiceTimeline = const [],
  });

  final int exportedAt;
  final PocketPetSnapshot snapshot;
  final List<DecisionHistoryEntry> history;
  final List<VoiceTimelineEntry> voiceTimeline;
}

/// 宠物存档 JSON 备份编解码器（严格校验结构、钳位数值并通过 settleState 守住状态机不变量）
class PetBackupCodec {
  static const String formatTag = 'pocket_pet_backup';
  static const int currentBackupVersion = 1;
  static const int maxHistoryEntries = 50;

  /// 将当前快照、决策历史与语音时间轴序列化为可迁移备份 JSON（自动剥离敏感凭据）
  static String encode({
    required PocketPetSnapshot snapshot,
    List<DecisionHistoryEntry> history = const [],
    List<VoiceTimelineEntry> voiceTimeline = const [],
    int? exportedAtMs,
  }) {
    final now = exportedAtMs ?? DateTime.now().millisecondsSinceEpoch;
    final payload = <String, dynamic>{
      'format': formatTag,
      'backupVersion': currentBackupVersion,
      'exportedAt': now,
      'snapshot': snapshot.toJson(),
      'history': history
          .take(maxHistoryEntries)
          .map(
            (e) => <String, dynamic>{
              'decision': e.decision.toJson(),
              'outcome': e.outcome,
              'resolvedAt': e.resolvedAt,
              if (e.selectedOptionLabel != null)
                'selectedOptionLabel': e.selectedOptionLabel,
              if (e.resolvedFrom != null) 'resolvedFrom': e.resolvedFrom,
              if (e.voiceNote != null && e.voiceNote!.isNotEmpty)
                'voiceNote': e.voiceNote,
            },
          )
          .toList(growable: false),
      'voiceTimeline': voiceTimeline
          .take(kMaxVoiceTimelineEntries)
          .map((e) => e.toJson())
          .toList(growable: false),
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// 解析并校验备份 JSON，返回经状态机不变量归一化后的安全存档
  static PetBackupPayload decode(String rawJson, {int? settleAtMs}) {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('备份内容为空，请粘贴完整的 Pocket Pet 存档 JSON。');
    }

    final dynamic decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      throw const FormatException('备份内容不是合法的 JSON 格式，请检查是否粘贴完整。');
    }

    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('存档根节点必须为 JSON 对象。');
    }

    if (decoded['format'] != formatTag) {
      throw const FormatException('未识别的存档格式（缺少 pocket_pet_backup 标识）。');
    }

    final version = (decoded['backupVersion'] as num?)?.toInt();
    if (version != currentBackupVersion) {
      throw FormatException('暂不支持的存档版本：${version ?? '未知'}。');
    }

    final rawSnapshot = decoded['snapshot'];
    if (rawSnapshot is! Map<String, dynamic>) {
      throw const FormatException('存档缺少有效的宠物快照数据（snapshot）。');
    }
    if ((rawSnapshot['schemaVersion'] as num?)?.toInt() != 1) {
      throw const FormatException('快照协议版本不受支持（仅支持 schemaVersion = 1）。');
    }

    final PocketPetSnapshot parsedSnapshot;
    try {
      parsedSnapshot = PocketPetSnapshot.fromJson(rawSnapshot);
    } catch (_) {
      throw const FormatException('宠物快照字段不完整或已损坏，无法恢复。');
    }

    final sanitized = _sanitizeSnapshot(
      parsedSnapshot,
      settleAtMs: settleAtMs,
    );

    final history = <DecisionHistoryEntry>[];
    final rawHistory = decoded['history'];
    if (rawHistory is List) {
      for (final item in rawHistory.take(maxHistoryEntries)) {
        if (item is! Map<String, dynamic>) continue;
        final rawDec = item['decision'];
        if (rawDec is! Map<String, dynamic>) continue;
        try {
          history.add(
            DecisionHistoryEntry(
              decision: PendingDecision.fromJson(rawDec),
              outcome: (item['outcome'] as String?) ?? 'approved',
              resolvedAt: (item['resolvedAt'] as num?)?.toInt() ?? 0,
              selectedOptionLabel: item['selectedOptionLabel'] as String?,
              resolvedFrom: item['resolvedFrom'] as String?,
              voiceNote: item['voiceNote'] as String?,
            ),
          );
        } catch (_) {
          // 跳过单条损坏历史，不影响核心宠物存档恢复
        }
      }
    }

    final voiceTimeline = <VoiceTimelineEntry>[];
    final rawVoice = decoded['voiceTimeline'];
    if (rawVoice is List) {
      for (final item in rawVoice.take(kMaxVoiceTimelineEntries)) {
        if (item is! Map<String, dynamic>) continue;
        try {
          final entry = VoiceTimelineEntry.fromJson(item);
          if (entry.transcript.isNotEmpty || entry.replyText.isNotEmpty) {
            voiceTimeline.add(entry);
          }
        } catch (_) {
          // 跳过损坏语音条目
        }
      }
    }

    final exportedAt =
        (decoded['exportedAt'] as num?)?.toInt() ?? sanitized.events.lastTickAt;

    return PetBackupPayload(
      exportedAt: exportedAt,
      snapshot: sanitized,
      history: List<DecisionHistoryEntry>.unmodifiable(history),
      voiceTimeline: List<VoiceTimelineEntry>.unmodifiable(voiceTimeline),
    );
  }

  static PocketPetSnapshot _sanitizeSnapshot(
    PocketPetSnapshot raw, {
    int? settleAtMs,
  }) {
    final safeName = raw.pet.name.trim().isEmpty ? '糯米' : raw.pet.name.trim();
    final safePet = raw.pet.copyWith(
      name: safeName.length > 12 ? safeName.substring(0, 12) : safeName,
      level: raw.pet.level.clamp(1, 999),
      exp: raw.pet.exp < 0 ? 0 : raw.pet.exp,
      coins: raw.pet.coins < 0 ? 0 : raw.pet.coins,
      evolutionPath: raw.pet.evolutionPath.clamp(0, 3),
      ascensionTier: raw.pet.ascensionTier.clamp(0, 3),
      accessories: normalizeAccessories(raw.pet.accessories),
      maxTapCombo: raw.pet.maxTapCombo < 0 ? 0 : raw.pet.maxTapCombo,
      lastCheckInDay:
          raw.pet.lastCheckInDay != null && raw.pet.lastCheckInDay! >= 0
              ? raw.pet.lastCheckInDay
              : null,
      clearLastCheckInDay:
          raw.pet.lastCheckInDay == null || raw.pet.lastCheckInDay! < 0,
      checkInStreak: raw.pet.checkInStreak < 0 ? 0 : raw.pet.checkInStreak,
      claimedAchievements: raw.pet.claimedAchievements
          .where(achievementRewards.containsKey)
          .toSet()
          .toList(growable: false),
      ownedAccessories: raw.pet.ownedAccessories
          .where(accessoryShopCatalog.containsKey)
          .toSet()
          .toList(growable: false),
      kilnShards: raw.pet.kilnShards < 0 ? 0 : raw.pet.kilnShards,
      travelStamps: raw.pet.travelStamps < 0 ? 0 : raw.pet.travelStamps,
      dailyExpDay:
          raw.pet.dailyExpDay != null && raw.pet.dailyExpDay! >= 0
              ? raw.pet.dailyExpDay
              : null,
      clearDailyExpDay:
          raw.pet.dailyExpDay == null || raw.pet.dailyExpDay! < 0,
      dailyFirstFeedClaimed: raw.pet.dailyFirstFeedClaimed,
      dailyFirstDecisionClaimed: raw.pet.dailyFirstDecisionClaimed,
      dailyTapExpEarned: raw.pet.dailyTapExpEarned.clamp(0, dailyTapExpCap),
      weeklyJournalWeek: raw.pet.weeklyJournalWeek != null &&
              raw.pet.weeklyJournalWeek! >= 0
          ? raw.pet.weeklyJournalWeek
          : null,
      clearWeeklyJournalWeek: raw.pet.weeklyJournalWeek == null ||
          raw.pet.weeklyJournalWeek! < 0,
      weeklyFeedCount: raw.pet.weeklyFeedCount.clamp(0, 9999),
      weeklyTravelCount: raw.pet.weeklyTravelCount.clamp(0, 9999),
      weeklyWorkCount: raw.pet.weeklyWorkCount.clamp(0, 9999),
      weeklyRewardClaimed: raw.pet.weeklyRewardClaimed,
      ownedCoasters: raw.pet.ownedCoasters
          .where((id) => id != 'none' && coasterCatalog.containsKey(id))
          .toSet()
          .toList(growable: false),
      equippedCoaster: raw.pet.equippedCoaster == 'none' ||
              raw.pet.ownedCoasters.contains(raw.pet.equippedCoaster)
          ? raw.pet.equippedCoaster
          : 'none',
    );
    final safeStats = raw.stats.copyWith(
      hunger: raw.stats.hunger.clamp(0, 100),
      hygiene: raw.stats.hygiene.clamp(0, 100),
      mood: raw.stats.mood.clamp(0, 100),
      health: raw.stats.health.clamp(15, 100),
    );
    final safeInv = raw.inventory.copyWith(
      food: raw.inventory.food < 0 ? 0 : raw.inventory.food,
      snack: raw.inventory.snack < 0 ? 0 : raw.inventory.snack,
      medicine: raw.inventory.medicine < 0 ? 0 : raw.inventory.medicine,
    );
    final safePostcards = raw.postcards.length > maxTravelPostcards
        ? raw.postcards.sublist(raw.postcards.length - maxTravelPostcards)
        : raw.postcards;

    final cleaned = raw.copyWith(
      pet: safePet,
      stats: safeStats,
      inventory: safeInv,
      postcards: safePostcards,
    );
    final settled = settleAtMs != null
        ? settleState(cleaned, settleAtMs)
        : cleaned;
    return settled.copyWith(expression: deriveExpression(settled));
  }
}
