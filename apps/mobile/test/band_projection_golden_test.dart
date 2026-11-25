import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/band_projection.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/protocol/models.dart';
import 'package:pocket_pet_mobile/screens/decision_inbox_sheet.dart';
import 'package:pocket_pet_mobile/services/native_bridge.dart';
import 'package:pocket_pet_mobile/storage/pet_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Dart 小米手环精简快照投影 Golden Tests（与 TS 100% 一致）', () {
    final fixtureFile = File('../../packages/protocol/band-golden-cases.json');
    final raw =
        jsonDecode(fixtureFile.readAsStringSync()) as Map<String, dynamic>;
    final cases = raw['cases'] as List<dynamic>;

    for (final entry in cases) {
      final testCase = entry as Map<String, dynamic>;
      final name = testCase['name'] as String;
      final description = testCase['description'] as String;

      test('$name: $description', () {
        final nowMs = (testCase['nowMs'] as num).toInt();
        final initial = PocketPetSnapshot.fromJson(
          testCase['initialState'] as Map<String, dynamic>,
        );
        final actual = projectBandSnapshot(initial, nowMs).toJson();
        final expected = testCase['expected'] as Map<String, dynamic>;

        expect(actual, equals(expected));

        // 体积红线与敏感字段剥离校验
        final encoded = jsonEncode(actual);
        expect(
          utf8.encode(encoded).length,
          lessThanOrEqualTo(bandSnapshotMaxBytes),
        );
        expect(encoded, isNot(contains('commandPreview')));
        expect(encoded, isNot(contains('diffPreview')));
        expect(encoded, isNot(contains('secret_diff')));
      });
    }
  });

  group('小米手环来源标识、安全拦截与预序列化落盘', () {
    test('DecisionHistoryEntry 将 band 映射为「小米手环」', () {
      final nowMs = 1700000000000;
      final entry = DecisionHistoryEntry(
        decision: PendingDecision(
          decisionId: 'dec-band-1',
          source: 'Claude Code',
          kind: DecisionKind.approval,
          riskLevel: DecisionRiskLevel.low,
          title: '运行单元测试？',
          summary: '验证状态机用例',
          createdAt: nowMs,
          expiresAt: nowMs + 60000,
        ),
        outcome: 'approved',
        resolvedAt: nowMs + 1000,
        resolvedFrom: 'band',
      );
      expect(entry.sourceDeviceLabel, '小米手环');
    });

    test('PetRepository.saveSnapshot 同步生成并缓存 band_snapshot_lite_json', () async {
      final repo = PetRepository(useMemoryOnly: true);
      final nowMs = 1700000000000;
      final snapshot = createInitialSnapshot(nowMs);

      await repo.saveSnapshot(snapshot);
      final liteRaw = await repo.loadLatestBandSnapshotLiteJson();
      expect(liteRaw, isNotNull);
      expect(
        utf8.encode(liteRaw!).length,
        lessThanOrEqualTo(bandSnapshotMaxBytes),
      );
      final decoded = jsonDecode(liteRaw) as Map<String, dynamic>;
      expect(decoded['v'], 1);
      expect((decoded['pet'] as Map<String, dynamic>)['name'], snapshot.pet.name);
    });

    test('PetRepository.hydrate 严格拦截来自小米手环的 critical 批准回执', () async {
      final repo = PetRepository(useMemoryOnly: true);
      final nowMs = 1700000000000;
      final criticalDecision = PendingDecision(
        decisionId: 'dec-crit-band',
        source: 'Codex',
        kind: DecisionKind.approval,
        riskLevel: DecisionRiskLevel.critical,
        title: '清空生产数据库？',
        summary: '不可逆危险操作',
        createdAt: nowMs,
        expiresAt: nowMs + 3600000,
      );
      final seeded = createInitialSnapshot(nowMs).copyWith(
        pendingDecisions: [criticalDecision],
      );
      await repo.saveSnapshot(seeded);

      final hydrated = await repo.hydrate(
        nowMs + 1000,
        fallbackBuilder: createInitialSnapshot,
        queuedRearActionsOverride: [
          PendingRearActionRecord(
            id: 1,
            actionType: 'resolve_decision',
            payloadJson: jsonEncode({
              'type': 'resolve_decision',
              'resolution': {
                'decisionId': 'dec-crit-band',
                'outcome': 'approved',
                'resolvedFrom': 'band',
                'resolvedAt': nowMs + 500,
              },
            }),
            createdAt: nowMs + 500,
          ),
        ],
      );

      // 极高危任务不得被手环批准消除，且不得计入已解决列表
      expect(hydrated.snapshot.pendingDecisions, hasLength(1));
      expect(hydrated.snapshot.pendingDecisions.first.decisionId, 'dec-crit-band');
      expect(hydrated.resolvedRearDecisions, isEmpty);
    });
  });
}
