import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'corporate_module_ui.dart';
import 'phase19_theme.dart';
import 'smarthr_dialog_utils.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_theme.dart';

/// Dedicated full-page workspace for creating Bonus, Incentive, or Arrears
/// payouts in bulk or with a common amount across active employees.
class BulkExtraPaymentPage extends StatefulWidget {
  const BulkExtraPaymentPage({
    super.key,
    required this.kind,
    required this.people,
    required this.branchLabels,
    required this.departmentLabels,
  });

  final String kind;
  final List<Map<String, dynamic>> people;
  final Map<String, String> branchLabels;
  final Map<String, String> departmentLabels;

  @override
  State<BulkExtraPaymentPage> createState() => _BulkExtraPaymentPageState();
}

class _BulkExtraPaymentPageState extends State<BulkExtraPaymentPage> {
  final db = Supabase.instance.client;
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _commonAmountController = TextEditingController();
  final Map<String, TextEditingController> _amountControllers = {};
  final Map<String, TextEditingController> _reasonControllers = {};
  final Set<String> _chosenIds = {};
  final Set<String> _savingIds = {};

  late DateTime _period;
  String _query = '';
  String _branch = 'All';
  String _department = 'All';
  String _mode = 'Separate';
  bool _savingBulk = false;
  bool _didSaveAny = false;

  @override
  void initState() {
    super.initState();
    _period = DateTime(DateTime.now().year, DateTime.now().month);
    for (final p in widget.people) {
      final id = p['id'].toString();
      _amountControllers[id] = TextEditingController();
      _reasonControllers[id] = TextEditingController(text: widget.kind);
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _commonAmountController.dispose();
    for (final c in _amountControllers.values) {
      c.dispose();
    }
    for (final c in _reasonControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  String _employeeName(Map<String, dynamic> p) =>
      '${p['full_name'] ?? 'Employee'}';

  String _periodKey() => DateTime(_period.year, _period.month)
      .toIso8601String()
      .substring(0, 10);

  String _periodLabel() =>
      '${_period.year}-${_period.month.toString().padLeft(2, '0')}';

  List<Map<String, dynamic>> get _filteredPeople {
    return widget.people.where((p) {
      final text =
          '${p['full_name'] ?? ''} ${p['employee_code'] ?? ''}'.toLowerCase();
      return (_query.isEmpty || text.contains(_query)) &&
          (_branch == 'All' || p['branch_id']?.toString() == _branch) &&
          (_department == 'All' || p['department_id']?.toString() == _department);
    }).toList();
  }

  double? _validPositiveAmount(String raw) {
    final v = double.tryParse(raw.trim());
    if (v == null || !v.isFinite || v <= 0) return null;
    return v;
  }

  Future<void> _saveSingle(Map<String, dynamic> person) async {
    final id = person['id'].toString();
    if (_savingBulk || _savingIds.contains(id)) return;
    final amount = _validPositiveAmount(_amountControllers[id]!.text);
    final reason = _reasonControllers[id]!.text.trim();
    if (amount == null || reason.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter a valid positive amount and remarks (min 1 char).'),
        ),
      );
      return;
    }
    setState(() => _savingIds.add(id));
    try {
      await db.rpc('extra_create', params: {
        'p_employee': id,
        'p_kind': widget.kind,
        'p_amount': amount,
        'p_period': _periodKey(),
        'p_reason': reason,
        'p_mode': _mode,
      });
      _didSaveAny = true;
      if (!mounted) return;
      setState(() {
        _chosenIds.remove(id);
        _amountControllers[id]!.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${_employeeName(person)} saved successfully.')),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(smartHrErrorMessage(e))),
        );
      }
    } finally {
      if (mounted) setState(() => _savingIds.remove(id));
    }
  }

  void _applyCommonToSelected() {
    if (_chosenIds.isEmpty) return;
    final value = _validPositiveAmount(_commonAmountController.text);
    if (value == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid positive common amount.')),
      );
      return;
    }
    final formatted =
        value.toStringAsFixed(2).replaceAll(RegExp(r'\.?0+$'), '');
    setState(() {
      for (final id in _chosenIds) {
        _amountControllers[id]!.text = formatted;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Applied INR $formatted to ${_chosenIds.length} selected employee(s).',
        ),
      ),
    );
  }

  Future<void> _updateCommonForAllFiltered(List<Map<String, dynamic>> filtered) async {
    if (filtered.isEmpty || _savingBulk) return;
    final value = _validPositiveAmount(_commonAmountController.text);
    if (value == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid positive common amount.')),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: SmartHrDialogHeader(
          icon: Icons.payments_outlined,
          title: 'Create Common ${widget.kind}',
          subtitle: 'Saves this payout for every filtered employee',
        ),
        content: SmartHrDialogWidth(
          maxWidth: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SmartHrDialogInfoCard(
                rows: [
                  ('Payment Type', widget.kind),
                  ('Employees', '${filtered.length} filtered employee(s)'),
                  ('Amount', 'INR ${value.toStringAsFixed(2)}'),
                  ('Mode & Period', '$_mode (${_periodLabel()})'),
                ],
              ),
              const SizedBox(height: 12),
              const SmartHrDialogNotice(
                text:
                    'Uses each employee\'s remarks field (defaulting to the payment type) and records the payout immediately.',
              ),
            ],
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.done_all, size: 18),
            label: Text('Save for ${filtered.length} Employees'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final payload = <Map<String, dynamic>>[];
    for (final p in filtered) {
      final id = p['id'].toString();
      final r = _reasonControllers[id]!.text.trim();
      payload.add({
        'id': id,
        'name': _employeeName(p),
        'amount': value,
        'reason': r.isEmpty ? widget.kind : r,
      });
    }
    await _savePayload(payload);
  }

  Future<void> _saveSelected() async {
    if (_chosenIds.isEmpty || _savingBulk) return;
    final commonFallback = _validPositiveAmount(_commonAmountController.text);
    final payload = <Map<String, dynamic>>[];
    for (final p in widget.people) {
      final id = p['id'].toString();
      if (!_chosenIds.contains(id)) continue;
      final rawAmount = _amountControllers[id]!.text.trim();
      final amount = (rawAmount.isEmpty || (double.tryParse(rawAmount) ?? 0) == 0)
          ? commonFallback
          : _validPositiveAmount(rawAmount);
      final reason = _reasonControllers[id]!.text.trim();
      if (amount == null || reason.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${_employeeName(p)} needs a valid positive amount and remarks (min 1 char).',
            ),
          ),
        );
        return;
      }
      payload.add({
        'id': id,
        'name': _employeeName(p),
        'amount': amount,
        'reason': reason,
      });
    }
    await _savePayload(payload);
  }

  Future<void> _savePayload(List<Map<String, dynamic>> payload) async {
    if (payload.isEmpty || _savingBulk) return;
    setState(() => _savingBulk = true);
    var saved = 0;
    final failures = <String>[];
    final succeeded = <String>{};
    try {
      for (final item in payload) {
        final id = item['id'].toString();
        try {
          await db.rpc('extra_create', params: {
            'p_employee': id,
            'p_kind': widget.kind,
            'p_amount': item['amount'],
            'p_period': _periodKey(),
            'p_reason': item['reason'],
            'p_mode': _mode,
          });
          saved++;
          succeeded.add(id);
          _didSaveAny = true;
        } catch (e) {
          failures.add('${item['name']}: ${smartHrErrorMessage(e)}');
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _savingBulk = false;
          for (final id in succeeded) {
            _chosenIds.remove(id);
            _amountControllers[id]!.clear();
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              failures.isEmpty
                  ? 'Saved ${widget.kind} for $saved employee(s).'
                  : '$saved saved; ${failures.length} failed (${failures.first}).',
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredPeople;
    final withAmount = widget.people
        .where((p) => _validPositiveAmount(_amountControllers[p['id'].toString()]!.text) != null)
        .length;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && mounted) Navigator.pop(context, _didSaveAny);
      },
      child: Theme(
        data: phase19Theme(context),
        child: Scaffold(
          appBar: AppBar(
            title: Text('Bulk ${widget.kind} Update'),
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () => Navigator.pop(context, _didSaveAny),
            ),
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1080),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  SmartHrSectionHeader(
                    title: 'Bulk ${widget.kind} Management',
                    subtitle:
                        'Set common or per-employee payouts across active staff',
                    icon: Icons.payments_outlined,
                  ),
                  const SizedBox(height: 10),
                  CorporateMetricStrip(items: [
                    CorporateMetricItem(
                      'Active Employees',
                      '${widget.people.length}',
                      Icons.people_outline,
                      const Color(0xFF0756B8),
                    ),
                    CorporateMetricItem(
                      'Amounts Entered',
                      '$withAmount',
                      Icons.currency_rupee,
                      const Color(0xFF15803D),
                    ),
                    CorporateMetricItem(
                      'Payroll Period',
                      _periodLabel(),
                      Icons.calendar_month_outlined,
                      const Color(0xFF008F88),
                    ),
                    CorporateMetricItem(
                      'Selected',
                      '${_chosenIds.length}',
                      Icons.checklist_rounded,
                      const Color(0xFF7C3AED),
                    ),
                  ]),
                  const SizedBox(height: 14),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Common ${widget.kind} & Payout Settings',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF10294B),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              SizedBox(
                                width: 170,
                                child: DropdownButtonFormField<String>(
                                  initialValue: _mode,
                                  decoration: const InputDecoration(
                                    labelText: 'Payment mode',
                                    isDense: true,
                                  ),
                                  items: const [
                                    DropdownMenuItem(
                                      value: 'Separate',
                                      child: Text('Separate'),
                                    ),
                                    DropdownMenuItem(
                                      value: 'With salary',
                                      child: Text('With salary'),
                                    ),
                                  ],
                                  onChanged: _savingBulk
                                      ? null
                                      : (v) => setState(
                                            () => _mode = v ?? 'Separate',
                                          ),
                                ),
                              ),
                              OutlinedButton.icon(
                                onPressed: _savingBulk
                                    ? null
                                    : () async {
                                        final d = await showDatePicker(
                                          context: context,
                                          initialDate: _period,
                                          firstDate: DateTime(2020),
                                          lastDate: DateTime(2100),
                                        );
                                        if (d != null && mounted) {
                                          setState(
                                            () => _period = DateTime(d.year, d.month),
                                          );
                                        }
                                      },
                                icon: const Icon(Icons.event, size: 18),
                                label: Text('Period: ${_periodLabel()}'),
                              ),
                              SizedBox(
                                width: 220,
                                child: SmartHrKeyboardField(
                                  controller: _commonAmountController,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                                  decoration: const InputDecoration(
                                    labelText: 'Common amount (INR)',
                                    prefixIcon: Icon(Icons.currency_rupee),
                                    isDense: true,
                                  ),
                                ),
                              ),
                              OutlinedButton.icon(
                                onPressed: _savingBulk || _chosenIds.isEmpty
                                    ? null
                                    : _applyCommonToSelected,
                                icon: const Icon(Icons.fact_check_outlined, size: 18),
                                label: Text(
                                  'Apply to Selected (${_chosenIds.length})',
                                ),
                              ),
                              FilledButton.icon(
                                onPressed: _savingBulk || filtered.isEmpty
                                    ? null
                                    : () => _updateCommonForAllFiltered(filtered),
                                icon: const Icon(Icons.done_all, size: 18),
                                label: Text(
                                  'Save Common for All (${filtered.length})',
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              SizedBox(
                                width: 240,
                                child: SmartHrKeyboardField(
                                  controller: _searchController,
                                  decoration: InputDecoration(
                                    labelText: 'Search employee name or ID',
                                    prefixIcon: const Icon(Icons.search),
                                    suffixIcon: _query.isEmpty
                                        ? null
                                        : IconButton(
                                            icon: const Icon(Icons.clear),
                                            onPressed: () {
                                              _searchController.clear();
                                              setState(() => _query = '');
                                            },
                                          ),
                                  ),
                                  onChanged: (v) => setState(
                                    () => _query = v.trim().toLowerCase(),
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: 200,
                                child: DropdownButtonFormField<String>(
                                  initialValue: _branch == 'All' ||
                                          widget.branchLabels
                                              .containsKey(_branch)
                                      ? _branch
                                      : 'All',
                                  isExpanded: true,
                                  decoration: const InputDecoration(
                                    labelText: 'Branch',
                                    isDense: true,
                                  ),
                                  items: [
                                    const DropdownMenuItem(
                                      value: 'All',
                                      child: Text('All branches'),
                                    ),
                                    ...widget.branchLabels.entries.map(
                                      (e) => DropdownMenuItem(
                                        value: e.key,
                                        child: Text(
                                          e.value,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ),
                                  ],
                                  onChanged: (v) => setState(
                                    () => _branch = v ?? 'All',
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: 200,
                                child: DropdownButtonFormField<String>(
                                  initialValue: _department == 'All' ||
                                          widget.departmentLabels
                                              .containsKey(_department)
                                      ? _department
                                      : 'All',
                                  isExpanded: true,
                                  decoration: const InputDecoration(
                                    labelText: 'Department',
                                    isDense: true,
                                  ),
                                  items: [
                                    const DropdownMenuItem(
                                      value: 'All',
                                      child: Text('All departments'),
                                    ),
                                    ...widget.departmentLabels.entries.map(
                                      (e) => DropdownMenuItem(
                                        value: e.key,
                                        child: Text(
                                          e.value,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ),
                                  ],
                                  onChanged: (v) => setState(
                                    () => _department = v ?? 'All',
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            children: [
                              TextButton.icon(
                                onPressed: filtered.isEmpty
                                    ? null
                                    : () => setState(() {
                                          _chosenIds.addAll(
                                            filtered.map((p) => p['id'].toString()),
                                          );
                                        }),
                                icon: const Icon(Icons.select_all, size: 18),
                                label: Text(
                                  'Select all filtered (${filtered.length})',
                                ),
                              ),
                              TextButton(
                                onPressed: _chosenIds.isEmpty
                                    ? null
                                    : () => setState(_chosenIds.clear),
                                child: const Text('Clear selection'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                    child: Text(
                      'Employees (${filtered.length})',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF10294B),
                      ),
                    ),
                  ),
                  if (filtered.isEmpty)
                    const SmartHrEmptyCard(
                      icon: Icons.people_outline,
                      title: 'No matching employees',
                      subtitle: 'Adjust your search or unit filters.',
                    )
                  else
                    for (final person in filtered)
                      Builder(
                        builder: (context) {
                          final id = person['id'].toString();
                          final rowBusy =
                              _savingBulk || _savingIds.contains(id);
                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      Checkbox(
                                        value: _chosenIds.contains(id),
                                        onChanged: rowBusy
                                            ? null
                                            : (v) => setState(() {
                                                  if (v == true) {
                                                    _chosenIds.add(id);
                                                  } else {
                                                    _chosenIds.remove(id);
                                                  }
                                                }),
                                      ),
                                      Expanded(
                                        child: Text(
                                          '${_employeeName(person)}  •  ${person['employee_code'] ?? 'ID not assigned'}',
                                          style: const TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF10294B),
                                          ),
                                        ),
                                      ),
                                      FilledButton.tonalIcon(
                                        onPressed: rowBusy
                                            ? null
                                            : () => _saveSingle(person),
                                        icon: _savingIds.contains(id)
                                            ? const SizedBox(
                                                width: 15,
                                                height: 15,
                                                child:
                                                    CircularProgressIndicator(
                                                  strokeWidth: 2,
                                                ),
                                              )
                                            : const Icon(
                                                Icons.save_outlined,
                                                size: 18,
                                              ),
                                        label: const Text('Save'),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      SizedBox(
                                        width: 160,
                                        child: SmartHrKeyboardField(
                                          controller: _amountControllers[id],
                                          keyboardType:
                                              const TextInputType.numberWithOptions(
                                            decimal: true,
                                          ),
                                          onChanged: (_) => setState(() {}),
                                          decoration: const InputDecoration(
                                            labelText: 'Amount (INR)',
                                            isDense: true,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: SmartHrKeyboardField(
                                          controller: _reasonControllers[id],
                                          maxLength: 500,
                                          decoration: const InputDecoration(
                                            labelText: 'Remarks *',
                                            helperText:
                                                'Minimum 1 character required',
                                            isDense: true,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                  const SizedBox(height: 80),
                ],
              ),
            ),
          ),
          bottomNavigationBar: Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: Color(0xFFDCE7F5))),
              boxShadow: [
                BoxShadow(
                  color: Color(0x120E2954),
                  blurRadius: 12,
                  offset: Offset(0, -3),
                ),
              ],
            ),
            child: SafeArea(
              top: false,
              child: Center(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1080),
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'Selected: ${_chosenIds.length} employee(s)',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF10294B),
                        ),
                      ),
                      FilledButton.icon(
                        onPressed: _savingBulk || _chosenIds.isEmpty
                            ? null
                            : _saveSelected,
                        icon: _savingBulk
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.save, size: 18),
                        label: Text('Save All (${_chosenIds.length})'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
