import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:periscopiq_flutter/periscopiq_flutter.dart';

import '../lib/src/context.dart' show normalizeDeviceLocale, normalizeLocaleTag;
import '../lib/src/sha256.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SHA-256', () {
    test('matches the published Zero-ID / Cohort vectors', () {
      expect(
        sha256Hex('000102030405060708090a0b0c0d0e0f'),
        'd65df89f702eec58ca3c7bf2001c9ffc7cd80553ae01d42a799ba26756142d96',
      );
      expect(
        sha256Hex('5f3c2a1b4d8e0f6a9c2b5d7e8f0a1b2c3e2c9f1a9'),
        'd51d5c53540c1bcfabc1d87cac6ab400e897823027fc7a9e1c4fa74755e78207',
      );
    });

    test('matches the shared experiment HMAC vector', () {
      final hash =
          'd65df89f702eec58ca3c7bf2001c9ffc7cd80553ae01d42a799ba26756142d96';
      final key = [
        for (var index = 0; index < hash.length; index += 2)
          int.parse(hash.substring(index, index + 2), radix: 16),
      ];
      expect(
        hmacSha256Bytes(
          key,
          'checkout-redesign',
        ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join(),
        'fd55e953f3540a57d8c11f4562359f785dc09197041e801b87ac3a45397a65ae',
      );
    });
  });

  group('Periscopiq', () {
    late _MockTransport transport;
    late Periscopiq client;
    final now = DateTime.utc(2026, 11, 28, 9, 0);

    setUp(() {
      transport = _MockTransport();
      client = Periscopiq(
        transport: transport,
        clock: () => now,
        delay: (_) async {},
        randomValue: () => 0,
        uuid: () => '00000000-0000-4000-8000-000000000001',
      );
      client.configure(_options());
    });

    tearDown(() => client.dispose());

    test('missing or replaced sources do not replay events or exposures',
        () async {
      const variants = [VariantDefinition('a', 1), VariantDefinition('b', 1)];
      for (final name in ['checkout', 'purchase']) {
        client.configure(const AnalyticsOptions(
          appId: 'app_test12345678',
          appVersion: '1.0.0',
          deviceClass: DeviceClass.phone,
          ingestKey: 'fixture',
          privacyMode: PrivacyMode.cohort,
        ));
        client.event(name);
        client.variant('preview', variants);
        client.didChangeAppLifecycleState(AppLifecycleState.paused);
        await client.flush();
        expect(transport.requests, isEmpty);
        expect(client.pendingEventCount, 0);
      }
      client.setUserIdentifier('first_source');
      client.event('discarded');
      client.variant('preview', variants);
      client.setUserIdentifier('replacement_source');
      client.event('accepted');
      client.variant('preview', variants);
      await client.flush();
      final body = transport.requests.single.body;
      expect(body, contains('accepted'));
      expect(body, contains('experiment.exposure'));
      expect(body, isNot(contains('discarded')));
      expect(body, isNot(contains('_source')));
      client.setUserIdentifier(null);
      client.event('after_logout');
      client.variant('preview', variants);
      await client.flush();
      expect(transport.requests, hasLength(1));
    });

    test('sends a schema-shaped Zero-ID batch without an identifier', () async {
      client.view('checkout', const EventOptions(params: {'source': 'email'}));
      await client.flush();

      final request = transport.requests.single;
      final payload = jsonDecode(request.body) as Map<String, dynamic>;
      expect(request.uri.scheme, 'https');
      expect(request.headers['authorization'], 'Bearer test-ingest-key');
      expect(
        request.headers['idempotency-key'],
        matches(RegExp(r'^[0-9a-f-]{36}$')),
      );
      expect(payload['privacyMode'], 'zero_id');
      final context = payload['context'] as Map<String, dynamic>;
      expect(context['osMajor'], 17);
      expect(context['deviceClass'], 'phone');
      expect(context['appVersion'], '1.2.3');
      expect(context['locale'], 'en-US');
      final event = (payload['events'] as List).last as Map<String, dynamic>;
      expect((event['ts'] as int) % 60, 0);
      expect(event.containsKey('cohortHash'), isFalse);
      expect(event['params'], {'source': 'email'});
      expect(() => client.setUserIdentifier('unused'), throwsStateError);
    });

    test('maps sample checkout calls to a safe Zero-ID batch', () async {
      client.view('page.checkout');
      client.event(
        'checkout_completed',
        const EventOptions(params: {'plan': 'pro'}),
      );
      await client.flush();

      final payload =
          jsonDecode(transport.requests.single.body) as Map<String, dynamic>;
      final events = (payload['events'] as List).cast<Map<String, dynamic>>();
      expect(payload['privacyMode'], 'zero_id');
      expect(events.map((event) => '${event['type']}:${event['name']}'), [
        'view:page.checkout',
        'event:checkout_completed',
      ]);
      expect(events.last['params'], {'plan': 'pro'});
      expect(events.every((event) => !event.containsKey('cohortHash')), isTrue);
    });

    test('hashes the Cohort source and never sends it directly', () async {
      client.configure(
        _options(
          privacyMode: PrivacyMode.cohort,
          cohortIdentifier: '000102030405060708090a0b0c0d0e0f',
        ),
      );
      client.event('purchase_completed');
      await client.flush();

      final body = transport.requests.last.body;
      final payload = jsonDecode(body) as Map<String, dynamic>;
      final event = (payload['events'] as List).last as Map<String, dynamic>;
      expect(payload['privacyMode'], 'cohort');
      expect(
        event['cohortHash'],
        'd65df89f702eec58ca3c7bf2001c9ffc7cd80553ae01d42a799ba26756142d96',
      );
      expect(body, isNot(contains('000102030405060708090a0b0c0d0e0f')));
    });

    test('retries the same batch with the same idempotency key', () async {
      transport.responses.addAll([
        const TransportResponse(503),
        const TransportResponse(202),
      ]);
      client.event('purchase_completed');
      await client.flush();

      expect(transport.requests, hasLength(2));
      expect(transport.requests.first.body, transport.requests.last.body);
      expect(
        transport.requests.first.headers['idempotency-key'],
        transport.requests.last.headers['idempotency-key'],
      );
    });

    test('opt-out clears buffered events and suppresses sends', () async {
      client.event('before_opt_out');
      client.optOut();
      client.optIn();
      client.event('after_opt_out');
      client.optOut();
      await client.flush();
      expect(transport.requests, isEmpty);
      expect(client.pendingEventCount, 0);
    });

    test('opt-out invalidates in-flight retries before a later opt-in',
        () async {
      final response = Completer<TransportResponse>();
      transport.pendingResponse = response;
      client.event('before_opt_out');
      final firstFlush = client.flush();
      expect(transport.requests, hasLength(1));

      client.optOut();
      client.optIn();
      client.event('after_opt_in');
      final secondFlush = client.flush();
      response.complete(const TransportResponse(503));
      await Future.wait([firstFlush, secondFlush]);

      expect(transport.requests, hasLength(2));
      expect(transport.requests.first.body, contains('before_opt_out'));
      expect(transport.requests.last.body, contains('after_opt_in'));
    });

    test(
      'keeps cohort variant assignments stable and emits one exposure',
      () async {
        client.configure(
          _options(
            privacyMode: PrivacyMode.cohort,
            cohortIdentifier: '000102030405060708090a0b0c0d0e0f',
          ),
        );
        const variants = [
          VariantDefinition('control', 0.5),
          VariantDefinition('treatment', 0.3),
          VariantDefinition('holdout', 0.2),
        ];
        expect(client.variant('checkout-redesign', variants), 'holdout');
        expect(client.variant('checkout-redesign', variants), 'holdout');
        await client.flush();
        final payload =
            jsonDecode(transport.requests.last.body) as Map<String, dynamic>;
        expect(
          (payload['events'] as List).where(
            (event) => (event as Map)['name'] == 'experiment.exposure',
          ),
          hasLength(1),
        );
      },
    );

    test('uses the bounded 429 Retry-After window before retrying', () async {
      transport.responses.addAll([
        const TransportResponse(429, {'retry-after': '999999'}),
        const TransportResponse(202),
      ]);
      final delays = <Duration>[];
      client.dispose();
      client = Periscopiq(
        transport: transport,
        clock: () => now,
        delay: (duration) async => delays.add(duration),
        randomValue: () => 0,
        uuid: () => '00000000-0000-4000-8000-000000000002',
      )..configure(_options());
      client.event('rate_limited');
      await client.flush();
      expect(delays, [const Duration(seconds: 30)]);
      expect(transport.requests, hasLength(2));
    });

    test('drops the batch after the shared five-attempt retry limit', () async {
      transport.responses.addAll(List.filled(5, const TransportResponse(503)));
      client.event('retry_limit');
      await client.flush();
      expect(transport.requests, hasLength(5));
      expect(
        transport.requests
            .map((request) => request.headers['idempotency-key'])
            .toSet(),
        hasLength(1),
      );
    });

    test('stops buffering and clears queued batches after unauthorized',
        () async {
      transport.responses.add(const TransportResponse(401));
      client.event('unauthorized');
      await client.flush();
      client.event('after_unauthorized');
      await client.flush();

      expect(transport.requests, hasLength(1));
      expect(client.pendingEventCount, 0);
    });

    test('contains transport errors and drops after bounded retries', () async {
      transport.failure = StateError('transport failure');
      client.event('transport_error');

      await expectLater(client.flush(), completes);

      expect(transport.requests, hasLength(5));
      expect(client.pendingEventCount, 0);
    });

    test('contains errors thrown by diagnostic callbacks', () {
      client.dispose();
      client = Periscopiq(
        transport: transport,
        onDiagnostic: (_) => throw StateError('diagnostic failure'),
      )..configure(_options(debug: true));

      expect(() => client.view('InvalidName'), returnsNormally);
      expect(client.pendingEventCount, 0);
    });

    test('rejects malformed calls instead of adding them to the buffer', () {
      client.view('InvalidName');
      client.value('checkout_total', 16777216);
      client.event('app.unauthorized');
      expect(client.pendingEventCount, 0);
    });

    test('bounds cohort identifiers before hashing', () {
      client.configure(
        _options(
          privacyMode: PrivacyMode.cohort,
          cohortIdentifier: 'cohort-a',
        ),
      );

      expect(() => client.setUserIdentifier(''), throwsArgumentError);
      expect(
        () => client.setUserIdentifier(List.filled(257, 'x').join()),
        throwsArgumentError,
      );
      expect(
        () => client.configure(
          _options(privacyMode: PrivacyMode.cohort, cohortIdentifier: ''),
        ),
        throwsArgumentError,
      );
    });

    test('does not send in capture-only debug mode', () async {
      client.configure(_options(debug: true, ingestKey: null));
      client.event('debug_event');
      await client.flush();
      expect(transport.requests, isEmpty);
      expect(client.pendingEventCount, greaterThan(0));
    });

    testWidgets(
      'route observer emits mapped static views, never raw route names',
      (tester) async {
        await tester.pumpWidget(
          WidgetsApp(
            color: const Color(0xFFFFFFFF),
            navigatorObservers: [
              PeriscopiqRouteObserver(
                client: client,
                routeViews: const {'/orders/12345': 'page.orders.id'},
              ),
            ],
            home: Builder(
              builder: (context) => GestureDetector(
                onTap: () => Navigator.of(context).pushNamed('/orders/12345'),
                child: const Text('open'),
              ),
            ),
            pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
              settings: settings,
              pageBuilder: (context, _, __) => builder(context),
            ),
            onGenerateRoute: (settings) => PageRouteBuilder<void>(
              settings: settings,
              pageBuilder: (_, __, ___) => const Text('order'),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await client.flush();

        final body = transport.requests.single.body;
        expect(body, contains('page.orders.id'));
        expect(body, isNot(contains('/orders/12345')));
        expect(body, isNot(contains('12345')));
        client.dispose();
      },
    );

    test(
      'emits aggregate session events on background without session identifiers',
      () async {
        client.view('checkout');
        client.didChangeAppLifecycleState(AppLifecycleState.paused);
        await client.flush();

        final payload =
            jsonDecode(transport.requests.single.body) as Map<String, dynamic>;
        final session = (payload['events'] as List)
            .cast<Map<String, dynamic>>()
            .singleWhere((event) => event['type'] == 'session');
        expect(session['durationBucket'], 'lt10s');
        expect(session['viewsBucket'], '1');
        expect(session.containsKey('sessionSeq'), isFalse);
        expect(session.containsKey('sessionId'), isFalse);
      },
    );

    test(
      'pre-consent none suppresses events until explicitly enabled',
      () async {
        client.configure(
          _options(preConsentCollection: PreConsentCollection.none),
        );
        client.view('before_consent');
        client.enableCollection();
        client.view('after_consent');
        await client.flush();

        final payload =
            jsonDecode(transport.requests.single.body) as Map<String, dynamic>;
        expect(
          (payload['events'] as List).map(
            (event) => (event as Map<String, dynamic>)['name'],
          ),
          ['after_consent'],
        );
      },
    );

    test(
      'device locale normalization preserves script and alpha region',
      () {
        expect(
          normalizeDeviceLocale(
            const Locale.fromSubtags(
              languageCode: 'zh',
              scriptCode: 'Hant',
              countryCode: 'TW',
            ),
          ),
          'zh-Hant-TW',
        );
        expect(
          normalizeDeviceLocale(const Locale.fromSubtags(
            languageCode: 'es',
            scriptCode: 'Latn',
            countryCode: '419',
          )),
          'es-Latn',
        );
        expect(
          normalizeDeviceLocale(
              const Locale.fromSubtags(languageCode: 'sr', scriptCode: 'Cyrl')),
          'sr-Cyrl',
        );
        expect(
          normalizeDeviceLocale(const Locale.fromSubtags(
            languageCode: 'es',
            countryCode: '419',
          )),
          'es',
        );
        expect(
          normalizeDeviceLocale(const Locale.fromSubtags(languageCode: 'x')),
          'und',
        );
        expect(normalizeLocaleTag('ZH-hANT-tw'), 'zh-Hant-TW');
        expect(normalizeLocaleTag('es-419'), 'es');
        expect(
            () => normalizeLocaleTag('en-Latn-US-extra'), throwsArgumentError);
      },
    );

    test('opt-out clears the old session before a later opt-in', () async {
      client.configure(
        _options(
          privacyMode: PrivacyMode.cohort,
          cohortIdentifier: '000102030405060708090a0b0c0d0e0f',
        ),
      );
      client.view('before_opt_out');
      client.optOut();
      client.optIn();
      client.view('without_identifier');
      expect(client.pendingEventCount, 0);
      client.setUserIdentifier('approved_source');
      client.view('after_opt_in');
      client.didChangeAppLifecycleState(AppLifecycleState.paused);
      await client.flush();

      final payload =
          jsonDecode(transport.requests.single.body) as Map<String, dynamic>;
      final events = (payload['events'] as List).cast<Map<String, dynamic>>();
      expect(
        events.where((event) => event['name'] == 'before_opt_out'),
        isEmpty,
      );
      expect(
        events.where((event) => event['name'] == 'after_opt_in'),
        hasLength(1),
      );
      final session = events.singleWhere((event) => event['type'] == 'session');
      expect(session['viewsBucket'], '1');
      expect(session['cohortHash'], isNotEmpty);
    });
  });
}

AnalyticsOptions _options({
  PrivacyMode privacyMode = PrivacyMode.zeroId,
  String? cohortIdentifier,
  bool debug = false,
  String? ingestKey = 'test-ingest-key',
  PreConsentCollection preConsentCollection = PreConsentCollection.anonymous,
}) =>
    AnalyticsOptions(
      appId: 'app_test000000000000000000000000',
      appVersion: '1.2.3',
      ingestKey: ingestKey,
      privacyMode: privacyMode,
      deviceClass: DeviceClass.phone,
      environment: IngestEnvironment.production,
      testMode: false,
      preConsentCollection: preConsentCollection,
      locale: 'en-US',
      osMajor: 17,
      debug: debug,
      cohortIdentifier: cohortIdentifier,
      automaticEvents: {
        'launch': false,
        'foreground': false,
        'firstLaunchOfVersion': false,
        'update': false,
      },
    );

class _RecordedRequest {
  const _RecordedRequest(this.uri, this.headers, this.body);

  final Uri uri;
  final Map<String, String> headers;
  final String body;
}

class _MockTransport implements IngestTransport {
  final requests = <_RecordedRequest>[];
  final responses = <TransportResponse>[];
  Object? failure;
  Completer<TransportResponse>? pendingResponse;

  @override
  Future<TransportResponse> post(
    Uri uri, {
    required Map<String, String> headers,
    required String body,
  }) async {
    requests.add(_RecordedRequest(uri, headers, body));
    final error = failure;
    if (error != null) Error.throwWithStackTrace(error, StackTrace.current);
    final pending = pendingResponse;
    if (pending != null) {
      pendingResponse = null;
      return pending.future;
    }
    return responses.isEmpty
        ? const TransportResponse(202)
        : responses.removeAt(0);
  }
}
