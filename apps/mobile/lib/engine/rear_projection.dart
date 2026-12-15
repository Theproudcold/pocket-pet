import '../protocol/models.dart';
import 'pet_engine.dart' show deriveExpression;

String _short(String text, int limit) {
  final clean = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  final chars = clean.runes;
  if (chars.length <= limit) return clean;
  return '${String.fromCharCodes(chars.take(limit - 1))}…';
}

/// 仅投影能完整展示的选项。缺少选项的选择题由副屏规则转交主屏。
Map<String, dynamic> _current(PendingDecision d) {
  final options = d.options ?? const [];
  final compact =
      d.kind == DecisionKind.choice &&
      (d.riskLevel == DecisionRiskLevel.low ||
          d.riskLevel == DecisionRiskLevel.medium) &&
      (d.diffPreview ?? '').isEmpty &&
      (d.commandPreview ?? '').isEmpty &&
      options.length >= 2 &&
      options.length <= 3 &&
      options.every(
        (o) =>
            (o.detail ?? '').trim().isEmpty &&
            o.label.runes.length <= 12 &&
            o.id.length <= 128,
      );
  return {
    'decisionId': d.decisionId,
    'kind': d.kind.wireValue,
    'riskLevel': d.riskLevel.wireValue,
    'createdAt': d.createdAt,
    'expiresAt': d.expiresAt,
    'source': _short(d.source, 16),
    'title': _short(d.title, 32),
    'summary': _short(d.summary, 64),
    if (compact)
      'options': [
        for (final o in options)
          {
            'id': o.id,
            'label': o.label,
            if (o.recommended == true) 'recommended': true,
          },
      ],
  };
}

/// 只读投影与存档隔离。原生层按锁屏状态选择预先编码的公开版或授权版。
RearScreenSnapshotLite projectRearSnapshot(
  PocketPetSnapshot s, {
  bool unlocked = false,
}) {
  final details = unlocked && s.calibration.showTaskDetails;
  final tasks = s.pendingDecisions
      .where((d) => d.expiresAt > s.events.lastTickAt)
      .toList();
  final pet = s.pet.toJson();
  final agent = s.agentBridge;
  final voice = s.voice;
  final subtitle = voice.replyText ?? voice.transcript;
  return RearScreenSnapshotLite({
    'schemaVersion': s.schemaVersion,
    'rearVersion': 1,
    'redacted': !details,
    'pet': {
      for (final key in const [
        'name',
        'species',
        'stage',
        'level',
        'exp',
        'coins',
        'skinId',
        'evolutionPath',
        'ascensionTier',
        'growthTraits',
        'unlockedPaths',
        'accessories',
        'maxTapCombo',
        'kilnShards',
        'travelStamps',
      ])
        key: pet[key],
      // 日、周账本尚未建立时不传空组。有账期则完整保留已领标记及累计值。
      if (s.pet.dailyExpDay != null) ...{
        for (final key in const [
          'dailyExpDay',
          'dailyFirstFeedClaimed',
          'dailyFirstDecisionClaimed',
          'dailyTapExpEarned',
        ])
          key: pet[key],
      },
      if (s.pet.weeklyJournalWeek != null) ...{
        for (final key in const [
          'weeklyJournalWeek',
          'weeklyFeedCount',
          'weeklyTravelCount',
          'weeklyWorkCount',
          'weeklyRewardClaimed',
        ])
          key: pet[key],
      },
    },
    'stats': s.stats.toJson(),
    'events': s.events.toJson(),
    'inventory': s.inventory.toJson(),
    'activity': {
      ...s.activity.toJson()..remove('label'),
      if (details && s.activity.label != null)
        'label': _short(s.activity.label!, 24),
    },
    'travelDestinationIds': [
      if (s.activity.type == PetActivityType.traveling)
        for (final card in s.postcards) card.destinationId,
    ],
    'expression': details
        ? s.expression.wireValue
        : deriveExpression(
            s.copyWith(
              pendingDecisions: const [],
              voice: VoiceState(
                status: 'idle',
                route: voice.route,
                silentSubtitleOnly: voice.silentSubtitleOnly,
                updatedAt: voice.updatedAt,
              ),
            ),
          ).wireValue,
    'calibration': s.calibration.toJson(),
    'agentBridge': {
      'connected': agent.connected,
      'activeCount': agent.activeCount,
      if (agent.workStartedAt != null) 'workStartedAt': agent.workStartedAt,
      if (agent.taskResult != null) 'taskResult': agent.taskResult!.toJson(),
      'earnedCoinsThisSession': agent.earnedCoinsThisSession,
      'updatedAt': agent.updatedAt,
      if (details && agent.currentTaskSummary != null)
        'currentTaskSummary': _short(agent.currentTaskSummary!, 40),
    },
    'voice': {
      'status': details ? voice.status : 'idle',
      'route': voice.route,
      'silentSubtitleOnly': voice.silentSubtitleOnly,
      'updatedAt': voice.updatedAt,
      if (details && subtitle != null) 'replyText': _short(subtitle, 48),
    },
    'pendingCount': tasks.length,
    'pendingDeadlines': [for (final task in tasks) task.expiresAt],
    'pendingDecisions': [
      if (details && tasks.isNotEmpty) _current(tasks.first),
    ],
  });
}
