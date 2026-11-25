import '../engine/band_projection.dart';
import '../engine/pet_engine.dart';
import '../protocol/models.dart';
import 'notification_models.dart';

/// 通知触发时间的纯函数规划器。
///
/// 不持有任何 I/O、定时器或隐式当前时间：所有边界全部由 `nowMs` / `DateTime` 入参推导，
/// 复用 `pet_engine.dart` 的衰减常数反推「饱食/清洁跌到温和阈值」的未来时刻。
abstract final class NotificationPlanner {
  /// 日程完成提醒的稳定槽位（Android 使用正整数 ID 覆盖预约）
  static const String activityNotificationId = 'activity_complete';
  static const int activityNotificationNumericId = 2001;

  /// 照料关怀提醒的固定单槽位，保证最多只有 1 条待触发提醒
  static const String careNotificationId = 'care_reminder';
  static const int careNotificationNumericId = 3001;

  /// 与状态机共用的温和照料阈值（35）：饱食或清洁跌到该值即轻声提醒
  static const int careStatThreshold = petHungryExpressionThreshold;

  static const int _msPerMinute = 60000;
  static const int _msPerHour = 3600000;

  /// 维度已低于阈值时的克制等待期：用户可能正打开 App，不立即轰炸
  static const int lowStatGraceMs = 2 * _msPerHour;

  /// 生病时的轻声照料等待期
  static const int sickGraceMs = 30 * _msPerMinute;

  /// 所有定时预约的最短提前量（至少 1 分钟后）
  static const int minLeadMs = _msPerMinute;

  /// 日程完成预约的最小剩余时长
  static const int activityMinRemainMs = 5000;

  /// 判断某个本地时间是否落入免打扰区间。
  ///
  /// 跨午夜区间（start > end，如 23:00 – 08:00）：`minuteOfDay >= start || minuteOfDay < end`。
  /// 当日区间（start < end）：`minuteOfDay >= start && minuteOfDay < end`。
  /// `start == end` 或总开关关闭时视为不生效。
  static bool isInQuietHours(DateTime target, NotificationPreferences prefs) {
    if (!prefs.quietHoursEnabled) return false;
    final start = prefs.quietStartMinutes;
    final end = prefs.quietEndMinutes;
    if (start == end) return false;
    final minuteOfDay = target.hour * 60 + target.minute;
    if (start > end) {
      return minuteOfDay >= start || minuteOfDay < end;
    }
    return minuteOfDay >= start && minuteOfDay < end;
  }

  /// 免打扰顺延：落入区间时顺延到区间结束时刻（跨午夜且已过开始时刻则顺延到次日）。
  static DateTime adjustForQuietHours(
    DateTime target,
    NotificationPreferences prefs,
  ) {
    if (!isInQuietHours(target, prefs)) return target;
    final minuteOfDay = target.hour * 60 + target.minute;
    final crossesMidnight = prefs.quietStartMinutes > prefs.quietEndMinutes;
    final nextDay = crossesMidnight && minuteOfDay >= prefs.quietStartMinutes;
    final end = prefs.quietEndMinutes;
    return DateTime(
      target.year,
      target.month,
      target.day + (nextDay ? 1 : 0),
      end ~/ 60,
      end % 60,
    );
  }

  /// 生成最新的定时预约集合（同槽位全量替换，绝不连环弹窗）。
  static List<ScheduledNotificationItem> buildScheduledNotifications({
    required PocketPetSnapshot snapshot,
    required NotificationPreferences prefs,
    required int nowMs,
  }) {
    if (!prefs.enabled) return const [];
    // 先基于最新状态结算，避免用过期读数反推未来触发时刻
    final settled = settleState(snapshot, nowMs);
    final items = <ScheduledNotificationItem>[];
    final care = _buildCareReminder(settled, prefs, nowMs);
    if (care != null) items.add(care);
    final activity = _buildActivityReminder(settled, prefs, nowMs);
    if (activity != null) items.add(activity);
    items.sort((a, b) => a.triggerAtMs.compareTo(b.triggerAtMs));
    return List.unmodifiable(items);
  }

  /// 新待拍板决策的即时通知；免打扰期间默认静默，仅高危可在偏好允许时穿透。
  static ImmediateNotificationItem? buildDecisionNotification({
    required PendingDecision decision,
    required String petName,
    required NotificationPreferences prefs,
    required int nowMs,
  }) {
    if (!prefs.enabled || !prefs.decisionAlertsEnabled) return null;
    if (decision.expiresAt <= nowMs) return null;

    final isHighRisk = decision.riskLevel == DecisionRiskLevel.high ||
        decision.riskLevel == DecisionRiskLevel.critical;
    if (isInQuietHours(DateTime.fromMillisecondsSinceEpoch(nowMs), prefs) &&
        !(prefs.allowHighRiskInQuietHours && isHighRisk)) {
      return null;
    }

    // 文案只包含来源、风险提示与精简标题，绝不泄露命令预览 / Diff / Token；
    // 对超长标题按手环窄屏首屏可读上限温和截断
    final compactDecisionTitle = _truncateForWearable(decision.title, 28);
    final title = isHighRisk
        ? '${decision.source} · 高危操作需主屏确认'
        : '${decision.source} 等待你拍板';
    final body = isHighRisk
        ? '$petName替你收好了待办：$compactDecisionTitle。请回主屏审阅后长按确认'
        : '$petName替你收好了待办：$compactDecisionTitle';

    return ImmediateNotificationItem(
      id: 'decision_${decision.decisionId}',
      numericId: stableDecisionNotificationId(decision.decisionId),
      channel: NotificationChannelKind.decisions,
      title: title,
      body: body,
      route:
          'pocketpet://inbox?decisionId=${Uri.encodeQueryComponent(decision.decisionId)}',
      isHighRisk: isHighRisk,
    );
  }

  /// 决策 ID 的确定性通知 ID 映射（FNV-1a 32-bit，禁止使用进程重启后可能漂移的 `String.hashCode`）。
  static int stableDecisionNotificationId(String decisionId) {
    var hash = 0x811c9dc5;
    const prime = 0x01000193;
    for (final unit in decisionId.codeUnits) {
      hash = (hash ^ unit) & 0xFFFFFFFF;
      // 拆成 16 位高位分别相乘，避免 Web/JS 上超过 2^53 的整数精度丢失
      final low = (hash & 0xFFFF) * prime;
      final high = ((hash >> 16) * prime & 0xFFFF) << 16;
      hash = (low + high) & 0xFFFFFFFF;
    }
    return 10000 + (hash % 990000);
  }

  /// 解析通知 Deep Link：`pocketpet://inbox?decisionId=...` / `pocketpet://care` / `pocketpet://living_room`。
  static NotificationRouteTarget? parseNotificationRoute(String? rawRoute) {
    if (rawRoute == null) return null;
    final trimmed = rawRoute.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.scheme != 'pocketpet') return null;

    switch (uri.host) {
      case 'inbox':
        final decisionId = uri.queryParameters['decisionId'];
        return NotificationRouteTarget(
          kind: NotificationRouteKind.inbox,
          decisionId:
              decisionId == null || decisionId.isEmpty ? null : decisionId,
        );
      case 'care':
        return const NotificationRouteTarget(kind: NotificationRouteKind.care);
      case 'living_room':
        return const NotificationRouteTarget(
          kind: NotificationRouteKind.livingRoom,
        );
      default:
        return null;
    }
  }

  static ScheduledNotificationItem? _buildCareReminder(
    PocketPetSnapshot settled,
    NotificationPreferences prefs,
    int nowMs,
  ) {
    if (!prefs.careAlertsEnabled) return null;

    final stats = settled.stats;
    final petName = settled.pet.name;
    final int candidateMs;
    final String title;
    final String body;

    if (stats.isSick) {
      // 生病时不再追加低优先级饥饿提醒，改为 30 分钟后的轻声照料
      candidateMs = nowMs + sickGraceMs;
      title = '$petName有点没精神，轻声照料一下吧';
      body = '它需要一点药和安静的陪伴';
    } else {
      final hungerHours =
          (stats.hunger - careStatThreshold) / petHungerDecayPerHour;
      final hygieneDecayPerHour =
          petHygieneDecayPerHour + settled.events.poopCount * petHygienePenaltyPerPoop;
      final hygieneHours = (stats.hygiene - careStatThreshold) /
          hygieneDecayPerHour;

      final hungerDueMs = _dueTimeMs(hungerHours, nowMs);
      final hygieneDueMs = _dueTimeMs(hygieneHours, nowMs);
      final hungerFirst = hungerDueMs <= hygieneDueMs;
      // 取较早维度，合并为单一 care_reminder 槽位
      candidateMs = hungerFirst ? hungerDueMs : hygieneDueMs;
      title = hungerFirst
          ? '$petName有点饿了，记得来看看它'
          : '客厅需要轻轻打理一下了';
      body = hungerFirst ? '饱食正在慢慢下降，喂一顿正餐就好' : '清洁度有点低了，简单清理一下就好';
    }

    final boundedMs =
        candidateMs < nowMs + minLeadMs ? nowMs + minLeadMs : candidateMs;
    final trigger = adjustForQuietHours(
      DateTime.fromMillisecondsSinceEpoch(boundedMs),
      prefs,
    );

    return ScheduledNotificationItem(
      id: careNotificationId,
      numericId: careNotificationNumericId,
      channel: NotificationChannelKind.care,
      title: title,
      body: body,
      triggerAtMs: trigger.millisecondsSinceEpoch,
      route: 'pocketpet://care',
    );
  }

  static ScheduledNotificationItem? _buildActivityReminder(
    PocketPetSnapshot settled,
    NotificationPreferences prefs,
    int nowMs,
  ) {
    if (!prefs.activityAlertsEnabled) return null;
    final activity = settled.activity;
    if (activity.type == PetActivityType.idle) return null;
    if (activity.endsAt <= nowMs + activityMinRemainMs) return null;

    final petName = settled.pet.name;
    final (String title, String body) = switch (activity.type) {
      PetActivityType.working => (
          '$petName打工回来啦',
          '辛苦的打工结束了，去看看收获吧',
        ),
      PetActivityType.studying => (
          '$petName学习完成啦',
          '学习日程已完成，回来夸夸它吧',
        ),
      PetActivityType.traveling => (
          '$petName出游归来',
          '出游行程结束，它带回了一点小礼物',
        ),
      PetActivityType.idle => ('', ''),
    };
    if (title.isEmpty) return null;

    final trigger = adjustForQuietHours(
      DateTime.fromMillisecondsSinceEpoch(activity.endsAt),
      prefs,
    );

    return ScheduledNotificationItem(
      id: activityNotificationId,
      numericId: activityNotificationNumericId,
      channel: NotificationChannelKind.activity,
      title: title,
      body: body,
      triggerAtMs: trigger.millisecondsSinceEpoch,
      route: 'pocketpet://care',
    );
  }

  /// 维度高于阈值时按衰减率反推跌破时刻；已低于或等于阈值时给予 2 小时克制等待期。
  static int _dueTimeMs(double hoursToThreshold, int nowMs) {
    if (hoursToThreshold <= 0) return nowMs + lowStatGraceMs;
    return nowMs + (hoursToThreshold * _msPerHour).round();
  }

  /// 按 Unicode 码点温和截断超长文本（复用 band_projection 跨端单源实现）
  static String _truncateForWearable(String text, int maxRunes) =>
      truncateCodePoints(text, maxRunes);
}
