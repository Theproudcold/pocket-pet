import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../protocol/models.dart';
import '../engine/rear_projection.dart';
import '../storage/pet_file_store_stub.dart'
    if (dart.library.io) '../storage/pet_file_store_io.dart';
import 'app_logger.dart';
import 'desktop_pet_controller.dart';
import 'desktop_pet_overlay_bridge.dart';
import 'native_bridge/native_bridge_models.dart';
import 'notification_models.dart';

export 'native_bridge/native_bridge_models.dart';

part 'native_bridge/native_bridge_desktop_diagnostics.dart';
part 'native_bridge/native_bridge_notifications_media.dart';
part 'native_bridge/native_bridge_wearables_rearscreen.dart';

const MethodChannel _kNativeBridgeChannel = MethodChannel(
  'com.pocketpet/native_bridge',
);

/// 原生桥接通道与平台判断基类（供各硬件域 mixin 访问统一 MethodChannel 与环境开关）
abstract class _NativeBridgeBase {
  MethodChannel get _channel => _kNativeBridgeChannel;

  bool get _supportsNative => !kIsWeb;
}

/// 跨端原生硬件通道（Android Kotlin / iOS Swift / macOS Swift / Windows C++ 统一对接，Web 与单测自动安全降级）
class NativeBridge extends _NativeBridgeBase
    with
        _NativeBridgeNotificationsMediaMixin,
        _NativeBridgeWearablesRearScreenMixin,
        _NativeBridgeDesktopDiagnosticsMixin {
  NativeBridge._();
  static final NativeBridge instance = NativeBridge._();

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
}
