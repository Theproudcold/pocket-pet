import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'stt_multipart_transport.dart';

SttMultipartTransport createPlatformSttMultipartTransport() =>
    _IoSttMultipartTransport();

class _IoSttMultipartTransport implements SttMultipartTransport {
  @override
  Future<SttMultipartResponse> postMultipart({
    required Uri uri,
    required Map<String, String> headers,
    required Uint8List bodyBytes,
    required String contentType,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await client.postUrl(uri).timeout(timeout);
      headers.forEach((k, v) => req.headers.set(k, v));
      req.headers.set(HttpHeaders.contentTypeHeader, contentType);
      req.headers.contentLength = bodyBytes.length;
      req.add(bodyBytes);
      final resp = await req.close().timeout(timeout);
      final responseBody =
          await resp.transform(utf8.decoder).join().timeout(timeout);
      return SttMultipartResponse(
        statusCode: resp.statusCode,
        body: responseBody,
      );
    } finally {
      client.close(force: true);
    }
  }
}
