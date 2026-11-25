import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/protocol/models.dart';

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
}
