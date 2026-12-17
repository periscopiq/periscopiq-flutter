# PeriscopIQ Flutter SDK

Flutter SDK (iOS, Android, web) for PeriscopIQ, a privacy-first app analytics service.
It defaults to **Zero-ID** mode (no user or device identifier is sent) and offers an optional
**Anonymous Cohort** mode. Events, retries, session state, and cohort hashes are kept in memory only.
The package has no Dart dependencies beyond the Flutter SDK.

> Status: early (0.1.0). Not yet published to pub.dev; install from git.

## Install

```yaml
dependencies:
  periscopiq_flutter:
    git:
      url: https://github.com/periscopiq/periscopiq-flutter.git
```

## Usage

```dart
import 'package:periscopiq_flutter/periscopiq_flutter.dart';

final analytics = Periscopiq.instance;

analytics.configure(const AnalyticsOptions(
  appId: 'app_YOUR_APP_ID',
  appVersion: '1.0.0',
  ingestKey: 'YOUR_WRITE_ONLY_INGEST_KEY',
  deviceClass: DeviceClass.phone,
  preConsentCollection: PreConsentCollection.none,
));

// Call after the host app has obtained any consent it requires.
analytics.enableCollection();
analytics.view('page.home');
analytics.feature('export');
```

Use `privacyMode: PrivacyMode.cohort` (with a `cohortIdentifier`) for Anonymous Cohort mode.
The `example/` app demonstrates both modes and runs capture-only until an app ID and key are given.

Documentation: https://docs.periscopiq.com

## Store privacy labels (draft — pending legal review)

This is the PeriscopIQ Flutter SDK contribution only; include the app's own data
practices separately and confirm the final labels with legal counsel.

- **Apple (Zero-ID mode):** Product Interaction; Diagnostics only if the host
  app separately forwards the SDK's diagnostic callbacks. Not Linked to You;
  not used for tracking.
- **Google Play (Zero-ID mode):** App interactions; Diagnostics only if the
  host app separately forwards the SDK's diagnostic callbacks. Not shared; no
  device or advertising identifiers.

These draft labels describe Zero-ID mode. Cohort mode sends a stable
`cohortHash` derived from the app-provided cohort identifier; have legal counsel
determine its disclosure separately before enabling that mode.

See the [Apple privacy-label guidance](https://docs.periscopiq.com/privacy/privacy-labels/)
and [Google Play data-safety guidance](https://docs.periscopiq.com/privacy/google-play-data-safety/).

## Development

```sh
flutter pub get
dart format --set-exit-if-changed .
flutter analyze
flutter test
```

`test/conformance_test.dart` runs protocol scenarios and wire fixtures vendored from the
PeriscopIQ monorepo in `conformance/`. It makes no network requests.

## License

MIT, see [LICENSE](LICENSE).

## Collection controls and migration

With `PreConsentCollection.none`, restoring the host preference via `optIn()`
does not authorize collection. Call `enableCollection()` only after the host
approves this purpose. Either call can come first. While opted out, enabling
collection alone has no effect on sending. The host still owns any persisted
preference.

Opting out discards pending events, experiments and session state. In Cohort
mode supply the approved source again via `setUserIdentifier` after both gates
open. Data collected before withdrawal is never replayed. A request already
handed to the operating system may finish. Its result cannot trigger retries or
stop a newer configuration.

## Cohort source requirement

An approved Cohort configuration needs a reviewed, app-scoped source. Without one,
events and sessions are discarded. Debug diagnostics report `cohort_source_unavailable`.
Variant calls may return a local random choice but never assign or record an exposure.
With strict collection, call `setUserIdentifier` after enabling collection and restoring
the host preference. Do not pass an identifier in advance. Replacement, withdrawal or
`setUserIdentifier(null)` discards pending work and assignment state. No history is replayed.
Earlier versions using a shared platform and version source can undercount installations
and join unrelated actions in historical reports.
