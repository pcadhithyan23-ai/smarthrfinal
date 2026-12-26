import 'package:web/web.dart' as web;

Future<void> showBrowserPushNotice(String title, String body) async {
  try {
    if (web.Notification.permission == 'granted') {
      web.Notification(
        title,
        web.NotificationOptions(
          body: body,
          icon: 'icons/Icon-192.png',
          badge: 'favicon.png',
          silent: false,
        ),
      );
    }
  } catch (_) {}
}
