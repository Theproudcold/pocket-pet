/// 双路语音互动历史单条记录（记录路由来源、转写文本、意图分类与宠物回复）
class VoiceTimelineEntry {
  const VoiceTimelineEntry({
    required this.id,
    required this.route,
    required this.transcript,
    required this.replyText,
    required this.intent,
    required this.action,
    required this.timestampMs,
    this.blockedByRiskPolicy = false,
  });

  final String id;
  final String route; // 'mac_mic' | 'phone_mic'
  final String transcript;
  final String replyText;
  final String intent; // 'decision' | 'pet'
  final String action;
  final int timestampMs;
  final bool blockedByRiskPolicy;

  String get routeLabel => route == 'mac_mic' ? 'Mac 麦' : '本机麦';

  String get intentLabel {
    if (blockedByRiskPolicy) return '安全拦截';
    if (intent == 'decision') {
      return switch (action) {
        'approve' => '语音批准',
        'deny' => '语音拒绝',
        'select' => '语音选型',
        _ => '决策附注',
      };
    }
    return switch (action) {
      'feed' => '口头喂食',
      'snack' => '口头零食',
      'clean' => '口头清洁',
      'medicine' => '口头用药',
      'work' => '口头打工',
      'study' => '口头学习',
      'travel' => '口头出游',
      _ => '陪伴对话',
    };
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'route': route,
        'transcript': transcript,
        'replyText': replyText,
        'intent': intent,
        'action': action,
        'timestampMs': timestampMs,
        'blockedByRiskPolicy': blockedByRiskPolicy,
      };

  factory VoiceTimelineEntry.fromJson(Map<String, dynamic> json) =>
      VoiceTimelineEntry(
        id: (json['id'] as String?) ??
            'voice-${(json['timestampMs'] as num?)?.toInt() ?? 0}',
        route: (json['route'] as String?) == 'mac_mic' ? 'mac_mic' : 'phone_mic',
        transcript: (json['transcript'] as String?) ?? '',
        replyText: (json['replyText'] as String?) ?? '',
        intent: (json['intent'] as String?) == 'decision' ? 'decision' : 'pet',
        action: (json['action'] as String?) ?? 'chat',
        timestampMs: (json['timestampMs'] as num?)?.toInt() ?? 0,
        blockedByRiskPolicy: (json['blockedByRiskPolicy'] as bool?) ?? false,
      );
}

const int kMaxVoiceTimelineEntries = 30;

/// 将新语音记录插入时间轴头部，按上限裁剪并忽略空记录
List<VoiceTimelineEntry> appendVoiceTimelineEntry(
  List<VoiceTimelineEntry> current,
  VoiceTimelineEntry entry, {
  int maxEntries = kMaxVoiceTimelineEntries,
}) {
  if (entry.transcript.trim().isEmpty && entry.replyText.trim().isEmpty) {
    return List<VoiceTimelineEntry>.unmodifiable(current);
  }
  final deduped = current.where((e) => e.id != entry.id).toList();
  final next = [entry, ...deduped];
  if (next.length > maxEntries) {
    return List<VoiceTimelineEntry>.unmodifiable(next.sublist(0, maxEntries));
  }
  return List<VoiceTimelineEntry>.unmodifiable(next);
}
