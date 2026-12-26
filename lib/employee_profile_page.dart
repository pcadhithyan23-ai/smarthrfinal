import 'dart:math' as math;

import 'policies_onboarding_page.dart';
import 'smarthr_dialog_utils.dart';
import 'attendance_page.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_help_note.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';
import 'smarthr_app_lock.dart';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Employee self-service profile. Sensitive details are read-only until
/// a validated, audited employee-edit RPC is available.
class EmployeeProfilePage extends StatefulWidget {
  const EmployeeProfilePage({super.key});
  @override
  State<EmployeeProfilePage> createState() => _EmployeeProfilePageState();
}

class _EmployeeProfilePageState extends State<EmployeeProfilePage> {
  int profileTab = 0;
  int? monthlyPresentDays;
  int? monthlyApprovedLeaveDays;
  bool summaryLoading = false;
  int? monthlyCompletedDays, monthlyOpenDays;
  int? monthlyWorkMinutes;
  final currentPassword = TextEditingController();
  final newPassword = TextEditingController();
  final confirmPassword = TextEditingController();
  bool changingPassword = false;
  bool showPasswords = false;
  String? passwordMessage;
  bool passwordSuccess = false;

  Future<void> changePassword() async {
    if (changingPassword) return;
    final old = currentPassword.text;
    final next = newPassword.text;
    String? validation;
    if (old.isEmpty) { validation = 'Enter your current password.'; }
    else if (next.length < 8) { validation = 'Use at least 8 characters.'; }
    else if (next != confirmPassword.text) { validation = 'New passwords do not match.'; }
    else if (old == next) { validation = 'Choose a different password.'; }
    if (validation != null) {
      setState(() { passwordMessage = validation; passwordSuccess = false; });
      return;
    }
    final auth = Supabase.instance.client.auth;
    final user = auth.currentUser;
    final email = user?.email;
    if (email == null) {
      setState(() { passwordMessage = 'Password change requires an email account.'; passwordSuccess = false; });
      return;
    }
    setState(() { changingPassword = true; passwordMessage = null; passwordSuccess = false; });
    try {
      final verified = await auth.signInWithPassword(email: email, password: old);
      if (verified.user?.id != user?.id || auth.currentUser?.id != user?.id) {
        throw StateError('Account verification failed');
      }
      await auth.updateUser(UserAttributes(password: next));
      if (!mounted) return;
      currentPassword.clear(); newPassword.clear(); confirmPassword.clear();
      setState(() { passwordMessage = 'Password updated successfully.'; passwordSuccess = true; });
    } on AuthException catch (e) {
      if (mounted) setState(() { passwordMessage = smartHrErrorMessageOr(e, 'Unable to update password. Check your current password and try again.'); });
    } catch (e) {
      if (mounted) setState(() { passwordMessage = smartHrErrorMessageOr(e, 'Unable to update password. Please try again.'); });
    } finally {
      if (mounted) setState(() => changingPassword = false);
    }
  }

  Widget _securityPanel() => _detailsPanel('Change Password', Icons.lock_outline, [
    const Text('Use your current password to confirm your identity.'),
    const SizedBox(height: 12),
    for (final entry in <String, TextEditingController>{'Current password': currentPassword, 'New password': newPassword, 'Confirm new password': confirmPassword}.entries) ...[
      TextField(controller: entry.value, obscureText: !showPasswords, enabled: !changingPassword,
        autocorrect: false, enableSuggestions: false,
        textInputAction: entry.value == confirmPassword ? TextInputAction.done : TextInputAction.next,
        onSubmitted: (_) { if (entry.value == confirmPassword) { changePassword(); } else { FocusScope.of(context).nextFocus(); } },
        decoration: InputDecoration(labelText: entry.key, prefixIcon: const Icon(Icons.lock_outline))),
      const SizedBox(height: 10),
    ],
    CheckboxListTile(contentPadding: EdgeInsets.zero, title: const Text('Show passwords'), value: showPasswords,
      onChanged: changingPassword ? null : (value) => setState(() => showPasswords = value ?? false)),
    if (passwordMessage != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(passwordMessage!,
      style: TextStyle(color: passwordSuccess ? Colors.green.shade700 : Colors.red.shade700))),
    Align(alignment: Alignment.centerRight, child: FilledButton.icon(onPressed: changingPassword ? null : changePassword,
      icon: changingPassword ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.lock_reset),
      label: Text(changingPassword ? 'Updating...' : 'Update Password'))),
    const Divider(height: 28),
    const Text('Account Deletion & Data Removal', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
    const SizedBox(height: 6),
    const Text(
      'Submit an administrator request to deactivate your login and remove personal profile data. Statutory payroll records may be retained as required by law.',
      style: TextStyle(fontSize: 12),
    ),
    const SizedBox(height: 10),
    Align(
      alignment: Alignment.centerRight,
      child: OutlinedButton.icon(
        onPressed: changingPassword ? null : _requestAccountDeletion,
        icon: const Icon(Icons.delete_outline, color: Colors.red),
        label: const Text('Request account deletion', style: TextStyle(color: Colors.red)),
      ),
    ),
  ]);

  Future<void> _requestAccountDeletion() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return;
    if (profile?['role'] == 'super_admin') {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Super Admin accounts cannot be deleted from profile settings.')),
        );
      }
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: SmartHrDialogHeader(
          icon: Icons.delete_forever_outlined,
          accent: Colors.red.shade700,
          title: 'Request Account Deletion?',
          subtitle: 'This notifies your HR administrator',
        ),
        content: SmartHrDialogWidth(
          maxWidth: 420,
          child: SmartHrDialogNotice(
            icon: Icons.warning_amber_rounded,
            accent: Colors.red.shade700,
            text: 'Your HR administrator will be asked to remove SmartHr access and delete personal details. Active payroll or statutory records may be retained as required.',
          ),
        ),
        actions: [
          OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton.icon(
            icon: const Icon(Icons.send_outlined, size: 18),
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            label: const Text('Submit request'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => changingPassword = true);
    try {
      final db = Supabase.instance.client;
      final t = await db.from('helpdesk_tickets').insert({
        'employee_id': user.id,
        'subject': 'Account deletion request',
        'category': 'HR Query',
        'priority': 'High',
      }).select('id').single();
      await db.from('helpdesk_messages').insert({
        'ticket_id': t['id'],
        'body': 'User requested account deletion and personal data removal via My Profile.',
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Account deletion request submitted to your HR administrator.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Unable to submit request: ${smartHrErrorMessage(e)}')),
        );
      }
    } finally {
      if (mounted) setState(() => changingPassword = false);
    }
  }

  Widget _attendanceTile(String title, String value, IconData icon, Color color, double width) => SizedBox(
    width: width, child: Container(padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: SmartHrTheme.surface(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: SmartHrTheme.border(context)),
      ),
      child: Row(children: [Container(padding: const EdgeInsets.all(9), decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: BorderRadius.circular(10)), child: Icon(icon, color: color)),
        const SizedBox(width: 10), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(value, style: TextStyle(color: color, fontSize: 21, fontWeight: FontWeight.w800)),
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: SmartHrTheme.mutedInk(context))),
        ]))]),
    ));

  Widget _attendanceOverview() {
    String count(int? value) => summaryLoading ? '…' : value?.toString() ?? '—';
    final minutes = monthlyWorkMinutes;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [const Expanded(child: Text('Monthly Attendance', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
        TextButton(onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AttendancePage())), child: const Text('View attendance'))]),
      Text('${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')} • Month to date', style: TextStyle(color: SmartHrTheme.mutedInk(context))),
      const SizedBox(height: 10),
      SmartHrResponsiveGrid(
        mobileColumns: 2,
        tabletColumns: 2,
        desktopColumns: 5,
        stretchLastRow: false,
        spacing: 10,
        runSpacing: 10,
        children: [
          _attendanceTile('Days with punch', count(monthlyPresentDays), Icons.calendar_today, const Color(0xFF0867D6), double.infinity),
          _attendanceTile('Completed punch days', count(monthlyCompletedDays), Icons.check_circle_outline, const Color(0xFF00865A), double.infinity),
          _attendanceTile('Open punch days', count(monthlyOpenDays), Icons.pending_outlined, const Color(0xFFD97706), double.infinity),
          _attendanceTile('Approved leave days', count(monthlyApprovedLeaveDays), Icons.event_available, const Color(0xFF7C3AED), double.infinity),
          _attendanceTile('Recorded work time', summaryLoading ? '…' : minutes == null ? '—' : '${minutes ~/ 60}h ${minutes % 60}m', Icons.schedule, const Color(0xFF087F8C), double.infinity),
        ],
      ),
    ]);
  }

  Future<void> loadMonthlySummary(String uid) async {
    if (mounted) setState(() => summaryLoading = true);
    try {
      final now = DateTime.now();
      final first = DateTime(now.year, now.month, 1);
      final next = DateTime(now.year, now.month + 1, 1);
      String date(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      final client = Supabase.instance.client;
      final sessions = await client.from('attendance_sessions')
          .select('clock_in,clock_out').eq('user_id', uid)
          .gte('clock_in', first.toUtc().toIso8601String())
          .lt('clock_in', next.toUtc().toIso8601String());
      final leaves = await client.from('leave_requests')
          .select('start_date,end_date').eq('employee_id', uid)
          .eq('status', 'approved')
          .lte('start_date', date(now)).gte('end_date', date(first));
      final punched = <String>{};
      final openDays = <String>{};
      final completedDays = <String>{};
      int workMinutes = 0;
      for (final row in sessions) {
        final time = DateTime.tryParse(row['clock_in']?.toString() ?? '');
        if (time != null && !time.isAfter(now)) {
          final key = date(time.toLocal());
          punched.add(key);
          final out = DateTime.tryParse(row['clock_out']?.toString() ?? '');
          if (out == null) {
            openDays.add(key);
          } else {
            completedDays.add(key);
            if (out.isAfter(time)) {
              workMinutes += out.difference(time).inMinutes;
            }
          }
        }
      }
      final approvedDays = <String>{};
      for (final row in leaves) {
        final start = DateTime.tryParse(row['start_date']?.toString() ?? '');
        final end = DateTime.tryParse(row['end_date']?.toString() ?? '');
        if (start == null || end == null) continue;
        var day = start.isBefore(first) ? first : start;
        final last = end.isAfter(now) ? now : end;
        while (!day.isAfter(last)) {
          approvedDays.add(date(day));
          day = DateTime(day.year, day.month, day.day + 1);
        }
      }
      if (mounted) {
        final unresolvedOpenDays = openDays.difference(completedDays);
        setState(() {
        monthlyPresentDays = punched.length;
        monthlyOpenDays = unresolvedOpenDays.length;
        monthlyCompletedDays = completedDays.length;
        monthlyWorkMinutes = workMinutes;
        monthlyApprovedLeaveDays = approvedDays.length;
        summaryLoading = false;
      });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
        monthlyPresentDays = null;
        monthlyOpenDays = null; monthlyCompletedDays = null; monthlyWorkMinutes = null;
        monthlyApprovedLeaveDays = null;
        summaryLoading = false;
      });
      }
    }
  }

  bool loading = true;
  String? error;
  Map<String, dynamic>? profile;
  Map<String, dynamic>? record;
  List<Map<String, dynamic>> documents = [];
  bool saving = false;
  String? branchName;
  String? departmentName;
  String? designationName;
  Future<String>? _photoFuture;
  String? _photoFuturePath;

  Future<String?> _lookupName(String table, Object? id) async {
    final key = id?.toString().trim() ?? '';
    if (key.isEmpty) return null;
    try {
      final row = await Supabase.instance.client.from(table)
          .select('name').eq('id', key).maybeSingle();
      final name = row?['name']?.toString().trim();
      return name == null || name.isEmpty ? null : name;
    } catch (_) { return null; }
  }

  bool identitySaving = false;
  Map<String, dynamic> identity = {};
  final aadhaar = TextEditingController();
  final pan = TextEditingController();
  final pf = TextEditingController();
  final esi = TextEditingController();
  final insurance = TextEditingController();
  final phone = TextEditingController();
  final address = TextEditingController();
  DateTime? dob;
  bool profileSubmitted = false;
  int mandatoryPolicyTotal = 0;
  int mandatoryPolicyAcked = 0;
  bool get canSubmitProfile => !profileSubmitted && !saving && !identitySaving;

  bool _hasVal(Object? v) => v != null && v.toString().trim().isNotEmpty;

  ({int done, int total, int pct}) get _onboardingProgress {
    final checks = <bool>[
      '${profile?['status'] ?? ''}' == 'active',
      _hasVal(identity['photo_path']),
      _hasVal(record?['phone']) &&
          _hasVal(record?['address']) &&
          _hasVal(record?['date_of_birth']),
      _hasVal(identity['pan']) || _hasVal(identity['aadhaar']),
      documents.isNotEmpty,
      if (mandatoryPolicyTotal > 0) mandatoryPolicyAcked >= mandatoryPolicyTotal,
    ];
    final done = checks.where((c) => c).length;
    final total = checks.length;
    final pct = total == 0 ? 100 : ((done / total) * 100).round().clamp(0, 100);
    return (done: done, total: total, pct: pct);
  }

  Widget _onboardingRingCard() {
    final p = _onboardingProgress;
    final complete = p.pct == 100;
    final ringColor = complete
        ? const Color(0xFF059669)
        : (SmartHrTheme.isDark(context) ? SmartHrTheme.darkPrimary : SmartHrTheme.primary);
    final role = '${profile?['role'] ?? 'employee'}';
    final canManagePolicies = role == 'super_admin' || role == 'hr';
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () async {
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => PoliciesOnboardingPage(canManage: canManagePolicies),
            ),
          );
          if (mounted) refresh();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              SizedBox(
                width: 48,
                height: 48,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: p.pct / 100),
                  duration: const Duration(milliseconds: 650),
                  curve: Curves.easeOutCubic,
                  builder: (context, progress, _) => CustomPaint(
                    painter: _OnboardingRingPainter(
                      progress: progress,
                      color: ringColor,
                      trackColor: ringColor.withValues(alpha: 0.16),
                    ),
                    child: Center(
                      child: Text(
                        '${p.pct}%',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: ringColor,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Onboarding Status',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: SmartHrTheme.inkColor(context),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      complete
                          ? 'All ${p.total} steps completed'
                          : '${p.done} of ${p.total} steps completed',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: SmartHrTheme.mutedInk(context),
                      ),
                    ),
                  ],
                ),
              ),
              SmartHrStatusPill(
                complete ? 'Complete' : '${p.done}/${p.total}',
                color: ringColor,
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right_rounded,
                color: SmartHrTheme.mutedInk(context),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() { currentPassword.dispose(); newPassword.dispose(); confirmPassword.dispose(); phone.dispose(); address.dispose(); aadhaar.dispose(); pan.dispose(); pf.dispose(); esi.dispose(); insurance.dispose(); super.dispose(); }

  Future<void> saveContact() async {
    if (!canSubmitProfile) return;
    if (phone.text.trim().isEmpty || address.text.trim().isEmpty || dob == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Enter mobile, address and date of birth before submitting')));
      return;
    }
    setState(() => saving = true);
    try {
      await Supabase.instance.client.rpc('employee_submit_my_profile', params: {
        'p_phone': phone.text.trim(), 'p_address': address.text.trim(),
        'p_dob': dob!.toIso8601String().substring(0, 10),
      });
      await refresh();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Profile submitted. Only HR/Admin can make corrections.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Submit failed: ${smartHrErrorMessage(e)}')));
      }
    } finally { if (mounted) setState(() => saving = false); }
  }

  bool locked(String key) => (identity[key]?.toString().trim().isNotEmpty ?? false);

  Future<void> saveIdentity() async {
    if (identitySaving || profileSubmitted) return;
    final values = <String, String>{
      'p_aadhaar': aadhaar.text.trim(), 'p_pan': pan.text.trim().toUpperCase(),
      'p_pf_number': pf.text.trim(), 'p_esi_number': esi.text.trim(),
      'p_insurance_number': insurance.text.trim(),
    };
    // Submit only fields that have not already been locked. Re-sending an
    // existing value causes the server's one-time-write RPC to reject the batch.
    final fieldKeys = <String, String>{
      'p_aadhaar': 'aadhaar', 'p_pan': 'pan',
      'p_pf_number': 'pf_number', 'p_esi_number': 'esi_number',
      'p_insurance_number': 'insurance_number',
    };
    values.removeWhere((key, value) => locked(fieldKeys[key]!));
    if (values.values.every((v) => v.isEmpty)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('No new details to submit. Submitted fields are locked.')));
      }
      return;
    }
    if ((values['p_aadhaar']?.isNotEmpty ?? false) && !RegExp(r'^\d{12}$').hasMatch(values['p_aadhaar']!)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Aadhaar must contain 12 digits'))); return;
    }
    if ((values['p_pan']?.isNotEmpty ?? false) && !RegExp(r'^[A-Z]{5}[0-9]{4}[A-Z]$').hasMatch(values['p_pan']!)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a valid PAN number'))); return;
    }
    // Confirm one-time identity submission before invoking the existing RPC.
    final submitted = values.entries.where((e) => e.value.isNotEmpty).toList();
    final labels = <String, String>{
      'p_aadhaar': 'Aadhaar', 'p_pan': 'PAN',
      'p_pf_number': 'PF / UAN', 'p_esi_number': 'ESI',
      'p_insurance_number': 'Insurance',
    };
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        bool verified = false;
        return StatefulBuilder(builder: (context, setDialogState) => AlertDialog(
          title: const Row(children: [
            Icon(Icons.verified_user_outlined), SizedBox(width: 10),
            Expanded(child: Text('Review identity & benefits')),
          ]),
          content: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('These details can only be submitted once. '
                  'After submission, contact HR to request corrections.'),
              const SizedBox(height: 12),
              ...submitted.map((e) {
                final value = e.value;
                final masked = (e.key == 'p_aadhaar' || e.key == 'p_pan') && value.length > 4
                    ? '${'*' * (value.length - 4)}${value.substring(value.length - 4)}'
                    : value;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text('${labels[e.key]}: $masked'),
                );
              }),
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: verified,
                onChanged: (value) => setDialogState(() => verified = value ?? false),
                title: const Text('I verified these details and understand they will be locked.'),
              ),
            ],
          )),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Review again'),
            ),
            FilledButton.icon(
              onPressed: verified ? () => Navigator.pop(dialogContext, true) : null,
              icon: const Icon(Icons.lock_outline),
              label: const Text('Submit & lock'),
            ),
          ],
        ));
      },
    );
    if (confirmed != true || !mounted) return;
    setState(() => identitySaving = true);
    try {
      await Supabase.instance.client.rpc('employee_submit_my_identity', params: {
        for (final e in values.entries) if (e.value.isNotEmpty) e.key: e.value,
      });
      await refresh();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Details submitted and locked. Contact HR for corrections.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Submit failed: ${smartHrErrorMessage(e)}')));
    } finally { if (mounted) setState(() => identitySaving = false); }
  }

  Future<void> uploadProfilePhoto() async {
    if (locked('photo_path') || identitySaving) return;
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null) return;
    String? uploaded;
    setState(() => identitySaving = true);
    try {
      final selection = await FilePicker.platform.pickFiles(type: FileType.custom,
        allowedExtensions: ['jpg','jpeg','png'], withData: true);
      if (selection == null || selection.files.isEmpty) return;
      final file = selection.files.single;
      final ext = file.extension?.toLowerCase();
      if (file.bytes == null || file.bytes!.isEmpty || file.bytes!.length > 2097152 ||
          !['jpg','jpeg','png'].contains(ext)) {
        throw Exception('Select JPG/PNG up to 2 MB');
      }
      final path = '$uid/profile/${DateTime.now().microsecondsSinceEpoch}_profile.$ext';
      final api = Supabase.instance.client;
      await api.storage.from('employee-private-documents').uploadBinary(path, file.bytes!,
        fileOptions: FileOptions(contentType: ext == 'png' ? 'image/png' : 'image/jpeg', upsert: false));
      uploaded = path; // Only clean up after Storage confirms the upload.
      try {
        await api.rpc('employee_submit_my_identity', params: {'p_photo_path': path});
      } on PostgrestException catch (e) {
        throw Exception('Photo stored, but profile update was rejected: ${e.message}. ' 
          'Check employee_submit_my_identity permissions and photo_path rules.');
      }
      uploaded = null;
      await refresh();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Profile photo saved successfully')));
    } catch (e) {
      if (uploaded != null) {
        try { await Supabase.instance.client.storage.from('employee-private-documents').remove([uploaded]); } catch (_) {}
      }
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Photo upload failed: ${smartHrErrorMessage(e)}')));
    } finally { if (mounted) setState(() => identitySaving = false); }
  }

  Future<String> _signedPhotoUrl(String path) {
    if (_photoFuture == null || _photoFuturePath != path) {
      _photoFuturePath = path;
      _photoFuture = Supabase.instance.client.storage
          .from('employee-private-documents').createSignedUrl(path, 600);
    }
    return _photoFuture!;
  }

  Widget profilePhoto({double size = 96}) {
    final path = identity['photo_path']?.toString().trim() ?? '';
    if (path.isEmpty) {
      return Icon(Icons.person_rounded, size: size * .62, color: SmartHrTheme.primary);
    }
    return FutureBuilder<String>(
      key: ValueKey(path),
      future: _signedPhotoUrl(path),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Tooltip(message: 'Photo unavailable: ${snapshot.error}',
            child: Icon(Icons.broken_image_outlined, size: size * .55,
              color: Colors.redAccent));
        }
        if (!snapshot.hasData) {
          return SizedBox(width: 24, height: 24,
            child: CircularProgressIndicator(strokeWidth: 2));
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(size / 2),
          child: Image.network(snapshot.data!, width: size, height: size,
            fit: BoxFit.cover,
            errorBuilder: (context, error, stackTrace) => Tooltip(
              message: 'Unable to display photo. Please try again.',
              child: Icon(Icons.broken_image_outlined, size: size * .55,
                color: Colors.redAccent)),
          ),
        );
      },
    );
  }

  Widget identityInput(String title, String key, TextEditingController controller, {int? maxLength}) {
    final isLocked = locked(key);
    return Padding(padding: const EdgeInsets.only(bottom: 12), child: SmartHrKeyboardField(
      controller: controller, readOnly: isLocked || identitySaving || profileSubmitted, maxLength: maxLength,
      decoration: InputDecoration(labelText: title,
        helperText: isLocked || profileSubmitted ? 'Locked · contact HR to change' : 'First submission only · cannot edit later',
        suffixIcon: Icon(isLocked || profileSubmitted ? Icons.lock_outline : Icons.edit_outlined)),
    ));
  }

  Future<void> uploadDocument() async {
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null) return;
    try {
      final selection = await FilePicker.platform.pickFiles(type: FileType.custom,
        allowedExtensions: ['pdf','png','jpg','jpeg'], withData: true);
      if (selection == null || selection.files.isEmpty) return;
      final file = selection.files.single;
      final bytes = file.bytes;
      final ext = file.extension?.toLowerCase();
      if (bytes == null || bytes.isEmpty || bytes.length > 5242880 || !['pdf','png','jpg','jpeg'].contains(ext)) {
        throw Exception('Select a PDF/JPG/PNG file up to 5 MB');
      }
      final mime = ext == 'pdf' ? 'application/pdf' : ext == 'png' ? 'image/png' : 'image/jpeg';
      final path = '$uid/${DateTime.now().microsecondsSinceEpoch}.$ext';
      final api = Supabase.instance.client;
      await api.storage.from('employee-private-documents').uploadBinary(path, bytes,
        fileOptions: FileOptions(contentType: mime, upsert: false));
      try {
        await api.rpc('employee_register_my_document', params: {
          'p_storage_path': path, 'p_file_name': file.name,
          'p_mime_type': mime, 'p_file_size': bytes.length,
        });
      } catch (_) {
        await api.storage.from('employee-private-documents').remove([path]);
        rethrow;
      }
      await refresh();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Document uploaded')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Upload failed: ${smartHrErrorMessage(e)}')));
    }
  }

  Future<void> viewDocument(String path) async {
    try {
      final url = await Supabase.instance.client.storage.from('employee-private-documents').createSignedUrl(path, 60);
      final uri = Uri.tryParse(url);
      if (uri == null || !uri.isScheme('https') ||
          !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        throw Exception('Unable to open document');
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Open failed: ${smartHrErrorMessage(e)}')));
    }
  }

  @override
  void initState() { super.initState(); refresh(); }

  Future<void> refresh() async {
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null) { if (mounted) setState(() { error = 'Please sign in'; loading = false; }); return; }
    setState(() { loading = true; error = null; });
    loadMonthlySummary(uid);
    try {
      final client = Supabase.instance.client;
      final results = await Future.wait<dynamic>([
        client.from('profiles').select('*').eq('id', uid).maybeSingle(),
        client.from('employee_records').select('*').eq('user_id', uid).maybeSingle(),
        client.from('employee_document_uploads').select('file_name,storage_path,uploaded_at').eq('user_id',uid).order('uploaded_at', ascending:false),
        client.from('employee_self_service_details').select('*').eq('user_id',uid).maybeSingle(),
        client.from('company_policies').select('id').eq('is_published', true).eq('is_mandatory', true).then<List<dynamic>>((v) => v).catchError((_) => const []),
        client.from('company_policy_acknowledgements').select('policy_id').eq('user_id', uid).then<List<dynamic>>((v) => v).catchError((_) => const []),
      ]);
      final employee = results[1] as Map<String, dynamic>?;
      final mandatoryIds = List<Map<String, dynamic>>.from(results[4] as List)
          .map((e) => '${e['id'] ?? ''}')
          .where((id) => id.isNotEmpty)
          .toSet();
      final ackedIds = List<Map<String, dynamic>>.from(results[5] as List)
          .map((e) => '${e['policy_id'] ?? ''}')
          .toSet();
      final ackedMandatoryCount = mandatoryIds.where(ackedIds.contains).length;
      final names = await Future.wait([
        _lookupName('branches', employee?['branch_id']),
        _lookupName('departments', employee?['department_id']),
        _lookupName('designations', employee?['designation_id']),
      ]);
      if (!mounted) return;
      _photoFuture = null;
      _photoFuturePath = null;
      setState(() {
        branchName = names[0];
        departmentName = names[1];
        designationName = names[2];
        profile = results[0] as Map<String, dynamic>?;
        record = results[1] as Map<String, dynamic>?;
        documents = List<Map<String,dynamic>>.from(results[2] as List);
        identity = (results[3] as Map<String,dynamic>?) ?? {};
        mandatoryPolicyTotal = mandatoryIds.length;
        mandatoryPolicyAcked = ackedMandatoryCount;
        profileSubmitted = identity['profile_submitted_at'] != null;
        dob = DateTime.tryParse(record?['date_of_birth']?.toString() ?? '');
        aadhaar.text = (identity['aadhaar'] ?? '').toString();
        pan.text = (identity['pan'] ?? '').toString();
        pf.text = (identity['pf_number'] ?? '').toString();
        esi.text = (identity['esi_number'] ?? '').toString();
        insurance.text = (identity['insurance_number'] ?? '').toString();
        loading = false;
        phone.text = (record?['phone'] ?? '').toString();
        address.text = (record?['address'] ?? '').toString();
      });
    } catch (e) {
      if (mounted) setState(() { error = 'Profile unavailable: ${smartHrErrorMessage(e)}'; loading = false; });
    }
  }

  String display(Object? value) {
    final v = value?.toString().trim() ?? '';
    return v.isEmpty ? 'Not provided' : v;
  }

  Widget infoCard(IconData icon, Color accent, String title, Object? value) {
    final isDark = SmartHrTheme.isDark(context);
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: SmartHrTheme.surface(context),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: SmartHrTheme.border(context)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.04),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(padding: const EdgeInsets.all(9), decoration: BoxDecoration(
          color: accent.withValues(alpha: .12), borderRadius: BorderRadius.circular(12)),
          child: Icon(icon, color: accent, size: 21)),
        const SizedBox(height: 10),
        Text(title, style: TextStyle(fontSize: 12, color: SmartHrTheme.mutedInk(context))),
        const SizedBox(height: 4),
        Text(display(value), maxLines: 2, overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: SmartHrTheme.inkColor(context))),
      ]),
    );
  }

  Widget sectionTitle(String title, IconData icon) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 18, 2, 10),
    child: Row(children: [
      Icon(icon, color: SmartHrTheme.isDark(context) ? SmartHrTheme.darkPrimary : SmartHrTheme.primary, size: 21),
      const SizedBox(width: 9),
      Expanded(
        child: Text(
          title,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: SmartHrTheme.inkColor(context),
          ),
        ),
      ),
    ]),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('My Profile'), actions: [
      IconButton(onPressed: loading ? null : refresh,
        icon: const Icon(Icons.refresh_rounded), tooltip: 'Refresh'),
    ]),
    body: loading ? const SmartHrSkeletonLoader.page(rows: 5, withMetrics: false)
      : error != null ? Center(child: Padding(padding: const EdgeInsets.all(16), child: Text(error!)))
      : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
        SmartHrReveal(
          travel: 14,
          child: Container(
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [Color(0xFF062554), Color(0xFF084FA8), Color(0xFF0E7AD6)],
                begin: Alignment.topLeft, end: Alignment.bottomRight),
              borderRadius: BorderRadius.circular(24),
              boxShadow: const [BoxShadow(color: Color(0x260C55AE), blurRadius: 24, offset: Offset(0, 10))],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Stack(
                children: [
                  const Positioned(
                    right: -10,
                    top: -12,
                    child: IgnorePointer(
                      child: SmartHrBlendedHeroArt(
                        size: 165,
                        opacity: 0.68,
                        floatAmplitude: 3,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      LayoutBuilder(builder: (context, bounds) {
                        final avatar = Container(
                          width: 84,
                          height: 84,
                          decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.white),
                          child: Center(child: profilePhoto(size: 80)),
                        );
                        final identity = Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              display(profile?['full_name']),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(spacing: 8, runSpacing: 6, children: [
                              _heroPill(display(record?['employee_code'])),
                              _heroPill(display(profile?['status']).toUpperCase()),
                            ]),
                            const SizedBox(height: 8),
                            Text(
                              '${display(profile?['role'])} • ${departmentName ?? 'Not assigned'}',
                              style: const TextStyle(color: Colors.white, fontSize: 13.5),
                            ),
                          ],
                        );
                        final showEditAction = !profileSubmitted;
                        final editProfileButton = OutlinedButton.icon(
                          onPressed: () => setState(() => profileTab = 1),
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          label: const Text('Edit Profile'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            backgroundColor: Colors.white.withValues(alpha: .14),
                            side: const BorderSide(color: Colors.white70),
                          ),
                        );
                        if (bounds.maxWidth >= 680) {
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              avatar,
                              const SizedBox(width: 16),
                              Expanded(child: identity),
                              if (showEditAction) ...[
                                const SizedBox(width: 12),
                                editProfileButton,
                              ],
                            ],
                          );
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                avatar,
                                const SizedBox(width: 14),
                                Expanded(child: identity),
                              ],
                            ),
                            if (showEditAction) ...[
                              const SizedBox(height: 14),
                              editProfileButton,
                            ],
                          ],
                        );
                      }),
                      const Divider(color: Colors.white30, height: 22),
                      SmartHrResponsiveGrid(
                        mobileColumns: 2,
                        tabletColumns: 2,
                        desktopColumns: 4,
                        spacing: 14,
                        runSpacing: 14,
                        children: [
                          _heroFact(Icons.work_outline, 'Department', departmentName),
                          _heroFact(Icons.badge_outlined, 'Designation', designationName),
                          _heroFact(Icons.apartment_outlined, 'Branch', branchName),
                          _heroFact(Icons.event_outlined, 'Joining Date', record?['joining_date']),
                        ],
                      ),
                    ]),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
          _profileTab('Profile Overview', Icons.person_outline, 0),
          _profileTab('Personal Details', Icons.badge_outlined, 1),
          _profileTab('Employment', Icons.work_outline, 2),
          _profileTab('Documents', Icons.description_outlined, 3),
          _profileTab('Bank & Statutory', Icons.account_balance_outlined, 4),
          _profileTab('Security & Theme', Icons.lock_outline, 5),
        ])),
        const SizedBox(height: 12),
        if (profileTab == 5) ...[
          const SmartHrSecurityAppearanceCard(),
          const SizedBox(height: 12),
          _securityPanel(),
        ],
        if (profileTab == 0) ...[
          _onboardingRingCard(),
          const SizedBox(height: 12),
          _attendanceOverview(),
          const SizedBox(height: 12),
          LayoutBuilder(builder: (context, constraints) => Wrap(
            spacing: 14, runSpacing: 14,
            children: [
              _summaryCard('Basic Information', Icons.person, [
                _detail('Full Name', profile?['full_name']),
                _detail('Employee Code', record?['employee_code']),
                _detail('Role', profile?['role']),
                _detail('Account Status', profile?['status']),
              ], constraints.maxWidth),
              _summaryCard('Work Details', Icons.work_outline, [
                _detail('Department', departmentName),
                _detail('Designation', designationName),
                _detail('Branch', branchName),
                _detail('Reporting Manager', record?['reporting_manager_name']),
              ], constraints.maxWidth),
              _summaryCard('Contact Information', Icons.phone_outlined, [
                _detail('Mobile', record?['phone']),
                _detail('Email', Supabase.instance.client.auth.currentUser?.email ?? profile?['email']),
                _detail('Address', record?['address']),
              ], constraints.maxWidth),
              _summaryCard('Key Dates', Icons.event_outlined, [
                _detail('Joining Date', record?['joining_date']),
                _detail('Date of Birth', record?['date_of_birth']),
                _detail('Probation End', record?['probation_end_date']),
                _detail('Confirmation', record?['confirmation_date']),
                _detail('Exit Date', record?['exit_date']),
              ], constraints.maxWidth),
            ],
          )),

        ],
        if (profileTab == 2) ...[
          _detailsPanel('Employment Details', Icons.work_outline, [
            _detail('Employee Code', record?['employee_code']),
            _detail('Department', departmentName),
            _detail('Designation', designationName),
            _detail('Branch', branchName),
            _detail('Joining Date', record?['joining_date']),
          ]),
        ],
        if (profileTab == 1 && profileSubmitted) ...[
          _detailsPanel('Personal & Contact Details', Icons.person_outline, [
            _detail('Phone', record?['phone']),
            _detail('Address', record?['address']),
            _detail('Date of birth', record?['date_of_birth']),
          ]),
        ],
        if (profileTab == 4 && profileSubmitted) ...[
          _detailsPanel('Identity & Benefits', Icons.verified_user_outlined, [
            _detail('PAN', _masked(identity['pan'], 4)),
            _detail('Aadhaar', _masked(identity['aadhaar'], 4)),
            _detail('PF / UAN', identity['pf_number']),
            _detail('ESI', identity['esi_number']),
            _detail('Insurance', identity['insurance_number']),
            const SmartHrHelpNote('To correct submitted details, contact HR or your administrator.'),
          ]),
        ],
        if (!profileSubmitted && profileTab == 1) ...[
        sectionTitle('My contact details & DOB', Icons.edit_note_rounded),
        Card(child: Padding(padding: const EdgeInsets.all(18), child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SmartHrKeyboardField(controller: phone, readOnly: profileSubmitted, maxLength: 25,
              decoration: const InputDecoration(labelText: 'Phone number', prefixIcon: Icon(Icons.phone_outlined))),
            const SizedBox(height: 8),
            SmartHrKeyboardField(controller: address, readOnly: profileSubmitted, maxLength: 500, maxLines: 2,
              decoration: const InputDecoration(labelText: 'Address', prefixIcon: Icon(Icons.location_on_outlined))),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: profileSubmitted ? null : () async {
                final now = DateTime.now();
                final picked = await showDatePicker(context: context,
                  initialDate: dob ?? DateTime(now.year - 25, 1, 1),
                  firstDate: DateTime(1900), lastDate: now);
                if (picked != null && mounted) setState(() => dob = picked);
              },
              icon: const Icon(Icons.cake_outlined),
              label: Text(dob == null ? 'Select date of birth' :
                'DOB: ${dob!.toIso8601String().substring(0, 10)}'),
            ),
            if (profileSubmitted) const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('Profile submitted and locked. HR/Admin can update your details.')),
            const SizedBox(height: 12),
            FilledButton.icon(onPressed: canSubmitProfile ? () async {
              if (phone.text.trim().isEmpty || address.text.trim().isEmpty || dob == null) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                  content: Text('Enter phone, address and DOB before final submission')));
                return;
              }
              final confirmed = await showDialog<bool>(
                context: context,
                builder: (dialogContext) {
                  bool verified = false;
                  return StatefulBuilder(builder: (context, setDialogState) => AlertDialog(
                    title: const SmartHrDialogHeader(
                      icon: Icons.lock_person_outlined,
                      title: 'Review & Lock Profile',
                      subtitle: 'Final verification before locking your profile',
                    ),
                    content: SmartHrDialogWidth(
                      maxWidth: 440,
                      child: SingleChildScrollView(child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SmartHrDialogInfoCard(
                            rows: [
                              ('Phone', phone.text.trim()),
                              ('Date of Birth', dob!.toIso8601String().substring(0, 10)),
                              ('Address', address.text.trim()),
                            ],
                          ),
                          const SizedBox(height: 12),
                          const SmartHrDialogNotice(
                            text: 'After submission, only authorized HR / Admin can modify your profile details.',
                          ),
                          const SizedBox(height: 10),
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            value: verified,
                            onChanged: (value) => setDialogState(() => verified = value ?? false),
                            title: const Text('I have verified my details and understand that my profile will be locked.',
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                          ),
                        ],
                      )),
                    ),
                    actions: [
                      OutlinedButton(onPressed: () => Navigator.pop(dialogContext, false),
                        child: const Text('Review again')),
                      FilledButton.icon(
                        onPressed: verified ? () => Navigator.pop(dialogContext, true) : null,
                        icon: const Icon(Icons.lock_outline, size: 18),
                        label: const Text('Submit & lock'),
                      ),
                    ],
                  ));
                },
              );
              if (confirmed == true && mounted) await saveContact();
            } : null,
              icon: const Icon(Icons.lock_outline),
              label: Text(profileSubmitted ? 'Submitted · locked' : 'Final submit & lock profile')),
          ]))),
        ],
        if (!profileSubmitted && profileTab == 4) ...[
        sectionTitle('Identity & benefits', Icons.verified_user_outlined),
        Card(child: Padding(padding: const EdgeInsets.all(18), child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Enter each detail once. After submission, only authorized HR can correct it.',
              style: TextStyle(color: SmartHrTheme.mutedInk(context))),
            const SizedBox(height: 16),
            identityInput('Aadhaar number', 'aadhaar', aadhaar, maxLength: 12),
            identityInput('PAN number', 'pan', pan, maxLength: 10),
            identityInput('PF / UAN number', 'pf_number', pf),
            identityInput('ESI number', 'esi_number', esi),
            identityInput('Insurance number', 'insurance_number', insurance),
            FilledButton.icon(onPressed: identitySaving || profileSubmitted ? null : saveIdentity,
              icon: const Icon(Icons.lock_outline), label: const Text('Submit and lock details')),
          ]))),
        ],
        if (profileTab == 1) ...[
        sectionTitle('Profile photo', Icons.account_circle_outlined),
        Card(child: Padding(padding: const EdgeInsets.all(18), child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(child: profilePhoto(size: 96)),
            const SizedBox(height: 8),
            Text(locked('photo_path') ? 'Photo saved · visible above. Contact HR to change it.' : 'Upload your photo once (JPG/PNG, max 2 MB). Saved photos appear above.'),
            const SizedBox(height: 10),
            OutlinedButton.icon(onPressed: locked('photo_path') || identitySaving ? null : uploadProfilePhoto,
              icon: Icon(locked('photo_path') ? Icons.lock_outline : Icons.add_a_photo_outlined),
              label: Text(locked('photo_path') ? 'Photo locked' : 'Upload profile photo')),
          ]))),
        ],
        if (profileTab == 3) ...[
        sectionTitle('My private documents', Icons.folder_copy_outlined),
        Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('PDF, JPG or PNG · Up to 5 MB', style: TextStyle(color: SmartHrTheme.mutedInk(context))),
            const SizedBox(height: 12),
            OutlinedButton.icon(onPressed: uploadDocument, icon: const Icon(Icons.upload_file_rounded),
              label: const Text('Upload document')),
            const SizedBox(height: 12),
            if (documents.isEmpty)
              const SmartHrEmptyCard(
                icon: Icons.folder_open_outlined,
                title: 'No documents uploaded yet',
                subtitle: 'Upload your ID proof, resume, or onboarding certificates (max 5 MB).',
              ),
            for (final doc in documents) ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: SmartHrTheme.subtleSurface(context),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.description_outlined),
              ),
              title: Text((doc['file_name'] ?? 'Document').toString(), style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text((doc['uploaded_at'] ?? '').toString().split('T').first),
              trailing: IconButton(icon: const Icon(Icons.open_in_new),
                onPressed: () => viewDocument(doc['storage_path'].toString())),
            ),
          ]))),
        ],
        if (profileTab == 4) Padding(padding: const EdgeInsets.all(14), child: Text(
          'Bank and statutory details are managed by authorized HR staff.',
          style: TextStyle(fontSize: 12, color: SmartHrTheme.mutedInk(context)))),
      ]),
  );

  Widget _heroPill(String value) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
    decoration: BoxDecoration(color: const Color(0xFFD9EAFF), borderRadius: BorderRadius.circular(20)),
    child: Text(value, style: const TextStyle(color: Color(0xFF07347E), fontWeight: FontWeight.w800)),
  );

  Widget _heroFact(IconData icon, String label, Object? value) => Row(children: [
      Icon(icon, color: Colors.white, size: 24), const SizedBox(width: 10),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(color: Color(0xFFD6E7FF), fontSize: 12)),
        const SizedBox(height: 3),
        Text(display(value), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
      ])),
    ]);

  Widget _profileTab(String label, IconData icon, int tab) {
    final isDark = SmartHrTheme.isDark(context);
    final activeColor = isDark ? SmartHrTheme.darkPrimary : const Color(0xFF0867F5);
    final idleFg = isDark ? SmartHrTheme.darkInk : const Color(0xFF07347E);
    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: ChoiceChip(
        selected: profileTab == tab,
        onSelected: (_) => setState(() => profileTab = tab),
        avatar: Icon(icon, size: 19, color: profileTab == tab ? Colors.white : idleFg),
        label: Text(label),
        selectedColor: activeColor,
        backgroundColor: SmartHrTheme.surface(context),
        labelStyle: TextStyle(
          color: profileTab == tab ? Colors.white : idleFg,
          fontWeight: FontWeight.w700,
        ),
        showCheckmark: false,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        side: BorderSide(
          color: profileTab == tab ? activeColor : SmartHrTheme.border(context),
        ),
      ),
    );
  }

  Widget _summaryCard(String title, IconData icon, List<Widget> rows, double maxWidth) {
    final isDark = SmartHrTheme.isDark(context);
    return SizedBox(
      width: maxWidth >= 1100 ? (maxWidth - 42) / 4 : maxWidth >= 640 ? (maxWidth - 14) / 2 : maxWidth,
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: SmartHrTheme.surface(context),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: SmartHrTheme.border(context)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.05),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, color: isDark ? SmartHrTheme.darkPrimary : const Color(0xFF0867F5)),
            const SizedBox(width: 10),
            Expanded(child: Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800,
              color: SmartHrTheme.inkColor(context)))),
          ]),
          const Divider(height: 24),
          ...rows,
        ]),
      ),
    );
  }

  String _masked(Object? value, int tail) {
    final v = value?.toString().trim() ?? '';
    if (v.isEmpty) return 'Not provided';
    if (v.length <= tail) return '••••';
    return '${'•' * (v.length - tail)}${v.substring(v.length - tail)}';
  }

  Widget _detail(String label, Object? value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(flex: 2, child: Text(label,
        style: TextStyle(color: SmartHrTheme.mutedInk(context), fontSize: 13))),
      Expanded(flex: 3, child: SelectableText(display(value),
        style: TextStyle(fontWeight: FontWeight.w600,
          color: SmartHrTheme.inkColor(context), fontSize: 13))),
    ]),
  );

  Widget _detailsPanel(String title, IconData icon, List<Widget> rows) {
    final isDark = SmartHrTheme.isDark(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: SmartHrTheme.surface(context),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: SmartHrTheme.border(context)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.05),
            blurRadius: 16,
          ),
        ],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, color: isDark ? SmartHrTheme.darkPrimary : SmartHrTheme.primary),
          const SizedBox(width: 9),
          Expanded(child: Text(title,
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: SmartHrTheme.inkColor(context)))),
        ]),
        const Divider(height: 24),
        ...rows,
      ]),
    );
  }

}

class _OnboardingRingPainter extends CustomPainter {
  final double progress;
  final Color color;
  final Color trackColor;

  const _OnboardingRingPainter({
    required this.progress,
    required this.color,
    required this.trackColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - 5) / 2;
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.8;
    final arcPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.8
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, radius, trackPaint);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      math.pi * 2 * progress.clamp(0.0, 1.0),
      false,
      arcPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _OnboardingRingPainter old) =>
      old.progress != progress || old.color != color || old.trackColor != trackColor;
}
