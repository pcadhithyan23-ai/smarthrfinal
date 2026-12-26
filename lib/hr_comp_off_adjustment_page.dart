import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class HrCompOffAdjustmentPage extends StatefulWidget {
  const HrCompOffAdjustmentPage({super.key});
  @override
  State<HrCompOffAdjustmentPage> createState() => _HrCompOffAdjustmentPageState();
}

class _HrCompOffAdjustmentPageState extends State<HrCompOffAdjustmentPage> {
  final _client = Supabase.instance.client;
  final _reason = TextEditingController();
  final _amount = TextEditingController(text: '0.5');
  List<Map<String, dynamic>> _employees = [];
  List<Map<String, dynamic>> _history = [];
  String? _employeeId;
  double? _balance;
  bool _loading = false;
  bool _saving = false;
  int _selectionSeq = 0;
  String? _error;

  @override
  void initState() { super.initState(); _loadEmployees(); }
  @override
  void dispose() { _reason.dispose(); _amount.dispose(); super.dispose(); }

  Future<void> _loadEmployees() async {
    setState(() { _loading = true; _error = null; });
    try {
      final list = <Map<String, dynamic>>[];
      for (var offset = 0; ; offset += 500) {
        final batch = List<Map<String, dynamic>>.from(
          await _client
              .from('profiles')
              .select('id,full_name')
              .eq('status', 'active')
              .order('full_name')
              .order('id')
              .range(offset, offset + 499),
        );
        list.addAll(batch);
        if (batch.length < 500) break;
      }
      if (!mounted) return;
      _employees = list;
      final hasSelected = _employeeId != null &&
          _employees.any((e) => e['id'].toString() == _employeeId);
      if (!hasSelected) {
        _employeeId = _employees.isNotEmpty
            ? _employees.first['id'].toString()
            : null;
      }
      await _loadSelected();
    } catch (e) { if (mounted) setState(() => _error = smartHrErrorMessage(e)); }
    finally { if (mounted) setState(() => _loading = false); }
  }

  Future<void> _loadSelected() async {
    final id = _employeeId;
    if (id == null) return;
    final seq = ++_selectionSeq;
    try {
      final res = await Future.wait<dynamic>([
        _client.rpc('smarthr_comp_off_balance', params: {'p_employee_id': id}),
        _client.rpc('smarthr_comp_off_adjustment_history', params: {'p_employee_id': id}),
      ]);
      if (!mounted || seq != _selectionSeq || id != _employeeId) return;
      final value = res[0];
      final history = res[1];
      setState(() {
        _balance = (value as num?)?.toDouble() ?? 0.0;
        _history = List<Map<String, dynamic>>.from(history as List);
      });
    } catch (e) { if (mounted && seq == _selectionSeq) setState(() => _error = smartHrErrorMessage(e)); }
  }

  Future<void> _save() async {
    final id = _employeeId;
    final amount = double.tryParse(_amount.text.trim());
    if (id == null || amount == null || !amount.isFinite || amount == 0 || amount * 2 != (amount * 2).roundToDouble()) {
      setState(() => _error = 'Enter a non-zero adjustment in 0.5-day increments.'); return;
    }
    if (_reason.text.trim().length < 3) { setState(() => _error = 'Reason must contain at least 3 characters.'); return; }
    setState(() { _saving = true; _error = null; });
    try {
      await _client.rpc('smarthr_adjust_comp_off_balance', params: {
        'p_employee_id': id, 'p_adjustment_days': amount, 'p_reason': _reason.text.trim(),
      });
      if (!mounted) return;
      _reason.clear();
      await _loadSelected();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Comp Off balance updated.')));
    } catch (e) { if (mounted) setState(() => _error = smartHrErrorMessage(e)); }
    finally { if (mounted) setState(() => _saving = false); }
  }

  @override
  Widget build(BuildContext context) {
    final selected = _employees.where((e) => e['id']?.toString() == _employeeId).toList();
    final name = selected.isEmpty ? 'Select employee' : (selected.first['full_name']?.toString().trim().isNotEmpty == true ? selected.first['full_name'].toString() : 'Unnamed employee');
    return Scaffold(
      appBar: AppBar(title: const Text('Comp Off Adjustments')),
      body: RefreshIndicator(onRefresh: _loadEmployees, child: ListView(padding: const EdgeInsets.all(16), children: [
        const SmartHrSectionHeader(
          title: 'Comp Off Adjustments',
          subtitle: 'Manually credit or deduct employee Comp Off balance with audit logs',
          icon: Icons.tune_rounded,
        ),
        const SizedBox(height: 8),
        Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SmartHrSectionTitle(title: 'HR Manual Balance Update', icon: Icons.account_balance_wallet_outlined),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(key: ValueKey('$_employeeId-${_employees.length}'), initialValue: _employees.any((e) => e['id'].toString() == _employeeId) ? _employeeId : null, isExpanded: true, decoration: const InputDecoration(labelText: 'Employee', border: OutlineInputBorder()),
            items: _employees.map((e) => DropdownMenuItem(value: e['id'].toString(), child: Text((e['full_name']?.toString().trim().isNotEmpty == true) ? e['full_name'].toString() : 'Unnamed employee', maxLines: 1, overflow: TextOverflow.ellipsis))).toList(),
            onChanged: _saving ? null : (v) async { setState(() { _employeeId = v; _balance = null; }); await _loadSelected(); }),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [Color(0xFF0A3168), Color(0xFF0756B8)]),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, style: const TextStyle(fontWeight: FontWeight.w700, color: Colors.white70)),
              const SizedBox(height: 4),
              Text('Current balance: ${_balance?.toStringAsFixed(2) ?? '—'} day(s)', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: Colors.white)),
            ]),
          ),
          const SizedBox(height: 12),
          TextField(controller: _amount, keyboardType: const TextInputType.numberWithOptions(signed: true, decimal: true), decoration: const InputDecoration(labelText: 'Adjustment days', helperText: 'Use +0.5 / +1.0 to add, -0.5 / -1.0 to deduct', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(
            controller: _reason,
            minLines: 2,
            maxLines: 3,
            maxLength: 500,
            decoration: const InputDecoration(
              labelText: 'Reason *',
              helperText: 'Minimum 3 characters required',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(onPressed: _saving || _loading ? null : _save, icon: const Icon(Icons.save_outlined), label: Text(_saving ? 'Saving...' : 'Update balance')),
        ]))),
        if (_error != null) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(_error!, style: const TextStyle(color: Colors.red))),
        const SizedBox(height: 16),
        const SmartHrSectionTitle(title: 'Adjustment History', icon: Icons.history_rounded),
        if (_history.isEmpty) const SmartHrEmptyCard(icon: Icons.history_toggle_off, title: 'No manual adjustments yet', subtitle: 'Balance updates for this employee will appear here.'),
        ..._history.map((r) {
          final days = (num.tryParse('${r['adjustment_days'] ?? 0}') ?? 0).toDouble();
          final dt = DateTime.tryParse('${r['created_at'] ?? ''}')?.toLocal();
          final stamp = dt == null
              ? '${r['created_at'] ?? ''}'
              : '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
          return Card(child: ListTile(
            leading: CircleAvatar(
              backgroundColor: (days >= 0 ? const Color(0xFF16A34A) : const Color(0xFFDC2626)).withValues(alpha: 0.12),
              child: Icon(days >= 0 ? Icons.add_rounded : Icons.remove_rounded, color: days >= 0 ? const Color(0xFF16A34A) : const Color(0xFFDC2626)),
            ),
            title: SmartHrStatusPill(
              '${days > 0 ? '+' : ''}${days.toStringAsFixed(2)} day(s)',
              color: days >= 0 ? const Color(0xFF16A34A) : const Color(0xFFDC2626),
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('${r['reason']}\nBy ${r['adjusted_by_name']} • $stamp'),
            ),
            isThreeLine: true,
          ));
        }),
      ])),
    );
  }
}
