// 本地通知与提醒的纯数据模型
// 仅属于手机端本机设置与运行时结构，不进入 packages/protocol/types.ts 跨端快照契约。

/// Android 通知渠道（iOS 侧仅作为语义分类，用于生成统一的温和文案）
enum NotificationChannelKind {
  decisions('pocket_pet_decisions', '待拍板决策'),
  activity('pocket_pet_activity', '挂机日程完成'),
  care('pocket_pet_care', '温和照料关怀');

  const NotificationChannelKind(this.channelId, this.label);

  final String channelId;
  final String label;

  static NotificationChannelKind fromWire(String? value) {
    for (final kind in values) {
      if (kind.channelId == value) return kind;
    }
    return NotificationChannelKind.care;
  }
}

/// 系统通知权限状态（Web 预览与宿主未挂载原生通道时统一为 unsupported）
enum NotificationPermissionStatus {
  granted('granted'),
  denied('denied'),
  notDetermined('notDetermined'),
  unsupported('unsupported');

  const NotificationPermissionStatus(this.wireValue);

  final String wireValue;

  static NotificationPermissionStatus fromWire(String? value) {
    for (final status in values) {
      if (status.wireValue == value) return status;
    }
    return NotificationPermissionStatus.unsupported;
  }
}

/// 手机端本机通知偏好（不参与跨端快照同步）
class NotificationPreferences {
  const NotificationPreferences({
    this.enabled = true,
    this.decisionAlertsEnabled = true,
    this.activityAlertsEnabled = true,
    this.careAlertsEnabled = true,
    this.quietHoursEnabled = true,
    this.quietStartMinutes = 23 * 60,
    this.quietEndMinutes = 8 * 60,
    this.allowHighRiskInQuietHours = false,
  });

  final bool enabled;
  final bool decisionAlertsEnabled;
  final bool activityAlertsEnabled;
  final bool careAlertsEnabled;
  final bool quietHoursEnabled;

  /// 免打扰开始时刻（当日分钟数，0~1439）
  final int quietStartMinutes;

  /// 免打扰结束时刻（当日分钟数，0~1439）
  final int quietEndMinutes;

  /// 是否允许高危决策穿透夜间免打扰
  final bool allowHighRiskInQuietHours;

  NotificationPreferences copyWith({
    bool? enabled,
    bool? decisionAlertsEnabled,
    bool? activityAlertsEnabled,
    bool? careAlertsEnabled,
    bool? quietHoursEnabled,
    int? quietStartMinutes,
    int? quietEndMinutes,
    bool? allowHighRiskInQuietHours,
  }) =>
      NotificationPreferences(
        enabled: enabled ?? this.enabled,
        decisionAlertsEnabled: decisionAlertsEnabled ?? this.decisionAlertsEnabled,
        activityAlertsEnabled: activityAlertsEnabled ?? this.activityAlertsEnabled,
        careAlertsEnabled: careAlertsEnabled ?? this.careAlertsEnabled,
        quietHoursEnabled: quietHoursEnabled ?? this.quietHoursEnabled,
        quietStartMinutes: quietStartMinutes ?? this.quietStartMinutes,
        quietEndMinutes: quietEndMinutes ?? this.quietEndMinutes,
        allowHighRiskInQuietHours:
            allowHighRiskInQuietHours ?? this.allowHighRiskInQuietHours,
      );

  factory NotificationPreferences.fromJson(Map<String, dynamic> json) {
    bool readBool(String key, bool fallback) {
      final raw = json[key];
      return raw is bool ? raw : fallback;
    }

    int readMinutes(String key, int fallback) {
      final raw = json[key];
      final value = raw is num ? raw.toInt() : fallback;
      // 系统边界校验：非法分钟数钳位到 0~1439，避免外部脏数据破坏顺延计算
      return value.clamp(0, 23 * 60 + 59);
    }

    return NotificationPreferences(
      enabled: readBool('enabled', true),
      decisionAlertsEnabled: readBool('decisionAlertsEnabled', true),
      activityAlertsEnabled: readBool('activityAlertsEnabled', true),
      careAlertsEnabled: readBool('careAlertsEnabled', true),
      quietHoursEnabled: readBool('quietHoursEnabled', true),
      quietStartMinutes: readMinutes('quietStartMinutes', 23 * 60),
      quietEndMinutes: readMinutes('quietEndMinutes', 8 * 60),
      allowHighRiskInQuietHours: readBool('allowHighRiskInQuietHours', false),
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'decisionAlertsEnabled': decisionAlertsEnabled,
        'activityAlertsEnabled': activityAlertsEnabled,
        'careAlertsEnabled': careAlertsEnabled,
        'quietHoursEnabled': quietHoursEnabled,
        'quietStartMinutes': quietStartMinutes,
        'quietEndMinutes': quietEndMinutes,
        'allowHighRiskInQuietHours': allowHighRiskInQuietHours,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NotificationPreferences &&
          other.enabled == enabled &&
          other.decisionAlertsEnabled == decisionAlertsEnabled &&
          other.activityAlertsEnabled == activityAlertsEnabled &&
          other.careAlertsEnabled == careAlertsEnabled &&
          other.quietHoursEnabled == quietHoursEnabled &&
          other.quietStartMinutes == quietStartMinutes &&
          other.quietEndMinutes == quietEndMinutes &&
          other.allowHighRiskInQuietHours == allowHighRiskInQuietHours;

  @override
  int get hashCode => Object.hash(
        enabled,
        decisionAlertsEnabled,
        activityAlertsEnabled,
        careAlertsEnabled,
        quietHoursEnabled,
        quietStartMinutes,
        quietEndMinutes,
        allowHighRiskInQuietHours,
      );
}

/// 交给系统原生调度器的定时预约（同 ID 全量替换，避免重复闹钟）
class ScheduledNotificationItem {
  const ScheduledNotificationItem({
    required this.id,
    required this.numericId,
    required this.channel,
    required this.title,
    required this.body,
    required this.triggerAtMs,
    required this.route,
  });

  final String id;
  final int numericId;
  final NotificationChannelKind channel;
  final String title;
  final String body;
  final int triggerAtMs;
  final String route;

  Map<String, dynamic> toJson() => {
        'id': id,
        'numericId': numericId,
        'channel': channel.channelId,
        'title': title,
        'body': body,
        'triggerAtMs': triggerAtMs,
        'route': route,
        'isHighRisk': false,
      };
}

/// 即时推送的通知负载（如新到的待拍板决策）
class ImmediateNotificationItem {
  const ImmediateNotificationItem({
    required this.id,
    required this.numericId,
    required this.channel,
    required this.title,
    required this.body,
    required this.route,
    required this.isHighRisk,
  });

  final String id;
  final int numericId;
  final NotificationChannelKind channel;
  final String title;
  final String body;
  final String route;
  final bool isHighRisk;

  Map<String, dynamic> toJson() => {
        'id': id,
        'numericId': numericId,
        'channel': channel.channelId,
        'title': title,
        'body': body,
        'route': route,
        'isHighRisk': isHighRisk,
      };
}

/// 通知点击后的主屏落地位置
enum NotificationRouteKind { inbox, care, livingRoom }

/// Deep Link 解析结果
class NotificationRouteTarget {
  const NotificationRouteTarget({required this.kind, this.decisionId});

  final NotificationRouteKind kind;
  final String? decisionId;
}
