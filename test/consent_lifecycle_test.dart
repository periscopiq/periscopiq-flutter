import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:periscopiq_flutter/periscopiq_flutter.dart';

class _Receiver implements IngestTransport {
  final bodies = <String>[];
  Completer<TransportResponse>? hold;

  @override
  Future<TransportResponse> post(
    Uri uri, {
    required Map<String, String> headers,
    required String body,
  }) async {
    bodies.add(body);
    final current = hold;
    hold = null;
    return current == null
        ? const TransportResponse(202)
        : await current.future;
  }
}

AnalyticsOptions _config({bool strict = false}) => AnalyticsOptions(
      appId: 'app_test12345678',
      ingestKey: 'fixture',
      appVersion: '1.0.0',
      deviceClass: DeviceClass.phone,
      preConsentCollection:
          strict ? PreConsentCollection.none : PreConsentCollection.anonymous,
      automaticEvents: {'launch': false, 'foreground': false},
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Periscopiq client;
  late _Receiver receiver;
  setUp(() {
    receiver = _Receiver();
    client = Periscopiq(transport: receiver, delay: (_) async {})
      ..configure(_config());
  });
  tearDown(() => client.dispose());

  for (final result in [401, 413, 429, 503, 0]) {
    test('late result $result cannot mutate subsequent collection', () async {
      final gate = Completer<TransportResponse>();
      receiver.hold = gate;
      client.event('discarded');
      client.event('also_discarded');
      final old = client.flush();
      expect(receiver.bodies, hasLength(1));
      client.optOut();
      client.optIn();
      client.event('current');
      final next = client.flush();
      if (result == 0) {
        gate.completeError(TimeoutException('fixture'));
      } else {
        gate.complete(TransportResponse(result, {'Retry-After': '30'}));
      }
      await Future.wait([old, next]);
      expect(receiver.bodies, hasLength(2));
      expect(receiver.bodies.last, contains('current'));
      expect(receiver.bodies.last, isNot(contains('discarded')));
      client.event('still_active');
      await client.flush();
      expect(receiver.bodies.last, contains('still_active'));
    });
  }

  for (final reconfigure in [true, false]) {
    test(
      'new work is independent of blocked IO after reconfigure=$reconfigure',
      () async {
        final gate = Completer<TransportResponse>();
        receiver.hold = gate;
        client.event('discarded');
        final old = client.flush();
        if (!reconfigure) client.dispose();
        client.configure(_config());
        client.event('current');
        final next = client.flush();
        final started = receiver.bodies.length;
        gate.complete(const TransportResponse(401));
        await Future.wait([old, next]);
        expect(started, 2);
        expect(receiver.bodies.last, contains('current'));
      },
    );
  }

  for (final enableFirst in [true, false]) {
    test(
      'strict permission and opt-in are independent, enable first=$enableFirst',
      () async {
        client.configure(_config(strict: true));
        client.optOut();
        if (enableFirst) {
          client.enableCollection();
        } else {
          client.optIn();
        }
        client.view('before');
        client.variant('preview', const [
          VariantDefinition('a', 1),
          VariantDefinition('b', 1),
        ]);
        client.didChangeAppLifecycleState(AppLifecycleState.paused);
        await client.flush();
        expect(receiver.bodies, isEmpty);
        expect(client.pendingEventCount, 0);
        if (enableFirst) {
          client.optIn();
        } else {
          client.enableCollection();
        }
        client.didChangeAppLifecycleState(AppLifecycleState.paused);
        await client.flush();
        expect(receiver.bodies, isEmpty);
        client.didChangeAppLifecycleState(AppLifecycleState.resumed);
        client.view('after');
        client.didChangeAppLifecycleState(AppLifecycleState.paused);
        await client.flush();
        final body = receiver.bodies.single;
        final events =
            ((jsonDecode(body) as Map<String, dynamic>)['events'] as List)
                .cast<Map<String, dynamic>>();
        expect(events, hasLength(2));
        expect(events.first['name'], 'after');
        expect(events.last['type'], 'session');
        expect(events.last['viewsBucket'], '1');
      },
    );
  }
}
