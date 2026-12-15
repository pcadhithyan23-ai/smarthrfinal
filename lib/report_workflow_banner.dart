import 'package:flutter/material.dart';

/// Read-only report workflow overview; responsive on phones and desktop.
class ReportWorkflowBanner extends StatelessWidget {
  final String title;
  final String description;
  final List<String> stages;
  final IconData icon;
  const ReportWorkflowBanner({super.key, required this.title,
    required this.description, required this.stages, required this.icon});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.055),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.16)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: scheme.primary, size: 23),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700)),
              const SizedBox(height: 3),
              Text(description, style: Theme.of(context).textTheme.bodySmall),
            ])),
        ]),
        const SizedBox(height: 12),
        Wrap(spacing: 7, runSpacing: 7, children: [
          for (var i = 0; i < stages.length; i++)
            Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(color: scheme.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: scheme.outlineVariant)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                CircleAvatar(radius: 10, backgroundColor: scheme.primary,
                  child: Text('${i + 1}', style: TextStyle(
                    color: scheme.onPrimary, fontSize: 10))),
                const SizedBox(width: 6), Text(stages[i],
                  style: Theme.of(context).textTheme.labelMedium),
              ])),
        ]),
      ]),
    );
  }
}
