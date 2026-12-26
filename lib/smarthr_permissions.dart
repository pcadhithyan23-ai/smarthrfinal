import 'package:supabase_flutter/supabase_flutter.dart';

class SmartHrModuleDef {
  final String id;
  final String label;
  final String description;
  final bool isManagement;

  const SmartHrModuleDef({
    required this.id,
    required this.label,
    required this.description,
    required this.isManagement,
  });
}

/// Canonical SmartHr module catalog shared across Dashboard navigation and
/// Super Admin user permission selection.
const List<SmartHrModuleDef> smartHrSelectableModules = [
  SmartHrModuleDef(
    id: 'Employees',
    label: 'Employees',
    description: 'Directory, bulk assign, weekly off & employee documents',
    isManagement: true,
  ),
  SmartHrModuleDef(
    id: 'Organization',
    label: 'Organization',
    description: 'Branches, departments, designations & GPS geofence',
    isManagement: true,
  ),
  SmartHrModuleDef(
    id: 'Attendance Management',
    label: 'Attendance Management',
    description: 'Team punches, approve corrections & manual punch out',
    isManagement: true,
  ),
  SmartHrModuleDef(
    id: 'Leave',
    label: 'Leave',
    description: 'Review & approve/reject employee leave requests',
    isManagement: true,
  ),
  SmartHrModuleDef(
    id: 'Comp Off',
    label: 'Comp Off',
    description: 'Balance overview, manual adjustments & reports',
    isManagement: true,
  ),
  SmartHrModuleDef(
    id: 'OT',
    label: 'OT',
    description: 'Review OT requests & assign Comp Off credits',
    isManagement: true,
  ),
  SmartHrModuleDef(
    id: 'Shifts',
    label: 'Shifts',
    description: 'Create shifts & assign daily/recurring schedules',
    isManagement: true,
  ),
  SmartHrModuleDef(
    id: 'Holidays',
    label: 'Holidays',
    description: 'Manage company holiday calendar',
    isManagement: true,
  ),
  SmartHrModuleDef(
    id: 'Reports',
    label: 'Reports',
    description: 'Attendance reports, exceptions & payroll readiness',
    isManagement: true,
  ),
  SmartHrModuleDef(
    id: 'Payroll',
    label: 'Payroll',
    description: 'Salary structures, generate/approve payroll & payouts',
    isManagement: true,
  ),
  SmartHrModuleDef(
    id: 'HR Letters',
    label: 'HR Letters',
    description: 'Issue & manage employee HR letters',
    isManagement: true,
  ),
  SmartHrModuleDef(
    id: 'Helpdesk',
    label: 'Helpdesk',
    description: 'Respond to & manage employee support tickets',
    isManagement: true,
  ),
  SmartHrModuleDef(
    id: 'Announcements & Events',
    label: 'Announcements & Events',
    description: 'Publish announcements & upcoming company events',
    isManagement: true,
  ),
  SmartHrModuleDef(
    id: 'Timesheets',
    label: 'Timesheets',
    description: 'Log & review project work hours',
    isManagement: false,
  ),
  SmartHrModuleDef(
    id: 'Payslips',
    label: 'My Payslips',
    description: 'View & download own approved monthly payslips',
    isManagement: false,
  ),
  SmartHrModuleDef(
    id: 'Profile',
    label: 'My Profile',
    description: 'View & manage own employee profile',
    isManagement: false,
  ),
  SmartHrModuleDef(
    id: 'My HR Letters',
    label: 'My HR Letters',
    description: 'View & reply to own issued HR letters',
    isManagement: false,
  ),
];

const List<String> _superAdminDefaultModules = [
  'Attendance Management',
  'Leave',
  'Shifts',
  'OT',
  'Timesheets',
  'Holidays',
  'Payroll',
  'Comp Off',
  'Employees',
  'User Approvals',
  'Organization',
  'Reports',
  'Auto Reports',
  'HR Letters',
  'Email',
  'Helpdesk',
  'Announcements & Events',
  'Audit Logs',
];

const List<String> _hrDefaultModules = [
  'Attendance Management',
  'Leave',
  'Shifts',
  'OT',
  'Timesheets',
  'Holidays',
  'Payroll',
  'Comp Off',
  'Employees',
  'Organization',
  'Reports',
  'Auto Reports',
  'HR Letters',
  'Email',
  'Helpdesk',
  'Announcements & Events',
];

const List<String> _managerPresetModules = [
  'Attendance Management',
  'Leave',
  'OT',
  'Timesheets',
  'Holidays',
  'Announcements & Events',
];

const List<String> _employeeDefaultModules = [
  'Attendance Management',
  'Leave',
  'OT',
  'Timesheets',
  'Holidays',
  'Payslips',
  'My HR Letters',
  'Helpdesk',
  'Announcements & Events',
  'Profile',
];

const List<String> _orderedDashboardModules = [
  'Attendance Management',
  'Leave',
  'Shifts',
  'OT',
  'Timesheets',
  'Holidays',
  'Payroll',
  'Payslips',
  'Comp Off',
  'Employees',
  'User Approvals',
  'Organization',
  'Reports',
  'Auto Reports',
  'HR Letters',
  'My HR Letters',
  'Email',
  'Helpdesk',
  'Announcements & Events',
  'Profile',
  'Audit Logs',
];

List<String> orderDashboardModules(Iterable<String> modules) {
  final present = modules.toSet();
  final ordered = _orderedDashboardModules.where(present.contains).toList();
  for (final m in modules) {
    if (!ordered.contains(m)) ordered.add(m);
  }
  return ordered;
}

List<String> defaultModulesForRole(String role) => switch (role) {
      'super_admin' => List<String>.from(_superAdminDefaultModules),
      'hr' => List<String>.from(_hrDefaultModules),
      'manager' => List<String>.from(_managerPresetModules),
      _ => List<String>.from(_employeeDefaultModules),
    };

List<String> resolveDashboardModules(String role, List<String>? customModules) {
  if (role == 'super_admin') return List<String>.from(_superAdminDefaultModules);
  if (customModules == null) return defaultModulesForRole(role);
  final selected = customModules
      .where((m) => m != 'User Approvals' && m != 'Audit Logs')
      .toSet();
  return _orderedDashboardModules.where(selected.contains).toList();
}

/// Returns whether the signed-in account has management / admin permission
/// on [module] (considering both custom Super Admin overrides and role defaults).
bool canManageModule(
  String role,
  List<String>? customModules,
  String module,
) {
  if (role == 'super_admin') return true;
  if (module == 'User Approvals' || module == 'Audit Logs') return false;
  if (role != 'hr' && role != 'manager') return false;
  if (customModules != null) return customModules.contains(module);
  if (role == 'hr') return _hrDefaultModules.contains(module);
  // Manager without custom overrides stays read-only on HR/approval mutations.
  return false;
}

Future<List<String>?> fetchMyCustomModules(SupabaseClient db) async {
  try {
    final result = await db.rpc('get_my_modules');
    if (result == null) return null;
    if (result is List) {
      return result.map((e) => e.toString()).toList();
    }
    return null;
  } catch (_) {
    // Migration Phase 122 not applied yet; keep role defaults smoothly.
    return null;
  }
}
