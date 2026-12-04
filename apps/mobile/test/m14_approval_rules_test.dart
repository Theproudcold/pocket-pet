import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/protocol/models.dart';
import 'package:pocket_pet_mobile/screens/decision_inbox_sheet.dart';
import 'package:pocket_pet_mobile/screens/settings/mac_bridge_settings_page.dart';
import 'package:pocket_pet_mobile/screens/settings/settings_widgets.dart';
import 'package:pocket_pet_mobile/services/mac_bridge/approval_rule_guard.dart';
import 'package:pocket_pet_mobile/services/mac_bridge_client.dart';
import 'package:pocket_pet_mobile/services/native_bridge.dart';
import 'package:pocket_pet_mobile/services/notification_models.dart';
import 'package:pocket_pet_mobile/theme/direction_a_theme.dart';

class _FakeWebSocketSession implements BridgeWebSocketSession {
  final StreamController<String> _incoming =
      StreamController<String>.broadcast();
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

class _FakeBridgeTransport implements MacBridgeTransport {
  final List<({String method, Uri uri, Map<String, String>? headers, String? body})>
      requests = [];
  Future<BridgeHttpResponse> Function(
    String method,
    Uri uri,
    Map<String, String>? headers,
    String? body,
  )? onRequest;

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
      return onRequest!(method, uri, headers, body);
    }
    return const BridgeHttpResponse(statusCode: 200, body: '{"ok":true}');
  }

  @override
  Future<BridgeWebSocketSession> connectWebSocket({
    required Uri uri,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    return _FakeWebSocketSession();
  }
}

PendingDecision _makeDecision({
  required String id,
  DecisionKind kind = DecisionKind.approval,
  DecisionRiskLevel riskLevel = DecisionRiskLevel.low,
  String source = 'Claude Code',
  String title = '运行测试',
  String? commandPreview = 'pnpm test --watch',
  List<DecisionOption>? options,
}) {
  final now = DateTime.now().millisecondsSinceEpoch;
  return PendingDecision(
    decisionId: id,
    source: source,
    kind: kind,
    riskLevel: riskLevel,
    title: title,
    summary: '检查当前模块单测与构建状态',
    commandPreview: commandPreview,
    options: options,
    createdAt: now - 5_000,
    expiresAt: now + 300_000,
  );
}

SettingsViewData _makeSettingsData({
  required Future<List<BridgeApprovalRule>?> Function() onFetchRules,
  required Future<BridgeApprovalRuleMutationResult> Function(ApprovalRuleDraft)
      onCreateRule,
  required Future<BridgeApprovalRuleMutationResult> Function(String, bool)
      onToggleRule,
  required Future<BridgeApprovalRuleMutationResult> Function(String)
      onDeleteRule,
}) {
  const cfg = MacBridgeConfig(
    baseUrl: 'http://127.0.0.1:18765',
    bearerToken: 'pp_unit_test_token',
    enabled: true,
  );
  return SettingsViewData(
    snapshot: createInitialSnapshot(1700000000000),
    iosLiveActivityEnabled: false,
    hapticsEnabled: true,
    capabilities: const NativeDeviceCapabilities(
      platform: 'macos',
      hasShizukuInstalled: false,
      providerAuthority: 'local',
      iosLiveActivitySupported: false,
      macBridgeConfigured: true,
    ),
    notificationPreferences: const NotificationPreferences(),
    notificationPermission: NotificationPermissionStatus.granted,
    scheduledNotifications: const [],
    onUpdateNotificationPreferences: (_) {},
    onUpdateCalibration: (_) {},
    onToggleIosLiveActivity: (_) {},
    onToggleHaptics: (_) {},
    onToggleMacBridge: () {},
    onExportRearScreen: (_, {required preferShizuku, slotId}) async =>
        const RearScreenExportResult(
      success: false,
      channel: 'unsupported',
      outputPath: '',
      message: '',
    ),
    isDesktopMode: true,
    macBridgeConfig: cfg,
    macBridgeConnectionState: MacBridgeConnectionState.connected,
    onFetchApprovalRules: onFetchRules,
    onCreateApprovalRule: onCreateRule,
    onToggleApprovalRule: onToggleRule,
    onDeleteApprovalRule: onDeleteRule,
  );
}

void main() {
  group('M14-1 客户端白名单安全守卫', () {
    test('仅放行低/中危安全命令，严禁高危/极高危/多选与壳注入', () {
      expect(
        isDecisionEligibleForWhitelist(
          _makeDecision(id: 'd-low', riskLevel: DecisionRiskLevel.low),
        ),
        isTrue,
      );
      expect(
        isDecisionEligibleForWhitelist(
          _makeDecision(
            id: 'd-med',
            riskLevel: DecisionRiskLevel.medium,
            commandPreview: 'git status --short',
          ),
        ),
        isTrue,
      );
      expect(
        isDecisionEligibleForWhitelist(
          _makeDecision(
            id: 'd-high',
            riskLevel: DecisionRiskLevel.high,
            commandPreview: 'git status',
          ),
        ),
        isFalse,
      );
      expect(
        isDecisionEligibleForWhitelist(
          _makeDecision(
            id: 'd-crit',
            riskLevel: DecisionRiskLevel.critical,
            commandPreview: 'flutter test',
          ),
        ),
        isFalse,
      );
      expect(
        isDecisionEligibleForWhitelist(
          _makeDecision(
            id: 'd-choice',
            kind: DecisionKind.choice,
            commandPreview: 'flutter test',
            options: const [DecisionOption(id: 'a', label: '方案A')],
          ),
        ),
        isFalse,
      );
      expect(
        isDecisionEligibleForWhitelist(
          _makeDecision(
            id: 'd-chain',
            commandPreview: 'pnpm test && rm -rf /tmp/x',
          ),
        ),
        isFalse,
      );
      expect(
        isDecisionEligibleForWhitelist(
          _makeDecision(
            id: 'd-env',
            commandPreview: 'cat .env',
          ),
        ),
        isFalse,
      );
      expect(suggestCommandPrefix('pnpm   test --watch'), 'pnpm test');
      expect(suggestCommandPrefix('pytest -q'), 'pytest');
      expect(
        validateApprovalRuleDraft(
          const ApprovalRuleDraft(
            commandPrefix: 'git push',
            maxRiskLevel: 'medium',
          ),
        ),
        isNotNull,
      );
      expect(
        validateApprovalRuleDraft(
          const ApprovalRuleDraft(
            commandPrefix: 'pnpm test',
            maxRiskLevel: 'high',
          ),
        ),
        isNotNull,
      );
      expect(
        validateApprovalRuleDraft(
          const ApprovalRuleDraft(
            commandPrefix: 'pnpm test',
            maxRiskLevel: 'low',
          ),
        ),
        isNull,
      );
    });
  });

  group('M14-1 MacBridgeClient 审批白名单 CRUD', () {
    test('支持 GET / POST(含400错误透传) / PATCH / DELETE', () async {
      final transport = _FakeBridgeTransport();
      final rules = <Map<String, dynamic>>[
        {
          'id': 'rule-1',
          'label': '放行 pnpm test',
          'enabled': true,
          'maxRiskLevel': 'low',
          'commandPrefix': 'pnpm test',
          'source': 'Claude Code',
          'hitCount': 3,
          'createdAt': 1000,
          'updatedAt': 1000,
        },
      ];

      transport.onRequest = (method, uri, headers, body) async {
        expect(headers?['Authorization'], 'Bearer pp_test_token_14');
        if (method == 'GET' && uri.path == '/v1/state') {
          return const BridgeHttpResponse(
            statusCode: 200,
            body: '{"bridgeId":"mac-14","voiceConfig":{"sttProvider":"cloud"}}',
          );
        }
        if (method == 'GET' && uri.path == '/v1/approval-rules') {
          return BridgeHttpResponse(
            statusCode: 200,
            body: jsonEncode({'rules': rules}),
          );
        }
        if (method == 'POST' && uri.path == '/v1/approval-rules') {
          final parsed = jsonDecode(body!) as Map<String, dynamic>;
          if (parsed['commandPrefix'] == 'sudo ls') {
            return BridgeHttpResponse(
              statusCode: 400,
              body: jsonEncode({
                'error': 'INVALID_APPROVAL_RULE',
                'message': '高危命令禁止写入白名单',
              }),
            );
          }
          final created = {
            'id': 'rule-2',
            'label': parsed['label'] ?? '放行 ${parsed['commandPrefix']}',
            'enabled': true,
            'maxRiskLevel': parsed['maxRiskLevel'] ?? 'medium',
            'commandPrefix': parsed['commandPrefix'],
            'hitCount': 0,
            'createdAt': 2000,
            'updatedAt': 2000,
          };
          rules.insert(0, created);
          return BridgeHttpResponse(
            statusCode: 201,
            body: jsonEncode({'ok': true, 'rule': created, 'rules': rules}),
          );
        }
        if (method == 'PATCH' && uri.path == '/v1/approval-rules/rule-1') {
          rules.last['enabled'] = false;
          return BridgeHttpResponse(
            statusCode: 200,
            body: jsonEncode({'ok': true, 'rule': rules.last, 'rules': rules}),
          );
        }
        if (method == 'DELETE' && uri.path == '/v1/approval-rules/rule-1') {
          rules.removeWhere((r) => r['id'] == 'rule-1');
          return BridgeHttpResponse(
            statusCode: 200,
            body: jsonEncode({'ok': true, 'ruleId': 'rule-1', 'rules': rules}),
          );
        }
        return const BridgeHttpResponse(statusCode: 404, body: '{}');
      };

      final client = MacBridgeClient(transport: transport);
      addTearDown(client.dispose);
      await client.connect(
        const MacBridgeConfig(
          baseUrl: 'http://127.0.0.1:18765',
          bearerToken: 'pp_test_token_14',
          enabled: true,
        ),
      );

      final fetched = await client.fetchApprovalRules();
      expect(fetched, hasLength(1));
      expect(fetched!.first.commandPrefix, 'pnpm test');
      expect(fetched.first.hitCount, 3);

      final rejected = await client.createApprovalRule(
        const ApprovalRuleDraft(commandPrefix: 'sudo ls'),
      );
      expect(rejected.ok, isFalse);
      expect(rejected.message, contains('禁止写入白名单'));

      final created = await client.createApprovalRule(
        const ApprovalRuleDraft(
          commandPrefix: 'git status',
          maxRiskLevel: 'low',
        ),
      );
      expect(created.ok, isTrue);
      expect(created.rule?.id, 'rule-2');
      expect(created.rules, hasLength(2));

      final toggled = await client.updateApprovalRule('rule-1', enabled: false);
      expect(toggled.ok, isTrue);
      expect(
        toggled.rules.firstWhere((r) => r.id == 'rule-1').enabled,
        isFalse,
      );

      final deleted = await client.deleteApprovalRule('rule-1');
      expect(deleted.ok, isTrue);
      expect(deleted.rules, hasLength(1));
    });
  });

  group('M14-1 DecisionInboxSheet 与设置页白名单交互', () {
    testWidgets('DecisionInboxSheet 仅对低/中危安全命令显示「批准并加白」并支持提交',
        (tester) async {
      ApprovalRuleDraft? capturedDraft;
      DecisionResolution? capturedResolution;

      final low = _makeDecision(
        id: 'd-safe-low',
        riskLevel: DecisionRiskLevel.low,
        commandPreview: 'pnpm test --watch',
      );
      final high = _makeDecision(
        id: 'd-high',
        riskLevel: DecisionRiskLevel.high,
        commandPreview: 'git status',
      );
      final chain = _makeDecision(
        id: 'd-chain',
        riskLevel: DecisionRiskLevel.medium,
        commandPreview: 'pnpm test && echo hi',
      );
      final choice = _makeDecision(
        id: 'd-choice',
        kind: DecisionKind.choice,
        riskLevel: DecisionRiskLevel.low,
        commandPreview: 'pnpm test',
        options: const [DecisionOption(id: 'opt-1', label: '继续')],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: DecisionInboxSheet(
              embedded: true,
              pendingDecisions: [low, high, chain, choice],
              history: const [],
              onResolve: (_, _) {},
              onInjectDemo: (_) {},
              onApproveAndWhitelist: (decision, resolution, draft) async {
                capturedDraft = draft;
                capturedResolution = resolution;
                return const BridgeApprovalRuleMutationResult(
                  ok: true,
                  message: 'ok',
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('decision_whitelist_d-safe-low')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('decision_whitelist_d-high')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('decision_whitelist_d-chain')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('decision_whitelist_d-choice')),
        findsNothing,
      );

      await tester.tap(
        find.byKey(const ValueKey('decision_whitelist_d-safe-low')),
      );
      await tester.pumpAndSettle();

      expect(find.text('批准并加为免打扰规则'), findsOneWidget);
      final cmdField = tester.widget<TextField>(
        find.byKey(const ValueKey('approval_rule_command_input')),
      );
      expect(cmdField.controller?.text, 'pnpm test');

      await tester.tap(find.byKey(const ValueKey('approval_rule_submit_btn')));
      await tester.pumpAndSettle();

      expect(capturedDraft?.commandPrefix, 'pnpm test');
      expect(capturedDraft?.maxRiskLevel, 'low');
      expect(capturedResolution?.decisionId, 'd-safe-low');
      expect(capturedResolution?.outcome, 'approved');
    });

    testWidgets('MacBridgeSettingsPage 展示白名单规则卡片并支持新增、开关与删除',
        (tester) async {
      final currentRules = <BridgeApprovalRule>[
        const BridgeApprovalRule(
          id: 'r1',
          label: '放行 pnpm test',
          enabled: true,
          maxRiskLevel: 'low',
          commandPrefix: 'pnpm test',
          source: 'Claude Code',
          hitCount: 5,
        ),
      ];

      final notifier = ValueNotifier<SettingsViewData>(
        _makeSettingsData(
          onFetchRules: () async => List<BridgeApprovalRule>.from(currentRules),
          onCreateRule: (draft) async {
            final created = BridgeApprovalRule(
              id: 'r2',
              label: draft.label ?? '放行 ${draft.commandPrefix}',
              enabled: true,
              maxRiskLevel: draft.maxRiskLevel,
              commandPrefix: draft.commandPrefix.trim(),
              source: draft.source,
            );
            currentRules.insert(0, created);
            return BridgeApprovalRuleMutationResult(
              ok: true,
              message: '已添加',
              rule: created,
              rules: List<BridgeApprovalRule>.from(currentRules),
            );
          },
          onToggleRule: (id, enabled) async {
            for (var i = 0; i < currentRules.length; i++) {
              if (currentRules[i].id == id) {
                currentRules[i] = currentRules[i].copyWith(enabled: enabled);
              }
            }
            return BridgeApprovalRuleMutationResult(
              ok: true,
              message: '已更新',
              rules: List<BridgeApprovalRule>.from(currentRules),
            );
          },
          onDeleteRule: (id) async {
            currentRules.removeWhere((r) => r.id == id);
            return BridgeApprovalRuleMutationResult(
              ok: true,
              message: '已删除',
              rules: List<BridgeApprovalRule>.from(currentRules),
            );
          },
        ),
      );
      addTearDown(notifier.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: MacBridgeSettingsPage(dataListenable: notifier),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final rulesCard = find.byKey(
        const ValueKey('mac_bridge_approval_rules_card'),
      );
      await tester.scrollUntilVisible(rulesCard, 250);
      await tester.pumpAndSettle();

      expect(rulesCard, findsOneWidget);
      expect(find.text('pnpm test'), findsOneWidget);
      expect(find.text('来源 Claude Code · 已免打扰 5 次'), findsOneWidget);

      // 切换启停开关
      await tester.tap(find.byKey(const ValueKey('approval_rule_toggle_r1')));
      await tester.pumpAndSettle();
      expect(currentRules.first.enabled, isFalse);

      // 新增规则
      await tester.tap(find.byKey(const ValueKey('approval_rules_add_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('approval_rule_command_input')),
        'git status',
      );
      await tester.tap(find.byKey(const ValueKey('approval_rule_risk_low')));
      await tester.tap(find.byKey(const ValueKey('approval_rule_submit_btn')));
      await tester.pumpAndSettle();

      expect(find.text('git status'), findsOneWidget);
      expect(currentRules.length, 2);

      // 删除 r1
      await tester.tap(find.byKey(const ValueKey('approval_rule_delete_r1')));
      await tester.pumpAndSettle();
      expect(currentRules.length, 1);
      expect(find.text('pnpm test'), findsNothing);
    });
  });
}
