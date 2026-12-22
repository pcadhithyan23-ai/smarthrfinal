import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const MethodChannel _soundChannel = MethodChannel('com.smarthr.app/sound');

void warmUpNotificationSound() {}

Future<void> playPlatformNotificationSound() async {
  try {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      await _soundChannel.invokeMethod<void>('playNotificationSound');
      return;
    }
  } catch (_) {}
  try {
    await SystemSound.play(SystemSoundType.alert);
  } catch (_) {}
}
