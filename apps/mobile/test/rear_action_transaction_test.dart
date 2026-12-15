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

  Future<void> legacyPending() async {
    final id = await decide(t + 1);
    await db.update(
      'pending_rearscreen_actions',
      {'consumed': 3},
      where: 'id=?',
      whereArgs: [id],
    );
    await db.insert('decision_history', {
      'decision_json': jsonEncode(seed.pendingDecisions.single.toJson()),
      'outcome': 'pending',
      'resolved_at': t + 1,
      'resolved_from': 'band',
    });
  }

  test('背屏投影独立保存，默认隐藏任务，同毫秒保存也递增修订号', () async {
    final row = (await db.query('rear_display_snapshot')).single;
    final raw = row['public_json'] as String;
    expect(raw, isNot(contains('Codex')));
    expect(row['private_json'], isNull);
    expect(jsonDecode(raw)['pendingCount'], 1);
    await repo.saveSnapshot(seed.copyWith(inventory: seed.inventory.copyWith(food: 1)));
    final next = (await db.query('rear_display_snapshot')).single;
    expect(next['revision'], (row['revision'] as int) + 1);
    expect(jsonDecode(next['public_json'] as String)['inventory']['food'], 1);
    expect((await db.query('rearscreen_snapshot')).single['snapshot_json'], contains('Codex'));
  });

  for (final table in ['rearscreen_snapshot', 'app_preferences', 'rear_display_snapshot']) {
    test('写入$table 失败整批回滚，重试并发恢复只消费一次', () async {
      await enqueue('feed', '{"type":"feed"}', t + 1);
      for (final id in [await decide(t + 999), await decide(t + 999)]) {
        await db.insert('rear_action_receipts', {
          'action_id': 'valid-$id',
          'queue_id': id,
          'action_type': 'resolve_decision',
          'decision_id': 'd1',
          'expires_at': t + 1000,
          'status': 'approved',
          'decision_json': jsonEncode(seed.pendingDecisions.single.toJson()),
          'updated_at': t + 999,
        });
      }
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
    await legacyPending();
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
    await legacyPending();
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
      hasLength(2),
    );
    expect(
      (await db.query('rear_action_receipts')).map((r) => r['detail']),
      unorderedEquals(['invalid_payload', 'missing_confirmation']),
    );
    expect(
      await db.query('pending_rearscreen_actions', where: 'consumed=0'),
      hasLength(1),
    );
    expect((await load()).snapshot.inventory.food, seed.inventory.food - 1);
  });
  test('喂食 95 到 100 只反馈 5，库存不足不显示增量', () async {
    await repo.saveSnapshot(
      seed.copyWith(
        stats: seed.stats.copyWith(hunger: 95),
        inventory: seed.inventory.copyWith(food: 1),
      ),
    );
    for (final at in [t + 1, t + 2]) {
      final id = await enqueue('feed', '{"type":"feed"}', at);
      await db.insert('rear_action_receipts', {
        'action_id': 'feed-$id',
        'queue_id': id,
        'action_type': 'feed',
        'updated_at': at,
        'status': 'queued',
      });
    }
    final result = await load();
    expect(result.snapshot.inventory.food, 0);
    expect(result.snapshot.stats.hunger, 100);
    final receipts = await db.query(
      'rear_action_receipts',
      orderBy: 'queue_id',
    );
    expect(receipts.map((r) => r['detail']), ['+5 饱食', '缺少食物']);
    expect(receipts.map((r) => r['status']), ['applied', 'applied']);
  });

  test('等待连接时不归档、不奖励。电脑先拒绝时按实际结果仅结算一次', () async {
    final id = await decide(t + 1);
    await db.update('pending_rearscreen_actions', {'consumed': 4});
    await db.insert('rear_action_receipts', {
      'action_id': 'rear-$id',
      'queue_id': id,
      'action_type': 'resolve_decision',
      'decision_id': 'd1',
      'expires_at': t + 1000,
      'status': 'offline',
      'updated_at': t + 1,
      'decision_json': jsonEncode(seed.pendingDecisions.single.toJson()),
    });
    final waiting = await repo.hydrate(
      t + 100,
      fallbackBuilder: createInitialSnapshot,
    );
    await repo.deliverRearDecisions((_) async => fail('新版队列不交给旧版 HTTP 补发'));
    expect(waiting.history, isEmpty);
    expect(waiting.snapshot.pet.coins, seed.pet.coins);
    expect(waiting.snapshot.pendingDecisions, hasLength(1));
    await load();
    await db.transaction((txn) async {
      await txn.update('pending_rearscreen_actions', {
        'consumed': 0,
        'payload_json': jsonEncode({
          'type': 'resolve_decision',
          'resolution': {
            'decisionId': 'd1',
            'outcome': 'denied',
            'resolvedFrom': 'mac',
            'resolvedAt': t + 3,
          },
        }),
      });
      await txn.update('rear_action_receipts', {'status': 'other'});
    });
    await db.execute(
      "CREATE TRIGGER fault BEFORE INSERT ON decision_history BEGIN SELECT RAISE(ABORT,'interrupt'); END",
    );
    await expectLater(load(), throwsA(isA<DatabaseException>()));
    await db.execute('DROP TRIGGER fault');
    final after = await load();
    expect(after.history.single.outcome, 'denied');
    expect(after.history.single.resolvedFrom, 'mac');
    expect(after.snapshot.pet.coins, seed.pet.coins + 20);
    expect((await load()).snapshot.pet.coins, after.snapshot.pet.coins);
  });

  test('两份快照均已写入时中断消费标记，重新打开后只扣一份粮', () async {
    await enqueue('feed', '{"type":"feed"}', t + 1);
    final oldBand = await repo.loadLatestBandSnapshotLiteJson();
    await db.execute('''
      CREATE TRIGGER stop_consume BEFORE UPDATE OF consumed ON pending_rearscreen_actions
        BEGIN SELECT RAISE(ABORT, 'interrupted'); END
    ''');
    await expectLater(load(), throwsA(isA<DatabaseException>()));
    expect(await repo.loadLatestBandSnapshotLiteJson(), oldBand);
    expect(
      (await db.query('rearscreen_snapshot')).single['snapshot_json'],
      jsonEncode(seed.toJson()),
    );
    await db.execute('DROP TRIGGER stop_consume');
    repo = PetRepository();
    expect((await load()).snapshot.inventory.food, seed.inventory.food - 1);
    expect((await load()).mergedRearActionCount, 0);
  });

  for (final status in ['expired', 'withdrawn']) {
    test('$status 只消单，绝不把原始请求当成批准', () async {
      final id = await decide(t + 1);
      await db.insert('rear_action_receipts', {
        'action_id': 'closed-$id',
        'queue_id': id,
        'action_type': 'resolve_decision',
        'decision_id': 'd1',
        'expires_at': t + 1000,
        'status': status,
        'updated_at': t + 2,
      });
      final state = await repo.hydrate(
        t + 3,
        fallbackBuilder: createInitialSnapshot,
      );
      expect(state.snapshot.pendingDecisions, isEmpty);
      expect(state.snapshot.pet.coins, seed.pet.coins);
      expect(state.history, isEmpty);
      expect(state.resolvedRearDecisions, isEmpty);
    });
  }

  test('主屏历史已翻页，迟到的同一决策回执仍然不能二次发奖', () async {
    final json = seed.pendingDecisions.single.toJson();
    await db.transaction((txn) async {
      for (int i = 0; i <= 50; i++) {
        await txn.insert('decision_history', {
          'decision_json': jsonEncode({
            ...json,
            'decisionId': i == 0 ? 'd1' : 'more-$i',
          }),
          'outcome': 'approved',
          'resolved_at': t + 1 + i,
          'resolved_from': 'band',
        });
      }
    });
    final id = await decide(t + 1);
    await db.insert('rear_action_receipts', {
      'action_id': 'late-$id',
      'queue_id': id,
      'action_type': 'resolve_decision',
      'decision_id': 'd1',
      'expires_at': t + 1000,
      'status': 'approved',
      'decision_json': jsonEncode(json),
      'updated_at': t + 999,
    });
    final state = await load();
    expect(state.snapshot.pet.coins, seed.pet.coins);
    expect(state.mergedRearActionCount, 0);
    expect(await db.query('decision_history'), hasLength(51));
  });
}
