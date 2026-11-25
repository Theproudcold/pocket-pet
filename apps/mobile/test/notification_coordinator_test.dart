import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/protocol/models.dart';
import 'package:pocket_pet_mobile/services/notification_coordinator.dart';
import 'package:pocket_pet_mobile/services/notification_models.dart';
import 'package:pocket_pet_mobile/services/notification_planner.dart';
import 'package:pocket_pet_mobile/storage/pet_repository.dart';

class _CancelledCall {
  const _CancelledCall(this.id, this.numericId);

  final String id;
  final int numericId;
}

class _FakeNotificationGateway implements NotificationBridgeGateway {
  NotificationPermissionStatus status =
      NotificationPermissionStatus.granted;
  NotificationPermissionStatus? statusAfterRequest;
  bool showResult = true;

  final List<Map<String, dynamic>> shown = [];
  final List<List<Map<String, dynamic>>> scheduleSyncs = [];
  final List<_CancelledCall> cancelled = [];
  int permissionRequests = 0;
  int openSettingsCount = 0;
  int cancelAllCount = 0;

  @override
  Future<NotificationPermissionStatus> getPermissionStatus() async => status;

  @override
  Future<NotificationPermissionStatus> requestPermission() async {
    permissionRequests++;
    if (statusAfterRequest != null) {
      status = statusAfterRequest!;
    }
    return status;
  }

  @override
  Future<bool> openNotificationSettings() async {
    openSettingsCount++;
    return true;
  }

  @override
  Future<bool> showLocalNotification(Map<String, dynamic> payload) async {
    shown.add(payload);
    return showResult;
  }

  @override
  Future<void> syncScheduledNotifications(
    List<Map<String, dynamic>> items,
  ) async {
    scheduleSyncs.add(items);
  }

  @override
  Future<void> cancelLocalNotification({
    required String id,
    required int numericId,
  }) async {
    cancelled.add(_CancelledCall(id, numericId));
  }

  @override
  Future<void> cancelAllLocalNotifications() async {
    cancelAllCount++;
  }
}

PendingDecision _decision(
  String id,
  int nowMs, {
  DecisionRiskLevel risk = DecisionRiskLevel.high,
}) =>
    PendingDecision(
      decisionId: id,
      source: 'Codex',
      kind: DecisionKind.approval,
      riskLevel: risk,
      title: '推送 main 分支并触发构建？',
      summary: '包含 3 个已通过测试的提交',
      createdAt: nowMs,
      expiresAt: nowMs + 3600000,
    );

PocketPetSnapshot _snapshotWith(
  int nowMs,
  List<PendingDecision> decisions, {
  PetActivityType activityType = PetActivityType.idle,
}) {
  final base = createInitialSnapshot(nowMs);
  return base.copyWith(
    pendingDecisions: decisions,
    activity: PetActivity(
      type: activityType,
      startedAt: activityType == PetActivityType.idle ? 0 : nowMs,
      endsAt:
          activityType == PetActivityType.idle ? 0 : nowMs + 2 * 3600000,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PetRepository 通知偏好持久化', () {
    test('内存模式默认值与 round-trip 保持一致', () async {
      final repo = PetRepository(useMemoryOnly: true);
      expect(
        await repo.loadNotificationPreferences(),
        const NotificationPreferences(),
      );

      const prefs = NotificationPreferences(
        decisionAlertsEnabled: false,
        activityAlertsEnabled: false,
        quietHoursEnabled: false,
        quietStartMinutes: 21 * 60,
        quietEndMinutes: 7 * 60,
        allowHighRiskInQuietHours: true,
      );
      await repo.saveNotificationPreferences(prefs);
      expect(await repo.loadNotificationPreferences(), prefs);
    });

    test('NotificationPreferences JSON 编解码保持全字段', () {
      const prefs = NotificationPreferences(
        enabled: false,
        decisionAlertsEnabled: false,
        activityAlertsEnabled: false,
        careAlertsEnabled: false,
        quietHoursEnabled: false,
        quietStartMinutes: 22 * 60 + 30,
        quietEndMinutes: 6 * 60 + 15,
        allowHighRiskInQuietHours: true,
      );
      expect(NotificationPreferences.fromJson(prefs.toJson()), prefs);
    });
  });

  group('NotificationCoordinator 决策去重与取消', () {
    test('同一 decisionId 连续同步只推送一次', () async {
      final gateway = _FakeNotificationGateway();
      final coordinator = NotificationCoordinator(gateway: gateway);
      final nowMs = DateTime(2026, 11, 24, 10, 0).millisecondsSinceEpoch;
      final snapshot = _snapshotWith(nowMs, [_decision('dec-1', nowMs)]);

      await coordinator.syncWithSnapshot(
        snapshot,
        const NotificationPreferences(),
        nowMs: nowMs,
      );
      await coordinator.syncWithSnapshot(
        snapshot,
        const NotificationPreferences(),
        nowMs: nowMs,
      );

      expect(gateway.shown, hasLength(1));
      expect(gateway.shown.single['id'], 'decision_dec-1');
      expect(gateway.shown.single['isHighRisk'], isTrue);
      expect(coordinator.notifiedDecisionIds, contains('dec-1'));
    });

    test('决策解决后自动取消通知栏残留', () async {
      final gateway = _FakeNotificationGateway();
      final coordinator = NotificationCoordinator(gateway: gateway);
      final nowMs = DateTime(2026, 11, 24, 10, 0).millisecondsSinceEpoch;

      await coordinator.syncWithSnapshot(
        _snapshotWith(nowMs, [_decision('dec-2', nowMs)]),
        const NotificationPreferences(),
        nowMs: nowMs,
      );
      await coordinator.syncWithSnapshot(
        _snapshotWith(nowMs, const []),
        const NotificationPreferences(),
        nowMs: nowMs,
      );

      expect(gateway.cancelled, hasLength(1));
      expect(gateway.cancelled.single.id, 'decision_dec-2');
      expect(
        gateway.cancelled.single.numericId,
        NotificationPlanner.stableDecisionNotificationId('dec-2'),
      );
      expect(coordinator.notifiedDecisionIds, isEmpty);
    });

    test('基线同步（emitNewDecisionAlerts=false）不追发存量待办', () async {
      final gateway = _FakeNotificationGateway();
      final coordinator = NotificationCoordinator(gateway: gateway);
      final nowMs = DateTime(2026, 11, 24, 10, 0).millisecondsSinceEpoch;
      final snapshot = _snapshotWith(nowMs, [_decision('dec-3', nowMs)]);

      await coordinator.syncWithSnapshot(
        snapshot,
        const NotificationPreferences(),
        nowMs: nowMs,
        emitNewDecisionAlerts: false,
      );
      await coordinator.syncWithSnapshot(
        snapshot,
        const NotificationPreferences(),
        nowMs: nowMs,
      );

      expect(gateway.shown, isEmpty);
      expect(coordinator.notifiedDecisionIds, contains('dec-3'));
    });

    test('关闭总开关时取消所有待办与排程通知', () async {
      final gateway = _FakeNotificationGateway();
      final coordinator = NotificationCoordinator(gateway: gateway);
      final nowMs = DateTime(2026, 11, 24, 10, 0).millisecondsSinceEpoch;
      final snapshot = _snapshotWith(nowMs, [_decision('dec-4', nowMs)]);

      await coordinator.syncWithSnapshot(
        snapshot,
        const NotificationPreferences(),
        nowMs: nowMs,
      );
      await coordinator.syncWithSnapshot(
        snapshot,
        const NotificationPreferences(enabled: false),
        nowMs: nowMs,
      );

      expect(gateway.cancelAllCount, 1);
      expect(coordinator.lastScheduled, isEmpty);
      expect(coordinator.notifiedDecisionIds, isEmpty);
    });

    test('日程进行中会把 activity_complete 交给原生全量替换', () async {
      final gateway = _FakeNotificationGateway();
      final coordinator = NotificationCoordinator(gateway: gateway);
      final nowMs = DateTime(2026, 11, 24, 10, 0).millisecondsSinceEpoch;
      final snapshot = _snapshotWith(
        nowMs,
        const [],
        activityType: PetActivityType.working,
      );

      await coordinator.syncWithSnapshot(
        snapshot,
        const NotificationPreferences(),
        nowMs: nowMs,
      );

      expect(gateway.scheduleSyncs, isNotEmpty);
      final lastSync = gateway.scheduleSyncs.last;
      expect(lastSync, hasLength(2)); // care_reminder + activity_complete
      final activity = lastSync.firstWhere(
        (item) => item['id'] == NotificationPlanner.activityNotificationId,
      );
      expect(activity['triggerAtMs'], nowMs + 2 * 3600000);
      expect(coordinator.lastScheduled, hasLength(2));
    });

    test('免打扰期间抑制决策推送，但定时排程仍全量同步', () async {
      final gateway = _FakeNotificationGateway();
      final coordinator = NotificationCoordinator(gateway: gateway);
      final nowMs = DateTime(2026, 11, 24, 23, 30).millisecondsSinceEpoch;

      await coordinator.syncWithSnapshot(
        _snapshotWith(nowMs, [_decision('dec-5', nowMs)]),
        const NotificationPreferences(),
        nowMs: nowMs,
      );

      expect(gateway.shown, isEmpty);
      expect(gateway.scheduleSyncs, hasLength(1));
      expect(coordinator.notifiedDecisionIds, isEmpty);
    });

    test('相同定时排程重复同步时跳过冗余原生重排，关闭再开启后重新下发', () async {
      final gateway = _FakeNotificationGateway();
      final coordinator = NotificationCoordinator(gateway: gateway);
      final nowMs = DateTime(2026, 11, 24, 10, 0).millisecondsSinceEpoch;
      final snapshot = _snapshotWith(
        nowMs,
        const [],
        activityType: PetActivityType.working,
      );

      await coordinator.syncWithSnapshot(
        snapshot,
        const NotificationPreferences(),
        nowMs: nowMs,
      );
      await coordinator.syncWithSnapshot(
        snapshot,
        const NotificationPreferences(),
        nowMs: nowMs,
      );
      // 定时计划签名未变，不应重复调用原生 AlarmManager / UNNotification 全量重建
      expect(gateway.scheduleSyncs, hasLength(1));

      // 关闭总开关再重新开启后，签名缓存清空并重新下发一次
      await coordinator.syncWithSnapshot(
        snapshot,
        const NotificationPreferences(enabled: false),
        nowMs: nowMs,
      );
      await coordinator.syncWithSnapshot(
        snapshot,
        const NotificationPreferences(enabled: true),
        nowMs: nowMs,
      );
      expect(gateway.scheduleSyncs, hasLength(2));
    });
  });

  group('NotificationCoordinator 权限与测试通知', () {
    test('权限查询与申请透传原生状态', () async {
      final gateway = _FakeNotificationGateway()
        ..status = NotificationPermissionStatus.notDetermined;
      final coordinator = NotificationCoordinator(gateway: gateway);

      expect(
        await coordinator.refreshPermissionStatus(),
        NotificationPermissionStatus.notDetermined,
      );
      gateway.status = NotificationPermissionStatus.granted;
      expect(
        await coordinator.requestPermission(),
        NotificationPermissionStatus.granted,
      );
      expect(gateway.permissionRequests, 1);
      expect(
        coordinator.permission,
        NotificationPermissionStatus.granted,
      );
    });

    test('测试通知发送到温和照料渠道并跳转客厅', () async {
      final gateway = _FakeNotificationGateway();
      final coordinator = NotificationCoordinator(gateway: gateway);

      final delivered = await coordinator.sendTestNotification('糯米');

      expect(delivered, isTrue);
      expect(gateway.shown, hasLength(1));
      final payload = gateway.shown.single;
      expect(payload['id'], 'test_notification');
      expect(payload['numericId'], NotificationCoordinator.testNotificationNumericId);
      expect(payload['channel'], NotificationChannelKind.care.channelId);
      expect(payload['route'], 'pocketpet://living_room');
      expect(payload['isHighRisk'], isFalse);
    });

    test('未授权时发送测试通知会先申请权限；拒绝时不假报送达', () async {
      final gateway = _FakeNotificationGateway()
        ..status = NotificationPermissionStatus.notDetermined
        ..statusAfterRequest = NotificationPermissionStatus.denied;
      final coordinator = NotificationCoordinator(gateway: gateway);

      final outcome =
          await coordinator.sendTestNotificationWithPermissionCheck('糯米');

      expect(gateway.permissionRequests, 1);
      expect(outcome.delivered, isFalse);
      expect(outcome.permission, NotificationPermissionStatus.denied);
      expect(gateway.shown, isEmpty);
    });

    test('未授权时申请权限并通过后立即发出测试通知', () async {
      final gateway = _FakeNotificationGateway()
        ..status = NotificationPermissionStatus.notDetermined
        ..statusAfterRequest = NotificationPermissionStatus.granted;
      final coordinator = NotificationCoordinator(gateway: gateway);

      final outcome =
          await coordinator.sendTestNotificationWithPermissionCheck('糯米');

      expect(gateway.permissionRequests, 1);
      expect(outcome.delivered, isTrue);
      expect(outcome.permission, NotificationPermissionStatus.granted);
      expect(gateway.shown, hasLength(1));
    });

    test('小米手环测试通知必须走高优决策渠道并先撤旧重发，避免被小米运动健康静默过滤', () async {
      final gateway = _FakeNotificationGateway();
      final coordinator = NotificationCoordinator(gateway: gateway);

      final delivered = await coordinator.sendBandTestNotification('糯米');

      expect(delivered, isTrue);
      expect(gateway.cancelled, hasLength(1));
      expect(gateway.cancelled.single.id, 'band_test_notification');
      expect(
        gateway.cancelled.single.numericId,
        NotificationCoordinator.bandTestNotificationNumericId,
      );
      expect(gateway.shown, hasLength(1));
      final payload = gateway.shown.single;
      expect(payload['id'], 'band_test_notification');
      expect(
        payload['numericId'],
        NotificationCoordinator.bandTestNotificationNumericId,
      );
      expect(payload['channel'], NotificationChannelKind.decisions.channelId);
      expect(payload['route'], 'pocketpet://inbox');
    });
  });
}
