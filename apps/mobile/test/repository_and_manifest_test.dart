import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/protocol/models.dart';
import 'package:pocket_pet_mobile/screens/decision_inbox_sheet.dart';
import 'package:pocket_pet_mobile/services/mac_bridge_client.dart';
import 'package:pocket_pet_mobile/services/native_bridge.dart';
import 'package:pocket_pet_mobile/storage/pet_backup_codec.dart';
import 'package:pocket_pet_mobile/storage/pet_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('M2 持久化仓储与背屏 MAML 模板生成校验', () {
    test('hydrate 可持久化快照并在后续恢复时自动执行离线时间戳结算', () async {
      final repo = PetRepository(useMemoryOnly: true);
      const t0 = 1700000000000;

      final first = await repo.hydrate(
        t0,
        fallbackBuilder: (now) => createInitialSnapshot(now),
      );
      expect(first.snapshot.stats.hunger, 86);

      // 模拟 4 小时后重新唤醒 App
      final later = await repo.hydrate(
        t0 + 4 * 3600000,
        fallbackBuilder: (now) => createInitialSnapshot(now),
      );
      expect(later.snapshot.stats.hunger, 66);
      expect(later.snapshot.events.poopCount, 1);
      expect(later.snapshot.events.coinDrop, 10);
    });

    test('决策归档记录写入后再次 hydrate 可完整读回', () async {
      final repo = PetRepository(useMemoryOnly: true);
      const t0 = 1700000000000;
      const decision = PendingDecision(
        decisionId: 'dec-persist-1',
        source: 'Codex',
        kind: DecisionKind.approval,
        riskLevel: DecisionRiskLevel.high,
        title: '验证持久化归档',
        summary: '确认决策记录写入仓储',
        createdAt: t0,
        expiresAt: t0 + 3600000,
      );

      await repo.appendDecisionHistory(
        const DecisionHistoryEntry(
          decision: decision,
          outcome: 'approved',
          resolvedAt: t0 + 1000,
        ),
      );

      final hydrated = await repo.hydrate(
        t0 + 2000,
        fallbackBuilder: (now) => createInitialSnapshot(now),
      );
      expect(hydrated.history, hasLength(1));
      expect(hydrated.history.first.decision.decisionId, 'dec-persist-1');
    });

    test('renderRearScreenManifest 按机型参数渲染并保留自有 ContentProvider URI', () async {
      final repo = PetRepository(useMemoryOnly: true);
      final xml = await repo.renderRearScreenManifest(
        RearScreenCalibration.mi17Pro,
      );

      expect(xml, contains('screenWidth="904"'));
      expect(xml, contains('screenHeight="572"'));
      expect(xml, contains('content://com.pocketpet.provider/state'));
      for (final event in ['init', 'pause', 'resume', 'enterAod', 'exitAod']) {
        expect(xml, contains('action="$event"'));
      }
      expect(xml, contains('__setRearPaused'));
      expect(xml, contains('__setAod'));
      expect(xml, isNot(contains('<FrameRateCommand rate="0"')));
      expect('name="pocketPetState" command="refresh"'.allMatches(xml), hasLength(1));
      expect(xml, contains('action="enterEdit"'));
      expect(xml, contains('action="exitEdit"'));
      expect(xml, contains('__setEditMode'));
      expect(xml, isNot(contains('@snapshot_json')));
      expect(xml, isNot(contains('paramsExp=')));
      expect(xml, contains('column="receipts_json"'));
      expect(xml, contains('useNetwork="false"'));
      expect(xml, contains('__POCKET_PET_PULL_MAML__'));
      expect(xml, isNot(contains('{{CANVAS_WIDTH}}')));
    });

    test('replaceAllFromBackup 刷新快照去重缓存与手环精简快照，后续保存同旧状态不会被误跳过', () async {
      final repo = PetRepository(useMemoryOnly: true);
      const t0 = 1700000000000;
      final snapA = createInitialSnapshot(t0, name: '釉丸A');
      final snapB = createInitialSnapshot(t0, name: '釉丸B');

      await repo.saveSnapshot(snapA);
      await repo.replaceAllFromBackup(
        PetBackupPayload(
          exportedAt: t0,
          snapshot: snapB,
          history: const [],
          voiceTimeline: const [],
        ),
      );
      final bandAfterRestore = await repo.loadLatestBandSnapshotLiteJson();
      expect(bandAfterRestore, contains('釉丸B'));

      // 恢复到 snapB 后再改回 snapA，saveSnapshot 必须刷新手环投影而不被陈旧缓存短路
      await repo.saveSnapshot(snapA);
      final bandAfterRevert = await repo.loadLatestBandSnapshotLiteJson();
      expect(bandAfterRevert, contains('釉丸A'));
    });

    test('离线语音路由同时拦截高危多选的口述 select 并补齐加餐/干净/治病关键词', () {
      const now = 1700000000000;
      const highChoice = PendingDecision(
        decisionId: 'dec-mobile-high-choice',
        source: 'Codex',
        kind: DecisionKind.choice,
        riskLevel: DecisionRiskLevel.high,
        title: '选择发布策略',
        summary: '涉及生产发布',
        options: [
          DecisionOption(id: 'opt-1', label: '立即发布', recommended: true),
          DecisionOption(id: 'opt-2', label: '仅预演'),
        ],
        createdAt: now,
        expiresAt: now + 60000,
      );

      final byIndex = MacBridgeClient.routeVoiceLocally(
        utterance: '选第一个方案',
        pendingDecisions: const [highChoice],
        petName: '釉丸',
      );
      expect(byIndex.action, 'note');
      expect(byIndex.blockedByRiskPolicy, isTrue);

      final byApprove = MacBridgeClient.routeVoiceLocally(
        utterance: '同意按推荐执行',
        pendingDecisions: const [highChoice],
        petName: '釉丸',
      );
      expect(byApprove.action, 'note');
      expect(byApprove.blockedByRiskPolicy, isTrue);

      final snack = MacBridgeClient.routeVoiceLocally(
        utterance: '给它加餐吧',
        pendingDecisions: const [],
        petName: '釉丸',
      );
      expect(snack.action, 'snack');
    });

    test('手环/背屏 deferred 回流必须保留主屏待办，且非 deferred 拍板自动写入决策归档历史', () async {
      final repo = PetRepository(useMemoryOnly: true);
      const t0 = 1700000000000;
      const critDecision = PendingDecision(
        decisionId: 'dec-band-defer',
        source: 'Codex',
        kind: DecisionKind.approval,
        riskLevel: DecisionRiskLevel.critical,
        title: '清理生产表',
        summary: '高危待主屏审阅',
        createdAt: t0,
        expiresAt: t0 + 3600000,
      );
      const choiceDecision = PendingDecision(
        decisionId: 'dec-band-choice',
        source: 'Claude Code',
        kind: DecisionKind.choice,
        riskLevel: DecisionRiskLevel.medium,
        title: '选择部署模式',
        summary: '请选择默认方案',
        options: [
          DecisionOption(id: 'opt-a', label: '灰度发布', recommended: true),
          DecisionOption(id: 'opt-b', label: '全量发布'),
        ],
        createdAt: t0,
        expiresAt: t0 + 3600000,
      );

      final seeded = createInitialSnapshot(t0).copyWith(
        pendingDecisions: const [critDecision, choiceDecision],
      );
      await repo.saveSnapshot(seeded);

      final hydrated = await repo.hydrate(
        t0 + 5000,
        fallbackBuilder: (now) => seeded,
        queuedRearActionsOverride: [
          // 1. 手环对极高危选择“回主屏审阅（deferred）”：主屏待办必须保留，不得误删
          PendingRearActionRecord(
            id: 1,
            actionType: 'resolve_decision',
            payloadJson: jsonEncode({
              'type': 'resolve_decision',
              'resolution': {
                'decisionId': 'dec-band-defer',
                'outcome': 'deferred',
                'resolvedFrom': 'band',
                'resolvedAt': t0 + 2000,
              },
            }),
            createdAt: t0 + 2000,
          ),
          // 2. 手环对多选决策选定 opt-a：消除待办并写入归档历史（带来源 band 与选项文案）
          PendingRearActionRecord(
            id: 2,
            actionType: 'resolve_decision',
            payloadJson: jsonEncode({
              'type': 'resolve_decision',
              'resolution': {
                'decisionId': 'dec-band-choice',
                'outcome': 'selected',
                'selectedOptionId': 'opt-a',
                'resolvedFrom': 'band',
                'resolvedAt': t0 + 3000,
              },
            }),
            createdAt: t0 + 3000,
          ),
        ],
      );

      // deferred 待办必须保留在主屏待办列表中，供用户审阅完整 Diff
      expect(
        hydrated.snapshot.pendingDecisions.any((d) => d.decisionId == 'dec-band-defer'),
        isTrue,
      );
      // 已拍板多选待办被移除，并自动落盘到 decision_history
      expect(
        hydrated.snapshot.pendingDecisions.any((d) => d.decisionId == 'dec-band-choice'),
        isFalse,
      );
      expect(hydrated.history, hasLength(1));
      expect(hydrated.history.first.decision.decisionId, 'dec-band-choice');
      expect(hydrated.history.first.outcome, 'selected');
      expect(hydrated.history.first.selectedOptionLabel, '灰度发布');
      expect(hydrated.history.first.resolvedFrom, 'band');
    });

    test('MacBridgeDiagnostics 解析 agentIntegrations 摘要并向后兼容缺省字段', () {
      final full = MacBridgeDiagnostics.fromJson({
        'bridgeId': 'mac-studio',
        'uptimeSec': 120,
        'connectedClients': 2,
        'activeAgentCount': 1,
        'pendingDecisionCount': 0,
        'recentResolutionCount': 3,
        'recorderBackend': 'sox_rec',
        'canCaptureMacMic': true,
        'sttProvider': 'mlx_whisper',
        'silentSubtitleOnly': true,
        'llmConfigured': true,
        'agentIntegrations': {
          'claudeConfigured': true,
          'codexConfigured': true,
          'cursorConfigured': false,
        },
      });
      expect(full.configuredAgentsSummary, 'Claude · Codex');

      final legacy = MacBridgeDiagnostics.fromJson({'bridgeId': 'legacy-mac'});
      expect(legacy.configuredAgentsSummary, contains('未配置'));
    });
  });
}
