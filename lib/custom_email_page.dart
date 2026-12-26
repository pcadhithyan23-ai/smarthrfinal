import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'smarthr_dialog_utils.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_theme.dart';

class CustomEmailPage extends StatefulWidget {
  final Set<String> initialEmployeeIds;

  const CustomEmailPage({
    super.key,
    this.initialEmployeeIds = const {},
  });

  @override
  State<CustomEmailPage> createState() => _CustomEmailPageState();
}

class _CustomEmailPageState extends State<CustomEmailPage> {
  final db = Supabase.instance.client;
  bool loading = true;
  bool sending = false;
  String? error;

  List<Map<String, dynamic>> employees = const [];
  List<Map<String, dynamic>> branches = const [];
  List<Map<String, dynamic>> departments = const [];
  Map<String, String> emailByUid = const {};

  final Set<String> selectedIds = {};
  final List<String> customEmails = [];

  String search = '';
  String branchFilter = 'all';
  String deptFilter = 'all';

  final subjectCtrl = TextEditingController();
  final messageCtrl = TextEditingController();
  final extraEmailCtrl = TextEditingController();
  final List<PlatformFile> attachments = [];

  @override
  void initState() {
    super.initState();
    selectedIds.addAll(widget.initialEmployeeIds);
    load();
  }

  @override
  void dispose() {
    subjectCtrl.dispose();
    messageCtrl.dispose();
    extraEmailCtrl.dispose();
    super.dispose();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final results = await Future.wait<dynamic>([
        db
            .from('profiles')
            .select('id,full_name,status,role')
            .eq('status', 'active')
            .order('full_name')
            .limit(2000),
        db
            .from('employee_records')
            .select('user_id,employee_code,branch_id,department_id')
            .limit(2000)
            .then<List<dynamic>>((v) => v as List)
            .catchError((_) => const []),
        db
            .from('branches')
            .select('id,name')
            .order('name')
            .then<List<dynamic>>((v) => v as List)
            .catchError((_) => const []),
        db
            .from('departments')
            .select('id,name')
            .order('name')
            .then<List<dynamic>>((v) => v as List)
            .catchError((_) => const []),
        db
            .rpc('hr_list_employee_emails')
            .then<List<dynamic>>((v) => v as List)
            .catchError((_) => const []),
      ]);

      final recByUid = <String, Map<String, dynamic>>{};
      for (final r in List<Map<String, dynamic>>.from(results[1] as List)) {
        final uid = '${r['user_id'] ?? ''}';
        if (uid.isNotEmpty) recByUid[uid] = r;
      }

      final emails = <String, String>{};
      for (final row in List<Map<String, dynamic>>.from(results[4] as List)) {
        final uid = '${row['user_id'] ?? ''}';
        final mail = '${row['email'] ?? ''}'.trim();
        if (uid.isNotEmpty && mail.isNotEmpty) {
          emails[uid] = mail;
        }
      }

      final list = List<Map<String, dynamic>>.from(results[0] as List).map((p) {
        final uid = '${p['id'] ?? ''}';
        return {
          ...p,
          'employee_records': recByUid[uid] ?? const <String, dynamic>{},
        };
      }).toList();

      if (!mounted) return;
      setState(() {
        employees = list;
        branches = List<Map<String, dynamic>>.from(results[2] as List);
        departments = List<Map<String, dynamic>>.from(results[3] as List);
        emailByUid = emails;
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = smartHrErrorMessage(e);
      });
    }
  }

  List<Map<String, dynamic>> get _filteredEmployees {
    final q = search.trim().toLowerCase();
    return employees.where((e) {
      final uid = '${e['id'] ?? ''}';
      final rec = e['employee_records'] is Map
          ? e['employee_records'] as Map
          : const <String, dynamic>{};
      if (branchFilter != 'all' && '${rec['branch_id'] ?? ''}' != branchFilter) {
        return false;
      }
      if (deptFilter != 'all' && '${rec['department_id'] ?? ''}' != deptFilter) {
        return false;
      }
      if (q.isEmpty) return true;
      final name = '${e['full_name'] ?? ''}'.toLowerCase();
      final code = '${rec['employee_code'] ?? ''}'.toLowerCase();
      final mail = (emailByUid[uid] ?? '').toLowerCase();
      return name.contains(q) || code.contains(q) || mail.contains(q);
    }).toList();
  }

  void _addCustomEmails() {
    final parts = extraEmailCtrl.text
        .split(RegExp(r'[,;\s\n]+'))
        .map((s) => s.trim().toLowerCase())
        .where((s) => s.isNotEmpty)
        .toList();
    if (parts.isEmpty) return;

    final invalid = <String>[];
    final validRe = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
    setState(() {
      for (final p in parts) {
        if (!validRe.hasMatch(p)) {
          invalid.add(p);
          continue;
        }
        if (!customEmails.contains(p)) {
          customEmails.add(p);
        }
      }
      extraEmailCtrl.clear();
    });

    if (invalid.isNotEmpty && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Skipped invalid email(s): ${invalid.join(', ')}')),
      );
    }
  }

  Future<void> _pickAttachments() async {
    if (attachments.length >= 5) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Maximum 5 documents allowed per email.')),
      );
      return;
    }
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      withData: true,
    );
    if (result == null || !mounted) return;

    var currentBytes =
        attachments.fold<int>(0, (sum, f) => sum + (f.bytes?.length ?? f.size));
    final added = <PlatformFile>[];
    for (final f in result.files) {
      if (attachments.length + added.length >= 5) break;
      final b = f.bytes;
      if (b == null || b.isEmpty) continue;
      if (currentBytes + b.length > 8 * 1024 * 1024) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Skipped "${f.name}": total attachments exceed 8 MB limit.',
              ),
            ),
          );
        }
        continue;
      }
      currentBytes += b.length;
      added.add(f);
    }
    if (added.isNotEmpty) {
      setState(() => attachments.addAll(added));
    }
  }

  String _mimeForFilename(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.pdf')) return 'application/pdf';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.xlsx')) {
      return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    }
    if (lower.endsWith('.csv')) return 'text/csv';
    if (lower.endsWith('.docx')) {
      return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
    }
    if (lower.endsWith('.txt')) return 'text/plain';
    return 'application/octet-stream';
  }

  Future<void> _sendEmail() async {
    if (sending) return;
    _addCustomEmails();
    final subj = subjectCtrl.text.trim();
    final msg = messageCtrl.text.trim();

    if (selectedIds.isEmpty && customEmails.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select at least one employee or add an email recipient.'),
        ),
      );
      return;
    }
    if (subj.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter an email subject (minimum 2 characters).')),
      );
      return;
    }
    if (msg.length < 3) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a message (minimum 3 characters).')),
      );
      return;
    }
    if (selectedIds.length + customEmails.length > 200) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Maximum 200 total recipients per batch.')),
      );
      return;
    }

    setState(() => sending = true);
    try {
      final encodedAttachments = <Map<String, dynamic>>[
        for (final f in attachments)
          if (f.bytes != null && f.bytes!.isNotEmpty)
            {
              'filename': f.name,
              'contentType': _mimeForFilename(f.name),
              'base64': base64Encode(f.bytes!),
            },
      ];

      final res = await db.functions.invoke(
        'custom-email',
        body: {
          'employee_ids': selectedIds.toList(),
          'custom_recipients': [
            for (final email in customEmails) {'email': email},
          ],
          'subject': subj,
          'message': msg,
          'attachments': encodedAttachments,
        },
      );

      final data = res.data is Map ? Map<String, dynamic>.from(res.data as Map) : {};
      if (res.status >= 400) {
        throw StateError('${data['message'] ?? 'Email send failed (${res.status})'}');
      }

      final sentCount = (data['sent'] as num?)?.toInt() ?? 0;
      final skippedList = List<dynamic>.from(data['skipped'] as List? ?? const []);
      final failedList = List<dynamic>.from(data['failed'] as List? ?? const []);

      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: SmartHrDialogHeader(
            icon: sentCount > 0 ? Icons.mark_email_read_outlined : Icons.warning_amber_rounded,
            accent: sentCount > 0 ? const Color(0xFF16A34A) : const Color(0xFFD97706),
            title: sentCount > 0 ? 'Emails Dispatched' : 'No Emails Delivered',
            subtitle: '${data['message'] ?? ''}',
          ),
          content: SmartHrDialogWidth(
            maxWidth: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Successfully sent: $sentCount email(s)'),
                  if (skippedList.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      'Skipped (${skippedList.length}):',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    for (final s in skippedList.take(10))
                      Text('• ${s['target']}: ${s['reason']}', style: const TextStyle(fontSize: 12.5)),
                  ],
                  if (failedList.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      'Failed (${failedList.length}):',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: Colors.redAccent,
                      ),
                    ),
                    for (final f in failedList.take(10))
                      Text('• ${f['email']}: ${f['reason']}', style: const TextStyle(fontSize: 12.5)),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Done'),
            ),
          ],
        ),
      );
      if (sentCount > 0 && mounted) {
        subjectCtrl.clear();
        messageCtrl.clear();
        setState(() {
          attachments.clear();
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(smartHrErrorMessage(e))),
        );
      }
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  void _applyTemplate(String title, String body) {
    setState(() {
      subjectCtrl.text = title;
      messageCtrl.text = body;
    });
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredEmployees;
    final totalRecipients = selectedIds.length + customEmails.length;
    final totalAttachBytes =
        attachments.fold<int>(0, (s, f) => s + (f.bytes?.length ?? f.size));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Email'),
        actions: [
          IconButton(
            tooltip: 'Reload directory',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: loading || sending ? null : load,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SmartHrSectionHeader(
            title: 'Email',
            subtitle: 'Send official emails to employees or external addresses with documents',
            icon: Icons.mail_outline_rounded,
          ),
          if (loading || sending) const LinearProgressIndicator(),
          if (error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: SmartHrDialogNotice(
                icon: Icons.error_outline_rounded,
                accent: Theme.of(context).colorScheme.error,
                text: error!,
              ),
            ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: SmartHrTheme.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          Icons.people_outline_rounded,
                          size: 18,
                          color: SmartHrTheme.isDark(context)
                              ? SmartHrTheme.darkPrimary
                              : SmartHrTheme.primary,
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          '1. Select Recipients',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                        ),
                      ),
                      SmartHrStatusPill(
                        '${selectedIds.length} selected',
                        color: SmartHrTheme.primary,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SmartHrSearchFilterPanel(
                    search: SmartHrKeyboardField(
                      onChanged: (v) => setState(() => search = v),
                      decoration: const InputDecoration(
                        hintText: 'Search name, Employee ID, or email...',
                        prefixIcon: Icon(Icons.search),
                        isDense: true,
                      ),
                    ),
                    filters: [
                      DropdownButtonFormField<String>(
                        initialValue: branchFilter,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Branch', isDense: true),
                        items: [
                          const DropdownMenuItem(value: 'all', child: Text('All Branches')),
                          for (final b in branches)
                            DropdownMenuItem(
                              value: '${b['id']}',
                              child: Text('${b['name'] ?? ''}', overflow: TextOverflow.ellipsis),
                            ),
                        ],
                        onChanged: (v) => setState(() => branchFilter = v ?? 'all'),
                      ),
                      DropdownButtonFormField<String>(
                        initialValue: deptFilter,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Department', isDense: true),
                        items: [
                          const DropdownMenuItem(value: 'all', child: Text('All Depts')),
                          for (final d in departments)
                            DropdownMenuItem(
                              value: '${d['id']}',
                              child: Text('${d['name'] ?? ''}', overflow: TextOverflow.ellipsis),
                            ),
                        ],
                        onChanged: (v) => setState(() => deptFilter = v ?? 'all'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      OutlinedButton.icon(
                        onPressed: filtered.isEmpty
                            ? null
                            : () => setState(() {
                                  for (final e in filtered) {
                                    selectedIds.add('${e['id']}');
                                  }
                                }),
                        icon: const Icon(Icons.select_all_rounded, size: 17),
                        label: Text('Select Filtered (${filtered.length})'),
                      ),
                      TextButton.icon(
                        onPressed: selectedIds.isEmpty
                            ? null
                            : () => setState(selectedIds.clear),
                        icon: const Icon(Icons.deselect_rounded, size: 17),
                        label: const Text('Clear Selection'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    height: 220,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: SmartHrTheme.subtleSurface(context),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: SmartHrTheme.border(context)),
                    ),
                    child: filtered.isEmpty
                        ? Center(
                            child: Text(
                              'No matching active employees.',
                              style: TextStyle(color: SmartHrTheme.mutedInk(context)),
                            ),
                          )
                        : ListView.separated(
                            itemCount: filtered.length,
                            separatorBuilder: (_, __) => Divider(
                              height: 1,
                              color: SmartHrTheme.border(context).withValues(alpha: 0.6),
                            ),
                            itemBuilder: (_, idx) {
                              final e = filtered[idx];
                              final uid = '${e['id']}';
                              final rec = e['employee_records'] is Map
                                  ? e['employee_records'] as Map
                                  : const <String, dynamic>{};
                              final code = '${rec['employee_code'] ?? ''}';
                              final mail = emailByUid[uid] ?? '';
                              final checked = selectedIds.contains(uid);
                              final fullName = '${e['full_name'] ?? 'Employee'}'.trim();
                              final initial = fullName.isNotEmpty
                                  ? fullName.substring(0, 1).toUpperCase()
                                  : 'E';
                              return CheckboxListTile(
                                dense: true,
                                secondary: CircleAvatar(
                                  radius: 16,
                                  backgroundColor: SmartHrTheme.primary.withValues(alpha: 0.14),
                                  child: Text(
                                    initial,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                      color: SmartHrTheme.isDark(context)
                                          ? SmartHrTheme.darkPrimary
                                          : SmartHrTheme.primary,
                                    ),
                                  ),
                                ),
                                value: checked,
                                onChanged: sending
                                    ? null
                                    : (v) => setState(() {
                                          if (v == true) {
                                            selectedIds.add(uid);
                                          } else {
                                            selectedIds.remove(uid);
                                          }
                                        }),
                                title: Text(
                                  '$fullName${code.isNotEmpty ? ' • $code' : ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w700),
                                ),
                                subtitle: mail.isNotEmpty
                                    ? Text(mail, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12))
                                    : Text(
                                        'Email resolved on send',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: SmartHrTheme.mutedInk(context),
                                        ),
                                      ),
                              );
                            },
                          ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: SmartHrKeyboardField(
                          controller: extraEmailCtrl,
                          readOnly: sending,
                          decoration: const InputDecoration(
                            labelText: 'External email(s)',
                            hintText: 'client@domain.com, person@company.com',
                            prefixIcon: Icon(Icons.alternate_email_rounded),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.tonal(
                        onPressed: sending ? null : _addCustomEmails,
                        child: const Text('Add'),
                      ),
                    ],
                  ),
                  if (customEmails.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final mail in customEmails)
                          Chip(
                            avatar: const Icon(Icons.mail_outline_rounded, size: 15),
                            label: Text(mail),
                            onDeleted: sending
                                ? null
                                : () => setState(() => customEmails.remove(mail)),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0D9488).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.edit_note_rounded,
                          size: 18,
                          color: Color(0xFF0D9488),
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          '2. Compose Message',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                        ),
                      ),
                      SmartHrStatusPill(
                        '$totalRecipients recipient(s)',
                        color: const Color(0xFF0D9488),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ActionChip(
                        avatar: const Icon(Icons.campaign_outlined, size: 16),
                        label: const Text('Policy Notice'),
                        onPressed: () => _applyTemplate(
                          'Important Company Policy Update',
                          'Please find the attached policy circular for your review. Ensure you acknowledge it in SmartHr under My Profile -> Onboarding Status at your earliest convenience.',
                        ),
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.folder_shared_outlined, size: 16),
                        label: const Text('KYC / Doc Reminder'),
                        onPressed: () => _applyTemplate(
                          'Action Required: Update Employee Documents',
                          'Kindly update any pending KYC (PAN/Aadhaar), bank details, and supporting documents in SmartHr -> My Profile before payroll processing.',
                        ),
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.groups_outlined, size: 16),
                        label: const Text('Team Briefing'),
                        onPressed: () => _applyTemplate(
                          'Team Meeting & Schedule Update',
                          'You are invited to our upcoming team review briefing. Please review the attached agenda/document ahead of the session.',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SmartHrKeyboardField(
                    controller: subjectCtrl,
                    readOnly: sending,
                    maxLength: 200,
                    decoration: const InputDecoration(
                      labelText: 'Email Subject *',
                      prefixIcon: Icon(Icons.subject_rounded),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SmartHrKeyboardField(
                    controller: messageCtrl,
                    readOnly: sending,
                    maxLines: 6,
                    maxLength: 20000,
                    decoration: const InputDecoration(
                      labelText: 'Email Message *',
                      alignLabelWithHint: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      OutlinedButton.icon(
                        onPressed: sending ? null : _pickAttachments,
                        icon: const Icon(Icons.attach_file_rounded, size: 18),
                        label: Text('Attach Documents (${attachments.length}/5)'),
                      ),
                      if (attachments.isNotEmpty)
                        Text(
                          '${(totalAttachBytes / (1024 * 1024)).toStringAsFixed(2)} MB / 8.00 MB',
                          style: TextStyle(
                            fontSize: 12,
                            color: SmartHrTheme.mutedInk(context),
                          ),
                        ),
                    ],
                  ),
                  if (attachments.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final f in attachments)
                          Chip(
                            avatar: const Icon(Icons.insert_drive_file_outlined, size: 16),
                            label: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 210),
                              child: Text(
                                '${f.name} (${((f.bytes?.length ?? f.size) / 1024).ceil()} KB)',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            onDeleted: sending
                                ? null
                                : () => setState(() => attachments.remove(f)),
                          ),
                      ],
                    ),
                  ],
                  const Divider(height: 24),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.icon(
                      onPressed: sending ? null : _sendEmail,
                      icon: sending
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.send_rounded),
                      label: Text(
                        sending
                            ? 'Sending ($totalRecipients)...'
                            : 'Send Email ($totalRecipients)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
