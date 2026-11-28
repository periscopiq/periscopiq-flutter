# Periscopiq Flutter sample

This Flutter app demonstrates Zero-ID and Anonymous Cohort event collection, lifecycle flushes,
and automatic views from static route names. It includes iOS, Android, and web runners. Without
credentials it stays in capture-only mode and makes no requests.

Run on web:

```sh
flutter pub get --offline
flutter run -d chrome
```

For delivery, provide an app ID and write-only ingest key at launch:

```sh
flutter run -d chrome \
  --dart-define=PERISCOPIQ_APP_ID=app_YOUR_APP_ID \
  --dart-define=PERISCOPIQ_INGEST_KEY=YOUR_WRITE_ONLY_INGEST_KEY
```

For Cohort mode, supply the host application's approved app-scoped identifier source through
`PERISCOPIQ_COHORT_IDENTIFIER`. Do not use a management credential or put personal data in event
names or parameters. The sample's static platform context is for demonstration; configure the
actual coarse context for your app.
