import 'dart:js_interop';

@JS('__smartHrWebLock.isSupported')
external JSPromise<JSBoolean> _jsWebLockSupported();

@JS('__smartHrWebLock.enroll')
external JSPromise<JSString> _jsWebLockEnroll(JSString userId, JSString email);

@JS('__smartHrWebLock.verify')
external JSPromise<JSBoolean> _jsWebLockVerify(JSString credBase64);

Future<bool> isWebDeviceLockSupported() async {
  try {
    final res = await _jsWebLockSupported()
        .toDart
        .timeout(const Duration(seconds: 4));
    return res.toDart;
  } catch (_) {
    return false;
  }
}

Future<String?> enrollWebDeviceLock(String userId, String email) async {
  try {
    final cred = await _jsWebLockEnroll(userId.toJS, email.toJS)
        .toDart
        .timeout(const Duration(seconds: 65));
    final value = cred.toDart.trim();
    return value.isEmpty ? null : value;
  } catch (_) {
    return null;
  }
}

Future<bool> verifyWebDeviceLock(String credentialId) async {
  try {
    final res = await _jsWebLockVerify(credentialId.toJS)
        .toDart
        .timeout(const Duration(seconds: 65));
    return res.toDart;
  } catch (_) {
    return false;
  }
}
