import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'hr_comp_off_adjustment_page.dart';
import 'hr_comp_off_history_page.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';

class HrCompOffBalanceOverviewPage extends StatefulWidget {
  const HrCompOffBalanceOverviewPage({super.key});
  @override
  State<HrCompOffBalanceOverviewPage> createState() => _HrCompOffBalanceOverviewPageState();
}

class _HrCompOffBalanceOverviewPageState extends State<HrCompOffBalanceOverviewPage> {
  final client = Supabase.instance.client;
  final searchController = TextEditingController();
  List<Map<String, dynamic>> rows = [];
  bool loading = false;
  String? error;

  @override
  void initState() { super.initState(); load(); }
  @override
  void dispose() { searchController.dispose(); super.dispose(); }

  Future<void> load() async {
    setState(() { loading = true; error = null; });
    try {
      final data = await client.rpc('smarthr_comp_off_balance_overview');
      if (!mounted) return;
      setState(() => rows = List<Map<String, dynamic>>.from(data));
    } catch (e) {
      if (mounted) setState(() => error = smartHrErrorMessage(e));
    } finally { if (mounted) setState(() => loading = false); }
  }

  double amount(Map<String, dynamic> r, String key) =>
      (num.tryParse('${r[key] ?? 0}') ?? 0).toDouble();
  List<Map<String, dynamic>> get filtered {
    final q = searchController.text.trim().toLowerCase();
    if (q.isEmpty) return rows;
    return rows.where((r) => (r['employee_name'] ?? '').toString().toLowerCase().contains(q)).toList();
  }
  double get totalBalance => rows.fold(0, (s, r) => s + amount(r, 'available_balance'));
  double get totalCredits => rows.fold(0, (s, r) => s + amount(r, 'total_credits'));
  double get totalUsed => rows.fold(0, (s, r) => s + amount(r, 'total_used'));

  @override
  Widget build(BuildContext context) {
    final list = filtered;
    return Scaffold(
      appBar: AppBar(title: const Text('Comp Off Management'), actions: [
        IconButton(tooltip: 'Refresh', onPressed: loading ? null : load, icon: const Icon(Icons.refresh_rounded)),
      ]),
      body: RefreshIndicator(onRefresh: load, child: ListView(
        padding: const EdgeInsets.all(16), children: [
          const SmartHrSectionHeader(
            title: 'Comp Off Management',
            subtitle: 'Monitor balances, credits, usage, and manual HR adjustments',
            icon: Icons.event_available_rounded,
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [Color(0xFF0A3168), Color(0xFF0756B8), Color(0xFF1482DB)]),
              borderRadius: BorderRadius.circular(20),
              boxShadow: const [BoxShadow(color: Color(0x2007479E), blurRadius: 18, offset: Offset(0, 6))],
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Organization Comp Off Balance', style: TextStyle(color: Colors.white70, fontSize: 13)),
              const SizedBox(height: 6),
              Text('${totalBalance.toStringAsFixed(2)} days', style: const TextStyle(color: Colors.white, fontSize: 29, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: _metric('Credits', totalCredits)),
                Expanded(child: _metric('Used', totalUsed)),
                Expanded(child: _metric('Employees', rows.length.toDouble(), integer: true)),
              ]),
            ]),
          ),
          const SizedBox(height: 14),
          SmartHrResponsiveGrid(
            mobileColumns: 2,
            tabletColumns: 2,
            desktopColumns: 2,
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                onPressed: () => Navigator.push(context, MaterialPageRoute(
                  builder: (_) => const HrCompOffAdjustmentPage(),
                )).then((_) { if (mounted) load(); }),
                icon: const Icon(Icons.tune_rounded, size: 18),
                label: const Text('Adjust balance', maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              OutlinedButton.icon(
                onPressed: () => Navigator.push(context, MaterialPageRoute(
                  builder: (_) => const HrCompOffHistoryPage(),
                )).then((_) { if (mounted) load(); }),
                icon: const Icon(Icons.history_rounded, size: 18),
                label: const Text('History & reports', maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
          const SizedBox(height: 14),
          TextField(
            controller: searchController,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Search employee', prefixIcon: const Icon(Icons.search),
              suffixIcon: searchController.text.isEmpty ? null : IconButton(
                tooltip: 'Clear search', icon: const Icon(Icons.close),
                onPressed: () { searchController.clear(); setState(() {}); },
              ), border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          const SmartHrSectionTitle(title: 'Employee Balances', icon: Icons.groups_outlined),
          if (loading) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
          if (error != null) Card(child: Padding(padding: const EdgeInsets.all(14), child: Text('Unable to load balances: $error', style: const TextStyle(color: Colors.red)))),
          if (!loading && error == null && list.isEmpty)
            const SmartHrEmptyCard(
              icon: Icons.event_busy_outlined,
              title: 'No employee balances found',
              subtitle: 'Balances appear once employees receive Comp Off credits or adjustments.',
            ),
          ...list.map((r) {
            final balance = amount(r, 'available_balance');
            return Card(margin: const EdgeInsets.only(bottom: 10), child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: () => Navigator.push(context, MaterialPageRoute(
                builder: (_) => HrCompOffHistoryPage(initialEmployeeId: r['employee_id'].toString()),
              )),
              child: Padding(
                padding: const EdgeInsets.all(15), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    CircleAvatar(
                      backgroundColor: const Color(0xFFEAF2FF),
                      child: const Icon(Icons.person_outline, color: SmartHrTheme.primary),
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: Text((r['employee_name'] ?? 'Employee').toString(), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
                    SmartHrStatusPill(
                      '${balance.toStringAsFixed(2)} d',
                      color: balance > 0 ? const Color(0xFF0F9D83) : const Color(0xFF64748B),
                    ),
                    const SizedBox(width: 4),
                    const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8)),
                  ]),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF6F9FF),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: SmartHrResponsiveGrid(
                      mobileColumns: 3,
                      tabletColumns: 3,
                      desktopColumns: 3,
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        _detail('Credits', amount(r, 'total_credits')),
                        _detail('Used', amount(r, 'total_used')),
                        _detail('Adjustments', amount(r, 'manual_adjustments'), signed: true),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text('Tap to view employee ledger', style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B))),
                ]),
              ),
            ));
          }),
          const SizedBox(height: 20),
          const Center(child: Text('Developed by Vignesh', style: TextStyle(fontSize: 11, color: Colors.grey))),
        ],
      )),
    );
  }

  Widget _metric(String label, double value, {bool integer = false}) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(integer ? value.toStringAsFixed(0) : value.toStringAsFixed(2), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 17)),
    Text(label, style: const TextStyle(color: Colors.white70, fontSize: 11)),
  ]);
  Widget _detail(String label, double value, {bool signed = false}) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(label, style: TextStyle(fontSize: 11, color: Colors.grey[600])),
    Text('${signed && value > 0 ? '+' : ''}${value.toStringAsFixed(2)} d', style: const TextStyle(fontWeight: FontWeight.w700)),
  ]);
}
