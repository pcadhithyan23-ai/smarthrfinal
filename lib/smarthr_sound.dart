import 'smarthr_sound_native.dart'
    if (dart.library.js_interop) 'smarthr_sound_web.dart' as impl;

/// Plays an in-app chime when notifications arrive while the app is open.
/// Deduplicates across FCM foreground pushes and Supabase Realtime events.
class SmartHrSound {
  static DateTime? _lastPlayed;
  static final Set<String> _recentKeys = <String>{};

  static void warmUp() => impl.warmUpNotificationSound();

  static Future<void> playNotification({String? dedupKey}) async {
    final now = DateTime.now();
    if (dedupKey != null && dedupKey.isNotEmpty) {
      if (_recentKeys.contains(dedupKey)) return;
      _recentKeys.add(dedupKey);
      if (_recentKeys.length > 50) {
        _recentKeys.remove(_recentKeys.first);
      }
    }
    if (_lastPlayed != null &&
        now.difference(_lastPlayed!).inMilliseconds < 2500) {
      return;
    }
    _lastPlayed = now;
    await impl.playPlatformNotificationSound();
  }
}
