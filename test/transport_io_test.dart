import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../lib/src/transport_io.dart' show createTransport;

void main() {
  test('does not follow redirects to a second host', () async {
    final destination = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var destinationRequests = 0;
    destination.listen((request) async {
      destinationRequests++;
      request.response.statusCode = HttpStatus.accepted;
      await request.response.close();
    });

    final redirect = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    redirect.listen((request) async {
      request.response.statusCode = HttpStatus.found;
      request.response.headers.set(
        HttpHeaders.locationHeader,
        'http://${destination.address.address}:${destination.port}/redirect',
      );
      await request.response.close();
    });

    try {
      final response = await createTransport().post(
        Uri.http('${redirect.address.address}:${redirect.port}', '/ingest'),
        headers: const {'authorization': 'Bearer test-ingest-key'},
        body: '{}',
      );

      expect(response.statusCode, HttpStatus.found);
      expect(destinationRequests, 0);
    } finally {
      await redirect.close(force: true);
      await destination.close(force: true);
    }
  });
}
