import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/engine/rear_layout.dart';
import 'package:pocket_pet_mobile/engine/rear_projection.dart';
import 'package:pocket_pet_mobile/protocol/models.dart';

void main() {
  final fixture = jsonDecode(
    File('../../packages/protocol/rear-layout-cases.json').readAsStringSync(),
  );
  for (final c in fixture['cases']) {
    test('${c["preset"]} ${c["style"]} 预览与背屏使用相同逻辑坐标', () {
      final preset = c['preset'] == 'mi17pro'
          ? RearScreenCalibration.mi17Pro
          : RearScreenCalibration.mi17ProMax;
      final cal = preset.copyWith(
        offsetX: c['x'],
        offsetY: c['y'],
        styleMode: RearScreenStyleMode.fromWire(c['style']),
      );
      final m = rearLayout(cal, cal.styleMode);
      expect({
        'left': m.left,
        'top': m.top,
        'width': m.width,
        'height': m.height,
        'petSize': m.petSize,
        'petLeft': m.petLeft,
        'clockWidth': m.clockWidth,
        'clockRight': m.clockRight,
        'clockInset': m.clockInset,
        'careLeft': m.careLeft,
        'careTop': m.careTop,
        'careWidth': m.careWidth,
        'approvalLeft': m.approvalLeft,
        'approvalTop': m.approvalTop,
        'approvalWidth': m.approvalWidth,
      }, c['expected']);
    });
  }
  final base = createInitialSnapshot(100);
  final agent = AgentBridgeStatus(
    connected: true,
    activeCount: 1,
    workStartedAt: 100,
    updatedAt: 200,
    currentTaskSummary: fixture['task'],
    earnedCoinsThisSession: 0,
    taskResult: const RearTaskResult(id: 'one', state: 'error', at: 200),
  );
  final cal = base.calibration.copyWith(
    styleMode: RearScreenStyleMode.flip,
    autoCompanion: true,
    ambientMotion: false,
    showTaskDetails: true,
  );
  final working = base.copyWith(agentBridge: agent, calibration: cal);

  test('只覆盖预览样式，手选优先，断连后复原，旧设置保持默认', () {
    expect(rearDisplayStyle(working), RearScreenStyleMode.companion);
    expect(
      rearDisplayStyle(
        working.copyWith(calibration: cal.copyWith(manualWorkStartedAt: 100)),
      ),
      RearScreenStyleMode.flip,
    );
    expect(
      rearDisplayStyle(working.copyWith(agentBridge: base.agentBridge)),
      RearScreenStyleMode.flip,
    );
    final legacy = RearScreenCalibration.fromJson(base.calibration.toJson());
    expect(legacy.autoCompanion, isFalse);
    expect(legacy.ambientMotion, isTrue);
    expect(legacy.manualWorkStartedAt, 0);
    expect(
      RearTaskResult.parse({'id': 'one', 'state': 'idle', 'at': 300}),
      isNull,
    );
  });

  test('伴工字段可往返，锁屏不传任务正文，授权后长摘要只发 40 字', () {
    final restored = PocketPetSnapshot.fromJson(
      jsonDecode(jsonEncode(working.toJson())),
    );
    expect(restored.agentBridge.toJson(), agent.toJson());
    expect(restored.calibration.toJson(), cal.toJson());
    final locked = projectRearSnapshot(restored).toJson()['agentBridge'];
    expect(locked['taskResult'], agent.taskResult!.toJson());
    expect(locked['workStartedAt'], 100);
    expect(locked.containsKey('currentTaskSummary'), isFalse);
    final visible = projectRearSnapshot(
      restored,
      unlocked: true,
    ).toJson()['agentBridge'];
    expect(visible['currentTaskSummary'].runes.length, 40);
    expect(visible['currentTaskSummary'], endsWith('…'));
  });
}
