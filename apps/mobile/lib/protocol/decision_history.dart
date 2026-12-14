import 'models.dart';

/// 已归档决策历史记录（跨存储层、备份编解码器与决策信箱共用）
class DecisionHistoryEntry {
  const DecisionHistoryEntry({
    required this.decision,
    required this.outcome,
    required this.resolvedAt,
    this.selectedOptionLabel,
    this.resolvedFrom,
    this.voiceNote,
  });

  /// 从待拍板任务与回执统一构造归档条目，自动匹配多选方案展示文案
  factory DecisionHistoryEntry.fromResolution({
    required PendingDecision decision,
    required DecisionResolution resolution,
    bool pendingDelivery = false,
  }) {
    String? optionLabel;
    final selectedId = resolution.selectedOptionId;
    if (selectedId != null && decision.options != null) {
      for (final opt in decision.options!) {
        if (opt.id == selectedId) {
          optionLabel = opt.label;
          break;
        }
      }
    }
    return DecisionHistoryEntry(
      decision: decision,
      outcome: pendingDelivery ? 'pending' : resolution.outcome,
      resolvedAt: resolution.resolvedAt,
      selectedOptionLabel: optionLabel,
      resolvedFrom: resolution.resolvedFrom,
      voiceNote: resolution.voiceNote,
    );
  }

  final PendingDecision decision;
  final String outcome;
  final int resolvedAt;
  final String? selectedOptionLabel;
  final String? resolvedFrom;
  final String? voiceNote;

  String get sourceDeviceLabel => switch (resolvedFrom) {
        'rearscreen' => '小米背屏',
        'band' => '小米手环',
        'mac' => 'Mac 端',
        'mobile_app' => '主屏 App',
        _ => '',
      };
}
