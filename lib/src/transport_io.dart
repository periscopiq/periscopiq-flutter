import 'dart:async';
import 'dart:io';

import 'transport.dart';

class _IoTransport implements IngestTransport {
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10);

  @override
  Future<TransportResponse> post(
    Uri uri, {
    required Map<String, String> headers,
    required String body,
  }) async {
    final request =
        await _client.postUrl(uri).timeout(const Duration(seconds: 10));
    request.followRedirects = false;
    try {
      headers.forEach(request.headers.set);
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.write(body);
      final response =
          await request.close().timeout(const Duration(seconds: 20));
      final iterator = StreamIterator<List<int>>(response);
      try {
        await (() async {
          while (await iterator.moveNext()) {}
        })()
            .timeout(const Duration(seconds: 20));
      } on Object {
        await iterator.cancel();
        rethrow;
      }
      final responseHeaders = <String, String>{};
      response.headers.forEach((name, values) {
        responseHeaders[name] = values.join(', ');
      });
      return TransportResponse(response.statusCode, responseHeaders);
    } on Object {
      request.abort();
      rethrow;
    }
  }
}

IngestTransport createTransport() => _IoTransport();
