import 'stt_config.dart';
import 'stt_model_manager.dart';

SttModelManager createPlatformModelManager() => const _StubSttModelManager();

class _StubSttModelManager implements SttModelManager {
  const _StubSttModelManager();

  @override
  Future<String?> resolveDefaultModelsRoot() async => null;

  @override
  Future<SttModelStatus> inspectStatus({String? overrideDir}) async =>
      SttModelStatus.empty;

  @override
  Future<SttModelStatus> downloadModel({
    SttModelMirror mirror = SttModelMirror.modelscope,
    void Function(SttModelDownloadProgress progress)? onProgress,
    SttDownloadCancelToken? cancelToken,
  }) {
    throw UnsupportedError('Web 预览环境不支持下载本机离线语音模型，请使用自定义 STT 接口。');
  }

  @override
  Future<SttModelStatus> importFromDirectory(String sourceDir) {
    throw UnsupportedError('Web 预览环境不支持导入本地目录模型。');
  }

  @override
  Future<void> deleteModel() async {}
}
