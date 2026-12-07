import 'dart:typed_data';

import 'stt_multipart_stub.dart' if (dart.library.io) 'stt_multipart_io.dart'
    as multipart_impl;

class SttMultipartResponse {
  const SttMultipartResponse({
    required this.statusCode,
    required this.body,
  });

  final int statusCode;
  final String body;
}

/// OpenAI `/audio/transcriptions` multipart/form-data 传输抽象
abstract interface class SttMultipartTransport {
  Future<SttMultipartResponse> postMultipart({
    required Uri uri,
    required Map<String, String> headers,
    required Uint8List bodyBytes,
    required String contentType,
    Duration timeout = const Duration(seconds: 25),
  });
}

SttMultipartTransport createDefaultSttMultipartTransport() =>
    multipart_impl.createPlatformSttMultipartTransport();
