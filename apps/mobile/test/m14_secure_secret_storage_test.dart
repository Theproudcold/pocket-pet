import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/services/ai_model_client.dart';
import 'package:pocket_pet_mobile/services/mac_bridge_client.dart';
import 'package:pocket_pet_mobile/services/secure_secret_store.dart';
import 'package:pocket_pet_mobile/storage/pet_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const nativeChannel = MethodChannel('com.pocketpet/native_bridge');

  group('M14 原生安全凭据仓与 PetRepository 脱敏迁移', () {
    test('保存凭据后磁盘 JSON 脱敏且后续保存快照不会重泄，新实例可完整回填', () async {
      final dir = await Directory.systemTemp.createTemp('pocket_pet_m14_sec_');
      addTearDown(() async {
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      });
      final statePath = p.join(dir.path, 'pocket_pet_state.json');
      final vault = MemorySecureSecretStore();

      const bridgeToken = 'pp_secret_token_alpha_987654';
      const aiKey = 'sk-m14-secret-api-key-omega';

      final repo1 = PetRepository(fileStorePath: statePath, secretStore: vault);
      await repo1.saveMacBridgeConfig(
        const MacBridgeConfig(
          baseUrl: 'http://192.168.1.88:18765',
          bearerToken: bridgeToken,
          bridgeId: 'bridge-sec-1',
        ),
      );
      await repo1.saveAiModelConfig(
        const AiModelConfig(
          baseUrl: 'https://api.openai.com/v1',
          model: 'gpt-4o-mini',
          apiKey: aiKey,
          enabled: true,
        ),
      );

      final rawAfterSave = await File(statePath).readAsString();
      expect(rawAfterSave, isNot(contains(bridgeToken)));
      expect(rawAfterSave, isNot(contains(aiKey)));

      final decodedAfterSave = jsonDecode(rawAfterSave) as Map<String, dynamic>;
      final diskBridge =
          decodedAfterSave[PetRepository.macBridgeConfigKey]
              as Map<String, dynamic>;
      final diskAi =
          decodedAfterSave[PetRepository.aiModelConfigKey]
              as Map<String, dynamic>;
      expect(diskBridge['bearerToken'], '');
      expect(diskBridge['tokenStoredSecurely'], isTrue);
      expect(diskAi['apiKey'], '');
      expect(diskAi['apiKeyStoredSecurely'], isTrue);

      // 验证加密仓确实写入
      expect(vault.peek(SecureSecretKeys.bridgeBearerToken), bridgeToken);
      expect(vault.peek(SecureSecretKeys.aiModelApiKey), aiKey);

      // 紧接着触发 saveSnapshot -> _flushFileStore()，验证不会把内存明文重泄到磁盘
      const now = 1764300000000;
      final snap = createInitialSnapshot(now);
      await repo1.saveSnapshot(
        snap.copyWith(pet: snap.pet.copyWith(name: '釉丸安全态')),
      );

      final rawAfterSnapshot = await File(statePath).readAsString();
      expect(rawAfterSnapshot, isNot(contains(bridgeToken)));
      expect(rawAfterSnapshot, isNot(contains(aiKey)));

      // 全新仓储实例共享同一加密仓与文件存储，完整恢复真实凭据
      final repo2 = PetRepository(fileStorePath: statePath, secretStore: vault);
      final restoredBridge = await repo2.loadMacBridgeConfig();
      final restoredAi = await repo2.loadAiModelConfig();
      expect(restoredBridge?.baseUrl, 'http://192.168.1.88:18765');
      expect(restoredBridge?.bearerToken, bridgeToken);
      expect(restoredBridge?.bridgeId, 'bridge-sec-1');
      expect(restoredAi.model, 'gpt-4o-mini');
      expect(restoredAi.apiKey, aiKey);
      expect(restoredAi.enabled, isTrue);
    });

    test('读取历史明文存档时自动迁移至加密仓并擦除磁盘明文', () async {
      final dir = await Directory.systemTemp.createTemp('pocket_pet_m14_mig_');
      addTearDown(() async {
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      });
      final statePath = p.join(dir.path, 'pocket_pet_state.json');

      const legacyToken = 'pp_legacy_disk_token_001';
      const legacyKey = 'sk-legacy-disk-key-002';

      await File(statePath).writeAsString(
        jsonEncode({
          'schemaVersion': 1,
          'updatedAt': 1764300000000,
          PetRepository.macBridgeConfigKey: {
            'baseUrl': 'http://127.0.0.1:18765',
            'bearerToken': legacyToken,
            'sttProvider': 'cloud',
            'enabled': true,
          },
          PetRepository.aiModelConfigKey: {
            'baseUrl': 'https://api.openai.com/v1',
            'model': 'gpt-4o-mini',
            'apiKey': legacyKey,
            'enabled': true,
          },
        }),
      );

      final vault = MemorySecureSecretStore();
      final repo = PetRepository(fileStorePath: statePath, secretStore: vault);

      final migratedBridge = await repo.loadMacBridgeConfig();
      final migratedAi = await repo.loadAiModelConfig();

      expect(migratedBridge?.bearerToken, legacyToken);
      expect(migratedAi.apiKey, legacyKey);
      expect(vault.peek(SecureSecretKeys.bridgeBearerToken), legacyToken);
      expect(vault.peek(SecureSecretKeys.aiModelApiKey), legacyKey);

      final scrubbedDisk = await File(statePath).readAsString();
      expect(scrubbedDisk, isNot(contains(legacyToken)));
      expect(scrubbedDisk, isNot(contains(legacyKey)));
      final scrubbedJson = jsonDecode(scrubbedDisk) as Map<String, dynamic>;
      expect(
        (scrubbedJson[PetRepository.macBridgeConfigKey]
            as Map<String, dynamic>)['tokenStoredSecurely'],
        isTrue,
      );
      expect(
        (scrubbedJson[PetRepository.aiModelConfigKey]
            as Map<String, dynamic>)['apiKeyStoredSecurely'],
        isTrue,
      );
    });

    test('解绑桥接与清空 AI 密钥时同步清理加密仓，避免二次加载复活旧凭据', () async {
      final dir = await Directory.systemTemp.createTemp('pocket_pet_m14_del_');
      addTearDown(() async {
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      });
      final statePath = p.join(dir.path, 'pocket_pet_state.json');
      final vault = MemorySecureSecretStore();
      final repo1 = PetRepository(fileStorePath: statePath, secretStore: vault);

      await repo1.saveMacBridgeConfig(
        const MacBridgeConfig(
          baseUrl: 'http://127.0.0.1:18765',
          bearerToken: 'pp_temp_token',
        ),
      );
      await repo1.saveAiModelConfig(
        const AiModelConfig(
          baseUrl: 'https://api.openai.com/v1',
          model: 'gpt-4o-mini',
          apiKey: 'sk-temp-key',
          enabled: true,
        ),
      );
      expect(vault.containsKey(SecureSecretKeys.bridgeBearerToken), isTrue);
      expect(vault.containsKey(SecureSecretKeys.aiModelApiKey), isTrue);

      await repo1.saveMacBridgeConfig(null);
      await repo1.saveAiModelConfig(
        const AiModelConfig(
          baseUrl: 'http://127.0.0.1:11434/v1',
          model: 'qwen2.5',
          apiKey: '',
          enabled: true,
        ),
      );

      expect(vault.containsKey(SecureSecretKeys.bridgeBearerToken), isFalse);
      expect(vault.containsKey(SecureSecretKeys.aiModelApiKey), isFalse);

      final repo2 = PetRepository(fileStorePath: statePath, secretStore: vault);
      expect(await repo2.loadMacBridgeConfig(), isNull);
      final ai2 = await repo2.loadAiModelConfig();
      expect(ai2.apiKey, '');
      expect(ai2.baseUrl, 'http://127.0.0.1:11434/v1');
    });

    test('NoopSecureSecretStore 场景下优雅回落至文件存储并可完整读回', () async {
      final dir = await Directory.systemTemp.createTemp('pocket_pet_m14_noop_');
      addTearDown(() async {
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      });
      final statePath = p.join(dir.path, 'pocket_pet_state.json');

      final repo1 = PetRepository(
        fileStorePath: statePath,
        secretStore: const NoopSecureSecretStore(),
      );
      await repo1.saveMacBridgeConfig(
        const MacBridgeConfig(
          baseUrl: 'http://127.0.0.1:18765',
          bearerToken: 'pp_fallback_tok',
        ),
      );
      await repo1.saveAiModelConfig(
        const AiModelConfig(
          baseUrl: 'https://api.openai.com/v1',
          model: 'gpt-4o-mini',
          apiKey: 'sk-fallback-key',
          enabled: true,
        ),
      );

      final repo2 = PetRepository(
        fileStorePath: statePath,
        secretStore: const NoopSecureSecretStore(),
      );
      expect((await repo2.loadMacBridgeConfig())?.bearerToken, 'pp_fallback_tok');
      expect((await repo2.loadAiModelConfig()).apiKey, 'sk-fallback-key');
    });

    test('NativeSecureSecretStore 正确转发 MethodChannel 调用并在 MissingPluginException 优雅降级', () async {
      final calls = <MethodCall>[];
      final nativeMap = <String, String>{};
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

      messenger.setMockMethodCallHandler(nativeChannel, (call) async {
        calls.add(call);
        final args = (call.arguments as Map?)?.cast<String, dynamic>() ?? {};
        final key = args['key'] as String? ?? '';
        switch (call.method) {
          case 'writeSecureSecret':
            final val = args['value'] as String? ?? '';
            if (val.isEmpty) {
              nativeMap.remove(key);
            } else {
              nativeMap[key] = val;
            }
            return true;
          case 'readSecureSecret':
            return nativeMap[key];
          case 'deleteSecureSecret':
            nativeMap.remove(key);
            return true;
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(nativeChannel, null);
      });

      final store = NativeSecureSecretStore();
      // 非法键名应在本地被拦截，不触达原生通道
      expect(await store.write('../bad', 'x'), isFalse);
      expect(await store.read('BAD_KEY'), isNull);
      expect(calls, isEmpty);

      expect(
        await store.write(SecureSecretKeys.bridgeBearerToken, 'tok_mc_1'),
        isTrue,
      );
      expect(
        await store.read(SecureSecretKeys.bridgeBearerToken),
        'tok_mc_1',
      );
      expect(await store.delete(SecureSecretKeys.bridgeBearerToken), isTrue);
      expect(await store.read(SecureSecretKeys.bridgeBearerToken), isNull);

      expect(
        calls.map((c) => c.method).toList(),
        ['writeSecureSecret', 'readSecureSecret', 'deleteSecureSecret', 'readSecureSecret'],
      );

      // 模拟旧宿主未注册通道，触发 MissingPluginException 安全降级
      messenger.setMockMethodCallHandler(nativeChannel, null);
      expect(
        await store.write(SecureSecretKeys.aiModelApiKey, 'sk-test'),
        isFalse,
      );
      expect(await store.read(SecureSecretKeys.aiModelApiKey), isNull);
      expect(await store.delete(SecureSecretKeys.aiModelApiKey), isFalse);
    });
  });
}
