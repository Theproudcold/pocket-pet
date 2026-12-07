import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/screens/settings/settings_view_data.dart';
import 'package:pocket_pet_mobile/screens/settings/stt_settings_page.dart';
import 'package:pocket_pet_mobile/services/mac_bridge_client.dart';
import 'package:pocket_pet_mobile/services/native_bridge.dart';
import 'package:pocket_pet_mobile/services/notification_models.dart';
import 'package:pocket_pet_mobile/services/secure_secret_store.dart';
import 'package:pocket_pet_mobile/services/stt/openai_stt_client.dart';
import 'package:pocket_pet_mobile/services/stt/sherpa_onnx_engine.dart';
import 'package:pocket_pet_mobile/services/stt/stt_config.dart';
import 'package:pocket_pet_mobile/services/stt/stt_coordinator.dart';
import 'package:pocket_pet_mobile/services/stt/stt_model_io.dart';
import 'package:pocket_pet_mobile/services/stt/stt_model_manager.dart';
import 'package:pocket_pet_mobile/services/stt/stt_multipart_transport.dart';
import 'package:pocket_pet_mobile/services/stt/wav_audio_utils.dart';
import 'package:pocket_pet_mobile/storage/pet_backup_codec.dart';
import 'package:pocket_pet_mobile/storage/pet_repository.dart';
import 'package:pocket_pet_mobile/theme/direction_a_theme.dart';
import 'package:pocket_pet_mobile/widgets/voice_overlay_sheet.dart';

class _RecordingMultipartTransport implements SttMultipartTransport {
  final List<
      ({
        Uri uri,
        Map<String, String> headers,
        Uint8List bodyBytes,
        String contentType,
      })> calls = [];

  int statusCode = 200;
  String responseBody = '{"text":"<|zh|><|NEUTRAL|><|Speech|> 给釉丸喂点吃的 "}';
  Object? errorToThrow;

  @override
  Future<SttMultipartResponse> postMultipart({
    required Uri uri,
    required Map<String, String> headers,
    required Uint8List bodyBytes,
    required String contentType,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    calls.add((
      uri: uri,
      headers: Map<String, String>.from(headers),
      bodyBytes: bodyBytes,
      contentType: contentType,
    ));
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    return SttMultipartResponse(statusCode: statusCode, body: responseBody);
  }
}

class _FakeLocalOfflineSttEngine implements LocalOfflineSttEngine {
  int transcribeCallCount = 0;
  String? lastModelPath;
  String? lastTokensPath;
  String? lastLanguage;
  int? lastSampleRate;
  Float32List? lastSamples;
  String nextText = '<|zh|><|HAPPY|><|Speech|>帮我 批准   这个指令';

  @override
  Future<String> transcribe({
    required String modelPath,
    required String tokensPath,
    required Float32List samples,
    required int sampleRate,
    required String language,
  }) async {
    transcribeCallCount += 1;
    lastModelPath = modelPath;
    lastTokensPath = tokensPath;
    lastLanguage = language;
    lastSampleRate = sampleRate;
    lastSamples = samples;
    return nextText;
  }

  @override
  Future<void> dispose() async {}
}

class _RealHttpOverrides extends HttpOverrides {}

HttpClient _createRealLoopbackHttpClient() =>
    HttpOverrides.runWithHttpOverrides(
      HttpClient.new,
      _RealHttpOverrides(),
    );

class _FakeSttModelManager implements SttModelManager {
  _FakeSttModelManager(this.status);

  SttModelStatus status;

  @override
  Future<void> deleteModel() async {
    status = SttModelStatus.empty;
  }

  @override
  Future<SttModelStatus> downloadModel({
    SttModelMirror mirror = SttModelMirror.modelscope,
    void Function(SttModelDownloadProgress progress)? onProgress,
    SttDownloadCancelToken? cancelToken,
  }) async =>
      status;

  @override
  Future<SttModelStatus> importFromDirectory(String sourceDir) async => status;

  @override
  Future<SttModelStatus> inspectStatus({String? overrideDir}) async => status;

  @override
  Future<String?> resolveDefaultModelsRoot() async => status.directoryPath;
}

Uint8List _buildVoiceWavWithSine({
  int sampleRate = 16000,
  int leadSilenceMs = 500,
  int voiceMs = 400,
  int tailSilenceMs = 500,
}) {
  final leadCount = (sampleRate * leadSilenceMs) ~/ 1000;
  final voiceCount = (sampleRate * voiceMs) ~/ 1000;
  final tailCount = (sampleRate * tailSilenceMs) ~/ 1000;
  final total = leadCount + voiceCount + tailCount;
  final pcm = Int16List(total);
  for (var i = 0; i < voiceCount; i++) {
    final t = i / sampleRate;
    pcm[leadCount + i] = (math.sin(2 * math.pi * 440 * t) * 14000).round();
  }
  return WavAudioUtils.encodePcm16ToWav(pcm, sampleRate: sampleRate);
}

SettingsViewData _makeSttSettingsViewData({
  required SttConfig sttConfig,
  SttModelStatus sttModelStatus = SttModelStatus.empty,
  ValueNotifier<SttModelDownloadProgress?>? progressNotifier,
  Future<({bool ok, String message})> Function(SttConfig, {bool clearApiKey})?
      onSaveSttConfig,
  Future<SttTestResult> Function(SttConfig)? onTestSttConfig,
  Future<({bool ok, String message})> Function(SttModelMirror)?
      onDownloadSttModel,
  VoidCallback? onCancelSttModelDownload,
}) {
  return SettingsViewData(
    snapshot: createInitialSnapshot(1700000000000),
    hapticsEnabled: true,
    onToggleHaptics: (_) {},
    notificationPreferences: const NotificationPreferences(),
    notificationPermission: NotificationPermissionStatus.granted,
    scheduledNotifications: const [],
    onUpdateNotificationPreferences: (_) {},
    iosLiveActivityEnabled: false,
    capabilities: const NativeDeviceCapabilities(
      platform: 'macos',
      hasShizukuInstalled: false,
      providerAuthority: 'local',
      iosLiveActivitySupported: false,
      macBridgeConfigured: false,
    ),
    onUpdateCalibration: (_) {},
    onToggleIosLiveActivity: (_) {},
    onExportRearScreen: (_, {required preferShizuku, slotId}) async =>
        const RearScreenExportResult(
      success: false,
      channel: 'unsupported',
      outputPath: '',
      message: '',
    ),
    onToggleMacBridge: () {},
    sttConfig: sttConfig,
    sttModelStatus: sttModelStatus,
    sttDownloadProgressListenable: progressNotifier,
    onSaveSttConfig: onSaveSttConfig,
    onTestSttConfig: onTestSttConfig,
    onDownloadSttModel: onDownloadSttModel,
    onCancelSttModelDownload: onCancelSttModelDownload,
  );
}

void main() {
  group('WavAudioUtils PCM16/WAV 编解码与 SenseVoice 清洗', () {
    test('encodePcm16ToWav 与 parseWavPcm16 往返保持采样率与幅度一致', () {
      final pcm = Int16List.fromList([0, 16384, -16384, 32767, -32768]);
      final wav = WavAudioUtils.encodePcm16ToWav(pcm, sampleRate: 16000);
      expect(wav.length, 44 + pcm.length * 2);
      expect(String.fromCharCodes(wav, 0, 4), 'RIFF');
      expect(String.fromCharCodes(wav, 8, 12), 'WAVE');

      final parsed = WavAudioUtils.parseWavPcm16(wav);
      expect(parsed.sampleRate, 16000);
      expect(parsed.channels, 1);
      expect(parsed.samplesFloat32.length, pcm.length);
      expect(parsed.samplesFloat32[1], closeTo(0.5, 0.001));
      expect(parsed.samplesFloat32[2], closeTo(-0.5, 0.001));
      expect(parsed.samplesFloat32[4], closeTo(-1.0, 0.001));
    });

    test('buildSilentWavBytes 与 trimAndInspectWaveform 识别静音并精准裁剪首尾空白', () {
      final silentWav = WavAudioUtils.buildSilentWavBytes(durationMs: 500);
      final silentParsed = WavAudioUtils.parseWavPcm16(silentWav);
      expect(silentParsed.durationMs, 500);
      final silentInspect = WavAudioUtils.trimAndInspectWaveform(
        silentParsed.samplesFloat32,
        sampleRate: silentParsed.sampleRate,
      );
      expect(silentInspect.isSilent, isTrue);

      final voiceWav = _buildVoiceWavWithSine(
        leadSilenceMs: 700,
        voiceMs: 300,
        tailSilenceMs: 700,
      );
      final voiceParsed = WavAudioUtils.parseWavPcm16(voiceWav);
      final voiceInspect = WavAudioUtils.trimAndInspectWaveform(
        voiceParsed.samplesFloat32,
        sampleRate: voiceParsed.sampleRate,
      );
      expect(voiceInspect.isSilent, isFalse);
      // 总长 1.7s -> 有效人声 0.3s + 前后各 0.2s 缓冲 = 约 0.7s
      expect(voiceInspect.samples.length, lessThan(voiceParsed.samplesFloat32.length));
      expect(voiceInspect.samples.length, greaterThan((16000 * 0.5).round()));
    });

    test('cleanSenseVoiceTranscript 清除 <|lang|><|emotion|> 标签并规范空白', () {
      const raw = ' <|zh|>  <|NEUTRAL|><|Speech|> 打开   客厅\n状态  ';
      expect(WavAudioUtils.cleanSenseVoiceTranscript(raw), '打开 客厅 状态');
    });
  });

  group('SttConfig、PetRepository 凭据隔离与备份脱敏', () {
    test('SttConfig JSON 往返、URL 校验与 loopback 识别正确', () {
      const cfg = SttConfig(
        mode: SttMode.customOpenAi,
        language: 'zh',
        customBaseUrl: 'http://127.0.0.1:8000/v1/',
        customModel: 'Systran/faster-whisper-small',
        customApiKey: '',
        localModelDirOverride: '/tmp/models',
        modelDownloadMirror: SttModelMirror.huggingface,
      );
      expect(cfg.normalizedBaseUrl, 'http://127.0.0.1:8000/v1');
      expect(cfg.isLoopback, isTrue);
      expect(cfg.hasValidCustomCredentials, isTrue);
      expect(SttConfig.validateBaseUrl('ws://bad.local'), isNotNull);
      expect(SttConfig.validateBaseUrl('https://api.openai.com/v1'), isNull);

      final restored = SttConfig.fromJson(cfg.toJson());
      expect(restored.mode, SttMode.customOpenAi);
      expect(restored.normalizedBaseUrl, 'http://127.0.0.1:8000/v1');
      expect(restored.modelDownloadMirror, SttModelMirror.huggingface);
      expect(restored.localModelDirOverride, '/tmp/models');
    });

    test('PetRepository 将 customApiKey 存入加密仓，磁盘 JSON 脱敏且备份不包含密钥', () async {
      final dir = await Directory.systemTemp.createTemp('pocket_pet_stt_repo_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final statePath = p.join(dir.path, 'state.json');
      final vault = MemorySecureSecretStore();
      const sttSecret = 'sk-stt-vault-secret-8899';

      final repo1 = PetRepository(fileStorePath: statePath, secretStore: vault);
      await repo1.saveSttConfig(
        const SttConfig(
          mode: SttMode.customOpenAi,
          language: 'zh',
          customBaseUrl: 'https://api.siliconflow.cn/v1',
          customModel: 'FunAudioLLM/SenseVoiceSmall',
          customApiKey: sttSecret,
        ),
      );

      final rawDisk = await File(statePath).readAsString();
      expect(rawDisk, isNot(contains(sttSecret)));
      final decodedDisk = jsonDecode(rawDisk) as Map<String, dynamic>;
      final sttJson =
          decodedDisk[PetRepository.sttConfigKey] as Map<String, dynamic>;
      expect(sttJson['customApiKey'], '');
      expect(sttJson['apiKeyStoredSecurely'], isTrue);
      expect(vault.peek(SecureSecretKeys.sttApiKey), sttSecret);

      // 备份编码严禁携带 STT 配置或密钥
      final snap = createInitialSnapshot(1700000000000);
      final backup = PetBackupCodec.encode(snapshot: snap);
      expect(backup, isNot(contains(sttSecret)));

      final repo2 = PetRepository(fileStorePath: statePath, secretStore: vault);
      final reloaded = await repo2.loadSttConfig();
      expect(reloaded.mode, SttMode.customOpenAi);
      expect(reloaded.customApiKey, sttSecret);
      expect(reloaded.customModel, 'FunAudioLLM/SenseVoiceSmall');
    });
  });

  group('IoSttModelManager 下载、SHA-256 校验、镜像回退、取消与目录导入', () {
    late HttpServer server;
    late Directory appDir;
    late Uint8List fakeOnnxBytes;
    late Uint8List fakeTokensBytes;
    late String fakeOnnxSha;
    late String fakeTokensSha;

    setUp(() async {
      appDir = await Directory.systemTemp.createTemp('pocket_pet_model_mgr_');
      fakeOnnxBytes = Uint8List.fromList(
        List<int>.generate(4096, (i) => (i * 17 + 3) & 0xff),
      );
      fakeTokensBytes = Uint8List.fromList(utf8.encode('0 <unk>\n1 你\n2 好\n'));
      fakeOnnxSha = sha256.convert(fakeOnnxBytes).toString();
      fakeTokensSha = sha256.convert(fakeTokensBytes).toString();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    });

    tearDown(() async {
      await server.close(force: true);
      if (await appDir.exists()) {
        await appDir.delete(recursive: true);
      }
    });

    List<SttModelArtifactSpec> testArtifacts() => [
          SttModelArtifactSpec(
            fileName: 'model.int8.onnx',
            expectedBytes: fakeOnnxBytes.length,
            expectedSha256: fakeOnnxSha,
          ),
          SttModelArtifactSpec(
            fileName: 'tokens.txt',
            expectedBytes: fakeTokensBytes.length,
            expectedSha256: fakeTokensSha,
          ),
        ];

    test('正常多文件下载 + 流式 SHA-256 校验通过并支持 deleteModel 清理', () async {
      server.listen((req) async {
        final name = req.uri.pathSegments.last;
        final payload = name == 'model.int8.onnx' ? fakeOnnxBytes : fakeTokensBytes;
        req.response.statusCode = 200;
        req.response.contentLength = payload.length;
        req.response.add(payload);
        await req.response.close();
      });

      final manager = IoSttModelManager(
        resolveAppDataDir: () async => appDir.path,
        artifacts: testArtifacts(),
        urlResolver: (fileName, _) => [
          Uri.parse('http://127.0.0.1:${server.port}/primary/$fileName'),
        ],
        httpClientFactory: _createRealLoopbackHttpClient,
      );

      final before = await manager.inspectStatus();
      expect(before.ready, isFalse);

      final progresses = <SttModelDownloadProgress>[];
      final after = await manager.downloadModel(
        onProgress: progresses.add,
      );
      expect(after.ready, isTrue);
      expect(after.modelPath, endsWith('model.int8.onnx'));
      expect(after.tokensPath, endsWith('tokens.txt'));
      expect(await File(p.join(after.directoryPath, '.verified.json')).exists(),
          isTrue);
      expect(progresses, isNotEmpty);

      await manager.deleteModel();
      final afterDelete = await manager.inspectStatus();
      expect(afterDelete.ready, isFalse);
      expect(await Directory(after.directoryPath).exists(), isFalse);
    });

    test('SHA-256 不匹配拒绝落盘并清理 .part 临时文件', () async {
      server.listen((req) async {
        final name = req.uri.pathSegments.last;
        // 保持长度一致但篡改首字节，触发 SHA-256 校验失败
        final payload = Uint8List.fromList(
          name == 'model.int8.onnx' ? fakeOnnxBytes : fakeTokensBytes,
        );
        payload[0] ^= 0xff;
        req.response.statusCode = 200;
        req.response.contentLength = payload.length;
        req.response.add(payload);
        await req.response.close();
      });

      final manager = IoSttModelManager(
        resolveAppDataDir: () async => appDir.path,
        artifacts: testArtifacts(),
        urlResolver: (fileName, _) => [
          Uri.parse('http://127.0.0.1:${server.port}/bad/$fileName'),
        ],
        httpClientFactory: _createRealLoopbackHttpClient,
      );

      await expectLater(
        () => manager.downloadModel(),
        throwsA(isA<FormatException>()),
      );
      final root = (await manager.resolveDefaultModelsRoot())!;
      expect(await File(p.join(root, 'model.int8.onnx')).exists(), isFalse);
      expect(await File(p.join(root, 'model.int8.onnx.part')).exists(), isFalse);
      expect((await manager.inspectStatus()).ready, isFalse);
    });

    test('主镜像返回 500 时自动回退到备用镜像完成下载', () async {
      final hits = <String>[];
      server.listen((req) async {
        hits.add(req.uri.path);
        if (req.uri.pathSegments.first == 'mirror1') {
          req.response.statusCode = 500;
          await req.response.close();
          return;
        }
        final name = req.uri.pathSegments.last;
        final payload = name == 'model.int8.onnx' ? fakeOnnxBytes : fakeTokensBytes;
        req.response.statusCode = 200;
        req.response.contentLength = payload.length;
        req.response.add(payload);
        await req.response.close();
      });

      final manager = IoSttModelManager(
        resolveAppDataDir: () async => appDir.path,
        artifacts: testArtifacts(),
        urlResolver: (fileName, _) => [
          Uri.parse('http://127.0.0.1:${server.port}/mirror1/$fileName'),
          Uri.parse('http://127.0.0.1:${server.port}/mirror2/$fileName'),
        ],
        httpClientFactory: _createRealLoopbackHttpClient,
      );

      final status = await manager.downloadModel();
      expect(status.ready, isTrue);
      expect(hits, contains('/mirror1/model.int8.onnx'));
      expect(hits, contains('/mirror2/model.int8.onnx'));
    });

    test('下载中途取消会抛出 SttModelDownloadCancelledException 并清理 .part',
        () async {
      final firstChunkSent = Completer<void>();
      final releaseServer = Completer<void>();
      addTearDown(() {
        if (!releaseServer.isCompleted) {
          releaseServer.complete();
        }
      });
      server.listen((req) async {
        req.response.statusCode = 200;
        req.response.contentLength = fakeOnnxBytes.length;
        req.response.add(fakeOnnxBytes.sublist(0, 512));
        await req.response.flush();
        if (!firstChunkSent.isCompleted) {
          firstChunkSent.complete();
        }
        await releaseServer.future;
        await req.response.close().catchError((_) {});
      });

      final manager = IoSttModelManager(
        resolveAppDataDir: () async => appDir.path,
        artifacts: testArtifacts(),
        urlResolver: (fileName, _) => [
          Uri.parse('http://127.0.0.1:${server.port}/slow/$fileName'),
        ],
        httpClientFactory: _createRealLoopbackHttpClient,
      );

      final token = SttDownloadCancelToken();
      final future = manager.downloadModel(cancelToken: token);
      await firstChunkSent.future;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      token.cancel();

      await expectLater(
        future,
        throwsA(isA<SttModelDownloadCancelledException>()),
      );
      if (!releaseServer.isCompleted) {
        releaseServer.complete();
      }
      final root = (await manager.resolveDefaultModelsRoot())!;
      expect(await File(p.join(root, 'model.int8.onnx.part')).exists(), isFalse);
      expect(await File(p.join(root, 'model.int8.onnx')).exists(), isFalse);
    });

    test('importFromDirectory 校验目录必备文件，齐全时可直接就绪', () async {
      final manualDir = Directory(p.join(appDir.path, 'manual_import'));
      await manualDir.create(recursive: true);

      final manager = IoSttModelManager(
        resolveAppDataDir: () async => appDir.path,
      );

      await expectLater(
        () => manager.importFromDirectory(manualDir.path),
        throwsA(isA<FormatException>()),
      );

      await File(p.join(manualDir.path, 'model.onnx'))
          .writeAsBytes(fakeOnnxBytes, flush: true);
      await File(p.join(manualDir.path, 'tokens.txt'))
          .writeAsBytes(fakeTokensBytes, flush: true);

      final imported = await manager.importFromDirectory(manualDir.path);
      expect(imported.ready, isTrue);
      expect(imported.isCustomDirectory, isTrue);
      expect(imported.modelPath, endsWith('model.onnx'));
    });
  });

  group('OpenAiSttClient 与 SttCoordinator 行为验证', () {
    test('OpenAiSttClient 正确组装 multipart 字段、auto 省略 language、401/404 映射与连通测试',
        () async {
      final transport = _RecordingMultipartTransport();
      final client = OpenAiSttClient(transport: transport);
      final wav = _buildVoiceWavWithSine();

      // 1. remote 带 key + language=auto 不发 language 字段
      const remoteCfg = SttConfig(
        mode: SttMode.customOpenAi,
        language: 'auto',
        customBaseUrl: 'https://api.siliconflow.cn/v1/',
        customModel: 'FunAudioLLM/SenseVoiceSmall',
        customApiKey: 'sk-open-stt-1',
      );
      final resOk = await client.transcribeWav(config: remoteCfg, wavBytes: wav);
      expect(resOk.ok, isTrue);
      expect(resOk.text, '给釉丸喂点吃的');
      expect(transport.calls.single.uri.toString(),
          'https://api.siliconflow.cn/v1/audio/transcriptions');
      expect(
          transport.calls.single.headers['Authorization'], 'Bearer sk-open-stt-1');
      final bodyText = latin1.decode(transport.calls.single.bodyBytes);
      expect(bodyText, contains('name="model"'));
      expect(bodyText, contains('FunAudioLLM/SenseVoiceSmall'));
      expect(bodyText, isNot(contains('name="language"')));

      // 2. loopback 免 key + language=zh 发送 language 字段
      const loopCfg = SttConfig(
        mode: SttMode.customOpenAi,
        language: 'zh',
        customBaseUrl: 'http://127.0.0.1:8000/v1',
        customModel: 'Systran/faster-whisper-small',
      );
      await client.transcribeWav(config: loopCfg, wavBytes: wav);
      expect(transport.calls[1].headers.containsKey('Authorization'), isFalse);
      final bodyText2 = latin1.decode(transport.calls[1].bodyBytes);
      expect(bodyText2, contains('name="language"'));
      expect(bodyText2, contains('zh'));

      // 3. 401 & 404 错误映射
      transport.statusCode = 401;
      final res401 = await client.transcribeWav(config: remoteCfg, wavBytes: wav);
      expect(res401.ok, isFalse);
      expect(res401.errorCode, 'unauthorized');

      transport.statusCode = 404;
      final res404 = await client.transcribeWav(config: remoteCfg, wavBytes: wav);
      expect(res404.ok, isFalse);
      expect(res404.errorCode, 'not_found');

      // 4. testConnection 发送 0.5s 静音 WAV 并返回连通结果
      transport.statusCode = 200;
      transport.responseBody = '{"text":""}';
      final probe = await client.testConnection(remoteCfg);
      expect(probe.ok, isTrue);
      expect(probe.message, contains('已连通'));
    });

    test('SttCoordinator 校验模型未下载、静音前置拦截、离线推理委托与自定义路由', () async {
      final engine = _FakeLocalOfflineSttEngine();
      final transport = _RecordingMultipartTransport();
      final modelMgr = _FakeSttModelManager(SttModelStatus.empty);
      final coordinator = SttCoordinator(
        modelManager: modelMgr,
        localEngine: engine,
        openAiClient: OpenAiSttClient(transport: transport),
      );

      final voiceWav = _buildVoiceWavWithSine();
      final silentWav = WavAudioUtils.buildSilentWavBytes(durationMs: 600);

      // 1. 纯静音在进入任何推理前即拦截
      final silentRes = await coordinator.transcribeCapturedWav(
        config: const SttConfig(mode: SttMode.localSherpa),
        wavBytes: silentWav,
      );
      expect(silentRes.ok, isFalse);
      expect(silentRes.errorCode, 'silence');
      expect(engine.transcribeCallCount, 0);

      // 2. 内置模型未下载时返回 model_not_downloaded
      final missingRes = await coordinator.transcribeCapturedWav(
        config: const SttConfig(mode: SttMode.localSherpa),
        wavBytes: voiceWav,
      );
      expect(missingRes.ok, isFalse);
      expect(missingRes.errorCode, 'model_not_downloaded');
      expect(engine.transcribeCallCount, 0);

      // 3. 模型就绪时委托本地引擎并清洗 SenseVoice 标签
      modelMgr.status = const SttModelStatus(
        ready: true,
        directoryPath: '/tmp/sv',
        modelPath: '/tmp/sv/model.int8.onnx',
        tokensPath: '/tmp/sv/tokens.txt',
      );
      final okLocal = await coordinator.transcribeCapturedWav(
        config: const SttConfig(mode: SttMode.localSherpa, language: 'zh'),
        wavBytes: voiceWav,
      );
      expect(okLocal.ok, isTrue);
      expect(okLocal.text, '帮我 批准 这个指令');
      expect(engine.transcribeCallCount, 1);
      expect(engine.lastLanguage, 'zh');

      // 4. customOpenAi 路由委托至 OpenAiSttClient
      final okCustom = await coordinator.transcribeCapturedWav(
        config: const SttConfig(
          mode: SttMode.customOpenAi,
          customBaseUrl: 'http://127.0.0.1:8000/v1',
          customModel: 'Systran/faster-whisper-small',
        ),
        wavBytes: voiceWav,
      );
      expect(okCustom.ok, isTrue);
      expect(okCustom.text, '给釉丸喂点吃的');
      expect(transport.calls, hasLength(1));
    });
  });

  group('SttSettingsPage 与 VoiceOverlaySheet Widget 交互测试', () {
    testWidgets('SttSettingsPage 支持三模式切换、预设填充、测试保存以及下载进度与取消',
        (tester) async {
      final progressNotifier =
          ValueNotifier<SttModelDownloadProgress?>(null);
      addTearDown(progressNotifier.dispose);

      SttConfig? savedCfg;
      SttConfig? testedCfg;
      var cancelDownloadCalled = false;
      final downloadCompleter = Completer<({bool ok, String message})>();

      late ValueNotifier<SettingsViewData> dataNotifier;
      dataNotifier = ValueNotifier(
        _makeSttSettingsViewData(
          sttConfig: const SttConfig(mode: SttMode.localSherpa),
          sttModelStatus: SttModelStatus.empty,
          progressNotifier: progressNotifier,
          onSaveSttConfig: (cfg, {clearApiKey = false}) async {
            savedCfg = cfg;
            dataNotifier.value = _makeSttSettingsViewData(
              sttConfig: cfg,
              sttModelStatus: SttModelStatus.empty,
              progressNotifier: progressNotifier,
              onSaveSttConfig: dataNotifier.value.onSaveSttConfig,
              onTestSttConfig: dataNotifier.value.onTestSttConfig,
              onDownloadSttModel: dataNotifier.value.onDownloadSttModel,
              onCancelSttModelDownload:
                  dataNotifier.value.onCancelSttModelDownload,
            );
            return (ok: true, message: '已保存语音识别设置');
          },
          onTestSttConfig: (cfg) async {
            testedCfg = cfg;
            return SttTestResult(
              ok: true,
              latencyMs: 32,
              message: 'STT 接口已连通 ${cfg.trimmedModel}（32ms）',
            );
          },
          onDownloadSttModel: (_) => downloadCompleter.future,
          onCancelSttModelDownload: () {
            cancelDownloadCalled = true;
            if (!downloadCompleter.isCompleted) {
              downloadCompleter.complete((ok: false, message: '已取消下载离线语音模型。'));
            }
          },
        ),
      );
      addTearDown(dataNotifier.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: SttSettingsPage(dataListenable: dataNotifier),
        ),
      );
      await tester.pump();

      // 1. 在默认 localSherpa 下触发下载并验证进度条与取消按钮
      final dlBtn = find.byKey(const ValueKey('stt_download_model_button'));
      await tester.ensureVisible(dlBtn);
      await tester.tap(dlBtn);
      await tester.pump();

      progressNotifier.value = const SttModelDownloadProgress(
        receivedBytes: 50 * 1024 * 1024,
        totalBytes: 226 * 1024 * 1024,
        currentFileName: 'model.int8.onnx',
        stageLabel: '正在下载 model.int8.onnx…',
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('stt_cancel_download_button')),
          findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('stt_cancel_download_button')));
      await tester.pump();
      expect(cancelDownloadCalled, isTrue);

      // 2. 切换至「自定义接口」，选择 Groq 预设、填入 Key 并测试 + 保存
      await tester.tap(find.byKey(const ValueKey('stt_mode_custom_openai')));
      await tester.pump();
      expect(savedCfg?.mode, SttMode.customOpenAi);

      final groqChip = find.byKey(const ValueKey('stt_preset_groq'));
      await tester.ensureVisible(groqChip);
      await tester.tap(groqChip);
      await tester.pump();

      final keyInput = find.byKey(const ValueKey('stt_api_key_input'));
      await tester.ensureVisible(keyInput);
      await tester.enterText(keyInput, 'gsk-widget-secret-123');
      await tester.pump();

      final testBtn = find.byKey(const ValueKey('stt_test_button'));
      await tester.ensureVisible(testBtn);
      await tester.tap(testBtn);
      await tester.pump();
      expect(testedCfg?.customBaseUrl, 'https://api.groq.com/openai/v1');
      expect(testedCfg?.customModel, 'whisper-large-v3-turbo');

      final saveBtn = find.byKey(const ValueKey('stt_save_button'));
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pump();
      expect(savedCfg?.customApiKey, 'gsk-widget-secret-123');

      // 3. 切换至系统原生兜底模式
      final nativeMode = find.byKey(const ValueKey('stt_mode_system_native'));
      await tester.ensureVisible(nativeMode);
      await tester.tap(nativeMode);
      await tester.pump();
      expect(savedCfg?.mode, SttMode.systemNative);
    });

    testWidgets('VoiceOverlaySheet 未下载模型时点击设置入口关闭弹层并回调 onOpenSttSettings',
        (tester) async {
      final snapshot = createInitialSnapshot(1700000000000);
      var openedSttSettings = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  onPressed: () {
                    showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => VoiceOverlaySheet(
                        snapshot: snapshot,
                        sttMode: SttMode.localSherpa,
                        sttModelReady: false,
                        sttStatusLabel: '内置离线 · 待下载',
                        onSimulatedCommand: (_, _) {},
                        onToggleSilentMode: (_) {},
                        onOpenSttSettings: () => openedSttSettings = true,
                        onStartPcmVoiceRecording: () async =>
                            const AudioRecordingStartResult(
                          ok: false,
                          errorCode: 'model_not_downloaded',
                          message: '请先下载模型',
                        ),
                        onStopPcmVoiceRecording: ({bool cancel = false}) async =>
                            (
                          outcome: null,
                          message: null,
                          errorCode: null,
                        ),
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final setupChip = find.byKey(const ValueKey('voice_open_stt_settings_chip'));
      expect(setupChip, findsOneWidget);
      await tester.tap(setupChip);
      await tester.pump();
      expect(openedSttSettings, isTrue);
    });

    testWidgets('VoiceOverlaySheet 在 PCM 模式下支持起止录音与取消录音', (tester) async {
      final snapshot = createInitialSnapshot(1700000000000);
      final stopCancelArgs = <bool>[];

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: VoiceOverlaySheet(
              snapshot: snapshot,
              sttMode: SttMode.localSherpa,
              sttModelReady: true,
              sttStatusLabel: '内置离线 · 就绪',
              onSimulatedCommand: (_, _) {},
              onToggleSilentMode: (_) {},
              onStartPcmVoiceRecording: () async =>
                  const AudioRecordingStartResult(ok: true),
              onStopPcmVoiceRecording: ({bool cancel = false}) async {
                stopCancelArgs.add(cancel);
                if (cancel) {
                  return (outcome: null, message: '已取消', errorCode: 'cancelled');
                }
                return (
                  outcome: const VoiceIntentOutcome(
                    intent: 'pet',
                    action: 'feed',
                    replyText: '已经准备好吃的了。',
                    transcript: '给釉丸加餐',
                  ),
                  message: null,
                  errorCode: null,
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();

      final micChip = find.byKey(const ValueKey('voice_capture_phone_mic'));
      // 1) 点按开始录音
      await tester.tap(micChip);
      await tester.pump();
      expect(find.byKey(const ValueKey('voice_cancel_recording_chip')),
          findsOneWidget);
      expect(find.text('完成说话 (0s)'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('完成说话 (1s)'), findsOneWidget);

      // 2) 点按取消录音 -> cancel=true
      await tester.tap(find.byKey(const ValueKey('voice_cancel_recording_chip')));
      await tester.pump();
      expect(stopCancelArgs, [true]);
      expect(find.byKey(const ValueKey('voice_cancel_recording_chip')),
          findsNothing);

      // 3) 再次开始录音并完成 -> cancel=false 且结果展示在预览中
      await tester.tap(micChip);
      await tester.pump();
      await tester.tap(micChip);
      await tester.pump();
      expect(stopCancelArgs, [true, false]);
      expect(find.textContaining('给釉丸加餐'), findsWidgets);
    });
  });
}
