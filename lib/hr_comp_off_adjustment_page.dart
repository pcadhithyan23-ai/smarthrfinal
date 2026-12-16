import 'smarthr_error_messages.dart';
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
      final data = await _client.from('profiles').select('id,full_name').order('full_name').limit(1000);
      _employees = List<Map<String, dynamic>>.from(data);
      if (_employeeId == null && _employees.isNotEmpty) _employeeId = _employees.first['id'].toString();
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
    if (id == null || amount == null || amount == 0 || amount * 2 != (amount * 2).roundToDouble()) {
      setState(() => _error = 'Enter a non-zero adjustment in 0.5-day increments.'); return;
    }
    if (_reason.text.trim().length < 3) { setState(() => _error = 'Reason must contain at least 3 characters.'); return; }
    setState(() { _saving = true; _error = null; });
    try {
      await _client.rpc('smarthr_adjust_comp_off_balance', params: {
        'p_employee_id': id, 'p_adjustment_days': amount, 'p_reason': _reason.text.trim(),
      });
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
        Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('HR Manual Balance Update', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(key: ValueKey(_employeeId), initialValue: _employeeId, isExpanded: true, decoration: const InputDecoration(labelText: 'Employee', border: OutlineInputBorder()),
            items: _employees.map((e) => DropdownMenuItem(value: e['id'].toString(), child: Text((e['full_name']?.toString().trim().isNotEmpty == true) ? e['full_name'].toString() : 'Unnamed employee'))).toList(),
            onChanged: _saving ? null : (v) async { setState(() { _employeeId = v; _balance = null; }); await _loadSelected(); }),
          const SizedBox(height: 12),
          Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: Theme.of(context).colorScheme.primaryContainer, borderRadius: BorderRadius.circular(12)), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4), Text('Current balance: ${_balance?.toStringAsFixed(2) ?? '—'} day(s)', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          ])),
          const SizedBox(height: 12),
          TextField(controller: _amount, keyboardType: const TextInputType.numberWithOptions(signed: true, decimal: true), decoration: const InputDecoration(labelText: 'Adjustment days', helperText: 'Use +0.5 / +1.0 to add, -0.5 / -1.0 to deduct', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(controller: _reason, minLines: 2, maxLines: 3, decoration: const InputDecoration(labelText: 'Reason (required)', border: OutlineInputBorder())),
          const SizedBox(height: 14),
          FilledButton.icon(onPressed: _saving || _loading ? null : _save, icon: const Icon(Icons.save_outlined), label: Text(_saving ? 'Saving...' : 'Update balance')),
        ]))),
        if (_error != null) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(_error!, style: const TextStyle(color: Colors.red))),
        const SizedBox(height: 16),
        const Text('Adjustment history', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        if (_history.isEmpty) const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('No manual adjustments for this employee.'))),
        ..._history.map((r) {
          final days = (num.tryParse('${r['adjustment_days'] ?? 0}') ?? 0).toDouble();
          return Card(child: ListTile(
            leading: Icon(days >= 0 ? Icons.add_circle_outline : Icons.remove_circle_outline),
            title: Text('${days > 0 ? '+' : ''}${days.toStringAsFixed(2)} day(s)'),
            subtitle: Text('${r['reason']}\nBy ${r['adjusted_by_name']} · ${r['created_at']}'), isThreeLine: true,
          ));
        }),
      ])),
    );
  }
}
