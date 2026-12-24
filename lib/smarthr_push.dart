import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'smarthr_notification_router.dart';
import 'smarthr_sound.dart';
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
  static GlobalKey<NavigatorState>? navigatorKey;
  static bool Function()? _isRecoveryActive;
  static bool _started = false;

  static Future<void> _openPushMessage(RemoteMessage message) async {
    if (_isRecoveryActive?.call() == true) return;
    final eventType = message.data['event_type']?.toString().trim() ?? '';
    final notifId = (message.data['id'] ?? message.data['notification_id'])?.toString().trim() ?? '';
    final db = Supabase.instance.client;
    final uid = db.auth.currentUser?.id;
    if (notifId.isNotEmpty && uid != null) {
      unawaited(
        db
            .from('smarthr_notifications')
            .update({'read_at': DateTime.now().toUtc().toIso8601String()})
            .eq('id', notifId)
            .eq('recipient_id', uid)
            .isFilter('read_at', null)
            .catchError((_) => <dynamic>[]),
      );
    }

    try {
      for (var attempt = 0; attempt < 24; attempt++) {
        if (_isRecoveryActive?.call() == true) return;
        final navState = navigatorKey?.currentState;
        final navCtx = navState?.overlay?.context ?? navigatorKey?.currentContext;
        if (navState != null &&
            navState.mounted &&
            navCtx != null &&
            navCtx.mounted &&
            db.auth.currentUser != null) {
          if (eventType.isNotEmpty) {
            await openSmartHrNotificationTarget(
              navCtx,
              eventType,
              navigator: navState,
            );
          }
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    } catch (_) {}
  }

  static void _showForegroundNotification(RemoteMessage message) {
    final title = (message.notification?.title ?? message.data['title']?.toString() ?? 'SmartHr').trim();
    final body = (message.notification?.body ?? message.data['body']?.toString() ?? '').trim();
    if (title.isEmpty && body.isEmpty) return;

    final key = (message.data['id'] ?? message.data['notification_id'])?.toString().trim();
    final dedupKey = (key != null && key.isNotEmpty)
        ? key
        : (message.messageId ?? '$title|$body');
    final eventType = message.data['event_type']?.toString().trim() ?? '';
    unawaited(SmartHrSound.playNotification(dedupKey: dedupKey));
    showBrowserPushNotice(title.isEmpty ? 'SmartHr' : title, body);

    final messenger = messengerKey.currentState;
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 6),
          action: eventType.isNotEmpty && navigatorKey != null
              ? SnackBarAction(
                  label: 'Open',
                  textColor: const Color(0xFF93C5FD),
                  onPressed: () {
                    unawaited(_openPushMessage(message));
                  },
                )
              : null,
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

  static Future<void> start({
    GlobalKey<ScaffoldMessengerState>? key,
    GlobalKey<NavigatorState>? navigatorKey,
    bool Function()? isRecoveryActive,
  }) async {
    if (key != null) messengerKey = key;
    if (navigatorKey != null) SmartHrPush.navigatorKey = navigatorKey;
    if (isRecoveryActive != null) _isRecoveryActive = isRecoveryActive;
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
      FirebaseMessaging.onMessageOpenedApp.listen((m) {
        unawaited(_openPushMessage(m));
      });
      final initialMessage = await messaging.getInitialMessage();
      if (initialMessage != null) {
        unawaited(_openPushMessage(initialMessage));
      }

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
