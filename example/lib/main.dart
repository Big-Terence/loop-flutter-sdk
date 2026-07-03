import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:loop_flutter/loop.dart';

// ---------------------------------------------------------------------------
// Loop Flutter SDK — Example / Smoke app
//
// Tests the full golden path:
//   configure → identify → start → registerForPush → track
//
// To run against a local wrangler dev worker on port 8787:
//   flutter run
// The default API base in this sample points to the local worker.
// ---------------------------------------------------------------------------

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialise Firebase before anything else.
  await Firebase.initializeApp();

  // Register Loop's background handler BEFORE runApp.
  FirebaseMessaging.onBackgroundMessage(loopFirebaseBackgroundHandler);

  // Configure the SDK. In production use:
  //   apiBase: 'https://loop-ingest.loop-push.workers.dev'
  await Loop.configure(
    apiBase: 'http://localhost:8787', // loopback — allowed for dev
    tenantId: 'smoke-tenant',
    publishableKey: 'lpk_live_REPLACE_WITH_YOUR_KEY',
  );

  // Identify the user.
  Loop.identify('smoke-user-001');

  // Start session tracking (emits app_open once per process).
  Loop.start();

  runApp(const LoopExampleApp());
}

class LoopExampleApp extends StatelessWidget {
  const LoopExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Loop Flutter Example',
      home: const SmokeScreen(),
    );
  }
}

class SmokeScreen extends StatefulWidget {
  const SmokeScreen({super.key});

  @override
  State<SmokeScreen> createState() => _SmokeScreenState();
}

class _SmokeScreenState extends State<SmokeScreen> {
  final _log = <String>[];

  void _append(String msg) => setState(() => _log.add(msg));

  Future<void> _runSmoke() async {
    _append('configure ✓ (done in main)');
    _append('identify("smoke-user-001") ✓');

    // Register for push — on a simulator/emulator this will emit
    // push_registration_failed which is expected behaviour.
    _append('registerForPush() → calling…');
    await Loop.registerForPush();
    _append('registerForPush() → done');

    // Track a test event.
    Loop.track('smoke_test', {
      'version': '0.1.0',
      'platform': 'flutter',
      'passed': true,
    });
    _append('track("smoke_test") ✓');

    // Consent.
    Loop.setMarketingConsent(true);
    _append('setMarketingConsent(true) ✓');

    // RevenueCat link.
    final rcId = Loop.identifyForRevenueCat('rc-smoke-user');
    _append('identifyForRevenueCat → "$rcId" ✓');

    _append('--- smoke complete ---');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Loop SDK Smoke')),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              itemCount: _log.length,
              itemBuilder: (_, i) => Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Text(_log[i], style: const TextStyle(fontFamily: 'monospace')),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: ElevatedButton(
              onPressed: _runSmoke,
              child: const Text('Run smoke test'),
            ),
          ),
        ],
      ),
    );
  }
}
