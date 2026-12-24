import 'smarthr_review_dialog.dart';
import 'hr_comp_off_adjustment_page.dart';
import 'hr_comp_off_history_page.dart';
import 'employee_comp_off_history_page.dart';
import 'hr_comp_off_balance_overview_page.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_error_messages.dart';
import 'corporate_module_ui.dart';
import 'smarthr_theme.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class LeavePage extends StatefulWidget {
  final bool canReview;
  final bool canManageCompOff;
  const LeavePage({super.key, required this.canReview, this.canManageCompOff = false});
  @override
  State<LeavePage> createState() => _LeavePageState();
}
class _LeavePageState extends State<LeavePage> {
  final client = Supabase.instance.client;
  final reason = TextEditingController();
  String type = 'casual';
  bool isHalfDay = false;
  String halfDayPeriod = 'first_half';
  String historyFilter = 'all';
  DateTime start = DateTime.now(), end = DateTime.now();
  List<Map<String,dynamic>> requests = [];
  Map<String, Map<String, String>> employeeDirectory = {};
  // Approved leave days taken this year, per employee and leave type (indication for reviewers).
  Map<String, Map<String, double>> leaveTaken = {};
  bool busy = false;
  double? compOffBalance;
  String? compOffBalanceError;
  String? error;
  @override void initState() { super.initState(); refresh(); }
  @override void dispose() { reason.dispose(); super.dispose(); }
  Future<void> refresh() async {
    if (!mounted) return;
    setState(() {busy=true; error=null;});
    try {
      List<dynamic> rows;
      try {
        rows = await client
            .from('leave_requests')
            .select('id,employee_id,leave_type,start_date,end_date,reason,status,created_at,day_fraction,half_day_period')
            .order('created_at', ascending: false)
            .limit(100);
      } catch (_) {
        rows = await client
            .from('leave_requests')
            .select('id,employee_id,leave_type,start_date,end_date,reason,status,created_at')
            .order('created_at', ascending: false)
            .limit(100);
      }
      final directory = <String, Map<String, String>>{};
      final taken = <String, Map<String, double>>{};
      double? fetchedCompOffBalance;
      String? fetchedCompOffBalanceError;
      if (!widget.canReview && client.auth.currentUser != null) {
        try {
          final value = await client.rpc('smarthr_comp_off_balance', params: {
            'p_employee_id': client.auth.currentUser!.id,
          });
          if (value is num) fetchedCompOffBalance = value.toDouble();
        } catch (e) {
          fetchedCompOffBalanceError = smartHrErrorMessage(e);
        }
      }
      if (widget.canReview) {
        final ids = rows.map((r) => r['employee_id']?.toString())
            .whereType<String>().where((id) => id.isNotEmpty).toSet().toList();
        if (ids.isNotEmpty) {
          final yearStart = DateTime(DateTime.now().year, 1, 1), yearEnd = DateTime(DateTime.now().year, 12, 31);
          String key(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
          final lookups = await Future.wait<List<Map<String, dynamic>>>([
            client.from('leave_requests').select('employee_id,leave_type,start_date,end_date,day_fraction')
                .eq('status', 'approved').inFilter('employee_id', ids)
                .lte('start_date', key(yearEnd)).gte('end_date', key(yearStart)).limit(2000)
                .then((v) => List<Map<String, dynamic>>.from(v))
                .catchError((_) => client.from('leave_requests').select('employee_id,leave_type,start_date,end_date')
                    .eq('status', 'approved').inFilter('employee_id', ids)
                    .lte('start_date', key(yearEnd)).gte('end_date', key(yearStart)).limit(2000)
                    .then((v) => List<Map<String, dynamic>>.from(v))
                    .catchError((_) => <Map<String, dynamic>>[])),
            client.from('profiles').select('id,full_name').inFilter('id', ids)
                .then((v) => List<Map<String, dynamic>>.from(v))
                .catchError((_) => <Map<String, dynamic>>[]),
            client.from('employee_records').select('user_id,employee_code').inFilter('user_id', ids)
                .then((v) => List<Map<String, dynamic>>.from(v))
                .catchError((_) => <Map<String, dynamic>>[]),
          ]);
          for (final a in lookups[0]) {
            final from = DateTime.tryParse('${a['start_date']}'), to = DateTime.tryParse('${a['end_date']}');
            if (from == null || to == null) continue;
            final first = from.isBefore(yearStart) ? yearStart : from, last = to.isAfter(yearEnd) ? yearEnd : to;
            final spanDays = last.difference(first).inDays + 1;
            if (spanDays <= 0) continue;
            final frac = double.tryParse('${a['day_fraction'] ?? 1}') ?? 1.0;
            final days = frac == 0.5 ? 0.5 : spanDays.toDouble();
            final byType = taken.putIfAbsent('${a['employee_id']}', () => <String, double>{});
            final leaveType = '${a['leave_type'] ?? 'leave'}';
            byType[leaveType] = (byType[leaveType] ?? 0) + days;
          }
          for (final profile in lookups[1]) {
            final id = profile['id']?.toString();
            if (id == null) continue;
            final name = profile['full_name']?.toString().trim() ?? '';
            directory[id] = {
              'name': name.isEmpty ? 'Name unavailable' : name,
              'code': 'Not assigned',
            };
          }
          for (final record in lookups[2]) {
            final id = record['user_id']?.toString();
            if (id == null) continue;
            final code = record['employee_code']?.toString().trim() ?? '';
            directory.putIfAbsent(id, () => {
              'name': 'Name unavailable', 'code': 'Not assigned',
            })['code'] = code.isEmpty ? 'Not assigned' : code;
          }
        }
      }
      if(mounted) {
        setState(() {
        requests=List<Map<String,dynamic>>.from(rows);
        employeeDirectory=directory;
        leaveTaken=taken;
        compOffBalance=fetchedCompOffBalance;
        compOffBalanceError=fetchedCompOffBalanceError;
      });
      }
    } catch(e) { if(mounted) setState(() => error=smartHrErrorMessage(e)); }
    finally {if(mounted) setState(()=>busy=false);}
  }
  Future<void> pickDates() async {
    if (isHalfDay) {
      final picked = await showDatePicker(
        context: context,
        initialDate: start,
        firstDate: DateTime(2020),
        lastDate: DateTime(2035),
      );
      if (picked != null && mounted) {
        setState(() {
          start = picked;
          end = picked;
        });
      }
      return;
    }
    final range = await showDateRangePicker(context:context,firstDate:DateTime(2020),lastDate:DateTime(2035),initialDateRange:DateTimeRange(start:start,end:end));
    if(range!=null && mounted) setState(() {start=range.start;end=range.end;});
  }
  String date(DateTime d)=>'${d.year.toString().padLeft(4,'0')}-${d.month.toString().padLeft(2,'0')}-${d.day.toString().padLeft(2,'0')}';
  Future<void> submit() async {
    if (busy) return;
    if (!isHalfDay && end.isBefore(start)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('End date must not be before start date')));
      return;
    }
    if (reason.text.trim().length < 3) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a reason of at least 3 characters')));
      return;
    }
    setState(() { busy = true; error = null; });
    try {
      final effectiveEnd = isHalfDay ? start : end;
      final params = <String, dynamic>{
        'p_type': type,
        'p_start': date(start),
        'p_end': date(effectiveEnd),
        'p_reason': reason.text.trim(),
      };
      if (isHalfDay) {
        params['p_day_fraction'] = 0.5;
        params['p_half_day_period'] = halfDayPeriod;
      }
      await client.rpc('submit_leave', params: params);
      if (!mounted) return;
      reason.clear(); await refresh();
      if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Leave request submitted')));
    } catch(e) {
      final raw = '$e';
      if (mounted) {
        final msg = (raw.contains('PGRST202') || raw.contains('Could not find')) && isHalfDay
            ? 'Run PHASE125_HALF_DAY_LEAVE_AND_DAILY_WAGE.sql in Supabase SQL Editor to enable half-day leave.'
            : smartHrErrorMessage(e);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      }
    }
    finally { if (mounted) setState(() => busy = false); }
  }
  Future<void> review(String id, bool approve) async {
    final confirmed = await confirmSmartHrReview(context, subject: 'leave request', approve: approve);
    if (confirmed != true || !mounted) return;
    setState(() => busy = true);
    try {
      await client.rpc('review_leave', params: {'p_id': id, 'p_approve': approve});
      if (!mounted) return;
      await refresh();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(approve ? 'Leave approved' : 'Leave rejected')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(smartHrErrorMessage(e))));
    } finally { if (mounted) setState(() => busy = false); }
  }
  Color leaveColor(String status) {
    switch (status.toLowerCase()) {
      case 'approved': return const Color(0xFF0F9D83);
      case 'rejected': return const Color(0xFFE05267);
      default: return const Color(0xFFDA922F);
    }
  }

  Widget requestCard(Map<String, dynamic> r) {
    final status = '${r['status'] ?? 'pending'}';
    final color = leaveColor(status);
    final isPending = status == 'pending';
    final fraction = double.tryParse('${r['day_fraction'] ?? 1}') ?? 1.0;
    final halfPeriod = '${r['half_day_period'] ?? ''}';
    final isHalf = (fraction - 0.5).abs() < 0.01;
    final halfLabel = isHalf
        ? '0.5 DAY • ${halfPeriod == 'second_half' ? 'SECOND HALF' : 'FIRST HALF'}'
        : null;
    final employee = employeeDirectory[r['employee_id']?.toString()] ?? const <String, String>{};
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: color.withValues(alpha: .10), borderRadius: BorderRadius.circular(12)),
              child: Icon(Icons.event_note_rounded, color: color)),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${r['leave_type'] ?? 'Leave'}'.toUpperCase(), style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 3),
              Text(
                isHalf
                    ? '${r['start_date']}  •  $halfLabel'
                    : '${r['start_date']}  –  ${r['end_date']}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ])),
            Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(color: color.withValues(alpha: .10), borderRadius: BorderRadius.circular(20)),
              child: Text(status.toUpperCase(), style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: color))),
          ]),
          if ('${r['reason'] ?? ''}'.trim().isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('${r['reason']}', style: Theme.of(context).textTheme.bodyMedium),
          ],
          if (widget.canReview) ...[
            const SizedBox(height: 6),
            Text('Employee: ${employee['name'] ?? 'Name unavailable'}',
              style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 3),
            Text('Employee ID: ${employee['code'] ?? 'Not assigned'}',
              style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 3),
            Text(() {
              final byType = leaveTaken['${r['employee_id']}'] ?? const <String, double>{};
              if (byType.isEmpty) return 'Leave taken this year: none approved yet';
              String fmt(double v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
              final parts = byType.entries.map((e) {
                final k = e.key.trim();
                final label = k.isEmpty ? 'Leave' : '${k[0].toUpperCase()}${k.substring(1)}';
                return '$label ${fmt(e.value)}';
              }).join('  |  ');
              final total = fmt(byType.values.fold<double>(0, (a, b) => a + b));
              return 'Leave taken this year (approved days): $parts  |  Total $total';
            }(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          ],
          if (widget.canReview && isPending && r['employee_id'] != client.auth.currentUser?.id) ...[
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: OutlinedButton.icon(
                onPressed: busy ? null : () => review(r['id'].toString(), false),
                icon: const Icon(Icons.close_rounded), label: const Text('Reject'))),
              const SizedBox(width: 10),
              Expanded(child: FilledButton.icon(
                onPressed: busy ? null : () => review(r['id'].toString(), true),
                icon: const Icon(Icons.check_rounded), label: const Text('Approve'))),
            ]),
          ],
        ]),
      ),
    );
  }

  Future<void> _openCompOffTool(String tool) async {
    final Widget page = switch (tool) {
      'history' => const HrCompOffHistoryPage(),
      'overview' => const HrCompOffBalanceOverviewPage(),
      _ => const HrCompOffAdjustmentPage(),
    };
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) await refresh();
  }

  @override
  Widget build(BuildContext context) {
    final pending = requests.where((r) => r['status'] == 'pending' && r['employee_id'] != client.auth.currentUser?.id).toList();
    final history = requests.where((r) =>
      (!widget.canReview || r['status'] != 'pending' ||
       r['employee_id'] == client.auth.currentUser?.id) &&
      (historyFilter == 'all' || r['status'] == historyFilter)).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Leave Management'), actions: [
        if (widget.canReview && widget.canManageCompOff) PopupMenuButton<String>(
          tooltip: 'Comp Off tools',
          onSelected: _openCompOffTool,
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'adjust', child: Text('Comp Off adjustments')),
            PopupMenuItem(value: 'history', child: Text('Comp Off history & reports')),
            PopupMenuItem(value: 'overview', child: Text('Comp Off balance overview')),
          ],
          icon: const Icon(Icons.account_balance_wallet_outlined),
        ),
      ]),
      body: RefreshIndicator(onRefresh: refresh, child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SmartHrSectionHeader(title: widget.canReview ? 'Leave Management' : 'My Leave', subtitle: 'Plan time off and track approvals', icon: Icons.event_available_rounded),
          if (widget.canReview && widget.canManageCompOff) ...[
            const SizedBox(height: 14),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Row(children: [
                    Icon(Icons.account_balance_wallet_outlined, color: Color(0xFF0F9D83)),
                    SizedBox(width: 8),
                    Text('Comp Off Management', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  ]),
                  const SizedBox(height: 10),
                  SmartHrResponsiveGrid(
                    mobileColumns: 2,
                    tabletColumns: 3,
                    desktopColumns: 3,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: () => _openCompOffTool('adjust'),
                        icon: const Icon(Icons.tune_rounded, size: 18),
                        label: const Text('Adjust balance', maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _openCompOffTool('overview'),
                        icon: const Icon(Icons.groups_outlined, size: 18),
                        label: const Text('Balance overview', maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _openCompOffTool('history'),
                        icon: const Icon(Icons.history_rounded, size: 18),
                        label: const Text('History & reports', maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                    ],
                  ),
                ]),
              ),
            ),
          ],
          const SizedBox(height: 14),
          if (!widget.canReview) SmartHrReveal(delayMs: 60, child: Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [Color(0xFF223B78), Color(0xFF426AC0)]),
              borderRadius: BorderRadius.circular(22)),
            child: Row(children: [
              const Icon(Icons.beach_access_rounded, color: Colors.white, size: 40),
              const SizedBox(width: 14),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Your time matters', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
                const SizedBox(height: 5),
                Text('Request leave and follow its progress', style: TextStyle(color: Colors.white.withValues(alpha: .86))),
              ])),
            ]),
          )),
          if (!widget.canReview) ...[
            const SizedBox(height: 14),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F9D83).withValues(alpha: .10),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.account_balance_wallet_rounded,
                      color: Color(0xFF0F9D83), size: 28),
                  ),
                  const SizedBox(width: 14),
                  Expanded(child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Available Comp Off',
                        style: TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      if (compOffBalance != null)
                        Text('${compOffBalance!.toStringAsFixed(2)} day(s)',
                          style: const TextStyle(fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F9D83)))
                      else if (compOffBalanceError != null)
                        const Text('Balance temporarily unavailable',
                          style: TextStyle(color: Colors.orange))
                      else
                        const Text('Loading balance...'),
                    ],
                  )),
                  IconButton(
                    tooltip: 'Refresh balance',
                    onPressed: busy ? null : refresh,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ]),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => Navigator.push(context, MaterialPageRoute(
                  builder: (_) => const EmployeeCompOffHistoryPage())),
                icon: const Icon(Icons.history_rounded),
                label: const Text('View Comp Off history'),
              ),
            ),
          ],
          const SizedBox(height: 16),
          CorporateMetricStrip(items: [
            CorporateMetricItem('Requests loaded', '${requests.length}',
              Icons.event_note_rounded, const Color(0xFF0756B8)),
            CorporateMetricItem('Pending requests',
              '${requests.where((r) => r['status'] == 'pending').length}',
              Icons.pending_actions_rounded, const Color(0xFFD48A0C)),
            CorporateMetricItem('Approved requests',
              '${requests.where((r) => r['status'] == 'approved').length}',
              Icons.check_circle_outline_rounded, const Color(0xFF059C5D)),
            CorporateMetricItem('Rejected requests',
              '${requests.where((r) => r['status'] == 'rejected').length}',
              Icons.cancel_outlined, const Color(0xFFDC4262)),
          ]),
          const SizedBox(height: 16),
          SmartHrReveal(delayMs: 110, child: Card(child: Padding(padding: const EdgeInsets.all(18), child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const SmartHrSectionTitle(title: 'New leave request', icon: Icons.edit_calendar_rounded),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: type,
                decoration: const InputDecoration(labelText: 'Leave type', prefixIcon: Icon(Icons.category_outlined)),
                items: ['casual','sick','earned','unpaid','comp_off'].map((v) => DropdownMenuItem(value: v, child: Text(v.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis))).toList(),
                onChanged: busy ? null : (v) { if (v != null) setState(() => type = v); },
              ),
              const SizedBox(height: 12),
              SmartHrSingleRowSegmentBar<String>(
                selected: !isHalfDay ? 'full' : halfDayPeriod,
                enabled: !busy,
                options: const [
                  SmartHrSegmentOption(value: 'full', label: 'Full day (1.0)'),
                  SmartHrSegmentOption(value: 'first_half', label: '1st Half (0.5)'),
                  SmartHrSegmentOption(value: 'second_half', label: '2nd Half (0.5)'),
                ],
                onSelected: (v) => setState(() {
                  if (v == 'full') {
                    isHalfDay = false;
                  } else {
                    isHalfDay = true;
                    halfDayPeriod = v;
                    end = start;
                  }
                }),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(onPressed: busy ? null : pickDates,
                icon: const Icon(Icons.date_range_rounded),
                label: Text(isHalfDay
                    ? '${date(start)}  (0.5 day • ${halfDayPeriod == 'second_half' ? 'Second half' : 'First half'})'
                    : '${date(start)}  →  ${date(end)}')),
              const SizedBox(height: 12),
              SmartHrKeyboardField(controller: reason, maxLines: 2, maxLength: 1000,
                decoration: const InputDecoration(
                  labelText: 'Reason *',
                  helperText: 'Minimum 3 characters required',
                  prefixIcon: Icon(Icons.edit_note_rounded),
                )),
              const SizedBox(height: 16),
              Align(alignment: Alignment.centerRight, child: FilledButton.icon(onPressed: busy ? null : submit,
                icon: const Icon(Icons.send_rounded), label: const Text('Submit leave request'))),
            ],
          )))),
          if (busy) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: LinearProgressIndicator()),
          if (error != null) Padding(padding: const EdgeInsets.all(12), child: SelectableText(error!, style: const TextStyle(color: Colors.red))),
          if (widget.canReview) ...[
            const SizedBox(height: 22),
            SmartHrSectionTitle(title: 'Pending approvals (${pending.length})', icon: Icons.fact_check_outlined, accent: const Color(0xFFCC7A09)),
            const SizedBox(height: 10),
            if (pending.isEmpty) const Card(child: Padding(padding: EdgeInsets.all(18), child: Text('No pending leave approvals.'))),
            ...pending.map(requestCard),
          ],
          const SizedBox(height: 22),
          SmartHrSectionTitle(title: widget.canReview ? 'Leave history' : 'My leave requests', icon: Icons.history_rounded),
          const SizedBox(height: 10),
          SmartHrSingleRowSegmentBar<String>(
            selected: historyFilter,
            options: const [
              SmartHrSegmentOption(value: 'all', label: 'All'),
              SmartHrSegmentOption(value: 'pending', label: 'Pending'),
              SmartHrSegmentOption(value: 'approved', label: 'Approved'),
              SmartHrSegmentOption(value: 'rejected', label: 'Rejected'),
            ],
            onSelected: (v) => setState(() => historyFilter = v),
          ),
          const SizedBox(height: 12),
          if (history.isEmpty && !busy) const Card(child: Padding(padding: EdgeInsets.all(18), child: Text('No leave requests match this filter.'))),
          ...history.map(requestCard),
          const SizedBox(height: 16),
        ],
      )),
    );
  }
}
