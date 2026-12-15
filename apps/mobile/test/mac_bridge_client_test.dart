import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/protocol/models.dart';
import 'package:pocket_pet_mobile/services/mac_bridge_client.dart';
import 'package:pocket_pet_mobile/storage/pet_repository.dart';

class _FakeWebSocketSession implements BridgeWebSocketSession {
  final StreamController<String> _incoming = StreamController<String>.broadcast();
  final Completer<void> _done = Completer<void>();
  final List<String> sent = [];
  bool closed = false;

  void pushServerEvent(Map<String, dynamic> event) {
    _incoming.add(jsonEncode(event));
  }

  @override
  Stream<String> get messages => _incoming.stream;

  @override
  Future<void> get done => _done.future;

  @override
  void send(String data) {
    sent.add(data);
  }

  @override
  Future<void> close() async {
    closed = true;
    if (!_done.isCompleted) {
      _done.complete();
    }
    await _incoming.close();
  }
}

class _FakeBridgeTransport implements MacBridgeTransport {
  final List<({String method, Uri uri, Map<String, String>? headers, String? body})>
      requests = [];
  BridgeHttpResponse Function(String method, Uri uri, String? body)? onRequest;
  Future<BridgeWebSocketSession> Function(Uri uri)? onConnectWebSocket;
  _FakeWebSocketSession? nextSocket;

  @override
  Future<BridgeHttpResponse> request({
    required String method,
    required Uri uri,
    Map<String, String>? headers,
    String? body,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    requests.add((method: method, uri: uri, headers: headers, body: body));
    if (onRequest != null) {
      return onRequest!(method, uri, body);
    }
    return const BridgeHttpResponse(statusCode: 200, body: '{"ok":true}');
  }

  @override
  Future<BridgeWebSocketSession> connectWebSocket({
    required Uri uri,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    if (onConnectWebSocket != null) {
      return onConnectWebSocket!(uri);
    }
    final socket = nextSocket ?? _FakeWebSocketSession();
    nextSocket = socket;
    return socket;
  }
}

void main() {
  test('硬件 HTTP 补发核对 409 的实际决策内容，区分过期和断网', () async {
    final transport = _FakeBridgeTransport();
    final client = MacBridgeClient(transport: transport);
    addTearDown(client.dispose);
    await client.connect(
      const MacBridgeConfig(
        baseUrl: 'http://127.0.0.1:18765',
        bearerToken: 'test-only',
      ),
    );
    const res = DecisionResolution(
      decisionId: 'test',
      outcome: 'denied',
      resolvedFrom: 'band',
      resolvedAt: 1,
    );
    for (final (code, body, expected) in [
      (200, '{"ok":true}', RearDelivery.confirmed),
      (
        409,
        '{"error":"ALREADY_RESOLVED","existingResolution":{"decisionId":"test","outcome":"denied"}}',
        RearDelivery.confirmed,
      ),
      (
        409,
        '{"error":"ALREADY_RESOLVED","existingResolution":{"decisionId":"test","outcome":"approved"}}',
        RearDelivery.invalid,
      ),
      (410, '{}', RearDelivery.invalid),
      (503, '{}', RearDelivery.retry),
    ]) {
      transport.onRequest = (_, _, _) =>
          BridgeHttpResponse(statusCode: code, body: body);
      expect(await client.deliverRearDecision(res), expected);
    }
  });
  group('M3 Mac 协同桥接客户端与双路语音安全分流', () {
    test('支持解析 pocketpet://pair 深度链接与 JSON 配对负载', () {
      const uriStr =
          'pocketpet://pair?bridgeId=mac-ab12&url=http%3A%2F%2F192.168.1.20%3A18765&tailscaleUrl=http%3A%2F%2F100.88.1.2%3A18765&token=pp_test_token_123';
      final fromUri = MacBridgeConfig.tryParsePairingInput(uriStr);
      expect(fromUri, isNotNull);
      expect(fromUri!.baseUrl, 'http://192.168.1.20:18765');
      expect(fromUri.tailscaleUrl, 'http://100.88.1.2:18765');
      expect(fromUri.bearerToken, 'pp_test_token_123');
      expect(fromUri.bridgeId, 'mac-ab12');

      const jsonStr =
          '{"lanUrl":"http://10.0.0.9:18765/","token":"pp_json_token","bridgeId":"mac-99"}';
      final fromJson = MacBridgeConfig.tryParsePairingInput(jsonStr);
      expect(fromJson, isNotNull);
      expect(fromJson!.baseUrl, 'http://10.0.0.9:18765');
      expect(fromJson.bearerToken, 'pp_json_token');

      expect(MacBridgeConfig.tryParsePairingInput('invalid'), isNull);
    });

    test('WebSocket 连线可接收待拍板推送并反向发送决策回执', () async {
      final transport = _FakeBridgeTransport();
      final socket = _FakeWebSocketSession();
      transport.nextSocket = socket;

      final events = <MacBridgeEvent>[];
      final states = <MacBridgeConnectionState>[];
      final client = MacBridgeClient(
        transport: transport,
        onEvent: events.add,
        onConnectionChanged: (s, _) => states.add(s),
      );
      addTearDown(client.dispose);

      const cfg = MacBridgeConfig(
        baseUrl: 'http://192.168.1.10:18765',
        bearerToken: 'pp_fake_token',
      );
      await client.connect(cfg);
      expect(states.last, MacBridgeConnectionState.connected);

      socket.pushServerEvent({
        'type': 'decision.created',
        'decision': {
          'decisionId': 'dec-ws-1',
          'source': 'Codex',
          'kind': 'approval',
          'riskLevel': 'low',
          'title': '运行单测？',
          'summary': '验证 M3 通道',
          'createdAt': 1700000000000,
          'expiresAt': 1700003600000,
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(events, hasLength(1));
      expect(events.first, isA<MacBridgeDecisionCreatedEvent>());

      final sentOk = await client.sendDecisionResolution(
        const DecisionResolution(
          decisionId: 'dec-ws-1',
          outcome: 'approved',
          resolvedFrom: 'mobile_app',
          resolvedAt: 1700000005000,
        ),
      );
      expect(sentOk, isTrue);
      expect(socket.sent, hasLength(1));
      final sentMap = jsonDecode(socket.sent.first) as Map<String, dynamic>;
      expect(sentMap['type'], 'resolve_decision');
      expect((sentMap['resolution'] as Map)['decisionId'], 'dec-ws-1');
    });

    test('审批发送成功不等于 Mac 确认，409 必须核实原决策结果', () async {
      final transport = _FakeBridgeTransport();
      final client = MacBridgeClient(transport: transport);
      addTearDown(client.dispose);
      await client.connect(MacBridgeConfig(
        baseUrl: 'http://127.0.0.1:18765',
        bearerToken: DateTime.now().microsecondsSinceEpoch.toString(),
      ));
      await client.disconnect();
      const attempted = DecisionResolution(decisionId: 'same', outcome: 'approved',
          resolvedAt: 150, resolvedFrom: 'mobile_app');
      transport.onRequest = (_, _, _) => const BridgeHttpResponse(
        statusCode: 409, body: '{"existingResolution":{"decisionId":"same","outcome":"denied","resolvedAt":145,"resolvedFrom":"mac"}}',
      );
      expect(await client.sendDecisionResolution(attempted), isFalse);
      const decision = PendingDecision(decisionId: 'same', source: '测试',
          kind: DecisionKind.approval, riskLevel: DecisionRiskLevel.medium,
          title: '审阅', summary: '确认', createdAt: 100, expiresAt: 200);
      final result = await client.confirmDecision(decision, attempted);
      expect(result?.outcome, 'denied');
      expect(result?.resolvedFrom, 'mac');
      transport.onRequest = (_, _, _) => const BridgeHttpResponse(statusCode: 200, body: '{"ok":true}');
      expect(await client.confirmDecision(decision, attempted), isNull);
    });

    test('旧版待回传记录已过期，恢复后只查结果，不能重新提交', () async {
      final transport = _FakeBridgeTransport();
      final client = MacBridgeClient(transport: transport);
      addTearDown(client.dispose);
      await client.connect(MacBridgeConfig(
        baseUrl: 'http://127.0.0.1:18765',
        bearerToken: DateTime.now().microsecondsSinceEpoch.toString(),
      ));
      await client.disconnect();
      transport.requests.clear();
      transport.onRequest = (_, _, _) => const BridgeHttpResponse(
        statusCode: 200,
        body: '{"status":"pending","decision":{"decisionId":"old","createdAt":10,"expiresAt":100,'
            '"kind":"approval","riskLevel":"low","title":"测试","source":"测试","summary":"确认"}}',
      );
      final result = await client.reconcileLegacyDecision(const DecisionResolution(
        decisionId: 'old', outcome: 'approved', resolvedAt: 80, resolvedFrom: 'rearscreen',
      ));
      expect(result, RearDelivery.invalid);
      expect(transport.requests.single.method, 'GET');
    });

    test('断连时决策回执自动降级为 HTTP POST，并支持切换 STT 引擎配置', () async {
      final transport = _FakeBridgeTransport();
      transport.onRequest = (method, uri, body) {
        if (uri.path == '/v1/state') {
          return const BridgeHttpResponse(
            statusCode: 200,
            body: '{"bridgeId":"mac-1","voiceConfig":{"sttProvider":"mlx_whisper"}}',
          );
        }
        return const BridgeHttpResponse(statusCode: 200, body: '{"ok":true}');
      };

      final client = MacBridgeClient(transport: transport);
      addTearDown(client.dispose);
      const cfg = MacBridgeConfig(
        baseUrl: 'http://192.168.1.10:18765',
        bearerToken: 'pp_fake_token',
      );

      final probe = await client.probe(cfg);
      expect(probe.ok, isTrue);
      expect(probe.sttProvider, 'mlx_whisper');

      // 先关联配置再断开，验证 HTTP 降级路径
      await client.connect(cfg);
      await client.disconnect();

      final ok = await client.sendDecisionResolution(
        const DecisionResolution(
          decisionId: 'dec-http-1',
          outcome: 'denied',
          resolvedFrom: 'mobile_app',
          resolvedAt: 1700000006000,
        ),
      );
      expect(ok, isTrue);
      expect(
        transport.requests.any((r) => r.uri.path == '/v1/decisions/resolve'),
        isTrue,
      );

      final patched = await client.updateVoiceConfig(
        sttProvider: 'mlx_whisper',
        silentSubtitleOnly: true,
      );
      expect(patched, isTrue);
      expect(
        transport.requests.any((r) => r.method == 'PATCH' && r.uri.path == '/v1/voice/config'),
        isTrue,
      );
    });

    test('离线本地语音意图分流严格拦截高危/极高危口述批准，防止绕过确认红线', () {
      const highDecision = PendingDecision(
        decisionId: 'dec-high-voice',
        source: 'Codex',
        kind: DecisionKind.approval,
        riskLevel: DecisionRiskLevel.high,
        title: '推送 main 分支？',
        summary: '高危确认测试',
        createdAt: 1700000000000,
        expiresAt: 1700003600000,
      );

      final blocked = MacBridgeClient.routeVoiceLocally(
        utterance: '同意执行，直接推进',
        pendingDecisions: const [highDecision],
        petName: '糯米',
      );
      expect(blocked.intent, 'decision');
      expect(blocked.action, 'note');
      expect(blocked.blockedByRiskPolicy, isTrue);

      final feed = MacBridgeClient.routeVoiceLocally(
        utterance: '给糯米喂点吃的',
        pendingDecisions: const [highDecision],
        petName: '糯米',
      );
      expect(feed.intent, 'pet');
      expect(feed.action, 'feed');
    });

    test('PetRepository 可持久化并清空 MacBridgeConfig', () async {
      final repo = PetRepository(useMemoryOnly: true);
      expect(await repo.loadMacBridgeConfig(), isNull);

      const saved = MacBridgeConfig(
        baseUrl: 'http://192.168.1.33:18765',
        bearerToken: 'pp_repo_token',
        sttProvider: 'mlx_whisper',
      );
      await repo.saveMacBridgeConfig(saved);
      final loaded = await repo.loadMacBridgeConfig();
      expect(loaded, isNotNull);
      expect(loaded!.baseUrl, 'http://192.168.1.33:18765');
      expect(loaded.sttProvider, 'mlx_whisper');

      await repo.saveMacBridgeConfig(null);
      expect(await repo.loadMacBridgeConfig(), isNull);
    });

    test('rotateBearerToken 正确解析 mac-bridge 真实协议字段 payload.token（回归防断裂）', () async {
      final transport = _FakeBridgeTransport();
      transport.onRequest = (method, uri, body) {
        if (method == 'POST' && uri.path == '/v1/pairing/rotate') {
          return BridgeHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'ok': true,
              'payload': {
                'schemaVersion': 1,
                'bridgeId': 'mac-real',
                'lanUrl': 'http://192.168.1.10:18765',
                'wsPath': '/ws',
                'token': 'pp_real_wire_token_v2',
                'createdAt': 1700000100000,
              },
              'pairingUri':
                  'pocketpet://pair?bridgeId=mac-real&url=http%3A%2F%2F192.168.1.10%3A18765&token=pp_real_wire_token_v2',
            }),
          );
        }
        return const BridgeHttpResponse(statusCode: 200, body: '{"ok":true}');
      };

      final client = MacBridgeClient(transport: transport);
      addTearDown(client.dispose);
      const cfg = MacBridgeConfig(
        baseUrl: 'http://192.168.1.10:18765',
        bearerToken: 'pp_old_token',
      );
      await client.connect(cfg);

      final rotated = await client.rotateBearerToken();
      expect(rotated, isNotNull);
      expect(rotated!.bearerToken, 'pp_real_wire_token_v2');
      expect(rotated.pairingUri, contains('pp_real_wire_token_v2'));
    });

    test('并发调用 connect 时自动关闭过期代次 WebSocket，防止残留双连接', () async {
      final firstCompleter = Completer<BridgeWebSocketSession>();
      final secondCompleter = Completer<BridgeWebSocketSession>();
      final firstSocket = _FakeWebSocketSession();
      final secondSocket = _FakeWebSocketSession();
      var attempt = 0;

      final transport = _FakeBridgeTransport()
        ..onConnectWebSocket = (_) {
          attempt += 1;
          return attempt == 1 ? firstCompleter.future : secondCompleter.future;
        };

      final client = MacBridgeClient(transport: transport);
      addTearDown(client.dispose);
      const cfg = MacBridgeConfig(
        baseUrl: 'http://127.0.0.1:18765',
        bearerToken: 'pp_epoch_test',
      );

      final f1 = client.connect(cfg);
      // 等待 f1 进入 connectWebSocket 握手挂起阶段，再发起重叠的 f2 建连
      await Future<void>.delayed(Duration.zero);
      expect(attempt, 1);
      final f2 = client.connect(cfg);
      await Future<void>.delayed(Duration.zero);
      expect(attempt, 2);

      // 先完成旧握手，再完成新握手，验证旧会话被立即回收且不会泄露孤儿连接
      firstCompleter.complete(firstSocket);
      secondCompleter.complete(secondSocket);
      await Future.wait([f1, f2]);

      expect(firstSocket.closed, isTrue);
      expect(secondSocket.closed, isFalse);
      expect(client.connectionState, MacBridgeConnectionState.connected);
    });
  });
}
