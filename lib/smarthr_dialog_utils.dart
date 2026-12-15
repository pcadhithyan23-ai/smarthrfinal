import 'package:flutter/foundation.dart';

/// Disposes text controllers (or any ChangeNotifier) that were handed to a
/// dialog, but only after the dialog's exit transition has completely
/// finished.
///
/// Calling `controller.dispose()` right after `await showDialog(...)` returns
/// is unsafe: the route is popped, yet the dialog is still on screen while it
/// animates out. Its TextFields keep using the controller, which raises
/// "A TextEditingController was used after being disposed" and then cascades
/// into dirty-widget / `_dependents.isEmpty` / duplicate-key framework errors.
void smarthrDisposeLater(Iterable<ChangeNotifier> notifiers) {
  final items = List<ChangeNotifier>.of(notifiers, growable: false);
  Future<void>.delayed(const Duration(milliseconds: 800), () {
    for (final item in items) {
      try {
        item.dispose();
      } catch (_) {
        // Already disposed elsewhere; nothing more to release.
      }
    }
  });
}
