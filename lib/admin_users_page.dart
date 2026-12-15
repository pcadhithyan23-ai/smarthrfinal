import 'smarthr_keyboard_field.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Super Admin account approvals. All mutations are enforced and audited by
/// the existing `admin_set_user_access` database RPC.
class AdminUsersPage extends StatefulWidget {
  const AdminUsersPage({super.key});

  @override
  State<AdminUsersPage> createState() => _AdminUsersPageState();
}

class _AdminUsersPageState extends State<AdminUsersPage> {
  final db = Supabase.instance.client;
  final searchController = TextEditingController();
  bool loading = true;
  bool saving = false;
  String? error;
  String statusFilter = 'pending';
  String roleFilter = 'all';
  String search = '';
  List<Map<String, dynamic>> users = [];

  @override
  void initState() {
    super.initState();
    refresh();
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
      final actor = await db.from('profiles')
          .select('role,status').eq('id', currentId).maybeSingle();
      if (actor?['role'] != 'super_admin' || actor?['status'] != 'active') {
        throw StateError('Only an active Super Admin can manage user access.');
      }
      final rows = await db.from('profiles')
          .select('id,full_name,role,status,created_at')
          .order('created_at', ascending: false);
      if (mounted && db.auth.currentUser?.id == currentId) {
        setState(() => users = List<Map<String, dynamic>>.from(rows));
      }
    } catch (e) {
      if (mounted) setState(() { error = smartHrErrorMessage(e); users = []; });
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> changeAccess(Map<String, dynamic> row) async {
    if (saving) return;
    String role = row['role']?.toString() ?? 'employee';
    String status = row['status']?.toString() ?? 'pending';
    final userName = (row['full_name']?.toString().trim().isNotEmpty ?? false)
        ? row['full_name'].toString() : row['id'].toString();
    final chosen = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, update) => AlertDialog(
        title: const Row(children: [Icon(Icons.manage_accounts_outlined), SizedBox(width: 10), Expanded(child: Text('Review employee access'))]),
        content: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(userName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: role,
              decoration: const InputDecoration(labelText: 'Role'),
              items: const ['employee', 'manager', 'hr', 'super_admin']
                  .map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
              onChanged: (v) { if (v != null) update(() => role = v); },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: status,
              decoration: const InputDecoration(labelText: 'Account status'),
              items: const ['pending', 'active', 'inactive']
                  .map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
              onChanged: (v) { if (v != null) update(() => status = v); },
            ),
            const SizedBox(height: 12),
            const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.info_outline, size: 18), SizedBox(width: 8),
              Expanded(child: Text('Active accounts can sign in; inactive accounts cannot. Changes are audited. Your own Super Admin access is protected.', style: TextStyle(fontSize: 12))),
            ]),
          ],
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, {
            'role': role, 'status': status,
          }), child: const Text('Continue')),
        ],
      )),
    );
    if (chosen == null || !mounted) return;
    // UI guard against accidentally locking out the signed-in Super Admin.
    // The database RPC must independently enforce access controls.
    if (row['id']?.toString() == db.auth.currentUser?.id &&
        (chosen['role'] != 'super_admin' || chosen['status'] != 'active')) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('You cannot demote or deactivate your own Super Admin account.'),
      ));
      return;
    }
    if (chosen['role'] == row['role'] && chosen['status'] == row['status']) return;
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
                trailing: Text(chosen['role'] ?? ''),
              ),
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.shield_outlined),
                title: const Text('Account status'),
                subtitle: Text('Current: ${row['status'] ?? 'pending'}'),
                trailing: Text(chosen['status'] ?? ''),
              ),
              if (chosen['role'] == 'super_admin' && row['role'] != 'super_admin')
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
              if (chosen['status'] == 'inactive')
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
      await db.rpc('admin_set_user_access', params: {
        'p_user_id': row['id'],
        'p_role': chosen['role'],
        'p_status': chosen['status'],
      });
      if (mounted) {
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
        ? row['full_name'].toString() : row['id'].toString();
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
        ? row['full_name'].toString() : row['id'].toString();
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
        IconButton(tooltip: 'Refresh', onPressed: loading || saving ? null : refresh,
            icon: const Icon(Icons.refresh)),
      ]),
      body: Column(children: [
        Padding(padding: const EdgeInsets.all(12), child: Column(children: [
          SmartHrReveal(delayMs: 70, child: const SmartHrSectionHeader(title: 'Access & Approvals', subtitle: 'Review registrations and manage employee access', icon: Icons.admin_panel_settings_outlined)),
          const SizedBox(height: 14),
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
                    return Card(margin: const EdgeInsets.only(bottom: 10), child: ListTile(
                      leading: CircleAvatar(child: Icon(u['status'] == 'active' ? Icons.verified_user_outlined : Icons.person_outline)),
                      title: Text(u['full_name']?.toString().isNotEmpty == true
                          ? u['full_name'].toString() : u['id'].toString()),
                      subtitle: Text('${u['role']} • ${u['status']}'),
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
