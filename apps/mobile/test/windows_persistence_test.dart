import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/protocol/decision_history.dart';
import 'package:pocket_pet_mobile/protocol/models.dart';
import 'package:pocket_pet_mobile/services/ai_model_client.dart';
import 'package:pocket_pet_mobile/services/app_update_service.dart';
import 'package:pocket_pet_mobile/services/desktop_pet_controller.dart';
import 'package:pocket_pet_mobile/services/mac_bridge_client.dart';
import 'package:pocket_pet_mobile/services/notification_models.dart';
import 'package:pocket_pet_mobile/services/sound_models.dart';
import 'package:pocket_pet_mobile/services/voice_timeline.dart';
import 'package:pocket_pet_mobile/storage/pet_backup_codec.dart';
import 'package:pocket_pet_mobile/storage/pet_file_store_io.dart';
import 'package:pocket_pet_mobile/storage/pet_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Windows / Linux 原子文件持久化与本机连接器探测', () {
    test('跨实例重启完整保留宠物快照、决策历史、语音时间轴与全部本机偏好', () async {
      final dir = await Directory.systemTemp.createTemp('pocket_pet_win_store_');
      addTearDown(() async {
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      });
      final statePath = p.join(dir.path, 'pocket_pet_state.json');
      const baseNow = 1764200000000;

      final repo1 = PetRepository(fileStorePath: statePath);
      final initial = createInitialSnapshot(baseNow);
      final renamed = initial.copyWith(
        pet: initial.pet.copyWith(name: '釉丸Win', coins: 288, exp: 140),
      );
      await repo1.saveSnapshot(renamed);

      final decision = PendingDecision(
        decisionId: 'dec-win-1',
        source: 'Codex',
        kind: DecisionKind.approval,
        riskLevel: DecisionRiskLevel.medium,
        title: '确认 Windows 发版打包？',
        summary: '构建 pocket-pet-windows-x64.zip',
        createdAt: baseNow,
        expiresAt: baseNow + 600000,
      );
      await repo1.appendDecisionHistory(
        DecisionHistoryEntry(
          decision: decision,
          outcome: 'approved',
          resolvedAt: baseNow + 5000,
          resolvedFrom: 'mac',
          voiceNote: '通过',
        ),
      );
      await repo1.saveVoiceTimeline([
        const VoiceTimelineEntry(
          id: 'v-1',
          transcript: '今天状态不错',
          replyText: '釉丸也觉得很惬意',
          route: 'mac_mic',
          intent: 'pet',
          action: 'chat',
          timestampMs: baseNow + 6000,
        ),
      ]);
      await repo1.saveNotificationPreferences(
        const NotificationPreferences(enabled: false, quietHoursEnabled: true),
      );
      await repo1.saveSoundPreferences(
        const SoundPreferences(enabled: true, volume: 0.45),
      );
      await repo1.saveDesktopPetPreferences(
        const DesktopPetPreferences(
          roamingEnabled: false,
          followCursor: false,
          petScale: 1.15,
        ),
      );
      await repo1.saveRandomActionsEnabled(false);
      await repo1.saveMacBridgeConfig(
        const MacBridgeConfig(
          baseUrl: 'http://127.0.0.1:18765',
          bearerToken: 'pp_win_test_token',
          bridgeId: 'win-bridge-1',
          enabled: true,
        ),
      );
      await repo1.saveAiModelConfig(
        const AiModelConfig(
          baseUrl: 'http://127.0.0.1:11434/v1',
          model: 'qwen2.5:7b',
          enabled: true,
        ),
      );
      final devId1 = await repo1.loadOrCreateDeviceId('windows');
      expect(devId1, startsWith('windows-'));

      // 确认无残留 .tmp 临时文件
      expect(await File(statePath).exists(), isTrue);
      expect(await File('$statePath.tmp').exists(), isFalse);

      // 新建仓库实例模拟应用冷重启，验证全部字段精准恢复
      final repo2 = PetRepository(fileStorePath: statePath);
      final hydrated = await repo2.hydrate(
        baseNow + 10000,
        fallbackBuilder: createInitialSnapshot,
        queuedRearActionsOverride: const [],
      );
      expect(hydrated.snapshot.pet.name, '釉丸Win');
      expect(hydrated.snapshot.pet.coins, 288);
      expect(hydrated.snapshot.pet.exp, 140);
      expect(hydrated.history, hasLength(1));
      expect(hydrated.history.first.decision.decisionId, 'dec-win-1');
      expect(hydrated.history.first.voiceNote, '通过');

      final timeline = await repo2.loadVoiceTimeline();
      expect(timeline, hasLength(1));
      expect(timeline.first.transcript, '今天状态不错');

      final notif = await repo2.loadNotificationPreferences();
      expect(notif.enabled, isFalse);
      expect(notif.quietHoursEnabled, isTrue);

      final sound = await repo2.loadSoundPreferences();
      expect(sound.volume, closeTo(0.45, 0.01));

      final desktopPrefs = await repo2.loadDesktopPetPreferences();
      expect(desktopPrefs.roamingEnabled, isFalse);
      expect(desktopPrefs.followCursor, isFalse);

      expect(await repo2.loadRandomActionsEnabled(), isFalse);

      final bridgeCfg = await repo2.loadMacBridgeConfig();
      expect(bridgeCfg?.baseUrl, 'http://127.0.0.1:18765');
      expect(bridgeCfg?.bearerToken, 'pp_win_test_token');

      final aiCfg = await repo2.loadAiModelConfig();
      expect(aiCfg.model, 'qwen2.5:7b');
      expect(aiCfg.enabled, isTrue);

      final devId2 = await repo2.loadOrCreateDeviceId('windows');
      expect(devId2, devId1);
    });

    test('存档恢复落盘与损坏 JSON 优雅兜底不崩溃', () async {
      final dir = await Directory.systemTemp.createTemp('pocket_pet_win_bak_');
      addTearDown(() async {
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      });
      final statePath = p.join(dir.path, 'pocket_pet_state.json');
      const nowMs = 1764205000000;

      // 先写入损坏 JSON，验证重启读取优雅回落默认快照
      await File(statePath).writeAsString('{broken_json');
      final brokenRepo = PetRepository(fileStorePath: statePath);
      final recovered = await brokenRepo.hydrate(
        nowMs,
        fallbackBuilder: createInitialSnapshot,
        queuedRearActionsOverride: const [],
      );
      expect(recovered.snapshot.pet.name, isNotEmpty);

      // 备份恢复后重新加载应持久化新名字
      final base = createInitialSnapshot(nowMs);
      final backup = PetBackupPayload(
        exportedAt: nowMs,
        snapshot: base.copyWith(pet: base.pet.copyWith(name: '备份釉丸')),
        history: const [],
        voiceTimeline: const [],
      );
      await brokenRepo.replaceAllFromBackup(backup);

      final reopened = PetRepository(fileStorePath: statePath);
      final afterRestore = await reopened.hydrate(
        nowMs + 1000,
        fallbackBuilder: createInitialSnapshot,
        queuedRearActionsOverride: const [],
      );
      expect(afterRestore.snapshot.pet.name, '备份釉丸');
    });

    test('跨平台读取本地 bridge-config.json 与 Windows 更新包匹配', () async {
      final dir = await Directory.systemTemp.createTemp('pocket_pet_bridge_');
      addTearDown(() async {
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      });
      final cfgFile = File(p.join(dir.path, 'bridge-config.json'));
      await cfgFile.writeAsString(
        jsonEncode({
          'bridgeId': 'win-node-01',
          'bearerToken': 'pp_local_win_123',
          'port': 18766,
        }),
      );

      final parsed = await readLocalBridgeConfigFromHome(
        overridePath: cfgFile.path,
      );
      expect(parsed?['baseUrl'], 'http://127.0.0.1:18766');
      expect(parsed?['bearerToken'], 'pp_local_win_123');
      expect(parsed?['bridgeId'], 'win-node-01');

      final picked = AppUpdateService.pickPreferredAsset(
        const [
          ReleaseAssetInfo(
            name: 'pocket-pet-android-v0.2.0.apk',
            downloadUrl:
                'https://github.com/Theproudcold/pocket-pet/releases/download/v0.2.0/pocket-pet-android-v0.2.0.apk',
          ),
          ReleaseAssetInfo(
            name: 'pocket-pet-windows-x64-setup-v0.2.0.exe',
            downloadUrl:
                'https://github.com/Theproudcold/pocket-pet/releases/download/v0.2.0/pocket-pet-windows-x64-setup-v0.2.0.exe',
          ),
          ReleaseAssetInfo(
            name: 'pocket-pet-windows-x64-v0.2.0.zip',
            downloadUrl:
                'https://github.com/Theproudcold/pocket-pet/releases/download/v0.2.0/pocket-pet-windows-x64-v0.2.0.zip',
          ),
        ],
        'windows',
      );
      expect(picked?.name, 'pocket-pet-windows-x64-setup-v0.2.0.exe');
    });

    test('Windows / Linux 桌面连接器路径解析、Node 探测与免终端自动拉起', () async {
      final dir = await Directory.systemTemp.createTemp('pocket_pet_win_bridge_');
      addTearDown(() async {
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      });

      final exePath = p.join(dir.path, 'PocketPet', 'pocket_pet_mobile.exe');
      final embeddedCli = p.join(
        dir.path,
        'PocketPet',
        'mac-bridge',
        'dist',
        'cli.js',
      );
      final cfgPath = p.join(dir.path, 'bridge-config.json');

      // 1. 解析发行包同级内嵌 mac-bridge/dist/cli.js
      final foundCli = resolveDesktopBridgeCliPath(
        resolvedExecutable: exePath,
        currentDirectory: dir.path,
        environment: const {},
        fileExists: (path) => path == embeddedCli,
      );
      expect(foundCli, embeddedCli);

      // 2. 探测 Windows 常见 Node.js 路径
      const expectedWinNode = r'C:\Program Files\nodejs\node.exe';
      final foundNode = await resolveDesktopNodeExecutable(
        isWindows: true,
        environment: const {'ProgramFiles': r'C:\Program Files'},
        fileExists: (path) => path == expectedWinNode,
      );
      expect(foundNode, expectedWinNode);

      // 3. 连接器未在线时自动后台拉起并等待健康探活与配置落盘
      var healthReady = false;
      String? launchedNode;
      String? launchedCli;
      String? launchedWorkDir;

      final launchRes = await ensureLocalBridgeRunningDesktop(
        bridgeConfigOverridePath: cfgPath,
        resolvedExecutable: exePath,
        currentDirectory: dir.path,
        environment: const {'ProgramFiles': r'C:\Program Files'},
        fileExists: (path) => path == embeddedCli || path == expectedWinNode,
        probeHealth: (port) async => healthReady,
        findNode: () async => expectedWinNode,
        startDetached: (node, cli, workDir) async {
          launchedNode = node;
          launchedCli = cli;
          launchedWorkDir = workDir;
          await File(cfgPath).writeAsString(
            jsonEncode({
              'bridgeId': 'win-auto-01',
              'bearerToken': 'pp_auto_started_123',
              'port': 18765,
            }),
          );
          healthReady = true;
          return true;
        },
        pollInterval: Duration.zero,
        maxWaitPolls: 3,
      );
      expect(launchRes['ok'], isTrue);
      expect(launchRes['started'], isTrue);
      expect(launchRes['running'], isTrue);
      expect(launchedNode, expectedWinNode);
      expect(launchedCli, embeddedCli);
      expect(launchedWorkDir, p.join(dir.path, 'PocketPet', 'mac-bridge'));
      final launchedCfg = launchRes['config'] as Map<String, dynamic>;
      expect(launchedCfg['bearerToken'], 'pp_auto_started_123');

      // 4. 缺失 Node.js 时给出明确中文指引
      final missingNodeRes = await ensureLocalBridgeRunningDesktop(
        bridgeConfigOverridePath: p.join(dir.path, 'missing-cfg.json'),
        resolvedExecutable: exePath,
        currentDirectory: dir.path,
        environment: const {},
        fileExists: (path) => path == embeddedCli,
        probeHealth: (_) async => false,
        findNode: () async => null,
        pollInterval: Duration.zero,
      );
      expect(missingNodeRes['ok'], isFalse);
      expect(missingNodeRes['message'], contains('Node.js'));

      // 5. 缺失连接器构建产物时给出明确中文提示
      final missingCliRes = await ensureLocalBridgeRunningDesktop(
        bridgeConfigOverridePath: p.join(dir.path, 'missing-cfg.json'),
        resolvedExecutable: exePath,
        currentDirectory: dir.path,
        environment: const {},
        fileExists: (_) => false,
        probeHealth: (_) async => false,
        pollInterval: Duration.zero,
      );
      expect(missingCliRes['ok'], isFalse);
      expect(missingCliRes['message'], contains('mac-bridge'));

      // 6. resolveDesktopNodeExecutable 优先命中内嵌 runtime/node.exe（高于系统 Program Files）
      final embeddedNodeWin = p.join(
        dir.path,
        'PocketPet',
        'mac-bridge',
        'runtime',
        'node.exe',
      );
      final preferredEmbedded = await resolveDesktopNodeExecutable(
        isWindows: true,
        bridgeCliPath: embeddedCli,
        environment: const {'ProgramFiles': r'C:\Program Files'},
        fileExists: (path) =>
            path == embeddedNodeWin || path == expectedWinNode,
      );
      expect(preferredEmbedded, embeddedNodeWin);
    });

    test('内嵌连接器按 .bundle-stamp 增量同步到 ~/.pocket-pet/runtime/mac-bridge', () async {
      final root = await Directory.systemTemp.createTemp('pocket_pet_sync_');
      addTearDown(() async {
        if (await root.exists()) {
          await root.delete(recursive: true);
        }
      });

      final installBundleDir = p.join(root.path, 'app', 'mac-bridge');
      final fakeHome = p.join(root.path, 'home');
      final fakeEnv = {'HOME': fakeHome, 'USERPROFILE': fakeHome};

      await Directory(p.join(installBundleDir, 'dist', 'mcp'))
          .create(recursive: true);
      await Directory(p.join(installBundleDir, 'bin')).create(recursive: true);
      await Directory(p.join(installBundleDir, 'runtime'))
          .create(recursive: true);
      await File(p.join(installBundleDir, 'dist', 'cli.js'))
          .writeAsString('console.log("v1");');
      await File(p.join(installBundleDir, 'dist', 'mcp', 'stdioMain.js'))
          .writeAsString('// mcp');
      await File(p.join(installBundleDir, 'bin', 'mcp-server.mjs'))
          .writeAsString('// mcp-bin');
      await File(p.join(installBundleDir, 'bin', 'claude-code-hook.mjs'))
          .writeAsString('// hook-bin');
      await File(p.join(installBundleDir, 'runtime', 'node.exe'))
          .writeAsString('FAKE_NODE_V1');
      await File(p.join(installBundleDir, '.bundle-stamp'))
          .writeAsString('0.2.0+aaa111+node\n');

      // 1. 首次同步完整复制包括 runtime/node.exe 与 .bundle-stamp
      final synced = syncBundledBridgeToStableDir(
        sourceBridgeRoot: installBundleDir,
        isWindows: true,
        environment: fakeEnv,
      );
      final expectedStable =
          p.join(fakeHome, '.pocket-pet', 'runtime', 'mac-bridge');
      expect(synced, expectedStable);
      expect(
        await File(p.join(expectedStable, 'dist', 'cli.js')).readAsString(),
        'console.log("v1");',
      );
      expect(
        await File(p.join(expectedStable, 'runtime', 'node.exe'))
            .readAsString(),
        'FAKE_NODE_V1',
      );

      // 2. 指纹未变时跳过覆盖
      await File(p.join(expectedStable, 'dist', 'cli.js'))
          .writeAsString('sentinel-untouched');
      final skipped = syncBundledBridgeToStableDir(
        sourceBridgeRoot: installBundleDir,
        isWindows: true,
        environment: fakeEnv,
      );
      expect(skipped, expectedStable);
      expect(
        await File(p.join(expectedStable, 'dist', 'cli.js')).readAsString(),
        'sentinel-untouched',
      );

      // 3. 应用更新带来新指纹时触发覆写同步
      await File(p.join(installBundleDir, 'dist', 'cli.js'))
          .writeAsString('console.log("v2");');
      await File(p.join(installBundleDir, '.bundle-stamp'))
          .writeAsString('0.2.1+bbb222+node\n');
      final upgraded = syncBundledBridgeToStableDir(
        sourceBridgeRoot: installBundleDir,
        isWindows: true,
        environment: fakeEnv,
      );
      expect(upgraded, expectedStable);
      expect(
        await File(p.join(expectedStable, 'dist', 'cli.js')).readAsString(),
        'console.log("v2");',
      );
    });
  });
}
