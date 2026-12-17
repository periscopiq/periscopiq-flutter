import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';
import 'package:periscopiq_flutter/periscopiq_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'executes each shared protocol scenario against recorded requests',
    () async {
      final shared = jsonDecode(
        await File(
          'conformance/scenarios.json',
        ).readAsString(),
      ) as Map<String, dynamic>;
      final scenarios =
          (shared['scenarios'] as List).cast<Map<String, dynamic>>();
      final ids = scenarios.map((scenario) => scenario['id']).toList();
      expect(ids, [
        'batching',
        'retry-429',
        'retry-5xx',
        'retry-timeout',
        'retry-limit',
        'opt-out',
        'privacy-mode',
        'payload-validity',
      ]);

      for (final scenario in scenarios) {
        await _runScenario(scenario);
      }
    },
  );

  test('reuses the shared valid and invalid wire fixtures', () async {
    final zeroId = await _fixture('valid/zero-id-minimal.json');
    final cohort = await _fixture('valid/cohort-basic.json');
    final invalid = await _fixture('invalid/cohort-field-in-zero-id.json');
    expect(zeroId['privacyMode'], 'zero_id');
    expect(cohort['privacyMode'], 'cohort');
    expect(
      (invalid['events'] as List).any(
        (event) => (event as Map).containsKey('cohortHash'),
      ),
      isTrue,
    );
  });

  test(
    'pre-consent none emits nothing until enabled, then flushes on background',
    () async {
      final transport = _MockTransport();
      final client = Periscopiq(transport: transport, delay: (_) async {})
        ..configure(
          AnalyticsOptions(
            appId: 'app_test000000000000000000000000',
            appVersion: '1.2.3',
            ingestKey: 'fixture-ingest-key',
            privacyMode: PrivacyMode.cohort,
            deviceClass: DeviceClass.phone,
            environment: IngestEnvironment.production,
            testMode: false,
            preConsentCollection: PreConsentCollection.none,
            automaticEvents: const {
              'launch': false,
              'foreground': false,
              'firstLaunchOfVersion': false,
              'update': false,
            },
          ),
        );
      try {
        client.view('before_consent');
        client.didChangeAppLifecycleState(AppLifecycleState.paused);
        await client.flush();
        expect(transport.requests, isEmpty);

        client.enableCollection();
        client.view('before_source');
        expect(client.pendingEventCount, 0);
        client.setUserIdentifier('000102030405060708090a0b0c0d0e0f');
        client.view('after_consent');
        client.didChangeAppLifecycleState(AppLifecycleState.paused);
        await client.flush();

        expect(transport.requests, hasLength(1));
        final payload =
            jsonDecode(transport.requests.single.body) as Map<String, dynamic>;
        final events = (payload['events'] as List).cast<Map<String, dynamic>>();
        expect(
          events.where((event) => event['name'] == 'before_consent'),
          isEmpty,
        );
        expect(
          events.where((event) => event['name'] == 'after_consent'),
          hasLength(1),
        );
        final session = events.singleWhere(
          (event) => event['type'] == 'session',
        );
        expect(session['cohortHash'], isNotEmpty);
      } finally {
        client.dispose();
      }
    },
  );
}

Future<void> _runScenario(Map<String, dynamic> scenario) async {
  final id = scenario['id'] as String;
  final transport = _MockTransport();
  final scriptedResponses =
      (scenario['responses'] as List? ?? const []).cast<Map<String, dynamic>>();
  final delays = <Duration>[];
  for (final response in scriptedResponses) {
    if (response['timeout'] == true) {
      transport.steps.add(const _TransportFailure());
    } else {
      transport.steps.add(
        TransportResponse(
          response['status'] as int,
          (response['headers'] as Map<String, dynamic>? ?? const {}).map(
            (key, value) => MapEntry(key, value as String),
          ),
        ),
      );
    }
  }
  var sequence = 0;
  final client = Periscopiq(
    transport: transport,
    delay: (delay) async => delays.add(delay),
    uuid: () {
      sequence++;
      return '00000000-0000-4000-8000-${sequence.toString().padLeft(12, '0')}';
    },
  );
  client.configure(
    AnalyticsOptions(
      appId: 'app_test000000000000000000000000',
      appVersion: '1.2.3',
      ingestKey: 'fixture-ingest-key',
      deviceClass: DeviceClass.phone,
      environment: IngestEnvironment.production,
      testMode: false,
      batchSize:
          (scenario['input'] as Map<String, dynamic>?)?['batchSize'] as int? ??
              25,
      automaticEvents: const {
        'launch': false,
        'foreground': false,
        'firstLaunchOfVersion': false,
        'update': false,
      },
    ),
  );
  final eventCount =
      (scenario['input'] as Map<String, dynamic>?)?['events'] as int? ?? 1;
  for (var index = 0; index < eventCount; index++) {
    client.event('${id.replaceAll('-', '_')}_$index');
  }
  if (id == 'opt-out') client.optOut();
  await client.flush();

  final expectedAttempts = scenario['expectedAttempts'] as int?;
  if (expectedAttempts != null) {
    expect(transport.requests, hasLength(expectedAttempts), reason: id);
  }
  if (scenario['expectedBatchSizes'] case final List sizes) {
    expect(
      transport.requests
          .map(
            (request) => ((jsonDecode(request.body)
                    as Map<String, dynamic>)['events'] as List)
                .length,
          )
          .toList(),
      sizes,
      reason: id,
    );
  }
  if (scenario['expectedRetryAfterMs'] case final int expectedDelay) {
    expect(delays, [Duration(milliseconds: expectedDelay)], reason: id);
  }
  if (id.startsWith('retry-')) {
    expect(transport.requests, isNotEmpty, reason: id);
    expect(
      transport.requests
          .map((request) => request.headers['idempotency-key'])
          .toSet(),
      hasLength(1),
      reason: id,
    );
    if (transport.requests.length > 1) {
      expect(
        transport.requests.first.body,
        transport.requests.last.body,
        reason: id,
      );
    }
  }
  if (id == 'opt-out') expect(transport.requests, isEmpty);

  for (final request in transport.requests) {
    _assertRequest(request);
  }
  client.dispose();
}

void _assertRequest(_RecordedRequest request) {
  expect(request.uri.scheme, 'https');
  expect(request.uri.query, isEmpty);
  expect(request.headers['content-type'], 'application/json');
  expect(request.headers['authorization'], startsWith('Bearer '));
  expect(
    request.headers['idempotency-key'],
    matches(RegExp(r'^[0-9a-f-]{36}$')),
  );
  expect(utf8.encode(request.body).length, lessThanOrEqualTo(64 * 1024));
  final payload = jsonDecode(request.body) as Map<String, dynamic>;
  expect(payload.keys.toSet(), {
    'v',
    'appId',
    'env',
    'sdk',
    'privacyMode',
    'context',
    'events',
  });
  expect(payload['v'], 1);
  expect(payload['privacyMode'], 'zero_id');
  expect(payload['sdk'], {'name': 'periscopiq_flutter', 'version': '0.1.0'});
  for (final event in payload['events'] as List) {
    final item = event as Map<String, dynamic>;
    expect(item.containsKey('cohortHash'), isFalse);
    expect((item['ts'] as int) % 60, 0);
    expect(item.keys, everyElement(isA<String>()));
  }
}

Future<Map<String, dynamic>> _fixture(String path) async => jsonDecode(
      await File('conformance/fixtures/$path').readAsString(),
    ) as Map<String, dynamic>;

class _TransportFailure {
  const _TransportFailure();
}

class _MockTransport implements IngestTransport {
  final requests = <_RecordedRequest>[];
  final steps = <Object>[];

  @override
  Future<TransportResponse> post(
    Uri uri, {
    required Map<String, String> headers,
    required String body,
  }) async {
    requests.add(_RecordedRequest(uri, headers, body));
    if (steps.isEmpty) return const TransportResponse(202);
    final step = steps.removeAt(0);
    if (step is _TransportFailure) throw TimeoutException('fixture timeout');
    return step as TransportResponse;
  }
}

class _RecordedRequest {
  const _RecordedRequest(this.uri, this.headers, this.body);

  final Uri uri;
  final Map<String, String> headers;
  final String body;
}
