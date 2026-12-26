import 'dart:js_interop';
import 'package:web/web.dart' as web;

web.AudioContext? _audioCtx;
bool _unlockBound = false;

web.AudioContext? _ensureContext() {
  try {
    _audioCtx ??= web.AudioContext();
    return _audioCtx;
  } catch (_) {
    return null;
  }
}

void warmUpNotificationSound() {
  if (_unlockBound) return;
  _unlockBound = true;
  try {
    final unlock = ((web.Event _) {
      final ctx = _ensureContext();
      if (ctx != null && ctx.state == 'suspended') {
        ctx.resume();
      }
    }).toJS;
    web.window.addEventListener('pointerdown', unlock, true.toJS);
    web.window.addEventListener('touchstart', unlock, true.toJS);
    web.window.addEventListener('click', unlock, true.toJS);
    web.window.addEventListener('keydown', unlock, true.toJS);
  } catch (_) {}
}

Future<void> playPlatformNotificationSound() async {
  try {
    final ctx = _ensureContext();
    if (ctx == null) return;
    if (ctx.state == 'suspended') {
      await ctx.resume().toDart.timeout(const Duration(milliseconds: 250));
      if (ctx.state != 'running') return;
    }
    final now = ctx.currentTime;
    // Two crisp rising chimes (C6 -> E6) matching standard notification alerts.
    void chime(double startOffset, double freqHz, double duration) {
      final osc = ctx.createOscillator();
      final gain = ctx.createGain();
      osc.type = 'sine';
      osc.frequency.setValueAtTime(freqHz, now + startOffset);
      gain.gain.setValueAtTime(0.0001, now + startOffset);
      gain.gain.exponentialRampToValueAtTime(0.18, now + startOffset + 0.015);
      gain.gain.exponentialRampToValueAtTime(
        0.0001,
        now + startOffset + duration,
      );
      osc.connect(gain);
      gain.connect(ctx.destination);
      osc.start(now + startOffset);
      osc.stop(now + startOffset + duration + 0.02);
    }

    chime(0.0, 1046.5, 0.14);
    chime(0.12, 1318.5, 0.22);
  } catch (_) {}
}
