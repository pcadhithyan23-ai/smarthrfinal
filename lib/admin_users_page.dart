import 'smarthr_dialog_utils.dart';
import 'smarthr_permissions.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Super Admin account approvals and role/user creation.
class AdminUsersPage extends StatefulWidget {
  final bool openCreateOnStart;
  const AdminUsersPage({super.key, this.openCreateOnStart = false});

  @override
  State<AdminUsersPage> createState() => _AdminUsersPageState();
}

class _AdminUsersPageState extends State<AdminUsersPage> {
  final db = Supabase.instance.client;
  final searchController = TextEditingController();
  bool loading = true;
  bool saving = false;
  bool _createOpened = false;
  String? error;
  String statusFilter = 'pending';
  String roleFilter = 'all';
  String search = '';
  List<Map<String, dynamic>> users = [];
  Map<String, List<String>> userModulesMap = {};
  bool modulePermissionsAvailable = true;

  @override
  void initState() {
    super.initState();
    refresh().then((_) {
      if (mounted && widget.openCreateOnStart && !_createOpened && error == null) {
        _createOpened = true;
        createUserDialog();
      }
    });
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    if (!mounted) return;
    setState(() { loading = true; error = null; });
    try {
      final currentId = db.auth.currentUser?.id;
      if (currentId == null) throw StateError('Sign in again.');
      final settled = await Future.wait<dynamic>([
        db.from('profiles').select('role,status').eq('id', currentId).maybeSingle(),
        db.from('profiles').select('id,full_name,role,status,created_at').order('created_at', ascending: false).limit(1000),
      ]);
      final actor = settled[0] as Map<String, dynamic>?;
      if (actor?['role'] != 'super_admin' || actor?['status'] != 'active') {
        throw StateError('Only an active Super Admin can manage user access.');
      }
      final nextModulesMap = <String, List<String>>{};
      var permsOk = true;
      try {
        final modsRes = await db.rpc('admin_list_user_modules');
        for (final row in (modsRes as List)) {
          if (row is! Map) continue;
          final uid = row['user_id']?.toString();
          final mods = row['modules'];
          if (uid != null && mods is List) {
            nextModulesMap[uid] = mods.map((e) => e.toString()).toList();
          }
        }
      } catch (e) {
        final raw = '$e';
        if (raw.contains('PGRST202') || raw.contains('Could not find')) {
          permsOk = false;
        }
      }
      final rows = settled[1] as List;
      if (mounted && db.auth.currentUser?.id == currentId) {
        setState(() {
          users = List<Map<String, dynamic>>.from(rows);
          userModulesMap = nextModulesMap;
          modulePermissionsAvailable = permsOk;
        });
      }
    } catch (e) {
      if (mounted) setState(() { error = smartHrErrorMessage(e); users = []; });
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Widget _buildModuleSelector({
    required String role,
    required Set<String> selectedModules,
    required void Function(void Function()) update,
    VoidCallback? onCustomized,
  }) {
    if (role == 'super_admin') {
      return const Padding(
        padding: EdgeInsets.only(top: 8),
        child: Text(
          'Super Admin automatically has access to all modules.',
          style: TextStyle(fontSize: 12, color: Color(0xFF536684)),
        ),
      );
    }
    if (role == 'employee') {
      return const Padding(
        padding: EdgeInsets.only(top: 8),
        child: Text(
          'Standard employee workspace (Attendance, Leave, OT, Payslips, Profile).',
          style: TextStyle(fontSize: 12, color: Color(0xFF536684)),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: Text(
              'Access options (${selectedModules.length} selected)',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
          ),
        ]),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: [
          ActionChip(
            label: const Text('HR defaults', style: TextStyle(fontSize: 11)),
            onPressed: () => update(() {
              selectedModules..clear()..addAll(defaultModulesForRole('hr'));
              onCustomized?.call();
            }),
          ),
          ActionChip(
            label: const Text('Manager defaults', style: TextStyle(fontSize: 11)),
            onPressed: () => update(() {
              selectedModules..clear()..addAll(defaultModulesForRole('manager'));
              onCustomized?.call();
            }),
          ),
          ActionChip(
            label: const Text('Select all', style: TextStyle(fontSize: 11)),
            onPressed: () => update(() {
              selectedModules..clear()..addAll(smartHrSelectableModules.map((m) => m.id));
              onCustomized?.call();
            }),
          ),
          ActionChip(
            label: const Text('Clear', style: TextStyle(fontSize: 11)),
            onPressed: () => update(() {
              selectedModules.clear();
              onCustomized?.call();
            }),
          ),
        ]),
        const SizedBox(height: 6),
        Container(
          constraints: const BoxConstraints(maxHeight: 220),
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFFD5DFEE)),
            borderRadius: BorderRadius.circular(10),
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final mod in smartHrSelectableModules)
                CheckboxListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  value: selectedModules.contains(mod.id),
                  onChanged: (v) => update(() {
                    if (v == true) {
                      selectedModules.add(mod.id);
                    } else {
                      selectedModules.remove(mod.id);
                    }
                    onCustomized?.call();
                  }),
                  title: Text(mod.label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  subtitle: Text(mod.description, style: const TextStyle(fontSize: 11)),
                ),
            ],
          ),
        ),
        if (!modulePermissionsAvailable)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text(
              'Note: Run PHASE122_USER_MODULE_ACCESS.sql in Supabase SQL Editor so custom HR/Manager options are enforced.',
              style: TextStyle(fontSize: 11, color: Colors.deepOrange),
            ),
          ),
      ],
    );
  }

  Future<bool> _saveUserModules(
    String userId,
    String role,
    List<String> modules,
  ) async {
    try {
      await db.rpc('admin_set_user_modules', params: {
        'p_user_id': userId,
        'p_modules': (role == 'hr' || role == 'manager') ? modules : null,
      });
      return true;
    } catch (e) {
      final raw = '$e';
      if (mounted) {
        final msg = (raw.contains('PGRST202') || raw.contains('Could not find'))
            ? 'Run PHASE122_USER_MODULE_ACCESS.sql in Supabase SQL Editor to save custom HR/Manager access options.'
            : 'Access modules save failed: ${smartHrErrorMessage(e)}';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      }
      return false;
    }
  }

  Future<void> createUserDialog() async {
    if (saving) return;
    final nameCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    String role = 'hr';
    String accountStatus = 'active';
    bool hidePassword = true;
    String? dialogError;
    final selectedModules = defaultModulesForRole(role).toSet();

    const roleLabels = <String, String>{
      'hr': 'HR',
      'manager': 'Manager',
      'employee': 'Employee',
      'super_admin': 'Super Admin',
    };

    final payload = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Row(children: [
            Icon(Icons.person_add_alt_1_outlined, color: Color(0xFF0756B8)),
            SizedBox(width: 10),
            Expanded(child: Text('Add New User (HR / Manager)')),
          ]),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Create a login account, choose role, and select exact module access options.',
                    style: TextStyle(fontSize: 12, color: Color(0xFF536684)),
                  ),
                  const SizedBox(height: 12),
                  SmartHrKeyboardField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Full name',
                      prefixIcon: Icon(Icons.person_outline),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SmartHrKeyboardField(
                    controller: emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Email address',
                      prefixIcon: Icon(Icons.email_outlined),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SmartHrKeyboardField(
                    controller: passCtrl,
                    obscureText: hidePassword,
                    decoration: InputDecoration(
                      labelText: 'Password (8+ characters)',
                      prefixIcon: const Icon(Icons.lock_outline),
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        tooltip: hidePassword ? 'Show password' : 'Hide password',
                        onPressed: () => update(() => hidePassword = !hidePassword),
                        icon: Icon(hidePassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: role,
                    decoration: const InputDecoration(
                      labelText: 'Role',
                      prefixIcon: Icon(Icons.badge_outlined),
                      border: OutlineInputBorder(),
                    ),
                    items: roleLabels.entries
                        .map((e) => DropdownMenuItem(
                              value: e.key,
                              child: Text('${e.value} (${e.key})'),
                            ))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        update(() {
                          role = v;
                          selectedModules
                            ..clear()
                            ..addAll(defaultModulesForRole(v));
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: accountStatus,
                    decoration: const InputDecoration(
                      labelText: 'Account status',
                      prefixIcon: Icon(Icons.verified_user_outlined),
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'active',
                        child: Text('active (can sign in immediately)'),
                      ),
                      DropdownMenuItem(
                        value: 'pending',
                        child: Text('pending (requires approval later)'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) update(() => accountStatus = v);
                    },
                  ),
                  _buildModuleSelector(
                    role: role,
                    selectedModules: selectedModules,
                    update: update,
                  ),
                  if (role == 'super_admin')
                    const Padding(
                      padding: EdgeInsets.only(top: 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.warning_amber_outlined,
                              size: 18, color: Color(0xFFB45309)),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Super Admin has full system access. Only grant this role to trusted administrators.',
                              style: TextStyle(fontSize: 12, color: Color(0xFFB45309)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (dialogError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(dialogError!,
                          style: const TextStyle(color: Colors.red, fontSize: 13)),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: () {
                final n = nameCtrl.text.trim();
                final em = emailCtrl.text.trim().toLowerCase();
                final pw = passCtrl.text;
                if (n.length < 2) {
                  update(() => dialogError = 'Enter a full name (at least 2 characters).');
                  return;
                }
                if (!em.contains('@') || !em.contains('.')) {
                  update(() => dialogError = 'Enter a valid email address.');
                  return;
                }
                if (pw.length < 8) {
                  update(() => dialogError = 'Password must be at least 8 characters.');
                  return;
                }
                if ((role == 'hr' || role == 'manager') && selectedModules.isEmpty) {
                  update(() => dialogError = 'Select at least 1 access module.');
                  return;
                }
                Navigator.pop(ctx, {
                  'full_name': n,
                  'email': em,
                  'password': pw,
                  'role': role,
                  'status': accountStatus,
                  'modules': selectedModules.toList(),
                });
              },
              icon: const Icon(Icons.person_add_outlined, size: 18),
              label: const Text('Create user'),
            ),
          ],
        ),
      ),
    );
    smarthrDisposeLater([nameCtrl, emailCtrl, passCtrl]);
    if (payload == null || !mounted) return;

    setState(() => saving = true);
    try {
      final apiBody = {
        'full_name': payload['full_name'],
        'email': payload['email'],
        'password': payload['password'],
        'role': payload['role'],
        'status': payload['status'],
      };
      final res = await db.functions.invoke('admin-create-user', body: apiBody);
      final data = res.data is Map ? Map<String, dynamic>.from(res.data as Map) : const <String, dynamic>{};
      final userId = data['user_id']?.toString() ?? '';
      if (userId.isEmpty) {
        throw StateError(data['message']?.toString() ?? 'Could not create account.');
      }
      // Also apply role & status via audited admin_set_user_access RPC under Super Admin session.
      try {
        await db.rpc('admin_set_user_access', params: {
          'p_user_id': userId,
          'p_role': payload['role'],
          'p_status': payload['status'],
        });
      } catch (rpcErr) {
        if (data['profile_updated'] != true) {
          rethrow;
        }
        assert(() {
          debugPrint('admin_set_user_access after create: $rpcErr');
          return true;
        }());
      }
      var modulesSaved = true;
      final createdRole = payload['role'].toString();
      if (createdRole == 'hr' || createdRole == 'manager') {
        modulesSaved = await _saveUserModules(
          userId,
          createdRole,
          List<String>.from(payload['modules'] as List),
        );
      }
      if (mounted) {
        setState(() {
          statusFilter = payload['status'] == 'active' ? 'active' : 'pending';
          roleFilter = 'all';
        });
        if (modulesSaved) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Created ${roleLabels[createdRole] ?? createdRole} account for ${payload['full_name']} (${payload['email']}).',
              ),
            ),
          );
        }
      }
      await refresh();
    } catch (e) {
      if (mounted) {
        final raw = '$e';
        String msg;
        if (raw.contains('NOT_FOUND') ||
            raw.contains('Requested function was not found') ||
            raw.contains('404')) {
          msg =
              'Deploy the admin-create-user Edge Function in Supabase Dashboard first (Edge Functions -> Deploy a new function).';
        } else if (raw.contains('already exists') || raw.contains('409')) {
          msg = 'An account with this email already exists.';
        } else {
          msg = smartHrErrorMessage(e);
        }
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> changeAccess(Map<String, dynamic> row) async {
    if (saving) return;
    final userId = row['id']?.toString() ?? '';
    final existingCustom = userModulesMap[userId];
    String role = row['role']?.toString() ?? 'employee';
    String status = row['status']?.toString() ?? 'pending';
    final selectedModules = (existingCustom ?? defaultModulesForRole(role)).toSet();
    bool customized = existingCustom != null;
    final userName = (row['full_name']?.toString().trim().isNotEmpty ?? false)
        ? row['full_name'].toString() : 'Unnamed employee';
    final chosen = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, update) => AlertDialog(
        title: const Row(children: [Icon(Icons.manage_accounts_outlined), SizedBox(width: 10), Expanded(child: Text('Review employee access'))]),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(userName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: role,
                decoration: const InputDecoration(labelText: 'Role'),
                items: const ['employee', 'manager', 'hr', 'super_admin']
                    .map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
                onChanged: (v) {
                  if (v != null) {
                    update(() {
                      role = v;
                      if (!customized) {
                        selectedModules
                          ..clear()
                          ..addAll(defaultModulesForRole(v));
                      }
                    });
                  }
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: status,
                decoration: const InputDecoration(labelText: 'Account status'),
                items: const ['pending', 'active', 'inactive']
                    .map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
                onChanged: (v) { if (v != null) update(() => status = v); },
              ),
              _buildModuleSelector(
                role: role,
                selectedModules: selectedModules,
                update: update,
                onCustomized: () => customized = true,
              ),
              const SizedBox(height: 12),
              const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.info_outline, size: 18), SizedBox(width: 8),
                Expanded(child: Text('Active accounts can sign in; inactive accounts cannot. Changes are audited. Your own Super Admin access is protected.', style: TextStyle(fontSize: 12))),
              ]),
            ],
          )),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: (role == 'hr' || role == 'manager') && selectedModules.isEmpty
                ? null
                : () => Navigator.pop(ctx, {
                    'role': role,
                    'status': status,
                    'modules': selectedModules.toList(),
                  }),
            child: const Text('Continue'),
          ),
        ],
      )),
    );
    if (chosen == null || !mounted) return;
    final chosenRole = chosen['role'].toString();
    final chosenStatus = chosen['status'].toString();
    final chosenModules = List<String>.from(chosen['modules'] as List);
    // UI guard against accidentally locking out the signed-in Super Admin.
    // The database RPC must independently enforce access controls.
    if (userId == db.auth.currentUser?.id &&
        (chosenRole != 'super_admin' || chosenStatus != 'active')) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('You cannot demote or deactivate your own Super Admin account.'),
      ));
      return;
    }
    final oldMods = existingCustom?.toSet();
    final newMods = chosenModules.toSet();
    final roleOrStatusChanged = chosenRole != row['role'] || chosenStatus != row['status'];
    final modulesChanged = (chosenRole == 'hr' || chosenRole == 'manager')
        ? (oldMods == null ||
            oldMods.length != newMods.length ||
            !oldMods.containsAll(newMods))
        : (oldMods != null);
    if (!roleOrStatusChanged && !modulesChanged) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(children: [
          Icon(Icons.verified_user_outlined),
          SizedBox(width: 10),
          Expanded(child: Text('Confirm access change')),
        ]),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(userName, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              const Text('Review the changes before saving:'),
              const SizedBox(height: 8),
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.badge_outlined),
                title: const Text('Role'),
                subtitle: Text('Current: ${row['role'] ?? 'employee'}'),
                trailing: Text(chosenRole),
              ),
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.shield_outlined),
                title: const Text('Account status'),
                subtitle: Text('Current: ${row['status'] ?? 'pending'}'),
                trailing: Text(chosenStatus),
              ),
              if (chosenRole == 'hr' || chosenRole == 'manager')
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.apps_outlined),
                  title: const Text('Access options'),
                  subtitle: Text(
                    chosenModules.join(', '),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Text('${chosenModules.length}'),
                ),
              if (chosenRole == 'super_admin' && row['role'] != 'super_admin')
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.warning_amber_outlined, size: 20),
                      SizedBox(width: 8),
                      Expanded(child: Text(
                        'Super Admin has the highest account management permissions. Only grant this role to trusted administrators.',
                      )),
                    ],
                  ),
                ),
              if (chosenStatus == 'inactive')
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text('Inactive accounts cannot sign in.'),
                ),
              const SizedBox(height: 8),
              const Text('This change is recorded in the audit log.',
                  style: TextStyle(fontSize: 12)),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.check_circle_outline),
            label: const Text('Confirm change'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => saving = true);
    try {
      if (roleOrStatusChanged) {
        await db.rpc('admin_set_user_access', params: {
          'p_user_id': row['id'],
          'p_role': chosenRole,
          'p_status': chosenStatus,
        });
      }
      var modulesOk = true;
      if (modulesChanged) {
        modulesOk = await _saveUserModules(userId, chosenRole, chosenModules);
      }
      if (mounted && modulesOk) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Access updated successfully.')),
        );
      }
      await refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Access update failed: ${smartHrErrorMessage(e)}')),
      );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  // A pending employee can be approved without changing their existing role.
  // The database RPC remains the authority for permissions and audit logging.
  Future<void> approvePending(Map<String, dynamic> row) async {
    if (saving || row['status'] != 'pending') return;
    final name = (row['full_name']?.toString().trim().isNotEmpty ?? false)
        ? row['full_name'].toString() : 'Unnamed employee';
    final approved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(children: [Icon(Icons.person_add_alt_1_outlined), SizedBox(width: 10), Expanded(child: Text('Approve employee?'))]),
        content: Text('Activate $name with their current role '
            '(${row['role'] ?? 'employee'})? This action is audited.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Approve')),
        ],
      ),
    );
    if (approved != true || !mounted) return;
    setState(() => saving = true);
    try {
      await db.rpc('admin_set_user_access', params: {
        'p_user_id': row['id'],
        'p_role': row['role'] ?? 'employee',
        'p_status': 'active',
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Employee approved.')),
      );
      }
      await refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Approval failed: ${smartHrErrorMessage(e)}')),
      );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  // Rejection uses the same audited RPC as approval; no direct table writes.
  Future<void> rejectPending(Map<String, dynamic> row) async {
    if (saving || row['status'] != 'pending') return;
    final displayName = (row['full_name']?.toString().trim().isNotEmpty ?? false)
        ? row['full_name'].toString() : 'Unnamed employee';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(children: [Icon(Icons.person_off_outlined), SizedBox(width: 10), Expanded(child: Text('Reject pending employee?'))]),
        content: Text('Mark $displayName as inactive? The account will not be approved. This action is audited.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error), child: const Text('Reject')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => saving = true);
    try {
      await db.rpc('admin_set_user_access', params: {
        'p_user_id': row['id'],
        'p_role': row['role'] ?? 'employee',
        'p_status': 'inactive',
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pending employee marked inactive.')),
      );
      }
      await refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Rejection failed: ${smartHrErrorMessage(e)}')),
      );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = users.where((u) {
      if (statusFilter != 'all' && u['status'] != statusFilter) return false;
      if (roleFilter != 'all' && u['role'] != roleFilter) return false;
      final query = search.toLowerCase().trim();
      return query.isEmpty ||
          (u['full_name']?.toString().toLowerCase().contains(query) ?? false) ||
          (u['id']?.toString().toLowerCase().contains(query) ?? false);
    }).toList();
    final pendingCount = users.where((u) => u['status'] == 'pending').length;
    final activeCount = users.where((u) => u['status'] == 'active').length;
    final inactiveCount = users.where((u) => u['status'] == 'inactive').length;
    return Scaffold(
      appBar: AppBar(title: const Text('Employee approvals'), actions: [
        IconButton(
          tooltip: 'Add HR / Manager / User',
          onPressed: loading || saving || error != null ? null : createUserDialog,
          icon: const Icon(Icons.person_add_alt_1_outlined),
        ),
        IconButton(tooltip: 'Refresh', onPressed: loading || saving ? null : refresh,
            icon: const Icon(Icons.refresh)),
      ]),
      body: Column(children: [
        Padding(padding: const EdgeInsets.all(12), child: Column(children: [
          SmartHrReveal(delayMs: 70, child: const SmartHrSectionHeader(title: 'Access & Approvals', subtitle: 'Add HR / Manager or review user access', icon: Icons.admin_panel_settings_outlined)),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              FilledButton.icon(
                onPressed: loading || saving || error != null ? null : createUserDialog,
                icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
                label: const Text('Add User (HR / Manager)'),
              ),
              TextButton.icon(
                onPressed: loading || saving ? null : () => setState(() { statusFilter = 'all'; roleFilter = 'all'; }),
                icon: const Icon(Icons.groups_outlined, size: 18),
                label: Text('View all (${users.length})'),
              ),
            ]),
          ),
          const SizedBox(height: 10),
          Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(children: [
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final item in [
              ('pending', pendingCount), ('active', activeCount),
              ('inactive', inactiveCount),
            ])
              ChoiceChip(
                label: Text('${item.$1.toUpperCase()} (${item.$2})'),
                selected: statusFilter == item.$1,
                onSelected: (_) => setState(() =>
                  statusFilter = statusFilter == item.$1 ? 'all' : item.$1),
              ),
          ]),
          const SizedBox(height: 10),
          const Align(alignment: Alignment.centerLeft, child: Text(
            'Review employee access. Changes are recorded in audit history.')) ,
          const SizedBox(height: 10),
          SmartHrKeyboardField(controller: searchController,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search), labelText: 'Search employee or ID',
              border: OutlineInputBorder()),
            onChanged: (v) => setState(() => search = v)),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: roleFilter,
            decoration: const InputDecoration(labelText: 'Filter by role',
                border: OutlineInputBorder()),
            items: const ['all', 'employee', 'manager', 'hr', 'super_admin']
                .map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
            onChanged: (v) { if (v != null) setState(() => roleFilter = v); },
          ),
          if (saving) const LinearProgressIndicator(),
        ]))),
      ])),
      const SizedBox(height: 12),

        Expanded(child: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null
            ? Center(child: Padding(padding: const EdgeInsets.all(20),
                child: Text(error!, textAlign: TextAlign.center)))
            : RefreshIndicator(onRefresh: refresh,
                child: ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: filtered.isEmpty ? 1 : filtered.length,
                  itemBuilder: (context, i) {
                    if (filtered.isEmpty) return const Card(child: Padding(padding: EdgeInsets.all(16), child: Column(children: [Icon(Icons.people_outline, size: 36, color: Color(0xFF0756B8)), SizedBox(height: 8), Text('No matching employees', style: TextStyle(fontWeight: FontWeight.w700)), SizedBox(height: 4), Text('Try another status or search term.')])));
                    final u = filtered[i];
                    final customMods = userModulesMap[u['id']?.toString()];
                    final modSummary = customMods == null
                        ? ''
                        : customMods.isEmpty
                            ? '\nAccess: None'
                            : '\nAccess (${customMods.length}): ${customMods.take(4).join(', ')}${customMods.length > 4 ? ' +${customMods.length - 4} more' : ''}';
                    return Card(margin: const EdgeInsets.only(bottom: 10), child: ListTile(
                      leading: CircleAvatar(child: Icon(u['status'] == 'active' ? Icons.verified_user_outlined : Icons.person_outline)),
                      title: Text(u['full_name']?.toString().isNotEmpty == true
                          ? u['full_name'].toString() : 'Unnamed employee'),
                      subtitle: Text('${u['role']} • ${u['status']}$modSummary'),
                      isThreeLine: modSummary.isNotEmpty,
                      trailing: u['status'] == 'pending'
                          ? Wrap( spacing: 2,
                              children: [
                                IconButton(
                                  tooltip: 'Approve employee',
                                  onPressed: saving ? null : () => approvePending(u),
                                  icon: const Icon(Icons.check_circle_outline),
                                ),
                                IconButton(
                                  tooltip: 'Reject pending employee',
                                  onPressed: saving ? null : () => rejectPending(u),
                                  icon: const Icon(Icons.cancel_outlined),
                                ),
                                IconButton(
                                  tooltip: 'Review role and status',
                                  onPressed: saving ? null : () => changeAccess(u),
                                  icon: const Icon(Icons.manage_accounts_outlined),
                                ),
                              ])
                          : const Icon(Icons.manage_accounts_outlined),
                      enabled: !saving,
                      onTap: () => changeAccess(u),
                    ));
                  },
                ),
              )),
      ]),
    );
  }
}
