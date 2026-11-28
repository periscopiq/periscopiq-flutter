import 'transport_stub.dart'
    if (dart.library.io) 'transport_io.dart'
    if (dart.library.html) 'transport_web.dart' as implementation;

abstract interface class IngestTransport {
  Future<TransportResponse> post(
    Uri uri, {
    required Map<String, String> headers,
    required String body,
  });
}

class TransportResponse {
  const TransportResponse(this.statusCode, [this.headers = const {}]);

  final int statusCode;
  final Map<String, String> headers;

  String? header(String name) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == name.toLowerCase()) return entry.value;
    }
    return null;
  }
}

IngestTransport createDefaultTransport() => implementation.createTransport();
