import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa_onnx;

import 'sherpa_onnx_engine.dart';
import 'wav_audio_utils.dart';

LocalOfflineSttEngine createPlatformOfflineSttEngine() =>
    SherpaOnnxWorkerEngine();

/// 基于常驻单 Worker Isolate 的 Sherpa-ONNX SenseVoice 离线语音识别器：
/// - 在后台 Isolate 内按需初始化 FFI 绑定并缓存 OfflineRecognizer，避免主线程 UI 掉帧与重复加载模型；
/// - 模型目录或语种变更时自动销毁旧实例，应用退出时释放原生内存。
class SherpaOnnxWorkerEngine implements LocalOfflineSttEngine {
  Isolate? _isolate;
  SendPort? _workerPort;
  Future<SendPort>? _starting;
  bool _disposed = false;

  Future<SendPort> _ensureWorker() async {
    if (_disposed) {
      throw StateError('离线 STT 引擎已释放');
    }
    final existing = _workerPort;
    if (existing != null) return existing;
    final inFlight = _starting;
    if (inFlight != null) return inFlight;

    final completer = Completer<SendPort>();
    _starting = completer.future;

    final readyPort = ReceivePort();
    try {
      final isolate = await Isolate.spawn(
        _workerMain,
        readyPort.sendPort,
        debugName: 'PocketPetSherpaSttWorker',
      );
      _isolate = isolate;
      final port = await readyPort.first as SendPort;
      readyPort.close();
      _workerPort = port;
      completer.complete(port);
      return port;
    } catch (err, st) {
      readyPort.close();
      _starting = null;
      completer.completeError(err, st);
      rethrow;
    }
  }

  @override
  Future<String> transcribe({
    required String modelPath,
    required String tokensPath,
    required Float32List samples,
    required int sampleRate,
    required String language,
  }) async {
    final workerPort = await _ensureWorker();
    final replyPort = ReceivePort();
    try {
      final transferable = TransferableTypedData.fromList([samples]);
      workerPort.send({
        'type': 'transcribe',
        'modelPath': modelPath,
        'tokensPath': tokensPath,
        'language': language,
        'sampleRate': sampleRate,
        'samples': transferable,
        'replyPort': replyPort.sendPort,
      });

      final rawReply = await replyPort.first as Map<Object?, Object?>;
      if (rawReply['ok'] != true) {
        final msg = rawReply['error']?.toString() ?? '本地离线语音识别失败';
        throw StateError(msg);
      }
      final rawText = rawReply['text']?.toString() ?? '';
      return WavAudioUtils.cleanSenseVoiceTranscript(rawText);
    } finally {
      replyPort.close();
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final port = _workerPort;
    _workerPort = null;
    if (port != null) {
      final ackPort = ReceivePort();
      try {
        port.send({'type': 'dispose', 'replyPort': ackPort.sendPort});
        await ackPort.first.timeout(const Duration(seconds: 2));
      } catch (_) {
        // 忽略超时，下方兜底 kill
      } finally {
        ackPort.close();
      }
    }
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
  }

  static void _workerMain(SendPort hostReadyPort) {
    final commands = ReceivePort();
    hostReadyPort.send(commands.sendPort);

    var bindingsInitialized = false;
    sherpa_onnx.OfflineRecognizer? recognizer;
    var activeModelPath = '';
    var activeTokensPath = '';
    var activeLanguage = '';

    commands.listen((rawMsg) {
      if (rawMsg is! Map<Object?, Object?>) return;
      final type = rawMsg['type']?.toString();

      if (type == 'dispose') {
        recognizer?.free();
        recognizer = null;
        final ack = rawMsg['replyPort'];
        if (ack is SendPort) {
          ack.send(true);
        }
        commands.close();
        return;
      }

      if (type != 'transcribe') return;
      final replyPort = rawMsg['replyPort'];
      if (replyPort is! SendPort) return;

      try {
        if (!bindingsInitialized) {
          sherpa_onnx.initBindings();
          bindingsInitialized = true;
        }

        final modelPath = rawMsg['modelPath']?.toString() ?? '';
        final tokensPath = rawMsg['tokensPath']?.toString() ?? '';
        final language = rawMsg['language']?.toString() ?? 'auto';
        final sampleRate = (rawMsg['sampleRate'] as int?) ?? 16000;
        final transferable = rawMsg['samples'] as TransferableTypedData;
        final samples = transferable.materialize().asFloat32List();

        if (recognizer == null ||
            activeModelPath != modelPath ||
            activeTokensPath != tokensPath ||
            activeLanguage != language) {
          recognizer?.free();
          recognizer = null;

          final senseVoiceLang = language == 'auto' ? '' : language;
          final cfg = sherpa_onnx.OfflineRecognizerConfig(
            model: sherpa_onnx.OfflineModelConfig(
              senseVoice: sherpa_onnx.OfflineSenseVoiceModelConfig(
                model: modelPath,
                language: senseVoiceLang,
                useInverseTextNormalization: true,
              ),
              tokens: tokensPath,
              numThreads: 2,
              debug: false,
              provider: 'cpu',
            ),
          );
          recognizer = sherpa_onnx.OfflineRecognizer(cfg);
          activeModelPath = modelPath;
          activeTokensPath = tokensPath;
          activeLanguage = language;
        }

        final activeRecognizer = recognizer!;
        final stream = activeRecognizer.createStream();
        try {
          stream.acceptWaveform(samples: samples, sampleRate: sampleRate);
          activeRecognizer.decode(stream);
          final result = activeRecognizer.getResult(stream);
          replyPort.send({'ok': true, 'text': result.text});
        } finally {
          stream.free();
        }
      } catch (err) {
        replyPort.send({'ok': false, 'error': err.toString()});
      }
    });
  }
}
