part of 'pet_repository.dart';

/// consumed=0 尚未结算，1 已处理，2 保留坏行，3 已本地结算、等待桥接确认。
const _done = 1;
const _malformed = 2;
const _awaitingBridge = 3;

class _SnapshotWrite {
  _SnapshotWrite(this.snapshot) : json = jsonEncode(snapshot.toJson());
  final PocketPetSnapshot snapshot;
  final String json;
  late final String band = jsonEncode(
    projectBandSnapshot(snapshot, snapshot.events.lastTickAt).toJson(),
  );

  Future<void> write(Transaction txn) async {
    await txn.insert('rearscreen_snapshot', {
      'id': 1,
      'snapshot_json': json,
      'updated_at': snapshot.events.lastTickAt,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    await txn.insert('app_preferences', {
      'pref_key': PetRepository.bandSnapshotLiteKey,
      'pref_value': band,
      'updated_at': snapshot.events.lastTickAt,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }
}

/// 按入队时间核实有效性，允许设备离线期间已完成的有效操作稍后恢复。
({
  HydratedPetState state,
  List<DecisionHistoryEntry> added,
  Map<int, int> status,
})
_mergeActions(
  PocketPetSnapshot snapshot,
  List<DecisionHistoryEntry> history,
  List<PendingRearActionRecord> actions,
  int nowMs, {
  required bool trackDelivery,
}) {
  final status = <int, int>{};
  final added = <DecisionHistoryEntry>[];
  final resolutions = <DecisionResolution>[];
  var count = 0;
  for (final item in actions) {
    final action = item.tryParseAction();
    if (action == null) {
      status[item.id] = _malformed;
      continue;
    }
    status[item.id] = _done;
    if (action is ResolveDecisionAction) {
      final res = action.resolution;
      final target = settleState(snapshot, item.createdAt).pendingDecisions
          .where((d) => d.decisionId == res.decisionId)
          .firstOrNull;
      if (target == null ||
          item.createdAt < target.createdAt ||
          res.resolvedAt < target.createdAt ||
          res.resolvedAt >= target.expiresAt ||
          history.any((e) => e.decision.decisionId == res.decisionId) ||
          !{'band', 'rearscreen'}.contains(res.resolvedFrom) ||
          !{
            'approved',
            'denied',
            'selected',
            'deferred',
          }.contains(res.outcome)) {
        continue;
      }
      final affirmative =
          res.outcome == 'approved' || res.outcome == 'selected';
      if (affirmative && target.riskLevel == DecisionRiskLevel.critical) {
        continue;
      }
      if (res.outcome == 'selected' &&
          !(target.options?.any((o) => o.id == res.selectedOptionId) ??
              false)) {
        continue;
      }
      resolutions.add(res);
      if (trackDelivery) status[item.id] = _awaitingBridge;
      if (res.outcome == 'deferred') {
        // 副屏选择稍后处理仅通知主屏，保留待办且不发奖励。
        count++;
        continue;
      }
      final entry = DecisionHistoryEntry.fromResolution(
        decision: target,
        resolution: res,
        pendingDelivery: trackDelivery,
      );
      added.add(entry);
      history.insert(0, entry);
    }
    snapshot = applyAction(snapshot, action, item.createdAt);
    count++;
  }
  return (
    state: HydratedPetState(
      snapshot: settleState(snapshot, nowMs),
      history: history,
      mergedRearActionCount: count,
      resolvedRearDecisions: resolutions,
      hasBandResolvedDecision: resolutions.any((r) => r.resolvedFrom == 'band'),
    ),
    added: added,
    status: status,
  );
}
