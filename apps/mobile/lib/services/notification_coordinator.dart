import '../protocol/models.dart';
import 'app_logger.dart';
import 'native_bridge.dart';
import 'notification_models.dart';
import 'notification_planner.dart';

/// 可替换的原生通知网关抽象。
///
/// 默认实现委托给 [NativeBridge.instance]；单元测试可注入假网关，
/// 从而完整验证每一次原生展示 / 排程 / 取消调用。
abstract class NotificationBridgeGateway {
  Future<NotificationPermissionStatus> getPermissionStatus();

  Future<NotificationPermissionStatus> requestPermission();

  Future<bool> openNotificationSettings();

  Future<bool> showLocalNotification(Map<String, dynamic> payload);

  Future<void> syncScheduledNotifications(List<Map<String, dynamic>> items);

  Future<void> cancelLocalNotification({
    required String id,
    required int numericId,
  });

  Future<void> cancelAllLocalNotifications();
}

/// 生产环境网关：直接走现有 `com.pocketpet/native_bridge` MethodChannel
class NativeBridgeNotificationGateway implements NotificationBridgeGateway {
  const NativeBridgeNotificationGateway();

  @override
  Future<NotificationPermissionStatus> getPermissionStatus() =>
      NativeBridge.instance.getNotificationPermissionStatus();

  @override
  Future<NotificationPermissionStatus> requestPermission() =>
      NativeBridge.instance.requestNotificationPermission();

  @override
  Future<bool> openNotificationSettings() =>
      NativeBridge.instance.openNotificationSettings();

  @override
  Future<bool> showLocalNotification(Map<String, dynamic> payload) =>
      NativeBridge.instance.showLocalNotification(payload);

  @override
  Future<void> syncScheduledNotifications(List<Map<String, dynamic>> items) =>
      NativeBridge.instance.syncScheduledNotifications(items);

  @override
  Future<void> cancelLocalNotification({
    required String id,
    required int numericId,
  }) =>
      NativeBridge.instance.cancelLocalNotification(id: id, numericId: numericId);

  @override
  Future<void> cancelAllLocalNotifications() =>
      NativeBridge.instance.cancelAllLocalNotifications();
}

/// 通知协调器：连接纯函数规划器、原生网关与 UI 状态。
///
/// 负责决策去重（同一 `decisionId` 只推送一次）、已解决/过期决策的通知撤回、
/// 定时排程的全量替换，以及总开关关闭时的彻底清理。
class NotificationCoordinator {
  NotificationCoordinator({NotificationBridgeGateway? gateway})
      : _gateway = gateway ?? const NativeBridgeNotificationGateway();

  static const int testNotificationNumericId = 9001;
  static const int bandTestNotificationNumericId = 9002;

  final NotificationBridgeGateway _gateway;

  /// 已推送（或已基线登记）的决策 ID，防止同一待办重复弹窗
  final Set<String> _notifiedDecisionIds = <String>{};
  List<ScheduledNotificationItem> _lastScheduled = const [];
  String? _lastScheduledSignature;
  NotificationPermissionStatus _permission =
      NotificationPermissionStatus.unsupported;
  bool _previouslyEnabled = true;

  /// 计算定时预约指纹（相同预约计划跳过无意义的原生 AlarmManager / UNNotification 全量重建）
  static String _scheduledSignature(List<ScheduledNotificationItem> items) {
    if (items.isEmpty) return '';
    final buffer = StringBuffer();
    for (final item in items) {
      buffer
        ..write(item.id)
        ..write('|')
        ..write(item.numericId)
        ..write('|')
        ..write(item.triggerAtMs)
        ..write('|')
        ..write(item.title)
        ..write('|')
        ..write(item.body)
        ..write(';');
    }
    return buffer.toString();
  }

  NotificationPermissionStatus get permission => _permission;

  /// 最近一次同步后的定时预约（供设置页展示摘要）
  List<ScheduledNotificationItem> get lastScheduled => _lastScheduled;

  Set<String> get notifiedDecisionIds =>
      Set<String>.unmodifiable(_notifiedDecisionIds);

  Future<NotificationPermissionStatus> refreshPermissionStatus() async {
    _permission = await _gateway.getPermissionStatus();
    return _permission;
  }

  Future<NotificationPermissionStatus> requestPermission() async {
    _permission = await _gateway.requestPermission();
    return _permission;
  }

  Future<bool> openNotificationSettings() =>
      _gateway.openNotificationSettings();

  /// 按最新快照与偏好同步即时通知与定时预约。
  ///
  /// [emitNewDecisionAlerts] 为 false 时不会追发存量待办（用于冷启动 / 偏好变更），
  /// 但会把当前待办登记为已知基线，避免后续同步把它们误判为「新决策」。
  Future<void> syncWithSnapshot(
    PocketPetSnapshot snapshot,
    NotificationPreferences prefs, {
    int? nowMs,
    bool emitNewDecisionAlerts = true,
  }) async {
    final effectiveNow = nowMs ?? DateTime.now().millisecondsSinceEpoch;

    if (!prefs.enabled) {
      // 总开关关闭：清空待办通知与全部排程；重复同步时无需反复调用原生清理
      if (_previouslyEnabled ||
          _notifiedDecisionIds.isNotEmpty ||
          _lastScheduled.isNotEmpty) {
        await _gateway.cancelAllLocalNotifications();
      }
      _previouslyEnabled = false;
      _notifiedDecisionIds.clear();
      _lastScheduled = const [];
      _lastScheduledSignature = null;
      return;
    }
    _previouslyEnabled = true;

    final activeDecisions = snapshot.pendingDecisions
        .where((decision) => decision.expiresAt > effectiveNow)
        .toList(growable: false);
    final activeIds =
        activeDecisions.map((decision) => decision.decisionId).toSet();

    // 已解决 / 已过期：撤销通知栏残留
    final vanishedIds = _notifiedDecisionIds.difference(activeIds);
    for (final decisionId in vanishedIds) {
      await _gateway.cancelLocalNotification(
        id: 'decision_$decisionId',
        numericId: NotificationPlanner.stableDecisionNotificationId(decisionId),
      );
    }
    _notifiedDecisionIds.retainAll(activeIds);

    if (emitNewDecisionAlerts) {
      for (final decision in activeDecisions) {
        if (_notifiedDecisionIds.contains(decision.decisionId)) continue;
        final item = NotificationPlanner.buildDecisionNotification(
          decision: decision,
          petName: snapshot.pet.name,
          prefs: prefs,
          nowMs: effectiveNow,
        );
        // 免打扰静默的决策不登记，待免打扰结束后可再次评估
        if (item == null) continue;
        final delivered = await _gateway.showLocalNotification(item.toJson());
        if (!delivered) {
          AppLogger.instance.warn(
            'notify',
            '展示决策通知未成功投递',
            fields: {'decisionId': decision.decisionId},
          );
        }
        _notifiedDecisionIds.add(decision.decisionId);
      }
    } else {
      _notifiedDecisionIds.addAll(activeIds);
    }

    final scheduled = NotificationPlanner.buildScheduledNotifications(
      snapshot: snapshot,
      prefs: prefs,
      nowMs: effectiveNow,
    );
    final signature = _scheduledSignature(scheduled);
    if (signature != _lastScheduledSignature) {
      await _gateway.syncScheduledNotifications(
        scheduled.map((item) => item.toJson()).toList(growable: false),
      );
      _lastScheduledSignature = signature;
    }
    _lastScheduled = scheduled;
  }

  /// 发送测试提醒前先校验并按需申请系统通知权限，避免未授权时假报发送成功
  Future<({bool delivered, NotificationPermissionStatus permission})>
      sendTestNotificationWithPermissionCheck(String petName) async {
    var current = await refreshPermissionStatus();
    if (current == NotificationPermissionStatus.notDetermined ||
        current == NotificationPermissionStatus.denied) {
      current = await requestPermission();
    }
    if (current != NotificationPermissionStatus.granted) {
      AppLogger.instance.warn(
        'notify',
        '发送测试通知时未获得系统通知权限',
        fields: {'permission': current.name},
      );
      return (delivered: false, permission: current);
    }
    final delivered = await sendTestNotification(petName);
    return (delivered: delivered, permission: current);
  }

  /// 发送一条温和的测试提醒，用于验证系统通知是否已放行
  Future<bool> sendTestNotification(String petName) {
    final item = ImmediateNotificationItem(
      id: 'test_notification',
      numericId: testNotificationNumericId,
      channel: NotificationChannelKind.care,
      title: '$petName 轻轻拍了拍你',
      body: '通知已就绪，有需要时它会第一时间轻轻提醒你',
      route: 'pocketpet://living_room',
      isHighRisk: false,
    );
    return _gateway.showLocalNotification(item.toJson());
  }

  /// 发送小米手环穿戴测试提醒前先校验系统通知权限
  Future<({bool delivered, NotificationPermissionStatus permission})>
      sendBandTestNotificationWithPermissionCheck(String petName) async {
    var current = await refreshPermissionStatus();
    if (current == NotificationPermissionStatus.notDetermined ||
        current == NotificationPermissionStatus.denied) {
      current = await requestPermission();
    }
    if (current != NotificationPermissionStatus.granted) {
      AppLogger.instance.warn(
        'notify',
        '发送手环测试通知时未获得系统通知权限',
        fields: {'permission': current.name},
      );
      return (delivered: false, permission: current);
    }
    final delivered = await sendBandTestNotification(petName);
    return (delivered: delivered, permission: current);
  }

  /// 发送面向小米手环 9 的高优震动测试提醒：
  /// 必须走 IMPORTANCE_HIGH（pocket_pet_decisions）并先撤旧重发，
  /// 避免 IMPORTANCE_LOW 静默通知被小米运动健康穿戴转发引擎过滤。
  Future<bool> sendBandTestNotification(String petName) async {
    await _gateway.cancelLocalNotification(
      id: 'band_test_notification',
      numericId: bandTestNotificationNumericId,
    );
    final item = ImmediateNotificationItem(
      id: 'band_test_notification',
      numericId: bandTestNotificationNumericId,
      channel: NotificationChannelKind.decisions,
      title: '$petName · 手环提醒已连通',
      body: '高优决策渠道震动测试：后续待拍板任务会同步推到手环',
      route: 'pocketpet://inbox',
      isHighRisk: false,
    );
    return _gateway.showLocalNotification(item.toJson());
  }
}
