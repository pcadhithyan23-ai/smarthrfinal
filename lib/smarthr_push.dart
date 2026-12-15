import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Public Firebase web configuration (safe to keep in the app) and Web Push key.
const String _webPushKey = 'BIx0IcJp-Ccr6DFsqOSdIYSeKwrnJy6hyvdp_pn5GPjyzXf-zcBAJ9Ez8hQMUHJqHFFZy6NR6YoY8DMXkAMB7tw';
const FirebaseOptions _webOptions = FirebaseOptions(
  apiKey: 'AIzaSyAQKPakLJLpabYIhrLxE_I-e330StI3-LM',
  authDomain: 'smarthr-f2e1b.firebaseapp.com',
  projectId: 'smarthr-f2e1b',
  storageBucket: 'smarthr-f2e1b.firebasestorage.app',
  messagingSenderId: '1045962198481',
  appId: '1:1045962198481:web:aeb82a379f7ead7ecda4f0',
  measurementId: 'G-DMYFSQDQ91',
);

/// Push notifications (phone / laptop). Never blocks or breaks the app: any
/// failure (no permission, Firebase not configured, offline) is ignored.
class SmartHrPush {
  static bool _started = false;

  static Future<void> start() async {
    if (_started) return;
    _started = true;
    try {
      await Firebase.initializeApp(options: kIsWeb ? _webOptions : null);
      final messaging = FirebaseMessaging.instance;
      final db = Supabase.instance.client;

      Future<void> register() async {
        try {
          if (db.auth.currentUser == null) return;
          final settings = await messaging.requestPermission(alert: true, badge: true, sound: true);
          if (settings.authorizationStatus == AuthorizationStatus.denied) return;
          final token = await messaging.getToken(vapidKey: kIsWeb ? _webPushKey : null);
          if (token == null || token.isEmpty) return;
          await db.rpc('register_push_token', params: {
            'p_token': token,
            'p_platform': kIsWeb ? 'web' : defaultTargetPlatform.name,
          });
        } catch (e) {
          debugPrint('Push registration skipped: $e');
        }
      }

      db.auth.onAuthStateChange.listen((event) {
        if (event.session != null) register();
      });
      messaging.onTokenRefresh.listen((_) => register());
      await register();
    } catch (e) {
      debugPrint('Push setup skipped: $e');
    }
  }
}
