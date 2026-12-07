import 'stt_config.dart';
import 'stt_model_stub.dart' if (dart.library.io) 'stt_model_io.dart'
    as model_impl;

/// 单个模型文件清单与权威 SHA-256 校验规范
class SttModelArtifactSpec {
  const SttModelArtifactSpec({
    required this.fileName,
    required this.expectedBytes,
    required this.expectedSha256,
  });

  final String fileName;
  final int expectedBytes;
  final String expectedSha256;
}

/// 内置 SenseVoice-Small int8 模型权威清单
abstract final class SenseVoiceModelSpec {
  static const String modelId = 'sense-voice-small-int8-2025-09-09';
  static const String displayName = 'SenseVoice-Small (int8 · 中英混说)';

  static const SttModelArtifactSpec modelFile = SttModelArtifactSpec(
    fileName: 'model.int8.onnx',
    expectedBytes: 237115547,
    expectedSha256:
        '12ca1a2ae7ecf3e0019ef2822307ee0b5cadc9196569e379b4c4026f8205276d',
  );

  static const SttModelArtifactSpec tokensFile = SttModelArtifactSpec(
    fileName: 'tokens.txt',
    expectedBytes: 315894,
    expectedSha256:
        'f449eb28dc567533d7fa59be34e2abca8784f771850c78a47fb731a31429a1dc',
  );

  static const List<SttModelArtifactSpec> artifacts = [modelFile, tokensFile];

  static int get totalExpectedBytes =>
      modelFile.expectedBytes + tokensFile.expectedBytes;

  static List<Uri> candidateUrls(
    String fileName, {
    required SttModelMirror preferredMirror,
  }) {
    final modelScopeUri = Uri.parse(
      'https://modelscope.cn/models/Mr7Cat/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2025-09-09/resolve/master/$fileName',
    );
    final huggingFaceUri = Uri.parse(
      'https://huggingface.co/csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2025-09-09/resolve/main/$fileName',
    );
    return preferredMirror == SttModelMirror.huggingface
        ? [huggingFaceUri, modelScopeUri]
        : [modelScopeUri, huggingFaceUri];
  }
}

/// 本地模型安装状态快照
class SttModelStatus {
  const SttModelStatus({
    required this.ready,
    required this.directoryPath,
    this.modelPath = '',
    this.tokensPath = '',
    this.totalBytes = 0,
    this.missingFiles = const [],
    this.isCustomDirectory = false,
  });

  final bool ready;
  final String directoryPath;
  final String modelPath;
  final String tokensPath;
  final int totalBytes;
  final List<String> missingFiles;
  final bool isCustomDirectory;

  static const empty = SttModelStatus(
    ready: false,
    directoryPath: '',
    missingFiles: ['model.int8.onnx', 'tokens.txt'],
  );

  String get formattedSizeMb {
    if (totalBytes <= 0) return '约 226 MB';
    final mb = totalBytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }
}

/// 模型下载实时进度
class SttModelDownloadProgress {
  const SttModelDownloadProgress({
    required this.receivedBytes,
    required this.totalBytes,
    required this.currentFileName,
    required this.stageLabel,
  });

  final int receivedBytes;
  final int totalBytes;
  final String currentFileName;
  final String stageLabel;

  double? get fraction =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : null;
}

/// 下载取消令牌
class SttDownloadCancelToken {
  bool _cancelled = false;
  final List<void Function()> _listeners = [];

  bool get isCancelled => _cancelled;

  void addListener(void Function() onCancel) {
    if (_cancelled) {
      onCancel();
      return;
    }
    _listeners.add(onCancel);
  }

  void removeListener(void Function() onCancel) {
    _listeners.remove(onCancel);
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final fn in List<void Function()>.from(_listeners)) {
      fn();
    }
    _listeners.clear();
  }
}

/// 异常类：区分用户主动取消与网络/校验失败
class SttModelDownloadCancelledException implements Exception {
  const SttModelDownloadCancelledException();

  @override
  String toString() => '已取消下载离线语音模型';
}

/// 跨平台内置离线 STT 模型管理器接口
abstract interface class SttModelManager {
  Future<String?> resolveDefaultModelsRoot();

  Future<SttModelStatus> inspectStatus({String? overrideDir});

  Future<SttModelStatus> downloadModel({
    SttModelMirror mirror = SttModelMirror.modelscope,
    void Function(SttModelDownloadProgress progress)? onProgress,
    SttDownloadCancelToken? cancelToken,
  });

  Future<SttModelStatus> importFromDirectory(String sourceDir);

  Future<void> deleteModel();
}

SttModelManager createSttModelManager() => model_impl.createPlatformModelManager();
