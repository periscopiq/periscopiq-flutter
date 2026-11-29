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
  appId: 'YOUR_APP_ID',
  appVersion: '1.0.0',
  ingestKey: 'YOUR_WRITE_ONLY_INGEST_KEY',
  deviceClass: DeviceClass.phone,
));

analytics.view('Home');
analytics.feature('export');
```

Use `privacyMode: PrivacyMode.cohort` (with a `cohortIdentifier`) for Anonymous Cohort mode.
The `example/` app demonstrates both modes and runs capture-only until an app ID and key are given.

Documentation: https://docs.periscopiq.com

## Store privacy labels (draft — pending legal review)

This is the PeriscopIQ Flutter SDK contribution only; include the app's own data
practices separately and confirm the final labels with legal counsel.

- **Apple:** Product Interaction; Diagnostics only when enabled. Data Not Linked
  to You; not used for tracking; no App Tracking Transparency prompt.
- **Google Play:** App activity → App interactions; Diagnostics only when
  enabled. Collected, not shared.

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
