import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';

class EmployeeCompOffHistoryPage extends StatefulWidget {
  const EmployeeCompOffHistoryPage({super.key});

  @override
  State<EmployeeCompOffHistoryPage> createState() => _EmployeeCompOffHistoryPageState();
}

class _EmployeeCompOffHistoryPageState extends State<EmployeeCompOffHistoryPage> {
  final client = Supabase.instance.client;
  bool loading = false;
  String? error;
  double balance = 0;
  List<Map<String, dynamic>> entries = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() { loading = true; error = null; });
    try {
      final user = client.auth.currentUser;
      if (user == null) throw Exception('Please sign in again.');
      final values = await Future.wait([
        client.rpc('smarthr_comp_off_balance', params: {'p_employee_id': user.id}),
        client.rpc('smarthr_my_comp_off_ledger'),
      ]);
      if (!mounted) return;
      setState(() {
        balance = (num.tryParse('${values[0] ?? 0}') ?? 0).toDouble();
        entries = List<Map<String, dynamic>>.from(values[1] as List);
      });
    } catch (e) {
      if (mounted) setState(() => error = smartHrErrorMessage(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  double get credits => entries.where((e) => (num.tryParse('${e['days'] ?? 0}') ?? 0) > 0)
      .fold<double>(0, (sum, e) => sum + (num.tryParse('${e['days'] ?? 0}') ?? 0).toDouble());
  double get used => entries.where((e) => e['event_type'] == 'Used')
      .fold<double>(0, (sum, e) => sum + (num.tryParse('${e['days'] ?? 0}') ?? 0).toDouble().abs());

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('My Comp Off History'),
        actions: [IconButton(tooltip: 'Refresh', onPressed: loading ? null : load,
          icon: const Icon(Icons.refresh_rounded))],
      ),
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const SmartHrSectionHeader(
              title: 'My Comp Off Balance',
              subtitle: 'Track earned credits, used leave, and HR adjustments',
              icon: Icons.event_available_outlined,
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
                const Text('Available Comp Off Balance', style: TextStyle(color: Colors.white70, fontSize: 13)),
                const SizedBox(height: 6),
                Text('${balance.toStringAsFixed(2)} days',
                  style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800)),
                const SizedBox(height: 14),
                Row(children: [
                  Expanded(child: _summary('Total credited', credits, Icons.add_circle_outline)),
                  Expanded(child: _summary('Total used', used, Icons.remove_circle_outline)),
                ]),
              ]),
            ),
            const SizedBox(height: 16),
            const SmartHrSectionTitle(title: 'Transaction History', icon: Icons.history_rounded),
            if (loading) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
            if (error != null) Card(child: Padding(padding: const EdgeInsets.all(14), child: Text('Unable to load history: $error', style: const TextStyle(color: Colors.red)))),
            if (!loading && error == null && entries.isEmpty)
              const SmartHrEmptyCard(
                icon: Icons.event_note_outlined,
                title: 'No Comp Off transactions yet',
                subtitle: 'Earned credits and approved Comp Off leaves appear here.',
              ),
            ...entries.map(_entryCard),
            const SizedBox(height: 20),
            const Center(child: Text('Developed by Vignesh', style: TextStyle(fontSize: 11, color: Colors.grey))),
          ],
        ),
      ),
    );
  }

  Widget _summary(String label, double value, IconData icon) => Row(children: [
    Icon(icon, color: Colors.white, size: 18),
    const SizedBox(width: 7),
    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(value.toStringAsFixed(2), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
      Text(label, style: const TextStyle(color: Colors.white70, fontSize: 11)),
    ])),
  ]);

  Widget _entryCard(Map<String, dynamic> entry) {
    final days = (entry['days'] as num?)?.toDouble() ?? 0;
    final positive = days >= 0;
    final color = positive ? const Color(0xFF0F9D83) : const Color(0xFFE05267);
    return Card(
      margin: const EdgeInsets.only(bottom: 9),
      child: ListTile(
        leading: CircleAvatar(backgroundColor: color.withValues(alpha: .12),
          child: Icon(positive ? Icons.add_rounded : Icons.remove_rounded, color: color)),
        title: Text('${entry['event_type'] ?? 'Transaction'}', style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text('${entry['event_date'] ?? ''}  •  ${entry['reason'] ?? ''}\nRecorded by ${entry['actor_name'] ?? 'HR'}',
          maxLines: 3, overflow: TextOverflow.ellipsis),
        isThreeLine: true,
        trailing: SmartHrStatusPill(
          '${days > 0 ? '+' : ''}${days.toStringAsFixed(2)} d',
          color: color,
        ),
      ),
    );
  }
}
