import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/protocol/models.dart';
import 'package:pocket_pet_mobile/screens/decision_inbox_sheet.dart';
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
      expect(xml, contains('action="enterEdit"'));
      expect(xml, contains('action="exitEdit"'));
      expect(xml, contains('__setEditMode'));
      expect(xml, contains('paramsExp='));
      expect(xml, contains('__POCKET_PET_PULL_MAML__'));
      expect(xml, isNot(contains('{{CANVAS_WIDTH}}')));
    });
  });
}
