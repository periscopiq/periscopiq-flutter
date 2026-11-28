import 'dart:convert';
import 'dart:io';

import 'transport.dart';

class _IoTransport implements IngestTransport {
  final HttpClient _client = HttpClient();

  @override
  Future<TransportResponse> post(
    Uri uri, {
    required Map<String, String> headers,
    required String body,
  }) async {
    final request =
        await _client.postUrl(uri).timeout(const Duration(seconds: 10));
    headers.forEach(request.headers.set);
    request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    request.write(body);
    final response = await request.close().timeout(const Duration(seconds: 20));
    await utf8.decoder.bind(response).drain<void>();
    final responseHeaders = <String, String>{};
    response.headers.forEach((name, values) {
      responseHeaders[name] = values.join(', ');
    });
    return TransportResponse(response.statusCode, responseHeaders);
  }
}

IngestTransport createTransport() => _IoTransport();
