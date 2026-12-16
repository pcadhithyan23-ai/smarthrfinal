import 'smarthr_dialog_utils.dart';
import 'employee_code_lookup.dart';
import 'hr_letters_page.dart';
import 'profile_avatar.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_pdf_style.dart';
import 'corporate_module_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'smarthr_theme.dart';
import 'package:file_picker/file_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/material.dart';
import 'hr_attendance_report_page.dart';
import 'admin_users_page.dart';
import 'shifts_page.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class EmployeesPage extends StatefulWidget {
  const EmployeesPage({
    super.key,
    this.canManageHrLetters = true,
    this.canManageReports = true,
  });
  final bool canManageHrLetters;
  final bool canManageReports;
  @override
  State<EmployeesPage> createState() => _EmployeesPageState();
}

class _EmployeesPageState extends State<EmployeesPage> {
  final client = Supabase.instance.client;
  List<Map<String, dynamic>> people = [];
  bool loading = true;
  bool canRemoveEmployees = false;
  int _loadRequest = 0;
  String? error;
  String search = '';
  final TextEditingController employeeSearchController = TextEditingController();
  int filterVersion = 0;
  String statusFilter = 'all';
  String sortBy = 'newest';
  String branchFilter = 'all';
  String departmentFilter = 'all';
  String designationFilter = 'all';
  bool unassignedOnly = false;
  List<Map<String, dynamic>> branches = [];
  List<Map<String, dynamic>> departments = [];
  List<Map<String, dynamic>> designations = [];
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    employeeSearchController.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final request = ++_loadRequest;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final uid = client.auth.currentUser?.id;
      final profilesFuture = () async {
        // Load all accessible profiles in pages instead of silently stopping at 100.
        final allProfiles = <Map<String, dynamic>>[];
        const pageSize = 100;
        for (var offset = 0; ; offset += pageSize) {
          final page = await client
              .from('profiles')
              .select('id,full_name,role,status,employee_records!employee_records_user_id_fkey(*)')
              .order('created_at', ascending: false)
              .order('id', ascending: false)
              .range(offset, offset + pageSize - 1);
          if (!mounted || request != _loadRequest) return allProfiles;
          allProfiles.addAll(List<Map<String, dynamic>>.from(page));
          if (page.length < pageSize) break;
        }
        return allProfiles;
      }();
      final ownProfileFuture = uid == null
          ? Future<Map<String, dynamic>?>.value(null)
          : client.from('profiles').select('role,status').eq('id', uid).maybeSingle();
      final settled = await Future.wait<dynamic>([
        profilesFuture,
        ownProfileFuture,
        client.from('branches').select('id,name').eq('active', true).order('name'),
        client.from('departments').select('id,name').eq('active', true).order('name'),
        client.from('designations').select('id,name').eq('active', true).order('name'),
      ]);
      if (!mounted || request != _loadRequest) return;
      final allProfiles = settled[0] as List<Map<String, dynamic>>;
      final ownProfile = settled[1] as Map<String, dynamic>?;
      final isSuperAdmin = ownProfile?['role'] == 'super_admin' && ownProfile?['status'] == 'active';
      setState(() {
        canRemoveEmployees = isSuperAdmin;
        people = allProfiles;
        branches = List<Map<String, dynamic>>.from(settled[2] as List);
        departments = List<Map<String, dynamic>>.from(settled[3] as List);
        designations = List<Map<String, dynamic>>.from(settled[4] as List);
      });
    } catch (e) {
      if (mounted && request == _loadRequest) setState(() => error = smartHrErrorMessage(e));
    } finally {
      if (mounted && request == _loadRequest) setState(() => loading = false);
    }
  }


  Future<void> removeEmployee(Map<String, dynamic> person) async {
    final id = person['id']?.toString() ?? '';
    if (id.isEmpty || id == client.auth.currentUser?.id) return;
    final name = person['full_name']?.toString() ?? 'this employee';
    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, update) => AlertDialog(
          title: const Row(children: [Icon(Icons.person_remove_outlined, color: Colors.red), SizedBox(width: 10), Expanded(child: Text('Remove employee access?'))]),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Employee', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 5),
              Text(name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 4),
              Text('Employee ID: ${person['employee_records'] is Map ? (person['employee_records']['employee_code'] ?? 'Not assigned') : 'Not assigned'}',
                style: Theme.of(dialogContext).textTheme.bodySmall),
              const SizedBox(height: 12),
              const Text('Removing access blocks this employee from signing in to SmartHr. Existing attendance, payroll and audit records will be retained.'),
              const SizedBox(height: 12),
              const Text('This action affects account access, not historical HR records.',
                style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 14),
              const Text('Type REMOVE to confirm', style: TextStyle(fontWeight: FontWeight.w600)),
              SmartHrKeyboardField(controller: controller, autofocus: true,
                onChanged: (_) => update(() {}),
                decoration: const InputDecoration(hintText: 'REMOVE')),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: controller.text.trim() == 'REMOVE'
                ? () => Navigator.pop(dialogContext, true) : null,
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              child: const Text('Remove employee'),
            ),
          ],
        ),
      ),
    );
    smarthrDisposeLater([controller]);
    if (confirmed != true || !mounted) return;
    try {
      await client.rpc('admin_remove_employee_access', params: {'p_employee_id': id});
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$name removed and account access blocked')));
      await load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not remove employee: ${smartHrErrorMessage(e)}')));
    }
  }

  Future<void> uploadEmployeeFile(Map<String, dynamic> person) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'png', 'jpg', 'jpeg'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final file = result.files.single;
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty) throw Exception('Could not read file');
      if (bytes.length > 5 * 1024 * 1024) throw Exception('Maximum file size is 5 MB');
      final ext = file.extension?.toLowerCase();
      if (!['pdf', 'png', 'jpg', 'jpeg'].contains(ext)) throw Exception('Unsupported file type');
      final mime = ext == 'pdf' ? 'application/pdf' : ext == 'png' ? 'image/png' : 'image/jpeg';
      final employeeId = person['id'].toString();
      final path = '$employeeId/${DateTime.now().microsecondsSinceEpoch}.$ext';
      await client.storage.from('employee-private-documents').uploadBinary(
        path, bytes, fileOptions: FileOptions(contentType: mime, upsert: false),
      );
      try {
        await client.rpc('hr_register_document_upload', params: {
          'p_user_id': employeeId,
          'p_storage_path': path,
          'p_file_name': file.name,
          'p_mime_type': mime,
          'p_file_size': bytes.length,
        });
      } catch (_) {
        await client.storage.from('employee-private-documents').remove([path]);
        rethrow;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Private document uploaded successfully')),
      );
      viewUploadedFiles(person);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Upload failed: ${smartHrErrorMessage(e)}')));
    }
  }

  Future<void> openPrivateEmployeeFile(String storagePath) async {
    try {
      // A fresh short-lived URL is created only after Storage RLS authorization.
      final signedUrl = await client.storage
          .from('employee-private-documents')
          .createSignedUrl(storagePath, 60);
      final uri = Uri.tryParse(signedUrl);
      if (uri == null || !uri.isScheme('https') ||
          !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        throw Exception('Browser could not open the file');
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Cannot open document: ${smartHrErrorMessage(e)}')),
      );
    }
  }

  Future<void> deleteUploadedEmployeeFile(
    Map<String, dynamic> person, String storagePath, String fileName,
  ) async {
    bool verified = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, update) => AlertDialog(
          title: const Row(children: [
            Icon(Icons.delete_forever_outlined, color: Colors.red),
            SizedBox(width: 10),
            Expanded(child: Text('Delete uploaded document?')),
          ]),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Document', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              SelectableText(fileName, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              const Text('This uploaded file will be permanently deleted. This action cannot be undone.'),
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: verified,
                onChanged: (value) => update(() => verified = value ?? false),
                title: const Text('I have checked the document and want to delete it permanently.'),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel')),
            FilledButton.icon(
              onPressed: verified ? () => Navigator.pop(dialogContext, true) : null,
              icon: const Icon(Icons.delete_forever_outlined),
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              label: const Text('Delete permanently'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      // Storage RLS restricts deletion to HR/Admin; never use service-role keys.
      final deleted = await client.storage
          .from('employee-private-documents').remove([storagePath]);
      if (deleted.isEmpty) {
        throw Exception('Storage did not confirm file deletion');
      }
      // SQL checks the object is gone before removing its metadata.
      await client.rpc('hr_delete_document_upload_record', params: {
        'p_storage_path': storagePath,
        'p_user_id': person['id'].toString(),
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Uploaded document deleted')),
      );
      await viewUploadedFiles(person);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Delete failed: ${smartHrErrorMessage(e)}')),
      );
    }
  }

  Future<void> viewUploadedFiles(Map<String, dynamic> person) async {
    try {
      final files = await client.from('employee_document_uploads')
          .select('file_name,storage_path,file_size,uploaded_at,mime_type')
          .eq('user_id', person['id']).order('uploaded_at', ascending: false);
      if (!mounted) return;
      String search = '';
      String type = 'all';
      String sort = 'newest';
      await showDialog<void>(context: context, builder: (dialogContext) =>
        StatefulBuilder(builder: (dialogContext, update) {
          final visible = files.where((f) {
            final name = (f['file_name'] ?? '').toString().toLowerCase();
            final mime = (f['mime_type'] ?? '').toString();
            final matchesType = type == 'all' ||
                (type == 'pdf' ? mime == 'application/pdf' : mime.startsWith('image/'));
            return name.contains(search) && matchesType;
          }).toList();
          visible.sort((a, b) {
            switch (sort) {
              case 'oldest':
                return (a['uploaded_at'] ?? '').toString().compareTo((b['uploaded_at'] ?? '').toString());
              case 'name':
                return (a['file_name'] ?? '').toString().toLowerCase().compareTo(
                    (b['file_name'] ?? '').toString().toLowerCase());
              case 'largest':
                return (b['file_size'] as num? ?? 0).compareTo(a['file_size'] as num? ?? 0);
              case 'smallest':
                return (a['file_size'] as num? ?? 0).compareTo(b['file_size'] as num? ?? 0);
              default:
                return (b['uploaded_at'] ?? '').toString().compareTo((a['uploaded_at'] ?? '').toString());
            }
          });
          return AlertDialog(
            title: const Text('Private employee files'),
            content: SizedBox(width: 490, child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text('Uploaded files: ${files.length}  •  Showing: ${visible.length}'),
                const SizedBox(height: 6),
                Text(
                  'PDF: ${files.where((f) => f['mime_type'] == 'application/pdf').length}'
                  '  •  Images: ${files.where((f) => (f['mime_type'] ?? '').toString().startsWith('image/')).length}'
                  '  •  Total: ${(files.fold<num>(0, (total, f) => total + (f['file_size'] as num? ?? 0)) / (1024 * 1024)).toStringAsFixed(2)} MB',
                  style: Theme.of(dialogContext).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                SmartHrKeyboardField(
                  decoration: const InputDecoration(
                    labelText: 'Search file name',
                    prefixIcon: Icon(Icons.search),
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (value) => update(() => search = value.trim().toLowerCase()),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: type,
                  decoration: const InputDecoration(
                    labelText: 'File type', border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'all', child: Text('All files')),
                    DropdownMenuItem(value: 'pdf', child: Text('PDF only')),
                    DropdownMenuItem(value: 'image', child: Text('Images only')),
                  ],
                  onChanged: (value) {
                    if (value != null) update(() => type = value);
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: sort,
                  decoration: const InputDecoration(
                    labelText: 'Sort files', border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'newest', child: Text('Newest first')),
                    DropdownMenuItem(value: 'oldest', child: Text('Oldest first')),
                    DropdownMenuItem(value: 'name', child: Text('File name A–Z')),
                    DropdownMenuItem(value: 'largest', child: Text('Largest first')),
                    DropdownMenuItem(value: 'smallest', child: Text('Smallest first')),
                  ],
                  onChanged: (value) {
                    if (value != null) update(() => sort = value);
                  },
                ),
                const SizedBox(height: 8),
                if (visible.isEmpty) const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('No matching uploaded files'),
                ),
                ...visible.map((f) => ListTile(
                  leading: Icon((f['mime_type'] ?? '').toString() == 'application/pdf'
                      ? Icons.picture_as_pdf_outlined : Icons.image_outlined),
                  title: Text(f['file_name']?.toString() ?? 'Document'),
                  subtitle: Text('${((f['file_size'] as num? ?? 0) / 1024).toStringAsFixed(1)} KB'),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      tooltip: 'Open private file',
                      icon: const Icon(Icons.open_in_new),
                      onPressed: () => openPrivateEmployeeFile(f['storage_path'].toString()),
                    ),
                    IconButton(
                      tooltip: 'Delete uploaded file',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () {
                        Navigator.pop(dialogContext);
                        deleteUploadedEmployeeFile(person,
                          f['storage_path'].toString(),
                          f['file_name']?.toString() ?? 'Document');
                      },
                    ),
                  ]),
                )),
              ]),
            )),
            actions: [
              TextButton.icon(
                onPressed: visible.isEmpty ? null : () async {
                  String safe(Object? value) => (value ?? '')
                      .toString().replaceAll('\n', ' ').replaceAll('\t', ' ');
                  final employee = safe(person['full_name']);
                  final rows = <String>[
                    'Employee document inventory: $employee',
                    'Visible documents: ${visible.length}',
                    'File name\tType\tSize (KB)\tUploaded at',
                    ...visible.map((f) => [
                      safe(f['file_name']),
                      safe(f['mime_type']),
                      ((f['file_size'] as num? ?? 0) / 1024).toStringAsFixed(1),
                      safe(f['uploaded_at']),
                    ].join('\t')),
                  ];
                  await Clipboard.setData(ClipboardData(text: rows.join('\n')));
                  if (!dialogContext.mounted) return;
                  ScaffoldMessenger.of(dialogContext).showSnackBar(
                    const SnackBar(content: Text('Filtered document list copied')),
                  );
                },
                icon: const Icon(Icons.copy_all_outlined),
                label: const Text('Copy list'),
              ),
              TextButton(onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Close')),
              FilledButton.icon(
                onPressed: () {
                  Navigator.pop(dialogContext);
                  uploadEmployeeFile(person);
                },
                icon: const Icon(Icons.upload_file),
                label: const Text('Upload'),
              ),
            ],
          );
        }),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('File list failed: ${smartHrErrorMessage(e)}')));
    }
  }

  Future<void> documents(Map<String, dynamic> person) async {
    final userId = person['id'].toString();
    try {
      final data = await client.from('employee_documents')
          .select('id,document_type,reference_note,verified,created_at')
          .eq('user_id', userId).order('created_at', ascending: false);
      if (!mounted) return;
      String statusFilter = 'all';
      String documentSearch = '';
      await showDialog<void>(context: context, builder: (dialogContext) =>
        StatefulBuilder(builder: (context, setDialogState) {
          final filtered = data.where((d) {
            final matchesStatus = statusFilter == 'all' ||
                (statusFilter == 'verified' ? d['verified'] == true : d['verified'] != true);
            final searchable = '${d['document_type'] ?? ''} ${d['reference_note'] ?? ''}'.toLowerCase();
            return matchesStatus && searchable.contains(documentSearch);
          }).toList();
          return AlertDialog(
          title: const Text('Document checklist'),
          content: SizedBox(width: 460, child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('Checklist records are separate from uploaded PDF and image files.'),
              const SizedBox(height: 8),
              Text('Total: ${data.length} | Verified: ${data.where((d) => d['verified'] == true).length} | Pending: ${data.where((d) => d['verified'] != true).length}'),
              const SizedBox(height: 12),
              SmartHrKeyboardField(
                decoration: const InputDecoration(
                  labelText: 'Search document type or notes',
                  prefixIcon: Icon(Icons.search),
                  border: OutlineInputBorder(),
                ),
                onChanged: (value) => setDialogState(() => documentSearch = value.trim().toLowerCase()),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: statusFilter,
                decoration: const InputDecoration(labelText: 'Filter documents', border: OutlineInputBorder()),
                items: const [
                  DropdownMenuItem(value: 'all', child: Text('All documents')),
                  DropdownMenuItem(value: 'verified', child: Text('Verified only')),
                  DropdownMenuItem(value: 'pending', child: Text('Pending only')),
                ],
                onChanged: (value) {
                  if (value != null) setDialogState(() => statusFilter = value);
                },
              ),
              const SizedBox(height: 8),
              Text('Showing ${filtered.length} of ${data.length} records'),
              if (filtered.isEmpty) const Text('No matching documents'),
              ...filtered.map((d) => ListTile(
                title: Text(d['document_type']?.toString() ?? 'Document'),
                subtitle: Text(d['reference_note']?.toString() ?? ''),
                leading: IconButton(
                  tooltip: 'Delete document record',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    var acknowledged = false;
                    final documentType = d['document_type']?.toString() ?? 'Document';
                    final confirmed = await showDialog<bool>(
                      context: dialogContext,
                      builder: (confirmContext) => StatefulBuilder(
                        builder: (confirmContext, updateConfirmation) => AlertDialog(
                          title: const Row(children: [
                            Icon(Icons.delete_outline, color: Colors.red),
                            SizedBox(width: 10),
                            Expanded(child: Text('Delete document record?')),
                          ]),
                          content: SingleChildScrollView(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(documentType, style: const TextStyle(fontWeight: FontWeight.w700)),
                                const SizedBox(height: 10),
                                const Text('This permanently removes the document checklist entry. Uploaded files are not affected.'),
                                const SizedBox(height: 8),
                                CheckboxListTile(
                                  contentPadding: EdgeInsets.zero,
                                  controlAffinity: ListTileControlAffinity.leading,
                                  value: acknowledged,
                                  onChanged: (value) => updateConfirmation(() => acknowledged = value ?? false),
                                  title: const Text('I understand this checklist record will be deleted permanently.'),
                                ),
                              ],
                            ),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(confirmContext, false),
                              child: const Text('Cancel'),
                            ),
                            FilledButton.icon(
                              onPressed: acknowledged ? () => Navigator.pop(confirmContext, true) : null,
                              icon: const Icon(Icons.delete_forever_outlined),
                              label: const Text('Delete record'),
                              style: FilledButton.styleFrom(backgroundColor: Colors.red),
                            ),
                          ],
                        ),
                      ),
                    );
                    if (confirmed != true) return;
                    try {
                      await client.rpc('hr_delete_employee_document', params: {'p_document_id': d['id']});
                      if (dialogContext.mounted) Navigator.pop(dialogContext);
                      if (mounted) documents(person);
                    } catch (e) {
                      if (dialogContext.mounted) {
                        ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(content: Text('Delete failed: ${smartHrErrorMessage(e)}')));
                      }
                    }
                  },
                ),
                trailing: IconButton(
                  tooltip: d['verified'] == true ? 'Mark pending' : 'Mark verified',
                  icon: Icon(d['verified'] == true ? Icons.verified : Icons.pending_outlined),
                  onPressed: () async {
                    final verify = d['verified'] != true;
                    final documentName = d['document_type']?.toString() ?? 'Document';
                    var reviewed = false;
                    final confirmed = await showDialog<bool>(
                      context: dialogContext,
                      builder: (confirmContext) => StatefulBuilder(
                        builder: (confirmContext, updateConfirmation) => AlertDialog(
                          title: Row(children: [
                            Icon(verify ? Icons.verified_user_outlined : Icons.pending_actions_outlined),
                            const SizedBox(width: 10),
                            Expanded(child: Text(verify ? 'Verify document?' : 'Revoke verification?')),
                          ]),
                          content: SingleChildScrollView(child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(documentName, style: const TextStyle(fontWeight: FontWeight.w700)),
                              const SizedBox(height: 10),
                              Text(verify
                                ? 'Only mark this document verified after reviewing the supporting evidence.'
                                : 'This document will return to pending status. You can verify it again later.'),
                              if (verify) ...[
                                const SizedBox(height: 12),
                                CheckboxListTile(
                                  contentPadding: EdgeInsets.zero,
                                  controlAffinity: ListTileControlAffinity.leading,
                                  value: reviewed,
                                  onChanged: (value) => updateConfirmation(() => reviewed = value ?? false),
                                  title: const Text('I reviewed the supporting document'),
                                ),
                              ],
                            ],
                          )),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(confirmContext, false),
                              child: const Text('Cancel'),
                            ),
                            FilledButton.icon(
                              onPressed: (!verify || reviewed)
                                ? () => Navigator.pop(confirmContext, true) : null,
                              icon: Icon(verify ? Icons.verified_outlined : Icons.undo_outlined),
                              label: Text(verify ? 'Confirm verified' : 'Mark pending'),
                            ),
                          ],
                        ),
                      ),
                    );
                    if (confirmed != true || !dialogContext.mounted) return;
                    try {
                      await client.rpc('hr_set_document_verified', params: {
                        'p_document_id': d['id'],
                        'p_verified': verify,
                      });
                      if (dialogContext.mounted) Navigator.pop(dialogContext);
                      if (mounted) documents(person);
                    } catch (e) {
                      if (dialogContext.mounted) {
                        ScaffoldMessenger.of(dialogContext).showSnackBar(
                          SnackBar(content: Text('Verification update failed: ${smartHrErrorMessage(e)}')),
                        );
                      }
                    }
                  },
                ),
              )),
            ]),
          )),
          actions: [
            TextButton.icon(
              onPressed: () {
                Navigator.pop(dialogContext);
                viewUploadedFiles(person);
              },
              icon: const Icon(Icons.folder_outlined),
              label: const Text('Uploaded files'),
            ),
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close')),
            FilledButton(onPressed: () {
              Navigator.pop(dialogContext);
              addDocument(person);
            }, child: const Text('Add record')),
          ],
        );
        }),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to load document checklist: ${smartHrErrorMessage(e)}')),
      );
    }
  }

  Future<void> addDocument(Map<String, dynamic> person) async {
    String type = 'identity';
    final note = TextEditingController();
    bool verified = false;
    bool saving = false;
    if (!mounted) return;
    await showDialog<void>(context: context, builder: (dialogContext) =>
      StatefulBuilder(builder: (context, update) => AlertDialog(
        title: const Text('Add document record'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            initialValue: type,
            decoration: const InputDecoration(labelText: 'Document type'),
            items: const ['identity','address','education','experience','other']
              .map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
            onChanged: saving ? null : (v) => update(() => type = v ?? 'other'),
          ),
          SmartHrKeyboardField(controller: note, maxLength: 200,
            decoration: const InputDecoration(labelText: 'Reference / notes (no sensitive ID numbers)')),
          CheckboxListTile(value: verified, title: const Text('Verified by HR'),
            onChanged: saving ? null : (v) => update(() => verified = v ?? false)),
        ]),
        actions: [
          TextButton(onPressed: saving ? null : () => Navigator.pop(dialogContext),
            child: const Text('Cancel')),
          FilledButton(onPressed: saving ? null : () async {
            update(() => saving = true);
            try {
              await client.rpc('hr_add_employee_document', params: {
                'p_user_id': person['id'], 'p_type': type,
                'p_note': note.text.trim(), 'p_verified': verified,
              });
              if (dialogContext.mounted) Navigator.pop(dialogContext);
              if (mounted) {
                ScaffoldMessenger.of(this.context).showSnackBar(
                const SnackBar(content: Text('Document record saved')),
              );
              }
            } catch (e) {
              if (dialogContext.mounted) {
                ScaffoldMessenger.of(dialogContext).showSnackBar(
                  SnackBar(content: Text('Save failed: ${smartHrErrorMessage(e)}')),
                );
              }
            } finally {
              if (dialogContext.mounted) update(() => saving = false);
            }
          }, child: const Text('Save')),
        ],
      )),
    );
    smarthrDisposeLater([note]);
  }

  void _openBulkShiftAssignment() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const ShiftsPage(canManage: true, openBulkOnStart: true),
      ),
    ).then((_) {
      if (mounted) load();
    });
  }

  Future<void> bulkEmployeeAssignment() async {
    final eligiblePeople = people.where((p) => p['status'] != 'removed').toList();
    if (eligiblePeople.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No employees available for bulk assignment.')),
      );
      return;
    }
    const keepValue = '__keep__';
    const unassignedFilter = '__unassigned__';
    String query = '';
    String fBranch = 'all';
    String fDept = 'all';
    String fDesig = 'all';

    String branchChoice = keepValue;
    String deptChoice = keepValue;
    String desigChoice = keepValue;
    String statusChoice = keepValue;
    DateTime? bulkJoiningDate;
    final selected = <String>{};
    final codeControllers = <String, TextEditingController>{};

    String? existingCode(Map<String, dynamic> person) {
      final rec = person['employee_records'];
      if (rec is! Map) return null;
      final c = (rec['employee_code'] ?? '').toString().trim();
      return c.length >= 2 ? c : null;
    }

    TextEditingController codeCtrlFor(String id) =>
        codeControllers.putIfAbsent(id, TextEditingController.new);

    bool matches(Map<String, dynamic> p) {
      final rec = p['employee_records'] is Map
          ? p['employee_records'] as Map
          : const <String, dynamic>{};
      final label = '${p['full_name'] ?? ''} ${rec['employee_code'] ?? ''}'.toLowerCase();
      final b = rec['branch_id']?.toString();
      final d = rec['department_id']?.toString();
      final g = rec['designation_id']?.toString();
      final bOk = fBranch == 'all' || (fBranch == unassignedFilter ? (b == null || b.isEmpty) : b == fBranch);
      final dOk = fDept == 'all' || (fDept == unassignedFilter ? (d == null || d.isEmpty) : d == fDept);
      final gOk = fDesig == 'all' || (fDesig == unassignedFilter ? (g == null || g.isEmpty) : g == fDesig);
      return (query.isEmpty || label.contains(query)) && bOk && dOk && gOk;
    }

    List<DropdownMenuItem<String>> unitItems(
      String keepLabel,
      List<Map<String, dynamic>> units,
    ) => [
      DropdownMenuItem(value: keepValue, child: Text(keepLabel)),
      const DropdownMenuItem(value: '', child: Text('Clear (Not assigned)')),
      ...units.map((u) => DropdownMenuItem<String>(
        value: u['id'].toString(),
        child: Text(u['name']?.toString() ?? '-', overflow: TextOverflow.ellipsis),
      )),
    ];

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          final filtered = eligiblePeople.where(matches).toList();
          final hasAnyChange = branchChoice != keepValue ||
              deptChoice != keepValue ||
              desigChoice != keepValue ||
              statusChoice != keepValue ||
              bulkJoiningDate != null;
          return AlertDialog(
            title: const Row(children: [
              Icon(Icons.group_add_outlined, color: Color(0xFF0756B8)),
              SizedBox(width: 10),
              Expanded(child: Text('Bulk Employee Assignment')),
            ]),
            content: SizedBox(
              width: (MediaQuery.of(ctx).size.width - 72).clamp(280.0, 720.0).toDouble(),
              height: (MediaQuery.of(ctx).size.height * 0.80).clamp(360.0, 620.0).toDouble(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Select employees and choose which fields to update. Any field left as "Keep existing" will stay unchanged.',
                    style: TextStyle(fontSize: 12, color: Color(0xFF536684)),
                  ),
                  const SizedBox(height: 10),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    SizedBox(
                      width: 220,
                      child: DropdownButtonFormField<String>(
                        initialValue: branchChoice,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Branch', isDense: true, border: OutlineInputBorder()),
                        items: unitItems('Keep existing branch', branches),
                        onChanged: (v) => update(() => branchChoice = v ?? keepValue),
                      ),
                    ),
                    SizedBox(
                      width: 220,
                      child: DropdownButtonFormField<String>(
                        initialValue: deptChoice,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Department', isDense: true, border: OutlineInputBorder()),
                        items: unitItems('Keep existing department', departments),
                        onChanged: (v) => update(() => deptChoice = v ?? keepValue),
                      ),
                    ),
                    SizedBox(
                      width: 220,
                      child: DropdownButtonFormField<String>(
                        initialValue: desigChoice,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Designation', isDense: true, border: OutlineInputBorder()),
                        items: unitItems('Keep existing designation', designations),
                        onChanged: (v) => update(() => desigChoice = v ?? keepValue),
                      ),
                    ),
                    SizedBox(
                      width: 220,
                      child: DropdownButtonFormField<String>(
                        initialValue: statusChoice,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Employment status', isDense: true, border: OutlineInputBorder()),
                        items: const [
                          DropdownMenuItem(value: keepValue, child: Text('Keep existing status')),
                          DropdownMenuItem(value: 'onboarding', child: Text('onboarding')),
                          DropdownMenuItem(value: 'active', child: Text('active')),
                          DropdownMenuItem(value: 'on_leave', child: Text('on_leave')),
                          DropdownMenuItem(value: 'resigned', child: Text('resigned')),
                          DropdownMenuItem(value: 'terminated', child: Text('terminated')),
                        ],
                        onChanged: (v) => update(() => statusChoice = v ?? keepValue),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: ctx,
                          initialDate: bulkJoiningDate ?? DateTime.now(),
                          firstDate: DateTime(1980),
                          lastDate: DateTime(2100),
                        );
                        if (picked != null && ctx.mounted) {
                          update(() => bulkJoiningDate = picked);
                        }
                      },
                      icon: const Icon(Icons.event, size: 18),
                      label: Text(bulkJoiningDate == null
                          ? 'Joining date: Keep existing'
                          : 'Joining: ${bulkJoiningDate!.toIso8601String().substring(0, 10)}'),
                    ),
                    if (bulkJoiningDate != null)
                      IconButton(
                        tooltip: 'Keep existing joining dates',
                        onPressed: () => update(() => bulkJoiningDate = null),
                        icon: const Icon(Icons.close, size: 18),
                      ),
                  ]),
                  const Divider(height: 18),
                  TextField(
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      labelText: 'Search employee name or ID',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (v) => update(() => query = v.trim().toLowerCase()),
                  ),
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    SizedBox(
                      width: 170,
                      child: DropdownButtonFormField<String>(
                        initialValue: fBranch,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Filter branch', isDense: true),
                        items: [
                          const DropdownMenuItem(value: 'all', child: Text('All branches')),
                          const DropdownMenuItem(value: unassignedFilter, child: Text('Not assigned')),
                          ...branches.map((u) => DropdownMenuItem(value: u['id'].toString(), child: Text(u['name']?.toString() ?? '-', overflow: TextOverflow.ellipsis))),
                        ],
                        onChanged: (v) => update(() => fBranch = v ?? 'all'),
                      ),
                    ),
                    SizedBox(
                      width: 170,
                      child: DropdownButtonFormField<String>(
                        initialValue: fDept,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Filter dept', isDense: true),
                        items: [
                          const DropdownMenuItem(value: 'all', child: Text('All departments')),
                          const DropdownMenuItem(value: unassignedFilter, child: Text('Not assigned')),
                          ...departments.map((u) => DropdownMenuItem(value: u['id'].toString(), child: Text(u['name']?.toString() ?? '-', overflow: TextOverflow.ellipsis))),
                        ],
                        onChanged: (v) => update(() => fDept = v ?? 'all'),
                      ),
                    ),
                    SizedBox(
                      width: 170,
                      child: DropdownButtonFormField<String>(
                        initialValue: fDesig,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Filter designation', isDense: true),
                        items: [
                          const DropdownMenuItem(value: 'all', child: Text('All designations')),
                          const DropdownMenuItem(value: unassignedFilter, child: Text('Not assigned')),
                          ...designations.map((u) => DropdownMenuItem(value: u['id'].toString(), child: Text(u['name']?.toString() ?? '-', overflow: TextOverflow.ellipsis))),
                        ],
                        onChanged: (v) => update(() => fDesig = v ?? 'all'),
                      ),
                    ),
                  ]),
                  Row(children: [
                    TextButton(
                      onPressed: filtered.isEmpty
                          ? null
                          : () => update(() => selected.addAll(filtered.map((p) => p['id'].toString()))),
                      child: Text('Select all filtered (${filtered.length})'),
                    ),
                    TextButton(
                      onPressed: selected.isEmpty ? null : () => update(selected.clear),
                      child: const Text('Clear'),
                    ),
                    const Spacer(),
                    Text('${selected.length} selected', style: const TextStyle(fontWeight: FontWeight.w700)),
                  ]),
                  Expanded(
                    child: filtered.isEmpty
                        ? const Center(child: Text('No matching employees'))
                        : ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (_, idx) {
                              final p = filtered[idx];
                              final id = p['id'].toString();
                              final rec = p['employee_records'] is Map
                                  ? p['employee_records'] as Map
                                  : const <String, dynamic>{};
                              final code = existingCode(p);
                              final checked = selected.contains(id);
                              return Card(
                                margin: const EdgeInsets.only(bottom: 6),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  child: Column(children: [
                                    CheckboxListTile(
                                      dense: true,
                                      contentPadding: EdgeInsets.zero,
                                      value: checked,
                                      onChanged: (v) => update(() => v == true ? selected.add(id) : selected.remove(id)),
                                      title: Text('${p['full_name'] ?? 'Employee'}', style: const TextStyle(fontWeight: FontWeight.w600)),
                                      subtitle: Text(
                                        'ID: ${code ?? 'Not assigned'} • ${unitName(branches, rec['branch_id'])} • ${unitName(departments, rec['department_id'])} • ${unitName(designations, rec['designation_id'])}',
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (checked && code == null)
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                                        child: TextField(
                                          controller: codeCtrlFor(id),
                                          decoration: const InputDecoration(
                                            labelText: 'Employee ID required to save (e.g. EM020)',
                                            isDense: true,
                                            border: OutlineInputBorder(),
                                          ),
                                        ),
                                      ),
                                  ]),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              FilledButton.icon(
                onPressed: selected.isEmpty || !hasAnyChange
                    ? null
                    : () => Navigator.pop(ctx, true),
                icon: const Icon(Icons.done_all, size: 18),
                label: Text('Apply to ${selected.length} selected'),
              ),
            ],
          );
        },
      ),
    );

    if (confirmed != true || !mounted) {
      smarthrDisposeLater(codeControllers.values.toList());
      return;
    }

    String? resolveUnit(String choice, dynamic existing) {
      if (choice == keepValue) {
        final s = existing?.toString();
        return (s == null || s.isEmpty) ? null : s;
      }
      return choice.isEmpty ? null : choice;
    }

    setState(() => loading = true);
    var saved = 0;
    var skippedNoId = 0;
    final errors = <String>[];
    try {
      for (final p in eligiblePeople) {
        final id = p['id'].toString();
        if (!selected.contains(id)) continue;
        final rec = p['employee_records'] is Map
            ? p['employee_records'] as Map
            : const <String, dynamic>{};
        final code = existingCode(p) ?? codeControllers[id]?.text.trim() ?? '';
        if (code.length < 2) {
          skippedNoId++;
          continue;
        }
        final effectiveStatus = statusChoice == keepValue
            ? (rec['employment_status']?.toString() ?? 'onboarding')
            : statusChoice;
        final effectiveJoining = bulkJoiningDate != null
            ? bulkJoiningDate!.toIso8601String().substring(0, 10)
            : rec['joining_date']?.toString();
        try {
          await client.rpc('hr_save_employee_assignment', params: {
            'p_user_id': id,
            'p_employee_code': code,
            'p_joining_date': (effectiveJoining == null || effectiveJoining.isEmpty) ? null : effectiveJoining,
            'p_employment_status': effectiveStatus,
            'p_branch_id': resolveUnit(branchChoice, rec['branch_id']),
            'p_department_id': resolveUnit(deptChoice, rec['department_id']),
            'p_designation_id': resolveUnit(desigChoice, rec['designation_id']),
          });
          saved++;
        } catch (e) {
          errors.add('${p['full_name'] ?? 'Employee'}: ${smartHrErrorMessage(e)}');
        }
      }
      await load();
      if (mounted) {
        final parts = <String>['Updated $saved employee(s)'];
        if (skippedNoId > 0) parts.add('$skippedNoId skipped (Employee ID required)');
        if (errors.isNotEmpty) parts.add('${errors.length} failed (${errors.first})');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${parts.join(' • ')}.')),
        );
      }
    } finally {
      smarthrDisposeLater(codeControllers.values.toList());
      if (mounted && loading) setState(() => loading = false);
    }
  }

  Future<void> bulkWeeklyOffAssignment() async {
    final activePeople = people.where((p) => p['status'] == 'active').toList();
    if (activePeople.isEmpty) return;
    final selected = <String>{};
    final values = <String, Set<int>>{};
    for (final p in activePeople) {
      final id = p['id'].toString();
      values[id] = <int>{};
      final row = p['employee_records'];
      if (row is Map) {
        final code = row['employee_code'];
        if (code != null) p['employee_code'] = code;
      }
    }
    try {
      final rows = await client.from('employee_weekly_off').select('employee_id,weekdays')
          .inFilter('employee_id', activePeople.map((p) => p['id'].toString()).toList());
      for (final row in rows) {
        final id = row['employee_id'].toString();
        final days = row['weekdays'];
        if (values.containsKey(id) && days is List) {
          values[id]!.addAll(days.whereType<num>().where((d) => d >= 1 && d <= 7).map((d) => d.toInt()));
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not load weekly-off settings: ${smartHrErrorMessage(e)}')));
      }
      return;
    }
    String query = '';
    String branch = 'All';
    String department = 'All';
    final branchOptions = <String,String>{};
    final departmentOptions = <String,String>{};
    for (final person in activePeople) {
      final record = person['employee_records'];
      if (record is Map) {
        final b = record['branch_id']?.toString(); final d = record['department_id']?.toString();
        if (b != null) branchOptions[b] = b; if (d != null) departmentOptions[d] = d;
      }
    }
    try {
      final units = await Future.wait([client.from('branches').select('id,name'), client.from('departments').select('id,name')]);
      for (final row in units[0]) { branchOptions[row['id'].toString()] = row['name'].toString(); }
      for (final row in units[1]) { departmentOptions[row['id'].toString()] = row['name'].toString(); }
    } catch (_) { /* Filters still work with available unit IDs. */ }
    if (!mounted) return;
    const labels = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final common = <int>{};
    var saving = false;
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => AlertDialog(
        title: const Text('Bulk Weekly Off Assignment'),
        content: SizedBox(
          width: (MediaQuery.of(ctx).size.width - 64).clamp(260.0, 680.0).toDouble(),
          height: (MediaQuery.of(ctx).size.height * 0.72).clamp(300.0, 560.0).toDouble(),
          child: Column(children: [
          TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'Search employee name or ID'),
            onChanged: (v) => update(() => query = v.trim().toLowerCase())),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            SizedBox(width: 190, child: DropdownButtonFormField<String>(initialValue: branch, isExpanded: true, decoration: const InputDecoration(labelText: 'Branch', isDense: true), items: [const DropdownMenuItem(value: 'All', child: Text('All branches')), ...branchOptions.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)))], onChanged: (v) => update(() => branch = v ?? 'All'))),
            SizedBox(width: 190, child: DropdownButtonFormField<String>(initialValue: department, isExpanded: true, decoration: const InputDecoration(labelText: 'Department', isDense: true), items: [const DropdownMenuItem(value: 'All', child: Text('All departments')), ...departmentOptions.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)))], onChanged: (v) => update(() => department = v ?? 'All'))),
          ]),
          Align(alignment: Alignment.centerLeft, child: Text('${selected.length} employees selected')),
          Wrap(spacing: 4, children: [for (var i=0;i<7;i++) FilterChip(label: Text(labels[i]), selected: common.contains(i+1),
            onSelected: saving ? null : (v) => update(() => v ? common.add(i+1) : common.remove(i+1)))]),
          Align(alignment: Alignment.centerRight, child: TextButton.icon(
            onPressed: saving || selected.isEmpty ? null : () => update(() {
              for (final id in selected) { values[id]!..clear()..addAll(common); }
            }), icon: const Icon(Icons.done_all), label: const Text('Apply days to selected'))),
          Row(children: [TextButton(onPressed: () => update(() => selected.addAll(activePeople.where((p) { final rec=p['employee_records']; final b=rec is Map?rec['branch_id']?.toString():null; final d=rec is Map?rec['department_id']?.toString():null; final code=rec is Map?'${rec['employee_code']??''}':'${p['employee_code']??''}'; return (query.isEmpty||'${p['full_name']??''} $code'.toLowerCase().contains(query))&&(branch=='All'||b==branch)&&(department=='All'||d==department); }).map((p) => p['id'].toString()))), child: const Text('Select All Filtered')), 
            TextButton(onPressed: () => update(selected.clear), child: const Text('Clear'))]),
          Expanded(child: ListView(children: [for (final p in activePeople.where((p) {
            final rec=p['employee_records'];
            final code=rec is Map ? '${rec['employee_code']??''}' : '${p['employee_code']??''}';
            final b=rec is Map?rec['branch_id']?.toString():null; final d=rec is Map?rec['department_id']?.toString():null;
            return (query.isEmpty || '${p['full_name']??''} $code'.toLowerCase().contains(query)) && (branch=='All'||b==branch) && (department=='All'||d==department);
          })) Builder(builder: (_) {
            final id=p['id'].toString(); final rec=p['employee_records'];
            final code=rec is Map ? '${rec['employee_code']??'Not assigned'}' : '${p['employee_code']??'Not assigned'}';
            return Card(child: Padding(padding: const EdgeInsets.all(8), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CheckboxListTile(dense:true, contentPadding:EdgeInsets.zero, value:selected.contains(id),
                onChanged:(v)=>update(()=>v==true?selected.add(id):selected.remove(id)),
                title:Text('${p['full_name']??'Employee'}'), subtitle:Text('ID: $code')),
              Wrap(spacing:2, children:[for(var i=0;i<7;i++) FilterChip(label:Text(labels[i]), selected:values[id]!.contains(i+1),
                onSelected:saving?null:(v)=>update(()=>v?values[id]!.add(i+1):values[id]!.remove(i+1)))]),
              Align(alignment:Alignment.centerRight,child:TextButton.icon(onPressed:saving?null:() async { update(()=>saving=true); try { final days=values[id]!.toList()..sort(); await client.rpc('hr_set_employee_weekly_off',params:{'p_employee_id':id,'p_weekdays':days}); if(ctx.mounted)ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content:Text('${p['full_name']??'Employee'} weekly off saved.'))); } catch(e) { if(ctx.mounted)ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content:Text(smartHrErrorMessage(e)))); } finally { if(ctx.mounted)update(()=>saving=false); } },icon:const Icon(Icons.save_outlined),label:const Text('Save This Employee')))
            ])));
          })]))
        ])),
        actions: [TextButton(onPressed:saving?null:()=>Navigator.pop(ctx,false), child:const Text('Cancel')),
          FilledButton(onPressed:saving||selected.isEmpty?null:()=>Navigator.pop(ctx,true), child:Text('Save All (${selected.length})'))],
      )));
    if (ok != true || !mounted) return;
    try {
      setState(() => loading = true);
      for (final id in selected) {
        final days = values[id]!.toList()..sort();
        await client.rpc('hr_set_employee_weekly_off', params: {'p_employee_id': id, 'p_weekdays': days});
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Weekly off updated for ${selected.length} employees')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Weekly-off update incomplete: ${smartHrErrorMessage(e)}')));
      }
    } finally { if (mounted) setState(() => loading = false); }
  }

  Future<void> configureWeeklyOff(Map<String, dynamic> person) async {
    final employeeId = person['id']?.toString();
    if (employeeId == null || employeeId.isEmpty) return;
    final selected = <int>{};
    try {
      final row = await client.from('employee_weekly_off')
          .select('weekdays').eq('employee_id', employeeId).maybeSingle();
      final days = row?['weekdays'];
      if (days is List) {
        for (final day in days) {
          if (day is num && day >= 1 && day <= 7) selected.add(day.toInt());
        }
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not load weekly off: ${smartHrErrorMessage(e)}')),
      );
      return;
    }
    if (!mounted) return;
    const labels = ['Monday', 'Tuesday', 'Wednesday', 'Thursday',
        'Friday', 'Saturday', 'Sunday'];
    var saving = false;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, update) => AlertDialog(
          title: const Text('Configure weekly off'),
          content: SizedBox(
            width: 340,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(person['full_name']?.toString() ?? 'Employee'),
                  const SizedBox(height: 8),
                  const Text('Choose recurring weekly off days. Leave all unchecked if none are assigned.'),
                  for (var i = 0; i < labels.length; i++)
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(labels[i]),
                      value: selected.contains(i + 1),
                      onChanged: saving ? null : (value) => update(() {
                        if (value == true) {
                          selected.add(i + 1);
                        } else {
                          selected.remove(i + 1);
                        }
                      }),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: saving ? null : () async {
                update(() => saving = true);
                try {
                  final weekdays = selected.toList()..sort();
                  await client.rpc('hr_set_employee_weekly_off', params: {
                    'p_employee_id': employeeId,
                    'p_weekdays': weekdays,
                  });
                  if (!dialogContext.mounted) return;
                  Navigator.pop(dialogContext);
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Weekly off saved')),
                    );
                  }
                } catch (e) {
                  if (!dialogContext.mounted) return;
                  update(() => saving = false);
                  ScaffoldMessenger.of(dialogContext).showSnackBar(
                    SnackBar(content: Text('Save failed: ${smartHrErrorMessage(e)}')),
                  );
                }
              },
              child: Text(saving ? 'Saving...' : 'Save'),
            ),
          ],
        ),
      ),
    );
  }

  Future<Map<String, dynamic>> loadEmployeePrivateDetails(String userId) async {
    final row = await client.from('employee_self_service_details')
        .select('aadhaar,pan,pf_number,esi_number,insurance_number,photo_path,bank_name,bank_holder,bank_account,bank_ifsc,bank_branch')
        .eq('user_id', userId).maybeSingle();
    return row ?? <String, dynamic>{};
  }

  Future<String?> employeePhotoUrl(Map<String, dynamic> details) async {
    final path = details['photo_path']?.toString() ?? '';
    if (path.isEmpty) return null;
    try {
      return await client.storage.from('employee-private-documents')
          .createSignedUrl(path, 120);
    } catch (_) {
      return null;
    }
  }

  List<MapEntry<String, String>> employeeDetailFields(
      Map<String, dynamic> person, Map<String, dynamic> privateDetails) {
    final record = person['employee_records'] is Map
        ? person['employee_records'] as Map : <String, dynamic>{};
    String value(Object? v) => v == null || v.toString().trim().isEmpty
        ? 'Not provided' : v.toString();
    return [
      MapEntry('Employee name', value(person['full_name'])),
      MapEntry('Employee ID', value(record['employee_code'])),
      MapEntry('Account role', value(person['role'])),
      MapEntry('Account status', value(person['status'])),
      MapEntry('Employment status', value(record['employment_status'])),
      MapEntry('Joining date', value(record['joining_date'])),
      MapEntry('Date of birth', value(record['date_of_birth'])),
      MapEntry('Branch', unitName(branches, record['branch_id'])),
      MapEntry('Department', unitName(departments, record['department_id'])),
      MapEntry('Designation', unitName(designations, record['designation_id'])),
      MapEntry('Mobile', value(record['phone'])),
      MapEntry('Address', value(record['address'])),
      MapEntry('Aadhaar', value(privateDetails['aadhaar'])),
      MapEntry('PAN', value(privateDetails['pan'])),
      MapEntry('PF / UAN', value(privateDetails['pf_number'])),
      MapEntry('ESI', value(privateDetails['esi_number'])),
      MapEntry('Insurance', value(privateDetails['insurance_number'])),
      MapEntry('Bank name', value(privateDetails['bank_name'])),
      MapEntry('Account holder', value(privateDetails['bank_holder'])),
      MapEntry('Bank account', privateDetails['bank_account']==null ? 'Not provided' : '•••• ${privateDetails['bank_account'].toString().length > 4 ? privateDetails['bank_account'].toString().substring(privateDetails['bank_account'].toString().length - 4) : privateDetails['bank_account']}'),
      MapEntry('IFSC', value(privateDetails['bank_ifsc'])),
      MapEntry('Bank branch', value(privateDetails['bank_branch'])),
    ];
  }

  Future<void> exportEmployeeDetailsPdf(Map<String, dynamic> person) async {
    final record = person['employee_records'] is Map
        ? person['employee_records'] as Map : <String, dynamic>{};
    final assignedCode = record['employee_code']?.toString().trim() ?? '';
    if (assignedCode.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Admin must assign an Employee ID before downloading this PDF.')));
      }
      return;
    }
    String display(Object? item) => item == null || item.toString().trim().isEmpty
        ? 'Not provided' : item.toString();
    Map<String, dynamic> privateDetails;
    try {
      privateDetails = await loadEmployeePrivateDetails(person['id'].toString());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Private details unavailable: ${smartHrErrorMessage(e)}')));
      }
      return;
    }
    final fields = employeeDetailFields(person, privateDetails);
    try {
      final doc = pw.Document();
      doc.addPage(pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(36),
        footer: SmartHrPdfStyle.footer,
        build: (_) => [
          SmartHrPdfStyle.header('Employee Details'),
          pw.SizedBox(height: 8),
          pw.Text('Confidential HR record | Generated ${DateTime.now().toLocal().toString().substring(0, 16)}',
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
          pw.SizedBox(height: 18),
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: SmartHrPdfStyle.border),
              borderRadius: pw.BorderRadius.circular(6),
            ),
            child: pw.Row(children: [
              pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                pw.Text('EMPLOYEE', style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
                pw.Text(display(person['full_name']), style: pw.TextStyle(
                  fontSize: 15, fontWeight: pw.FontWeight.bold, color: SmartHrPdfStyle.navy)),
              ])),
              pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
                pw.Text('EMPLOYEE ID', style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
                pw.Text(display(record['employee_code']), style: pw.TextStyle(
                  fontSize: 12, fontWeight: pw.FontWeight.bold, color: SmartHrPdfStyle.navy)),
              ]),
            ]),
          ),
          pw.SizedBox(height: 14),
          for (final group in <MapEntry<String, List<MapEntry<String, String>>>>[
            MapEntry('Personal details', fields.sublist(0, 4) + fields.sublist(6, 7) + fields.sublist(10, 12)),
            MapEntry('Employment details', fields.sublist(4, 6) + fields.sublist(7, 10)),
            MapEntry('Identity and benefits', fields.sublist(12, 17)),
            MapEntry('Bank and payroll', fields.sublist(17)),
          ]) ...[
            SmartHrPdfStyle.section(group.key),
            pw.SizedBox(height: 5),
            SmartHrPdfStyle.listTable(
              headers: ['Field', 'Details'],
              rows: group.value.map((f) => [f.key, f.value]).toList(),
              columnWidths: {0: const pw.FlexColumnWidth(2), 1: const pw.FlexColumnWidth(3)},
            ),
            pw.SizedBox(height: 12),
          ],
          pw.SizedBox(height: 4),
          pw.Text('This document reflects the employee information currently available to HR.',
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
        ],
      ));
      final bytes = await doc.save();
      await Printing.layoutPdf(onLayout: (_) async => bytes,
        name: 'SmartHr_Employee_${safeEmployeeCodeFilename(assignedCode)}.pdf');
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Employee PDF could not be generated: ${smartHrErrorMessage(e)}')));
    }
  }

  Future<void> viewProfile(Map<String, dynamic> person) async {
    final record = person['employee_records'] is Map
        ? person['employee_records'] as Map
        : <String, dynamic>{};
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(person['full_name']?.toString() ?? 'Employee profile'),
        content: SizedBox(
          width: 850,
          child: FutureBuilder<Map<String, dynamic>>(
            future: loadEmployeePrivateDetails(person['id'].toString()),
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const SizedBox(height: 120,
                  child: Center(child: CircularProgressIndicator()));
              }
              if (snapshot.hasError) {
                return Text('Private details could not be loaded. '
                  'Check HR access permissions: ${snapshot.error}');
              }
              final details = snapshot.data ?? <String, dynamic>{};
              final fields = employeeDetailFields(person, details);
              Widget section(String title, IconData icon, List<MapEntry<String,String>> values) =>
                Card(elevation:0,color:Theme.of(context).colorScheme.surfaceContainerLow,
                 child:Padding(padding:const EdgeInsets.all(16),child:Column(
                  crossAxisAlignment:CrossAxisAlignment.start,children:[
                   Row(children:[Icon(icon,size:20),const SizedBox(width:8),Text(title,style:const TextStyle(fontWeight:FontWeight.bold,fontSize:16))]),
                   const Divider(),
                   for(final f in values) _profileField(f.key,f.value),
                  ])));
              return SizedBox(height:MediaQuery.sizeOf(context).height*0.66,
               child:SingleChildScrollView(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Center(child:FutureBuilder<String?>(future:employeePhotoUrl(details),builder:(context,photo){final url=photo.data;return CircleAvatar(radius:42,backgroundImage:url!=null?NetworkImage(url):null,child:url==null?const Icon(Icons.person_outline,size:42):null);})),
                const SizedBox(height:12),
                LayoutBuilder(builder:(context,c){
                 final sections=[
                  section('Personal details',Icons.person_outline,[fields[0],fields[6],fields[10],fields[11]]),
                  section('Employment',Icons.work_outline,fields.sublist(1,6)+fields.sublist(7,10)),
                  section('Identity & benefits',Icons.badge_outlined,fields.sublist(12,17)),
                  section('Bank & payroll',Icons.account_balance_outlined,fields.sublist(17)),
                 ];
                 return Wrap(spacing:12,runSpacing:12,children:[for(final widget in sections)SizedBox(width:c.maxWidth>650?(c.maxWidth-16)/2:c.maxWidth,child:widget)]);
                }),
               ])));

            },
          ),
        ),
        actions: [
          if (widget.canManageHrLetters)
            TextButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => HrLettersPage(admin: true, employeeId: person['id'].toString()))), child: const Text('HR Letter History')),
          TextButton.icon(
            onPressed: () async {
              String value(Object? v) => v == null || v.toString().trim().isEmpty
                  ? 'Not set' : v.toString();
              final summary = [
                'Employee: ${value(person['full_name'])}',
                'Employee ID: ${value(record['employee_code'])}',
                'Employment status: ${value(record['employment_status'])}',
                'Joining date: ${value(record['joining_date'])}',
                'Branch: ${unitName(branches, record['branch_id'])}',
                'Department: ${unitName(departments, record['department_id'])}',
                'Designation: ${unitName(designations, record['designation_id'])}',
              ].join('\n');
              await Clipboard.setData(ClipboardData(text: summary));
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Employee summary copied')),
              );
            },
            icon: const Icon(Icons.copy_outlined),
            label: const Text('Copy summary'),
          ),
          TextButton.icon(
            onPressed: () => exportEmployeeDetailsPdf(person),
            icon: const Icon(Icons.picture_as_pdf_outlined),
            label: const Text('Download PDF'),
          ),
          TextButton.icon(
            onPressed: () {
              Navigator.pop(context);
              configureWeeklyOff(person);
            },
            icon: const Icon(Icons.event_repeat),
            label: const Text('Weekly off'),
          ),
          TextButton.icon(
            onPressed: () {
              Navigator.pop(context);
              documents(person);
            },
            icon: const Icon(Icons.folder_outlined),
            label: const Text('Documents'),
          ),
          TextButton.icon(
            onPressed: () { Navigator.pop(context); editPersonalDetails(person); },
            icon: const Icon(Icons.manage_accounts_outlined),
            label: const Text('Edit personal details'),
          ),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
          FilledButton.icon(
            onPressed: () {
              Navigator.pop(context);
              edit(person);
            },
            icon: const Icon(Icons.edit_outlined),
            label: const Text('Edit'),
          ),
        ],
      ),
    );
  }

  Widget _profileField(String label, Object? value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
        Text(value == null || value.toString().trim().isEmpty ? 'Not set' : value.toString()),
      ],
    ),
  );

  Future<void> editPersonalDetails(Map<String, dynamic> person) async {
    final userId = person['id'].toString();
    final record = person['employee_records'] is Map
        ? person['employee_records'] as Map : <String, dynamic>{};
    Map<String, dynamic> current;
    try {
      current = await loadEmployeePrivateDetails(userId);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to load identity details: ${smartHrErrorMessage(e)}')));
      }
      return;
    }
    final keys = ['phone', 'address', 'aadhaar', 'pan',
      'pf_number', 'esi_number', 'insurance_number',
      'bank_name', 'bank_holder', 'bank_account', 'bank_ifsc', 'bank_branch'];
    final labels = ['Mobile', 'Address', 'Aadhaar', 'PAN',
      'PF / UAN', 'ESI', 'Insurance', 'Bank name', 'Account holder name',
      'Account number', 'IFSC code', 'Bank branch'];
    final controllers = <String, TextEditingController>{
      for (final key in keys)
        key: TextEditingController(text: (key == 'phone' || key == 'address'
          ? record[key] : current[key])?.toString() ?? ''),
    };
    bool busy = false;
    if (!mounted) return;
    try {
      await showDialog<void>(context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: const Text('Edit employee personal details'),
            content: SizedBox(width: 460, child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text('Authorized HR/Admin changes. Employee cannot edit submitted details.'),
                const SizedBox(height: 12),
                for (var i = 0; i < keys.length; i++)
                  Padding(padding: const EdgeInsets.only(bottom: 12),
                    child: SmartHrKeyboardField(controller: controllers[keys[i]],
                      enabled: !busy,
                      decoration: InputDecoration(labelText: labels[i],
                        border: const OutlineInputBorder()))),
              ]),
            )),
            actions: [
              TextButton(onPressed: busy ? null : () => Navigator.pop(dialogContext),
                child: const Text('Cancel')),
              FilledButton(
                onPressed: busy ? null : () async {
                  update(() => busy = true);
                  var personalSaved = false;
                  try {
                    await client.rpc('hr_update_employee_personal_details',
                      params: {
                        'p_user_id': userId,
                        for (final key in keys.take(7))
                          'p_$key': controllers[key]!.text.trim(),
                      });
                    personalSaved = true;
                    await client.rpc('hr_update_employee_bank_details',params:{
                      'p_user_id':userId,
                      for(final key in keys.skip(7)) 'p_$key':controllers[key]!.text.trim(),
                    });
                    if (dialogContext.mounted) Navigator.pop(dialogContext);
                    await load();
                    if (mounted) {
                      ScaffoldMessenger.of(this.context).showSnackBar(
                      const SnackBar(content: Text('Employee details updated')));
                    }
                  } catch (e) {
                    if (personalSaved && mounted) {
                      await load();
                    }
                    if (dialogContext.mounted) {
                      final prefix = personalSaved
                          ? 'Personal details saved, but bank details failed: '
                          : 'Update failed: ';
                      ScaffoldMessenger.of(dialogContext)
                      .showSnackBar(SnackBar(content: Text('$prefix${smartHrErrorMessage(e)}')));
                    }
                  } finally {
                    if (dialogContext.mounted) update(() => busy = false);
                  }
                },
                child: Text(busy ? 'Saving...' : 'Save changes'),
              ),
            ],
          ),
        ),
      );
    } finally {
      smarthrDisposeLater(controllers.values);
    }
  }

  Future<void> edit(Map<String, dynamic> person) async {
    final record = person['employee_records'] is Map
        ? Map<String, dynamic>.from(person['employee_records'])
        : <String, dynamic>{};
    final code =
        TextEditingController(text: record['employee_code']?.toString() ?? '');
    DateTime? joining =
        DateTime.tryParse(record['joining_date']?.toString() ?? '');
    DateTime? dateOfBirth = DateTime.tryParse(record['date_of_birth']?.toString() ?? '');
    String status = record['employment_status']?.toString() ?? 'onboarding';
    String? branch = record['branch_id']?.toString();
    String? department = record['department_id']?.toString();
    String? designation = record['designation_id']?.toString();
    bool saving = false;
    if (!mounted) return;
    await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
              builder: (context, update) => AlertDialog(
                title: Text('Employee: ${person['full_name'] ?? 'Unnamed'}'),
                content: SingleChildScrollView(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                  SmartHrKeyboardField(
                      controller: code,
                      maxLength: 32,
                      decoration: const InputDecoration(
                          labelText: 'Employee code',
                          border: OutlineInputBorder())),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                      onPressed: saving
                          ? null
                          : () async {
                              final date = await showDatePicker(
                                  context: dialogContext,
                                  initialDate: joining ?? DateTime.now(),
                                  firstDate: DateTime(1980),
                                  lastDate: DateTime(2100));
                              if (date != null && dialogContext.mounted) update(() => joining = date);
                            },
                      icon: const Icon(Icons.event),
                      label: Text(joining == null
                          ? 'Select joining date'
                          : joining!.toIso8601String().substring(0, 10))),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: saving ? null : () async {
                      final now = DateTime.now();
                      final picked = await showDatePicker(
                        context: dialogContext,
                        initialDate: dateOfBirth ?? DateTime(now.year - 25, 1, 1),
                        firstDate: DateTime(1900), lastDate: now);
                      if (picked != null && dialogContext.mounted) update(() => dateOfBirth = picked);
                    },
                    icon: const Icon(Icons.cake_outlined),
                    label: Text(dateOfBirth == null ? 'Select date of birth' :
                      'DOB: ${dateOfBirth!.toIso8601String().substring(0, 10)}'),
                  ),
                  const SizedBox(height: 12),
                  ...[
                    ('Branch', branches, branch, (String? v) => update(() => branch = v)),
                    ('Department', departments, department, (String? v) => update(() => department = v)),
                    ('Designation', designations, designation, (String? v) => update(() => designation = v)),
                  ].map((field) => Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: DropdownButtonFormField<String>(
                      initialValue: field.$2.any((u) => u['id'].toString() == field.$3) ? field.$3 : null,
                      isExpanded: true,
                      decoration: InputDecoration(labelText: field.$1, border: const OutlineInputBorder()),
                      items: [
                        const DropdownMenuItem<String>(value: '', child: Text('Not assigned')),
                        ...field.$2.map((u) => DropdownMenuItem<String>(
                          value: u['id'].toString(), child: Text(u['name']?.toString() ?? '-'),
                        )),
                      ],
                      onChanged: saving ? null : field.$4,
                    ),
                  )),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                      initialValue: const [
                        'onboarding',
                        'active',
                        'on_leave',
                        'resigned',
                        'terminated'
                      ].contains(status)
                          ? status
                          : 'onboarding',
                      decoration: const InputDecoration(
                          labelText: 'Employment status',
                          border: OutlineInputBorder()),
                      items: const [
                        'onboarding',
                        'active',
                        'on_leave',
                        'resigned',
                        'terminated'
                      ]
                          .map(
                              (s) => DropdownMenuItem(value: s, child: Text(s)))
                          .toList(),
                      onChanged: saving
                          ? null
                          : (v) {
                              if (v != null) update(() => status = v);
                            }),
                ])),
                actions: [
                  TextButton(
                      onPressed:
                          saving ? null : () => Navigator.pop(dialogContext),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: saving
                          ? null
                          : () async {
                              update(() => saving = true);
                              var assignmentSaved = false;
                              try {
                                if (code.text.trim().length < 2) {
                                  throw Exception('Admin-assigned Employee ID is required (at least 2 characters).');
                                }
                                await client.rpc('hr_save_employee_assignment', params: {
                                  'p_user_id': person['id'],
                                  'p_employee_code': code.text.trim(),
                                  'p_joining_date': joining?.toIso8601String().substring(0, 10),
                                  'p_employment_status': status,
                                  'p_branch_id': (branch == null || branch!.isEmpty) ? null : branch,
                                  'p_department_id': (department == null || department!.isEmpty) ? null : department,
                                  'p_designation_id': (designation == null || designation!.isEmpty) ? null : designation,
                                });
                                assignmentSaved = true;
                                if (dateOfBirth != null) {
                                  await client.rpc('hr_set_employee_dob', params: {
                                    'p_user_id': person['id'],
                                    'p_dob': dateOfBirth!.toIso8601String().substring(0, 10),
                                  });
                                }
                                if (dialogContext.mounted) {
                                  Navigator.pop(dialogContext);
                                }
                                await load();
                              } catch (e) {
                                if (assignmentSaved && mounted) {
                                  await load();
                                }
                                if (dialogContext.mounted) {
                                  final prefix = assignmentSaved
                                      ? 'Assignment saved, but date of birth update failed: '
                                      : 'Save failed: ';
                                  ScaffoldMessenger.of(dialogContext)
                                      .showSnackBar(SnackBar(
                                          content: Text('$prefix${smartHrErrorMessage(e)}')));
                                }
                              } finally {
                                if (dialogContext.mounted) {
                                  update(() => saving = false);
                                }
                              }
                            },
                      child: Text(saving ? 'Saving...' : 'Save')),
                ],
              ),
            ));
    smarthrDisposeLater([code]);
  }

  String unitName(List<Map<String, dynamic>> units, dynamic id) {
    if (id == null) return 'Not assigned';
    for (final unit in units) {
      if (unit['id']?.toString() == id.toString()) {
        return unit['name']?.toString() ?? 'Unnamed';
      }
    }
    return 'Inactive / unavailable';
  }

  List<Map<String, dynamic>> get visiblePeople => people.where((p) {
        final record = p['employee_records'] is Map
            ? p['employee_records'] as Map
            : <String, dynamic>{};
        final label = '${p['full_name'] ?? ''} ${record['employee_code'] ?? ''}'.toLowerCase();
        final status = p['status'] == 'removed' ? 'removed' : (record['employment_status'] ?? 'onboarding');
        return label.contains(search) &&
            (statusFilter == 'all' || status == statusFilter) &&
            (branchFilter == 'all' || record['branch_id']?.toString() == branchFilter) &&
            (departmentFilter == 'all' || record['department_id']?.toString() == departmentFilter) &&
            (designationFilter == 'all' || record['designation_id']?.toString() == designationFilter) &&
            (!unassignedOnly || record['branch_id'] == null || record['department_id'] == null || record['designation_id'] == null);
      }).toList()
        ..sort((a, b) {
          if (sortBy == 'newest') return 0; // preserve server's newest-first order
          String name(Map<String, dynamic> p) =>
              (p['full_name'] ?? '').toString().toLowerCase();
          final cmp = name(a).compareTo(name(b));
          return sortBy == 'name_desc' ? -cmp : cmp;
        });

  Widget _directoryStatus(Map<String, dynamic> p) {
    final r = p['employee_records'] is Map ? p['employee_records'] as Map : {};
    final status = p['status'] == 'removed' ? 'removed' : (r['employment_status'] ?? 'onboarding').toString();
    final color = status == 'removed' ? const Color(0xFFB42318) : status == 'active' ? const Color(0xFF078A55) : const Color(0xFFB86A09);
    return Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5), decoration: BoxDecoration(color: color.withValues(alpha: .10), borderRadius: BorderRadius.circular(20)), child: Text(status.replaceAll('_', ' '), style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 12)));
  }

  Widget _directoryActions(Map<String, dynamic> p) => Row(mainAxisSize: MainAxisSize.min, children: [
    IconButton(tooltip: 'View employee', icon: const Icon(Icons.visibility_outlined), onPressed: () => viewProfile(p)),
    IconButton(tooltip: 'Edit employee', icon: const Icon(Icons.edit_outlined), onPressed: () => edit(p)),
    if (canRemoveEmployees && p['id'] != client.auth.currentUser?.id && p['status'] != 'removed')
      IconButton(tooltip: 'Remove employee and block login', icon: const Icon(Icons.person_remove_outlined, color: Colors.red), onPressed: () => removeEmployee(p)),
  ]);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Employees'), actions: [
      IconButton(tooltip: 'Bulk employee assignment', icon: const Icon(Icons.group_add_outlined), onPressed: loading ? null : bulkEmployeeAssignment),
      IconButton(tooltip: 'Bulk weekly off assignment', icon: const Icon(Icons.event_repeat), onPressed: loading ? null : bulkWeeklyOffAssignment),
      IconButton(tooltip: 'Bulk shift assignment', icon: const Icon(Icons.calendar_month_outlined), onPressed: loading ? null : _openBulkShiftAssignment),
      if (widget.canManageReports)
        IconButton(tooltip: 'Monthly attendance report', icon: const Icon(Icons.assessment_outlined), onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const HrAttendanceReportPage()))),
      IconButton(tooltip: 'Refresh', onPressed: load, icon: const Icon(Icons.refresh)),
    ]),
    body: loading ? const Center(child: CircularProgressIndicator()) : error != null ? Center(child: SelectableText(error!)) : LayoutBuilder(builder: (context, bounds) {
      final wide = bounds.maxWidth >= 1000;
      final fieldWidth = wide ? (bounds.maxWidth - 92) / 4 : bounds.maxWidth >= 600 ? (bounds.maxWidth - 68) / 2 : bounds.maxWidth - 56;
      return ListView(padding: const EdgeInsets.all(16), children: [
        const SmartHrSectionHeader(title: 'Employees', subtitle: 'Manage employee details, assignments and access', icon: Icons.groups_rounded),
        const SizedBox(height: 12),
        CorporateMetricStrip(items: [
          CorporateMetricItem('Total employees', '${people.length}', Icons.groups_rounded, const Color(0xFF0756B8)),
          CorporateMetricItem('Active accounts', '${people.where((p) => p['status'] == 'active').length}', Icons.verified_user_rounded, const Color(0xFF059C5D)),
          CorporateMetricItem('Onboarding', '${people.where((p) => p['status'] != 'removed' && (p['employee_records'] is! Map || p['employee_records']['employment_status'] == 'onboarding')).length}', Icons.person_add_alt_1, const Color(0xFFD48A0C)),
          CorporateMetricItem('Removed', '${people.where((p) => p['status'] == 'removed').length}', Icons.person_off_outlined, const Color(0xFF8646CB)),
        ]),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
              const Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.bolt_rounded, color: Color(0xFF0756B8)),
                SizedBox(width: 6),
                Text('Bulk Actions:', style: TextStyle(fontWeight: FontWeight.w800)),
              ]),
              FilledButton.icon(
                onPressed: bulkEmployeeAssignment,
                icon: const Icon(Icons.group_add_outlined, size: 18),
                label: const Text('Bulk assign'),
              ),
              OutlinedButton.icon(
                onPressed: bulkWeeklyOffAssignment,
                icon: const Icon(Icons.event_repeat, size: 18),
                label: const Text('Bulk weekly off'),
              ),
              OutlinedButton.icon(
                onPressed: _openBulkShiftAssignment,
                icon: const Icon(Icons.calendar_month_outlined, size: 18),
                label: const Text('Bulk shift'),
              ),
              if (canRemoveEmployees)
                OutlinedButton.icon(
                  onPressed: () => Navigator.push(context, MaterialPageRoute(
                    builder: (_) => const AdminUsersPage(openCreateOnStart: true),
                  )).then((_) { if (mounted) load(); }),
                  icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
                  label: const Text('Add HR / Manager'),
                ),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Filters', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          const SizedBox(height: 12),
          Wrap(spacing: 12, runSpacing: 12, children: [
                        SizedBox(
                          width: fieldWidth,
                          child: DropdownButtonFormField<String>(
                            key: ValueKey('Employment status-$filterVersion'),
                            initialValue: statusFilter,
                            isExpanded: true,
                            decoration: const InputDecoration(labelText: 'Employment status'),
                            items: const ['all','onboarding','active','on_leave','resigned','terminated','removed']
                              .map((s) => DropdownMenuItem(value: s, child: Text(s == 'all' ? 'All statuses' : s)))
                              .toList(),
                            onChanged: (v) => setState(() => statusFilter = v ?? 'all'),
                          ),
                        ),
                        SizedBox(
                          width: fieldWidth,
                          child: DropdownButtonFormField<String>(
                            key: ValueKey('Filter by branch-$filterVersion'),
                            initialValue: branches.any((u) => u['id'].toString() == branchFilter) ? branchFilter : 'all',
                            isExpanded: true,
                            decoration: const InputDecoration(labelText: 'Filter by branch', border: OutlineInputBorder()),
                            items: [
                              const DropdownMenuItem<String>(value: 'all', child: Text('All branches')),
                              ...branches.map((u) => DropdownMenuItem<String>(
                                value: u['id'].toString(), child: Text(u['name']?.toString() ?? '-'),
                              )),
                            ],
                            onChanged: (v) => setState(() => branchFilter = v ?? 'all'),
                          ),
                        ),
                        SizedBox(
                          width: fieldWidth,
                          child: DropdownButtonFormField<String>(
                            key: ValueKey('Filter by department-$filterVersion'),
                            initialValue: departments.any((u) => u['id'].toString() == departmentFilter) ? departmentFilter : 'all',
                            isExpanded: true,
                            decoration: const InputDecoration(labelText: 'Filter by department', border: OutlineInputBorder()),
                            items: [
                              const DropdownMenuItem<String>(value: 'all', child: Text('All departments')),
                              ...departments.map((u) => DropdownMenuItem<String>(
                                value: u['id'].toString(), child: Text(u['name']?.toString() ?? '-'),
                              )),
                            ],
                            onChanged: (v) => setState(() => departmentFilter = v ?? 'all'),
                          ),
                        ),
                        SizedBox(
                          width: fieldWidth,
                          child: DropdownButtonFormField<String>(
                            key: ValueKey('Filter by designation-$filterVersion'),
                            initialValue: designations.any((u) => u['id'].toString() == designationFilter) ? designationFilter : 'all',
                            isExpanded: true,
                            decoration: const InputDecoration(labelText: 'Filter by designation', border: OutlineInputBorder()),
                            items: [
                              const DropdownMenuItem<String>(value: 'all', child: Text('All designations')),
                              ...designations.map((u) => DropdownMenuItem<String>(
                                value: u['id'].toString(), child: Text(u['name']?.toString() ?? '-'),
                              )),
                            ],
                            onChanged: (v) => setState(() => designationFilter = v ?? 'all'),
                          ),
                        ),
          SizedBox(width: fieldWidth, child: DropdownButtonFormField<String>(key: ValueKey('sort-$filterVersion'), initialValue: sortBy, decoration: const InputDecoration(labelText: 'Sort employees'), items: const [DropdownMenuItem(value: 'newest', child: Text('Newest first')), DropdownMenuItem(value: 'name_asc', child: Text('Name A–Z')), DropdownMenuItem(value: 'name_desc', child: Text('Name Z–A'))], onChanged: (v) => setState(() => sortBy = v ?? 'newest'))),
          ]),
          SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Unassigned employees only'), value: unassignedOnly, onChanged: (v) => setState(() => unassignedOnly = v)),
          Align(alignment: Alignment.centerRight, child: TextButton.icon(onPressed: () => setState(() { statusFilter = 'all'; branchFilter = 'all'; departmentFilter = 'all'; designationFilter = 'all'; unassignedOnly = false; sortBy = 'newest'; search = ''; employeeSearchController.clear(); filterVersion++; }), icon: const Icon(Icons.filter_alt_off), label: const Text('Clear filters'))),
        ]))),
        const SizedBox(height: 12),
        SmartHrKeyboardField(controller: employeeSearchController, decoration: const InputDecoration(hintText: 'Search employee name or ID', prefixIcon: Icon(Icons.search), border: OutlineInputBorder()), onChanged: (v) => setState(() => search = v.trim().toLowerCase())),
        const SizedBox(height: 12),
        Text('Showing ${visiblePeople.length} of ${people.length} employees', style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        if (visiblePeople.isEmpty) const Card(child: Padding(padding: EdgeInsets.all(16), child: Center(child: Text('No employees match these filters')))),
        if (wide && visiblePeople.isNotEmpty) Card(child: LayoutBuilder(builder: (context, tableBounds) => SingleChildScrollView(scrollDirection: Axis.horizontal, child: ConstrainedBox(constraints: BoxConstraints(minWidth: tableBounds.maxWidth), child: DataTable(
          headingRowColor: WidgetStateProperty.all(const Color(0xFFE3EDFF)), columnSpacing: 20, headingRowHeight: 44, dataRowMinHeight: 48, dataRowMaxHeight: 56,
          columns: const [DataColumn(label: Text('Employee')), DataColumn(label: Text('Employee ID')), DataColumn(label: Text('Branch')), DataColumn(label: Text('Department')), DataColumn(label: Text('Designation')), DataColumn(label: Text('Status')), DataColumn(label: Text('Actions'))],
          rows: visiblePeople.map((p) { final r = p['employee_records'] is Map ? p['employee_records'] as Map : {}; return DataRow(cells: [
            DataCell(Row(mainAxisSize: MainAxisSize.min, children: [ProfileAvatar(key: ValueKey(p['id']), userId: p['id'].toString(), size: 30, refresh: _loadRequest), const SizedBox(width: 8), Text((p['full_name'] ?? 'Unnamed employee').toString())]), onTap: () => viewProfile(p)),
            DataCell(Text((r['employee_code'] ?? '—').toString())), DataCell(Text(unitName(branches, r['branch_id']))), DataCell(Text(unitName(departments, r['department_id']))), DataCell(Text(unitName(designations, r['designation_id']))), DataCell(_directoryStatus(p)), DataCell(_directoryActions(p)),
          ]); }).toList(),
        ))))),
        if (!wide) ...visiblePeople.map((p) { final r = p['employee_records'] is Map ? p['employee_records'] as Map : {}; return Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [ProfileAvatar(key: ValueKey(p['id']), userId: p['id'].toString(), size: 40, refresh: _loadRequest), const SizedBox(width: 10), Expanded(child: Text((p['full_name'] ?? 'Unnamed employee').toString(), style: const TextStyle(fontWeight: FontWeight.w700))), _directoryStatus(p)]),
          const SizedBox(height: 8), Text('Employee ID: ${r['employee_code'] ?? '—'}'), Text('${unitName(branches, r['branch_id'])} • ${unitName(departments, r['department_id'])}'), Text(unitName(designations, r['designation_id'])), Align(alignment: Alignment.centerRight, child: _directoryActions(p)),
        ]))); }),
      ]);
    }),
  );
}
