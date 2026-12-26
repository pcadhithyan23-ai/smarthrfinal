import 'smarthr_dialog_utils.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class OrganizationPage extends StatefulWidget {
  const OrganizationPage({super.key});
  @override
  State<OrganizationPage> createState() => _OrganizationPageState();
}

class _OrganizationPageState extends State<OrganizationPage> {
  final db = Supabase.instance.client;
  final tables = const {'Branches': 'branches', 'Departments': 'departments', 'Designations': 'designations'};
  String section = 'Branches';
  List<Map<String, dynamic>> rows = [];
  bool loading = false;
  String? error;
  String search = '';
  String statusFilter = 'All';
  String sortOrder = 'Name A–Z';
  int _requestId = 0;

  @override
  void initState() { super.initState(); refresh(); }

  Future<void> refresh() async {
    final table = tables[section]!;
    final requestId = ++_requestId;
    setState(() { loading = true; error = null; });
    try {
      final columns = table == 'branches'
          ? 'id,name,active,latitude,longitude,geofence_radius_m'
          : 'id,name,active';
      final result = await db.from(table).select(columns).order('name');
      if (mounted && requestId == _requestId && tables[section] == table) setState(() => rows = List<Map<String, dynamic>>.from(result));
    } catch (e) { if (mounted && requestId == _requestId) setState(() => error = smartHrErrorMessage(e)); }
    finally { if (mounted && requestId == _requestId) setState(() => loading = false); }
  }

  Future<void> edit([Map<String, dynamic>? row]) async {
    final editingSection = section;
    final editingTable = tables[editingSection]!;
    final controller = TextEditingController(text: row?['name']?.toString() ?? '');
    final latitudeController = TextEditingController(text: row?['latitude']?.toString() ?? '');
    final longitudeController = TextEditingController(text: row?['longitude']?.toString() ?? '');
    final radiusController = TextEditingController(text: row?['geofence_radius_m']?.toString() ?? '');
    bool active = row?['active'] != false;
    bool saving = false;
    String? dialogError;
    dynamic savedUnitId = row?['id'];
    await showDialog<void>(context: context, builder: (ctx) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: SmartHrDialogHeader(
          icon: Icons.account_tree_outlined,
          title: row == null ? 'Add $editingSection' : 'Edit $editingSection',
          subtitle: editingTable == 'branches'
              ? 'Manage unit name and GPS punch geofence'
              : 'Configure organization unit name and status',
        ),
        content: SmartHrDialogWidth(maxWidth: 450, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SmartHrKeyboardField(
            controller: controller,
            maxLength: 100,
            onChanged: (_) { if (dialogError != null) update(() => dialogError = null); },
            decoration: const InputDecoration(labelText: 'Name *', border: OutlineInputBorder()),
          ),
          if (editingTable == 'branches') ...[
            const Divider(height: 24),
            Text('GPS Geofence Settings', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: SmartHrTheme.inkColor(context))),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: SmartHrKeyboardField(controller: latitudeController, onChanged: (_) { if (dialogError != null) update(() => dialogError = null); }, decoration: const InputDecoration(labelText: 'Latitude', hintText: 'e.g. 9.9312', border: OutlineInputBorder()), keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true))),
              const SizedBox(width: 10),
              Expanded(child: SmartHrKeyboardField(controller: longitudeController, onChanged: (_) { if (dialogError != null) update(() => dialogError = null); }, decoration: const InputDecoration(labelText: 'Longitude', hintText: 'e.g. 76.2673', border: OutlineInputBorder()), keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true))),
            ]),
            const SizedBox(height: 10),
            SmartHrKeyboardField(controller: radiusController, onChanged: (_) { if (dialogError != null) update(() => dialogError = null); }, decoration: const InputDecoration(labelText: 'Geofence Radius (meters)', border: OutlineInputBorder()), keyboardType: TextInputType.number),
            const SizedBox(height: 10),
            const SmartHrDialogNotice(text: 'Leave both coordinates empty to allow employee punches from anywhere. Otherwise set both coordinates and a positive radius.'),
          ],
          const SizedBox(height: 6),
          SmartHrSwitchTile(title: const Text('Active'), value: active,
            onChanged: saving ? null : (v) => update(() => active = v)),
          if (dialogError != null) ...[
            const SizedBox(height: 10),
            SmartHrDialogNotice(
              icon: Icons.error_outline_rounded,
              accent: Colors.red.shade700,
              text: dialogError!,
            ),
          ],
        ]))),
        actions: [
          OutlinedButton(onPressed: saving ? null : () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: saving ? null : () async {
            final name = controller.text.trim();
            final latitudeText = latitudeController.text.trim();
            final longitudeText = longitudeController.text.trim();
            final radiusText = radiusController.text.trim();
            double? latitude;
            double? longitude;
            int? radius;
            if (editingTable == 'branches') {
              if (latitudeText.isNotEmpty) latitude = double.tryParse(latitudeText);
              if (longitudeText.isNotEmpty) longitude = double.tryParse(longitudeText);
              if (radiusText.isNotEmpty) radius = int.tryParse(radiusText);
              if ((latitudeText.isEmpty) != (longitudeText.isEmpty) ||
                  (latitudeText.isNotEmpty && (latitude == null || !latitude.isFinite || latitude < -90 || latitude > 90)) ||
                  (longitudeText.isNotEmpty && (longitude == null || !longitude.isFinite || longitude < -180 || longitude > 180)) ||
                  (latitudeText.isNotEmpty && (radius == null || radius <= 0)) ||
                  (latitudeText.isEmpty && radiusText.isNotEmpty && (radius == null || radius <= 0))) {
                update(() => dialogError = 'Enter valid latitude (-90..90) and longitude (-180..180) together, and a positive radius when GPS is configured.');
                return;
              }
            }
            if (name.isEmpty) {
              update(() => dialogError = 'Enter a unit name.');
              return;
            }
            final duplicate = rows.any((unit) =>
              unit['id'] != row?['id'] &&
              '${unit['name'] ?? ''}'.trim().toLowerCase() == name.toLowerCase());
            if (duplicate) {
              update(() => dialogError = 'A unit with this name already exists.');
              return;
            }
            // Deactivation can affect employee assignment workflows.
            // Ask for confirmation before changing an active unit to inactive.
            if (row != null && row['active'] != false && !active) {
              final confirmed = await showDialog<bool>(
                context: ctx,
                builder: (confirmCtx) => AlertDialog(
                  title: const SmartHrDialogHeader(
                    icon: Icons.warning_amber_rounded,
                    accent: Colors.deepOrange,
                    title: 'Deactivate Unit?',
                    subtitle: 'Please confirm status change',
                  ),
                  content: SmartHrDialogWidth(
                    maxWidth: 400,
                    child: SmartHrDialogNotice(
                      icon: Icons.warning_amber_rounded,
                      accent: Colors.deepOrange,
                      text: 'Deactivate "$name"? Existing employee records are retained, but this unit will be marked inactive.',
                    ),
                  ),
                  actions: [
                    OutlinedButton(
                      onPressed: () => Navigator.pop(confirmCtx, false),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: Colors.deepOrange),
                      onPressed: () => Navigator.pop(confirmCtx, true),
                      child: const Text('Deactivate'),
                    ),
                  ],
                ),
              );
              if (confirmed != true || !ctx.mounted) return;
            }
            if (!ctx.mounted) return;
            update(() => saving = true);
            try {
              final saved = await db.rpc('hr_save_organization_unit', params: {
                'p_kind': editingTable, 'p_id': savedUnitId,
                'p_name': name, 'p_active': active,
              });
              if (savedUnitId == null && saved is String && saved.isNotEmpty) {
                savedUnitId = saved;
              }
              if (editingTable == 'branches') {
                dynamic branchId = savedUnitId;
                if (branchId == null || branchId.toString().isEmpty) {
                  final matches = await db.from('branches').select('id').eq('name', name).limit(1);
                  if (matches.isNotEmpty) branchId = matches.first['id'];
                }
                if (branchId == null) {
                  throw StateError('Branch was saved, but its ID could not be resolved for GPS settings. Re-open the branch and save GPS settings.');
                }
                savedUnitId = branchId;
                await db.rpc('hr_save_branch_geofence', params: {
                  'p_id': branchId, 'p_latitude': latitude,
                  'p_longitude': longitude, 'p_radius_m': radius,
                });
              }
              if (!ctx.mounted) return;
              Navigator.pop(ctx);
              await refresh();
            } catch (e) {
              if (ctx.mounted) {
                update(() {
                  saving = false;
                  dialogError = 'Save failed: ${smartHrErrorMessage(e)}';
                });
              }
            }
          }, child: Text(saving ? 'Saving...' : 'Save')),
        ],
      ),
    ));
    // Dialog TextField owns this controller until the dialog is dismissed.
    smarthrDisposeLater([controller, latitudeController, longitudeController, radiusController]);
    if (savedUnitId != row?['id'] && mounted) {
      await refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = rows.where((row) =>
      (statusFilter == 'All' || (statusFilter == 'Active' ? row['active'] != false : row['active'] == false)) &&
      (search.isEmpty || '${row['name'] ?? ''}'.toLowerCase().contains(search))
    ).toList();
    visible.sort((a, b) {
      final aName = '${a['name'] ?? ''}'.toLowerCase();
      final bName = '${b['name'] ?? ''}'.toLowerCase();
      final nameComparison = aName.compareTo(bName);
      switch (sortOrder) {
        case 'Name Z–A': return -nameComparison;
        case 'Active first':
          final activeComparison = (a['active'] == false ? 1 : 0)
              .compareTo(b['active'] == false ? 1 : 0);
          return activeComparison != 0 ? activeComparison : nameComparison;
        case 'Inactive first':
          final inactiveComparison = (a['active'] == false ? 0 : 1)
              .compareTo(b['active'] == false ? 0 : 1);
          return inactiveComparison != 0 ? inactiveComparison : nameComparison;
        default: return nameComparison;
      }
    });
    return Scaffold(
      appBar: AppBar(title: const Text('Organization Management')),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SmartHrReveal(delayMs: 70, child: const SmartHrSectionHeader(title: 'Organization', subtitle: 'Manage branches, departments and designations', icon: Icons.account_tree_outlined)),
                  const SizedBox(height: 12),
                  SmartHrSingleRowSegmentBar<String>(
                    selected: section,
                    onSelected: (name) {
                      setState(() { section = name; rows = []; search = ''; statusFilter = 'All'; sortOrder = 'Name A–Z'; loading = true; }); refresh();
                    },
                    options: [
                      for (final name in tables.keys)
                        SmartHrSegmentOption(value: name, label: name),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SmartHrKeyboardField(
                            decoration: const InputDecoration(
                              prefixIcon: Icon(Icons.search),
                              labelText: 'Search organization units',
                            ),
                            onChanged: (value) => setState(() => search = value.trim().toLowerCase()),
                          ),
                          const SizedBox(height: 10),
                          SmartHrSingleRowSegmentBar<String>(
                            selected: statusFilter,
                            onSelected: (status) => setState(() => statusFilter = status),
                            options: const [
                              SmartHrSegmentOption(value: 'All', label: 'All'),
                              SmartHrSegmentOption(value: 'Active', label: 'Active'),
                              SmartHrSegmentOption(value: 'Inactive', label: 'Inactive'),
                            ],
                          ),
                          const SizedBox(height: 10),
                          DropdownButtonFormField<String>(
                            isExpanded: true,
                            initialValue: sortOrder,
                            decoration: const InputDecoration(
                              labelText: 'Sort order',
                              prefixIcon: Icon(Icons.sort_rounded),
                            ),
                            items: ['Name A–Z', 'Name Z–A', 'Active first', 'Inactive first']
                                .map((value) => DropdownMenuItem(value: value, child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis)))
                                .toList(),
                            onChanged: (value) { if (value != null) setState(() => sortOrder = value); },
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(child: Text(
                      '$section (${rows.where((unit) => unit['active'] != false).length} active / ${rows.length} total)',
                      style: Theme.of(context).textTheme.titleMedium)),
                    IconButton(tooltip: 'Refresh organization units', onPressed: loading ? null : refresh, icon: const Icon(Icons.refresh)),
                    FilledButton.icon(onPressed: () => edit(), icon: const Icon(Icons.add), label: const Text('Add')),
                  ]),
                  if (error != null) Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: SelectableText(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  ),
                ],
              ),
            ),
          ),
          if (loading)
            const SliverPadding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverToBoxAdapter(child: SmartHrSkeletonLoader.page(rows: 5, withMetrics: false)),
            )
          else if (visible.isEmpty)
            const SliverPadding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              sliver: SliverToBoxAdapter(
                child: SmartHrEmptyCard(
                  icon: Icons.account_tree_outlined,
                  title: 'No matching organization units',
                  subtitle: 'Adjust your search, status filter, or add a new unit.',
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              sliver: SliverList.builder(
                itemCount: visible.length,
                itemBuilder: (context, i) {
                  final row = visible[i];
                  final dark = SmartHrTheme.isDark(context);
                  final isActive = row['active'] != false;
                  final statusColor = isActive ? const Color(0xFF059669) : const Color(0xFFD97706);
                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      leading: CircleAvatar(
                        radius: 20,
                        backgroundColor: SmartHrTheme.primary.withValues(alpha: dark ? .20 : .12),
                        child: Icon(
                          section == 'Branches' ? Icons.business_outlined : Icons.account_tree_outlined,
                          size: 20,
                          color: dark ? const Color(0xFF60A5FA) : SmartHrTheme.primary,
                        ),
                      ),
                      title: Text('${row['name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 5),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            SmartHrStatusPill(isActive ? 'Active' : 'Inactive', color: statusColor),
                            if (section == 'Branches')
                              Text(
                                row['latitude'] != null && row['longitude'] != null
                                    ? 'GPS geofence: ${row['geofence_radius_m'] ?? 'Radius not set'} m'
                                    : 'GPS geofence not configured',
                                style: TextStyle(fontSize: 12, color: SmartHrTheme.mutedInk(context)),
                              ),
                          ],
                        ),
                      ),
                      trailing: Icon(Icons.edit_outlined, color: SmartHrTheme.mutedInk(context)),
                      onTap: () => edit(row),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
