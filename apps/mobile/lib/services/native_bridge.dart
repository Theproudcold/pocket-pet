import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../protocol/models.dart';
import 'notification_models.dart';

// 设备原生硬件能力探测结果
class NativeDeviceCapabilities {
  const NativeDeviceCapabilities({
    required this.platform,
    required this.hasShizukuInstalled,
    required this.providerAuthority,
    required this.iosLiveActivitySupported,
    required this.macBridgeConfigured,
  });

  final String platform;
  final bool hasShizukuInstalled;
  final String providerAuthority;
  final bool iosLiveActivitySupported;
  final bool macBridgeConfigured;

  static const fallbackWeb = NativeDeviceCapabilities(
    platform: 'web_preview',
    hasShizukuInstalled: false,
    providerAuthority: 'content://com.pocketpet.provider/state',
    iosLiveActivitySupported: false,
    macBridgeConfigured: false,
  );
}

// 背屏 MAML 资源包双通道导出结果
class RearScreenExportResult {
  const RearScreenExportResult({
    required this.success,
    required this.channel,
    required this.outputPath,
    required this.message,
  });

  final bool success;
  final String channel;
  final String outputPath;
  final String message;
}

// 小米 17 Pro 背屏离线期间写入 SQLite 的待合并动作记录
class PendingRearActionRecord {
  const PendingRearActionRecord({
    required this.id,
    required this.actionType,
    required this.payloadJson,
    required this.createdAt,
  });

  final int id;
  final String actionType;
  final String payloadJson;
  final int createdAt;

  PetAction? tryParseAction() {
    try {
      final map = jsonDecode(payloadJson) as Map<String, dynamic>;
      return PetAction.fromJson(map);
    } catch (_) {
      return null;
    }
  }
}

// 跨端原生硬件通道（Android Kotlin / iOS Swift 统一对接，Web 与单测自动安全降级）
class NativeBridge {
  NativeBridge._();
  static final NativeBridge instance = NativeBridge._();

  static const MethodChannel _channel = MethodChannel(
    'com.pocketpet/native_bridge',
  );

  bool get _supportsNative => !kIsWeb;

  void Function(String route)? _notificationTapHandler;
  void Function(String actionType)? _rearActionHandler;
  bool _channelHandlerInstalled = false;

  void _ensureChannelHandler() {
    if (_channelHandlerInstalled) return;
    _channelHandlerInstalled = true;
    _channel.setMethodCallHandler(_handleIncomingChannelCall);
  }

  /// 注册系统通知点击回调（原生侧通过 `onNotificationTapped` 主动回传 Deep Link）
  void setNotificationTapHandler(void Function(String route)? handler) {
    _notificationTapHandler = handler;
    _ensureChannelHandler();
  }

  /// 注册小米背屏实时动作回流回调（原生侧通过 `onRearActionReceived` 推送）
  void setRearActionHandler(void Function(String actionType)? handler) {
    _rearActionHandler = handler;
    _ensureChannelHandler();
  }

  Future<dynamic> _handleIncomingChannelCall(MethodCall call) async {
    if (call.method == 'onNotificationTapped') {
      final args = call.arguments;
      final route = args is Map ? args['route'] as String? : null;
      if (route != null && route.isNotEmpty) {
        _notificationTapHandler?.call(route);
      }
    } else if (call.method == 'onRearActionReceived') {
      final args = call.arguments;
      final actionType = args is Map ? args['actionType'] as String? : null;
      _rearActionHandler?.call(actionType ?? 'unknown');
    }
    return null;
  }

  /// 查询系统通知权限（Web 预览与宿主未挂载原生通道时返回 unsupported）
  Future<NotificationPermissionStatus> getNotificationPermissionStatus() async {
    if (!_supportsNative) return NotificationPermissionStatus.unsupported;
    try {
      final raw = await _channel.invokeMethod<String>(
        'getNotificationPermissionStatus',
      );
      return NotificationPermissionStatus.fromWire(raw);
    } on MissingPluginException {
      return NotificationPermissionStatus.unsupported;
    } on PlatformException {
      return NotificationPermissionStatus.unsupported;
    }
  }

  /// 申请系统通知权限（Android 13+ 运行时权限 / iOS 授权弹窗；永久拒绝时跳转系统设置）
  Future<NotificationPermissionStatus> requestNotificationPermission() async {
    if (!_supportsNative) return NotificationPermissionStatus.unsupported;
    try {
      final raw = await _channel.invokeMethod<String>(
        'requestNotificationPermission',
      );
      return NotificationPermissionStatus.fromWire(raw);
    } on MissingPluginException {
      return NotificationPermissionStatus.unsupported;
    } on PlatformException {
      return NotificationPermissionStatus.unsupported;
    }
  }

  /// 打开当前应用的系统通知设置页
  Future<bool> openNotificationSettings() async {
    if (!_supportsNative) return false;
    try {
      final opened = await _channel.invokeMethod<bool>(
        'openNotificationSettings',
      );
      return opened ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 立即展示一条本地通知；返回是否被原生成功受理
  Future<bool> showLocalNotification(Map<String, dynamic> payload) async {
    if (!_supportsNative) return false;
    try {
      final handled = await _channel.invokeMethod<bool>(
        'showLocalNotification',
        payload,
      );
      return handled ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 全量替换定时通知预约（原生侧按稳定数字 ID 差分取消旧闹钟）
  Future<void> syncScheduledNotifications(
    List<Map<String, dynamic>> items,
  ) async {
    if (!_supportsNative) return;
    try {
      await _channel.invokeMethod<void>('syncScheduledNotifications', {
        'items': items,
      });
    } on MissingPluginException {
      // 单元测试与非宿主平台安全忽略
    } on PlatformException {
      // 保持主流程稳定，不因通知桥异常阻塞养宠状态流转
    }
  }

  /// 取消指定通知与对应定时闹钟
  Future<void> cancelLocalNotification({
    required String id,
    required int numericId,
  }) async {
    if (!_supportsNative) return;
    try {
      await _channel.invokeMethod<void>('cancelLocalNotification', {
        'id': id,
        'numericId': numericId,
      });
    } on MissingPluginException {
      // 忽略
    } on PlatformException {
      // 忽略
    }
  }

  /// 取消全部本地通知与定时预约
  Future<void> cancelAllLocalNotifications() async {
    if (!_supportsNative) return;
    try {
      await _channel.invokeMethod<void>('cancelAllLocalNotifications');
    } on MissingPluginException {
      // 忽略
    } on PlatformException {
      // 忽略
    }
  }

  /// 消费冷启动时暂存的通知 Deep Link（返回并清空）
  Future<String?> consumeInitialNotificationRoute() async {
    if (!_supportsNative) return null;
    try {
      return await _channel.invokeMethod<String>(
        'consumeInitialNotificationRoute',
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<NativeDeviceCapabilities> getDeviceCapabilities() async {
    if (!_supportsNative) return NativeDeviceCapabilities.fallbackWeb;
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'getDeviceCapabilities',
      );
      if (result == null) return NativeDeviceCapabilities.fallbackWeb;
      return NativeDeviceCapabilities(
        platform: (result['platform'] as String?) ?? 'unknown',
        hasShizukuInstalled: (result['hasShizukuInstalled'] as bool?) ?? false,
        providerAuthority: (result['providerAuthority'] as String?) ??
            'content://com.pocketpet.provider/state',
        iosLiveActivitySupported:
            (result['iosLiveActivitySupported'] as bool?) ?? false,
        macBridgeConfigured: (result['macBridgeConfigured'] as bool?) ?? false,
      );
    } on MissingPluginException {
      return NativeDeviceCapabilities.fallbackWeb;
    } on PlatformException {
      return NativeDeviceCapabilities.fallbackWeb;
    }
  }

  /// 通知 Android ContentProvider 刷新背屏，或通知 iOS App Group / WidgetKit 同步快照
  Future<void> notifySnapshotChanged(PocketPetSnapshot snapshot) async {
    if (!_supportsNative) return;
    try {
      await _channel.invokeMethod<void>('notifySnapshotChanged', {
        'snapshotJson': jsonEncode(snapshot.toJson()),
        'updatedAt': snapshot.events.lastTickAt,
      });
    } on MissingPluginException {
      // 单元测试与非宿主平台安全忽略
    } on PlatformException {
      // 保持主流程稳定，不因硬件桥异常阻塞养宠状态流转
    }
  }

  /// 拉取并标记消费小米背屏离线期间通过 ContentProvider 写入的动作队列
  Future<List<PendingRearActionRecord>> drainPendingRearActions() async {
    if (!_supportsNative) return const [];
    try {
      final raw = await _channel.invokeListMethod<dynamic>(
        'drainPendingRearActions',
      );
      if (raw == null) return const [];
      return raw
          .whereType<Map<dynamic, dynamic>>()
          .map(
            (e) => PendingRearActionRecord(
              id: (e['id'] as num).toInt(),
              actionType: e['actionType'] as String,
              payloadJson: e['payloadJson'] as String,
              createdAt: (e['createdAt'] as num).toInt(),
            ),
          )
          .toList(growable: false);
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }

  /// 调用 Android 线性马达波形或 iOS Taptic Engine 精细反馈；返回 true 表示原生已接管
  Future<bool> playLinearHaptic({
    required String patternKey,
    required List<int> timelineMs,
  }) async {
    if (!_supportsNative) return false;
    try {
      final handled = await _channel.invokeMethod<bool>('playLinearHaptic', {
        'patternKey': patternKey,
        'timelineMs': timelineMs,
      });
      return handled ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 导出小米 17 Pro 妙享背屏 MAML 包（Download 默认通道 / Shizuku 免 Root 直写）
  Future<RearScreenExportResult> exportRearScreenBundle({
    required RearScreenCalibration calibration,
    required bool preferShizuku,
    required String manifestXml,
    required String indexHtml,
  }) async {
    if (!_supportsNative) {
      return RearScreenExportResult(
        success: true,
        channel: preferShizuku ? 'shizuku_preview' : 'download_preview',
        outputPath: 'Download/PocketPet/rearscreen/',
        message:
            '当前为 Web 预览环境：已按 ${calibration.canvasWidth}×${calibration.canvasHeight} 校验生成 manifest.xml（${manifestXml.length} B）与内联 index.html（${(indexHtml.length / 1024).toStringAsFixed(1)} KB），请在 Android 真机执行实际落盘。',
      );
    }

    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'exportRearScreenBundle',
        {
          'calibrationJson': jsonEncode(calibration.toJson()),
          'preferShizuku': preferShizuku,
          'manifestXml': manifestXml,
          'indexHtml': indexHtml,
        },
      );
      if (result == null) {
        return const RearScreenExportResult(
          success: false,
          channel: 'unknown',
          outputPath: '',
          message: '原生导出未返回结果',
        );
      }
      return RearScreenExportResult(
        success: (result['success'] as bool?) ?? false,
        channel: (result['channel'] as String?) ?? 'download',
        outputPath: (result['outputPath'] as String?) ?? '',
        message: (result['message'] as String?) ?? '',
      );
    } on MissingPluginException {
      return const RearScreenExportResult(
        success: false,
        channel: 'unsupported',
        outputPath: '',
        message: '当前平台未挂载背屏导出原生通道',
      );
    } on PlatformException catch (e) {
      return RearScreenExportResult(
        success: false,
        channel: 'error',
        outputPath: '',
        message: e.message ?? '背屏导出失败',
      );
    }
  }

  /// 一键跳转小米 17 Pro 妙享背屏设置页（仅 Android 真机可用）
  Future<bool> openRearScreenSettings() async {
    if (!_supportsNative) return false;
    try {
      final opened = await _channel.invokeMethod<bool>('openRearScreenSettings');
      return opened ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 同步 iOS Live Activities / 灵动岛与桌面小组件状态
  Future<void> syncIosLiveActivity({
    required bool enabled,
    required PocketPetSnapshot snapshot,
  }) async {
    if (!_supportsNative) return;
    try {
      await _channel.invokeMethod<void>('syncIosLiveActivity', {
        'enabled': enabled,
        'snapshotJson': jsonEncode(snapshot.toJson()),
      });
    } on MissingPluginException {
      // Android 与桌面环境安全忽略
    } on PlatformException {
      // 忽略系统受限异常
    }
  }

  /// 保存 Mac 协同桥接地址与 Bearer Token，供 Android 原生 ContentProvider 息屏直回决策使用
  Future<void> saveBridgeCredentials({
    required String baseUrl,
    required String bearerToken,
  }) async {
    if (!_supportsNative) return;
    try {
      await _channel.invokeMethod<void>('saveBridgeCredentials', {
        'baseUrl': baseUrl,
        'bearerToken': bearerToken,
      });
    } on MissingPluginException {
      // 忽略
    } on PlatformException {
      // 忽略
    }
  }
}
