import 'dart:typed_data';

import 'sherpa_onnx_engine.dart';

LocalOfflineSttEngine createPlatformOfflineSttEngine() =>
    const _StubLocalOfflineSttEngine();

class _StubLocalOfflineSttEngine implements LocalOfflineSttEngine {
  const _StubLocalOfflineSttEngine();

  @override
  Future<String> transcribe({
    required String modelPath,
    required String tokensPath,
    required Float32List samples,
    required int sampleRate,
    required String language,
  }) {
    throw UnsupportedError('Web 预览环境不支持本地 Sherpa-ONNX 推理。');
  }

  @override
  Future<void> dispose() async {}
}
