import 'dart:typed_data';

import '../app_logger.dart';
import 'openai_stt_client.dart';
import 'sherpa_onnx_engine.dart';
import 'stt_config.dart';
import 'stt_model_manager.dart';
import 'wav_audio_utils.dart';

/// 跨端语音识别（STT）统一调度协调器：
/// - `localSherpa`：本地 Sherpa-ONNX SenseVoice-Small 离线推理（带模型就绪校验与静音裁剪）；
/// - `customOpenAi`：用户自定义 OpenAI 兼容 `/audio/transcriptions` 接口；
/// - 统一在进入推理前拦截全静音波形，防止模型输出无意义幻觉词。
class SttCoordinator {
  SttCoordinator({
    SttModelManager? modelManager,
    LocalOfflineSttEngine? localEngine,
    OpenAiSttClient? openAiClient,
  })  : modelManager = modelManager ?? createSttModelManager(),
        _localEngine = localEngine ?? createLocalOfflineSttEngine(),
        openAiClient = openAiClient ?? OpenAiSttClient();

  final SttModelManager modelManager;
  final LocalOfflineSttEngine _localEngine;
  final OpenAiSttClient openAiClient;

  /// 将录制好的 WAV 字节按当前 STT 配置转为文本
  Future<SttTranscribeResult> transcribeCapturedWav({
    required SttConfig config,
    required Uint8List wavBytes,
  }) async {
    final ParsedWavAudio parsed;
    try {
      parsed = WavAudioUtils.parseWavPcm16(wavBytes);
    } catch (err) {
      return SttTranscribeResult(
        ok: false,
        errorCode: 'invalid_audio',
        message: '录音音频格式无效：$err',
      );
    }

    final inspected = WavAudioUtils.trimAndInspectWaveform(
      parsed.samplesFloat32,
      sampleRate: parsed.sampleRate,
    );
    if (inspected.isSilent) {
      return const SttTranscribeResult(
        ok: false,
        errorCode: 'silence',
        message: '没有听清刚才的内容，请靠近麦克风再试一次。',
      );
    }

    if (config.mode == SttMode.customOpenAi) {
      return openAiClient.transcribeWav(config: config, wavBytes: wavBytes);
    }

    if (config.mode == SttMode.systemNative) {
      return const SttTranscribeResult(
        ok: false,
        errorCode: 'system_native_mode',
        message: '当前处于系统原生识别模式，请直接点击说话调用系统通道。',
      );
    }

    // 默认内置离线 Sherpa-ONNX SenseVoice
    final overrideDir = config.trimmedModelDirOverride;
    final status = await modelManager.inspectStatus(
      overrideDir: overrideDir.isNotEmpty ? overrideDir : null,
    );
    if (!status.ready) {
      return const SttTranscribeResult(
        ok: false,
        errorCode: 'model_not_downloaded',
        message: '内置离线语音模型尚未下载，请前往设置一键下载或切换自定义接口。',
      );
    }

    final sw = Stopwatch()..start();
    try {
      final transcript = await _localEngine.transcribe(
        modelPath: status.modelPath,
        tokensPath: status.tokensPath,
        samples: inspected.samples,
        sampleRate: parsed.sampleRate,
        language: config.trimmedLanguage,
      );
      sw.stop();
      final cleaned = WavAudioUtils.cleanSenseVoiceTranscript(transcript);
      if (cleaned.isEmpty) {
        return SttTranscribeResult(
          ok: false,
          errorCode: 'empty',
          message: '没有听清刚才的内容，请再试一次。',
          durationMs: sw.elapsedMilliseconds,
        );
      }
      return SttTranscribeResult(
        ok: true,
        text: cleaned,
        providerLabel: '内置离线 SenseVoice',
        durationMs: sw.elapsedMilliseconds,
      );
    } catch (err) {
      sw.stop();
      AppLogger.instance.error('stt', '内置离线语音识别失败', error: err);
      return SttTranscribeResult(
        ok: false,
        errorCode: 'local_stt_failed',
        message: '本地离线识别失败：$err',
        durationMs: sw.elapsedMilliseconds,
      );
    }
  }

  Future<void> dispose() => _localEngine.dispose();
}
