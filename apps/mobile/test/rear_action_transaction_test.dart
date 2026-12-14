import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pocket_pet_mobile/engine/band_projection.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/protocol/models.dart';
import 'package:pocket_pet_mobile/storage/pet_repository.dart';
import 'package:pocket_pet_mobile/services/mac_bridge_client.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  const t = 1700000000000;
  late PetRepository repo;
  late Database db;
  final seed = createInitialSnapshot(t).copyWith(
    pendingDecisions: const [
      PendingDecision(
        decisionId: 'd1',
        source: 'Codex',
        kind: DecisionKind.approval,
        riskLevel: DecisionRiskLevel.low,
        title: '请求',
        summary: '确认',
        createdAt: t,
        expiresAt: t + 1000,
      ),
    ],
  );
  Future<int> enqueue(String type, String payload, int at) => db.insert(
    'pending_rearscreen_actions',
    {'action_type': type, 'payload_json': payload, 'created_at': at},
  );
  Future<int> decide(int at) => enqueue(
    'resolve_decision',
    jsonEncode({
      'type': 'resolve_decision',
      'resolution': {
        'decisionId': 'd1',
        'outcome': 'approved',
        'resolvedAt': at,
        'resolvedFrom': 'band',
      },
    }),
    at,
  );
  Future<HydratedPetState> load() =>
      repo.hydrate(t + 2000, fallbackBuilder: createInitialSnapshot);
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('pet_db_');
    await databaseFactory.setDatabasesPath(dir.path);
    repo = PetRepository();
    await repo.saveSnapshot(seed);
    db = await databaseFactory.openDatabase(
      p.join(dir.path, PetRepository.dbFileName),
    );
    addTearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });
  });

  for (final table in ['rearscreen_snapshot', 'app_preferences']) {
    test('写入$table 失败整批回滚，重试并发恢复只消费一次', () async {
      await enqueue('feed', '{"type":"feed"}', t + 1);
      await decide(t + 999);
      await decide(t + 999);
      await db.execute(
        "CREATE TRIGGER fail BEFORE INSERT ON $table BEGIN SELECT RAISE(ABORT, 'interrupted'); END",
      );
      await expectLater(load(), throwsA(isA<DatabaseException>()));
      expect(
        (await db.query('rearscreen_snapshot')).single['snapshot_json'],
        jsonEncode(seed.toJson()),
      );
      expect(await db.query('decision_history'), isEmpty);
      expect(
        await db.query('pending_rearscreen_actions', where: 'consumed=0'),
        hasLength(3),
      );
      await db.execute('DROP TRIGGER fail');
      final loads = await Future.wait([load(), load()]);
      expect(loads.map((e) => e.mergedRearActionCount), [2, 0]);
      expect(loads.first.resolvedRearDecisions, hasLength(1));
      repo = PetRepository();
      final after = await load();
      expect(after.snapshot.inventory.food, seed.inventory.food - 1);
      expect(after.history.single.resolvedAt, t + 999);
      expect(
        await repo.loadLatestBandSnapshotLiteJson(),
        jsonEncode(projectBandSnapshot(after.snapshot, t + 2000).toJson()),
      );
      expect(
        await db.query('pending_rearscreen_actions', where: 'consumed=0'),
        isEmpty,
      );
    });
  }

  test('提交后重启只补发回执，临时断网保留待回传，确认后不再补发', () async {
    await decide(t + 1);
    expect((await load()).history.single.outcome, 'pending');
    repo = PetRepository();
    expect((await load()).mergedRearActionCount, 0);
    await repo.deliverRearDecisions((_) async => RearDelivery.retry);
    expect((await load()).history.single.outcome, 'pending');
    await repo.deliverRearDecisions((res) async {
      expect(res.decisionId, 'd1');
      return RearDelivery.confirmed;
    });
    expect((await load()).history.single.outcome, 'approved');
    await repo.deliverRearDecisions((_) async => fail('不应重复补发'));
  });

  test('连接器确认已失效后不展示批准', () async {
    await decide(t + 1);
    await load();
    await repo.deliverRearDecisions((_) async => RearDelivery.invalid);
    expect((await load()).history.single.outcome, 'invalid');
  });

  test('过期回执不计成功，坏行独立隔离，事务中新增的行留给下次', () async {
    await enqueue('feed', '{', t);
    await decide(t + 1000);
    await db.execute(
      """CREATE TRIGGER late AFTER INSERT ON rearscreen_snapshot BEGIN
      INSERT INTO pending_rearscreen_actions(action_type,payload_json,created_at)
      VALUES('feed','{"type":"feed"}', ${t + 2000}); END""",
    );
    final result = await load();
    await db.execute('DROP TRIGGER late');
    expect(result.mergedRearActionCount, 0);
    expect(result.history, isEmpty);
    expect(result.resolvedRearDecisions, isEmpty);
    expect(
      await db.query('pending_rearscreen_actions', where: 'consumed=2'),
      hasLength(1),
    );
    expect(
      await db.query('pending_rearscreen_actions', where: 'consumed=0'),
      hasLength(1),
    );
    expect((await load()).snapshot.inventory.food, seed.inventory.food - 1);
  });
}
