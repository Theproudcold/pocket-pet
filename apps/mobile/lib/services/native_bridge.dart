import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../protocol/models.dart';
import '../storage/pet_file_store_stub.dart'
    if (dart.library.io) '../storage/pet_file_store_io.dart';
import 'app_logger.dart';
import 'desktop_pet_controller.dart';
import 'desktop_pet_overlay_bridge.dart';
import 'notification_models.dart';

// 设备原生硬件能力探测结果
class NativeDeviceCapabilities {
  const NativeDeviceCapabilities({
    required this.platform,
    required this.hasShizukuInstalled,
    required this.providerAuthority,
    required this.iosLiveActivitySupported,
    required this.macBridgeConfigured,
    this.hasMiFitnessInstalled = false,
    this.bandInterconnectSdkAvailable = false,
    this.bandConnectionStatus = 'sdk_unavailable',
    this.bandNodeName,
    this.desktopMultiWindowSupported = false,
  });

  final String platform;
  final bool hasShizukuInstalled;
  final String providerAuthority;
  final bool iosLiveActivitySupported;
  final bool macBridgeConfigured;
  final bool hasMiFitnessInstalled;
  final bool bandInterconnectSdkAvailable;
  final String bandConnectionStatus;
  final String? bandNodeName;

  /// 是否支持控制台与独立透明自由桌宠双窗口并存（macOS 原生双窗口宿主为 true）
  final bool desktopMultiWindowSupported;

  static const fallbackWeb = NativeDeviceCapabilities(
    platform: 'web_preview',
    hasShizukuInstalled: false,
    providerAuthority: 'content://com.pocketpet.provider/state',
    iosLiveActivitySupported: false,
    macBridgeConfigured: false,
    hasMiFitnessInstalled: false,
    bandInterconnectSdkAvailable: false,
    bandConnectionStatus: 'sdk_unavailable',
    desktopMultiWindowSupported: false,
  );
}

// 小米手环 Interconnect 实时连接状态
class BandBridgeStatus {
  const BandBridgeStatus({
    required this.status,
    required this.sdkAvailable,
    required this.connected,
    this.nodeId,
    this.nodeName,
    this.lastSyncAt = 0,
    this.lastError,
    this.sent = false,
  });

  final String status;
  final bool sdkAvailable;
  final bool connected;
  final String? nodeId;
  final String? nodeName;
  final int lastSyncAt;
  final String? lastError;
  final bool sent;

  factory BandBridgeStatus.fromMap(Map<String, dynamic> map) {
    final status = (map['status'] as String?) ?? 'sdk_unavailable';
    return BandBridgeStatus(
      status: status,
      sdkAvailable: (map['sdkAvailable'] as bool?) ?? false,
      connected: (map['connected'] as bool?) ?? (status == 'connected'),
      nodeId: map['nodeId'] as String?,
      nodeName: map['nodeName'] as String?,
      lastSyncAt: (map['lastSyncAt'] as num?)?.toInt() ?? 0,
      lastError: map['lastError'] as String?,
      sent: (map['sent'] as bool?) ?? false,
    );
  }

  static const sdkUnavailable = BandBridgeStatus(
    status: 'sdk_unavailable',
    sdkAvailable: false,
    connected: false,
    lastError: '当前构建未内置小米穿戴互联 SDK（xms-wearable-lib AAR），已自动降级为 L0 腕上通知模式。',
  );
}

// 小米手环 .rpk / AstroBox 侧载指引导出结果
class BandSideloadExportResult {
  const BandSideloadExportResult({
    required this.success,
    required this.hasRpk,
    required this.outputPath,
    required this.message,
  });

  final bool success;
  final bool hasRpk;
  final String outputPath;
  final String message;
}

// 小米 17 Pro 妙享背屏单个 AI 壁纸槽位探测信息
class RearScreenSlotInfo {
  const RearScreenSlotInfo({
    required this.slotId,
    required this.hasPocketPet,
    required this.healthy,
    required this.hasBackup,
    this.sizeBytes = 0,
    this.lastModifiedMs = 0,
  });

  final String slotId;
  final bool hasPocketPet;
  final bool healthy;
  final bool hasBackup;
  final int sizeBytes;
  final int lastModifiedMs;

  bool get needsRepair => hasPocketPet && !healthy;

  String get shortLabel =>
      slotId.length > 8 ? slotId.substring(0, 8) : slotId;

  factory RearScreenSlotInfo.fromMap(Map<String, dynamic> map) {
    return RearScreenSlotInfo(
      slotId: (map['slotId'] as String?) ?? '',
      hasPocketPet: (map['hasPocketPet'] as bool?) ?? false,
      healthy: (map['healthy'] as bool?) ?? false,
      hasBackup: (map['hasBackup'] as bool?) ?? false,
      sizeBytes: (map['sizeBytes'] as num?)?.toInt() ?? 0,
      lastModifiedMs: (map['lastModifiedMs'] as num?)?.toInt() ?? 0,
    );
  }
}

// 背屏部署环境与 Shizuku 状态探测结果
class RearScreenDeployStatus {
  const RearScreenDeployStatus({
    required this.shizukuState,
    this.shizukuVersion = 0,
    this.slots = const [],
    this.defaultSlotId,
    this.targetDirPath =
        'Android/data/com.android.thememanager/files/MIUI/.ai_wallpaper/maml',
    this.message = '',
  });

  /// 'not_installed' | 'not_running' | 'unauthorized' | 'ready'
  final String shizukuState;
  final int shizukuVersion;
  final List<RearScreenSlotInfo> slots;
  final String? defaultSlotId;
  final String targetDirPath;
  final String message;

  static const fallbackManual = RearScreenDeployStatus(
    shizukuState: 'not_installed',
    shizukuVersion: 0,
    slots: [],
    targetDirPath:
        'Android/data/com.android.thememanager/files/MIUI/.ai_wallpaper/maml',
    message: '免 Root 导出模式（支持 Shizuku 一键写入）',
  );

  factory RearScreenDeployStatus.fromMap(Map<String, dynamic> map) {
    final rawSlots = map['slots'] as List<dynamic>? ?? const [];
    final parsedSlots = <RearScreenSlotInfo>[];
    for (final item in rawSlots) {
      if (item is Map) {
        final normalized = item.map((k, v) => MapEntry(k.toString(), v));
        final slot = RearScreenSlotInfo.fromMap(normalized);
        if (slot.slotId.isNotEmpty) {
          parsedSlots.add(slot);
        }
      }
    }
    return RearScreenDeployStatus(
      shizukuState: (map['shizukuState'] as String?) ?? 'not_installed',
      shizukuVersion: (map['shizukuVersion'] as num?)?.toInt() ?? 0,
      slots: parsedSlots,
      defaultSlotId: map['defaultSlotId'] as String?,
      targetDirPath: (map['targetDirPath'] as String?) ??
          'Android/data/com.android.thememanager/files/MIUI/.ai_wallpaper/maml',
      message: (map['message'] as String?) ?? '',
    );
  }
}

// 背屏 MAML 资源包双通道导出结果
class RearScreenExportResult {
  const RearScreenExportResult({
    required this.success,
    required this.channel,
    required this.outputPath,
    required this.message,
    this.slotId,
    this.repaired = false,
    this.errorCode,
  });

  final bool success;
  final String channel;
  final String outputPath;
  final String message;
  final String? slotId;
  final bool repaired;
  final String? errorCode;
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

// 桌面窗口形态（标准宽屏工作台 vs 无边框透明自由桌宠）
enum DesktopWindowMode {
  standard('standard'),
  pet('pet'),
  mini('mini');

  const DesktopWindowMode(this.wireValue);
  final String wireValue;
}

// 本机桌面连接器自动探测结果（来自 ~/.pocket-pet/bridge-config.json，仅桌面端使用）
class LocalBridgeDiscovery {
  const LocalBridgeDiscovery({
    required this.baseUrl,
    required this.bearerToken,
    this.bridgeId,
    this.port = 18765,
  });

  final String baseUrl;
  final String bearerToken;
  final String? bridgeId;
  final int port;
}

// 桌面端一键自动拉起/托管本机连接器结果
class LocalBridgeLaunchResult {
  const LocalBridgeLaunchResult({
    required this.ok,
    required this.started,
    required this.running,
    required this.message,
    this.config,
  });

  final bool ok;
  final bool started;
  final bool running;
  final String message;
  final LocalBridgeDiscovery? config;
}

// 离桌本机原生语音识别结果
class PhoneVoiceCaptureResult {
  const PhoneVoiceCaptureResult({
    required this.ok,
    this.transcript = '',
    this.errorCode,
    this.message = '',
  });

  final bool ok;
  final String transcript;
  final String? errorCode;
  final String message;
}

/// 排查诊断导出结果（供全端统一导出路径与桌面目录定位使用）
class DiagnosticExportResult {
  const DiagnosticExportResult({
    required this.ok,
    required this.channel,
    required this.message,
    this.filePath,
    this.canRevealInExplorer = false,
  });

  final bool ok;
  final String channel;
  final String? filePath;
  final String message;
  final bool canRevealInExplorer;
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
  void Function(String command)? _desktopCommandHandler;
  void Function(DesktopPetOverlayEvent event)? _desktopPetOverlayEventHandler;
  void Function(double nx, double ny)? _desktopCursorLookHandler;
  void Function(bool hovering)? _desktopPetHoverHandler;
  void Function(bool dragging, double tilt, double vx, double vy)?
  _desktopPetDragStateHandler;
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

  /// 注册桌面端菜单栏 / 右键菜单 / 窗口状态原生指令回调（macOS -> Flutter）
  void setDesktopCommandHandler(void Function(String command)? handler) {
    _desktopCommandHandler = handler;
    _ensureChannelHandler();
  }

  /// 注册独立桌宠窗口转发回主工作台的交互事件回调（桌宠副引擎 -> 原生 -> 主引擎）
  void setDesktopPetOverlayEventHandler(
    void Function(DesktopPetOverlayEvent event)? handler,
  ) {
    _desktopPetOverlayEventHandler = handler;
    _ensureChannelHandler();
  }

  /// 注册桌面端全局光标视线追随回调（normalized -1.0 ~ 1.0）
  void setDesktopCursorLookHandler(
    void Function(double nx, double ny)? handler,
  ) {
    _desktopCursorLookHandler = handler;
    _ensureChannelHandler();
  }

  /// 注册桌面端无边框桌宠悬停态变化回调（由原生 30Hz 全局坐标精确判定，避免透明窗事件丢失）
  void setDesktopPetHoverHandler(void Function(bool hovering)? handler) {
    _desktopPetHoverHandler = handler;
    _ensureChannelHandler();
  }

  /// 注册桌面端桌宠拖拽状态、惯性倾角与二维拖拽速度回调
  void setDesktopPetDragStateHandler(
    void Function(bool dragging, double tilt, double vx, double vy)? handler,
  ) {
    _desktopPetDragStateHandler = handler;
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
    } else if (call.method == 'onDesktopCommand') {
      final args = call.arguments;
      final command = args is Map ? args['command'] as String? : null;
      if (command != null && command.isNotEmpty) {
        _desktopCommandHandler?.call(command);
      }
    } else if (call.method == 'onDesktopPetOverlayEvent') {
      final args = call.arguments;
      if (args is Map) {
        final normalized = args.map((k, v) => MapEntry(k.toString(), v));
        final parsed = DesktopPetOverlayEvent.tryFromJson(normalized);
        if (parsed != null) {
          _desktopPetOverlayEventHandler?.call(parsed);
        }
      }
    } else if (call.method == 'onDesktopCursorLook') {
      final args = call.arguments;
      if (args is Map) {
        final nx = (args['nx'] as num?)?.toDouble() ?? 0;
        final ny = (args['ny'] as num?)?.toDouble() ?? 0;
        _desktopCursorLookHandler?.call(nx, ny);
      }
    } else if (call.method == 'onDesktopPetHover') {
      final args = call.arguments;
      if (args is Map) {
        final hovering = (args['hovering'] as bool?) ?? false;
        _desktopPetHoverHandler?.call(hovering);
      }
    } else if (call.method == 'onDesktopPetDragState') {
      final args = call.arguments;
      if (args is Map) {
        final dragging = (args['dragging'] as bool?) ?? false;
        final tilt = (args['tilt'] as num?)?.toDouble() ?? 0;
        final vx = (args['vx'] as num?)?.toDouble() ?? 0;
        final vy = (args['vy'] as num?)?.toDouble() ?? 0;
        _desktopPetDragStateHandler?.call(dragging, tilt, vx, vy);
      }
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
        hasMiFitnessInstalled:
            (result['hasMiFitnessInstalled'] as bool?) ?? false,
        bandInterconnectSdkAvailable:
            (result['bandInterconnectSdkAvailable'] as bool?) ?? false,
        bandConnectionStatus:
            (result['bandConnectionStatus'] as String?) ?? 'sdk_unavailable',
        bandNodeName: result['bandNodeName'] as String?,
        desktopMultiWindowSupported:
            (result['desktopMultiWindowSupported'] as bool?) ?? false,
      );
    } on MissingPluginException {
      return NativeDeviceCapabilities.fallbackWeb;
    } on PlatformException {
      return NativeDeviceCapabilities.fallbackWeb;
    }
  }

  /// 通知 Android ContentProvider 刷新背屏，或通知 iOS App Group / WidgetKit 同步快照
  Future<void> notifySnapshotChanged(
    PocketPetSnapshot snapshot, {
    String? preEncodedJson,
    bool alreadyPersistedInDb = false,
  }) async {
    if (!_supportsNative) return;
    try {
      // Android 侧若 Dart sqflite 已落盘同库，则仅需通知 ContentProvider，避免冗余跨桥拷贝与重复写盘
      final skipPayloadForAndroid =
          alreadyPersistedInDb && defaultTargetPlatform == TargetPlatform.android;
      final args = <String, dynamic>{
        'updatedAt': snapshot.events.lastTickAt,
        'alreadyPersistedInDb': alreadyPersistedInDb,
      };
      if (!skipPayloadForAndroid) {
        args['snapshotJson'] = preEncodedJson ?? jsonEncode(snapshot.toJson());
      }
      await _channel.invokeMethod<void>('notifySnapshotChanged', args);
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

  /// 调用 Android SoundPool / iOS AVAudioPlayer 播放方向 A 窑瓷微声；返回 true 表示原生已受理
  Future<bool> playSoundCue({
    required String cueKey,
    required double volume,
    required bool respectSilentMode,
  }) async {
    if (!_supportsNative) return false;
    try {
      final handled = await _channel.invokeMethod<bool>('playSoundCue', {
        'cueKey': cueKey,
        'volume': volume.clamp(0.0, 1.0),
        'respectSilentMode': respectSilentMode,
      });
      return handled ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 预热高频窑瓷音频至原生低延迟播放池（冷启动或开启音效时调用一次）
  Future<void> preloadSoundCues(List<String> cueKeys) async {
    if (!_supportsNative || cueKeys.isEmpty) return;
    try {
      await _channel.invokeMethod<void>('preloadSoundCues', {
        'cueKeys': cueKeys,
      });
    } on MissingPluginException {
      // 单元测试与非宿主平台安全忽略
    } on PlatformException {
      // 保持主流程稳定，不因预热异常影响养宠交互
    }
  }

  /// 探测小米背屏 Shizuku 通道就绪态与系统 AI 壁纸槽位
  Future<RearScreenDeployStatus> getRearScreenDeployStatus() async {
    if (!_supportsNative || defaultTargetPlatform != TargetPlatform.android) {
      return RearScreenDeployStatus.fallbackManual;
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'getRearScreenDeployStatus',
      );
      if (raw == null) return RearScreenDeployStatus.fallbackManual;
      return RearScreenDeployStatus.fromMap(raw);
    } on MissingPluginException {
      return RearScreenDeployStatus.fallbackManual;
    } on PlatformException {
      return RearScreenDeployStatus.fallbackManual;
    }
  }

  /// 发起 Shizuku 权限授权并返回刷新后的背屏部署状态
  Future<RearScreenDeployStatus> requestShizukuPermission() async {
    if (!_supportsNative || defaultTargetPlatform != TargetPlatform.android) {
      return RearScreenDeployStatus.fallbackManual;
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'requestShizukuPermission',
      );
      if (raw == null) return RearScreenDeployStatus.fallbackManual;
      return RearScreenDeployStatus.fromMap(raw);
    } on MissingPluginException {
      return RearScreenDeployStatus.fallbackManual;
    } on PlatformException {
      return RearScreenDeployStatus.fallbackManual;
    }
  }

  /// 打开 Shizuku 应用引导用户启动无线调试服务
  Future<bool> openShizukuApp() async {
    if (!_supportsNative || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    try {
      final opened = await _channel.invokeMethod<bool>('openShizukuApp');
      return opened ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 还原指定背屏槽位的原始系统壁纸备份
  Future<({bool ok, String message, String? errorCode})> restoreRearScreenSlot(
    String slotId,
  ) async {
    if (!_supportsNative || defaultTargetPlatform != TargetPlatform.android) {
      return (
        ok: false,
        message: '请在 Android 真机还原背屏壁纸。',
        errorCode: 'unsupported',
      );
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'restoreRearScreenSlot',
        {'slotId': slotId},
      );
      if (raw == null) {
        return (
          ok: false,
          message: '原生还原未返回结果。',
          errorCode: 'empty',
        );
      }
      final ok = (raw['ok'] as bool?) ?? false;
      final errorCode = raw['errorCode'] as String?;
      final message = (raw['message'] as String?) ??
          (ok ? '已还原原系统壁纸，请前往妙享背屏点选应用。' : '还原原壁纸失败。');
      return (ok: ok, message: message, errorCode: errorCode);
    } on MissingPluginException {
      return (
        ok: false,
        message: '当前平台未挂载背屏还原通道。',
        errorCode: 'unsupported',
      );
    } on PlatformException catch (e) {
      return (
        ok: false,
        message: e.message ?? '还原原壁纸失败。',
        errorCode: e.code,
      );
    }
  }

  /// 导出小米 17 Pro 妙享背屏 MAML 包（Download 默认通道 / Shizuku 免 Root 直写）
  Future<RearScreenExportResult> exportRearScreenBundle({
    required RearScreenCalibration calibration,
    required bool preferShizuku,
    required String manifestXml,
    required String indexHtml,
    Uint8List? rivAssetBytes,
    String? slotId,
  }) async {
    if (!_supportsNative) {
      return RearScreenExportResult(
        success: true,
        channel: preferShizuku ? 'shizuku_preview' : 'download_preview',
        outputPath: 'Download/PocketPet/rearscreen/rearscreen.zip',
        message:
            '当前为 Web 预览环境：已按 ${calibration.canvasWidth}×${calibration.canvasHeight} 校验生成 manifest.xml（${manifestXml.length} B）与内联 index.html（${(indexHtml.length / 1024).toStringAsFixed(1)} KB）${rivAssetBytes != null ? ' 及 pet.riv（${(rivAssetBytes.length / 1024).toStringAsFixed(1)} KB）' : ''}，请在 Android 真机执行实际落盘。',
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
          if (rivAssetBytes != null && rivAssetBytes.isNotEmpty)
            'rivAssetBytes': rivAssetBytes,
          if (slotId != null && slotId.isNotEmpty) 'slotId': slotId,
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
        slotId: result['slotId'] as String?,
        repaired: (result['repaired'] as bool?) ?? false,
        errorCode: result['errorCode'] as String?,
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

  /// 一键跳转小米 17 Pro 妙享背屏设置页或 AI 壁纸列表（仅 Android 真机可用）
  Future<bool> openRearScreenSettings({
    bool preferAiWallpaperList = false,
  }) async {
    if (!_supportsNative) return false;
    try {
      final opened = await _channel.invokeMethod<bool>(
        'openRearScreenSettings',
        {'preferAiWallpaperList': preferAiWallpaperList},
      );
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

  /// 调用系统原生 TTS 轻声播报（仅在关闭「办公静音仅字幕」时由上层触发）
  Future<bool> speakText(String text) async {
    final cleaned = text.trim();
    if (cleaned.isEmpty || !_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('speakText', {
        'text': cleaned,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 调用 Android / iOS 本机原生语音识别（离桌独立语音通道，零第三方插件依赖）
  Future<PhoneVoiceCaptureResult> capturePhoneVoice({
    String? prompt,
    int maxDurationSec = 4,
  }) async {
    if (!_supportsNative) {
      return const PhoneVoiceCaptureResult(
        ok: false,
        errorCode: 'unsupported',
        message: '当前为 Web 预览环境，请在 Android / iOS 真机使用本机麦克风，或直接输入文字。',
      );
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'capturePhoneVoice',
        {
          if (prompt != null && prompt.trim().isNotEmpty) 'prompt': prompt,
          'maxDurationSec': maxDurationSec,
        },
      );
      if (raw == null) {
        return const PhoneVoiceCaptureResult(
          ok: false,
          errorCode: 'empty',
          message: '未获取到本机语音识别结果。',
        );
      }
      return PhoneVoiceCaptureResult(
        ok: (raw['ok'] as bool?) ?? false,
        transcript: (raw['transcript'] as String?)?.trim() ?? '',
        errorCode: raw['errorCode'] as String?,
        message: (raw['message'] as String?) ?? '',
      );
    } on MissingPluginException {
      return const PhoneVoiceCaptureResult(
        ok: false,
        errorCode: 'unsupported',
        message: '当前运行环境未挂载本机语音识别通道。',
      );
    } on PlatformException catch (e) {
      return PhoneVoiceCaptureResult(
        ok: false,
        errorCode: e.code,
        message: e.message ?? '本机语音收音失败',
      );
    }
  }

  /// 查询并刷新 Android 小米手环 Interconnect 状态（无 AAR 或非 Android 时优雅降级）
  Future<BandBridgeStatus> getBandBridgeStatus() async {
    if (!_supportsNative) return BandBridgeStatus.sdkUnavailable;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'getBandBridgeStatus',
      );
      if (raw == null) return BandBridgeStatus.sdkUnavailable;
      return BandBridgeStatus.fromMap(raw);
    } on MissingPluginException {
      return BandBridgeStatus.sdkUnavailable;
    } on PlatformException {
      return BandBridgeStatus.sdkUnavailable;
    }
  }

  /// 发起小米手环 Interconnect 互联权限申请（Permission.DEVICE_MANAGER）
  Future<BandBridgeStatus> requestBandAuth() async {
    if (!_supportsNative) return BandBridgeStatus.sdkUnavailable;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'requestBandAuth',
      );
      if (raw == null) return BandBridgeStatus.sdkUnavailable;
      return BandBridgeStatus.fromMap(raw);
    } on MissingPluginException {
      return BandBridgeStatus.sdkUnavailable;
    } on PlatformException catch (e) {
      return BandBridgeStatus(
        status: 'disconnected',
        sdkAvailable: false,
        connected: false,
        lastError: e.message ?? '申请手环互联授权失败',
      );
    }
  }

  /// 立即将最新预序列化的精简快照推送到已连接小米手环
  Future<BandBridgeStatus> syncBandSnapshotNow() async {
    if (!_supportsNative) return BandBridgeStatus.sdkUnavailable;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'syncBandSnapshotNow',
      );
      if (raw == null) return BandBridgeStatus.sdkUnavailable;
      return BandBridgeStatus.fromMap(raw);
    } on MissingPluginException {
      return BandBridgeStatus.sdkUnavailable;
    } on PlatformException catch (e) {
      return BandBridgeStatus(
        status: 'disconnected',
        sdkAvailable: false,
        connected: false,
        lastError: e.message ?? '同步精简快照失败',
      );
    }
  }

  /// 导出小米手环侧载包（manifest.json + AstroBox 安装指引 + 可选同源签名 .rpk）至 Download/PocketPet/band/
  Future<BandSideloadExportResult> exportBandSideloadBundle({
    required String manifestJson,
    Uint8List? rpkBytes,
  }) async {
    if (!_supportsNative) {
      return const BandSideloadExportResult(
        success: true,
        hasRpk: false,
        outputPath: 'Download/PocketPet/band/BAND_INSTALL_STEPS.txt',
        message: '当前为 Web 预览环境：已校验小米手环 9 manifest.json，请在 Android 真机执行导出并用 AstroBox 侧载。',
      );
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'exportBandSideloadBundle',
        {
          'manifestJson': manifestJson,
          if (rpkBytes != null && rpkBytes.isNotEmpty) 'rpkBytes': rpkBytes,
        },
      );
      if (raw == null) {
        return const BandSideloadExportResult(
          success: false,
          hasRpk: false,
          outputPath: '',
          message: '原生导出未返回结果',
        );
      }
      return BandSideloadExportResult(
        success: (raw['success'] as bool?) ?? false,
        hasRpk: (raw['hasRpk'] as bool?) ?? false,
        outputPath: (raw['outputPath'] as String?) ?? '',
        message: (raw['message'] as String?) ?? '',
      );
    } on MissingPluginException {
      return const BandSideloadExportResult(
        success: false,
        hasRpk: false,
        outputPath: '',
        message: '当前平台未挂载小米手环侧载导出通道',
      );
    } on PlatformException catch (e) {
      return BandSideloadExportResult(
        success: false,
        hasRpk: false,
        outputPath: '',
        message: e.message ?? '导出手环侧载指引失败',
      );
    }
  }

  /// 一键拉起「小米运动健康」App（仅 Android 真机且已安装时有效）
  Future<bool> openMiFitnessApp() async {
    if (!_supportsNative) return false;
    try {
      final opened = await _channel.invokeMethod<bool>('openMiFitnessApp');
      return opened ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 桌面端读取本机 `~/.pocket-pet/bridge-config.json`，支持零手抄一键直连本机连接器
  Future<LocalBridgeDiscovery?> readLocalBridgeConfig() async {
    if (!_supportsNative) return null;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'readLocalBridgeConfig',
      );
      final parsed = _parseLocalBridgeDiscovery(raw);
      if (parsed != null) return parsed;
    } on MissingPluginException {
      // Windows / Linux 等未提供原生通道实现时回落到 Dart 侧直接读取用户目录配置文件
    } on PlatformException {
      return null;
    }
    if (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux) {
      final fromFile = await readLocalBridgeConfigFromHome();
      return _parseLocalBridgeDiscovery(fromFile);
    }
    return null;
  }

  /// 桌面端零终端命令开箱：自动检测连接器是否在线，未运行时静默拉起并等待就绪
  Future<LocalBridgeLaunchResult> ensureLocalBridgeRunning() async {
    if (!_supportsNative) {
      return const LocalBridgeLaunchResult(
        ok: false,
        started: false,
        running: false,
        message: '当前平台不支持原生后台拉起连接器',
      );
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'ensureLocalBridgeRunning',
      );
      if (raw == null) {
        return const LocalBridgeLaunchResult(
          ok: false,
          started: false,
          running: false,
          message: '未能获取本机连接器启动状态',
        );
      }
      final rawCfg = raw['config'];
      final discovery = rawCfg is Map
          ? _parseLocalBridgeDiscovery(
              rawCfg.map((k, v) => MapEntry(k.toString(), v)),
            )
          : null;
      return LocalBridgeLaunchResult(
        ok: (raw['ok'] as bool?) ?? false,
        started: (raw['started'] as bool?) ?? false,
        running: (raw['running'] as bool?) ?? false,
        message: (raw['message'] as String?) ?? '',
        config: discovery,
      );
    } on MissingPluginException {
      if (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux) {
        final desktopRes = await ensureLocalBridgeRunningDesktop();
        final rawCfg = desktopRes['config'];
        final discovery = rawCfg is Map
            ? _parseLocalBridgeDiscovery(
                rawCfg.map((k, v) => MapEntry(k.toString(), v)),
              )
            : null;
        return LocalBridgeLaunchResult(
          ok: (desktopRes['ok'] as bool?) ?? false,
          started: (desktopRes['started'] as bool?) ?? false,
          running: (desktopRes['running'] as bool?) ?? false,
          message: (desktopRes['message'] as String?) ?? '',
          config: discovery,
        );
      }
      // 旧宿主未注册 ensureLocalBridgeRunning 时回退读取本地配置
      final fallback = await readLocalBridgeConfig();
      if (fallback != null) {
        return LocalBridgeLaunchResult(
          ok: true,
          started: false,
          running: true,
          message: '已读取本机连接器配置',
          config: fallback,
        );
      }
      return const LocalBridgeLaunchResult(
        ok: false,
        started: false,
        running: false,
        message: '当前宿主暂不支持自动拉起连接器，请在终端运行 `pnpm quickstart`',
      );
    } on PlatformException catch (e) {
      AppLogger.instance.warn(
        'native',
        '拉起本机桌面连接器异常',
        fields: {'code': e.code, 'message': e.message},
      );
      return LocalBridgeLaunchResult(
        ok: false,
        started: false,
        running: false,
        message: e.message ?? '拉起本机桌面连接器失败',
      );
    }
  }

  LocalBridgeDiscovery? _parseLocalBridgeDiscovery(Map<String, dynamic>? raw) {
    if (raw == null) return null;
    final token = (raw['bearerToken'] as String?)?.trim() ?? '';
    final port = (raw['port'] as num?)?.toInt() ?? 18765;
    if (token.isEmpty) return null;
    final baseUrl =
        (raw['baseUrl'] as String?)?.trim() ?? 'http://127.0.0.1:$port';
    return LocalBridgeDiscovery(
      baseUrl: baseUrl,
      bearerToken: token,
      bridgeId: raw['bridgeId'] as String?,
      port: port,
    );
  }

  /// 独立显隐桌面透明自由桌宠窗口（与控制台工作台并存，不互斥隐藏工作台）
  Future<bool> setDesktopPetVisible({
    required bool visible,
    double? petScale,
    bool? petAlwaysOnTop,
  }) async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('setDesktopPetVisible', {
        'visible': visible,
        'scale': ?petScale,
        'petAlwaysOnTop': ?petAlwaysOnTop,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 唤出并置前控制台工作台窗口（不隐藏当前独立自由桌宠窗口）
  Future<bool> showDesktopWorkbench() async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('showDesktopWorkbench');
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 隐藏控制台工作台窗口至菜单栏（不影响独立自由桌宠窗口显示）
  Future<bool> hideDesktopWorkbench() async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('hideDesktopWorkbench');
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 推送主工作台最新权威快照、偏好与轻量反馈给独立桌宠窗口引擎
  Future<bool> pushDesktopPetOverlayState(
    DesktopPetOverlayStatePayload payload,
  ) async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'pushDesktopPetOverlayState',
        payload.toJson(),
      );
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 通知独立桌宠窗口演绎窑光裂隙传送门瞬移至指定屏幕锚点（不隐藏控制台）
  Future<bool> triggerDesktopPetTeleport(
    String anchor, {
    bool arriveOnly = false,
  }) async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'triggerDesktopPetTeleport',
        {'anchor': anchor, 'arriveOnly': arriveOnly},
      );
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 切换桌面端窗口形态（标准工作台 980×680 / 无边框透明自由桌宠）
  Future<bool> setDesktopWindowMode(
    DesktopWindowMode mode, {
    double? petScale,
    bool? petAlwaysOnTop,
  }) async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('setDesktopWindowMode', {
        'mode': mode.wireValue,
        'scale': ?petScale,
        'petAlwaysOnTop': ?petAlwaysOnTop,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 设置桌面端窗口是否始终置顶浮于其他窗口之上（支持独立指定 workbench / pet）
  Future<bool> setDesktopAlwaysOnTop(
    bool alwaysOnTop, {
    String target = 'workbench',
  }) async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('setDesktopAlwaysOnTop', {
        'alwaysOnTop': alwaysOnTop,
        'target': target,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 同步桌面端自由桌宠体型缩放（保持釉丸脚底锚点不跳变）
  Future<bool> setDesktopPetScale(double scale) async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('setDesktopPetScale', {
        'scale': scale,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 同步桌宠透明窗口内的有效可交互热区（其余透明像素自动穿透点击至下方应用）
  Future<void> setDesktopPetHitRegions(List<Rect> rects) async {
    if (!_supportsNative) return;
    try {
      await _channel.invokeMethod<void>('setDesktopPetHitRegions', {
        'rects': rects
            .map(
              (r) => {
                'x': r.left,
                'y': r.top,
                'w': r.width,
                'h': r.height,
              },
            )
            .toList(growable: false),
      });
    } on MissingPluginException {
      // 忽略
    } on PlatformException {
      // 忽略
    }
  }

  /// 同步桌宠行为偏好至原生侧（光标追随、关闭工作台保留桌宠、置顶态与菜单栏勾选状态）
  Future<void> syncDesktopPetNativeConfig({
    bool? followCursor,
    bool? closeWorkbenchToPet,
    bool? roamingEnabled,
    bool? petAlwaysOnTop,
  }) async {
    if (!_supportsNative) return;
    try {
      await _channel.invokeMethod<void>('syncDesktopPetNativeConfig', {
        'followCursor': ?followCursor,
        'closeWorkbenchToPet': ?closeWorkbenchToPet,
        'roamingEnabled': ?roamingEnabled,
        'petAlwaysOnTop': ?petAlwaysOnTop,
      });
    } on MissingPluginException {
      // 忽略
    } on PlatformException {
      // 忽略
    }
  }

  /// 启动原生 60fps 全局坐标拖拽（零抖动、支持跨多显示器任意落位）
  Future<bool> beginDesktopPetDrag() async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('beginDesktopPetDrag');
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 结束原生拖拽并落盘最新屏幕坐标
  Future<void> endDesktopPetDrag() async {
    if (!_supportsNative) return;
    try {
      await _channel.invokeMethod<void>('endDesktopPetDrag');
    } on MissingPluginException {
      // 忽略
    } on PlatformException {
      // 忽略
    }
  }

  /// 平滑移动桌面窗口原点（供自由漫步引擎驱动，不抢占用户当前焦点应用）
  Future<bool> moveDesktopWindow(
    double x,
    double y, {
    bool clampToScreen = true,
  }) async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('moveDesktopWindow', {
        'x': x,
        'y': y,
        'clampToScreen': clampToScreen,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 读取当前桌宠窗口与全部显示器的可见区域边界
  Future<DesktopScreenMetrics?> getDesktopScreenMetrics() async {
    if (!_supportsNative) return null;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'getDesktopScreenMetrics',
      );
      if (raw == null) return null;
      return DesktopScreenMetrics.fromMap(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 将桌宠快速移动至当前显示器指定锚点（top_left / top_right / bottom_left / bottom_right / center）
  /// 默认关闭原生窗口滑移动画（由 Flutter 侧传送门特效承接完整视觉过渡）
  Future<bool> teleportDesktopPet(
    String anchor, {
    bool animated = false,
  }) async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('teleportDesktopPet', {
        'anchor': anchor,
        'animated': animated,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 弹出原生 macOS QQ 宠物右键菜单（突破小窗口裁切边界，支持子菜单与勾选状态）
  Future<bool> showDesktopPetContextMenu(Map<String, dynamic> payload) async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'showDesktopPetContextMenu',
        payload,
      );
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 使用系统默认浏览器安全打开连接器控制中心等本地 HTTP 链接
  Future<bool> openExternalUrl(String url) async {
    if (!_supportsNative || url.trim().isEmpty) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('openExternalUrl', {
        'url': url.trim(),
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      AppLogger.instance.warn(
        'native',
        '打开外部链接失败',
        fields: {'code': e.code, 'message': e.message},
      );
      return false;
    }
  }

  /// 获取原生宿主建议的应用日志目录（供 Flutter AppLogger 初始化滚动落盘使用）
  Future<String?> getAppLogDirectory() async {
    if (!_supportsNative) return null;
    try {
      final dir = await _channel.invokeMethod<String>('getAppLogDirectory');
      final trimmed = dir?.trim();
      return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      AppLogger.instance.warn(
        'native',
        '读取原生日志目录失败',
        fields: {'code': e.code, 'message': e.message},
      );
      return null;
    }
  }

  /// 读取原生侧最近持久化运行日志（Android ContentProvider/手环、macOS 守护拉起等）
  Future<List<Map<String, dynamic>>> readNativeLogs({int limit = 200}) async {
    if (!_supportsNative) return const [];
    try {
      final raw = await _channel.invokeListMethod<dynamic>('readNativeLogs', {
        'limit': limit,
      });
      if (raw == null) return const [];
      return raw
          .whereType<Map>()
          .map((item) => item.map((k, v) => MapEntry(k.toString(), v)))
          .toList(growable: false);
    } on MissingPluginException {
      return const [];
    } on PlatformException catch (e) {
      AppLogger.instance.warn(
        'native',
        '读取原生日志失败',
        fields: {'code': e.code, 'message': e.message},
      );
      return const [];
    }
  }

  /// 清空原生宿主持久化运行日志
  Future<bool> clearNativeLogs() async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('clearNativeLogs');
      return ok ?? true;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      AppLogger.instance.warn(
        'native',
        '清理原生日志失败',
        fields: {'code': e.code, 'message': e.message},
      );
      return false;
    }
  }

  /// 导出全链路脱敏排查包到移动端目录或系统分享面板（Android Download / iOS ShareSheet）
  Future<DiagnosticExportResult?> exportDiagnosticBundle({
    required String fileName,
    required String content,
    bool shareSheet = false,
  }) async {
    if (!_supportsNative) return null;
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'exportDiagnosticBundle',
        {
          'fileName': fileName,
          'content': content,
          'shareSheet': shareSheet,
        },
      );
      if (res == null) return null;
      return DiagnosticExportResult(
        ok: (res['ok'] as bool?) ?? false,
        channel: (res['channel'] as String?) ?? 'native',
        filePath: res['filePath'] as String?,
        message: (res['message'] as String?) ?? '',
        canRevealInExplorer: (res['canRevealInExplorer'] as bool?) ?? false,
      );
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      AppLogger.instance.warn(
        'native',
        '原生导出诊断包失败',
        fields: {'code': e.code, 'message': e.message},
      );
      return DiagnosticExportResult(
        ok: false,
        channel: 'native_error',
        message: e.message ?? '导出诊断包失败',
      );
    }
  }

  /// 在 macOS Finder / Windows 资源管理器中选中并高亮目标文件
  Future<bool> revealFileInExplorer(String filePath) async {
    if (!_supportsNative || filePath.trim().isEmpty) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('revealFileInExplorer', {
        'path': filePath.trim(),
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      AppLogger.instance.warn(
        'native',
        '打开文件所在目录失败',
        fields: {'code': e.code, 'message': e.message},
      );
      return false;
    }
  }
}
