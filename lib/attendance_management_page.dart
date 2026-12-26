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
        Text('Attendance workspace', style: TextStyle(
          fontSize: 20, fontWeight: FontWeight.w800, color: SmartHrTheme.inkColor(context))),
        const SizedBox(height: 6),
        Text('Manage your punches, requests and attendance records.',
          style: TextStyle(color: SmartHrTheme.mutedInk(context))),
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
              color: SmartHrTheme.isDark(context)
                  ? const Color(0xFF2D2312)
                  : const Color(0xFFFFF6E7),
              border: Border.all(
                color: SmartHrTheme.isDark(context)
                    ? const Color(0xFF785118)
                    : const Color(0xFFFDE68A),
              ),
              borderRadius: BorderRadius.circular(16)),
            child: Row(children: [
              Icon(Icons.info_outline_rounded,
                color: SmartHrTheme.isDark(context)
                    ? const Color(0xFFFBBF24)
                    : const Color(0xFFA76608)),
              const SizedBox(width: 10),
              Expanded(child: Text(
                'Manual corrections are recorded separately from GPS punches and may require a reason according to server policy.',
                style: TextStyle(
                  color: SmartHrTheme.isDark(context)
                      ? const Color(0xFFFDE68A)
                      : const Color(0xFF795018),
                  fontSize: 12))),
            ]),
          ),
        ],
      ]),
    );
  }
}
