import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/main.dart';
import 'package:pocket_pet_mobile/services/haptic_director.dart';
import 'package:pocket_pet_mobile/services/notification_models.dart';
import 'package:pocket_pet_mobile/services/sound_director.dart';
import 'package:pocket_pet_mobile/services/sound_models.dart';
import 'package:pocket_pet_mobile/storage/pet_repository.dart';

void main() {
  group('方向 A 窑瓷音效资产与模型契约', () {
    test('全部 19 组 PetSoundCue 均存在合法 WAV 资产且匹配 manifest.json', () {
      final manifestFile = File('assets/sounds/manifest.json');
      expect(manifestFile.existsSync(), isTrue);

      final manifest =
          jsonDecode(manifestFile.readAsStringSync()) as Map<String, dynamic>;
      expect(manifest['aesthetic'], 'direction-a-warm-ceramic');
      expect(manifest['sampleRate'], 44100);
      expect(manifest['ceilingDbfs'], -6.0);

      final cues = (manifest['cues'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(cues.length, PetSoundCue.values.length);

      for (final cue in PetSoundCue.values) {
        final wavFile = File(cue.assetPath);
        expect(wavFile.existsSync(), isTrue, reason: '缺失音频资产: ${cue.assetPath}');
        final bytes = wavFile.readAsBytesSync();
        // RIFF / WAVE 头部魔数校验
        expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF');
        expect(String.fromCharCodes(bytes.sublist(8, 12)), 'WAVE');
        expect(bytes.length, greaterThan(1024));
      }
    });

    test('comboTapSoundFor 与触觉五阶连击阈值 100% 对齐', () {
      expect(comboTapSoundFor(1), PetSoundCue.petTap);
      expect(comboTapSoundFor(9), PetSoundCue.petTap);
      expect(comboTapSoundFor(10), PetSoundCue.comboTickT2);
      expect(comboTapSoundFor(25), PetSoundCue.comboTickT3);
      expect(comboTapSoundFor(50), PetSoundCue.comboTickT4);
      expect(comboTapSoundFor(99), PetSoundCue.comboTickT5);

      for (final pattern in PetHapticPattern.values) {
        expect(soundCueForHaptic(pattern).wireKey, isNotEmpty);
      }
    });

    test('SoundPreferences JSON 编解码与异常字段钳位安全回落', () {
      const custom = SoundPreferences(
        enabled: true,
        volume: 0.45,
        interactionSoundsEnabled: false,
        decisionSoundsEnabled: true,
        respectSilentMode: false,
        followQuietHours: false,
      );
      final restored = SoundPreferences.fromJson(custom.toJson());
      expect(restored, custom);
      expect(restored.summaryLabel, '轻柔 · 45%');

      final clamped = SoundPreferences.fromJson(const {
        'enabled': true,
        'volume': 9.9,
      });
      expect(clamped.volume, 1.0);
      expect(clamped.summaryLabel, '清晰 · 100%');

      const muted = SoundPreferences(enabled: false);
      expect(muted.summaryLabel, '已静音');
    });

    test('PetRepository 内存模式可正确持久化与读取 SoundPreferences', () async {
      final repo = PetRepository(useMemoryOnly: true);
      expect(await repo.loadSoundPreferences(), const SoundPreferences());

      const updated = SoundPreferences(
        enabled: true,
        volume: 0.90,
        interactionSoundsEnabled: true,
        decisionSoundsEnabled: false,
        respectSilentMode: true,
        followQuietHours: false,
      );
      await repo.saveSoundPreferences(updated);
      expect(await repo.loadSoundPreferences(), updated);
    });
  });

  group('SoundDirector 编排、节流与免打扰边界', () {
    test('55ms 内高速连击单点节流，里程碑与决策音无条件抢占', () {
      var now = DateTime(2026, 11, 25, 14, 0, 0, 0);
      final played = <({String key, double volume, bool silent})>[];

      final director = SoundDirector(
        clock: () => now,
        playDelegate: ({
          required String cueKey,
          required double volume,
          required bool respectSilentMode,
        }) async {
          played.add((
            key: cueKey,
            volume: volume,
            silent: respectSilentMode,
          ));
          return true;
        },
        preloadDelegate: (_) async {},
      );
      director.updatePreferences(const SoundPreferences(volume: 0.80));

      expect(director.play(PetSoundCue.petTap), isTrue);
      expect(played.length, 1);
      expect(played.last.key, 'pet_tap');

      // 20ms 后再次轻触被节流抑制
      now = now.add(const Duration(milliseconds: 20));
      expect(director.play(PetSoundCue.comboTickT2), isFalse);
      expect(played.length, 1);

      // 里程碑音色立即抢占不受 55ms 节流
      now = now.add(const Duration(milliseconds: 5));
      expect(director.play(PetSoundCue.petCombo), isTrue);
      expect(played.length, 2);
      expect(played.last.key, 'pet_combo');

      // 超过 55ms 后常规连击恢复响应
      now = now.add(const Duration(milliseconds: 40));
      expect(director.play(PetSoundCue.comboTickT3), isTrue);
      expect(played.length, 3);
      expect(played.last.key, 'combo_tick_t3');
    });

    test('分类开关、夜间免打扰与高危穿透及设置试听 preview 规则', () {
      var now = DateTime(2026, 11, 25, 23, 30); // 落入默认 23:00-08:00 免打扰
      final played = <({String key, bool silent})>[];

      final director = SoundDirector(
        clock: () => now,
        playDelegate: ({
          required String cueKey,
          required double volume,
          required bool respectSilentMode,
        }) async {
          played.add((key: cueKey, silent: respectSilentMode));
          return true;
        },
        preloadDelegate: (_) async {},
      );
      director.updatePreferences(
        const SoundPreferences(
          respectSilentMode: true,
          followQuietHours: true,
        ),
      );
      director.updateNotificationPreferences(
        const NotificationPreferences(
          quietHoursEnabled: true,
          allowHighRiskInQuietHours: false,
        ),
      );

      // 夜间免打扰：常规互动与高危默认均静音
      expect(director.play(PetSoundCue.petTap), isFalse);
      expect(director.play(PetSoundCue.decisionHighRisk), isFalse);
      expect(played, isEmpty);

      // 开启免打扰穿透高危后，仅高危警示音可穿透，日常互动仍保持安静
      director.updateNotificationPreferences(
        const NotificationPreferences(
          quietHoursEnabled: true,
          allowHighRiskInQuietHours: true,
        ),
      );
      expect(director.play(PetSoundCue.petTap), isFalse);
      expect(director.play(PetSoundCue.decisionHighRisk), isTrue);
      expect(played.map((e) => e.key).toList(), ['decision_high_risk']);
      expect(played.last.silent, isTrue);

      // 设置页主动试听（preview）始终允许发声且绕过系统响铃静音键（走媒体音量），便于夜间/震动下调音
      expect(director.preview(PetSoundCue.levelUp), isTrue);
      expect(played.map((e) => e.key).toList(), ['decision_high_risk', 'level_up']);
      expect(played.last.silent, isFalse);

      // 白天关闭互动轻音分类后，仅抑制互动类，保留决策提示音
      now = DateTime(2026, 11, 25, 11, 0);
      director.updatePreferences(
        const SoundPreferences(
          interactionSoundsEnabled: false,
          decisionSoundsEnabled: true,
        ),
      );
      expect(director.play(PetSoundCue.careFeed), isFalse);
      expect(director.play(PetSoundCue.decisionArrive), isTrue);
      expect(played.last.key, 'decision_arrive');
    });
  });

  group('设置页「音效反馈」二级页端到端交互测试', () {
    testWidgets('从设置进入音效反馈子页，可切换音量预设、开关并试听窑瓷音色', (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.6;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const PocketPetApp());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      // 切到设置 Tab
      await tester.tap(find.byKey(const ValueKey('tab_settings')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      // 一级设置页应出现「音效反馈」入口
      final soundEntry = find.byKey(const ValueKey('settings_sound_entry'));
      expect(soundEntry, findsOneWidget);
      expect(find.text('温润 · 68%'), findsOneWidget);

      await tester.tap(soundEntry);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));

      // 验证进入音效反馈二级页并可切换「轻柔 45%」预设
      expect(find.byKey(const ValueKey('switch_sound_enabled')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sound_preset_soft')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('45%'), findsOneWidget);

      // 滚动至试听台并点击「金币落袋」
      final coinAudition =
          find.byKey(const ValueKey('sound_audition_coin_drop'));
      await tester.ensureVisible(coinAudition);
      await tester.pump();
      await tester.tap(coinAudition);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(SoundDirector.instance.lastCue.value?.cue, PetSoundCue.coinDrop);

      expect(tester.takeException(), isNull);
    });
  });
}
