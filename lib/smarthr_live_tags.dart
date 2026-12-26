import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'smarthr_dialog_utils.dart';
import 'smarthr_new_tag.dart';
import 'smarthr_theme.dart';

class SmartHrServerFeatureTag {
  final String optionKey;
  final bool enabled;
  final String updateId;
  final int durationHours;

  const SmartHrServerFeatureTag({
    required this.optionKey,
    required this.enabled,
    required this.updateId,
    required this.durationHours,
  });
}

class SmartHrLiveFeatureTags {
  SmartHrLiveFeatureTags._();

  static const _kPrefix = 'smarthr_live_tag_seen_';
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);
  static final Map<String, SmartHrServerFeatureTag> _tags = {};
  static final Map<String, DateTime> _firstSeen = {};

  static Future<void> syncFromServer(SupabaseClient db) async {
    try {
      final rows = await db
          .from('app_feature_tags')
          .select('option_key,enabled,update_id,duration_hours');
      final prefs = await SharedPreferences.getInstance();
      final next = <String, SmartHrServerFeatureTag>{};
      for (final raw in List<Map<String, dynamic>>.from(rows)) {
        final key = (raw['option_key'] ?? '').toString().trim();
        if (key.isEmpty) continue;
        final enabled = raw['enabled'] == true;
        final updateId = (raw['update_id'] ?? 'default').toString().trim();
        final hours =
            ((raw['duration_hours'] as num?)?.toInt() ?? 24).clamp(1, 720);
        final tag = SmartHrServerFeatureTag(
          optionKey: key,
          enabled: enabled,
          updateId: updateId,
          durationHours: hours,
        );
        next[key] = tag;

        if (enabled) {
          final prefKey = '$_kPrefix${key}_$updateId';
          final existingMs = prefs.getInt(prefKey);
          if (existingMs == null) {
            final now = DateTime.now();
            await prefs.setInt(prefKey, now.millisecondsSinceEpoch);
            _firstSeen[prefKey] = now;
          } else {
            _firstSeen[prefKey] =
                DateTime.fromMillisecondsSinceEpoch(existingMs);
          }
        }
      }
      _tags
        ..clear()
        ..addAll(next);
      revision.value++;
    } catch (_) {
      // Safe fallback when migration isn't yet applied or offline.
    }
  }

  /// Returns:
  /// - `true` if server has an active, non-expired tag for [optionKey]
  /// - `false` if server explicitly disabled or user window expired
  /// - `null` if no server rule exists (caller can fall back to local rules)
  static bool? serverVisibility(String optionKey) {
    final tag = _tags[optionKey];
    if (tag == null) return null;
    if (!tag.enabled) return false;
    final prefKey = '$_kPrefix${tag.optionKey}_${tag.updateId}';
    final seenAt = _firstSeen[prefKey];
    if (seenAt == null) return true;
    final expiresAt = seenAt.add(Duration(hours: tag.durationHours));
    return DateTime.now().isBefore(expiresAt);
  }

  static SmartHrServerFeatureTag? entryFor(String optionKey) =>
      _tags[optionKey];

  static Future<void> showAdminFeatureTagsDialog(
    BuildContext context,
    List<String> moduleKeys,
  ) async {
    final db = Supabase.instance.client;
    await syncFromServer(db);
    if (!context.mounted) return;
    final keys = <String>{
      ...moduleKeys,
      ..._tags.keys,
    }.toList();

    await showDialog<void>(
      context: context,
      builder: (ctx) => _AdminFeatureTagsDialog(moduleKeys: keys),
    );
  }
}

class _AdminFeatureTagsDialog extends StatefulWidget {
  final List<String> moduleKeys;

  const _AdminFeatureTagsDialog({required this.moduleKeys});

  @override
  State<_AdminFeatureTagsDialog> createState() =>
      _AdminFeatureTagsDialogState();
}

class _AdminFeatureTagsDialogState extends State<_AdminFeatureTagsDialog> {
  String _search = '';
  String? _busyKey;
  int _defaultHours = 24;

  Future<void> _setTag(
    String key,
    bool enabled, {
    int? hours,
    bool refreshTagId = false,
  }) async {
    setState(() => _busyKey = key);
    try {
      final db = Supabase.instance.client;
      final existing = SmartHrLiveFeatureTags.entryFor(key);
      final tagHours = hours ?? existing?.durationHours ?? _defaultHours;
      final nextId = refreshTagId || existing == null
          ? DateTime.now().toUtc().millisecondsSinceEpoch.toString()
          : existing.updateId;

      await db.rpc(
        'admin_set_feature_tag',
        params: {
          'p_option_key': key,
          'p_enabled': enabled,
          'p_update_id': nextId,
          'p_duration_hours': tagHours,
        },
      );
      await SmartHrLiveFeatureTags.syncFromServer(db);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              enabled
                  ? 'Live NEW badge enabled on "$key" (${tagHours}h).'
                  : 'NEW badge hidden on "$key".',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update tag: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busyKey = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = widget.moduleKeys
        .where((k) => k.toLowerCase().contains(_search.trim().toLowerCase()))
        .toList();

    return AlertDialog(
      title: const SmartHrDialogHeader(
        icon: Icons.new_releases_outlined,
        title: 'Manage Feature NEW Badges',
        subtitle:
            'Turn live NEW badges on/off for any module across all employee apps',
      ),
      content: SmartHrDialogWidth(
        maxWidth: 560,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 420),
          child: ValueListenableBuilder<int>(
            valueListenable: SmartHrLiveFeatureTags.revision,
            builder: (context, _, __) => Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        decoration: const InputDecoration(
                          hintText: 'Search module...',
                          prefixIcon: Icon(Icons.search),
                          isDense: true,
                        ),
                        onChanged: (v) => setState(() => _search = v),
                      ),
                    ),
                    const SizedBox(width: 10),
                    DropdownButton<int>(
                      value: _defaultHours,
                      items: const [
                        DropdownMenuItem(value: 12, child: Text('12 hrs')),
                        DropdownMenuItem(value: 24, child: Text('24 hrs')),
                        DropdownMenuItem(value: 48, child: Text('48 hrs')),
                        DropdownMenuItem(value: 72, child: Text('3 days')),
                        DropdownMenuItem(value: 168, child: Text('7 days')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _defaultHours = v);
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: ListView.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (context, index) {
                      final key = filtered[index];
                      final entry = SmartHrLiveFeatureTags.entryFor(key);
                      final enabled = entry?.enabled ?? false;
                      final hrs = entry?.durationHours ?? _defaultHours;
                      final busy = _busyKey == key;

                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: SmartHrTheme.subtleSurface(context),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: enabled
                                ? const Color(0xFFDC2626).withValues(alpha: 0.4)
                                : SmartHrTheme.border(context),
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: (enabled
                                        ? const Color(0xFFDC2626)
                                        : SmartHrTheme.primary)
                                    .withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(
                                enabled
                                    ? Icons.new_releases_rounded
                                    : Icons.label_outline_rounded,
                                size: 18,
                                color: enabled
                                    ? const Color(0xFFDC2626)
                                    : SmartHrTheme.mutedInk(context),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          key,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      if (enabled) ...[
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFB91C1C),
                                            borderRadius:
                                                BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            'NEW • ${hrs}h',
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 10,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  Text(
                                    entry == null
                                        ? 'Using built-in app default'
                                        : enabled
                                            ? 'Live for ${hrs}h per user'
                                            : 'Hidden by Admin override',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: SmartHrTheme.mutedInk(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (enabled)
                              IconButton(
                                tooltip: 'Re-broadcast fresh NEW badge',
                                onPressed: busy
                                    ? null
                                    : () => _setTag(
                                          key,
                                          true,
                                          hours: _defaultHours,
                                          refreshTagId: true,
                                        ),
                                icon: const Icon(Icons.refresh_rounded, size: 19),
                              ),
                            if (busy)
                              const SizedBox(
                                width: 24,
                                height: 24,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            else
                              SmartHrSwitch(
                                value: enabled,
                                onChanged: (v) => _setTag(
                                  key,
                                  v,
                                  hours: _defaultHours,
                                  refreshTagId: v,
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    );
  }
}

class SmartHrLiveNewBadge extends StatelessWidget {
  final String optionKey;
  final Widget child;
  final Widget Function()? fallbackBuilder;
  final bool inline;

  const SmartHrLiveNewBadge({
    super.key,
    required this.optionKey,
    required this.child,
    this.fallbackBuilder,
    this.inline = false,
  });

  Widget _pill(BuildContext context) => const SmartHrNewTag(compact: true);

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: SmartHrLiveFeatureTags.revision,
      builder: (context, _, __) {
        final serverState = SmartHrLiveFeatureTags.serverVisibility(optionKey);
        if (serverState == true) {
          if (inline) return _pill(context);
          return Stack(
            clipBehavior: Clip.none,
            children: [
              child,
              Positioned(
                top: -5,
                right: -4,
                child: _pill(context),
              ),
            ],
          );
        }
        if (serverState == false) {
          return inline ? const SizedBox.shrink() : child;
        }
        return fallbackBuilder != null ? fallbackBuilder!() : child;
      },
    );
  }
}
