# Periscopiq Flutter SDK

`periscopiq_flutter` is a Flutter SDK for iOS, Android, and web. It has no Dart package runtime
dependencies beyond the Flutter SDK; native and browser HTTP transports use platform libraries.
Events, retries, session state, and cohort hashes stay in memory.

The API and privacy contract are in [`docs/sdk/spec.md`](../../docs/sdk/spec.md). Package-specific
integration and privacy notes are in [`docs/sdk/flutter.md`](../../docs/sdk/flutter.md). The
`example/` app demonstrates both Zero-ID and Anonymous Cohort modes. It defaults to capture-only
until configured with an app ID and write-only ingest key.

## Run checks locally

```sh
cd sdks/flutter
flutter pub get --offline
dart format --set-exit-if-changed .
flutter analyze
flutter test
```

`test/conformance_test.dart` reads `packages/conformance/scenarios.json` and the shared
`packages/schemas/fixtures/` directly from the repository. It makes no network requests.

## Publishing

Publishing is disabled until the repository variable `PUB_DEV_PUBLISH_ENABLED` is set to `true`.
The manually dispatched workflow also requires the owner-managed `PUB_DEV_TOKEN` secret and runs
only from `main`. Configure the pub.dev publisher, and install the
token before enabling it. The workflow performs `dart pub publish --dry-run` before publishing.
