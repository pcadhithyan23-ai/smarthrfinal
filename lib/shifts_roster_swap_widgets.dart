import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'smarthr_dialog_utils.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_review_dialog.dart';
import 'smarthr_shift_resolver.dart';
import 'smarthr_theme.dart';

class ShiftRosterMatrixSection extends StatefulWidget {
  final SupabaseClient api;
  final List<Map<String, dynamic>> employees;
  final List<Map<String, dynamic>> templates;
  final List<Map<String, dynamic>> assignments;
  final List<Map<String, dynamic>> defaults;
  final List<Map<String, dynamic>> defaultHistory;
  final Map<String, String> branches;
  final Map<String, String> departments;
  final bool canManage;
  final Future<void> Function() onChanged;

  const ShiftRosterMatrixSection({
    super.key,
    required this.api,
    required this.employees,
    required this.templates,
    required this.assignments,
    required this.defaults,
    this.defaultHistory = const [],
    required this.branches,
    required this.departments,
    required this.canManage,
    required this.onChanged,
  });

  @override
  State<ShiftRosterMatrixSection> createState() =>
      _ShiftRosterMatrixSectionState();
}

class _ShiftRosterMatrixSectionState extends State<ShiftRosterMatrixSection> {
  final ScrollController _rosterHScroll = ScrollController();
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  String _search = '';
  String _branchFilter = 'all';
  String _deptFilter = 'all';
  bool _savingCell = false;

  @override
  void dispose() {
    _rosterHScroll.dispose();
    super.dispose();
  }

  void _scrollRosterBy(double delta) {
    if (!_rosterHScroll.hasClients) return;
    final pos = _rosterHScroll.position;
    final next = (pos.pixels + delta).clamp(0.0, pos.maxScrollExtent);
    _rosterHScroll.animateTo(
      next,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  void _jumpToToday(int daysInMonth) {
    if (!_rosterHScroll.hasClients) return;
    final now = DateTime.now();
    final targetDay = (now.year == _month.year && now.month == _month.month)
        ? now.day
        : 1;
    final offset = ((targetDay - 2).clamp(0, daysInMonth) * 42.0)
        .clamp(0.0, _rosterHScroll.position.maxScrollExtent);
    _rosterHScroll.animateTo(
      offset,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  static const _palette = [
    Color(0xFF2563EB),
    Color(0xFF0D9488),
    Color(0xFF7C3AED),
    Color(0xFFD97706),
    Color(0xFFDB2777),
    Color(0xFF059669),
    Color(0xFF0284C7),
  ];

  Color _colorForShift(String shiftId) {
    final idx = widget.templates.indexWhere((t) => '${t['id']}' == shiftId);
    if (idx < 0) return const Color(0xFF64748B);
    return _palette[idx % _palette.length];
  }

  String _shortCode(Map<String, dynamic> tmpl) {
    final name = '${tmpl['name'] ?? 'S'}'.trim();
    if (smarthrIs24HourShift(tmpl['start_time'], tmpl['end_time'])) {
      return '24h';
    }
    final words = name.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.length >= 2) {
      return '${words[0][0]}${words[1][0]}'.toUpperCase();
    }
    return name.length >= 2 ? name.substring(0, 2).toUpperCase() : name.toUpperCase();
  }

  String _dateKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Map<String, dynamic>? _templateById(String? id) {
    if (id == null) return null;
    for (final t in widget.templates) {
      if ('${t['id']}' == id) return t;
    }
    return null;
  }

  ({String? shiftId, bool isExplicit}) _resolveShift(String empId, String dateStr) {
    for (final a in widget.assignments) {
      if ('${a['employee_id']}' == empId &&
          '${a['work_date']}'.startsWith(dateStr)) {
        return (shiftId: '${a['shift_id']}', isExplicit: true);
      }
    }

    String? bestShift;
    String bestDate = '';
    for (final d in widget.defaults) {
      if ('${d['employee_id']}' != empId) continue;
      final eff = '${d['effective_from'] ?? ''}';
      if (eff.compareTo(dateStr) <= 0 && eff.compareTo(bestDate) >= 0) {
        bestDate = eff;
        bestShift = '${d['shift_id']}';
      }
    }
    if (bestShift != null) {
      return (shiftId: bestShift, isExplicit: false);
    }
    return (shiftId: null, isExplicit: false);
  }

  Future<void> _assignCell(Map<String, dynamic> emp, DateTime day) async {
    if (!widget.canManage || _savingCell || widget.templates.isEmpty) return;
    final empId = '${emp['id']}';
    final dStr = _dateKey(day);
    final current = _resolveShift(empId, dStr);
    String selectedShift = current.shiftId ?? '${widget.templates.first['id']}';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setD) => AlertDialog(
          title: SmartHrDialogHeader(
            icon: Icons.edit_calendar_rounded,
            title: 'Assign Date Shift',
            subtitle: '${emp['full_name'] ?? 'Employee'} • $dStr',
          ),
          content: SmartHrDialogWidth(
            maxWidth: 380,
            child: DropdownButtonFormField<String>(
              initialValue: widget.templates.any((t) => '${t['id']}' == selectedShift)
                  ? selectedShift
                  : '${widget.templates.first['id']}',
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Select Shift Template',
                prefixIcon: Icon(Icons.schedule_rounded),
              ),
              items: [
                for (final t in widget.templates)
                  DropdownMenuItem(
                    value: '${t['id']}',
                    child: Text(
                      '${t['name']} (${t['start_time']} - ${t['end_time']})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (v) {
                if (v != null) setD(() => selectedShift = v);
              },
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Assign'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _savingCell = true);
    try {
      await widget.api.rpc('assign_shift', params: {
        'p_employee': empId,
        'p_shift': selectedShift,
        'p_date': dStr,
      });
      await widget.onChanged();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Updated shift for ${emp['full_name']} on $dStr')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Shift update failed: ${smartHrErrorMessage(e)}')),
        );
      }
    } finally {
      if (mounted) setState(() => _savingCell = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    final visibleEmployees = widget.employees.where((e) {
      final rec = e['employee_records'] is Map
          ? e['employee_records'] as Map
          : const <String, dynamic>{};
      final branchVal = '${rec['branch_id'] ?? e['branch_id'] ?? ''}';
      final deptVal = '${rec['department_id'] ?? e['department_id'] ?? ''}';
      final empCode = '${rec['employee_code'] ?? e['employee_code'] ?? ''}';
      if (_branchFilter != 'all' && branchVal != _branchFilter) {
        return false;
      }
      if (_deptFilter != 'all' && deptVal != _deptFilter) {
        return false;
      }
      final q = _search.trim().toLowerCase();
      if (q.isEmpty) return true;
      return '${e['full_name'] ?? ''}'.toLowerCase().contains(q) ||
          empCode.toLowerCase().contains(q);
    }).toList();

    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    IconButton(
                      onPressed: () => setState(
                        () => _month = DateTime(_month.year, _month.month - 1),
                      ),
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Expanded(
                      child: Text(
                        '${months[_month.month - 1]} ${_month.year} Shift Roster',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => setState(
                        () => _month = DateTime(_month.year, _month.month + 1),
                      ),
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SmartHrSearchFilterPanel(
                  search: TextField(
                    decoration: const InputDecoration(
                      hintText: 'Filter employees by name or ID...',
                      prefixIcon: Icon(Icons.search),
                      isDense: true,
                    ),
                    onChanged: (v) => setState(() => _search = v),
                  ),
                  filters: [
                    DropdownButtonFormField<String>(
                      initialValue: _branchFilter,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Branch',
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem(value: 'all', child: Text('All Branches')),
                        for (final b in widget.branches.entries)
                          DropdownMenuItem(
                            value: b.key,
                            child: Text(b.value, overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: (v) => setState(() => _branchFilter = v ?? 'all'),
                    ),
                    DropdownButtonFormField<String>(
                      initialValue: _deptFilter,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Department',
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem(value: 'all', child: Text('All Depts')),
                        for (final d in widget.departments.entries)
                          DropdownMenuItem(
                            value: d.key,
                            child: Text(d.value, overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: (v) => setState(() => _deptFilter = v ?? 'all'),
                    ),
                  ],
                ),
                if (widget.templates.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final t in widget.templates)
                        SmartHrStatusPill(
                          '${_shortCode(t)} = ${t['name']}',
                          color: _colorForShift('${t['id']}'),
                        ),
                    ],
                  ),
                ],
                if (widget.canManage)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Tap any date cell below to assign or override an employee shift.',
                      style: TextStyle(
                        fontSize: 12,
                        color: SmartHrTheme.mutedInk(context),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (_savingCell) const LinearProgressIndicator(),
        const SizedBox(height: 10),
        if (visibleEmployees.isEmpty)
          const SmartHrEmptyCard(
            icon: Icons.calendar_view_week_outlined,
            title: 'No matching employees',
            subtitle: 'Adjust filters to view the monthly roster grid.',
          )
        else
          Card(
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: LayoutBuilder(
                builder: (context, bounds) {
                  final now = DateTime.now();
                  final isCurrentMonth =
                      now.year == _month.year && now.month == _month.month;
                  final compact = bounds.maxWidth < 540;
                  final nameColWidth = compact ? 132.0 : 170.0;
                  final shownEmployees = visibleEmployees.take(80).toList();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.view_week_outlined,
                                size: 17,
                                color: SmartHrTheme.mutedInk(context),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'Dates 1–$daysInMonth',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12.5,
                                  color: SmartHrTheme.inkColor(context),
                                ),
                              ),
                            ],
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isCurrentMonth) ...[
                                OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(0, 34),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                  ),
                                  onPressed: () => _jumpToToday(daysInMonth),
                                  child: const Text(
                                    'Today',
                                    style: TextStyle(fontSize: 12),
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 34),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                ),
                                onPressed: () => _scrollRosterBy(-252),
                                icon: const Icon(
                                  Icons.chevron_left_rounded,
                                  size: 18,
                                ),
                                label: Text(
                                  compact ? 'Left' : 'Scroll Left',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                              const SizedBox(width: 6),
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 34),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                ),
                                onPressed: () => _scrollRosterBy(252),
                                icon: const Icon(
                                  Icons.chevron_right_rounded,
                                  size: 18,
                                ),
                                label: Text(
                                  compact ? 'Right' : 'Scroll Right',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      const Divider(height: 1),
                      const SizedBox(height: 6),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: nameColWidth,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  height: 36,
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      'Employee (${visibleEmployees.length})',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 12.5,
                                        color: SmartHrTheme.inkColor(context),
                                      ),
                                    ),
                                  ),
                                ),
                                const Divider(height: 8),
                                for (final emp in shownEmployees)
                                  Builder(
                                    builder: (context) {
                                      final rec = emp['employee_records'] is Map
                                          ? emp['employee_records'] as Map
                                          : const <String, dynamic>{};
                                      final empCode =
                                          '${rec['employee_code'] ?? emp['employee_code'] ?? ''}';
                                      return Container(
                                        height: 40,
                                        padding: const EdgeInsets.only(right: 8),
                                        alignment: Alignment.centerLeft,
                                        child: Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              '${emp['full_name'] ?? 'Employee'}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                                fontSize: 12.5,
                                              ),
                                            ),
                                            if (empCode.isNotEmpty)
                                              Text(
                                                empCode,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 10.5,
                                                  color: SmartHrTheme.mutedInk(
                                                    context,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: Scrollbar(
                              controller: _rosterHScroll,
                              thumbVisibility: true,
                              trackVisibility: true,
                              scrollbarOrientation: ScrollbarOrientation.bottom,
                              child: SingleChildScrollView(
                                controller: _rosterHScroll,
                                scrollDirection: Axis.horizontal,
                                child: Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      SizedBox(
                                        height: 36,
                                        child: Row(
                                          children: [
                                            for (var d = 1; d <= daysInMonth; d++)
                                              Container(
                                                width: 42,
                                                alignment: Alignment.center,
                                                decoration: isCurrentMonth &&
                                                        now.day == d
                                                    ? BoxDecoration(
                                                        color: SmartHrTheme.primary
                                                            .withValues(
                                                          alpha: 0.14,
                                                        ),
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                          8,
                                                        ),
                                                      )
                                                    : null,
                                                child: Text(
                                                  '$d',
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.w800,
                                                    fontSize: 11.5,
                                                    color: isCurrentMonth &&
                                                            now.day == d
                                                        ? SmartHrTheme.primary
                                                        : SmartHrTheme.mutedInk(
                                                            context,
                                                          ),
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      SizedBox(
                                        width: 42.0 * daysInMonth,
                                        child: const Divider(height: 8),
                                      ),
                                      for (final emp in shownEmployees)
                                        SizedBox(
                                          height: 40,
                                          child: Row(
                                            children: [
                                              for (var d = 1;
                                                  d <= daysInMonth;
                                                  d++)
                                                Builder(
                                                  builder: (context) {
                                                    final empId = '${emp['id']}';
                                                    final day = DateTime(
                                                      _month.year,
                                                      _month.month,
                                                      d,
                                                    );
                                                    final resolved =
                                                        _resolveShift(
                                                      empId,
                                                      _dateKey(day),
                                                    );
                                                    final tmpl = _templateById(
                                                      resolved.shiftId,
                                                    );
                                                    final color = resolved
                                                                .shiftId !=
                                                            null
                                                        ? _colorForShift(
                                                            resolved.shiftId!,
                                                          )
                                                        : SmartHrTheme.mutedInk(
                                                            context,
                                                          );
                                                    return InkWell(
                                                      onTap: widget.canManage
                                                          ? () => _assignCell(
                                                                emp,
                                                                day,
                                                              )
                                                          : null,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                        8,
                                                      ),
                                                      child: Container(
                                                        width: 38,
                                                        height: 34,
                                                        margin: const EdgeInsets
                                                            .symmetric(
                                                          horizontal: 2,
                                                          vertical: 3,
                                                        ),
                                                        alignment:
                                                            Alignment.center,
                                                        decoration:
                                                            BoxDecoration(
                                                          color: tmpl != null
                                                              ? color.withValues(
                                                                  alpha: resolved
                                                                          .isExplicit
                                                                      ? 0.24
                                                                      : 0.11,
                                                                )
                                                              : SmartHrTheme
                                                                  .subtleSurface(
                                                                  context,
                                                                ),
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(8),
                                                          border: Border.all(
                                                            color: resolved
                                                                        .isExplicit &&
                                                                    tmpl != null
                                                                ? color
                                                                : SmartHrTheme
                                                                    .border(
                                                                    context,
                                                                  ),
                                                            width: resolved
                                                                    .isExplicit
                                                                ? 1.2
                                                                : 0.8,
                                                          ),
                                                        ),
                                                        child: FittedBox(
                                                          fit: BoxFit.scaleDown,
                                                          child: Padding(
                                                            padding:
                                                                const EdgeInsets
                                                                    .symmetric(
                                                              horizontal: 3,
                                                            ),
                                                            child: Text(
                                                              tmpl != null
                                                                  ? _shortCode(
                                                                      tmpl,
                                                                    )
                                                                  : '—',
                                                              style: TextStyle(
                                                                fontSize: 11,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w800,
                                                                color: tmpl !=
                                                                        null
                                                                    ? color
                                                                    : SmartHrTheme
                                                                        .mutedInk(
                                                                        context,
                                                                      ),
                                                              ),
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                    );
                                                  },
                                                ),
                                            ],
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (visibleEmployees.length > 80)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(
                            'Showing first 80 employees. Use search or branch filter above to narrow down.',
                            style: TextStyle(
                              fontSize: 12,
                              color: SmartHrTheme.mutedInk(context),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
      ],
    );
  }
}

class ShiftSwapSection extends StatefulWidget {
  final SupabaseClient api;
  final List<Map<String, dynamic>> employees;
  final bool canManage;

  const ShiftSwapSection({
    super.key,
    required this.api,
    required this.employees,
    required this.canManage,
  });

  @override
  State<ShiftSwapSection> createState() => _ShiftSwapSectionState();
}

class _ShiftSwapSectionState extends State<ShiftSwapSection> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  List<Map<String, dynamic>> _requests = const [];
  List<Map<String, dynamic>> _colleagues = const [];
  String? _targetEmployeeId;
  DateTime _swapDate = DateTime.now().add(const Duration(days: 1));
  final _reasonCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final myUid = widget.api.auth.currentUser?.id;
    try {
      final rows = await widget.api
          .from('shift_swap_requests')
          .select('id,requester_id,target_employee_id,work_date,reason,status,reviewed_at,created_at')
          .order('created_at', ascending: false)
          .limit(200);

      var people = widget.employees;
      if (people.isEmpty) {
        try {
          final pRows = await widget.api
              .from('profiles')
              .select('id,full_name,status')
              .eq('status', 'active')
              .order('full_name')
              .limit(1000);
          people = List<Map<String, dynamic>>.from(pRows);
        } catch (_) {}
      }

      final others = people
          .where((p) => '${p['id']}' != myUid)
          .toList();

      if (!mounted) return;
      setState(() {
        _requests = List<Map<String, dynamic>>.from(rows);
        _colleagues = others;
        if (_targetEmployeeId == null && others.isNotEmpty) {
          _targetEmployeeId = '${others.first['id']}';
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = smartHrErrorMessage(e);
      });
    }
  }

  String _nameOf(dynamic id) {
    final sid = '$id';
    for (final p in widget.employees) {
      if ('${p['id']}' == sid) return '${p['full_name'] ?? sid}';
    }
    for (final p in _colleagues) {
      if ('${p['id']}' == sid) return '${p['full_name'] ?? sid}';
    }
    if (sid == widget.api.auth.currentUser?.id) return 'Me';
    return sid.length > 8 ? 'Employee (${sid.substring(0, 8)})' : sid;
  }

  String _iso(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _submitSwap() async {
    if (_busy || _targetEmployeeId == null) return;
    final reason = _reasonCtrl.text.trim();
    if (reason.length < 3) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a reason of at least 3 characters.')),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.api.rpc('request_shift_swap', params: {
        'p_target_employee_id': _targetEmployeeId,
        'p_work_date': _iso(_swapDate),
        'p_reason': reason,
      });
      _reasonCtrl.clear();
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Shift swap request submitted.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(smartHrErrorMessage(e))),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _review(String id, bool approve) async {
    final ok = await confirmSmartHrReview(
      context,
      subject: 'shift swap request',
      approve: approve,
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.api.rpc('review_shift_swap', params: {
        'p_request_id': id,
        'p_approve': approve,
      });
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              approve ? 'Shift swap approved and roster updated.' : 'Shift swap rejected.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(smartHrErrorMessage(e))),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final myUid = widget.api.auth.currentUser?.id;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SmartHrSectionTitle(
                  title: 'Request Shift Swap',
                  icon: Icons.swap_horiz_rounded,
                ),
                const SizedBox(height: 8),
                if (_colleagues.isEmpty)
                  Text(
                    'Active colleague directory required to propose a swap.',
                    style: TextStyle(color: SmartHrTheme.mutedInk(context)),
                  )
                else ...[
                  DropdownButtonFormField<String>(
                    initialValue: _colleagues.any((c) => '${c['id']}' == _targetEmployeeId)
                        ? _targetEmployeeId
                        : '${_colleagues.first['id']}',
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Swap shift with colleague *',
                      prefixIcon: Icon(Icons.person_search_outlined),
                    ),
                    items: [
                      for (final c in _colleagues)
                        DropdownMenuItem(
                          value: '${c['id']}',
                          child: Text('${c['full_name'] ?? 'Employee'}'),
                        ),
                    ],
                    onChanged: _busy ? null : (v) => setState(() => _targetEmployeeId = v),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () async {
                            final now = DateTime.now();
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: _swapDate,
                              firstDate: DateTime(now.year, now.month, now.day),
                              lastDate: now.add(const Duration(days: 90)),
                            );
                            if (picked != null && mounted) {
                              setState(() => _swapDate = picked);
                            }
                          },
                    icon: const Icon(Icons.event_outlined),
                    label: Text('Shift Date: ${_iso(_swapDate)}'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _reasonCtrl,
                    enabled: !_busy,
                    maxLines: 2,
                    maxLength: 500,
                    decoration: const InputDecoration(
                      labelText: 'Reason for shift swap *',
                      prefixIcon: Icon(Icons.notes_rounded),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.icon(
                      onPressed: _busy ? null : _submitSwap,
                      icon: const Icon(Icons.send_rounded, size: 18),
                      label: const Text('Submit Swap Request'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        if (_loading || _busy) const LinearProgressIndicator(),
        if (_error != null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                'Shift swap table unavailable (${_error!}). Ensure PHASE131 SQL migration is applied.',
                style: TextStyle(color: SmartHrTheme.mutedInk(context)),
              ),
            ),
          ),
        if (!_loading && _error == null && _requests.isEmpty)
          const SmartHrEmptyCard(
            icon: Icons.swap_horiz_rounded,
            title: 'No shift swap requests yet',
            subtitle: 'Submitted and pending shift swap requests appear here.',
          ),
        for (final r in _requests)
          Builder(
            builder: (context) {
              final st = '${r['status'] ?? 'pending'}';
              final color = st == 'approved'
                  ? const Color(0xFF16A34A)
                  : st == 'rejected'
                      ? const Color(0xFFDC2626)
                      : const Color(0xFFD97706);
              final canAct = widget.canManage &&
                  st == 'pending' &&
                  '${r['requester_id']}' != myUid;
              return Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: .12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(Icons.swap_horiz_rounded, color: color, size: 18),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              '${_nameOf(r['requester_id'])} ⇄ ${_nameOf(r['target_employee_id'])}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 14.5,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SmartHrStatusPill(st.toUpperCase(), color: color),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Icon(
                            Icons.event_outlined,
                            size: 14,
                            color: SmartHrTheme.mutedInk(context),
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Text(
                              'Work Date: ${r['work_date']}',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: SmartHrTheme.mutedInk(context),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if ('${r['reason'] ?? ''}'.trim().isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          '${r['reason']}',
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.35,
                            color: SmartHrTheme.mutedInk(context),
                          ),
                        ),
                      ],
                      if (canAct) ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () => _review('${r['id']}', false),
                                icon: const Icon(Icons.close_rounded, size: 17),
                                label: const Text('Reject', maxLines: 1, overflow: TextOverflow.ellipsis),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: () => _review('${r['id']}', true),
                                icon: const Icon(Icons.check_rounded, size: 17),
                                label: const Text('Approve & Swap', maxLines: 1, overflow: TextOverflow.ellipsis),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}
