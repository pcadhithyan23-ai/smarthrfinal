import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Identifies a newly added/updated module or option and its release version ID.
/// Whenever [updateId] changes for an option, the dark red NEW tag shows for
/// 24 hours from the first time each user opens the updated app.
class SmartHrFeatureUpdate {
  final String updateId;
  const SmartHrFeatureUpdate(this.updateId);
}

/// Central registry containing ONLY newly updated options/features.
/// Update or add an entry (with a fresh [updateId]) only when that option
/// receives a brand-new feature; it stays visible for 24 hours per user from
/// their first open and hides automatically afterward.
const Map<String, SmartHrFeatureUpdate> kSmartHrFeatureUpdates = {
  'HR Letters': SmartHrFeatureUpdate('2026-12-24-r1'),
  'My HR Letters': SmartHrFeatureUpdate('2026-12-24-r1'),
};

/// Tracks per-user first-open timestamps in [SharedPreferences] so each
/// updated option tag stays visible for 24 hours from that user's first open.
class SmartHrUpdateTagTracker {
  static String? _loadedUid;
  static final Map<String, DateTime> _firstSeenByToken = {};
  static Future<void>? _pending;
  static String? _pendingUid;

  static String _storageKey(String uid) => 'smarthr_tag_first_seen_$uid';
  static String _token(String optionKey, String updateId) => '$optionKey::$updateId';

  static Future<void> ensureLoaded(String? uid) {
    final normalizedUid = (uid ?? '').trim().isEmpty ? 'guest' : uid!.trim();
    if (_loadedUid == normalizedUid && _pending == null) {
      return Future.value();
    }
    if (_pending != null && _pendingUid == normalizedUid) {
      return _pending!;
    }
    _pendingUid = normalizedUid;
    final future = _loadInternal(normalizedUid);
    _pending = future;
    return future.whenComplete(() {
      if (_pending == future) {
        _pending = null;
        _pendingUid = null;
      }
    });
  }

  static Future<void> _loadInternal(String uid) async {
    final nowUtc = DateTime.now().toUtc();
    final loaded = <String, DateTime>{};
    var dirty = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey(uid));
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final parsed = DateTime.tryParse('${entry.value}')?.toUtc();
            if (parsed != null) {
              loaded['${entry.key}'] = parsed;
            }
          }
        }
      }
      final activeTokens = <String>{};
      for (final entry in kSmartHrFeatureUpdates.entries) {
        final tok = _token(entry.key, entry.value.updateId);
        activeTokens.add(tok);
        if (!loaded.containsKey(tok)) {
          loaded[tok] = nowUtc;
          dirty = true;
        }
      }
      final beforeCount = loaded.length;
      loaded.removeWhere((k, _) => !activeTokens.contains(k));
      if (loaded.length != beforeCount) dirty = true;

      if (dirty) {
        await prefs.setString(
          _storageKey(uid),
          jsonEncode({
            for (final entry in loaded.entries)
              entry.key: entry.value.toIso8601String(),
          }),
        );
      }
    } catch (_) {
      for (final entry in kSmartHrFeatureUpdates.entries) {
        final tok = _token(entry.key, entry.value.updateId);
        loaded.putIfAbsent(tok, () => nowUtc);
      }
    }
    _firstSeenByToken
      ..clear()
      ..addAll(loaded);
    _loadedUid = uid;
  }

  static bool isVisible(String optionKey, {DateTime? now}) {
    final def = kSmartHrFeatureUpdates[optionKey.trim()];
    if (def == null) return false;
    final tok = _token(optionKey.trim(), def.updateId);
    final seenAt = _firstSeenByToken[tok];
    if (seenAt == null) return false;
    final current = (now ?? DateTime.now()).toUtc();
    return current.difference(seenAt) < const Duration(hours: 24);
  }
}

/// Returns true if [optionKey] has an active update within this user's
/// 24-hour first-open window.
bool smartHrHasNewUpdate(String optionKey, {DateTime? now}) =>
    SmartHrUpdateTagTracker.isVisible(optionKey, now: now);

/// Clean, compact dark-red micro tag (`NEW`) shown on newly updated options.
class SmartHrNewTag extends StatelessWidget {
  final bool compact;
  final String label;

  const SmartHrNewTag({
    super.key,
    this.compact = false,
    this.label = 'NEW',
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'New update available',
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 6 : 7,
          vertical: compact ? 2.5 : 3,
        ),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFB91C1C), Color(0xFF7F1D1D)],
          ),
          borderRadius: BorderRadius.circular(6),
          boxShadow: const [
            BoxShadow(
              color: Color(0x387F1D1D),
              blurRadius: 4,
              offset: Offset(0, 1.5),
            ),
          ],
        ),
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          style: TextStyle(
            color: Colors.white,
            fontSize: compact ? 8.5 : 9.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.65,
            height: 1.05,
          ),
        ),
      ),
    );
  }
}
