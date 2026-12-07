import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../storage/pet_file_store_io.dart';
import '../app_logger.dart';
import '../native_bridge.dart';
import 'stt_config.dart';
import 'stt_model_manager.dart';

SttModelManager createPlatformModelManager() => IoSttModelManager();

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) {
    value = data;
  }

  @override
  void close() {}
}

/// 原生端（Android / iOS / macOS / Windows / Linux）离线 STT 模型下载、校验与目录管理
class IoSttModelManager implements SttModelManager {
  IoSttModelManager({
    Future<String?> Function()? resolveAppDataDir,
    List<SttModelArtifactSpec> artifacts = SenseVoiceModelSpec.artifacts,
    List<Uri> Function(String fileName, SttModelMirror mirror)? urlResolver,
    HttpClient Function()? httpClientFactory,
  })  : _resolveAppDataDir = resolveAppDataDir,
        _artifacts = artifacts,
        _urlResolver = urlResolver,
        _httpClientFactory = httpClientFactory ?? HttpClient.new;

  final Future<String?> Function()? _resolveAppDataDir;
  final List<SttModelArtifactSpec> _artifacts;
  final List<Uri> Function(String fileName, SttModelMirror mirror)? _urlResolver;
  final HttpClient Function() _httpClientFactory;

  static const String _verifiedFileName = '.verified.json';

  @override
  Future<String?> resolveDefaultModelsRoot() async {
    String? baseDir;
    if (_resolveAppDataDir != null) {
      baseDir = (await _resolveAppDataDir()).trimOrNull();
    } else {
      baseDir = (await NativeBridge.instance.getAppDataDirectory()).trimOrNull();
      if (baseDir == null) {
        final storePath = PetFileStore().resolveFilePath();
        if (storePath != null && storePath.trim().isNotEmpty) {
          baseDir = p.dirname(storePath);
        }
      }
      if (baseDir == null) {
        final home = (Platform.environment['HOME'] ??
                Platform.environment['USERPROFILE'] ??
                '')
            .trim();
        if (home.isNotEmpty) {
          baseDir = p.join(home, '.pocket-pet');
        }
      }
    }
    if (baseDir == null) return null;
    return p.join(baseDir, 'stt_models', SenseVoiceModelSpec.modelId);
  }

  @override
  Future<SttModelStatus> inspectStatus({String? overrideDir}) async {
    final customDir = overrideDir?.trim();
    if (customDir != null && customDir.isNotEmpty) {
      return _inspectCustomDirectory(customDir);
    }

    final root = await resolveDefaultModelsRoot();
    if (root == null) return SttModelStatus.empty;

    final dir = Directory(root);
    if (!await dir.exists()) {
      return SttModelStatus(
        ready: false,
        directoryPath: root,
        missingFiles: _artifacts.map((a) => a.fileName).toList(growable: false),
      );
    }

    final missing = <String>[];
    var totalBytes = 0;
    var modelPath = '';
    var tokensPath = '';

    for (final spec in _artifacts) {
      final file = File(p.join(root, spec.fileName));
      if (!await file.exists()) {
        missing.add(spec.fileName);
        continue;
      }
      final length = await file.length();
      if (length <= 0 ||
          (spec.expectedBytes > 0 && length != spec.expectedBytes)) {
        missing.add(spec.fileName);
        continue;
      }
      totalBytes += length;
      if (spec.fileName.endsWith('.onnx')) {
        modelPath = file.path;
      } else if (spec.fileName == 'tokens.txt') {
        tokensPath = file.path;
      }
    }

    final verifiedFile = File(p.join(root, _verifiedFileName));
    final hasVerifiedMarker = await verifiedFile.exists();
    final ready =
        missing.isEmpty && modelPath.isNotEmpty && tokensPath.isNotEmpty && hasVerifiedMarker;

    return SttModelStatus(
      ready: ready,
      directoryPath: root,
      modelPath: modelPath,
      tokensPath: tokensPath,
      totalBytes: totalBytes,
      missingFiles: missing,
      isCustomDirectory: false,
    );
  }

  Future<SttModelStatus> _inspectCustomDirectory(String dirPath) async {
    final dir = Directory(dirPath);
    if (!await dir.exists()) {
      return SttModelStatus(
        ready: false,
        directoryPath: dirPath,
        missingFiles: const ['model.int8.onnx', 'tokens.txt'],
        isCustomDirectory: true,
      );
    }

    final int8Model = File(p.join(dirPath, 'model.int8.onnx'));
    final fp32Model = File(p.join(dirPath, 'model.onnx'));
    final tokensFile = File(p.join(dirPath, 'tokens.txt'));

    String modelPath = '';
    var totalBytes = 0;
    final missing = <String>[];

    if (await int8Model.exists() && await int8Model.length() > 0) {
      modelPath = int8Model.path;
      totalBytes += await int8Model.length();
    } else if (await fp32Model.exists() && await fp32Model.length() > 0) {
      modelPath = fp32Model.path;
      totalBytes += await fp32Model.length();
    } else {
      missing.add('model.int8.onnx');
    }

    String tokensPath = '';
    if (await tokensFile.exists() && await tokensFile.length() > 0) {
      tokensPath = tokensFile.path;
      totalBytes += await tokensFile.length();
    } else {
      missing.add('tokens.txt');
    }

    return SttModelStatus(
      ready: missing.isEmpty,
      directoryPath: dirPath,
      modelPath: modelPath,
      tokensPath: tokensPath,
      totalBytes: totalBytes,
      missingFiles: missing,
      isCustomDirectory: true,
    );
  }

  @override
  Future<SttModelStatus> importFromDirectory(String sourceDir) async {
    final cleaned = sourceDir.trim();
    if (cleaned.isEmpty) {
      throw const FormatException('请填写离线模型目录路径');
    }
    final status = await _inspectCustomDirectory(cleaned);
    if (!status.ready) {
      throw FormatException(
        '目录内缺少必要文件：${status.missingFiles.join('、')}',
      );
    }
    return status;
  }

  @override
  Future<SttModelStatus> downloadModel({
    SttModelMirror mirror = SttModelMirror.modelscope,
    void Function(SttModelDownloadProgress progress)? onProgress,
    SttDownloadCancelToken? cancelToken,
  }) async {
    final root = await resolveDefaultModelsRoot();
    if (root == null) {
      throw StateError('无法定位应用本地存储目录，无法保存离线模型。');
    }

    final targetDir = Directory(root);
    await targetDir.create(recursive: true);

    final totalExpected = _artifacts.fold<int>(
      0,
      (sum, item) => sum + item.expectedBytes,
    );
    var completedBytes = 0;

    for (final spec in _artifacts) {
      if (cancelToken?.isCancelled == true) {
        throw const SttModelDownloadCancelledException();
      }

      final finalFile = File(p.join(root, spec.fileName));
      if (await _isExistingArtifactValid(finalFile, spec)) {
        completedBytes += await finalFile.length();
        onProgress?.call(
          SttModelDownloadProgress(
            receivedBytes: completedBytes,
            totalBytes: totalExpected,
            currentFileName: spec.fileName,
            stageLabel: '已校验 ${spec.fileName}',
          ),
        );
        continue;
      }

      final uris = _urlResolver != null
          ? _urlResolver(spec.fileName, mirror)
          : SenseVoiceModelSpec.candidateUrls(
              spec.fileName,
              preferredMirror: mirror,
            );

      await _downloadSingleArtifactWithFallback(
        spec: spec,
        targetFile: finalFile,
        candidateUris: uris,
        completedBeforeBytes: completedBytes,
        totalExpectedBytes: totalExpected,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );
      completedBytes += await finalFile.length();
    }

    final verifiedFile = File(p.join(root, _verifiedFileName));
    await verifiedFile.writeAsString(
      jsonEncode({
        'modelId': SenseVoiceModelSpec.modelId,
        'verifiedAt': DateTime.now().millisecondsSinceEpoch,
      }),
      flush: true,
    );

    AppLogger.instance.info(
      'stt',
      '内置离线 STT 模型下载并校验完成',
      fields: {'mirror': mirror.wireValue, 'dir': root},
    );
    return inspectStatus();
  }

  Future<bool> _isExistingArtifactValid(
    File file,
    SttModelArtifactSpec spec,
  ) async {
    if (!await file.exists()) return false;
    final len = await file.length();
    if (len <= 0 || (spec.expectedBytes > 0 && len != spec.expectedBytes)) {
      return false;
    }
    if (spec.expectedSha256.isEmpty) return true;
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase() ==
        spec.expectedSha256.toLowerCase();
  }

  Future<void> _downloadSingleArtifactWithFallback({
    required SttModelArtifactSpec spec,
    required File targetFile,
    required List<Uri> candidateUris,
    required int completedBeforeBytes,
    required int totalExpectedBytes,
    void Function(SttModelDownloadProgress progress)? onProgress,
    SttDownloadCancelToken? cancelToken,
  }) async {
    Object? lastError;
    for (var i = 0; i < candidateUris.length; i++) {
      if (cancelToken?.isCancelled == true) {
        throw const SttModelDownloadCancelledException();
      }
      final uri = candidateUris[i];
      try {
        await _downloadSingleArtifactFromUri(
          spec: spec,
          targetFile: targetFile,
          uri: uri,
          completedBeforeBytes: completedBeforeBytes,
          totalExpectedBytes: totalExpectedBytes,
          onProgress: onProgress,
          cancelToken: cancelToken,
        );
        return;
      } on SttModelDownloadCancelledException {
        rethrow;
      } catch (err) {
        lastError = err;
        AppLogger.instance.warn(
          'stt',
          '离线模型下载源失败，尝试下一个镜像源',
          error: err,
          fields: {'file': spec.fileName, 'attempt': i + 1},
        );
      }
    }
    throw lastError ?? StateError('下载 ${spec.fileName} 失败');
  }

  Future<void> _downloadSingleArtifactFromUri({
    required SttModelArtifactSpec spec,
    required File targetFile,
    required Uri uri,
    required int completedBeforeBytes,
    required int totalExpectedBytes,
    void Function(SttModelDownloadProgress progress)? onProgress,
    SttDownloadCancelToken? cancelToken,
  }) async {
    final partFile = File('${targetFile.path}.part');
    if (await partFile.exists()) {
      await partFile.delete();
    }

    final client = _httpClientFactory()
      ..connectionTimeout = const Duration(seconds: 20);

    void onCancel() {
      client.close(force: true);
    }

    cancelToken?.addListener(onCancel);
    IOSink? sink;
    try {
      final response = await _openFollowingRedirects(
        client,
        uri,
        cancelToken: cancelToken,
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.drain<void>();
        throw HttpException(
          '下载 ${spec.fileName} 返回状态码 ${response.statusCode}',
          uri: uri,
        );
      }

      final digestSink = _DigestSink();
      final hasher = sha256.startChunkedConversion(digestSink);
      sink = partFile.openWrite();

      var fileReceived = 0;
      var lastEmitMs = 0;
      await for (final chunk in response) {
        if (cancelToken?.isCancelled == true) {
          throw const SttModelDownloadCancelledException();
        }
        sink.add(chunk);
        hasher.add(chunk);
        fileReceived += chunk.length;

        final nowMs = DateTime.now().millisecondsSinceEpoch;
        if (nowMs - lastEmitMs >= 120) {
          lastEmitMs = nowMs;
          onProgress?.call(
            SttModelDownloadProgress(
              receivedBytes: completedBeforeBytes + fileReceived,
              totalBytes: totalExpectedBytes,
              currentFileName: spec.fileName,
              stageLabel: '正在下载 ${spec.fileName}…',
            ),
          );
        }
      }

      await sink.flush();
      await sink.close();
      sink = null;
      hasher.close();

      if (cancelToken?.isCancelled == true) {
        throw const SttModelDownloadCancelledException();
      }

      if (spec.expectedBytes > 0 && fileReceived != spec.expectedBytes) {
        throw FormatException(
          '${spec.fileName} 文件大小校验失败（期望 ${spec.expectedBytes} 字节，实际 $fileReceived 字节）',
        );
      }

      final actualSha = digestSink.value?.toString().toLowerCase() ?? '';
      if (spec.expectedSha256.isNotEmpty &&
          actualSha != spec.expectedSha256.toLowerCase()) {
        throw FormatException('${spec.fileName} SHA-256 校验不匹配');
      }

      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      await partFile.rename(targetFile.path);

      onProgress?.call(
        SttModelDownloadProgress(
          receivedBytes: completedBeforeBytes + fileReceived,
          totalBytes: totalExpectedBytes,
          currentFileName: spec.fileName,
          stageLabel: '已完成 ${spec.fileName}',
        ),
      );
    } catch (_) {
      await sink?.close().catchError((_) {});
      if (await partFile.exists()) {
        await partFile.delete().catchError((_) => partFile);
      }
      if (cancelToken?.isCancelled == true) {
        throw const SttModelDownloadCancelledException();
      }
      rethrow;
    } finally {
      cancelToken?.removeListener(onCancel);
      client.close(force: true);
    }
  }

  Future<HttpClientResponse> _openFollowingRedirects(
    HttpClient client,
    Uri initialUri, {
    SttDownloadCancelToken? cancelToken,
    int maxRedirects = 8,
  }) async {
    var currentUri = initialUri;
    for (var hop = 0; hop <= maxRedirects; hop++) {
      if (cancelToken?.isCancelled == true) {
        throw const SttModelDownloadCancelledException();
      }
      final req = await client
          .getUrl(currentUri)
          .timeout(const Duration(seconds: 25));
      req.followRedirects = false;
      final res = await req.close().timeout(const Duration(seconds: 25));
      if (res.statusCode == HttpStatus.movedPermanently ||
          res.statusCode == HttpStatus.found ||
          res.statusCode == HttpStatus.seeOther ||
          res.statusCode == HttpStatus.temporaryRedirect ||
          res.statusCode == HttpStatus.permanentRedirect) {
        final location = res.headers.value(HttpHeaders.locationHeader);
        await res.drain<void>();
        if (location == null || location.trim().isEmpty) {
          throw HttpException('重定向缺少 Location 头', uri: currentUri);
        }
        currentUri = currentUri.resolve(location.trim());
        continue;
      }
      return res;
    }
    throw HttpException('下载重定向次数过多', uri: initialUri);
  }

  @override
  Future<void> deleteModel() async {
    final root = await resolveDefaultModelsRoot();
    if (root == null) return;
    final dir = Directory(root);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }
}

extension on String? {
  String? trimOrNull() {
    final t = this?.trim();
    return (t != null && t.isNotEmpty) ? t : null;
  }
}
