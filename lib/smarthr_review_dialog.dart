import 'package:flutter/material.dart';

/// Shared, accessible confirmation dialog for HR review decisions.
/// Returns false when dismissed, cancelled or when the user declines.
Future<bool> confirmSmartHrReview(
  BuildContext context, {
  required String subject,
  required bool approve,
  String? detail,
}) async {
  final color = approve ? const Color(0xFF087F69) : const Color(0xFFB42332);
  final verb = approve ? 'Approve' : 'Reject';
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: Row(children: [
        Icon(approve ? Icons.check_circle_outline : Icons.cancel_outlined, color: color),
        const SizedBox(width: 10),
        Expanded(child: Text('$verb $subject?', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
      ]),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(detail ?? 'This decision will update the employee request.'),
        const SizedBox(height: 12),
        Text('Please verify the request before continuing.',
            style: TextStyle(color: Theme.of(dialogContext).colorScheme.onSurfaceVariant, fontSize: 12)),
      ]),
      actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      actions: [
        OutlinedButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: color, foregroundColor: Colors.white),
          onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(verb),
        ),
      ],
    ),
  );
  return result == true;
}
