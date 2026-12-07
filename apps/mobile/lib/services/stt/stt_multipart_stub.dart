import 'dart:typed_data';

import 'stt_multipart_transport.dart';

SttMultipartTransport createPlatformSttMultipartTransport() =>
    const _StubSttMultipartTransport();

class _StubSttMultipartTransport implements SttMultipartTransport {
  const _StubSttMultipartTransport();

  @override
  Future<SttMultipartResponse> postMultipart({
    required Uri uri,
    required Map<String, String> headers,
    required Uint8List bodyBytes,
    required String contentType,
    Duration timeout = const Duration(seconds: 25),
  }) {
    throw UnsupportedError('Web 预览环境不支持直连上传 multipart 音频，请使用桌面连接器或文字输入。');
  }
}
