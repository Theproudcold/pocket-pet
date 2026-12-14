import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/protocol/models.dart';
import 'package:pocket_pet_mobile/services/notification_models.dart';
import 'package:pocket_pet_mobile/services/notification_planner.dart';

// 固定本地时间以锁定免打扰区间与触发时刻断言（不依赖运行机器时区）
DateTime _local(int hour, int minute, {int day = 24}) =>
    DateTime(2026, 11, day, hour, minute);

PendingDecision _decision({
  String id = 'dec-notify-1',
  DecisionRiskLevel risk = DecisionRiskLevel.high,
  int createdAt = 0,
  int expiresAt = 0,
  String source = 'Codex',
  String title = '推送 main 分支并触发构建？',
}) =>
    PendingDecision(
      decisionId: id,
      source: source,
      kind: DecisionKind.approval,
      riskLevel: risk,
      title: title,
      summary: '包含 3 个已通过测试的提交',
      commandPreview: 'git push origin main --force-with-lease',
      diffPreview: '@@ - <Lockscreen frameRate="60"> @@',
      createdAt: createdAt,
      expiresAt: expiresAt,
    );

void main() {
  group('NotificationPlanner 定时预约与免打扰', () {
    test('总开关关闭时返回空排程', () {
      final nowMs = _local(10, 0).millisecondsSinceEpoch;
      final result = NotificationPlanner.buildScheduledNotifications(
        snapshot: createInitialSnapshot(nowMs),
        prefs: const NotificationPreferences(enabled: false),
        nowMs: nowMs,
      );
      expect(result, isEmpty);
    });

    test('饱食按衰减率反推跌破阈值 35 的时刻，与 settleState 读数一致', () {
      final nowMs = _local(10, 0).millisecondsSinceEpoch;
      final snapshot = createInitialSnapshot(nowMs); // 饱食 86，清洁 92，poop 0
      final result = NotificationPlanner.buildScheduledNotifications(
        snapshot: snapshot,
        prefs: const NotificationPreferences(),
        nowMs: nowMs,
      );

      expect(result, hasLength(1));
      final care = result.single;
      expect(care.id, NotificationPlanner.careNotificationId);
      expect(care.numericId, NotificationPlanner.careNotificationNumericId);
      expect(care.channel, NotificationChannelKind.care);
      expect(care.route, 'pocketpet://care');
      expect(care.title, contains('有点饿了'));

      // (86 - 35) / 5.0 = 10.2 小时
      final expectedMs = nowMs + (10.2 * 3600000).round();
      expect(care.triggerAtMs, expectedMs);

      // 与状态机在触发时刻的真实读数对齐：正好跌到 35
      final settled = settleState(snapshot, care.triggerAtMs);
      expect(settled.stats.hunger, 35);
    });

    test('查看不会推迟提醒，清洁度计入第 4 小时起的额外衰减', () {
      final start = _local(10, 0).millisecondsSinceEpoch;
      final base = createInitialSnapshot(start);
      final dirty = base.copyWith(stats: base.stats.copyWith(hygiene: 51));
      int due(PocketPetSnapshot pet, int at) =>
          NotificationPlanner.buildScheduledNotifications(
            snapshot: pet,
            prefs: const NotificationPreferences(),
            nowMs: at,
          ).single.triggerAtMs;
      expect(due(base, start + 300000), due(base, start));
      // 前四小时 51 - 12 = 39，再过一小时 39 - 4 = 35。
      final expected = start + 5 * 3600000;
      expect(due(dirty, start), expected);
      expect(due(dirty, start + 300000), expected);
      expect(settleState(dirty, expected).stats.hygiene, 35);
    });

    test('多个照料维度需提醒时只合并输出 1 条最早的 care_reminder', () {
      final nowMs = _local(10, 0).millisecondsSinceEpoch;
      final base = createInitialSnapshot(nowMs);
      final snapshot = base.copyWith(
        stats: base.stats.copyWith(hunger: 40, hygiene: 38),
        events: base.events.copyWith(poopCount: 2),
      );

      final result = NotificationPlanner.buildScheduledNotifications(
        snapshot: snapshot,
        prefs: const NotificationPreferences(),
        nowMs: nowMs,
      );

      expect(result, hasLength(1));
      expect(result.single.id, NotificationPlanner.careNotificationId);
      expect(result.single.channel, NotificationChannelKind.care);
      // 清洁衰减率 3 + 2 = 5/小时，比饱食更早跌破阈值
      // (38 - 35) / 5 = 0.6 小时
      expect(
        result.single.triggerAtMs,
        nowMs + (0.6 * 3600000).round(),
      );
      expect(result.single.title, contains('打理'));
    });

    test('维度已低于阈值时给予 2 小时克制等待期，不立即轰炸', () {
      final nowMs = _local(10, 0).millisecondsSinceEpoch;
      final base = createInitialSnapshot(nowMs);
      final snapshot = base.copyWith(
        stats: base.stats.copyWith(hunger: 30, hygiene: 80),
      );

      final result = NotificationPlanner.buildScheduledNotifications(
        snapshot: snapshot,
        prefs: const NotificationPreferences(),
        nowMs: nowMs,
      );

      expect(result, hasLength(1));
      expect(
        result.single.triggerAtMs,
        nowMs + NotificationPlanner.lowStatGraceMs,
      );
      expect(result.single.title, contains('有点饿了'));
    });

    test('生病时预约 30 分钟后的轻声照料提醒', () {
      final nowMs = _local(10, 0).millisecondsSinceEpoch;
      final base = createInitialSnapshot(nowMs);
      final snapshot = base.copyWith(
        stats: base.stats.copyWith(isSick: true),
      );

      final result = NotificationPlanner.buildScheduledNotifications(
        snapshot: snapshot,
        prefs: const NotificationPreferences(),
        nowMs: nowMs,
      );

      expect(result, hasLength(1));
      expect(
        result.single.triggerAtMs,
        nowMs + NotificationPlanner.sickGraceMs,
      );
      expect(result.single.title, contains('没精神'));
    });

    test('日程进行中预约 endsAt，idle 或即将到期时不生成', () {
      final nowMs = _local(10, 0).millisecondsSinceEpoch;
      final base = createInitialSnapshot(nowMs);
      final working = base.copyWith(
        activity: PetActivity(
          type: PetActivityType.working,
          label: '咖啡馆安静打工中',
          startedAt: nowMs,
          endsAt: nowMs + 2 * 3600000,
        ),
      );

      final scheduled = NotificationPlanner.buildScheduledNotifications(
        snapshot: working,
        prefs: const NotificationPreferences(careAlertsEnabled: false),
        nowMs: nowMs,
      );
      expect(scheduled, hasLength(1));
      expect(scheduled.single.id, NotificationPlanner.activityNotificationId);
      expect(
        scheduled.single.numericId,
        NotificationPlanner.activityNotificationNumericId,
      );
      expect(scheduled.single.triggerAtMs, nowMs + 2 * 3600000);
      expect(scheduled.single.title, '糯米打工回来啦');

      // idle 日程不生成
      final idleScheduled = NotificationPlanner.buildScheduledNotifications(
        snapshot: base,
        prefs: const NotificationPreferences(careAlertsEnabled: false),
        nowMs: nowMs,
      );
      expect(idleScheduled, isEmpty);

      // 剩余不足 5 秒的日程视为已完成，不再预约
      final almostDone = base.copyWith(
        activity: PetActivity(
          type: PetActivityType.studying,
          startedAt: nowMs - 3600000,
          endsAt: nowMs + 3000,
        ),
      );
      final almostDoneScheduled =
          NotificationPlanner.buildScheduledNotifications(
        snapshot: almostDone,
        prefs: const NotificationPreferences(careAlertsEnabled: false),
        nowMs: nowMs,
      );
      expect(almostDoneScheduled, isEmpty);
    });

    test('免打扰跨午夜与当日区间的判定精确', () {
      const defaults = NotificationPreferences();
      expect(NotificationPlanner.isInQuietHours(_local(23, 30), defaults), isTrue);
      expect(NotificationPlanner.isInQuietHours(_local(7, 59), defaults), isTrue);
      expect(NotificationPlanner.isInQuietHours(_local(0, 0), defaults), isTrue);
      expect(NotificationPlanner.isInQuietHours(_local(8, 0), defaults), isFalse);
      expect(
        NotificationPlanner.isInQuietHours(_local(22, 59), defaults),
        isFalse,
      );
      expect(
        NotificationPlanner.isInQuietHours(
          _local(13, 30),
          const NotificationPreferences(
            quietStartMinutes: 13 * 60,
            quietEndMinutes: 14 * 60 + 30,
          ),
        ),
        isTrue,
      );
      expect(
        NotificationPlanner.isInQuietHours(
          _local(14, 30),
          const NotificationPreferences(
            quietStartMinutes: 13 * 60,
            quietEndMinutes: 14 * 60 + 30,
          ),
        ),
        isFalse,
      );
      expect(
        NotificationPlanner.isInQuietHours(
          _local(13, 30),
          const NotificationPreferences(
            quietHoursEnabled: false,
            quietStartMinutes: 13 * 60,
            quietEndMinutes: 14 * 60 + 30,
          ),
        ),
        isFalse,
      );
      expect(
        NotificationPlanner.isInQuietHours(
          _local(13, 30),
          const NotificationPreferences(
            quietStartMinutes: 600,
            quietEndMinutes: 600,
          ),
        ),
        isFalse,
      );
    });

    test('免打扰顺延到区间结束时刻（跨午夜顺延到次日）', () {
      const defaults = NotificationPreferences();
      expect(
        NotificationPlanner.adjustForQuietHours(_local(23, 30), defaults),
        _local(8, 0, day: 25),
      );
      expect(
        NotificationPlanner.adjustForQuietHours(_local(7, 0), defaults),
        _local(8, 0),
      );
      expect(
        NotificationPlanner.adjustForQuietHours(_local(12, 0), defaults),
        _local(12, 0),
      );

      const afternoon = NotificationPreferences(
        quietStartMinutes: 13 * 60,
        quietEndMinutes: 14 * 60 + 30,
      );
      expect(
        NotificationPlanner.adjustForQuietHours(_local(13, 30), afternoon),
        _local(14, 30),
      );
      expect(
        NotificationPlanner.adjustForQuietHours(
          _local(23, 30),
          const NotificationPreferences(quietHoursEnabled: false),
        ),
        _local(23, 30),
      );
    });

    test('日程完成提醒落入免打扰区间时顺延到次日结束时刻', () {
      final nowMs = _local(21, 30).millisecondsSinceEpoch;
      final base = createInitialSnapshot(nowMs);
      final traveling = base.copyWith(
        activity: PetActivity(
          type: PetActivityType.traveling,
          startedAt: nowMs,
          endsAt: _local(23, 30).millisecondsSinceEpoch,
        ),
      );

      final result = NotificationPlanner.buildScheduledNotifications(
        snapshot: traveling,
        prefs: const NotificationPreferences(careAlertsEnabled: false),
        nowMs: nowMs,
      );

      expect(result, hasLength(1));
      expect(result.single.triggerAtMs, _local(8, 0, day: 25).millisecondsSinceEpoch);
      expect(result.single.title, '糯米出游归来');
    });
  });

  group('NotificationPlanner 决策通知与路由', () {
    test('高危决策文案包含风险提示且不泄露命令 / Diff', () {
      final nowMs = _local(10, 0).millisecondsSinceEpoch;
      final decision = _decision(createdAt: nowMs, expiresAt: nowMs + 3600000);
      final item = NotificationPlanner.buildDecisionNotification(
        decision: decision,
        petName: '糯米',
        prefs: const NotificationPreferences(),
        nowMs: nowMs,
      );

      expect(item, isNotNull);
      expect(item!.isHighRisk, isTrue);
      expect(item.channel, NotificationChannelKind.decisions);
      expect(item.title, contains('高危'));
      expect(item.body, isNot(contains(decision.commandPreview!)));
      expect(item.body, isNot(contains(decision.diffPreview!)));
      expect(item.body, isNot(contains('Bearer')));
      expect(
        item.route,
        'pocketpet://inbox?decisionId=${Uri.encodeQueryComponent(decision.decisionId)}',
      );
    });

    test('普通风险决策使用常规等待拍板文案', () {
      final nowMs = _local(10, 0).millisecondsSinceEpoch;
      final decision = _decision(
        risk: DecisionRiskLevel.medium,
        createdAt: nowMs,
        expiresAt: nowMs + 3600000,
      );
      final item = NotificationPlanner.buildDecisionNotification(
        decision: decision,
        petName: '糯米',
        prefs: const NotificationPreferences(),
        nowMs: nowMs,
      );

      expect(item, isNotNull);
      expect(item!.isHighRisk, isFalse);
      expect(item.title, 'Codex 等待你拍板');
    });

    test('超长决策标题按小米手环窄屏友好上限截断且保留完整省略号', () {
      final nowMs = _local(10, 0).millisecondsSinceEpoch;
      final longTitle = '这是一条非常非常长且超过二十八个字符上限的自动化流水线发布确认标题文本';
      final decision = _decision(
        risk: DecisionRiskLevel.low,
        createdAt: nowMs,
        expiresAt: nowMs + 3600000,
        title: longTitle,
      );
      final item = NotificationPlanner.buildDecisionNotification(
        decision: decision,
        petName: '釉丸',
        prefs: const NotificationPreferences(),
        nowMs: nowMs,
      );

      expect(item, isNotNull);
      expect(item!.body, contains('…'));
      expect(item.body, isNot(contains(longTitle)));
    });

    test('过期决策、分项关闭与夜间免打扰抑制即时通知', () {
      final nowMs = _local(23, 30).millisecondsSinceEpoch;
      final high = _decision(createdAt: nowMs, expiresAt: nowMs + 3600000);

      expect(
        NotificationPlanner.buildDecisionNotification(
          decision: high,
          petName: '糯米',
          prefs: const NotificationPreferences(),
          nowMs: nowMs,
        ),
        isNull,
      );
      expect(
        NotificationPlanner.buildDecisionNotification(
          decision: high,
          petName: '糯米',
          prefs: const NotificationPreferences(
            allowHighRiskInQuietHours: true,
          ),
          nowMs: nowMs,
        ),
        isNotNull,
      );

      final medium = _decision(
        risk: DecisionRiskLevel.medium,
        createdAt: nowMs,
        expiresAt: nowMs + 3600000,
      );
      expect(
        NotificationPlanner.buildDecisionNotification(
          decision: medium,
          petName: '糯米',
          prefs: const NotificationPreferences(
            allowHighRiskInQuietHours: true,
          ),
          nowMs: nowMs,
        ),
        isNull,
      );

      final midday = _local(10, 0).millisecondsSinceEpoch;
      expect(
        NotificationPlanner.buildDecisionNotification(
          decision: _decision(createdAt: midday, expiresAt: midday),
          petName: '糯米',
          prefs: const NotificationPreferences(),
          nowMs: midday,
        ),
        isNull,
      );
      expect(
        NotificationPlanner.buildDecisionNotification(
          decision: _decision(
            createdAt: midday,
            expiresAt: midday + 3600000,
          ),
          petName: '糯米',
          prefs: const NotificationPreferences(decisionAlertsEnabled: false),
          nowMs: midday,
        ),
        isNull,
      );
    });

    test('stableDecisionNotificationId 确定且落在合法正整数区间', () {
      final first = NotificationPlanner.stableDecisionNotificationId(
        'dec-abc-123',
      );
      final second = NotificationPlanner.stableDecisionNotificationId(
        'dec-abc-123',
      );
      expect(first, second);
      expect(first, inInclusiveRange(10000, 999999));
      expect(
        NotificationPlanner.stableDecisionNotificationId('dec-other-456'),
        isNot(first),
      );
    });

    test('parseNotificationRoute 正确解析 inbox / care / living_room 与非法输入', () {
      final inbox = NotificationPlanner.parseNotificationRoute(
        'pocketpet://inbox?decisionId=dec%2F42',
      );
      expect(inbox, isNotNull);
      expect(inbox!.kind, NotificationRouteKind.inbox);
      expect(inbox.decisionId, 'dec/42');

      final care = NotificationPlanner.parseNotificationRoute(
        'pocketpet://care',
      );
      expect(care?.kind, NotificationRouteKind.care);

      final livingRoom = NotificationPlanner.parseNotificationRoute(
        'pocketpet://living_room',
      );
      expect(livingRoom?.kind, NotificationRouteKind.livingRoom);

      expect(NotificationPlanner.parseNotificationRoute(null), isNull);
      expect(NotificationPlanner.parseNotificationRoute(''), isNull);
      expect(
        NotificationPlanner.parseNotificationRoute('https://inbox'),
        isNull,
      );
      expect(
        NotificationPlanner.parseNotificationRoute('pocketpet://unknown'),
        isNull,
      );
    });
  });
}
