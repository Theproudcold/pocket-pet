import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/protocol/models.dart';
import 'package:pocket_pet_mobile/storage/pet_backup_codec.dart';

void main() {
  group('Dart 离线时间戳状态机与 packages/protocol Golden Tests 跨语言一致校验', () {
    final fixtureFile = File('../../packages/protocol/golden-cases.json');
    final raw = jsonDecode(fixtureFile.readAsStringSync()) as Map<String, dynamic>;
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
        var current = settleState(initial, nowMs);

        final actions = testCase['actions'] as List<dynamic>?;
        if (actions != null) {
          for (final rawAction in actions) {
            final action = PetAction.fromJson(rawAction as Map<String, dynamic>);
            current = applyAction(current, action, nowMs);
          }
        }

        final steps = testCase['steps'] as List<dynamic>?;
        if (steps != null) {
          // 每次读档都经历 JSON 往返，整段对照只在互动和指定检查点结算。
          var whole = current;
          var clock = nowMs;
          for (final step in steps.cast<Map<String, dynamic>>()) {
            for (var i = 0; i < (step['repeat'] as int? ?? 1); i++) {
              clock += step['deltaMs'] as int;
              current = settleState(current, clock);
              if (step['action'] != null) {
                final action = PetAction.fromJson(
                  step['action'] as Map<String, dynamic>,
                );
                current = applyAction(current, action, clock);
                whole = applyAction(whole, action, clock);
              } else if (step['checkpoint'] == true) {
                whole = settleState(whole, clock);
              }
              current = PocketPetSnapshot.fromJson(
                jsonDecode(jsonEncode(current.toJson()))
                    as Map<String, dynamic>,
              );
            }
          }
          expect(current.toJson(), settleState(whole, clock).toJson());
        }

        final expected = testCase['expected'] as Map<String, dynamic>;

        if (expected['stats'] != null) {
          final expStats = expected['stats'] as Map<String, dynamic>;
          final actualStats = current.stats.toJson();
          for (final kv in expStats.entries) {
            expect(actualStats[kv.key], kv.value, reason: 'stats.${kv.key}');
          }
        }

        if (expected['pet'] != null) {
          final expPet = expected['pet'] as Map<String, dynamic>;
          final actualPet = current.pet.toJson();
          for (final kv in expPet.entries) {
            expect(actualPet[kv.key], kv.value, reason: 'pet.${kv.key}');
          }
        }

        if (expected['inventory'] != null) {
          final expInv = expected['inventory'] as Map<String, dynamic>;
          final actualInv = current.inventory.toJson();
          for (final kv in expInv.entries) {
            expect(actualInv[kv.key], kv.value, reason: 'inventory.${kv.key}');
          }
        }

        if (expected['events'] != null) {
          final expEvents = expected['events'] as Map<String, dynamic>;
          final actualEvents = current.events.toJson();
          for (final kv in expEvents.entries) {
            expect(actualEvents[kv.key], kv.value, reason: 'events.${kv.key}');
          }
        }

        if (expected['activityType'] != null) {
          expect(current.activity.type.wireValue, expected['activityType']);
        }

        if (expected['pendingDecisionCount'] != null) {
          expect(current.pendingDecisions.length, expected['pendingDecisionCount']);
        }

        if (expected['expression'] != null) {
          expect(current.expression.wireValue, expected['expression']);
        }

        if (expected['postcardCount'] != null) {
          expect(current.postcards.length, expected['postcardCount']);
        }

        if (expected['latestPostcardDestinationId'] != null) {
          expect(
            current.postcards.isNotEmpty
                ? current.postcards.last.destinationId
                : null,
            expected['latestPostcardDestinationId'],
          );
        }
      });
    }
  });

  group('Dart 跨端快照语义合并与 merge-golden-cases 跨语言一致校验', () {
    final mergeFixtureFile = File(
      '../../packages/protocol/merge-golden-cases.json',
    );
    final raw =
        jsonDecode(mergeFixtureFile.readAsStringSync()) as Map<String, dynamic>;
    final cases = raw['cases'] as List<dynamic>;

    for (final entry in cases) {
      final testCase = entry as Map<String, dynamic>;
      final name = testCase['name'] as String;
      final description = testCase['description'] as String;

      test('$name: $description', () {
        final base = PocketPetSnapshot.fromJson(
          testCase['base'] as Map<String, dynamic>,
        );
        final incoming = PocketPetSnapshot.fromJson(
          testCase['incoming'] as Map<String, dynamic>,
        );
        final merged = mergeRemoteSnapshot(base, incoming);
        final expected = testCase['expected'] as Map<String, dynamic>;

        if (expected['pet'] != null) {
          final expPet = expected['pet'] as Map<String, dynamic>;
          final actualPet = merged.pet.toJson();
          for (final kv in expPet.entries) {
            expect(actualPet[kv.key], kv.value, reason: 'pet.${kv.key}');
          }
        }
        if (expected['stats'] != null) {
          final expStats = expected['stats'] as Map<String, dynamic>;
          final actualStats = merged.stats.toJson();
          for (final kv in expStats.entries) {
            expect(actualStats[kv.key], kv.value, reason: 'stats.${kv.key}');
          }
        }
        if (expected['inventory'] != null) {
          final expInv = expected['inventory'] as Map<String, dynamic>;
          final actualInv = merged.inventory.toJson();
          for (final kv in expInv.entries) {
            expect(actualInv[kv.key], kv.value, reason: 'inventory.${kv.key}');
          }
        }
        if (expected['events'] != null) {
          final expEvents = expected['events'] as Map<String, dynamic>;
          final actualEvents = merged.events.toJson();
          for (final kv in expEvents.entries) {
            expect(actualEvents[kv.key], kv.value, reason: 'events.${kv.key}');
          }
        }
        if (expected['calibration'] != null) {
          final expCal = expected['calibration'] as Map<String, dynamic>;
          final actualCal = merged.calibration.toJson();
          for (final kv in expCal.entries) {
            expect(actualCal[kv.key], kv.value, reason: 'calibration.${kv.key}');
          }
        }
        if (expected['agentBridge'] != null) {
          final expBridge = expected['agentBridge'] as Map<String, dynamic>;
          final actualBridge = merged.agentBridge.toJson();
          for (final kv in expBridge.entries) {
            expect(
              actualBridge[kv.key],
              kv.value,
              reason: 'agentBridge.${kv.key}',
            );
          }
        }
        if (expected['voice'] != null) {
          final expVoice = expected['voice'] as Map<String, dynamic>;
          final actualVoice = merged.voice.toJson();
          for (final kv in expVoice.entries) {
            expect(actualVoice[kv.key], kv.value, reason: 'voice.${kv.key}');
          }
        }
        if (expected['pendingDecisionIds'] != null) {
          expect(
            merged.pendingDecisions.map((d) => d.decisionId).toList(),
            expected['pendingDecisionIds'],
          );
        }
        if (expected['postcardIds'] != null) {
          expect(
            merged.postcards.map((p) => p.id).toList(),
            expected['postcardIds'],
          );
        }
        if (expected['expression'] != null) {
          expect(merged.expression.wireValue, expected['expression']);
        }
      });
    }

    test('备份及合并只继承主时间线的结算进度，余量单独变化也影响同步键', () {
      const t = 1700000000000;
      final base = createInitialSnapshot(t);
      final earlier = settleState(base, t + 120000);
      final latest = settleState(base, t + 300000);
      final backup = PetBackupCodec.encode(
        snapshot: latest,
        exportedAtMs: t + 300000,
      );
      final restored = PetBackupCodec.decode(
        backup,
        settleAtMs: t + 300000,
      ).snapshot;
      final merged = mergeRemoteSnapshot(earlier, restored);
      expect(merged.events.toJson(), latest.events.toJson());
      final reset = latest.copyWith(
        events: base.events.copyWith(lastTickAt: t + 300000),
      );
      expect(canonicalPetSyncKey(reset), isNot(canonicalPetSyncKey(latest)));
      expect(settleState(merged, t + 14400000).stats.hunger, 66);
    });

    test('canonicalPetSyncKey 忽略本地设备态字段且保持稳定', () {
      final base = createInitialSnapshot(1700000000000);
      final adjusted = base.copyWith(
        agentBridge: const AgentBridgeStatus(
          connected: true,
          activeCount: 2,
          earnedCoinsThisSession: 30,
          updatedAt: 1700000120000,
        ),
        voice: const VoiceState(
          status: 'listening',
          route: 'mac_mic',
          silentSubtitleOnly: false,
          updatedAt: 1700000120000,
        ),
        calibration: base.calibration.copyWith(offsetX: 8),
      );
      expect(canonicalPetSyncKey(base), canonicalPetSyncKey(adjusted));
    });

    test('RearScreenCalibration styleMode 支持全量往返并兼容缺失/未知旧存档', () {
      final legacyJson = RearScreenCalibration.mi17Pro.toJson()
        ..remove('styleMode');
      expect(
        RearScreenCalibration.fromJson(legacyJson).styleMode,
        RearScreenStyleMode.editorial,
      );

      final unknownJson = {
        ...RearScreenCalibration.mi17ProMax.toJson(),
        'styleMode': 'future_unknown_mode',
      };
      expect(
        RearScreenCalibration.fromJson(unknownJson).styleMode,
        RearScreenStyleMode.editorial,
      );

      for (final mode in RearScreenStyleMode.values) {
        final encoded =
            RearScreenCalibration.mi17Pro.copyWith(styleMode: mode).toJson();
        expect(encoded['styleMode'], mode.wireValue);
        final decoded = RearScreenCalibration.fromJson(encoded);
        expect(decoded.styleMode, mode);
      }
    });
  });
}
