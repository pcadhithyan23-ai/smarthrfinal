import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'smarthr_celebration.dart';
import 'smarthr_dialog_utils.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';

class AnnouncementsEventsPage extends StatefulWidget {
  const AnnouncementsEventsPage({super.key, required this.admin});
  final bool admin;

  @override
  State<AnnouncementsEventsPage> createState() =>
      _AnnouncementsEventsPageState();
}

class _AnnouncementsEventsPageState extends State<AnnouncementsEventsPage> {
  final db = Supabase.instance.client;
  List<Map<String, dynamic>> items = [], branches = [], departments = [];
  SmartHrCelebrationConfig decoration = const SmartHrCelebrationConfig();
  bool loading = true, saving = false;
  bool _supportsExpiry = true;
  bool _supportsDecorationTable = true;
  String _statusFilter = 'Active';
  String? error;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  static String _randomUuidV4() {
    final rng = math.Random.secure();
    String hex(int count) =>
        List.generate(count, (_) => rng.nextInt(16).toRadixString(16)).join();
    final variant = (8 + rng.nextInt(4)).toRadixString(16);
    return '${hex(8)}-${hex(4)}-4${hex(3)}-$variant${hex(3)}-${hex(12)}';
  }

  static bool _isExpired(Map<String, dynamic> row) {
    final raw = row['expires_at'];
    if (raw == null) return false;
    final exp = DateTime.tryParse('$raw');
    if (exp == null) return false;
    return !exp.isAfter(DateTime.now().toUtc());
  }

  String dateLabel(dynamic value) {
    final d = DateTime.tryParse('$value')?.toLocal();
    return d == null
        ? ''
        : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  }

  Future<void> refresh() async {
    if (mounted) setState(() => loading = true);
    try {
      List<dynamic> rawRows;
      var supportsExpiry = true;
      try {
        final rows = await db
            .from('company_announcements')
            .select(
              'id,title,message,item_type,event_date,event_time,venue,target_type,created_at,display_days,expires_at',
            )
            .eq('is_published', true)
            .order('created_at', ascending: false)
            .limit(100);
        rawRows = rows as List<dynamic>;
      } on PostgrestException catch (pe) {
        if (pe.message.contains('display_days') ||
            pe.message.contains('expires_at') ||
            pe.code == '42703') {
          supportsExpiry = false;
          final fallback = await db
              .from('company_announcements')
              .select(
                'id,title,message,item_type,event_date,event_time,venue,target_type,created_at',
              )
              .eq('is_published', true)
              .order('created_at', ascending: false)
              .limit(100);
          rawRows = fallback as List<dynamic>;
        } else {
          rethrow;
        }
      }

      SmartHrCelebrationConfig? nextDeco;
      var decoTableOk = true;
      try {
        final decoRow = await db
            .from('app_celebration_settings')
            .select(
              'theme_key,greeting_text,duration_seconds,display_mode,expires_at,activation_id',
            )
            .eq('id', 1)
            .maybeSingle();
        nextDeco = decoRow == null
            ? const SmartHrCelebrationConfig()
            : SmartHrCelebrationConfig.fromMap(
                Map<String, dynamic>.from(decoRow),
              );
      } catch (_) {
        decoTableOk = false;
      }

      if (widget.admin) {
        try {
          final meta = await Future.wait<dynamic>([
            db.from('branches').select('id,name').eq('active', true).order('name'),
            db
                .from('departments')
                .select('id,name')
                .eq('active', true)
                .order('name'),
          ]);
          if (mounted) {
            branches = List<Map<String, dynamic>>.from(meta[0] as List);
            departments = List<Map<String, dynamic>>.from(meta[1] as List);
          }
        } catch (_) {}
      }

      final parsed = List<Map<String, dynamic>>.from(rawRows);
      final visible = widget.admin
          ? parsed
          : parsed.where((r) => !_isExpired(r)).toList();

      if (mounted) {
        setState(() {
          items = visible;
          _supportsExpiry = supportsExpiry;
          _supportsDecorationTable = decoTableOk;
          if (nextDeco != null) decoration = nextDeco;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          error = 'Unable to load announcements. ${smartHrErrorMessage(e)}';
        });
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> createItem() async {
    final title = TextEditingController();
    final message = TextEditingController();
    final venue = TextEditingController();
    final daysCtrl = TextEditingController(text: '7');
    String type = 'announcement';
    String target = 'all';
    String? branchId, departmentId, failure;
    DateTime date = DateTime.now();
    TimeOfDay time = TimeOfDay.now();
    bool publishing = false;

    await showSmartHrGlassDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, change) => AlertDialog(
          title: const SmartHrDialogHeader(
            icon: Icons.campaign_outlined,
            title: 'Create Announcement / Event',
            subtitle: 'Publish updates with automatic expiry duration',
          ),
          content: SmartHrDialogWidth(
            maxWidth: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: type,
                    decoration: const InputDecoration(labelText: 'Type'),
                    items: const [
                      DropdownMenuItem(
                        value: 'announcement',
                        child: Text('Announcement'),
                      ),
                      DropdownMenuItem(value: 'event', child: Text('Event')),
                    ],
                    onChanged: publishing
                        ? null
                        : (v) => change(() => type = v ?? 'announcement'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: title,
                    decoration: const InputDecoration(
                      labelText: 'Title *',
                      hintText: 'Enter a clear title',
                      helperText: 'Minimum 1 character required',
                    ),
                    maxLength: 120,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: message,
                    decoration: const InputDecoration(
                      labelText: 'Message *',
                      helperText: 'Minimum 1 character required',
                    ),
                    maxLines: 4,
                    maxLength: 1000,
                  ),
                  if (type == 'event') ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: const Icon(
                              Icons.calendar_today_outlined,
                              size: 18,
                            ),
                            label: Text(dateLabel(date.toIso8601String())),
                            onPressed: () async {
                              final d = await showDatePicker(
                                context: ctx,
                                initialDate: date,
                                firstDate: DateTime.now()
                                    .subtract(const Duration(days: 1)),
                                lastDate: DateTime(2100),
                              );
                              if (d != null && ctx.mounted) {
                                change(() => date = d);
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.access_time, size: 18),
                            label: Text(time.format(ctx)),
                            onPressed: () async {
                              final t = await showTimePicker(
                                context: ctx,
                                initialTime: time,
                              );
                              if (t != null && ctx.mounted) {
                                change(() => time = t);
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: venue,
                      decoration: const InputDecoration(
                        labelText: 'Venue / meeting link (optional)',
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: daysCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'Show for (days) *',
                      hintText: 'e.g. 7',
                      helperText:
                          'Auto-expires after selected days (1–365 days)',
                      prefixIcon: Icon(Icons.timelapse_rounded),
                    ),
                    onChanged: (_) => change(() {}),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final d in const [1, 3, 7, 14, 30])
                        ChoiceChip(
                          label: Text('$d ${d == 1 ? 'day' : 'days'}'),
                          selected: daysCtrl.text.trim() == '$d',
                          onSelected: publishing
                              ? null
                              : (_) => change(() => daysCtrl.text = '$d'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: target,
                    decoration: const InputDecoration(labelText: 'Send to'),
                    items: const [
                      DropdownMenuItem(
                        value: 'all',
                        child: Text('All active employees'),
                      ),
                      DropdownMenuItem(
                        value: 'branch',
                        child: Text('Selected branch'),
                      ),
                      DropdownMenuItem(
                        value: 'department',
                        child: Text('Selected department'),
                      ),
                    ],
                    onChanged: publishing
                        ? null
                        : (v) => change(() => target = v ?? 'all'),
                  ),
                  if (target == 'branch') ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: branchId,
                      decoration: const InputDecoration(labelText: 'Branch'),
                      items: branches
                          .map(
                            (b) => DropdownMenuItem(
                              value: '${b['id']}',
                              child: Text('${b['name']}'),
                            ),
                          )
                          .toList(),
                      onChanged: publishing
                          ? null
                          : (v) => change(() => branchId = v),
                    ),
                  ],
                  if (target == 'department') ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: departmentId,
                      decoration:
                          const InputDecoration(labelText: 'Department'),
                      items: departments
                          .map(
                            (d) => DropdownMenuItem(
                              value: '${d['id']}',
                              child: Text('${d['name']}'),
                            ),
                          )
                          .toList(),
                      onChanged: publishing
                          ? null
                          : (v) => change(() => departmentId = v),
                    ),
                  ],
                  if (!_supportsExpiry) ...[
                    const SizedBox(height: 12),
                    SmartHrDialogNotice(
                      icon: Icons.info_outline_rounded,
                      accent: Colors.amber.shade800,
                      text:
                          'Run PHASE126 SQL in Supabase to store expiry days in database.',
                    ),
                  ],
                  if (failure != null) ...[
                    const SizedBox(height: 12),
                    SmartHrDialogNotice(
                      icon: Icons.error_outline_rounded,
                      accent: Colors.red.shade700,
                      text: failure!,
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: publishing ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: publishing
                  ? null
                  : () async {
                      if (title.text.trim().isEmpty ||
                          message.text.trim().isEmpty) {
                        change(
                          () => failure = 'Enter both title and message.',
                        );
                        return;
                      }
                      final days = int.tryParse(daysCtrl.text.trim());
                      if (days == null || days < 1 || days > 365) {
                        change(
                          () => failure =
                              'Enter valid display days between 1 and 365.',
                        );
                        return;
                      }
                      if (target == 'branch' && branchId == null) {
                        change(() => failure = 'Select a branch.');
                        return;
                      }
                      if (target == 'department' && departmentId == null) {
                        change(() => failure = 'Select a department.');
                        return;
                      }
                      change(() {
                        publishing = true;
                        failure = null;
                      });
                      try {
                        final payload = <String, dynamic>{
                          'title': title.text.trim(),
                          'message': message.text.trim(),
                          'item_type': type,
                          'event_date': type == 'event'
                              ? date.toIso8601String().substring(0, 10)
                              : null,
                          'event_time': type == 'event'
                              ? '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}:00'
                              : null,
                          'venue': type == 'event' ? venue.text.trim() : null,
                          'target_type': target,
                          'branch_id': target == 'branch' ? branchId : null,
                          'department_id':
                              target == 'department' ? departmentId : null,
                          'is_published': true,
                          if (_supportsExpiry) ...{
                            'display_days': days,
                            'expires_at': DateTime.now()
                                .toUtc()
                                .add(Duration(days: days))
                                .toIso8601String(),
                          },
                        };
                        await db.from('company_announcements').insert(payload);
                        if (ctx.mounted) Navigator.pop(ctx);
                        await refresh();
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Published ($days ${days == 1 ? 'day' : 'days'}). Popup & notifications sent.',
                              ),
                            ),
                          );
                        }
                      } catch (e) {
                        if (ctx.mounted) {
                          change(() {
                            publishing = false;
                            failure =
                                'Could not publish. ${smartHrErrorMessage(e)}';
                          });
                        }
                      }
                    },
              icon: publishing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.send_rounded, size: 18),
              label: Text(publishing ? 'Publishing…' : 'Publish'),
            ),
          ],
        ),
      ),
    );
    smarthrDisposeLater([title, message, venue, daysCtrl]);
  }

  Future<void> openDecorationsDialog() async {
    String selectedTheme = decoration.themeKey;
    String displayMode = decoration.displayMode;
    int? validDays;
    final durationCtrl =
        TextEditingController(text: '${decoration.durationSeconds}');
    final greetingCtrl = TextEditingController(text: decoration.greetingText);
    bool savingDeco = false;
    String? failure;

    if (decoration.expiresAt != null) {
      final diff = decoration.expiresAt!.difference(DateTime.now()).inDays + 1;
      if (diff > 0 && diff <= 365) validDays = diff;
    }

    OverlayEntry? previewOverlay;
    try {
      await showSmartHrGlassDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, change) => PopScope(
            canPop: !savingDeco,
            child: AlertDialog(
          title: const SmartHrDialogHeader(
            icon: Icons.celebration_rounded,
            accent: Color(0xFFD97706),
            title: 'App Celebration Decorations',
            subtitle:
                'Celebrate New Year, Diwali, Christmas & more across the app',
          ),
          content: SmartHrDialogWidth(
            maxWidth: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!_supportsDecorationTable) ...[
                    SmartHrDialogNotice(
                      icon: Icons.warning_amber_rounded,
                      accent: Colors.amber.shade800,
                      text:
                          'Run PHASE126_DECORATIONS_AND_ANNOUNCEMENT_EXPIRY.sql in Supabase SQL Editor first to save decorations for all users.',
                    ),
                    const SizedBox(height: 12),
                  ],
                  const Text(
                    'Celebration Theme',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: SmartHrTheme.ink,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final spec in smartHrCelebrationThemes)
                        ChoiceChip(
                          avatar: Icon(
                            spec.icon,
                            size: 16,
                            color: selectedTheme == spec.key
                                ? Colors.white
                                : spec.accent,
                          ),
                          label: Text(spec.label),
                          selected: selectedTheme == spec.key,
                          selectedColor: spec.accent,
                          labelStyle: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: selectedTheme == spec.key
                                ? Colors.white
                                : SmartHrTheme.ink,
                          ),
                          showCheckmark: false,
                          onSelected: savingDeco
                              ? null
                              : (_) => change(() {
                                    selectedTheme = spec.key;
                                    final nextSpec =
                                        smartHrCelebrationSpecFor(spec.key);
                                    greetingCtrl.text =
                                        nextSpec.defaultGreeting;
                                  }),
                        ),
                    ],
                  ),
                  if (selectedTheme != 'none') ...[
                    const SizedBox(height: 14),
                    TextField(
                      controller: greetingCtrl,
                      maxLength: 60,
                      decoration: const InputDecoration(
                        labelText: 'Greeting badge text (optional)',
                        hintText: 'e.g. Happy New Year!, Merry Christmas!',
                        prefixIcon: Icon(Icons.auto_awesome_outlined),
                      ),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'When should it appear?',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: SmartHrTheme.ink,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ChoiceChip(
                          label: const Text('One-time per user'),
                          selected: displayMode == 'once',
                          onSelected: savingDeco
                              ? null
                              : (_) => change(() => displayMode = 'once'),
                        ),
                        ChoiceChip(
                          label: const Text('Every app open'),
                          selected: displayMode == 'every_open',
                          onSelected: savingDeco
                              ? null
                              : (_) =>
                                  change(() => displayMode = 'every_open'),
                        ),
                        ChoiceChip(
                          label: const Text('Continuous'),
                          selected: displayMode == 'always',
                          onSelected: savingDeco
                              ? null
                              : (_) => change(() => displayMode = 'always'),
                        ),
                      ],
                    ),
                    if (displayMode != 'always') ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: durationCtrl,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        decoration: const InputDecoration(
                          labelText: 'Show duration (seconds) *',
                          hintText: 'e.g. 8',
                          helperText: 'Play decorations for 3–120 seconds',
                          prefixIcon: Icon(Icons.timer_outlined),
                        ),
                        onChanged: (_) => change(() {}),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final sec in const [5, 8, 12, 20, 30])
                            ChoiceChip(
                              label: Text('${sec}s'),
                              selected: durationCtrl.text.trim() == '$sec',
                              onSelected: savingDeco
                                  ? null
                                  : (_) => change(
                                      () => durationCtrl.text = '$sec',
                                    ),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 12),
                    const Text(
                      'Keep active for (auto-expire)',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: SmartHrTheme.ink,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final d in const [1, 3, 7, 14])
                          ChoiceChip(
                            label: Text('$d ${d == 1 ? 'day' : 'days'}'),
                            selected: validDays == d,
                            onSelected: savingDeco
                                ? null
                                : (_) => change(() => validDays = d),
                          ),
                        ChoiceChip(
                          label: const Text('Until turned off'),
                          selected: validDays == null,
                          onSelected: savingDeco
                              ? null
                              : (_) => change(() => validDays = null),
                        ),
                      ],
                    ),
                  ],
                  if (failure != null) ...[
                    const SizedBox(height: 12),
                    SmartHrDialogNotice(
                      icon: Icons.error_outline_rounded,
                      accent: Colors.red.shade700,
                      text: failure!,
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            if (selectedTheme != 'none')
              OutlinedButton.icon(
                onPressed: savingDeco
                    ? null
                    : () {
                        final secs =
                            (int.tryParse(durationCtrl.text.trim()) ?? 8)
                                .clamp(3, 120);
                        final cfg = SmartHrCelebrationConfig(
                          themeKey: selectedTheme,
                          greetingText: greetingCtrl.text.trim(),
                          durationSeconds: math.min(secs, 8),
                          displayMode: 'every_open',
                          activationId: _randomUuidV4(),
                        );
                        previewOverlay?.remove();
                        late OverlayEntry entry;
                        entry = OverlayEntry(
                          builder: (_) => SmartHrCelebrationOverlay(
                            config: cfg,
                            onCompleted: () {
                              if (previewOverlay == entry) {
                                previewOverlay = null;
                              }
                              entry.remove();
                            },
                          ),
                        );
                        previewOverlay = entry;
                        Overlay.of(ctx, rootOverlay: true).insert(entry);
                      },
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: const Text('Preview'),
              ),
            OutlinedButton(
              onPressed: savingDeco ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: savingDeco
                  ? null
                  : () async {
                      final secs = selectedTheme == 'none'
                          ? 8
                          : int.tryParse(durationCtrl.text.trim());
                      if (selectedTheme != 'none' &&
                          displayMode != 'always' &&
                          (secs == null || secs < 3 || secs > 120)) {
                        change(
                          () => failure =
                              'Enter valid seconds between 3 and 120.',
                        );
                        return;
                      }
                      change(() {
                        savingDeco = true;
                        failure = null;
                      });
                      try {
                        final safeSecs = (secs ?? 8).clamp(3, 120);
                        final expIso =
                            selectedTheme != 'none' && validDays != null
                                ? DateTime.now()
                                    .toUtc()
                                    .add(Duration(days: validDays!))
                                    .toIso8601String()
                                : null;
                        final activationId = _randomUuidV4();
                        await db.from('app_celebration_settings').upsert({
                          'id': 1,
                          'theme_key': selectedTheme,
                          'greeting_text': selectedTheme == 'none'
                              ? null
                              : greetingCtrl.text.trim(),
                          'duration_seconds': safeSecs,
                          'display_mode': displayMode,
                          'expires_at': expIso,
                          'activation_id': activationId,
                          'updated_by': db.auth.currentUser?.id,
                          'updated_at': DateTime.now().toUtc().toIso8601String(),
                        });
                        if (ctx.mounted) Navigator.pop(ctx);
                        await refresh();
                        if (mounted) {
                          final spec = smartHrCelebrationSpecFor(selectedTheme);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                selectedTheme == 'none'
                                    ? 'Celebration decorations turned off.'
                                    : '${spec.label} decoration saved ($safeSecs s, $displayMode).',
                              ),
                            ),
                          );
                        }
                      } catch (e) {
                        if (ctx.mounted) {
                          change(() {
                            savingDeco = false;
                            failure =
                                'Could not save decoration. ${smartHrErrorMessage(e)}';
                          });
                        }
                      }
                    },
              icon: savingDeco
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check_rounded, size: 18),
              label: Text(savingDeco ? 'Saving…' : 'Save'),
            ),
          ],
        ),
        ),
      ),
    );
    } finally {
      previewOverlay?.remove();
      previewOverlay = null;
      smarthrDisposeLater([durationCtrl, greetingCtrl]);
    }
  }

  Future<void> deleteItem(Map<String, dynamic> row) async {
    final confirmed = await showSmartHrGlassDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: SmartHrDialogHeader(
          icon: Icons.delete_outline_rounded,
          accent: Colors.red.shade700,
          title: 'Delete Update?',
          subtitle: 'This removes the item from all users immediately',
        ),
        content: SmartHrDialogWidth(
          maxWidth: 420,
          child: SmartHrDialogInfoCard(
            rows: [
              ('Title', '${row['title'] ?? ''}'),
              ('Type', '${row['item_type'] ?? 'announcement'}'.toUpperCase()),
            ],
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.delete_outline_rounded, size: 18),
            label: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => saving = true);
    try {
      await db.from('company_announcements').delete().eq('id', row['id']);
      await refresh();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Announcement / Event removed.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Delete failed: ${smartHrErrorMessage(e)}')),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final decoSpec = smartHrCelebrationSpecFor(decoration.themeKey);
    final visibleItems = widget.admin
        ? items.where((a) {
            final exp = _isExpired(a);
            if (_statusFilter == 'Active') return !exp;
            if (_statusFilter == 'Expired') return exp;
            return true;
          }).toList()
        : items;

    return Scaffold(
      appBar: AppBar(
            title: const Text('Announcements & Events'),
            actions: [
              if (widget.admin)
                IconButton(
                  tooltip: 'Celebration Decorations',
                  onPressed: loading || saving ? null : openDecorationsDialog,
                  icon: Badge(
                    isLabelVisible: decoration.isActive,
                    backgroundColor: const Color(0xFFF59E0B),
                    smallSize: 8,
                    child: const Icon(Icons.celebration_rounded),
                  ),
                ),
              IconButton(
                tooltip: 'Refresh',
                onPressed: loading || saving ? null : refresh,
                icon: const Icon(Icons.refresh_rounded),
              ),
              if (widget.admin)
                IconButton(
                  tooltip: 'Create',
                  onPressed: loading || saving ? null : createItem,
                  icon: const Icon(Icons.add_rounded),
                ),
            ],
          ),
          floatingActionButton: widget.admin
              ? FloatingActionButton.extended(
                  onPressed: loading || saving ? null : createItem,
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Create'),
                )
              : null,
          body: loading
              ? const SmartHrSkeletonLoader.page(rows: 5, withMetrics: false)
              : error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          error!,
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: refresh,
                      child: ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          const SmartHrSectionHeader(
                            title: 'Company Updates',
                            subtitle:
                                'Important announcements, events and festive decorations',
                            icon: Icons.campaign_rounded,
                          ),
                          if (widget.admin) ...[
                            const SizedBox(height: 10),
                            Card(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(20),
                                onTap: openDecorationsDialog,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 12,
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.all(9),
                                        decoration: BoxDecoration(
                                          color: (decoration.isActive
                                                  ? decoSpec.accent
                                                  : SmartHrTheme.primary)
                                              .withValues(alpha: 0.12),
                                          borderRadius:
                                              BorderRadius.circular(12),
                                        ),
                                        child: Icon(
                                          decoration.isActive
                                              ? decoSpec.icon
                                              : Icons.celebration_rounded,
                                          color: decoration.isActive
                                              ? decoSpec.accent
                                              : SmartHrTheme.primary,
                                          size: 20,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              decoration.isActive
                                                  ? 'App Decoration: ${decoSpec.label}'
                                                  : 'App Celebration Decorations',
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                                color: SmartHrTheme.ink,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              decoration.isActive
                                                  ? '${decoration.displayMode == 'always' ? 'Continuous' : '${decoration.durationSeconds}s'} • ${decoration.displayMode == 'once' ? 'One-time per user' : decoration.displayMode == 'every_open' ? 'Every open' : 'Always active'}'
                                                  : 'Add New Year, Diwali, Christmas or Onam effects app-wide',
                                              style: const TextStyle(
                                                fontSize: 12,
                                                color: Color(0xFF64748B),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const Icon(
                                        Icons.chevron_right_rounded,
                                        color: Color(0xFF64748B),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              children: [
                                for (final f in const [
                                  'Active',
                                  'Expired',
                                  'All',
                                ])
                                  ChoiceChip(
                                    label: Text(f),
                                    selected: _statusFilter == f,
                                    onSelected: (_) =>
                                        setState(() => _statusFilter = f),
                                  ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 10),
                          if (visibleItems.isEmpty)
                            const SmartHrEmptyCard(
                              icon: Icons.campaign_outlined,
                              title: 'No announcements or events',
                              subtitle:
                                  'Active company notices and upcoming events appear here.',
                            )
                          else
                            ...visibleItems.map((a) {
                              final event = a['item_type'] == 'event';
                              final dt = a['event_date'];
                              final badgeColor = event
                                  ? const Color(0xFF7C3AED)
                                  : SmartHrTheme.primary;
                              final expired = _isExpired(a);
                              final expDate = dateLabel(a['expires_at']);

                              return Card(
                                child: Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.center,
                                        children: [
                                          Expanded(
                                            child: Wrap(
                                              spacing: 6,
                                              runSpacing: 6,
                                              crossAxisAlignment:
                                                  WrapCrossAlignment.center,
                                              children: [
                                                SmartHrStatusPill(
                                                  event
                                                      ? 'EVENT'
                                                      : 'ANNOUNCEMENT',
                                                  color: badgeColor,
                                                ),
                                                if (expired)
                                                  const SmartHrStatusPill(
                                                    'EXPIRED',
                                                    color: Color(0xFF64748B),
                                                  )
                                                else if (expDate.isNotEmpty)
                                                  SmartHrStatusPill(
                                                    'Until $expDate',
                                                    color: const Color(
                                                      0xFF087F69,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            dateLabel(a['created_at']),
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall,
                                          ),
                                          if (widget.admin)
                                            IconButton(
                                              tooltip: 'Delete',
                                              visualDensity:
                                                  VisualDensity.compact,
                                              onPressed: saving
                                                  ? null
                                                  : () => deleteItem(a),
                                              icon: Icon(
                                                Icons.delete_outline_rounded,
                                                size: 19,
                                                color: Colors.red.shade600,
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      Text(
                                        '${a['title']}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.w800,
                                            ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text('${a['message']}'),
                                      if (event && dt != null) ...[
                                        const Divider(height: 20),
                                        Wrap(
                                          spacing: 16,
                                          runSpacing: 8,
                                          children: [
                                            Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                const Icon(
                                                  Icons.calendar_today_outlined,
                                                  size: 17,
                                                ),
                                                const SizedBox(width: 6),
                                                Text(dateLabel(dt)),
                                              ],
                                            ),
                                            if (a['event_time'] != null)
                                              Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  const Icon(
                                                    Icons.access_time,
                                                    size: 17,
                                                  ),
                                                  const SizedBox(width: 6),
                                                  Text('${a['event_time']}'),
                                                ],
                                              ),
                                            if (a['venue'] != null &&
                                                '${a['venue']}'.isNotEmpty)
                                              Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  const Icon(
                                                    Icons.location_on_outlined,
                                                    size: 17,
                                                  ),
                                                  const SizedBox(width: 6),
                                                  Flexible(
                                                    child: Text('${a['venue']}'),
                                                  ),
                                                ],
                                              ),
                                          ],
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              );
                            }),
                        ],
                      ),
                    ),
    );
  }
}
