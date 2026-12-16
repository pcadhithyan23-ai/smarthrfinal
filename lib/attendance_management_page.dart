import 'smarthr_theme.dart';
import 'corporate_module_ui.dart';
import 'package:flutter/material.dart';
import 'attendance_page.dart';
import 'attendance_corrections_page.dart';
import 'admin_manual_correction_page.dart';

/// Single navigation hub. Backend permissions remain enforced by Supabase.
class AttendanceManagementPage extends StatelessWidget {
  final String role;
  final bool? canManageOverride;
  const AttendanceManagementPage({
    super.key,
    required this.role,
    this.canManageOverride,
  });

  @override
  Widget build(BuildContext context) {
    final canManage = canManageOverride ?? (role == 'super_admin' || role == 'hr');
    void go(Widget page) => Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => page),
    );
    Widget item(IconData icon, String title, String subtitle,
      Color color, VoidCallback onTap) =>
      CorporateModuleTile(icon: icon, title: title,
        description: subtitle, accent: color, onTap: onTap);
    return Scaffold(
      appBar: AppBar(title: const Text('Attendance Management')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
      SmartHrReveal(delayMs: 70, child: const SmartHrSectionHeader(title: 'Attendance Management', subtitle: 'SmartHr • Workforce management', icon: Icons.fact_check_outlined)),
        const SizedBox(height: 18),
        const Text('Attendance workspace', style: TextStyle(
          fontSize: 20, fontWeight: FontWeight.w800, color: Color(0xFF10294B))),
        const SizedBox(height: 6),
        const Text('Manage your punches, requests and attendance records.',
          style: TextStyle(color: Color(0xFF60758F))),
        const SizedBox(height: 16),
        CorporateModuleGrid(children: [
          item(Icons.location_on_rounded, 'My Attendance',
            'GPS punch in/out and calendar records',
            const Color(0xFF0756B8),
            () => go(const AttendancePage())),
          item(Icons.fact_check_outlined, 'Correction Requests',
            canManage ? 'Review and approve employee correction requests'
              : 'Request a correction to your attendance',
            const Color(0xFF8A47CF),
            () => go(AttendanceCorrectionsPage(canReview: canManage))),
          if (canManage)
            item(Icons.edit_calendar_outlined, 'Manual Correction',
              'Employee-wise adjustments with recorded reasons',
              const Color(0xFF008F88),
              () => go(const AdminManualCorrectionPage())),
        ]),
        if (canManage) ...[
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF6E7),
              borderRadius: BorderRadius.circular(14)),
            child: const Row(children: [
              Icon(Icons.info_outline_rounded, color: Color(0xFFA76608)),
              SizedBox(width: 10),
              Expanded(child: Text(
                'Manual corrections are recorded separately from GPS punches and may require a reason according to server policy.',
                style: TextStyle(color: Color(0xFF795018), fontSize: 12))),
            ]),
          ),
        ],
      ]),
    );
  }
}
