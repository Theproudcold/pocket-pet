import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/rear_projection.dart';
import 'package:pocket_pet_mobile/protocol/models.dart';

void main() {
  final fixture = jsonDecode(
    File('../../packages/protocol/rear-golden-case.json').readAsStringSync(),
  );
  final full = PocketPetSnapshot.fromJson(fixture['initialState']);
  test('解锁后只传当前待办，保留出游结算输入和短字幕，不能反向覆盖存档', () {
    final projected = projectRearSnapshot(full, unlocked: true).toJson();
    expect(projected, equals(fixture['expected']));
    expect(projected['pendingCount'], 2);
    expect(projected['pendingDecisions'], hasLength(1));
    expect(projected['travelDestinationIds'], ['jingdezhen_kiln']);
    final raw = jsonEncode(projected);
    for (final key in [
      'diffPreview',
      'commandPreview',
      'postcards',
      'transcript',
      'dec-high',
      'ownedAccessories',
    ]) {
      expect(raw, isNot(contains(key)));
    }
    expect(() => PocketPetSnapshot.fromJson(projected), throwsFormatException);
    expect(full.toJson(), fixture['initialState']);
  });
  test('有日周账期时保留全部计数，不能重复领取每日或每周奖励', () {
    final pet = PetProfile.fromJson({
      ...full.pet.toJson(),
      'dailyExpDay': 19676,
      'dailyTapExpEarned': 4,
      'dailyFirstFeedClaimed': true,
      'weeklyJournalWeek': 2810,
      'weeklyWorkCount': 2,
      'weeklyRewardClaimed': true,
    });
    final projected = projectRearSnapshot(
      full.copyWith(pet: pet),
    ).toJson()['pet'];
    for (final entry in pet.toJson().entries) {
      if (entry.key.startsWith('daily') || entry.key.startsWith('weekly')) {
        expect(projected[entry.key], entry.value);
      }
    }
  });
  test('锁屏和未授权都不显示任务、活动正文或语音内容', () {
    for (final grant in [false, true]) {
      final snapshot = full.copyWith(
        calibration: full.calibration.copyWith(showTaskDetails: grant),
      );
      final public = projectRearSnapshot(snapshot, unlocked: !grant).toJson();
      expect(public['pendingDecisions'], isEmpty);
      expect(public['pendingCount'], 2);
      expect(public['redacted'], true);
      for (final word in [
        'Codex',
        'dec-low',
        '稍后确认',
        '正在检查',
        '岚山',
        'replyText',
        'transcript',
      ]) {
        expect(jsonEncode(public), isNot(contains(word)));
      }
    }
    final legacy = full.calibration.toJson()..remove('showTaskDetails');
    expect(RearScreenCalibration.fromJson(legacy).showTaskDetails, false);
  });
  test('选项过长或依赖 Diff 时不会因脱敏而降级成可直接选择的短题', () {
    for (final complex in [true, false]) {
      final item = PendingDecision.fromJson({
        ...full.pendingDecisions[1].toJson(),
        'kind': 'choice',
        'diffPreview': complex ? '完整内容' : null,
        'options': [
          {'id': 'a', 'label': '方案一'},
          {'id': 'b', 'label': '方案二'},
        ],
      });
      final s = full.copyWith(pendingDecisions: [item]);
      final task = projectRearSnapshot(
        s,
        unlocked: true,
      ).toJson()['pendingDecisions'].single;
      expect(task['options'], complex ? isNull : hasLength(2));
      expect(task['diffPreview'], isNull);
    }
  });
}
