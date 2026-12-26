import 'package:flutter/material.dart';
import 'smarthr_dialog_utils.dart';
import 'smarthr_theme.dart';

/// Displays an interactive frosted-glass one-time announcement & event popup.
/// Returns `'view_all'` if the user chooses to open the full Announcements page.
Future<String?> showSmartHrAnnouncementPopup(
  BuildContext context, {
  required List<Map<String, dynamic>> items,
}) {
  if (items.isEmpty) return Future.value(null);
  return showSmartHrGlassDialog<String>(
    context: context,
    barrierDismissible: true,
    builder: (_) => _SmartHrAnnouncementPopupDialog(items: items),
  );
}

class _SmartHrAnnouncementPopupDialog extends StatefulWidget {
  final List<Map<String, dynamic>> items;
  const _SmartHrAnnouncementPopupDialog({required this.items});

  @override
  State<_SmartHrAnnouncementPopupDialog> createState() =>
      _SmartHrAnnouncementPopupDialogState();
}

class _SmartHrAnnouncementPopupDialogState
    extends State<_SmartHrAnnouncementPopupDialog> {
  int _index = 0;

  static String _formatDate(dynamic raw) {
    final dt = DateTime.tryParse('$raw')?.toLocal();
    if (dt == null) return '';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${dt.day} ${months[dt.month - 1]} ${dt.year}';
  }

  static String _formatTime(dynamic raw) {
    final parts = '${raw ?? ''}'.trim().split(':');
    if (parts.length < 2) return '';
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null) return '';
    final suffix = h >= 12 ? 'PM' : 'AM';
    final h12 = h % 12 == 0 ? 12 : h % 12;
    return '$h12:${m.toString().padLeft(2, '0')} $suffix';
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.items[_index];
    final isEvent = '${item['item_type'] ?? ''}' == 'event';
    final title = '${item['title'] ?? 'Company Update'}'.trim();
    final message = '${item['message'] ?? ''}'.trim();
    final postedDate = _formatDate(item['created_at']);
    final expiresDate = _formatDate(item['expires_at']);
    final eventDate = _formatDate(item['event_date']);
    final eventTime = _formatTime(item['event_time']);
    final venue = '${item['venue'] ?? ''}'.trim();
    final total = widget.items.length;

    final accent = isEvent ? const Color(0xFF6D28D9) : const Color(0xFF0756B8);
    final headerColors = isEvent
        ? const [Color(0xFF14286D), Color(0xFF4F46E5), Color(0xFF7C3AED)]
        : const [Color(0xFF062554), Color(0xFF0756B8), Color(0xFF009490)];

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      elevation: 0,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 460,
          maxHeight: MediaQuery.sizeOf(context).height * 0.9,
        ),
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xFCFFFFFF),
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: const Color(0xFFD6E4FA), width: 1.4),
            boxShadow: const [
              BoxShadow(
                color: Color(0x3B061D42),
                blurRadius: 34,
                offset: Offset(0, 18),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Flagship Gradient Header
              Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: headerColors,
                  ),
                ),
                child: Stack(
                  children: [
                    Positioned(
                      right: -28,
                      top: -28,
                      child: Container(
                        width: 120,
                        height: 120,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white.withValues(alpha: 0.09),
                        ),
                      ),
                    ),
                    Positioned(
                      left: -20,
                      bottom: -36,
                      child: Container(
                        width: 88,
                        height: 88,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white.withValues(alpha: 0.07),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 18, 14, 18),
                      child: Row(
                        children: [
                          Container(
                            width: 46,
                            height: 46,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(15),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.30),
                              ),
                            ),
                            child: Icon(
                              isEvent
                                  ? Icons.event_available_rounded
                                  : Icons.campaign_rounded,
                              color: Colors.white,
                              size: 25,
                            ),
                          ),
                          const SizedBox(width: 13),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 7,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 9,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.white
                                            .withValues(alpha: 0.22),
                                        borderRadius: BorderRadius.circular(999),
                                      ),
                                      child: Text(
                                        isEvent
                                            ? 'COMPANY EVENT'
                                            : 'ANNOUNCEMENT',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 10,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.8,
                                        ),
                                      ),
                                    ),
                                    if (total > 1)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF10B981)
                                              .withValues(alpha: 0.30),
                                          borderRadius:
                                              BorderRadius.circular(999),
                                        ),
                                        child: Text(
                                          '${_index + 1} of $total',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  postedDate.isNotEmpty
                                      ? 'Posted $postedDate${expiresDate.isNotEmpty ? ' • Until $expiresDate' : ''}'
                                      : 'Official SmartHr Update',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Color(0xFFE0EDFF),
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Close',
                            onPressed: () => Navigator.pop(context, 'dismiss'),
                            icon: Container(
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: Colors.white.withValues(alpha: 0.16),
                              ),
                              child: const Icon(
                                Icons.close_rounded,
                                color: Colors.white,
                                size: 18,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // Body Content
              Flexible(
                child: SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.35,
                            height: 1.25,
                            color: SmartHrTheme.inkColor(context),
                          ),
                        ),
                        const SizedBox(height: 12),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 200),
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: SmartHrTheme.subtleSurface(context),
                              borderRadius: BorderRadius.circular(16),
                              border:
                                  Border.all(color: SmartHrTheme.border(context)),
                            ),
                            child: SingleChildScrollView(
                              child: SelectableText(
                                message,
                                style: TextStyle(
                                  fontSize: 13.8,
                                  height: 1.52,
                                  color: SmartHrTheme.inkColor(context),
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (isEvent &&
                            (eventDate.isNotEmpty ||
                                eventTime.isNotEmpty ||
                                venue.isNotEmpty)) ...[
                          const SizedBox(height: 12),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF3F0FF),
                              borderRadius: BorderRadius.circular(14),
                              border:
                                  Border.all(color: const Color(0xFFDDD6FE)),
                            ),
                            child: Wrap(
                              spacing: 12,
                              runSpacing: 8,
                              children: [
                                if (eventDate.isNotEmpty)
                                  _EventMetaChip(
                                    icon: Icons.calendar_today_rounded,
                                    label: eventDate,
                                    color: accent,
                                  ),
                                if (eventTime.isNotEmpty)
                                  _EventMetaChip(
                                    icon: Icons.schedule_rounded,
                                    label: eventTime,
                                    color: accent,
                                  ),
                                if (venue.isNotEmpty)
                                  _EventMetaChip(
                                    icon: Icons.location_on_rounded,
                                    label: venue,
                                    color: accent,
                                  ),
                              ],
                            ),
                          ),
                        ],
                        if (total > 1) ...[
                          const SizedBox(height: 14),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              for (var i = 0; i < total; i++)
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 220),
                                  margin:
                                      const EdgeInsets.symmetric(horizontal: 3),
                                  width: i == _index ? 18 : 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: i == _index
                                        ? accent
                                        : const Color(0xFFCBD5E1),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),

              // Footer Pill Controls
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
                child: SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (total > 1 && _index > 0)
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            shape: const StadiumBorder(),
                          ),
                          onPressed: () => setState(() => _index--),
                          icon: const Icon(Icons.chevron_left_rounded, size: 18),
                          label: const Text('Prev'),
                        )
                      else
                        TextButton(
                          onPressed: () => Navigator.pop(context, 'view_all'),
                          child: Text(
                            'View all',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: accent,
                            ),
                          ),
                        ),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (_index < total - 1) ...[
                            TextButton(
                              onPressed: () => Navigator.pop(context, 'dismiss'),
                              child: const Text('Dismiss'),
                            ),
                            FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: accent,
                                shape: const StadiumBorder(),
                              ),
                              onPressed: () => setState(() => _index++),
                              icon: const Icon(
                                Icons.chevron_right_rounded,
                                size: 18,
                              ),
                              label: Text('Next (${_index + 2}/$total)'),
                            ),
                          ] else
                            FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: accent,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 20,
                                  vertical: 11,
                                ),
                                shape: const StadiumBorder(),
                              ),
                              onPressed: () => Navigator.pop(context, 'dismiss'),
                              icon: const Icon(Icons.check_rounded, size: 18),
                              label: const Text('Got it'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EventMetaChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;

  const _EventMetaChip({
    required this.icon,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ),
      ],
    );
  }
}
