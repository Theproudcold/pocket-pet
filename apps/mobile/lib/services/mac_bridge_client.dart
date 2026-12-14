import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import '../protocol/models.dart';
import 'app_logger.dart';
import 'local_voice_intent_router.dart';
import 'mac_bridge/mac_bridge_models.dart';
import 'mac_bridge_transport_stub.dart'
    if (dart.library.io) 'mac_bridge_transport_io.dart';

export 'mac_bridge/mac_bridge_models.dart';
export 'mac_bridge_transport_stub.dart'
    show BridgeHttpResponse, BridgeWebSocketSession, MacBridgeTransport;

part 'mac_bridge/mac_bridge_runtime_api.dart';
part 'mac_bridge/mac_bridge_setup_api.dart';
part 'mac_bridge/mac_bridge_ws_protocol.dart';

/// 副屏回执只有收到服务端确认才可从待回传队列移除。
enum RearDelivery { confirmed, invalid, retry }

/// 协同桥接客户端基础状态与公共传输辅助基类（供各协议域 mixin 共享访问）
abstract class _MacBridgeClientBase {
  _MacBridgeClientBase({
    MacBridgeTransport? transport,
    this.onEvent,
    this.onConnectionChanged,
  }) : _transport = transport ?? createDefaultMacBridgeTransport();

  final MacBridgeTransport _transport;
  final void Function(MacBridgeEvent event)? onEvent;
  final void Function(MacBridgeConnectionState state, String? error)?
      onConnectionChanged;

  MacBridgeConfig? _config;
  String? _activeBaseUrl;
  MacBridgeConnectionState _state = MacBridgeConnectionState.disconnected;
  String? _lastError;
  BridgeWebSocketSession? _ws;
  StreamSubscription<String>? _wsSub;
  Timer? _reconnectTimer;
  int _reconnectAttempt = 0;
  int _connectEpoch = 0;
  bool _disposed = false;

  MacBridgeConnectionState get connectionState => _state;
  String? get lastError => _lastError;
  MacBridgeConfig? get config => _config;
  String? get activeBaseUrl => _activeBaseUrl ?? _config?.normalizedBaseUrl;
  String? get consoleUrl {
    final base = activeBaseUrl;
    if (base == null || base.isEmpty) return null;
    return '$base/console';
  }

  void _setState(MacBridgeConnectionState next, {String? error}) {
    _state = next;
    _lastError = error;
    onConnectionChanged?.call(next, error);
  }

  List<String> _candidateBaseUrls(MacBridgeConfig cfg) {
    final urls = <String>[cfg.normalizedBaseUrl];
    final ts = cfg.normalizedTailscaleUrl;
    if (ts != null && ts != cfg.normalizedBaseUrl) {
      urls.add(ts);
    }
    return urls;
  }

  String _friendlyError(Object? err) {
    if (err == null) return '无法连接到 Mac 桥接服务';
    final msg = err.toString();
    if (msg.contains('UnsupportedError')) {
      return '当前 Web 预览环境无法直连局域网，请在手机真机配对';
    }
    if (msg.contains('SocketException') || msg.contains('Connection refused')) {
      return '无法连接 Mac 桥接，请确认同一局域网/Tailscale 且守护进程已启动';
    }
    if (msg.contains('TimeoutException')) {
      return '连接超时，请检查局域网地址或防火墙端口';
    }
    return msg;
  }
}

/// Mac 协同桥接客户端（WebSocket 长连接 + 指数退避自动重连 + HTTP 幂等回执与语音接口）
class MacBridgeClient extends _MacBridgeClientBase
    with
        _MacBridgeWsProtocolMixin,
        _MacBridgeRuntimeApiMixin,
        _MacBridgeSetupApiMixin {
  MacBridgeClient({
    super.transport,
    super.onEvent,
    super.onConnectionChanged,
  });

  /// 离桌离线状态下的本地安全意图分流（委托给独立路由器，与 mac-bridge 保持一致）
  static VoiceIntentOutcome routeVoiceLocally({
    required String utterance,
    required List<PendingDecision> pendingDecisions,
    required String petName,
  }) =>
      LocalVoiceIntentRouter.route(
        utterance: utterance,
        pendingDecisions: pendingDecisions,
        petName: petName,
      );

  /// 释放计时器并主动关闭 WebSocket 会话
  Future<void> dispose() async {
    _disposed = true;
    _connectEpoch++;
    _reconnectTimer?.cancel();
    await _closeSocketOnly();
  }
}
