import 'package:flutter_test/flutter_test.dart';

// BEGIN QUICKSTART SNIPPET
import 'package:periscopiq_flutter/periscopiq_flutter.dart';

Future<void> initializeAnalytics() async {
  final analytics = Periscopiq.instance;
  analytics.configure(
    const AnalyticsOptions(
      appId: 'app_YOUR_APP_ID',
      ingestKey: 'YOUR_WRITE_ONLY_INGEST_KEY',
      appVersion: '1.0.0',
      deviceClass: DeviceClass.phone,
      privacyMode: PrivacyMode.zeroId,
      preConsentCollection: PreConsentCollection.none,
    ),
  );

  // Call after the host app has obtained any consent it requires.
  analytics.enableCollection();
  analytics.view('page.home');
  analytics.event('checkout_completed');
  await analytics.flush();
}
// END QUICKSTART SNIPPET

void main() {
  test('quickstart setup compiles', () {
    expect(initializeAnalytics, isA<Function>());
  });
}
