// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:periscopiq_flutter/periscopiq_flutter.dart';

const appId = String.fromEnvironment(
  'PERISCOPIQ_APP_ID',
  defaultValue: 'app_YOUR_APP_ID',
);
const ingestKey = String.fromEnvironment('PERISCOPIQ_INGEST_KEY');
const cohortIdentifier = String.fromEnvironment('PERISCOPIQ_COHORT_IDENTIFIER');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ExampleApp());
}

class ExampleApp extends StatefulWidget {
  const ExampleApp({super.key});

  @override
  State<ExampleApp> createState() => _ExampleAppState();
}

class _ExampleAppState extends State<ExampleApp> {
  final analytics = Periscopiq.instance;
  PrivacyMode mode = PrivacyMode.zeroId;
  int recorded = 0;
  bool collectionEnabled = false;

  @override
  void initState() {
    super.initState();
    _configure();
  }

  void _configure() {
    analytics.configure(
      AnalyticsOptions(
        appId: appId,
        appVersion: '1.0.0',
        ingestKey: ingestKey.isEmpty ? null : ingestKey,
        privacyMode: mode,
        deviceClass: DeviceClass.phone,
        preConsentCollection: PreConsentCollection.none,
        debug: ingestKey.isEmpty || appId.contains('YOUR_APP_ID'),
        automaticEvents: const {'launch': false, 'foreground': false},
      ),
    );
  }

  void _recordView() {
    analytics.view('page.checkout');
    setState(() => recorded++);
  }

  @override
  void dispose() {
    analytics.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'PeriscopIQ Flutter sample',
        navigatorObservers: [
          PeriscopiqRouteObserver(
            client: analytics,
            routeViews: const {
              '/': 'page.home',
              '/checkout': 'page.checkout',
            },
          ),
        ],
        routes: {
          '/': (_) => Scaffold(
                appBar: AppBar(title: const Text('PeriscopIQ Flutter sample')),
                body: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DropdownButton<PrivacyMode>(
                        value: mode,
                        items: const [
                          DropdownMenuItem(
                            value: PrivacyMode.zeroId,
                            child: Text('Zero-ID'),
                          ),
                          DropdownMenuItem(
                            value: PrivacyMode.cohort,
                            child: Text('Anonymous Cohort'),
                          ),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          setState(() {
                            mode = value;
                            recorded = 0;
                            collectionEnabled = false;
                            _configure();
                          });
                        },
                      ),
                      Text(
                        ingestKey.isEmpty || appId.contains('YOUR_APP_ID')
                            ? 'Capture-only: provide app id and ingest key to send.'
                            : 'Configured for ${mode.wireValue}.',
                      ),
                      const SizedBox(height: 12),
                      Text('Recorded sample actions: $recorded'),
                      FilledButton(
                        onPressed: () {
                          analytics.enableCollection();
                          if (mode == PrivacyMode.cohort &&
                              cohortIdentifier.isNotEmpty) {
                            analytics.setUserIdentifier(cohortIdentifier);
                          }
                          setState(() => collectionEnabled = true);
                        },
                        child: Text(
                          collectionEnabled
                              ? 'Collection enabled'
                              : 'Enable collection after consent',
                        ),
                      ),
                      FilledButton(
                        onPressed: () {
                          analytics.event('checkout_completed');
                          setState(() => recorded++);
                        },
                        child: const Text('Record checkout'),
                      ),
                      FilledButton(
                        onPressed: _recordView,
                        child: const Text('Record checkout view'),
                      ),
                      FilledButton(
                        onPressed: () =>
                            Navigator.of(context).pushNamed('/checkout'),
                        child: const Text('Open checkout route'),
                      ),
                      FilledButton(
                        onPressed: analytics.flush,
                        child: const Text('Flush now'),
                      ),
                    ],
                  ),
                ),
              ),
          '/checkout': (_) => Scaffold(
                appBar: AppBar(title: const Text('Checkout')),
                body: const Center(
                    child: Text('The route observer emits page.checkout.')),
              ),
        },
      );
}
