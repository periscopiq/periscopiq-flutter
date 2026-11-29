// The browser adapter uses the SDK's platform library to avoid a web runtime package dependency.
// ignore_for_file: deprecated_member_use

import 'dart:html' as html;

import 'transport.dart';

class _WebTransport implements IngestTransport {
  @override
  Future<TransportResponse> post(
    Uri uri, {
    required Map<String, String> headers,
    required String body,
  }) async {
    final request = html.HttpRequest();
    request.open('POST', uri.toString());
    request.withCredentials = false;
    request.responseType = 'text';
    headers.forEach(request.setRequestHeader);
    request.setRequestHeader('content-type', 'application/json');
    request.setRequestHeader('accept', 'application/json');
    final completed = request.onLoad.first.then((_) {
      final responseHeaders = <String, String>{};
      for (final line in request.getAllResponseHeaders().split('\r\n')) {
        final separator = line.indexOf(':');
        if (separator > 0) {
          responseHeaders[line.substring(0, separator).trim()] =
              line.substring(separator + 1).trim();
        }
      }
      return TransportResponse(request.status ?? 0, responseHeaders);
    });
    final failed = request.onError.first.then<TransportResponse>(
      (_) => throw const FormatException('Ingest transport failed'),
    );
    request.send(body);
    try {
      return await Future.any([completed, failed])
          .timeout(const Duration(seconds: 20));
    } on Object {
      request.abort();
      rethrow;
    }
  }
}

IngestTransport createTransport() => _WebTransport();
