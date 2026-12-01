import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/screens/growth_archive_sheet.dart';
import 'package:pocket_pet_mobile/services/mac_bridge_client.dart';

class _FakeWsSession implements BridgeWebSocketSession {
  final StreamController<String> _incoming = StreamController<String>.broadcast();
  final Completer<void> _done = Completer<void>();

  @override
  Stream<String> get messages => _incoming.stream;

  @override
  Future<void> get done => _done.future;

  @override
  void send(String data) {}

  @override
  Future<void> close() async {
    if (!_done.isCompleted) {
      _done.complete();
    }
    await _incoming.close();
  }
}

class _RecapFakeTransport implements MacBridgeTransport {
  final List<({String method, Uri uri, Map<String, String>? headers, String? body})>
      requests = [];
  BridgeHttpResponse Function(String method, Uri uri)? onRequest;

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
      return onRequest!(method, uri);
    }
    return const BridgeHttpResponse(statusCode: 200, body: '{}');
  }

  @override
  Future<BridgeWebSocketSession> connectWebSocket({
    required Uri uri,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 6),
  }) async =>
      _FakeWsSession();
}

void main() {
  group('M13 · MacBridgeClient 伴工复盘拉取与成长档案展示', () {
    test('MacBridgeClient.fetchCompanionSummary 正确携带 Bearer Token 并解析跨 Agent 复盘',
        () async {
      final transport = _RecapFakeTransport();
      transport.onRequest = (method, uri) {
        if (uri.path == '/v1/companion/summary') {
          return BridgeHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'generatedAt': 1760000000000,
              'todayDate': '2026-12-01',
              'today': {
                'activeMinutes': 24,
                'activeSeconds': 1440,
                'completedSessions': 4,
                'manualDecisions': 2,
                'autoApprovedDecisions': 5,
                'earnedCoins': 85,
                'byAgent': [
                  {
                    'source': 'Claude Code',
                    'activeSeconds': 1020,
                    'completedSessions': 3,
                    'manualDecisions': 1,
                    'autoApprovedDecisions': 5,
                    'earnedCoins': 60,
                  },
                ],
              },
              'last7Days': {
                'activeMinutes': 95,
                'activeSeconds': 5700,
                'completedSessions': 12,
                'manualDecisions': 6,
                'autoApprovedDecisions': 14,
                'earnedCoins': 240,
                'byAgent': [
                  {
                    'source': 'Claude Code',
                    'activeSeconds': 4200,
                    'completedSessions': 9,
                    'manualDecisions': 4,
                    'autoApprovedDecisions': 14,
                    'earnedCoins': 180,
                  },
                  {
                    'source': 'Codex',
                    'activeSeconds': 1500,
                    'completedSessions': 3,
                    'manualDecisions': 2,
                    'autoApprovedDecisions': 0,
                    'earnedCoins': 60,
                  },
                ],
              },
              'recentTimeline': [
                {
                  'id': 'cmp_1',
                  'timestamp': 1760000000000,
                  'kind': 'decision_auto_approved',
                  'source': 'Claude Code',
                  'title': '允许执行 Bash？',
                },
                {
                  'id': 'cmp_2',
                  'timestamp': 1759999000000,
                  'kind': 'session_completed',
                  'source': 'Codex',
                  'title': '完成单测重构',
                  'durationSeconds': 900,
                },
              ],
            }),
          );
        }
        return const BridgeHttpResponse(statusCode: 200, body: '{}');
      };

      final client = MacBridgeClient(transport: transport);
      addTearDown(client.dispose);

      // 未配置前安全返回 null
      expect(await client.fetchCompanionSummary(), isNull);

      await client.connect(
        const MacBridgeConfig(
          baseUrl: 'http://192.168.1.10:18765',
          bearerToken: 'test-token-m13',
        ),
      );

      final summary = await client.fetchCompanionSummary();
      expect(summary, isNotNull);
      expect(summary!.hasActivity, isTrue);
      expect(summary.today.formattedDuration, '24m');
      expect(summary.last7Days.manualDecisions, 6);
      expect(summary.last7Days.autoApprovedDecisions, 14);
      expect(summary.last7Days.byAgent.length, 2);
      expect(summary.recentTimeline.length, 2);

      final summaryReq = transport.requests
          .where((r) => r.uri.path == '/v1/companion/summary')
          .single;
      expect(
        summaryReq.headers?['Authorization'],
        'Bearer test-token-m13',
      );

      // 非 200 时安全降级为 null
      transport.onRequest =
          (_, _) => const BridgeHttpResponse(statusCode: 500, body: '');
      expect(await client.fetchCompanionSummary(), isNull);
    });

    testWidgets('GrowthArchiveSheet 在有伴工复盘数据时渲染卡片，为空时不占用空间',
        (tester) async {
      final snap = createInitialSnapshot(1700000000000);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GrowthArchiveSheet(
              snapshot: snap,
              companionSummary: null,
              onEquipAccessories: (_, _, _) {},
              onSwitchEvolutionPath: (_) {},
              onReplayCeremony: () {},
            ),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('growth_companion_recap_card')),
        findsNothing,
      );

      final summary = CompanionSummary(
        generatedAt: 1760000000000,
        todayDate: '2026-12-01',
        today: const CompanionPeriodStats(
          activeMinutes: 15,
          activeSeconds: 900,
          completedSessions: 2,
          manualDecisions: 1,
          autoApprovedDecisions: 3,
          earnedCoins: 40,
          byAgent: [
            CompanionAgentMetrics(
              source: 'Claude Code',
              activeSeconds: 900,
              completedSessions: 2,
              manualDecisions: 1,
              autoApprovedDecisions: 3,
              earnedCoins: 40,
            ),
          ],
        ),
        last7Days: const CompanionPeriodStats(
          activeMinutes: 45,
          activeSeconds: 2700,
          completedSessions: 5,
          manualDecisions: 4,
          autoApprovedDecisions: 7,
          earnedCoins: 110,
          byAgent: [
            CompanionAgentMetrics(
              source: 'Claude Code',
              activeSeconds: 1800,
              completedSessions: 3,
              manualDecisions: 2,
              autoApprovedDecisions: 7,
              earnedCoins: 70,
            ),
            CompanionAgentMetrics(
              source: 'Codex',
              activeSeconds: 900,
              completedSessions: 2,
              manualDecisions: 2,
              autoApprovedDecisions: 0,
              earnedCoins: 40,
            ),
          ],
        ),
        recentTimeline: const [
          CompanionTimelineEntry(
            id: 'cmp_a',
            timestamp: 1760000000000,
            kind: 'decision_auto_approved',
            source: 'Claude Code',
            title: '允许执行 pnpm test？',
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GrowthArchiveSheet(
              snapshot: snap,
              companionSummary: summary,
              onEquipAccessories: (_, _, _) {},
              onSwitchEvolutionPath: (_) {},
              onReplayCeremony: () {},
            ),
          ),
        ),
      );

      expect(
        find.byKey(const ValueKey('growth_companion_recap_card')),
        findsOneWidget,
      );
      expect(find.text('伴工复盘'), findsOneWidget);
      expect(find.textContaining('今日 15m'), findsOneWidget);
      expect(find.text('Claude Code · 30m'), findsOneWidget);
      expect(find.text('允许执行 pnpm test？'), findsOneWidget);
    });
  });
}
