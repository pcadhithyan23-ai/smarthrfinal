import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'smarthr_dialog_utils.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';

class PoliciesOnboardingPage extends StatefulWidget {
  final bool canManage;

  const PoliciesOnboardingPage({super.key, this.canManage = false});

  @override
  State<PoliciesOnboardingPage> createState() =>
      _PoliciesOnboardingPageState();
}

class _PoliciesOnboardingPageState extends State<PoliciesOnboardingPage> {
  final db = Supabase.instance.client;
  bool loading = true;
  bool busy = false;
  String? error;
  String categoryFilter = 'All';
  String search = '';

  List<Map<String, dynamic>> policies = const [];
  Set<String> acknowledgedIds = const {};
  Map<String, int> ackCountsByPolicy = const {};
  int activeEmployeeCount = 0;

  // Onboarding checklist items for current signed-in user
  List<({String title, String subtitle, bool done})> checklist = const [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final uid = db.auth.currentUser?.id;
    if (uid == null) {
      if (mounted) {
        setState(() {
          loading = false;
          error = 'Please sign in again.';
        });
      }
      return;
    }
    setState(() {
      loading = true;
      error = null;
    });

    try {
      final results = await Future.wait<dynamic>([
        db.from('profiles').select('id,full_name,status').eq('id', uid).maybeSingle(),
        db
            .from('employee_records')
            .select('phone,address,date_of_birth,joining_date')
            .eq('user_id', uid)
            .maybeSingle()
            .then<Map<String, dynamic>?>((v) => v)
            .catchError((_) => null),
        db
            .from('employee_self_service_details')
            .select('pan,aadhaar,bank_account,bank_ifsc,photo_path')
            .eq('user_id', uid)
            .maybeSingle()
            .then<Map<String, dynamic>?>((v) => v)
            .catchError((_) => null),
        db
            .from('employee_documents')
            .select('id')
            .eq('user_id', uid)
            .limit(1)
            .then<List<dynamic>>((v) => v)
            .catchError((_) => const []),
        db
            .from('company_policies')
            .select(
              'id,title,category,summary,content_body,storage_path,file_name,is_mandatory,is_published,updated_at',
            )
            .order('is_mandatory', ascending: false)
            .order('updated_at', ascending: false)
            .then<List<dynamic>>((v) => v)
            .catchError((_) => const []),
        db
            .from('company_policy_acknowledgements')
            .select('policy_id,user_id')
            .then<List<dynamic>>((v) => v)
            .catchError((_) => const []),
      ]);

      final prof = results[0] as Map<String, dynamic>?;
      final rec = results[1] as Map<String, dynamic>?;
      final pvt = results[2] as Map<String, dynamic>?;
      final docs = results[3] as List<dynamic>;
      final polRows = List<Map<String, dynamic>>.from(results[4] as List);
      final ackRows = List<Map<String, dynamic>>.from(results[5] as List);

      final myAcks = <String>{};
      final counts = <String, int>{};
      for (final a in ackRows) {
        final pid = '${a['policy_id'] ?? ''}';
        if (pid.isEmpty) continue;
        counts[pid] = (counts[pid] ?? 0) + 1;
        if ('${a['user_id'] ?? ''}' == uid) {
          myAcks.add(pid);
        }
      }

      var empCount = 0;
      if (widget.canManage) {
        try {
          final c = await db
              .from('profiles')
              .select('id')
              .eq('status', 'active')
              .count(CountOption.exact);
          empCount = c.count;
        } catch (_) {}
      }

      bool nonEmpty(Object? v) => v != null && v.toString().trim().isNotEmpty;
      final activeOk = '${prof?['status'] ?? ''}' == 'active';
      final photoOk = nonEmpty(pvt?['photo_path']);
      final contactOk =
          nonEmpty(rec?['phone']) && nonEmpty(rec?['address']) && nonEmpty(rec?['date_of_birth']);
      final kycBankOk = (nonEmpty(pvt?['pan']) || nonEmpty(pvt?['aadhaar'])) &&
          nonEmpty(pvt?['bank_account']) &&
          nonEmpty(pvt?['bank_ifsc']);
      final docOk = docs.isNotEmpty;
      final mandatoryPolicies =
          polRows.where((p) => p['is_published'] == true && p['is_mandatory'] == true).toList();
      final policiesOk = mandatoryPolicies.isEmpty ||
          mandatoryPolicies.every((p) => myAcks.contains('${p['id']}'));

      if (!mounted) return;
      setState(() {
        policies = polRows;
        acknowledgedIds = myAcks;
        ackCountsByPolicy = counts;
        activeEmployeeCount = empCount;
        checklist = [
          (
            title: 'Account Approved & Active',
            subtitle: activeOk
                ? 'Your SmartHr employee profile is active'
                : 'Awaiting HR / Admin activation',
            done: activeOk,
          ),
          (
            title: 'Profile Photo Uploaded',
            subtitle: photoOk
                ? 'Profile photo saved'
                : 'Upload your photo in My Profile',
            done: photoOk,
          ),
          (
            title: 'Contact, Address & DOB',
            subtitle: contactOk
                ? 'Personal contact details on record'
                : 'Complete phone, address, and DOB in My Profile',
            done: contactOk,
          ),
          (
            title: 'KYC & Bank Account Details',
            subtitle: kycBankOk
                ? 'PAN / Aadhaar and salary bank IFSC verified'
                : 'Submit Aadhaar / PAN & Bank details in My Profile',
            done: kycBankOk,
          ),
          (
            title: 'Identity / Joining Document',
            subtitle: docOk
                ? 'Supporting document uploaded'
                : 'Upload at least one document in My Profile -> Documents',
            done: docOk,
          ),
          (
            title: 'Mandatory Company Policies',
            subtitle: policiesOk
                ? (mandatoryPolicies.isEmpty
                    ? 'No mandatory policies pending'
                    : 'All ${mandatoryPolicies.length} mandatory policy(s) acknowledged')
                : 'Read and acknowledge all mandatory policies below',
            done: policiesOk,
          ),
        ];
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

  Future<void> _acknowledge(Map<String, dynamic> policy) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await db.rpc('acknowledge_company_policy', params: {
        'p_policy_id': policy['id'],
      });
      await load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Acknowledged "${policy['title']}"')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(smartHrErrorMessage(e))),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _openAttachment(Map<String, dynamic> policy) async {
    final path = '${policy['storage_path'] ?? ''}'.trim();
    if (path.isEmpty) return;
    try {
      final url = await db.storage.from('company-policies').createSignedUrl(path, 120);
      final uri = Uri.parse(url);
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        throw StateError('Could not open document viewer');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Attachment unavailable: ${smartHrErrorMessage(e)}')),
        );
      }
    }
  }

  Future<void> _openPolicyForm([Map<String, dynamic>? existing]) async {
    final titleCtrl = TextEditingController(text: '${existing?['title'] ?? ''}');
    final summaryCtrl = TextEditingController(text: '${existing?['summary'] ?? ''}');
    final bodyCtrl = TextEditingController(text: '${existing?['content_body'] ?? ''}');
    String category = '${existing?['category'] ?? 'General'}';
    bool isMandatory = existing?['is_mandatory'] != false;
    bool isPublished = existing?['is_published'] != false;
    PlatformFile? pickedFile;
    bool saving = false;

    const categories = ['General', 'Attendance & Leave', 'Payroll', 'IT & Security', 'Code of Conduct', 'Safety'];
    if (!categories.contains(category)) category = 'General';

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setD) => AlertDialog(
          title: SmartHrDialogHeader(
            icon: Icons.policy_outlined,
            title: existing == null ? 'Publish Company Policy' : 'Edit Policy',
            subtitle: 'Attach PDF/document or enter handbook policy text',
          ),
          content: SmartHrDialogWidth(
            maxWidth: 540,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: titleCtrl,
                    enabled: !saving,
                    maxLength: 150,
                    decoration: const InputDecoration(
                      labelText: 'Policy Title *',
                      prefixIcon: Icon(Icons.title_outlined),
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: category,
                    decoration: const InputDecoration(
                      labelText: 'Category',
                      prefixIcon: Icon(Icons.category_outlined),
                    ),
                    items: [
                      for (final c in categories)
                        DropdownMenuItem(value: c, child: Text(c)),
                    ],
                    onChanged: saving ? null : (v) => setD(() => category = v ?? 'General'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: summaryCtrl,
                    enabled: !saving,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Short Summary',
                      prefixIcon: Icon(Icons.short_text_rounded),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: bodyCtrl,
                    enabled: !saving,
                    maxLines: 5,
                    decoration: const InputDecoration(
                      labelText: 'Full Policy Content (Optional if PDF attached)',
                      alignLabelWithHint: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: saving
                        ? null
                        : () async {
                            final picked = await FilePicker.platform.pickFiles(
                              type: FileType.custom,
                              allowedExtensions: const ['pdf', 'doc', 'docx', 'txt'],
                              withData: true,
                            );
                            if (picked != null && picked.files.isNotEmpty) {
                              setD(() => pickedFile = picked.files.first);
                            }
                          },
                    icon: const Icon(Icons.attach_file_rounded),
                    label: Text(
                      pickedFile != null
                          ? 'Selected: ${pickedFile!.name}'
                          : existing?['file_name'] != null
                              ? 'Current PDF/File: ${existing!['file_name']} (tap to replace)'
                              : 'Attach PDF / Document (optional)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(height: 6),
                  SmartHrSwitchTile(
                    dense: true,
                    value: isMandatory,
                    onChanged: saving ? null : (v) => setD(() => isMandatory = v),
                    title: const Text('Mandatory acknowledgement'),
                    subtitle: const Text('Included in every employee onboarding checklist'),
                  ),
                  SmartHrSwitchTile(
                    dense: true,
                    value: isPublished,
                    onChanged: saving ? null : (v) => setD(() => isPublished = v),
                    title: const Text('Published to employees'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: saving
                  ? null
                  : () async {
                      final title = titleCtrl.text.trim();
                      if (title.length < 2) {
                        ScaffoldMessenger.of(this.context).showSnackBar(
                          const SnackBar(content: Text('Enter a policy title (min 2 chars).')),
                        );
                        return;
                      }
                      setD(() => saving = true);
                      try {
                        String? storagePath;
                        String? fileName;
                        if (pickedFile != null && pickedFile!.bytes != null) {
                          final safe = pickedFile!.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
                          storagePath = 'policies/${DateTime.now().millisecondsSinceEpoch}_$safe';
                          fileName = pickedFile!.name;
                          await db.storage.from('company-policies').uploadBinary(
                                storagePath,
                                pickedFile!.bytes!,
                                fileOptions: const FileOptions(upsert: true),
                              );
                        }
                        await db.rpc('hr_upsert_company_policy', params: {
                          'p_id': existing?['id'],
                          'p_title': title,
                          'p_category': category,
                          'p_summary': summaryCtrl.text.trim(),
                          'p_content_body': bodyCtrl.text.trim(),
                          'p_storage_path': storagePath,
                          'p_file_name': fileName,
                          'p_is_mandatory': isMandatory,
                          'p_is_published': isPublished,
                        });
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx);
                        await load();
                        if (mounted) {
                          ScaffoldMessenger.of(this.context).showSnackBar(
                            SnackBar(
                              content: Text(existing == null ? 'Policy published.' : 'Policy updated.'),
                            ),
                          );
                        }
                      } catch (e) {
                        if (ctx.mounted) setD(() => saving = false);
                        if (mounted) {
                          ScaffoldMessenger.of(this.context).showSnackBar(
                            SnackBar(content: Text(smartHrErrorMessage(e))),
                          );
                        }
                      }
                    },
              icon: const Icon(Icons.save_outlined),
              label: Text(saving ? 'Saving...' : 'Save Policy'),
            ),
          ],
        ),
      ),
    );
    smarthrDisposeLater([titleCtrl, summaryCtrl, bodyCtrl]);
  }

  Future<void> _deletePolicy(Map<String, dynamic> policy) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: SmartHrDialogHeader(
          icon: Icons.delete_outline_rounded,
          accent: Colors.red.shade700,
          title: 'Delete Policy',
          subtitle: 'This action cannot be undone',
        ),
        content: SmartHrDialogWidth(
          maxWidth: 400,
          child: Text('Remove "${policy['title']}" permanently?'),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => busy = true);
    try {
      await db.rpc('hr_delete_company_policy', params: {'p_id': policy['id']});
      await load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(smartHrErrorMessage(e))),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _showPolicyReader(Map<String, dynamic> policy) {
    final pid = '${policy['id'] ?? ''}';
    final acked = acknowledgedIds.contains(pid);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: SmartHrDialogHeader(
          icon: Icons.menu_book_rounded,
          title: '${policy['title'] ?? 'Policy'}',
          subtitle: '${policy['category'] ?? 'General'}${policy['is_mandatory'] == true ? ' • Mandatory' : ''}',
        ),
        content: SmartHrDialogWidth(
          maxWidth: 560,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if ('${policy['summary'] ?? ''}'.trim().isNotEmpty) ...[
                  Text(
                    '${policy['summary']}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 10),
                ],
                if ('${policy['content_body'] ?? ''}'.trim().isNotEmpty)
                  SelectableText(
                    '${policy['content_body']}',
                    style: const TextStyle(height: 1.5),
                  )
                else
                  Text(
                    'Refer to the attached document below for complete details.',
                    style: TextStyle(color: SmartHrTheme.mutedInk(context)),
                  ),
                if ('${policy['storage_path'] ?? ''}'.trim().isNotEmpty) ...[
                  const SizedBox(height: 14),
                  OutlinedButton.icon(
                    onPressed: () => _openAttachment(policy),
                    icon: const Icon(Icons.file_download_outlined),
                    label: Text('Open ${policy['file_name'] ?? 'Policy Document'}'),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
          if (!acked && policy['is_published'] == true)
            FilledButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                _acknowledge(policy);
              },
              icon: const Icon(Icons.verified_outlined),
              label: const Text('I Have Read & Agree'),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final completedSteps = checklist.where((c) => c.done).length;
    final totalSteps = checklist.isEmpty ? 1 : checklist.length;
    final pct = ((completedSteps / totalSteps) * 100).round();

    final categories = <String>{
      'All',
      for (final p in policies) '${p['category'] ?? 'General'}',
    }.toList();
    final filtered = policies.where((p) {
      if (categoryFilter != 'All' && '${p['category'] ?? 'General'}' != categoryFilter) {
        return false;
      }
      final q = search.trim().toLowerCase();
      if (q.isEmpty) return true;
      return '${p['title'] ?? ''}'.toLowerCase().contains(q) ||
          '${p['summary'] ?? ''}'.toLowerCase().contains(q);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Policies & Onboarding'),
        actions: [
          if (widget.canManage)
            IconButton(
              tooltip: 'Publish policy',
              icon: const Icon(Icons.add_circle_outline_rounded),
              onPressed: busy ? null : () => _openPolicyForm(),
            ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: loading ? null : load,
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const SmartHrSectionHeader(
              title: 'Company Policies & Onboarding',
              subtitle: 'Complete your joining checklist and acknowledge handbook policies',
              icon: Icons.verified_user_outlined,
            ),
            if (loading || busy) const LinearProgressIndicator(),
            if (error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(error!, style: const TextStyle(color: Colors.redAccent)),
              ),
            if (!loading && checklist.isNotEmpty) ...[
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: SmartHrTheme.secondary.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(
                              Icons.checklist_rounded,
                              color: SmartHrTheme.secondary,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'My Onboarding Readiness • $pct%',
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                Text(
                                  '$completedSteps of ${checklist.length} onboarding milestones complete',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: SmartHrTheme.mutedInk(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SmartHrStatusPill(
                            pct == 100 ? 'Complete' : '$completedSteps/${checklist.length}',
                            color: pct == 100 ? const Color(0xFF16A34A) : const Color(0xFF0284C7),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: completedSteps / totalSteps,
                          minHeight: 8,
                          backgroundColor: SmartHrTheme.secondary.withValues(alpha: 0.16),
                          valueColor: AlwaysStoppedAnimation(
                            pct == 100 ? const Color(0xFF16A34A) : SmartHrTheme.secondary,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      for (final item in checklist)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                item.done
                                    ? Icons.check_circle_rounded
                                    : Icons.radio_button_unchecked_rounded,
                                size: 20,
                                color: item.done
                                    ? const Color(0xFF16A34A)
                                    : const Color(0xFFF59E0B),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.title,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                    Text(
                                      item.subtitle,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: SmartHrTheme.mutedInk(context),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const SmartHrSectionTitle(
                  title: 'Company Policies & Handbook',
                  icon: Icons.menu_book_outlined,
                ),
                if (widget.canManage)
                  FilledButton.icon(
                    onPressed: busy ? null : () => _openPolicyForm(),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Add Policy'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              decoration: const InputDecoration(
                hintText: 'Search policies by title or topic...',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (v) => setState(() => search = v),
            ),
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final cat in categories) ...[
                    ChoiceChip(
                      label: Text(cat),
                      selected: categoryFilter == cat,
                      onSelected: (_) => setState(() => categoryFilter = cat),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            if (!loading && filtered.isEmpty)
              const SmartHrEmptyCard(
                icon: Icons.policy_outlined,
                title: 'No policies published yet',
                subtitle: 'HR can publish onboarding guides, leave rules, and IT handbooks here.',
              ),
            for (final p in filtered)
              Builder(
                builder: (context) {
                  final pid = '${p['id'] ?? ''}';
                  final acked = acknowledgedIds.contains(pid);
                  final ackCount = ackCountsByPolicy[pid] ?? 0;
                  final mandatory = p['is_mandatory'] == true;
                  final published = p['is_published'] == true;
                  final hasFile = '${p['storage_path'] ?? ''}'.trim().isNotEmpty;

                  return Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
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
                                  hasFile ? Icons.picture_as_pdf_outlined : Icons.policy_outlined,
                                  size: 18,
                                  color: SmartHrTheme.isDark(context)
                                      ? SmartHrTheme.darkPrimary
                                      : SmartHrTheme.primary,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  '${p['title'] ?? 'Policy'}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              if (widget.canManage) ...[
                                IconButton(
                                  tooltip: 'Edit policy',
                                  icon: const Icon(Icons.edit_outlined, size: 19),
                                  onPressed: () => _openPolicyForm(p),
                                ),
                                IconButton(
                                  tooltip: 'Delete policy',
                                  icon: Icon(
                                    Icons.delete_outline,
                                    size: 19,
                                    color: Theme.of(context).colorScheme.error,
                                  ),
                                  onPressed: () => _deletePolicy(p),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              SmartHrStatusPill(
                                '${p['category'] ?? 'General'}',
                                color: SmartHrTheme.primary,
                              ),
                              if (mandatory)
                                const SmartHrStatusPill(
                                  'Mandatory',
                                  color: Color(0xFFD97706),
                                ),
                              if (!published)
                                const SmartHrStatusPill('Draft', color: Color(0xFF475569)),
                              if (acked)
                                const SmartHrStatusPill(
                                  'Acknowledged',
                                  color: Color(0xFF16A34A),
                                ),
                              if (widget.canManage && activeEmployeeCount > 0)
                                SmartHrStatusPill(
                                  '$ackCount / $activeEmployeeCount signed',
                                  color: const Color(0xFF0284C7),
                                ),
                            ],
                          ),
                          if ('${p['summary'] ?? ''}'.trim().isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Text(
                              '${p['summary']}',
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: SmartHrTheme.mutedInk(context),
                                height: 1.4,
                              ),
                            ),
                          ],
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              OutlinedButton.icon(
                                onPressed: () => _showPolicyReader(p),
                                icon: const Icon(Icons.visibility_outlined, size: 17),
                                label: const Text('Read Policy'),
                              ),
                              if (hasFile)
                                OutlinedButton.icon(
                                  onPressed: () => _openAttachment(p),
                                  icon: const Icon(Icons.file_download_outlined, size: 17),
                                  label: ConstrainedBox(
                                    constraints: const BoxConstraints(maxWidth: 180),
                                    child: Text(
                                      '${p['file_name'] ?? 'PDF'}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ),
                              if (!acked && published)
                                FilledButton.icon(
                                  onPressed: busy ? null : () => _acknowledge(p),
                                  icon: const Icon(Icons.verified_outlined, size: 17),
                                  label: const Text('Acknowledge'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}
