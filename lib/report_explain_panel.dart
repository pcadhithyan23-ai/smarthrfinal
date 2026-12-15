import 'package:flutter/material.dart';

/// Compact, responsive guidance shared by the five HR reports.
/// This widget is read-only and never writes payroll or attendance data.
class ReportExplainPanel extends StatelessWidget {
  final String heading;
  final String summary;
  final List<String> steps;
  final String caution;
  const ReportExplainPanel({super.key, required this.heading,
    required this.summary, required this.steps, required this.caution});

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 12),
    child: ExpansionTile(
      initiallyExpanded: false,
      leading: const Icon(Icons.help_outline, color: Color(0xFF2563EB)),
      title: Text(heading, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(summary, maxLines: 2, overflow: TextOverflow.ellipsis),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      children: [
        for (var i = 0; i < steps.length; i++) Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(radius: 12, backgroundColor: const Color(0xFFE8F0FF),
              child: Text('${i + 1}', style: const TextStyle(fontSize: 11, color: Color(0xFF1D4ED8)))),
            const SizedBox(width: 10),
            Expanded(child: Text(steps[i])),
          ]),
        ),
        const SizedBox(height: 8),
        Container(width: double.infinity, padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xFFFFF7ED), borderRadius: BorderRadius.circular(8)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.info_outline, size: 18, color: Color(0xFF9A3412)),
            const SizedBox(width: 8),
            Expanded(child: Text(caution, style: const TextStyle(fontSize: 12))),
          ])),
      ],
    ),
  );
}
