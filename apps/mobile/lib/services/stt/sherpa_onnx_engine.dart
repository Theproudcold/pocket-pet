import 'dart:typed_data';

import 'sherpa_onnx_engine_stub.dart'
    if (dart.library.io) 'sherpa_onnx_engine_io.dart' as engine_impl;

/// 端侧离线语音识别引擎抽象（支持单测注入假实现）
abstract interface class LocalOfflineSttEngine {
  Future<String> transcribe({
    required String modelPath,
    required String tokensPath,
    required Float32List samples,
    required int sampleRate,
    required String language,
  });

  Future<void> dispose();
}

LocalOfflineSttEngine createLocalOfflineSttEngine() =>
    engine_impl.createPlatformOfflineSttEngine();
