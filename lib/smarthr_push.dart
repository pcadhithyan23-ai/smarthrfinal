import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'web_push_notice.dart';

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
  static GlobalKey<ScaffoldMessengerState> messengerKey = GlobalKey<ScaffoldMessengerState>();
  static bool _started = false;

  static void _showForegroundNotification(RemoteMessage message) {
    final title = (message.notification?.title ?? message.data['title']?.toString() ?? 'SmartHr').trim();
    final body = (message.notification?.body ?? message.data['body']?.toString() ?? '').trim();
    if (title.isEmpty && body.isEmpty) return;

    showBrowserPushNotice(title.isEmpty ? 'SmartHr' : title, body);

    final messenger = messengerKey.currentState;
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 6),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (title.isNotEmpty) Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
              if (body.isNotEmpty) Text(body),
            ],
          ),
        ),
      );
  }

  static Future<void> start({GlobalKey<ScaffoldMessengerState>? key}) async {
    if (key != null) messengerKey = key;
    if (_started) return;
    _started = true;
    try {
      await Firebase.initializeApp(options: kIsWeb ? _webOptions : null);
      final messaging = FirebaseMessaging.instance;
      final db = Supabase.instance.client;
      try {
        await messaging.setForegroundNotificationPresentationOptions(alert: true, badge: true, sound: true);
      } catch (_) {}

      FirebaseMessaging.onMessage.listen(_showForegroundNotification);

      Future<void> register() async {
        try {
          if (db.auth.currentUser == null) return;
          final settings = await messaging.requestPermission(alert: true, badge: true, sound: true);
          if (settings.authorizationStatus == AuthorizationStatus.denied) {
            debugPrint('Push permission denied');
            return;
          }
          final token = await messaging.getToken(vapidKey: kIsWeb ? _webPushKey : null);
          if (token == null || token.isEmpty) return;
          final platform = kIsWeb ? 'web' : defaultTargetPlatform.name;
          await db.rpc('register_push_token', params: {
            'p_token': token,
            'p_platform': platform,
          });
          debugPrint('Push token registered ($platform)');
        } catch (e) {
          debugPrint('Push registration skipped: $e');
        }
      }

      db.auth.onAuthStateChange.listen((event) {
        if (event.event != AuthChangeEvent.initialSession && event.session != null) {
          register();
        }
      });
      messaging.onTokenRefresh.listen((_) => register());
      await register();
    } catch (e) {
      debugPrint('Push setup skipped: $e');
    }
  }
}
