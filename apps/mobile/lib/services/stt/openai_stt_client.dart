import 'dart:convert';
import 'dart:typed_data';

import '../app_logger.dart';
import 'stt_config.dart';
import 'stt_multipart_transport.dart';
import 'wav_audio_utils.dart';

/// 标准 OpenAI 兼容 `/audio/transcriptions` 客户端（支持硅基流动 / Groq / OpenAI / 本机服务）
class OpenAiSttClient {
  OpenAiSttClient({SttMultipartTransport? transport})
      : _transport = transport ?? createDefaultSttMultipartTransport();

  final SttMultipartTransport _transport;

  /// 组装标准 RFC 7578 `multipart/form-data` 请求体
  static ({Uint8List body, String contentType}) buildMultipartFormData({
    required Uint8List wavBytes,
    required String model,
    String? language,
    String boundary = '----PocketPetSttBoundary7d9f2a4c',
  }) {
    final builder = BytesBuilder(copy: false);

    void writeText(String text) {
      builder.add(utf8.encode(text));
    }

    void appendField(String name, String value) {
      writeText('--$boundary\r\n');
      writeText('Content-Disposition: form-data; name="$name"\r\n\r\n');
      writeText('$value\r\n');
    }

    appendField('model', model.trim());
    final cleanLang = language?.trim() ?? '';
    if (cleanLang.isNotEmpty && cleanLang.toLowerCase() != 'auto') {
      appendField('language', cleanLang);
    }

    writeText('--$boundary\r\n');
    writeText(
      'Content-Disposition: form-data; name="file"; filename="utterance.wav"\r\n',
    );
    writeText('Content-Type: audio/wav\r\n\r\n');
    builder.add(wavBytes);
    writeText('\r\n--$boundary--\r\n');

    return (
      body: builder.takeBytes(),
      contentType: 'multipart/form-data; boundary=$boundary',
    );
  }

  /// 调用自定义 OpenAI 兼容接口将 WAV 转写为文本（绝不记录 API Key）
  Future<SttTranscribeResult> transcribeWav({
    required SttConfig config,
    required Uint8List wavBytes,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final urlErr = SttConfig.validateBaseUrl(config.customBaseUrl);
    if (urlErr != null) {
      return SttTranscribeResult(
        ok: false,
        errorCode: 'invalid_config',
        message: urlErr,
      );
    }
    if (config.trimmedModel.isEmpty) {
      return const SttTranscribeResult(
        ok: false,
        errorCode: 'invalid_config',
        message: '请先填写语音识别模型名称',
      );
    }
    if (config.trimmedApiKey.isEmpty && !config.isLoopback) {
      return const SttTranscribeResult(
        ok: false,
        errorCode: 'missing_api_key',
        message: '远程语音识别接口需要填写 API Key（本机自建服务可留空）',
      );
    }

    final sw = Stopwatch()..start();
    try {
      final multipart = buildMultipartFormData(
        wavBytes: wavBytes,
        model: config.trimmedModel,
        language: config.trimmedLanguage,
      );
      final headers = <String, String>{
        if (config.trimmedApiKey.isNotEmpty)
          'Authorization': 'Bearer ${config.trimmedApiKey}',
      };
      final uri = Uri.parse('${config.normalizedBaseUrl}/audio/transcriptions');
      final res = await _transport.postMultipart(
        uri: uri,
        headers: headers,
        bodyBytes: multipart.body,
        contentType: multipart.contentType,
        timeout: timeout,
      );
      sw.stop();

      if (res.statusCode == 401) {
        return SttTranscribeResult(
          ok: false,
          errorCode: 'unauthorized',
          message: 'STT API Key 无效或未授权 (401)',
          durationMs: sw.elapsedMilliseconds,
        );
      }
      if (res.statusCode == 404) {
        return SttTranscribeResult(
          ok: false,
          errorCode: 'not_found',
          message: '未找到 STT 接口路径或模型「${config.trimmedModel}」(404)',
          durationMs: sw.elapsedMilliseconds,
        );
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        AppLogger.instance.warn(
          'stt',
          '自定义 STT 转写请求返回异常状态码',
          fields: {'model': config.trimmedModel, 'statusCode': res.statusCode},
        );
        return SttTranscribeResult(
          ok: false,
          errorCode: 'http_${res.statusCode}',
          message: '语音转写服务返回状态码 ${res.statusCode}',
          durationMs: sw.elapsedMilliseconds,
        );
      }

      String transcript = '';
      try {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          transcript = (decoded['text'] as String?)?.trim() ?? '';
        }
      } catch (_) {
        transcript = res.body.trim();
      }
      transcript = WavAudioUtils.cleanSenseVoiceTranscript(transcript);

      return SttTranscribeResult(
        ok: true,
        text: transcript,
        providerLabel: config.trimmedModel,
        durationMs: sw.elapsedMilliseconds,
      );
    } catch (err) {
      sw.stop();
      AppLogger.instance.warn(
        'stt',
        '自定义 STT 转写请求失败',
        error: err,
        fields: {'model': config.trimmedModel},
      );
      return SttTranscribeResult(
        ok: false,
        errorCode: 'network_error',
        message: _friendlyError(err),
        durationMs: sw.elapsedMilliseconds,
      );
    }
  }

  /// 发送 0.5 秒静音 WAV 验证自定义 STT 接口鉴权与模型路径连通性
  Future<SttTestResult> testConnection(SttConfig config) async {
    final urlErr = SttConfig.validateBaseUrl(config.customBaseUrl);
    if (urlErr != null) {
      return SttTestResult(ok: false, message: urlErr);
    }
    if (config.trimmedModel.isEmpty) {
      return const SttTestResult(ok: false, message: '请填写模型名称');
    }
    if (config.trimmedApiKey.isEmpty && !config.isLoopback) {
      return const SttTestResult(
        ok: false,
        message: '远程语音识别接口需要填写 API Key（本机自建服务可留空）',
      );
    }

    final silentWav = WavAudioUtils.buildSilentWavBytes(durationMs: 500);
    final outcome = await transcribeWav(
      config: config,
      wavBytes: silentWav,
      timeout: const Duration(seconds: 12),
    );
    final latency = outcome.durationMs < 1 ? 1 : outcome.durationMs;
    if (!outcome.ok) {
      return SttTestResult(
        ok: false,
        latencyMs: latency,
        message: outcome.message.isNotEmpty ? outcome.message : '连通测试失败',
      );
    }
    return SttTestResult(
      ok: true,
      latencyMs: latency,
      message: 'STT 接口已连通 ${config.trimmedModel}（${latency}ms）',
    );
  }

  static String _friendlyError(Object err) {
    final msg = err.toString();
    if (msg.contains('TimeoutException')) {
      return '连接语音识别服务超时，请检查网络或代理设置';
    }
    if (msg.contains('SocketException') || msg.contains('Connection refused')) {
      return '无法连接到语音识别接口，请确认地址与本地服务状态';
    }
    return '语音识别请求失败：$msg';
  }
}
