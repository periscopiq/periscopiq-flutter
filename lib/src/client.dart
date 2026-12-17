import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'context.dart';
import 'sha256.dart';
import 'transport.dart';

const sdkVersion = '0.1.0';
const _defaultEndpoint = 'https://ingest.periscopiq.com/v1/ingest';
const _maxBatchBytes = 64 * 1024;
const _maxEvents = 100;
const _maxQueueBatches = 10;
const _maxAttempts = 5;
const _maxRetryAfter = Duration(seconds: 30);
const _namePattern = r'^[a-z][a-z0-9_.]{0,63}$';
const _semverPattern =
    r'^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$';
const _validAutoEvents = {
  'launch',
  'foreground',
  'firstLaunchOfVersion',
  'update',
};
const _durationBuckets = [
  (10, 'lt10s'),
  (30, '10-30s'),
  (60, '30s-1m'),
  (180, '1-3m'),
  (600, '3-10m'),
  (1800, '10-30m'),
  (1 << 62, '30m+'),
];

enum PrivacyMode { zeroId, cohort }

extension PrivacyModeWire on PrivacyMode {
  String get wireValue => switch (this) {
        PrivacyMode.zeroId => 'zero_id',
        PrivacyMode.cohort => 'cohort',
      };
}

DateTime? _parseHttpDate(String value) {
  final match = RegExp(
    r'^[A-Za-z]{3}, (\d{2}) ([A-Za-z]{3}) (\d{4}) (\d{2}):(\d{2}):(\d{2}) GMT$',
  ).firstMatch(value);
  if (match == null) return null;
  const months = {
    'Jan': 1,
    'Feb': 2,
    'Mar': 3,
    'Apr': 4,
    'May': 5,
    'Jun': 6,
    'Jul': 7,
    'Aug': 8,
    'Sep': 9,
    'Oct': 10,
    'Nov': 11,
    'Dec': 12,
  };
  final month = months[match.group(2)];
  if (month == null) return null;
  return DateTime.utc(
    int.parse(match.group(3)!),
    month,
    int.parse(match.group(1)!),
    int.parse(match.group(4)!),
    int.parse(match.group(5)!),
    int.parse(match.group(6)!),
  );
}

enum IngestEnvironment { production, testflight, debug }

extension IngestEnvironmentWire on IngestEnvironment {
  String get wireValue => name;
}

enum PreConsentCollection { anonymous, none }

typedef SdkDiagnostic = void Function(String code);
typedef Delay = Future<void> Function(Duration duration);
typedef UuidGenerator = String Function();

class AnalyticsOptions {
  const AnalyticsOptions({
    required this.appId,
    required this.appVersion,
    required this.deviceClass,
    this.ingestKey,
    this.privacyMode = PrivacyMode.zeroId,
    this.endpoint = _defaultEndpoint,
    this.environment,
    this.batchSize = 25,
    this.flushIntervalSeconds = 30,
    this.debug = false,
    this.testMode,
    this.preConsentCollection = PreConsentCollection.anonymous,
    this.locale,
    this.osMajor,
    this.clientSalt = '',
    this.cohortIdentifier,
    this.previousAppVersion,
    this.automaticEvents = const {},
  });

  final String appId;
  final String appVersion;
  final String? ingestKey;
  final PrivacyMode privacyMode;
  final String endpoint;
  final IngestEnvironment? environment;
  final int batchSize;
  final int flushIntervalSeconds;
  final bool debug;
  final bool? testMode;
  final PreConsentCollection preConsentCollection;
  final DeviceClass deviceClass;
  final String? locale;
  final int? osMajor;
  final String clientSalt;
  final String? cohortIdentifier;
  final String? previousAppVersion;
  final Map<String, bool> automaticEvents;
}

class EventOptions {
  const EventOptions({this.ts, this.params = const {}});

  final int? ts;
  final Map<String, Object> params;
}

class VariantDefinition {
  const VariantDefinition(this.name, this.weight);

  final String name;
  final double weight;
}

class Periscopiq with WidgetsBindingObserver {
  Periscopiq({
    IngestTransport? transport,
    DateTime Function()? clock,
    Delay? delay,
    double Function()? randomValue,
    UuidGenerator? uuid,
    SdkDiagnostic? onDiagnostic,
  })  : _transport = transport ?? createDefaultTransport(),
        _clock = clock ?? DateTime.now,
        _delay = delay ?? _defaultDelay,
        _randomValue = randomValue ?? Random.secure().nextDouble,
        _uuid = uuid ?? _secureUuid,
        _onDiagnostic = onDiagnostic;

  static final Periscopiq instance = Periscopiq();

  final IngestTransport _transport;
  final DateTime Function() _clock;
  final Delay _delay;
  final double Function() _randomValue;
  final UuidGenerator _uuid;
  final SdkDiagnostic? _onDiagnostic;
  final List<Map<String, Object?>> _buffer = [];
  final List<_PendingBatch> _queue = [];
  final Map<String, String> _variants = {};
  AnalyticsOptions? _options;
  PlatformContext? _context;
  String? _cohortIdentifier;
  Timer? _flushTimer;
  Timer? _sessionTimer;
  Future<void>? _draining;
  _ActiveSession? _session;
  int _effectiveBatchSize = 0;
  int _generation = 0;
  bool _optedOut = false;
  bool _stopped = false;
  bool _collectionEnabled = true;
  bool _foreground = true;
  bool get _canCollect =>
      _collectionEnabled &&
      !_optedOut &&
      !_stopped &&
      (_options?.privacyMode != PrivacyMode.cohort ||
          _cohortIdentifier != null);

  int get pendingEventCount =>
      _buffer.length +
      _queue.fold<int>(
        0,
        (total, batch) => total + batch.events.length,
      );

  void configure(AnalyticsOptions options) {
    _validateOptions(options);
    _invalidateDelivery();
    _detachLifecycle();
    _buffer.clear();
    _queue.clear();
    _variants.clear();
    // Retaining the host's whole options object would keep the original
    // identifier alive even after logout. Keep only the delivery options.
    _options = AnalyticsOptions(
      appId: options.appId,
      appVersion: options.appVersion,
      deviceClass: options.deviceClass,
      ingestKey: options.ingestKey,
      privacyMode: options.privacyMode,
      endpoint: options.endpoint,
      environment: options.environment,
      batchSize: options.batchSize,
      flushIntervalSeconds: options.flushIntervalSeconds,
      debug: options.debug,
      testMode: options.testMode,
      preConsentCollection: options.preConsentCollection,
      locale: options.locale,
      osMajor: options.osMajor,
      clientSalt: options.clientSalt,
      previousAppVersion: options.previousAppVersion,
      automaticEvents: options.automaticEvents,
    );
    _context = PlatformContext.capture(
      deviceClass: options.deviceClass,
      locale: options.locale,
      osMajor: options.osMajor,
    );
    _cohortIdentifier = options.privacyMode == PrivacyMode.cohort &&
            options.preConsentCollection != PreConsentCollection.none
        ? options.cohortIdentifier
        : null;
    _effectiveBatchSize = options.batchSize;
    _optedOut = false;
    _stopped = false;
    _collectionEnabled =
        options.preConsentCollection == PreConsentCollection.anonymous;
    _session = null;
    if (_canCollect && _foreground) _startSession();
    WidgetsBinding.instance.addObserver(this);
    _flushTimer = Timer.periodic(
      Duration(seconds: options.flushIntervalSeconds),
      (_) => unawaited(flush()),
    );
    _recordAutomaticLaunch();
  }

  void _validateOptions(AnalyticsOptions options) {
    if (!RegExp(r'^app_[A-Za-z0-9_-]{8,64}$').hasMatch(options.appId)) {
      throw ArgumentError.value(options.appId, 'appId');
    }
    if (!RegExp(_semverPattern).hasMatch(options.appVersion)) {
      throw ArgumentError.value(options.appVersion, 'appVersion');
    }
    if (!options.debug &&
        (options.ingestKey == null || options.ingestKey!.isEmpty)) {
      throw ArgumentError(
          'An ingestKey is required unless debug capture-only mode is enabled.');
    }
    final endpoint = Uri.tryParse(options.endpoint);
    if (endpoint == null ||
        endpoint.scheme != 'https' ||
        endpoint.host.isEmpty ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.hasQuery ||
        endpoint.hasFragment) {
      throw ArgumentError.value(options.endpoint, 'endpoint');
    }
    if (options.batchSize < 1 || options.batchSize > _maxEvents) {
      throw ArgumentError.value(options.batchSize, 'batchSize');
    }
    if (options.flushIntervalSeconds < 1 ||
        options.flushIntervalSeconds > 600) {
      throw ArgumentError.value(
          options.flushIntervalSeconds, 'flushIntervalSeconds');
    }
    if (options.clientSalt.length > 64) {
      throw ArgumentError.value(options.clientSalt, 'clientSalt');
    }
    if (options.privacyMode != PrivacyMode.cohort &&
        options.cohortIdentifier != null) {
      throw ArgumentError('cohortIdentifier is available only in Cohort mode.');
    }
    if (options.privacyMode == PrivacyMode.cohort &&
        options.preConsentCollection != PreConsentCollection.none &&
        options.cohortIdentifier != null) {
      _validateCohortIdentifier(options.cohortIdentifier!);
    }
    if (options.previousAppVersion != null &&
        !RegExp(_semverPattern).hasMatch(options.previousAppVersion!)) {
      throw ArgumentError.value(
          options.previousAppVersion, 'previousAppVersion');
    }
    if (options.automaticEvents.keys
        .any((key) => !_validAutoEvents.contains(key))) {
      throw ArgumentError.value(
          options.automaticEvents.keys, 'automaticEvents');
    }
  }

  void _validateCohortIdentifier(String identifier) {
    if (identifier.trim().isEmpty || identifier.length > 256) {
      throw ArgumentError(
        'cohortIdentifier must be between 1 and 256 UTF-8 bytes.',
      );
    }
    final length = utf8.encode(identifier).length;
    if (length > 256) {
      throw ArgumentError(
        'cohortIdentifier must be between 1 and 256 UTF-8 bytes.',
      );
    }
  }

  void setUserIdentifier(String? identifier) {
    final options = _requireOptions();
    if (options.privacyMode != PrivacyMode.cohort) {
      throw StateError('setUserIdentifier is available only in Cohort mode.');
    }
    if (!_collectionEnabled || _optedOut || _stopped) return;
    if (identifier != null) _validateCohortIdentifier(identifier);
    if (identifier == _cohortIdentifier) return;
    _invalidateDelivery();
    _buffer.clear();
    _queue.clear();
    _variants.clear();
    _sessionTimer?.cancel();
    _session = null;
    _cohortIdentifier = identifier;
    _resumeIfAllowed();
  }

  void view(String name, [EventOptions options = const EventOptions()]) =>
      _record('view', name, options);

  void feature(String name, [EventOptions options = const EventOptions()]) {
    final event = _createEvent('feature', name, options);
    if (event == null) return;
    _appendEvent(event);
    _session?.features.add(name);
  }

  void event(String name, [EventOptions options = const EventOptions()]) =>
      _record('event', name, options);

  void value(String name, num value,
      {EventOptions options = const EventOptions(), String? unit}) {
    if (!_validNumber(value)) {
      _diagnose('invalid_value');
      return;
    }
    if (unit != null && !RegExp(r'^[a-z][a-z0-9_]{0,15}$').hasMatch(unit)) {
      _diagnose('invalid_unit');
      return;
    }
    final event = _createEvent('value', name, options);
    if (event == null) return;
    event['value'] = value;
    if (unit != null) event['unit'] = unit;
    _appendEvent(event);
  }

  void info(String name, Object value, {int? ts}) {
    if (!_canCollect) return;
    final session = _session;
    final validValue = value is bool ||
        (value is String &&
            RegExp(r'^[a-z0-9][a-z0-9_.-]{0,31}$').hasMatch(value));
    if (!validValue) {
      _diagnose('invalid_info');
      return;
    }
    if (session != null && !session.infoNames.add(name)) return;
    final event = _createEvent('info', name, EventOptions(ts: ts));
    if (event == null) return;
    event['value'] = value;
    _appendEvent(event);
  }

  String variant(String experimentKey, List<VariantDefinition> variants) {
    final options = _requireOptions();
    if (!RegExp(r'^[a-z][a-z0-9_.-]{0,63}$').hasMatch(experimentKey) ||
        variants.length < 2 ||
        variants.length > 10 ||
        variants.map((item) => item.name).toSet().length != variants.length ||
        variants.any(
          (item) =>
              !RegExp(_namePattern).hasMatch(item.name) ||
              !item.weight.isFinite ||
              item.weight <= 0,
        )) {
      throw ArgumentError('Invalid experiment key or variants.');
    }
    if (!_canCollect) {
      return _randomVariant(variants);
    }
    final previous = _variants[experimentKey];
    if (previous != null) return previous;
    final selected = options.privacyMode == PrivacyMode.cohort
        ? _cohortVariant(experimentKey, variants)
        : _randomVariant(variants);
    _variants[experimentKey] = selected;
    event(
        'experiment.exposure',
        EventOptions(params: {
          'experiment': experimentKey,
          'variant': selected,
        }));
    return selected;
  }

  String _cohortVariant(String key, List<VariantDefinition> variants) {
    final seed = _cohortHash();
    final keyBytes = [
      for (var index = 0; index < seed.length; index += 2)
        int.parse(seed.substring(index, index + 2), radix: 16),
    ];
    final digest = hmacSha256Bytes(keyBytes, key);
    final value =
        ((digest[0] << 24) | (digest[1] << 16) | (digest[2] << 8) | digest[3]) /
            0x100000000;
    final total = variants.fold<double>(0, (sum, item) => sum + item.weight);
    final point = value * total;
    var cumulative = 0.0;
    for (final item in variants) {
      cumulative += item.weight;
      if (point < cumulative) return item.name;
    }
    return variants.last.name;
  }

  String _randomVariant(List<VariantDefinition> variants) {
    final total = variants.fold<double>(0, (sum, item) => sum + item.weight);
    final point = _randomValue() * total;
    var cumulative = 0.0;
    for (final item in variants) {
      cumulative += item.weight;
      if (point < cumulative) return item.name;
    }
    return variants.last.name;
  }

  void _record(String type, String name, EventOptions options) {
    final event = _createEvent(type, name, options);
    if (event != null) _appendEvent(event);
  }

  Map<String, Object?>? _createEvent(
    String type,
    String name,
    EventOptions options, {
    bool allowReserved = false,
  }) {
    _requireOptions();
    if (!_canCollect) {
      if (_collectionEnabled && !_optedOut && !_stopped) {
        _diagnose('cohort_source_unavailable');
      }
      return null;
    }
    final generation = _generation;
    final params = Map<String, Object>.from(options.params);
    if (!RegExp(_namePattern).hasMatch(name) ||
        (name.startsWith('app.') && !allowReserved) ||
        !_validParams(params)) {
      _diagnose('invalid_event');
      return null;
    }
    final ts = options.ts ?? _nowSeconds();
    if (ts < 0 || ts > 253402300799 || ts % 60 != 0) {
      _diagnose('invalid_timestamp');
      return null;
    }
    if (generation != _generation) return null;
    _markActivity(type);
    return {
      'type': type,
      'name': name,
      'ts': ts,
      if (params.isNotEmpty) 'params': params,
      if (_requireOptions().privacyMode == PrivacyMode.cohort)
        'cohortHash': _cohortHash(),
    };
  }

  bool _validParams(Map<String, Object> params) {
    if (params.length > 10) return false;
    for (final entry in params.entries) {
      final value = entry.value;
      if (!RegExp(r'^[A-Za-z][A-Za-z0-9_.-]{0,31}$').hasMatch(entry.key) ||
          entry.key.trim() != entry.key ||
          (value is String && value.length > 100) ||
          (value is num && !_validNumber(value)) ||
          (value is! String && value is! num && value is! bool)) {
        return false;
      }
    }
    return true;
  }

  bool _validNumber(num value) =>
      value.isFinite &&
      (value % 1 != 0 || value.abs() < (1 << 24)) &&
      value.abs() <= 1e12;

  String _cohortHash() {
    final options = _requireOptions();
    if (options.privacyMode != PrivacyMode.cohort) {
      throw StateError('Cohort identifiers are not used in Zero-ID mode.');
    }
    return sha256Hex('${_cohortIdentifier!}${options.clientSalt}');
  }

  void _appendEvent(Map<String, Object?> event) {
    final options = _requireOptions();
    if (!_canCollect) return;
    _buffer.add(event);
    final maxBuffered = options.batchSize * _maxQueueBatches;
    if (_buffer.length > maxBuffered) {
      _buffer.removeRange(0, _buffer.length - maxBuffered);
      _diagnose('buffer_drop_oldest');
    }
    if (_buffer.length >= _effectiveBatchSize) unawaited(flush());
  }

  Future<void> flush() async {
    final options = _options;
    if (options == null || !_canCollect || options.debug) {
      return;
    }
    final generation = _generation;
    _enqueueBufferedEvents();
    final current = _draining;
    if (current != null) {
      await current;
      if (generation == _generation && _queue.isNotEmpty) await flush();
      return;
    }
    if (_queue.isEmpty) return;
    final drain = _drainQueue();
    _draining = drain;
    try {
      await drain;
    } finally {
      if (identical(_draining, drain)) _draining = null;
    }
    if (generation == _generation &&
        _queue.isNotEmpty &&
        !_optedOut &&
        !_stopped) await flush();
  }

  void _enqueueBufferedEvents() {
    if (_buffer.isEmpty) return;
    final pending = List<Map<String, Object?>>.from(_buffer);
    _buffer.clear();
    var offset = 0;
    while (offset < pending.length) {
      var end = min(offset + _effectiveBatchSize, pending.length);
      var chunk = pending.sublist(offset, end);
      while (chunk.length > 1 &&
          utf8.encode(_bodyFor(chunk)).length > _maxBatchBytes) {
        chunk = chunk.sublist(0, chunk.length - 1);
        end = offset + chunk.length;
      }
      if (utf8.encode(_bodyFor(chunk)).length > _maxBatchBytes) {
        offset += 1;
        _diagnose('event_too_large');
        continue;
      }
      _queue.add(_PendingBatch(chunk));
      offset = end;
      if (_queue.length > _maxQueueBatches) {
        _queue.removeAt(0);
        _diagnose('queue_drop_oldest');
      }
    }
  }

  String _bodyFor(List<Map<String, Object?>> events) {
    final options = _requireOptions();
    return jsonEncode({
      'v': 1,
      'appId': options.appId,
      'env': (options.environment ??
              (kDebugMode
                  ? IngestEnvironment.debug
                  : IngestEnvironment.production))
          .wireValue,
      if (options.testMode ?? kDebugMode) 'test': true,
      'sdk': {'name': 'periscopiq_flutter', 'version': sdkVersion},
      'privacyMode': options.privacyMode.wireValue,
      'context': _context!.toJson(options.appVersion),
      'events': events,
    });
  }

  Future<void> _drainQueue() async {
    final generation = _generation;
    while (_queue.isNotEmpty &&
        !_optedOut &&
        !_stopped &&
        generation == _generation) {
      final batch = _queue.first;
      final body = _bodyFor(batch.events);
      final result = await _send(batch, body, generation);
      if (generation != _generation) return;
      if (_queue.isEmpty || !identical(_queue.first, batch)) continue;
      if (result == _SendResult.split) {
        _queue.removeAt(0);
        final nextSize = max(1, batch.events.length ~/ 2);
        _effectiveBatchSize = min(_effectiveBatchSize, nextSize);
        final split = <_PendingBatch>[];
        for (var start = 0; start < batch.events.length; start += nextSize) {
          split.add(
            _PendingBatch(
              batch.events
                  .sublist(start, min(start + nextSize, batch.events.length)),
            ),
          );
        }
        _queue.insertAll(0, split);
      } else {
        _queue.removeAt(0);
      }
    }
  }

  Future<_SendResult> _send(
    _PendingBatch batch,
    String body,
    int generation,
  ) async {
    final options = _requireOptions();
    String key;
    try {
      key = batch.idempotencyKey ??= _uuid();
    } on Object {
      _diagnose('idempotency_key_error');
      return _SendResult.dropped;
    }
    if (!RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
      caseSensitive: false,
    ).hasMatch(key)) {
      _diagnose('invalid_idempotency_key');
      return _SendResult.dropped;
    }
    for (var attempt = 1; attempt <= _maxAttempts; attempt++) {
      if (generation != _generation || _optedOut || _stopped) {
        return _SendResult.dropped;
      }
      final TransportResponse response;
      try {
        response = await _transport.post(
          Uri.parse(options.endpoint),
          headers: {
            'authorization': 'Bearer ${options.ingestKey}',
            'content-type': 'application/json',
            'idempotency-key': key,
          },
          body: body,
        );
      } on Object {
        if (generation != _generation) return _SendResult.dropped;
        if (attempt < _maxAttempts) {
          if (!await _waitBeforeRetry(_retryDelay(attempt))) {
            return _SendResult.dropped;
          }
          continue;
        }
        _diagnose('batch_dropped');
        return _SendResult.dropped;
      }
      if (generation != _generation) return _SendResult.dropped;
      if (response.statusCode == 202) return _SendResult.acknowledged;
      if (response.statusCode == 401) {
        _stopped = true;
        _buffer.clear();
        _queue.clear();
        _diagnose('unauthorized');
        return _SendResult.dropped;
      }
      if (response.statusCode == 413) {
        if (batch.events.length > 1) return _SendResult.split;
        _stopped = true;
        _buffer.clear();
        _queue.clear();
        _diagnose('payload_too_large');
        return _SendResult.dropped;
      }
      if (response.statusCode == 429 || response.statusCode >= 500) {
        if (attempt < _maxAttempts) {
          final waited = await _waitBeforeRetry(
            response.statusCode == 429
                ? _retryAfter(response) ?? _retryDelay(attempt)
                : _retryDelay(attempt),
          );
          if (!waited) return _SendResult.dropped;
          continue;
        }
      }
      _diagnose('batch_dropped');
      return _SendResult.dropped;
    }
    return _SendResult.dropped;
  }

  Duration? _retryAfter(TransportResponse response) {
    final value = response.header('retry-after');
    if (value == null) return null;
    final seconds = num.tryParse(value);
    if (seconds != null && seconds >= 0) {
      if (seconds >= _maxRetryAfter.inSeconds) return _maxRetryAfter;
      return Duration(milliseconds: (seconds * 1000).round());
    }
    final date = DateTime.tryParse(value)?.toUtc() ?? _parseHttpDate(value);
    if (date == null) return null;
    final difference = date.difference(_clock().toUtc());
    if (difference.isNegative) return Duration.zero;
    return difference > _maxRetryAfter ? _maxRetryAfter : difference;
  }

  Duration _retryDelay(int attempt) {
    final maximumMs = min(500 * (1 << (attempt - 1)), 30000);
    final value = _randomValue();
    if (!value.isFinite || value < 0 || value > 1) return Duration.zero;
    return Duration(milliseconds: (value * maximumMs).floor());
  }

  Future<bool> _waitBeforeRetry(Duration duration) async {
    try {
      await _delay(duration);
      return true;
    } on Object {
      _diagnose('retry_delay_error');
      return false;
    }
  }

  void _invalidateDelivery() {
    _generation++;
    // Already-started I/O may finish, but must never delay or mutate new work.
    _draining = null;
  }

  void optOut() {
    _invalidateDelivery();
    _optedOut = true;
    _cohortIdentifier = null;
    _buffer.clear();
    _queue.clear();
    _variants.clear();
    _session = null;
    _sessionTimer?.cancel();
    _sessionTimer = null;
  }

  void optIn() {
    _optedOut = false;
    _resumeIfAllowed();
  }

  void enableCollection() {
    _collectionEnabled = true;
    _resumeIfAllowed();
  }

  void _resumeIfAllowed() {
    if (_options != null && _canCollect && _foreground && _session == null) {
      _startSession();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _foreground = true;
      final wasInactive = _session == null;
      if (wasInactive && _canCollect) {
        _startSession();
        _recordAutomatic('foreground', 'app.foreground');
      }
      return;
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _foreground = false;
      _finishSession();
      unawaited(flush());
    }
  }

  void _recordAutomaticLaunch() {
    _recordAutomatic('launch', 'app.launch', {'launch': 'cold'});
    final options = _requireOptions();
    if (options.privacyMode != PrivacyMode.cohort) return;
    final previous = options.previousAppVersion;
    if (previous == null) {
      _recordAutomatic('firstLaunchOfVersion', 'app.firstLaunchOfVersion');
    } else if (previous != options.appVersion) {
      final version = RegExp(r'^(\d+)\.(\d+)').firstMatch(previous);
      if (version != null) {
        _recordAutomatic('update', 'app.update', {
          'fromVersion': '${version.group(1)}.${version.group(2)}',
        });
      }
    }
  }

  void _recordAutomatic(String key, String name,
      [Map<String, Object> params = const {}]) {
    final options = _options;
    if (options == null ||
        options.automaticEvents[key] == false ||
        (options.automaticEvents[key] ??
                (key == 'launch' || key == 'foreground')) ==
            false) {
      return;
    }
    final event = _createEvent(
      'event',
      name,
      EventOptions(params: params),
      allowReserved: true,
    );
    if (event != null) _appendEvent(event);
  }

  void _markActivity(String type) {
    final now = _clock();
    final current = _session;
    if (current != null &&
        now.difference(current.lastActivity) >= const Duration(minutes: 5)) {
      _finishSession();
    }
    _session ??= _ActiveSession(now);
    _session!.lastActivity = now;
    if (type == 'view') _session!.viewCount += 1;
    _sessionTimer?.cancel();
    _sessionTimer = Timer(const Duration(minutes: 5), _expireSession);
  }

  void _startSession() {
    _sessionTimer?.cancel();
    _session = _ActiveSession(_clock());
  }

  void _expireSession() {
    if (_session == null) return;
    if (_clock().difference(_session!.lastActivity) >=
        const Duration(minutes: 5)) {
      _finishSession();
    } else {
      _sessionTimer = Timer(const Duration(minutes: 5), _expireSession);
    }
  }

  void _finishSession() {
    final session = _session;
    _session = null;
    _sessionTimer?.cancel();
    _sessionTimer = null;
    if (session == null || _options == null || !_canCollect) {
      return;
    }
    final durationSeconds =
        max(0, _clock().difference(session.startedAt).inSeconds);
    final event = <String, Object?>{
      'type': 'session',
      'ts': _nowSeconds(),
      'durationBucket': _bucket(durationSeconds, _durationBuckets),
      'viewsBucket': _viewsBucket(session.viewCount),
      if (session.features.isNotEmpty)
        'features': session.features.take(20).toList(),
      if (_requireOptions().privacyMode == PrivacyMode.cohort)
        'cohortHash': _cohortHash(),
    };
    _buffer.add(event);
    unawaited(flush());
  }

  String _bucket(int amount, List<(int, String)> buckets) =>
      buckets.firstWhere((bucket) => amount < bucket.$1).$2;

  String _viewsBucket(int count) {
    if (count == 0) return '0';
    if (count == 1) return '1';
    if (count <= 3) return '2-3';
    if (count <= 6) return '4-6';
    if (count <= 10) return '7-10';
    if (count <= 20) return '11-20';
    return '21+';
  }

  int _nowSeconds() => (_clock().millisecondsSinceEpoch ~/ 60000) * 60;

  void _diagnose(String code) {
    if (_options?.debug != true) return;
    try {
      _onDiagnostic?.call(code);
    } on Object {
      // A diagnostic callback must not interrupt collection or host-app work.
    }
  }

  AnalyticsOptions _requireOptions() {
    final options = _options;
    if (options == null) throw StateError('configure() must be called first.');
    return options;
  }

  void _detachLifecycle() {
    WidgetsBinding.instance.removeObserver(this);
    _flushTimer?.cancel();
    _flushTimer = null;
    _sessionTimer?.cancel();
    _sessionTimer = null;
  }

  void dispose() {
    _invalidateDelivery();
    _detachLifecycle();
    _stopped = true;
    _options = null;
    _context = null;
    _cohortIdentifier = null;
    _session = null;
    _buffer.clear();
    _queue.clear();
    _variants.clear();
  }
}

enum _SendResult { acknowledged, dropped, split }

class _PendingBatch {
  _PendingBatch(this.events);

  final List<Map<String, Object?>> events;
  String? idempotencyKey;
}

class _ActiveSession {
  _ActiveSession(DateTime now)
      : startedAt = now,
        lastActivity = now;

  final DateTime startedAt;
  DateTime lastActivity;
  int viewCount = 0;
  final Set<String> features = {};
  final Set<String> infoNames = {};
}

Future<void> _defaultDelay(Duration duration) => Future<void>.delayed(duration);

String _secureUuid() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex =
      bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
