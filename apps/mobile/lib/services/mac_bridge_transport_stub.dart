import 'dart:async';

/// HTTP 简易响应封装（跨 IO 与 Web 统一）
class BridgeHttpResponse {
  const BridgeHttpResponse({
    required this.statusCode,
    required this.body,
  });

  final int statusCode;
  final String body;
}

/// 跨平台 WebSocket 会话抽象
abstract class BridgeWebSocketSession {
  Stream<String> get messages;
  Future<void> get done;
  void send(String data);
  Future<void> close();
}

/// 底层网络传输抽象（IO 平台使用 dart:io，Web / 单测可安全降级或注入假传输）
abstract class MacBridgeTransport {
  Future<BridgeHttpResponse> request({
    required String method,
    required Uri uri,
    Map<String, String>? headers,
    String? body,
    Duration timeout = const Duration(seconds: 6),
  });

  Future<BridgeWebSocketSession> connectWebSocket({
    required Uri uri,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 6),
  });
}

/// Web / 非 dart:io 环境占位传输实现
MacBridgeTransport createDefaultMacBridgeTransport() => _UnsupportedTransport();

class _UnsupportedTransport implements MacBridgeTransport {
  @override
  Future<BridgeHttpResponse> request({
    required String method,
    required Uri uri,
    Map<String, String>? headers,
    String? body,
    Duration timeout = const Duration(seconds: 6),
  }) {
    throw UnsupportedError('当前 Web 预览环境暂不支持直连局域网 Mac 桥接，请在手机端使用。');
  }

  @override
  Future<BridgeWebSocketSession> connectWebSocket({
    required Uri uri,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 6),
  }) {
    throw UnsupportedError('当前 Web 预览环境暂不支持直连局域网 Mac 桥接，请在手机端使用。');
  }
}
