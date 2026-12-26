import 'package:flutter/material.dart';
import 'smarthr_dialog_utils.dart';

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
  final result = await showSmartHrGlassDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: SmartHrDialogHeader(
        icon: approve
            ? Icons.check_circle_outline_rounded
            : Icons.cancel_outlined,
        accent: color,
        title: '$verb $subject?',
        subtitle: 'Please verify before saving this decision',
      ),
      content: SmartHrDialogWidth(
        maxWidth: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              detail ?? 'This decision will immediately update the employee request.',
              style: TextStyle(
                fontSize: 14,
                color: Theme.of(context).brightness == Brightness.dark
                    ? const Color(0xFFE2E8F0)
                    : const Color(0xFF1E293B),
              ),
            ),
            const SizedBox(height: 12),
            SmartHrDialogNotice(
              icon: Icons.verified_user_outlined,
              accent: color,
              text: approve
                  ? 'Approved records are audited and trigger notifications.'
                  : 'Rejection notifies the employee and records your review.',
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          style: OutlinedButton.styleFrom(shape: const StadiumBorder()),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: color,
            foregroundColor: Colors.white,
            shape: const StadiumBorder(),
          ),
          onPressed: () => Navigator.pop(dialogContext, true),
          icon: Icon(approve ? Icons.check_rounded : Icons.close_rounded, size: 18),
          label: Text(verb),
        ),
      ],
    ),
  );
  return result == true;
}
