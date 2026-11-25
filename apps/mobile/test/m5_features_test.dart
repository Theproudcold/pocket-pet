import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/protocol/models.dart';
import 'package:pocket_pet_mobile/screens/decision_inbox_sheet.dart';
import 'package:pocket_pet_mobile/screens/growth_archive_sheet.dart';
import 'package:pocket_pet_mobile/screens/shop_sheet.dart';
import 'package:pocket_pet_mobile/services/mac_bridge_client.dart';
import 'package:pocket_pet_mobile/services/voice_timeline.dart';
import 'package:pocket_pet_mobile/storage/pet_backup_codec.dart';
import 'package:pocket_pet_mobile/storage/pet_repository.dart';
import 'package:pocket_pet_mobile/theme/direction_a_theme.dart';
import 'package:pocket_pet_mobile/widgets/pet_3d_body_layer.dart';
import 'package:pocket_pet_mobile/widgets/pet_rive_contract.dart';
import 'package:pocket_pet_mobile/widgets/pet_stage_view.dart';
import 'package:pocket_pet_mobile/widgets/pet_status_detail_sheet.dart';
import 'package:pocket_pet_mobile/widgets/pet_studio_preview_sheet.dart';
import 'package:pocket_pet_mobile/widgets/voice_overlay_sheet.dart';

class _HistoryFakeTransport implements MacBridgeTransport {
  @override
  Future<BridgeHttpResponse> request({
    required String method,
    required Uri uri,
    Map<String, String>? headers,
    String? body,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    if (uri.path == '/v1/decisions/history') {
      return BridgeHttpResponse(
        statusCode: 200,
        body: jsonEncode({
          'resolutions': [
            {
              'decision': {
                'decisionId': 'dec-remote-1',
                'source': 'Claude Code',
                'kind': 'approval',
                'riskLevel': 'medium',
                'title': '合入备份模块',
                'summary': '已通过双端验证',
                'createdAt': 1700000000000,
                'expiresAt': 1700003600000,
              },
              'resolution': {
                'decisionId': 'dec-remote-1',
                'outcome': 'approved',
                'voiceNote': '先合入 main',
                'resolvedFrom': 'rearscreen',
                'resolvedAt': 1700000100000,
              },
            },
          ],
          'activeAgents': [
            {
              'agentId': 'claude-1',
              'source': 'Claude Code',
              'state': 'working',
              'taskSummary': '构建 M5 单元测试',
              'startedAt': 1700000000000,
              'updatedAt': 1700000120000,
            },
          ],
        }),
      );
    }
    return const BridgeHttpResponse(statusCode: 200, body: '{}');
  }

  @override
  Future<BridgeWebSocketSession> connectWebSocket({
    required Uri uri,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 6),
  }) {
    throw UnimplementedError();
  }
}

void main() {
  group('M5 存档备份主权与语音时间轴单元验证', () {
    test('PetBackupCodec 编码不包含凭据、解码严格校验且钳位异常数值', () {
      const now = 1700000000000;
      final base = createInitialSnapshot(now);
      final custom = base.copyWith(
        pet: base.pet.copyWith(
          name: '釉丸',
          level: 12,
          coins: 320,
          maxTapCombo: 36,
          growthTraits: const PetGrowthTraits(
            careCount: 8,
            workCount: 5,
            idleHours: 14,
          ),
        ),
      );
      final history = [
        DecisionHistoryEntry(
          decision: const PendingDecision(
            decisionId: 'dec-b1',
            source: 'Codex',
            kind: DecisionKind.approval,
            riskLevel: DecisionRiskLevel.low,
            title: '运行完整验证',
            summary: '确认 pnpm verify 全绿',
            createdAt: now,
            expiresAt: now + 60000,
          ),
          outcome: 'approved',
          resolvedAt: now + 5000,
          resolvedFrom: 'rearscreen',
          voiceNote: '直接推进',
        ),
      ];
      final timeline = [
        const VoiceTimelineEntry(
          id: 'v-1',
          route: 'phone_mic',
          transcript: '给釉丸喂点吃的',
          replyText: '好的，准备热饭。',
          intent: 'pet',
          action: 'feed',
          timestampMs: now + 1000,
        ),
      ];

      final encoded = PetBackupCodec.encode(
        snapshot: custom,
        history: history,
        voiceTimeline: timeline,
        exportedAtMs: now + 2000,
      );
      expect(encoded.contains('bearerToken'), isFalse);

      final decoded = PetBackupCodec.decode(encoded, settleAtMs: now + 2000);
      expect(decoded.snapshot.pet.name, '釉丸');
      expect(decoded.snapshot.pet.level, 12);
      expect(decoded.snapshot.pet.maxTapCombo, 36);
      expect(decoded.history, hasLength(1));
      expect(decoded.history.first.resolvedFrom, 'rearscreen');
      expect(decoded.history.first.voiceNote, '直接推进');
      expect(decoded.voiceTimeline, hasLength(1));
      expect(decoded.voiceTimeline.first.route, 'phone_mic');

      // 篡改数值越界时自动钳位，确保健康度不低于 15 虚弱保护底线
      final tamperedMap = jsonDecode(encoded) as Map<String, dynamic>;
      final stats = (tamperedMap['snapshot'] as Map<String, dynamic>)['stats']
          as Map<String, dynamic>;
      stats['health'] = 0;
      stats['hunger'] = 999;
      final restored = PetBackupCodec.decode(jsonEncode(tamperedMap));
      expect(restored.snapshot.stats.health, greaterThanOrEqualTo(15));
      expect(restored.snapshot.stats.hunger, 100);

      // 非法格式拒绝恢复
      expect(
        () => PetBackupCodec.decode('{"format":"unknown"}'),
        throwsFormatException,
      );
      expect(
        () => PetBackupCodec.decode('not json'),
        throwsFormatException,
      );
    });

    test('VoiceTimelineEntry 支持持久化与 30 条上限裁剪', () async {
      var list = <VoiceTimelineEntry>[];
      for (var i = 0; i < 35; i++) {
        list = appendVoiceTimelineEntry(
          list,
          VoiceTimelineEntry(
            id: 'v-$i',
            route: i.isEven ? 'mac_mic' : 'phone_mic',
            transcript: '指令 $i',
            replyText: '回复 $i',
            intent: 'pet',
            action: 'chat',
            timestampMs: 1700000000000 + i * 1000,
          ),
        );
      }
      expect(list, hasLength(kMaxVoiceTimelineEntries));
      expect(list.first.id, 'v-34');

      final repo = PetRepository(useMemoryOnly: true);
      await repo.saveVoiceTimeline(list);
      final loaded = await repo.loadVoiceTimeline();
      expect(loaded, hasLength(kMaxVoiceTimelineEntries));
      expect(loaded.first.transcript, '指令 34');
    });

    test('MacBridgeClient.fetchDecisionHistory 正确解析远端归档与活跃 Agent', () async {
      final client = MacBridgeClient(transport: _HistoryFakeTransport());
      addTearDown(client.dispose);

      // 挂载配置后拉取历史（即使 WS 未建链也可通过 HTTP 拉取）
      const cfg = MacBridgeConfig(
        baseUrl: 'http://127.0.0.1:18765',
        bearerToken: 'pp_test_m5',
      );
      await client.connect(cfg).catchError((_) {});
      final data = await client.fetchDecisionHistory(limit: 10);
      expect(data, isNotNull);
      expect(data!.resolutions, hasLength(1));
      expect(data.resolutions.first.resolution.resolvedFrom, 'rearscreen');
      expect(data.resolutions.first.resolution.voiceNote, '先合入 main');
      expect(data.activeAgents, hasLength(1));
      expect(data.activeAgents.first.source, 'Claude Code');
    });
  });

  group('M5 主屏交互组件与极限窄屏防溢出验证', () {
    testWidgets('DecisionInboxSheet 展示活跃 Agent 透视并支持附注拍板与来源归档展示', (
      tester,
    ) async {
      DecisionResolution? capturedResolution;
      const decision = PendingDecision(
        decisionId: 'dec-note-1',
        source: 'Codex',
        kind: DecisionKind.approval,
        riskLevel: DecisionRiskLevel.low,
        title: '提交 M5 变更？',
        summary: '验证附注回传与多 Agent 展示',
        createdAt: 1700000000000,
        expiresAt: 1700003600000,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: DecisionInboxSheet(
              embedded: true,
              pendingDecisions: const [decision],
              activeAgents: const [
                ActiveAgentInfo(
                  agentId: 'a1',
                  source: 'Claude Code',
                  state: 'working',
                  taskSummary: '审查背屏协议',
                  startedAt: 1700000000000,
                  updatedAt: 1700000060000,
                ),
                ActiveAgentInfo(
                  agentId: 'a2',
                  source: 'Codex',
                  state: 'working',
                  taskSummary: '跑通端到端单测',
                  startedAt: 1700000000000,
                  updatedAt: 1700000060000,
                ),
              ],
              history: const [
                DecisionHistoryEntry(
                  decision: decision,
                  outcome: 'approved',
                  resolvedAt: 1700000090000,
                  resolvedFrom: 'rearscreen',
                  voiceNote: '背屏已核对',
                ),
              ],
              onResolve: (_, res) => capturedResolution = res,
              onInjectDemo: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const ValueKey('inbox_active_agents_card')), findsOneWidget);
      expect(find.textContaining('正在伴工的 Agent (2)'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('decision_note_toggle_dec-note-1')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('decision_note_input_dec-note-1')),
        '先跳过发布脚本',
      );
      await tester.tap(find.text('确认执行'));
      await tester.pump();

      expect(capturedResolution, isNotNull);
      expect(capturedResolution!.outcome, 'approved');
      expect(capturedResolution!.voiceNote, '先跳过发布脚本');

      // 切换已归档 Tab 验证设备来源与附注展示
      await tester.tap(find.textContaining('已归档'));
      await tester.pump();
      expect(find.textContaining('小米背屏'), findsOneWidget);
      expect(find.textContaining('附注：背屏已核对'), findsOneWidget);
    });

    testWidgets('VoiceOverlaySheet 支持本机麦说话并实时写入历史语音时间轴（360dp 窄屏零溢出）', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var cleared = false;
      final snapshot = createInitialSnapshot(1700000000000);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(360, 740),
              textScaler: TextScaler.linear(1.25),
            ),
            child: Scaffold(
              body: VoiceOverlaySheet(
                snapshot: snapshot,
                onSimulatedCommand: (_, _) {},
                onToggleSilentMode: (_) {},
                onCapturePhoneVoice: () async => (
                  outcome: const VoiceIntentOutcome(
                    intent: 'pet',
                    action: 'feed',
                    replyText: '好的，这就给糯米准备热饭。',
                    transcript: '给糯米喂点吃的',
                  ),
                  message: null,
                ),
                onClearTimeline: () => cleared = true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const ValueKey('voice_capture_phone_mic')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('voice_capture_phone_mic')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byKey(const ValueKey('voice_timeline_list')), findsOneWidget);
      expect(find.textContaining('本机麦 · 口头喂食'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('voice_timeline_list')),
          matching: find.text('「给糯米喂点吃的」'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('voice_timeline_clear')));
      await tester.pump();
      expect(cleared, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('GrowthArchiveSheet 陪伴与伴工总览卡在 360dp / 1.25x 大字号下零溢出', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final snap = createInitialSnapshot(1700000000000);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(360, 740),
              textScaler: TextScaler.linear(1.25),
            ),
            child: Scaffold(
              body: GrowthArchiveSheet(
                snapshot: snap,
                onEquipAccessories: (_, _, _) {},
                onSwitchEvolutionPath: (_) {},
                onReplayCeremony: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const ValueKey('growth_companion_summary')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('M6 离线语音规则跨端对齐与桥接运行态诊断', () {
    test('routeVoiceLocally 与 mac-bridge 对齐：支持学习、出游与按序号/名称匹配多选方案', () {
      const choiceDecision = PendingDecision(
        decisionId: 'dec-choice-m6',
        source: 'T3 Code',
        kind: DecisionKind.choice,
        riskLevel: DecisionRiskLevel.medium,
        title: '选择缓存策略',
        summary: '3 选 1 方案',
        options: [
          DecisionOption(id: 'opt-1', label: '短 TTL 5 分钟', recommended: true),
          DecisionOption(id: 'opt-2', label: '写操作清缓存'),
          DecisionOption(id: 'opt-3', label: '暂不加缓存'),
        ],
        createdAt: 1700000000000,
        expiresAt: 1700003600000,
      );

      final pickSecond = MacBridgeClient.routeVoiceLocally(
        utterance: '选第二个方案',
        pendingDecisions: const [choiceDecision],
        petName: '糯米',
      );
      expect(pickSecond.intent, 'decision');
      expect(pickSecond.action, 'select');
      expect(pickSecond.optionId, 'opt-2');

      final pickByLabel = MacBridgeClient.routeVoiceLocally(
        utterance: '我想要暂不加缓存',
        pendingDecisions: const [choiceDecision],
        petName: '糯米',
      );
      expect(pickByLabel.optionId, 'opt-3');

      final study = MacBridgeClient.routeVoiceLocally(
        utterance: '安排糯米去学习看书',
        pendingDecisions: const [choiceDecision],
        petName: '糯米',
      );
      expect(study.intent, 'pet');
      expect(study.action, 'study');

      final travel = MacBridgeClient.routeVoiceLocally(
        utterance: '带糯米出门旅行',
        pendingDecisions: const [choiceDecision],
        petName: '糯米',
      );
      expect(travel.intent, 'pet');
      expect(travel.action, 'travel');
    });

    test('MacBridgeClient.fetchDiagnostics 正确解析桥接运行态诊断', () async {
      final client = MacBridgeClient(transport: _DiagnosticsFakeTransport());
      addTearDown(client.dispose);

      const cfg = MacBridgeConfig(
        baseUrl: 'http://127.0.0.1:18765',
        bearerToken: 'pp_diag_test',
      );
      await client.connect(cfg).catchError((_) {});
      final diag = await client.fetchDiagnostics();
      expect(diag, isNotNull);
      expect(diag!.bridgeId, 'mac-m6');
      expect(diag.connectedClients, 2);
      expect(diag.recorderBackend, 'sox_rec');
      expect(diag.canCaptureMacMic, isTrue);
      expect(diag.llmConfigured, isTrue);
    });

    test('PetRivAssetManifest 默认未导入时优雅降级，且 PetRiveInputs 严格映射全部契约字段', () {
      const empty = PetRivAssetManifest.empty;
      expect(empty.hasRivAsset, isFalse);
      expect(empty.statusLabel, contains('待导入 pet.riv'));

      final ready = PetRivAssetManifest.fromJson({
        'hasRivAsset': true,
        'assetPath': 'assets/rive/pet.riv',
        'artboard': 'PetStage',
        'stateMachine': 'PetStateMachine',
        'sizeBytes': 153600,
        'sha256': 'abcd1234',
        'detectedCoreSymbols': ['PetStage', 'PetStateMachine', 'mood'],
      });
      expect(ready.hasRivAsset, isTrue);
      expect(ready.statusLabel, contains('150.0 KB'));

      final snap = createInitialSnapshot(1700000000000);
      final inputs = PetRiveInputs.fromSnapshot(
        snap,
        isDarkCanvas: true,
        isAod: false,
        lookX: 120,
        lookY: -150,
      );
      final map = inputs.toInputMap();
      expect(map['isDarkCanvas'], isTrue);
      expect(map['isAod'], isFalse);
      expect(map['lookX'], 100.0);
      expect(map['lookY'], -100.0);
      expect(map.containsKey('evolutionPath'), isTrue);
      expect(map.containsKey('accHead'), isTrue);
    });

    test('Pet3dBodySpec 7 态资产映射完整且磁盘 PNG 全部存在', () {
      final specs = [
        Pet3dBodySpec.of(stage: PetStage.egg),
        Pet3dBodySpec.of(stage: PetStage.baby),
        Pet3dBodySpec.of(stage: PetStage.teen),
        Pet3dBodySpec.of(stage: PetStage.adult, evolutionPath: 0),
        Pet3dBodySpec.of(stage: PetStage.adult, evolutionPath: 1),
        Pet3dBodySpec.of(stage: PetStage.adult, evolutionPath: 2),
        Pet3dBodySpec.of(stage: PetStage.adult, evolutionPath: 3),
      ];
      final assets = specs.map((s) => s.asset).toSet();
      expect(assets.length, 7);
      expect(assets, containsAll(Pet3dBodySpec.allAssetPaths));

      for (final relPath in Pet3dBodySpec.allAssetPaths) {
        final file = File(relPath);
        expect(file.existsSync(), isTrue, reason: '缺失 3D 陶瓷主体资产: $relPath');
        final bytes = file.readAsBytesSync();
        // PNG 魔数 \x89PNG
        expect(bytes.length, greaterThan(1024));
        expect(bytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
      }
    });

    testWidgets('PetStageView 在瓷白主屏与纯黑画布下正确挂载 3D 陶瓷主体、动态五官与配饰', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: const Scaffold(
            body: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                PetStageView(
                  expression: PetMoodExpression.working,
                  stage: PetStage.adult,
                  evolutionPath: 1,
                  ascensionTier: 2,
                  accessories: PetAccessories(head: 1, face: 1, neck: 0),
                  isDarkCanvas: false,
                  size: 220,
                ),
                PetStageView(
                  expression: PetMoodExpression.sick,
                  stage: PetStage.adult,
                  evolutionPath: 2,
                  accessories: PetAccessories(neck: 1),
                  isDarkCanvas: true,
                  size: 180,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        find.byKey(const ValueKey('pet_3d_body_assets/pet/body_adult_ink.png')),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey('pet_3d_body_assets/pet/body_adult_kintsugi.png'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('M7 3D 试妆工坊可切换 7 态、暗画布与遵守 2 件配饰红线且不污染原档案', (
      tester,
    ) async {
      final snap = createInitialSnapshot(1700000000000);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: PetStudioPreviewSheet(
              initialPet: snap.pet,
              initialExpression: snap.expression,
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('studio_form_adult_1')));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('pet_3d_body_assets/pet/body_adult_ink.png')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('studio_toggle_dark_canvas')));
      await tester.pump();
      expect(find.textContaining('纯黑背屏光照'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const ValueKey('studio_acc_head_1')),
      );
      await tester.tap(find.byKey(const ValueKey('studio_acc_head_1')));
      await tester.tap(find.byKey(const ValueKey('studio_acc_face_1')));
      await tester.tap(find.byKey(const ValueKey('studio_acc_neck_1')));
      await tester.pump();
      // 最多同时佩戴 2 件
      expect(find.text('已搭 2/2'), findsOneWidget);
      expect(snap.pet.accessories.equippedCount, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('M7 商场外出日程展示剩余倒计时与进度条，信箱历史支持按结果筛选与快捷附注', (
      tester,
    ) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final activeSnap = createInitialSnapshot(now).copyWith(
        activity: PetActivity(
          type: PetActivityType.working,
          label: '咖啡馆安静打工中',
          startedAt: now - 30 * 60 * 1000,
          endsAt: now + 90 * 60 * 1000,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: ShopSheet(
              embedded: true,
              snapshot: activeSnap,
              onAction: (_) {},
              onBuyItem: (_, _) {},
              onFastForwardHours: (_) {},
              onOpenGrowthArchive: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const ValueKey('shop_schedule_countdown')), findsOneWidget);
      expect(find.byKey(const ValueKey('shop_schedule_progress')), findsOneWidget);
      expect(find.textContaining('预计 +80 金币'), findsOneWidget);

      // 校验信箱归档筛选胶囊与快捷附注
      final d1 = PendingDecision(
        decisionId: 'dec-hist-1',
        source: 'Claude Code',
        kind: DecisionKind.approval,
        riskLevel: DecisionRiskLevel.low,
        title: '执行单测',
        summary: '运行测试',
        createdAt: now,
        expiresAt: now + 60000,
      );
      final d2 = PendingDecision(
        decisionId: 'dec-hist-2',
        source: 'Codex',
        kind: DecisionKind.approval,
        riskLevel: DecisionRiskLevel.high,
        title: '清理旧分支',
        summary: '删除分支',
        createdAt: now,
        expiresAt: now + 60000,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: DecisionInboxSheet(
              embedded: true,
              pendingDecisions: [d1],
              history: [
                DecisionHistoryEntry(
                  decision: d1,
                  outcome: 'approved',
                  resolvedAt: now,
                ),
                DecisionHistoryEntry(
                  decision: d2,
                  outcome: 'denied',
                  resolvedAt: now,
                ),
              ],
              onResolve: (_, _) {},
              onInjectDemo: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

      // 展开附注并点击快捷附注芯片
      await tester.tap(find.byKey(const ValueKey('decision_note_toggle_dec-hist-1')));
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('decision_quick_note_dec-hist-1_先跑测试再合入')),
      );
      await tester.pump();
      expect(find.text('先跑测试再合入'), findsAtLeastNWidgets(1));

      // 切至已归档并按「已拒绝」筛选
      await tester.tap(find.text('已归档 (2)'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('inbox_history_filter_denied')));
      await tester.pump();
      expect(find.text('清理旧分支'), findsOneWidget);
      expect(find.text('执行单测'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    test('M9 MacBridgeClient 支持静默撤单 (DELETE) 与远程密钥轮换 (POST /v1/pairing/rotate)', () async {
      final transport = _DiagnosticsFakeTransport();
      final client = MacBridgeClient(transport: transport);
      addTearDown(client.dispose);

      const cfg = MacBridgeConfig(
        baseUrl: 'http://127.0.0.1:18765',
        bearerToken: 'pp_old_token',
      );
      await client.connect(cfg).catchError((_) {});

      final dismissed = await client.dismissDecision('dec-stale-1');
      expect(dismissed, isTrue);
      expect(transport.lastMethod, 'DELETE');
      expect(transport.lastPath, '/v1/decisions/dec-stale-1');

      final rotated = await client.rotateBearerToken();
      expect(rotated, isNotNull);
      expect(rotated!.bearerToken, 'pp_rotated_m9_token');
      expect(rotated.pairingUri, contains('pp_rotated_m9_token'));
    });

    testWidgets('M9 决策卡片展示过期倒计时与忽略按钮，客厅状态微抽屉展示窑变倾向与日程', (tester) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      PendingDecision? dismissed;
      final d = PendingDecision(
        decisionId: 'dec-m9-1',
        source: 'T3 Code',
        kind: DecisionKind.approval,
        riskLevel: DecisionRiskLevel.medium,
        title: '提交前格式化',
        summary: '运行代码格式化检查',
        createdAt: now,
        expiresAt: now + 15 * 60 * 1000,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: DecisionInboxSheet(
              embedded: true,
              pendingDecisions: [d],
              history: const [],
              onResolve: (_, _) {},
              onDismiss: (item) => dismissed = item,
              onInjectDemo: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const ValueKey('decision_expiry_dec-m9-1')), findsOneWidget);
      expect(find.textContaining('剩余'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('decision_dismiss_dec-m9-1')));
      await tester.pump();
      expect(dismissed?.decisionId, 'dec-m9-1');

      // 校验客厅状态与成长倾向微抽屉
      final snap = createInitialSnapshot(now);
      final tendencySnap = snap.copyWith(
        pet: snap.pet.copyWith(
          growthTraits: const PetGrowthTraits(careCount: 2, workCount: 8, idleHours: 4),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: PetStatusDetailSheet(
              snapshot: tendencySnap,
              onRecallActivity: () {},
              onOpenShop: () {},
              onOpenGrowthArchive: () {},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('status_sheet_tendency_card')), findsOneWidget);
      expect(find.textContaining('墨窑守夜枭雀'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

class _DiagnosticsFakeTransport implements MacBridgeTransport {
  String? lastMethod;
  String? lastPath;

  @override
  Future<BridgeHttpResponse> request({
    required String method,
    required Uri uri,
    Map<String, String>? headers,
    String? body,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    lastMethod = method;
    lastPath = uri.path;
    if (method == 'DELETE' && uri.path.startsWith('/v1/decisions/')) {
      return BridgeHttpResponse(
        statusCode: 200,
        body: jsonEncode({'ok': true, 'dismissed': true}),
      );
    }
    if (method == 'POST' && uri.path == '/v1/pairing/rotate') {
      return BridgeHttpResponse(
        statusCode: 200,
        body: jsonEncode({
          'ok': true,
          'pairingUri': 'pocketpet://pair?token=pp_rotated_m9_token',
          'payload': {'bearerToken': 'pp_rotated_m9_token'},
        }),
      );
    }
    if (uri.path == '/v1/diagnostics') {
      return BridgeHttpResponse(
        statusCode: 200,
        body: jsonEncode({
          'bridgeId': 'mac-m6',
          'uptimeSec': 128,
          'connectedClients': 2,
          'activeAgentCount': 1,
          'pendingDecisionCount': 1,
          'recentResolutionCount': 4,
          'recorderBackend': 'sox_rec',
          'canCaptureMacMic': true,
          'sttProvider': 'mlx_whisper',
          'silentSubtitleOnly': true,
          'llmConfigured': true,
          'cloudSttConfigured': false,
          'mlxWhisperAvailable': true,
        }),
      );
    }
    return const BridgeHttpResponse(statusCode: 200, body: '{}');
  }

  @override
  Future<BridgeWebSocketSession> connectWebSocket({
    required Uri uri,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 6),
  }) {
    throw UnimplementedError();
  }
}
