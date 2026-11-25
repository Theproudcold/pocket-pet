import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'mac_bridge_transport_stub.dart';

export 'mac_bridge_transport_stub.dart'
    show BridgeHttpResponse, BridgeWebSocketSession, MacBridgeTransport;

/// 基于 dart:io 的真实局域网 / Tailscale HTTP 与 WebSocket 传输实现
MacBridgeTransport createDefaultMacBridgeTransport() => _IoMacBridgeTransport();

class _IoMacBridgeTransport implements MacBridgeTransport {
  @override
  Future<BridgeHttpResponse> request({
    required String method,
    required Uri uri,
    Map<String, String>? headers,
    String? body,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await client.openUrl(method, uri).timeout(timeout);
      headers?.forEach((key, value) {
        req.headers.set(key, value);
      });
      if (body != null) {
        final bytes = utf8.encode(body);
        req.headers.contentType = ContentType.json;
        req.headers.contentLength = bytes.length;
        req.add(bytes);
      }
      final resp = await req.close().timeout(timeout);
      final responseBody = await resp.transform(utf8.decoder).join().timeout(timeout);
      return BridgeHttpResponse(statusCode: resp.statusCode, body: responseBody);
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<BridgeWebSocketSession> connectWebSocket({
    required Uri uri,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final socket = await WebSocket.connect(
      uri.toString(),
      headers: headers,
    ).timeout(timeout);
    socket.pingInterval = const Duration(seconds: 20);
    return _IoWebSocketSession(socket);
  }
}

class _IoWebSocketSession implements BridgeWebSocketSession {
  _IoWebSocketSession(this._socket)
      : _messages = _socket
            .where((event) => event is String)
            .cast<String>()
            .asBroadcastStream();

  final WebSocket _socket;
  final Stream<String> _messages;

  @override
  Stream<String> get messages => _messages;

  @override
  Future<void> get done => _socket.done;

  @override
  void send(String data) {
    if (_socket.readyState == WebSocket.open) {
      _socket.add(data);
    }
  }

  @override
  Future<void> close() => _socket.close();
}
