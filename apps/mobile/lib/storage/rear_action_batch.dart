part of 'pet_repository.dart';

/// consumed=0 尚未结算，1 已处理，2 保留坏行，3 旧版已结算待回传，4 等待原生确认。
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
    // 不使用 lastTickAt 当版本号。同毫秒校准和时间回拨仍保持提交顺序。
    await txn.rawInsert('''
      INSERT OR REPLACE INTO rear_display_snapshot
        (id, revision, public_json, private_json, updated_at)
      VALUES (1, COALESCE((SELECT revision FROM rear_display_snapshot WHERE id=1), 0)+1, ?, ?, ?)
    ''', [
      jsonEncode(projectRearSnapshot(snapshot)),
      snapshot.calibration.showTaskDetails
          ? jsonEncode(projectRearSnapshot(snapshot, unlocked: true))
          : null,
      snapshot.events.lastTickAt,
    ]);
    await txn.insert('app_preferences', {
      'pref_key': PetRepository.bandSnapshotLiteKey,
      'pref_value': band,
      'updated_at': snapshot.events.lastTickAt,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }
}

PendingRearActionRecord _queuedAction(Map<String, Object?> row) =>
    PendingRearActionRecord(
      id: row['id'] as int,
      actionType: row['action_type'] as String,
      payloadJson: row['payload_json'] as String,
      createdAt: row['created_at'] as int,
    );

/// 只接收原生已确认的回执。旧版无回执决策单独隔离，不推断用户已同意。
({
  HydratedPetState state,
  List<DecisionHistoryEntry> added,
  Map<int, int> status,
  Map<int, String> errors,
  Map<int, String> feedback,
})
_mergeActions(
  PocketPetSnapshot snapshot,
  List<DecisionHistoryEntry> history,
  List<PendingRearActionRecord> actions,
  int nowMs, {
  required Map<int, Map<String, Object?>> receipts,
  required Set<(String, int)> archived,
}) {
  final status = <int, int>{};
  final errors = <int, String>{};
  final feedback = <int, String>{};
  final added = <DecisionHistoryEntry>[];
  final resolutions = <DecisionResolution>[];
  var count = 0;
  for (final item in actions) {
    void isolate(String reason) {
      status[item.id] = _malformed;
      errors[item.id] = reason;
    }

    final action = item.tryParseAction();
    if (action == null ||
        !const {
          'feed',
          'clean',
          'medicine',
          'pet_tap',
          'start_activity',
          'collect_coins',
          'resolve_decision',
        }.contains(item.actionType)) {
      isolate('invalid_payload');
      continue;
    }
    status[item.id] = _done;
    final row = receipts[item.id];
    var at = item.createdAt;
    if (action is ResolveDecisionAction) {
      final res = action.resolution;
      final id = res.decisionId;
      final receipt = row?['status'];
      final current = snapshot.pendingDecisions
          .where((d) => d.decisionId == id)
          .firstOrNull;
      if (row != null && (receipt == 'withdrawn' || receipt == 'expired')) {
        if (row['decision_id'] == id &&
            current?.expiresAt == row['expires_at']) {
          snapshot = snapshot.copyWith(
            pendingDecisions: snapshot.pendingDecisions
                .where((d) => d.decisionId != id)
                .toList(),
          );
        }
        continue;
      }
      if (row != null &&
          (!const {
                'approved',
                'denied',
                'selected',
                'other',
              }.contains(receipt) ||
              (receipt != 'other' && receipt != res.outcome) ||
              row['decision_id'] != id)) {
        isolate('missing_confirmation');
        continue;
      }
      // 主屏重启时，已确认的待办可能刚被时钟清理。以入队时保留的目标核对时间。
      PendingDecision? target = current;
      if (row != null) {
        try {
          target = PendingDecision.fromJson(
            jsonDecode(row['decision_json'] as String) as Map<String, dynamic>,
          );
        } catch (_) {
          isolate('invalid_decision');
          continue;
        }
      }
      if (target == null ||
          target.decisionId != id ||
          at < target.createdAt ||
          at >= target.expiresAt ||
          (current != null && current.expiresAt != target.expiresAt) ||
          res.resolvedAt < target.createdAt ||
          res.resolvedAt >= target.expiresAt ||
          !const {
            'band',
            'rearscreen',
            'mac',
            'mobile_app',
          }.contains(res.resolvedFrom) ||
          !const {
            'approved',
            'denied',
            'selected',
            'deferred',
          }.contains(res.outcome)) {
        isolate('invalid_resolution');
        continue;
      }
      final secondary = const {'band', 'rearscreen'}.contains(res.resolvedFrom);
      if (res.outcome == 'deferred' && secondary) {
        resolutions.add(res);
        count++;
        continue;
      }
      if ((secondary &&
              (target.riskLevel == DecisionRiskLevel.critical ||
                  (target.kind == DecisionKind.choice &&
                      target.riskLevel == DecisionRiskLevel.high))) ||
          (res.outcome == 'approved' && target.kind != DecisionKind.approval) ||
          (res.outcome == 'selected' &&
              (target.kind != DecisionKind.choice ||
                  !(target.options?.any((o) => o.id == res.selectedOptionId) ??
                      false)))) {
        isolate('disallowed_outcome');
        continue;
      }
      if (archived.contains((id, target.expiresAt)) ||
          history.any(
            (e) =>
                e.decision.decisionId == id &&
                e.decision.expiresAt == target!.expiresAt,
          )) {
        snapshot = snapshot.copyWith(
          pendingDecisions: snapshot.pendingDecisions
              .where((d) => d.decisionId != id)
              .toList(),
        );
        continue;
      }
      at = res.resolvedAt;
      if (current == null) {
        snapshot = snapshot.copyWith(
          pendingDecisions: [target, ...snapshot.pendingDecisions],
        );
      }
      final entry = DecisionHistoryEntry.fromResolution(
        decision: target,
        resolution: res,
      );
      resolutions.add(res);
      added.add(entry);
      history.insert(0, entry);
    }
    final before = settleState(snapshot, at);
    snapshot = applyAction(before, action, at);
    if (action is! ResolveDecisionAction) {
      feedback[item.id] = switch (action) {
        FeedAction() =>
          before.inventory.food <= 0
              ? '缺少食物'
              : '+${snapshot.stats.hunger - before.stats.hunger} 饱食',
        MedicineAction() =>
          before.inventory.medicine <= 0
              ? '缺少药品'
              : '+${snapshot.stats.health - before.stats.health} 健康',
        CleanAction() => '已清洁',
        CollectCoinsAction() => '+${snapshot.pet.coins - before.pet.coins} 金币',
        StartActivityAction() =>
          snapshot.activity.type == PetActivityType.working ? '打工中' : '未开始打工',
        _ => '',
      };
    }
    count++;
  }
  return (
    state: HydratedPetState(
      snapshot: settleState(snapshot, nowMs),
      history: history,
      mergedRearActionCount: count,
      resolvedRearDecisions: resolutions,
      hasBandResolvedDecision: resolutions.any((r) => r.resolvedFrom == 'band'),
      rearFeedback: feedback.values.where((e) => e.isNotEmpty).lastOrNull,
    ),
    added: added,
    status: status,
    errors: errors,
    feedback: feedback,
  );
}
