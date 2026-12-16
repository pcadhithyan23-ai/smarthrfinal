import 'smarthr_dialog_utils.dart';
import 'smarthr_excel_style.dart';
import 'employee_code_lookup.dart';
import 'extra_payment_pdf.dart';
import 'phase19_theme.dart';
import 'advanced_payroll_page.dart';
import 'smarthr_keyboard_field.dart';
import 'payroll_payment_page.dart';
import 'salary_email_page.dart';
import 'smarthr_help_note.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_payslip_pdf.dart';
import 'corporate_module_ui.dart';
import 'smarthr_theme.dart';
import 'dart:convert';
import 'package:excel/excel.dart' as xl;
import 'xlsx_export.dart' as xlsx_export;
import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'csv_export.dart' as csv_export;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class PayrollPage extends StatefulWidget {
  const PayrollPage({super.key, this.admin = false, this.canDistributeSalary = false});
  final bool admin;
  final bool canDistributeSalary;
  @override
  State<PayrollPage> createState() => _PayrollPageState();
}

class _PayrollPageState extends State<PayrollPage> {
  final db = Supabase.instance.client;
  bool busy = false;
  String? error;
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month);
  List<Map<String, dynamic>> runs = [], items = [], employees = [];
  Map<String, String> assignedEmployeeCodes = {};
  String? selectedRun;
  String? selectedStatus;
  bool _hasPickedMonthManually = false;
  int _loadSequence = 0;
  bool _monthUnlockChecked = false;
  bool _monthUnlocked = false;
  String? _monthUnlockDate;
  String? _monthUnlockError;

  Future<void> checkMonthUnlock() async {
    final requestedMonth = selectedMonthKey;
    if (mounted) {
      setState(() {
        _monthUnlockChecked = false;
        _monthUnlocked = false;
        _monthUnlockError = null;
      });
    }
    try {
      final result = await db.rpc('payroll_month_unlock_status',
          params: {'p_month': requestedMonth});
      if (!mounted || selectedMonthKey != requestedMonth) return;
      final status = Map<String, dynamic>.from(result as Map);
      setState(() {
        _monthUnlocked = status['can_generate'] == true;
        _monthUnlockDate = status['unlock_date']?.toString();
        _monthUnlockChecked = true;
      });
    } catch (_) {
      if (!mounted || selectedMonthKey != requestedMonth) return;
      setState(() {
        _monthUnlockChecked = true;
        _monthUnlocked = false;
        _monthUnlockError = 'Monthly payroll unlock setup is required. Apply Phase 21 SQL and refresh.';
      });
    }
  }

  String employeeFilter = 'all';
  String statusFilter = 'all';
  String searchFilter = '';
  final ScrollController _registerHorizontalController = ScrollController();
  int _registerPage = 0;
  static const int _registerPageSize = 20;
  String get selectedMonthKey =>
      '${month.year}-${month.month.toString().padLeft(2, '0')}-01';

  bool get selectedMonthApproved => runs.any((run) =>
      run['pay_month'].toString().startsWith(selectedMonthKey.substring(0, 7)) &&
      run['status'] == 'approved');

  bool get selectedMonthHasRun => runs.any((run) =>
      run['pay_month'].toString().startsWith(selectedMonthKey.substring(0, 7)));

  // Read-only LOP estimate from the same server-side paid-day classification
  // used by payroll proration. This does not modify saved payroll amounts.
  Future<Map<String, int>> _loadLopDays(String monthKey) async {
    final result = await db.rpc('payroll_paid_day_preview',
        params: {'p_month': monthKey});
    final rows = (result as List).cast<Map<String, dynamic>>();
    final values = <String, int>{};
    for (final row in rows) {
      final employeeId = row['employee_id']?.toString();
      final payable = int.tryParse('${row['payable_days']}');
      if (employeeId == null || employeeId.isEmpty || payable == null) continue;
      // Salary basis is the real calendar days of the month (28/29/30/31).
      values[employeeId] = (smarthrDaysInMonthKey(monthKey) - payable).clamp(0, 31).toInt();
    }
    return values;
  }

  List<Map<String, dynamic>> _attachLopDays(
      List<Map<String, dynamic>> rows, Map<String, int> lopDays) {
    return rows.map((row) {
      final copy = Map<String, dynamic>.from(row);
      copy['lop_days'] = lopDays[copy['employee_id']?.toString()];
      return copy;
    }).toList();
  }

  Future<List<Map<String, dynamic>>> _attachFixedAndLopAmounts(
      List<Map<String, dynamic>> rows, String monthKey) {
    return attachPayslipBreakupDetails(db, rows, monthKey, includeLopDays: false);
  }

  Future<void> showPaidDayPreview() async {
    try {
      final result = await db.rpc('payroll_paid_day_preview',
          params: {'p_month': selectedMonthKey});
      final rows = (result as List).cast<Map<String, dynamic>>();
      if (!mounted) return;
      await showDialog<void>(context: context, builder: (ctx) => _PayrollDialog(
        title: const Text('Paid day preview (read-only)'),
        content: SizedBox(
            width: (MediaQuery.of(ctx).size.width - 64).clamp(260.0, 640.0).toDouble(),
            height: (MediaQuery.of(ctx).size.height * 0.65).clamp(260.0, 400.0).toDouble(),
            child: rows.isEmpty
            ? const Center(child: Text('No active salary structures found.'))
            : ListView.builder(itemCount: rows.length, itemBuilder: (_, i) {
                final r = rows[i];
                final calendarDays = smarthrDaysInMonthKey(selectedMonthKey);
                final payableDays = int.tryParse('${r['payable_days']}') ?? 0;
                final lop = (calendarDays - payableDays).clamp(0, 31);
                return ListTile(
                  title: Text(employeeName(r['employee_id'].toString())),
                  subtitle: Text('Present: ${r['attended_days']}  •  Weekly off: ${r['weekly_off_days']}  •  Holiday: ${r['holiday_days']}\n'
                      'Paid leave: ${r['paid_leave_days']}  •  Unpaid leave: ${r['unpaid_leave_days']}\n'
                      'Estimated LOP: $lop days'),
                  trailing: Text('${r['payable_days']} / $calendarDays',
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                );
              })),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'))],
      ));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Unable to load the salary preview. Please try again.')));
      }
    }
  }

  Future<void> _requirePaidDayIntegration() async {
    // Require the reviewed paid-day integration migration before any generation.
    // Never silently fall back to punch-only salary proration.
    try {
      final version = await db.rpc('payroll_paid_day_integration_version');
      if (version != 2) throw StateError('Apply migration 032 for daily-wage support');
    } catch (e) {
      throw StateError('Payroll generation blocked until migration 032 is applied '
          'and tested on staging: ${smartHrErrorMessage(e)}');
    }
  }

  Future<void> generatePayrollSafely() async {
    if (busy || selectedMonthHasRun) return;
    final requestedMonth = selectedMonthKey;
    // Always recheck the server clock immediately before generating.
    await checkMonthUnlock();
    if (!mounted || requestedMonth != selectedMonthKey) return;
    if (!_monthUnlocked) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
          _monthUnlockError ?? 'Payroll will be available from ${_monthUnlockDate ?? 'the first of next month'}.' )));
      return;
    }
    await action(() async {
      // Re-check on the server: cached UI status may be stale.
      final existing = await db.from('payroll_runs')
          .select('id,status').eq('pay_month', requestedMonth).limit(1);
      if (existing.isNotEmpty) {
        throw StateError(existing.first['status'] == 'approved'
            ? 'Payroll Already Approved for $requestedMonth. Approved payroll is locked.'
            : 'Payroll already exists for $requestedMonth. Select the existing run to review it.');
      }
      await _requirePaidDayIntegration();
      selectedRun = (await db.rpc('payroll_generate',
          params: {'p_month': requestedMonth})).toString();
    });
  }

  Future<void> regenerateDraftPayroll() async {
    if (busy || !selectedMonthHasRun || selectedMonthApproved || selectedStatus != 'draft') {
      return;
    }
    final requestedMonth = selectedMonthKey;
    final monthLabel = '${month.year}-${month.month.toString().padLeft(2, '0')}';
    await checkMonthUnlock();
    if (!mounted || requestedMonth != selectedMonthKey) return;
    if (!_monthUnlocked) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
          _monthUnlockError ?? 'Payroll will be available from ${_monthUnlockDate ?? 'the first of next month'}.')));
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => _PayrollDialog(
        title: const Text('Regenerate draft payroll'),
        content: SizedBox(
          width: 440,
          child: Text(
            'Recalculate all draft salary items for $monthLabel using the latest '
            'attendance, weekly off, proration, salary structure, and PF/ESI/Tax rules?\n\n'
            'Manual adjustments on this draft will be cleared, and linked With-salary '
            'extra payments will return to Approved so you can re-link them.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.restart_alt),
            label: const Text('Regenerate draft'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await action(() async {
      final existing = await db.from('payroll_runs')
          .select('id,status').eq('pay_month', requestedMonth).limit(1);
      if (existing.isNotEmpty && existing.first['status'] != 'draft') {
        throw StateError(existing.first['status'] == 'approved'
            ? 'Payroll Already Approved for $requestedMonth. Approved payroll is locked.'
            : 'Only draft payroll can be regenerated.');
      }
      await _requirePaidDayIntegration();
      try {
        selectedRun = (await db.rpc('payroll_regenerate_draft',
            params: {'p_month': requestedMonth})).toString();
      } catch (e) {
        final msg = '$e';
        if (msg.contains('payroll_regenerate_draft') &&
            (msg.contains('PGRST202') || msg.contains('Could not find') || msg.contains('does not exist'))) {
          throw StateError('Run PHASE119_REGENERATE_DRAFT_PAYROLL.sql in Supabase SQL Editor first to regenerate draft payroll.');
        }
        rethrow;
      }
    });
  }
  Future<void> load() async {
    if (!mounted) return;
    final request = ++_loadSequence;
    final requestedMonth = selectedMonthKey.substring(0, 7);
    final requestedRun = selectedRun;
    setState(() { busy = true; error = null; extraPayments = []; extraError = null; });
    try {
      final uid = db.auth.currentUser?.id;
      final initial = await Future.wait([
        db.from('payroll_runs').select('id,pay_month,status,created_at').order('pay_month',ascending:false).limit(36),
        widget.admin
            ? db.from('profiles').select('id,full_name').eq('status','active').order('full_name').limit(500)
            : (uid == null
                ? Future.value(<Map<String,dynamic>>[])
                : db.from('profiles').select('id,full_name').eq('id', uid)),
      ]);
      final r = initial[0];
      final e = List<Map<String,dynamic>>.from(initial[1]);
      var effectiveDate = month;
      var effectiveMonth = requestedMonth;
      var monthRuns = r.where((run) =>
          run['pay_month'].toString().startsWith(effectiveMonth)).toList();
      if (!widget.admin && !_hasPickedMonthManually && r.isNotEmpty &&
          !monthRuns.any((run) => run['status'] == 'approved')) {
        final targetRun = r.firstWhere(
          (run) => run['status'] == 'approved',
          orElse: () => r.first,
        );
        final parsed = DateTime.tryParse('${targetRun['pay_month'] ?? ''}');
        if (parsed != null) {
          effectiveDate = DateTime(parsed.year, parsed.month);
          effectiveMonth = '${parsed.year}-${parsed.month.toString().padLeft(2, '0')}';
          monthRuns = r.where((run) =>
              run['pay_month'].toString().startsWith(effectiveMonth)).toList();
        }
      }
      final id = monthRuns.any((run) => run['id'].toString() == requestedRun)
          ? requestedRun
          : (monthRuns.isEmpty ? null : monthRuns.first['id'].toString());
      final rawItems = id == null ? <Map<String,dynamic>>[] : await db.from('payroll_items').select('id,employee_id,basic,hra,allowances,deductions,bonus,incentive,arrears,overtime_pay,gross,net,approved_overtime_minutes,attended_days,expected_work_days,attendance_prorated,advance_deduction,loan_deduction,pf_deduction,esi_deduction,pt_deduction,tds_deduction,other_deduction,employer_esi_contribution').eq('run_id',id).order('employee_id');
      var i = List<Map<String, dynamic>>.from(rawItems);
      if (i.isNotEmpty) {
        if (widget.admin) {
          try {
            final lop = await _loadLopDays('$effectiveMonth-01');
            i = _attachLopDays(i, lop);
          } catch (_) {
            // Keep payroll view available if the optional read-only preview fails.
          }
        }
        try {
          i = await _attachFixedAndLopAmounts(i, '$effectiveMonth-01');
        } catch (_) {}
      }
      var codes = <String, String>{};
      if (i.isNotEmpty || e.isNotEmpty) {
        try {
          codes = await loadAssignedEmployeeCodes(db, [
            ...e.map((row) => row['id'].toString()),
            ...i.map((row) => row['employee_id'].toString()),
          ]);
        } catch (_) {
          // If codes lookup fails (e.g. duplicate check on view), keep screen usable.
        }
      }
      if(mounted && request == _loadSequence && selectedMonthKey.startsWith(requestedMonth)) setState(() {month=effectiveDate;runs=List<Map<String,dynamic>>.from(r);employees=List<Map<String,dynamic>>.from(e);assignedEmployeeCodes=codes;selectedRun=id;items=List<Map<String,dynamic>>.from(i);selectedStatus=r.where((x)=>x['id']==id).firstOrNull?['status']?.toString();});
      if (!widget.admin) await loadExtraPayments(request, effectiveMonth);
    } catch(e) {if(mounted && request == _loadSequence) setState(()=>error=smartHrErrorMessage(e));}
    finally {if(mounted && request == _loadSequence) setState(()=>busy=false);}
  }

  Future<void> _pickMonth() async {
    final d = await showDatePicker(
      context: context,
      initialDate: month,
      firstDate: DateTime(2020),
      lastDate: DateTime(DateTime.now().year + 1, 12, 31),
    );
    if (d == null || !mounted) return;
    final chosen = DateTime(d.year, d.month);
    final monthPrefix = '${chosen.year}-${chosen.month.toString().padLeft(2, '0')}';
    final matches = runs.where((r) => r['pay_month'].toString().startsWith(monthPrefix)).toList();
    setState(() {
      _hasPickedMonthManually = true;
      month = chosen;
      error = null;
      // Clear stale salary details and filters for every month change,
      // including when the destination month already has a payroll run.
      selectedRun = matches.isNotEmpty ? matches.first['id'].toString() : null;
      selectedStatus = null;
      items = [];
      employeeFilter = 'all';
      statusFilter = 'all';
      searchFilter = '';
    });
    await Future.wait([
      load(),
      if (widget.admin) checkMonthUnlock(),
    ]);
  }
  @override void initState(){super.initState();load();checkMonthUnlock();}
  @override void dispose(){_registerHorizontalController.dispose();super.dispose();}
  double numValue(dynamic v)=>double.tryParse('$v')??0;
  String money(dynamic v)=>'₹${numValue(v).toStringAsFixed(2)}';
  String employeeCode(String id) => assignedEmployeeCodes[id] ?? 'ID not assigned';
  String employeeName(String id){for(final e in employees){if(e['id']==id)return '${e['full_name']??'Employee'}';}return 'Employee';}
  Widget employeePicker(BuildContext context, String selected, ValueChanged<String> onSelected) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Employee', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        OutlinedButton.icon(
          icon: const Icon(Icons.person_search_outlined),
          label: Text('Selected: ${employeeName(selected)}  •  Change employee'),
          onPressed: () async {
            String query = '';
            final chosen = await showDialog<String>(context: context, builder: (dialogContext) => StatefulBuilder(
              builder: (dialogContext, refresh) {
                final matches = employees.where((e) => (e['full_name'] ?? '').toString().toLowerCase().contains(query)).toList();
                return AlertDialog(
                  title: const Text('Select employee'),
                  content: SizedBox(width: 440, height: 360, child: Column(children: [
                    SmartHrKeyboardField(autofocus: true, decoration: const InputDecoration(labelText: 'Search employee name', prefixIcon: Icon(Icons.search)), onChanged: (v) => refresh(() => query = v.trim().toLowerCase())),
                    const SizedBox(height: 10),
                    Expanded(child: matches.isEmpty ? const Center(child: Text('No matching employees')) : ListView.builder(itemCount: matches.length, itemBuilder: (_, i) {
                      final e = matches[i];
                      final id = e['id'].toString();
                      return ListTile(leading: const Icon(Icons.person_outline), title: Text((e['full_name'] ?? 'Unnamed employee').toString()), trailing: id == selected ? const Icon(Icons.check_circle, color: Colors.green) : const Icon(Icons.chevron_right), onTap: () => Navigator.pop(dialogContext, id));
                    })),
                  ])),
                  actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel'))],
                );
              },
            ));
            if (chosen != null && context.mounted) onSelected(chosen);
          },
        ),
        const SizedBox(height: 4),
        const Text('Choose the employee before entering or reviewing salary details.', style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
      ]),
    );
  }

  Future<void> action(Future<void> Function() callback) async {
    setState(()=>busy=true);
    try {await callback(); if(mounted){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Saved successfully')));await load();}}
    catch(e){if(mounted)setState(()=>error=smartHrErrorMessage(e));}
    finally {if(mounted)setState(()=>busy=false);}
  }
  Future<void> salaryDialog() async {
    if(employees.isEmpty)return;
    String employee=employees.first['id'].toString();
    final controllers=List.generate(9,(_)=>TextEditingController(text:'0'));
    String pfMode='none', esiMode='none', taxMode='none';
    bool loadingSettings=false;
    try {
      final initial=await db.from('salary_structures').select('pf_mode,pf_value,esi_mode,esi_value,tds_mode,tds_value').eq('employee_id',employee).maybeSingle();
      if(initial!=null){pfMode=(initial['pf_mode']??'none').toString();esiMode=(initial['esi_mode']??'none').toString();controllers[5].text='${initial['pf_value']??0}';controllers[6].text='${initial['esi_value']??0}';taxMode=(initial['tds_mode']??'none').toString();controllers[7].text='${initial['tds_value']??0}';}
    } catch (_) {}
    Future<void> loadContributionSettings(BuildContext dialogCtx, StateSetter update) async {
      if (!dialogCtx.mounted) return;
      update(() { loadingSettings=true; });
      try {
        final row=await db.from('salary_structures')
            .select('pf_mode,pf_value,esi_mode,esi_value,tds_mode,tds_value')
            .eq('employee_id',employee).maybeSingle();
        if(row!=null){
          pfMode=(row['pf_mode']??'none').toString();
          esiMode=(row['esi_mode']??'none').toString();
          controllers[5].text='${row['pf_value']??0}';
          controllers[6].text='${row['esi_value']??0}';
          taxMode=(row['tds_mode']??'none').toString();controllers[7].text='${row['tds_value']??0}';
        } else {
          pfMode='none'; esiMode='none'; taxMode='none';
          controllers[5].text='0'; controllers[6].text='0';controllers[7].text='0';
        }
      } catch(e) {
        if(mounted) setState(()=>error=smartHrErrorMessage(e));
      } finally { if (dialogCtx.mounted) update(() { loadingSettings=false; }); }
    }
    if (!mounted) {
      smarthrDisposeLater(controllers);
      return;
    }
    await showDialog<void>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>_PayrollDialog(
      title:const Text('Assign monthly salary'),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        employeePicker(ctx, employee, (v) { update(() => employee = v); loadContributionSettings(ctx, update); }),
        for(int i=0;i<5;i++) Padding(padding:const EdgeInsets.only(top:10),child:SmartHrKeyboardField(controller:controllers[i],keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(border:const OutlineInputBorder(),labelText:['Basic monthly salary (INR)','House rent allowance (INR)','Other allowances (INR)','Standard deductions (INR)','Overtime rate per hour (INR)'][i]))),
        const SizedBox(height:16),
        const Align(alignment:Alignment.centerLeft,child:Text('PF & ESI settings',style:TextStyle(fontWeight:FontWeight.w700))),
        const Align(alignment:Alignment.centerLeft,child:Text('Percentage for PF and ESI is calculated on Basic salary.',style:TextStyle(fontSize:11,color:Color(0xFF64748B)))),
        const SizedBox(height:8),
        Row(children:[const Expanded(child:Text('PF deduction')),SizedBox(width:132,child:DropdownButtonFormField<String>(key:ValueKey('pf-$employee-$pfMode'),initialValue:pfMode,decoration:const InputDecoration(isDense:true,border:OutlineInputBorder()),items:const [DropdownMenuItem(value:'none',child:Text('Off')),DropdownMenuItem(value:'amount',child:Text('Amount ₹')),DropdownMenuItem(value:'percentage',child:Text('%'))],onChanged:loadingSettings?null:(v)=>update(()=>pfMode=v??'none'))),const SizedBox(width:8),Expanded(child:SmartHrKeyboardField(controller:controllers[5],keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(isDense:true,border:OutlineInputBorder(),hintText:'Value')))]),
        const SizedBox(height:8),
        Row(children:[const Expanded(child:Text('ESI deduction')),SizedBox(width:132,child:DropdownButtonFormField<String>(key:ValueKey('esi-$employee-$esiMode'),initialValue:esiMode,decoration:const InputDecoration(isDense:true,border:OutlineInputBorder()),items:const [DropdownMenuItem(value:'none',child:Text('Off')),DropdownMenuItem(value:'amount',child:Text('Amount ₹')),DropdownMenuItem(value:'percentage',child:Text('%'))],onChanged:loadingSettings?null:(v)=>update(()=>esiMode=v??'none'))),const SizedBox(width:8),Expanded(child:SmartHrKeyboardField(controller:controllers[6],keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(isDense:true,border:OutlineInputBorder(),hintText:'Value')))]),
        const SizedBox(height:8),
        Row(children:[const Expanded(child:Text('Tax / TDS deduction')),SizedBox(width:132,child:DropdownButtonFormField<String>(key:ValueKey('tax-$employee-$taxMode'),initialValue:taxMode,decoration:const InputDecoration(isDense:true,border:OutlineInputBorder()),items:const [DropdownMenuItem(value:'none',child:Text('Off')),DropdownMenuItem(value:'amount',child:Text('Amount ₹')),DropdownMenuItem(value:'percentage',child:Text('%'))],onChanged:loadingSettings?null:(v)=>update(()=>taxMode=v??'none'))),const SizedBox(width:8),Expanded(child:SmartHrKeyboardField(controller:controllers[7],keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(isDense:true,border:OutlineInputBorder(),hintText:'Value')))]),
        const Align(alignment:Alignment.centerLeft,child:Text('Tax percentage is calculated on gross earnings. Configure only the rate or fixed amount approved by your payroll policy.',style:TextStyle(fontSize:11,color:Color(0xFF64748B)))),
        if(loadingSettings) const Padding(padding:EdgeInsets.only(top:6),child:LinearProgressIndicator()),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:()=>action(()async{final values=controllers.map((c)=>double.tryParse(c.text.trim())).toList();if(values.any((v)=>v==null||v<0))throw Exception('Enter valid non-negative amounts in all salary fields');if((pfMode=='percentage'&&values[5]!>100)||(esiMode=='percentage'&&values[6]!>100)||(taxMode=='percentage'&&values[7]!>100))throw Exception('Percentage must be between 0 and 100');await db.rpc('payroll_set_salary',params:{'p_employee':employee,'p_basic':values[0],'p_hra':values[1],'p_allowances':values[2],'p_deductions':values[3]});await db.rpc('payroll_set_overtime_rate',params:{'p_employee':employee,'p_rate':values[4]});await db.rpc('payroll_set_pf_esi_settings',params:{'p_employee':employee,'p_pf_mode':pfMode,'p_pf_value':values[5],'p_esi_mode':esiMode,'p_esi_value':values[6]});await db.rpc('payroll_set_tax_settings',params:{'p_employee':employee,'p_tds_mode':taxMode,'p_tds_value':values[7]});if(ctx.mounted)Navigator.pop(ctx);}),child:const Text('Save'))],
    )));
    smarthrDisposeLater(controllers);
  }
  Future<void> bulkPayrollAdjustments() async {
    if (items.isEmpty || selectedStatus != 'draft') {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Generate or select a draft payroll run first.'),
      ));
      return;
    }
    final selected = <String>{};
    final controllers = <String, List<TextEditingController>>{};
    String query = '';
    bool savingOne = false;
    bool savedAny = false;
    final common = List.generate(5, (_) => TextEditingController());
    for (final item in items) {
      final id = item['id'].toString();
      controllers[id] = [
        TextEditingController(text: '${item['bonus'] ?? 0}'),
        TextEditingController(text: '${item['incentive'] ?? 0}'),
        TextEditingController(text: '${item['arrears'] ?? 0}'),
        TextEditingController(text: '${item['overtime_pay'] ?? 0}'),
        // Preserve existing total deductions (PF, ESI, TDS, advance, loan, other) unless changed.
        TextEditingController(text: '${item['deductions'] ?? 0}'),
      ];
    }
    Future<void> saveOne(String id, StateSetter update, BuildContext dialogCtx) async {
      final values = controllers[id]!.map((c) => double.tryParse(c.text.trim())).toList();
      if (values.any((v) => v == null || !v.isFinite || v < 0)) {
        if (dialogCtx.mounted) {
          ScaffoldMessenger.of(dialogCtx).showSnackBar(const SnackBar(
            content: Text('Enter valid non-negative amounts for this employee.'),
          ));
        }
        return;
      }
      if (dialogCtx.mounted) update(() => savingOne = true);
      try {
        await db.rpc('payroll_adjust_typed', params: {
          'p_item': id,
          'p_bonus': values[0],
          'p_incentive': values[1],
          'p_arrears': values[2],
          'p_overtime': values[3],
          'p_deductions': values[4],
        });
        savedAny = true;
        if (dialogCtx.mounted) {
          ScaffoldMessenger.of(dialogCtx).showSnackBar(SnackBar(
            content: Text('${employeeName(items.firstWhere((x) => x['id'].toString() == id)['employee_id'].toString())} saved successfully.'),
          ));
        }
      } catch (e) {
        if (dialogCtx.mounted) {
          ScaffoldMessenger.of(dialogCtx).showSnackBar(
            SnackBar(content: Text(smartHrErrorMessage(e))),
          );
        }
      } finally {
        if (dialogCtx.mounted) update(() => savingOne = false);
      }
    }
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, update) => _PayrollDialog(
            title: const Text('Bulk Payroll Adjustments'),
            content: SizedBox(
              width: (MediaQuery.of(ctx).size.width - 96).clamp(260.0, 760.0).toDouble(),
              height: (MediaQuery.of(ctx).size.height * 0.75).clamp(340.0, 580.0).toDouble(),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(
                  decoration: const InputDecoration(
                    labelText: 'Search employee name or ID',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (v) => update(() => query = v.trim().toLowerCase()),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Selected: ${selected.length} employees  •  Run: $selectedMonthKey'),
                ),
                Wrap(spacing: 7, runSpacing: 7, children: [
                  for (final field in [(0, 'Bonus'), (1, 'Incentive'), (2, 'Arrears'), (3, 'OT Pay'), (4, 'Total Deductions')])
                    SizedBox(
                      width: 132,
                      child: TextField(
                        controller: common[field.$1],
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(
                          labelText: 'Common ${field.$2}',
                          isDense: true,
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                ]),
                Align(
                  alignment: Alignment.centerRight,
                  child: Wrap(spacing: 8, children: [
                    TextButton(
                      onPressed: () => update(() => selected.addAll(items.where((i) {
                        final id = i['employee_id'].toString();
                        return query.isEmpty ||
                            employeeName(id).toLowerCase().contains(query) ||
                            employeeCode(id).toLowerCase().contains(query);
                      }).map((i) => i['id'].toString()))),
                      child: const Text('Select All Filtered'),
                    ),
                    OutlinedButton(
                      onPressed: () => update(() {
                        for (final id in selected) {
                          for (var n = 0; n < 5; n++) {
                            final v = double.tryParse(common[n].text.trim());
                            if (v != null && v >= 0) controllers[id]![n].text = v.toString();
                          }
                        }
                      }),
                      child: const Text('Apply Common Values'),
                    ),
                  ]),
                ),
                Expanded(
                  child: ListView(children: [
                    for (final item in items.where((i) {
                      final id = i['employee_id'].toString();
                      return query.isEmpty ||
                          employeeName(id).toLowerCase().contains(query) ||
                          employeeCode(id).toLowerCase().contains(query);
                    }))
                      Builder(builder: (context) {
                        final id = item['id'].toString();
                        final c = controllers[id]!;
                        return Card(
                          child: ExpansionTile(
                            leading: Checkbox(
                              value: selected.contains(id),
                              onChanged: (v) => update(() => v == true ? selected.add(id) : selected.remove(id)),
                            ),
                            title: Text(employeeName(item['employee_id'].toString())),
                            subtitle: Text('Employee ID: ${employeeCode(item['employee_id'].toString())}'),
                            childrenPadding: const EdgeInsets.all(10),
                            children: [
                              Wrap(spacing: 8, runSpacing: 8, children: [
                                for (final field in [(0, 'Bonus'), (1, 'Incentive'), (2, 'Arrears'), (3, 'OT Pay'), (4, 'Total Deductions')])
                                  SizedBox(
                                    width: 130,
                                    child: TextField(
                                      controller: c[field.$1],
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      decoration: InputDecoration(
                                        labelText: field.$2,
                                        isDense: true,
                                        border: const OutlineInputBorder(),
                                      ),
                                    ),
                                  ),
                              ]),
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton.icon(
                                  onPressed: savingOne ? null : () => saveOne(id, update, ctx),
                                  icon: const Icon(Icons.save_outlined),
                                  label: const Text('Save This Employee'),
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                  ]),
                ),
              ]),
            ),
            actions: [
              TextButton(
                onPressed: savingOne ? null : () => Navigator.pop(ctx, false),
                child: const Text('Close'),
              ),
              FilledButton(
                onPressed: savingOne || selected.isEmpty ? null : () {
                  for (final id in selected) {
                    for (var i = 0; i < common.length; i++) {
                      final cv = double.tryParse(common[i].text.trim());
                      final cur = double.tryParse(controllers[id]![i].text.trim()) ?? 0;
                      if (cv != null && cv > 0 && cur == 0) {
                        controllers[id]![i].text = common[i].text.trim();
                      }
                    }
                    final values = controllers[id]!.map((c) => double.tryParse(c.text.trim())).toList();
                    if (values.any((v) => v == null || !v.isFinite || v < 0)) {
                      ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(
                        content: Text('Enter valid non-negative amounts for selected employees.'),
                      ));
                      return;
                    }
                  }
                  Navigator.pop(ctx, true);
                },
                child: Text('Save All (${selected.length})'),
              ),
            ],
          ),
        ),
      );
      if (ok != true || selected.isEmpty) {
        if (savedAny && mounted) await load();
        return;
      }
      final payload = <String, List<double>>{};
      for (final id in selected) {
        final values = controllers[id]!.map((c) => double.tryParse(c.text.trim())).toList();
        if (values.any((v) => v == null || !v.isFinite || v < 0)) {
          throw Exception('Enter valid non-negative amounts for selected employees');
        }
        payload[id] = values.cast<double>();
      }
      await action(() async {
        for (final entry in payload.entries) {
          await db.rpc('payroll_adjust_typed', params: {
            'p_item': entry.key,
            'p_bonus': entry.value[0],
            'p_incentive': entry.value[1],
            'p_arrears': entry.value[2],
            'p_overtime': entry.value[3],
            'p_deductions': entry.value[4],
          });
        }
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Bulk payroll adjustment failed: ${smartHrErrorMessage(e)}')),
        );
      }
    } finally {
      smarthrDisposeLater([for (final list in controllers.values) ...list, ...common]);
    }
  }

  Future<void> bulkSalaryStructureDialog() async {
    if(employees.isEmpty)return;
    final people=employees.map((e)=>Map<String,dynamic>.from(e)).toList();
    final ids=people.map((e)=>e['id'].toString()).toList();
    final branches=<String,String>{},departments=<String,String>{};
    try{for(final r in await db.from('employee_records').select('user_id,employee_code,branch_id,department_id').inFilter('user_id',ids)){final p=people.firstWhere((e)=>e['id'].toString()==r['user_id'].toString(),orElse:()=>{});if(p.isNotEmpty){p['employee_code']=r['employee_code'];p['branch_id']=r['branch_id'];p['department_id']=r['department_id'];}}}catch(_){}
    try{for(final r in await db.from('branches').select('id,name')) { branches[r['id'].toString()]=r['name'].toString(); }}catch(_){}
    try{for(final r in await db.from('departments').select('id,name')) { departments[r['id'].toString()]=r['name'].toString(); }}catch(_){}
    final controllers=<String,List<TextEditingController>>{};
    final modes=<String,List<String>>{};
    final selected=<String>{};
    final original=<String,List<double>>{};
    for(final person in people){
      final id=person['id'].toString();
      controllers[id]=List.generate(9,(_)=>TextEditingController(text:'0'));
      modes[id]=['none','none','none','none'];
    }
    try {
      try{await db.rpc('payroll_apply_due_salary_versions');}catch(_){/* PHASE114 not applied yet */}
      final existing=await db.from('salary_structures').select('*').inFilter('employee_id',ids);
      for(final row in existing){
        final id=row['employee_id'].toString();if(!controllers.containsKey(id))continue;
        final c=controllers[id]!;
        c[0].text='${row['basic']??row['basic_salary']??0}';c[1].text='${row['hra']??0}';c[2].text='${row['allowances']??0}';c[3].text='${row['standard_deductions']??row['deductions']??0}';c[4].text='${row['overtime_hourly_rate']??row['overtime_rate']??row['overtime_rate_per_hour']??0}';
        original[id]=[for(final i in [0,1,2,3])double.tryParse(c[i].text)??0];
        modes[id]=['${row['pf_mode']??'none'}','${row['esi_mode']??'none'}','${row['tds_mode']??'none'}','${row['employer_esi_mode']??'none'}'];
        controllers[id]![8].text='${row['employer_esi_value']??0}';
        c[5].text='${row['pf_value']??0}';c[6].text='${row['esi_value']??0}';c[7].text='${row['tds_value']??0}';
      }
    }catch(_){}
    String query='',branch='All',department='All';bool saving=false;
    DateTime effectiveFrom=DateTime(DateTime.now().year,DateTime.now().month,1);
    final commonBasic=TextEditingController();
    String effectiveKey()=>'${effectiveFrom.year.toString().padLeft(4,'0')}-${effectiveFrom.month.toString().padLeft(2,'0')}-${effectiveFrom.day.toString().padLeft(2,'0')}';
    bool salaryChanged(String id,List<double?> v){final o=original[id];if(o==null)return true;for(var i=0;i<4;i++){if((v[i]!-o[i]).abs()>0.004)return true;}return false;}
    // Salary amounts become a dated version (history kept). Unchanged amounts are skipped.
    Future<void> saveSalaryAmounts(String id,List<double?> v) async {
      if(!salaryChanged(id,v))return;
      try{
        await db.rpc('payroll_schedule_salary_change',params:{'p_employee':id,'p_effective_from':effectiveKey(),'p_basic':v[0],'p_hra':v[1],'p_allowances':v[2],'p_deductions':v[3],'p_note':'Salary structure update'});
      }catch(e){
        final text='$e';
        if(text.contains('payroll_schedule_salary_change')&&(text.contains('Could not find')||text.contains('does not exist')||text.contains('PGRST202'))){
          await db.rpc('payroll_set_salary',params:{'p_employee':id,'p_basic':v[0],'p_hra':v[1],'p_allowances':v[2],'p_deductions':v[3]});
        } else { rethrow; }
      }
      original[id]=[v[0]!,v[1]!,v[2]!,v[3]!];
    }
    Future<void> showSalaryHistory(String id) async {
      try{
        final rows=List<Map<String,dynamic>>.from(await db.from('salary_structure_versions').select('effective_from,basic,hra,allowances,standard_deductions').eq('employee_id',id).order('effective_from',ascending:false));
        if(!mounted)return;
        final who='${people.firstWhere((p)=>p['id'].toString()==id)['full_name']??'Employee'}';
        await showDialog<void>(context:context,builder:(ctx)=>_PayrollDialog(
          title:Text('Salary history - $who'),
          content:SizedBox(width:(MediaQuery.of(ctx).size.width-96).clamp(260.0,560.0).toDouble(),height:320,child:rows.isEmpty?const Center(child:Text('No salary changes recorded yet.')):ListView(children:[for(final r in rows)ListTile(dense:true,title:Text('${r['effective_from']}'.startsWith('2000-01-01')?'Opening salary (before history)':'From ${r['effective_from']}'),subtitle:Text('Basic ${r['basic']}  |  HRA ${r['hra']}  |  Allowances ${r['allowances']}  |  Deductions ${r['standard_deductions']}'))])),
          actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))],
        ));
      }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(smartHrErrorMessage(e))));}
    }
    Future<void> saveSalaryOne(String id) async {
      final c=controllers[id]!; final v=c.map((x)=>double.tryParse(x.text.trim())).toList(); final m=modes[id]!;
      if(v.any((x)=>x==null||!x.isFinite||x<0)||(m[0]=='percentage'&&v[5]!>100)||(m[1]=='percentage'&&v[6]!>100)||(m[2]=='percentage'&&v[7]!>100)||(m[3]=='percentage'&&v[8]!>100)) { if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Enter valid salary values and percentages (0–100).'))); return; }
      try { await saveSalaryAmounts(id,v); await db.rpc('payroll_set_overtime_rate',params:{'p_employee':id,'p_rate':v[4]}); await db.rpc('payroll_set_pf_esi_settings',params:{'p_employee':id,'p_pf_mode':m[0],'p_pf_value':v[5],'p_esi_mode':m[1],'p_esi_value':v[6]}); await db.rpc('payroll_set_tax_settings',params:{'p_employee':id,'p_tds_mode':m[2],'p_tds_value':v[7]}); await db.rpc('payroll_set_employer_esi_settings',params:{'p_employee':id,'p_mode':m[3],'p_value':double.tryParse(c[8].text.trim())??0}); if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('${people.firstWhere((p)=>p['id'].toString()==id)['full_name']} salary settings saved.'))); }
      catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(smartHrErrorMessage(e))));}
    }
    try {
      if (!mounted) return;
      final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>_PayrollDialog(
        title:const Text('Bulk Salary Update'),
        content:SizedBox(width:(MediaQuery.of(ctx).size.width-96).clamp(260.0,760.0).toDouble(),height:(MediaQuery.of(ctx).size.height*0.75).clamp(340.0,600.0).toDouble(),child:Column(mainAxisSize:MainAxisSize.min,children:[
          TextField(decoration:const InputDecoration(labelText:'Search employee name or ID',prefixIcon:Icon(Icons.search)),onChanged:(v)=>update(()=>query=v.trim().toLowerCase())),
          const SizedBox(height:8),Wrap(spacing:8,children:[
            SizedBox(width:190,child:DropdownButtonFormField<String>(initialValue:branch,decoration:const InputDecoration(labelText:'Branch',isDense:true),items:[const DropdownMenuItem(value:'All',child:Text('All branches')),...branches.entries.map((e)=>DropdownMenuItem(value:e.key,child:Text(e.value,overflow:TextOverflow.ellipsis)))],onChanged:(v)=>update(()=>branch=v??'All'))),
            SizedBox(width:190,child:DropdownButtonFormField<String>(initialValue:department,decoration:const InputDecoration(labelText:'Department',isDense:true),items:[const DropdownMenuItem(value:'All',child:Text('All departments')),...departments.entries.map((e)=>DropdownMenuItem(value:e.key,child:Text(e.value,overflow:TextOverflow.ellipsis)))],onChanged:(v)=>update(()=>department=v??'All'))),
          ]),
          Align(alignment:Alignment.centerLeft,child:Text('${selected.length} employees selected')),
          Row(children:[Expanded(child:Text('Salary changes apply from ${effectiveKey()}. Old salary is kept in history.',style:const TextStyle(fontSize:12))),TextButton.icon(onPressed:()async{final picked=await showDatePicker(context:ctx,initialDate:effectiveFrom,firstDate:DateTime(2000,1,2),lastDate:DateTime(2100));if(picked!=null&&ctx.mounted)update(()=>effectiveFrom=picked);},icon:const Icon(Icons.event),label:const Text('Effective date'))]),
          Row(children:[Expanded(child:TextField(controller:commonBasic,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Common basic salary (INR)',isDense:true,border:OutlineInputBorder()))),const SizedBox(width:8),OutlinedButton(onPressed:()=>update(()=>selected.addAll(people.where((p){final term='${p['full_name']??''} ${p['employee_code']??''}'.toLowerCase();return(query.isEmpty||term.contains(query))&&(branch=='All'||p['branch_id']?.toString()==branch)&&(department=='All'||p['department_id']?.toString()==department);}).map((p)=>p['id'].toString()))),child:const Text('Select All')),TextButton(onPressed:()=>update(()=>selected.clear()),child:const Text('Clear'))]),
          Align(alignment:Alignment.centerRight,child:TextButton.icon(onPressed:()=>update((){final value=double.tryParse(commonBasic.text.trim());if(value!=null&&value>=0){for(final id in selected){controllers[id]![0].text=value.toStringAsFixed(2).replaceAll(RegExp(r'\.00$'), '');}}}),icon:const Icon(Icons.done_all),label:const Text('Apply to Selected'))),
          Expanded(child:ListView(children:[for(final person in people.where((p){final term='${p['full_name']??''} ${p['employee_code']??''}'.toLowerCase();return(query.isEmpty||term.contains(query))&&(branch=='All'||p['branch_id']?.toString()==branch)&&(department=='All'||p['department_id']?.toString()==department);}))
            Builder(builder:(context){final id=person['id'].toString();final c=controllers[id]!;final m=modes[id]!;return Card(child:ExpansionTile(leading:Checkbox(value:selected.contains(id),onChanged:(v)=>update(()=>v==true?selected.add(id):selected.remove(id))),title:Text('${person['full_name']??'Employee'}',style:const TextStyle(fontWeight:FontWeight.w600)),subtitle:Text('ID: ${person['employee_code']??'Not assigned'}'),childrenPadding:const EdgeInsets.all(10),children:[
              Wrap(spacing:8,runSpacing:8,children:[for(final item in [(0,'Basic Salary'),(1,'HRA'),(2,'Other Allowances'),(3,'Standard Deductions'),(4,'OT Rate / Hour')])SizedBox(width:150,child:TextField(controller:c[item.$1],keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:item.$2,isDense:true,border:const OutlineInputBorder()))) ]),
              const SizedBox(height:8),
              for(final item in [(0,'PF',5),(1,'ESI',6),(2,'Tax / TDS',7),(3,'Employer ESI',8)])Padding(padding:const EdgeInsets.only(bottom:6),child:Row(children:[SizedBox(width:90,child:Text(item.$2)),SizedBox(width:130,child:DropdownButtonFormField<String>(initialValue:m[item.$1],decoration:const InputDecoration(isDense:true,border:OutlineInputBorder()),items:const [DropdownMenuItem(value:'none',child:Text('Off')),DropdownMenuItem(value:'amount',child:Text('Amount ₹')),DropdownMenuItem(value:'percentage',child:Text('%'))],onChanged:(v)=>update(()=>m[item.$1]=v??'none'))),const SizedBox(width:8),Expanded(child:TextField(controller:c[item.$3],keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Value',isDense:true,border:OutlineInputBorder()))) ])),
              Text('Percentage PF: Basic | ESI: Basic | Tax: Gross | Employer ESI: same base as ESI (company cost, not deducted)',style:Theme.of(context).textTheme.bodySmall),
              Wrap(alignment:WrapAlignment.end,spacing:8,children:[TextButton.icon(onPressed:()=>showSalaryHistory(id),icon:const Icon(Icons.history),label:const Text('Salary history')),TextButton.icon(onPressed:()=>saveSalaryOne(id),icon:const Icon(Icons.save_outlined),label:const Text('Save This Employee'))]),
            ]));})
          ])),
        ])),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:saving||selected.isEmpty?null:(){final cv=double.tryParse(commonBasic.text.trim())??0;if(cv>0){for(final id in selected){if((double.tryParse(controllers[id]![0].text.trim())??0)==0)controllers[id]![0].text=commonBasic.text.trim();}}Navigator.pop(ctx,true);},child:Text(selected.length==1?'Save':'Save All (${selected.length})'))],
      )));
      if(ok!=true||selected.isEmpty)return;
      final payload=<String,Map<String,dynamic>>{};
      for(final id in selected){final c=controllers[id]!;final values=c.map((x)=>double.tryParse(x.text.trim())).toList();if(values.any((v)=>v==null||!v.isFinite||v<0))throw Exception('Enter valid non-negative values for each selected employee');final m=modes[id]!;if((m[0]=='percentage'&&values[5]!>100)||(m[1]=='percentage'&&values[6]!>100)||(m[2]=='percentage'&&values[7]!>100)||(m[3]=='percentage'&&values[8]!>100))throw Exception('Percentage must be between 0 and 100');payload[id]={'v':values,'m':m};}
      await action(()async{for(final entry in payload.entries){final v=entry.value['v'] as List<double?>;final m=entry.value['m'] as List<String>;await saveSalaryAmounts(entry.key,v);await db.rpc('payroll_set_overtime_rate',params:{'p_employee':entry.key,'p_rate':v[4]});await db.rpc('payroll_set_pf_esi_settings',params:{'p_employee':entry.key,'p_pf_mode':m[0],'p_pf_value':v[5],'p_esi_mode':m[1],'p_esi_value':v[6]});await db.rpc('payroll_set_tax_settings',params:{'p_employee':entry.key,'p_tds_mode':m[2],'p_tds_value':v[7]});await db.rpc('payroll_set_employer_esi_settings',params:{'p_employee':entry.key,'p_mode':m[3],'p_value':double.tryParse(controllers[entry.key]![8].text.trim())??0});}});
    } catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Bulk salary save failed: ${smartHrErrorMessage(e)}')));}
    finally{smarthrDisposeLater([for(final list in controllers.values) ...list, commonBasic]);}
  }

  Future<void> dailyWageDialog() async {
    if (employees.isEmpty) return;
    String employee = employees.first['id'].toString();
    final rate = TextEditingController();
    try {
      await showDialog<void>(context: context, builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => _PayrollDialog(
          title: const Text('Daily-wage salary setup'),
          content: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min, children: [
              employeePicker(ctx, employee, (v) => update(() => employee = v)),
              const SizedBox(height: 12),
              SmartHrKeyboardField(controller: rate,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Daily rate (INR)', border: OutlineInputBorder(),
                  helperText: 'Enter 0 to switch back to fixed monthly salary'),
              ),
              const SizedBox(height: 12),
              const SmartHrHelpNote('Daily wages use eligible paid days. Review the preview before saving.'),
            ],
          )),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: () async {
              final value = double.tryParse(rate.text.trim());
              if (value == null || value < 0 || value > 1000000) {
                ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(
                  content: Text('Enter a valid rate between 0 and 1000000')));
                return;
              }
              try {
                await db.rpc('payroll_set_daily_wage', params: {
                  'p_employee': employee, 'p_daily_rate': value,
                });
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Daily-wage setting saved')));
                }
              } catch (e) {
                if (ctx.mounted) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                  SnackBar(content: Text('Could not save: ${smartHrErrorMessage(e)}')));
                }
              }
            }, child: const Text('Save')),
          ],
        ),
      ));
    } finally { smarthrDisposeLater([rate]); }
  }

  Future<void> bulkEmployeePayrollDialog(String kind) async {
    if (!widget.admin || employees.isEmpty) return;
    final ids = employees.map((e) => e['id'].toString()).toList();
    final selected = <String>{};
    final primary = <String, TextEditingController>{};
    final secondary = <String, TextEditingController>{};
    for (final id in ids) {
      primary[id] = TextEditingController(text: kind == 'proration' ? '26' : '0');
      if (kind == 'loan') secondary[id] = TextEditingController(text: '0');
    }
    final common = TextEditingController(text: kind == 'proration' ? '26' : '0');
    final commonSecond = TextEditingController(text: '0');
    var query = '';
    var branch = 'All';
    var department = 'All';
    var enabled = false;
    final rowEnabled = <String, bool>{for (final id in ids) id: false};
    if (kind == 'proration') {
      // Show the values that are really saved instead of always starting from 26.
      try {
        final saved = await db.from('salary_structures').select('employee_id,expected_work_days,prorate_attendance').inFilter('employee_id', ids);
        for (final row in saved) {
          final id = '${row['employee_id']}';
          final days = int.tryParse('${row['expected_work_days']}');
          if (days != null && primary.containsKey(id)) primary[id]!.text = '$days';
          if (rowEnabled.containsKey(id)) rowEnabled[id] = row['prorate_attendance'] == true;
        }
        enabled = saved.isNotEmpty && saved.every((r) => r['prorate_attendance'] == true);
      } catch (_) { /* keep the defaults if the saved values cannot be read */ }
    }
    final branchLabels = <String,String>{};
    final departmentLabels = <String,String>{};
    final employeeUnits = <String,Map<String,String?>>{};
    try {
      final records = await db.from('employee_records').select('user_id,branch_id,department_id').inFilter('user_id', ids);
      for (final row in records) { employeeUnits[row['user_id'].toString()] = {'branch': row['branch_id']?.toString(), 'department': row['department_id']?.toString()}; }
      final units = await Future.wait([db.from('branches').select('id,name'), db.from('departments').select('id,name')]);
      for (final row in units[0]) { branchLabels[row['id'].toString()] = row['name'].toString(); }
      for (final row in units[1]) { departmentLabels[row['id'].toString()] = row['name'].toString(); }
    } catch (_) { /* Employee selection remains available if optional filters cannot load. */ }
    var saving = false;
    final savingIds = <String>{};
    String monthStart() => '${month.year}-${month.month.toString().padLeft(2, '0')}-01';
    Future<void> saveEmployee(String id) async {
      if (kind == 'proration') {
        final days = int.tryParse(primary[id]!.text.trim());
        if (days == null || days < 1 || days > 31) throw StateError('Enter expected work days from 1 to 31.');
        await db.rpc('payroll_set_proration', params: {'p_employee': id, 'p_enabled': rowEnabled[id] ?? enabled, 'p_days': days});
      } else if (kind == 'advance') {
        final amount = double.tryParse(primary[id]!.text.trim());
        if (amount == null || amount < 0) throw StateError('Enter a valid non-negative advance recovery amount.');
        await db.rpc('payroll_set_advance', params: {'p_employee': id, 'p_month': monthStart(), 'p_amount': amount, 'p_notes': 'Bulk/individual payroll screen'});
      } else {
        final principal = double.tryParse(primary[id]!.text.trim());
        final installment = double.tryParse(secondary[id]!.text.trim());
        if (principal == null || installment == null || principal <= 0 || installment <= 0 || installment > principal) throw StateError('Loan principal and monthly EMI must be valid; EMI cannot exceed principal.');
        // Prevent duplicate loan rows when Save is pressed twice or Save All is retried.
        final existing = await db.from('employee_loans').select('id,status').eq('employee_id', id).eq('principal', principal).eq('monthly_installment', installment).eq('start_month', monthStart()).limit(5);
        final hasOpen = existing.any((r) { final st = '${r['status'] ?? ''}'.toLowerCase(); return st != 'closed' && st != 'cancelled' && st != 'completed'; });
        if (hasOpen) throw StateError('An identical loan already exists for this employee and month, so it was not created again.');
        await db.rpc('payroll_create_loan', params: {'p_employee': id, 'p_principal': principal, 'p_installment': installment, 'p_start': monthStart(), 'p_notes': 'Bulk/individual payroll screen'});
      }
    }
    try {
      if (!mounted) return;
      await showDialog<void>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, update) {
        final filtered = employees.where((e) {
          final name = '${e['full_name'] ?? ''}'.toLowerCase();
          final rawId = e['id'].toString();
          final code = (assignedEmployeeCodes[rawId] ?? '').toLowerCase();
          final id = rawId.toLowerCase();
          final units = employeeUnits[rawId] ?? const <String,String?>{};
          return (name.contains(query.toLowerCase()) || code.contains(query.toLowerCase()) || id.contains(query.toLowerCase())) &&
              (branch == 'All' || units['branch'] == branch) &&
              (department == 'All' || units['department'] == department);
        }).toList();
        Future<void> saveOne(String id) async {
          if (saving || savingIds.contains(id)) return;
          update(() => savingIds.add(id));
          try {
            await saveEmployee(id);
            if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text('${employeeName(id)} saved successfully.')));
          } catch (e) {
            if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(smartHrErrorMessage(e))));
          } finally {
            if (ctx.mounted) update(() => savingIds.remove(id));
          }
        }
        final screen = MediaQuery.of(ctx).size;
        final dialogWidth = (screen.width - 96).clamp(260.0, 760.0).toDouble();
        final dialogHeight = (screen.height * 0.68).clamp(320.0, 520.0).toDouble();
        final narrow = dialogWidth < 560;
        return PopScope(canPop: !saving && savingIds.isEmpty, child: _PayrollDialog(
          title: Text(kind == 'proration' ? 'Attendance Proration – Bulk + Individual' : kind == 'advance' ? 'Salary Advance – Bulk + Individual' : 'Employee Loan & EMI – Bulk + Individual'),
          content: SizedBox(width: dialogWidth, height: dialogHeight, child: Column(children: [
            TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'Search employee name / ID'), onChanged: (v) => update(() => query = v)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              SizedBox(width: 210, child: DropdownButtonFormField<String>(initialValue: branch, isExpanded: true, decoration: const InputDecoration(labelText: 'Branch', isDense: true), items: [const DropdownMenuItem(value: 'All', child: Text('All branches')), ...branchLabels.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)))], onChanged: (v) => update(() => branch = v ?? 'All'))),
              SizedBox(width: 210, child: DropdownButtonFormField<String>(initialValue: department, isExpanded: true, decoration: const InputDecoration(labelText: 'Department', isDense: true), items: [const DropdownMenuItem(value: 'All', child: Text('All departments')), ...departmentLabels.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)))], onChanged: (v) => update(() => department = v ?? 'All'))),
            ]),
            const SizedBox(height: 8),
            if (kind == 'proration') SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Enable attendance salary proration (applies to selected or all)'), value: enabled, onChanged: (v) => update(() { enabled = v; final targets = selected.isNotEmpty ? selected : filtered.map((e) => e['id'].toString()); for (final id in targets) { rowEnabled[id] = v; } })),
            if (kind == 'proration') const Padding(padding: EdgeInsets.only(bottom: 6), child: Align(alignment: Alignment.centerLeft, child: Text('Salary is divided by the real calendar days of the month (28/29/30/31). This value is kept for records only.', style: TextStyle(fontSize: 12)))),
            Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              SizedBox(width: narrow ? dialogWidth : 220, child: TextField(controller: common, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: kind == 'proration' ? 'Common expected work days' : kind == 'advance' ? 'Common recovery amount' : 'Common loan principal'))),
              if (kind == 'loan') SizedBox(width: narrow ? dialogWidth : 200, child: TextField(controller: commonSecond, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Common monthly EMI'))),
              FilledButton.tonal(onPressed: () { final value = common.text; final value2 = commonSecond.text; update(() { for (final id in selected) { primary[id]!.text = value; if (kind == 'proration') rowEnabled[id] = enabled; if (kind == 'loan') secondary[id]!.text = value2; } }); }, child: const Text('Apply to selected')),
            ]),
            Wrap(spacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              TextButton(onPressed: filtered.isEmpty ? null : () => update(() => selected.addAll(filtered.map((e) => e['id'].toString()))), child: const Text('Select all filtered')),
              TextButton(onPressed: () => update(selected.clear), child: const Text('Clear selection')),
              Text('${selected.length} selected'),
            ]),
            Expanded(child: ListView.builder(itemCount: filtered.length, itemBuilder: (_, index) {
              final e = filtered[index]; final id = e['id'].toString();
              final rowSaving = saving || savingIds.contains(id);
              final label = '${e['full_name'] ?? 'Employee'}\n${assignedEmployeeCodes[id] ?? id}';
              final fields = <Widget>[
                if (kind == 'proration') ...[
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(rowEnabled[id] == true ? 'LOP Cut: ON' : 'Full Pay: OFF', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: rowEnabled[id] == true ? const Color(0xFF0756B8) : const Color(0xFF64748B))),
                    Switch.adaptive(value: rowEnabled[id] == true, onChanged: rowSaving ? null : (v) => update(() => rowEnabled[id] = v)),
                  ]),
                  const SizedBox(width: 8),
                ],
                Expanded(child: TextField(key: ValueKey('bulk-$kind-primary-$id'), controller: primary[id], keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(isDense: true, labelText: kind == 'proration' ? 'Days' : kind == 'advance' ? 'Recovery' : 'Principal'))),
                if (kind == 'loan') const SizedBox(width: 6),
                if (kind == 'loan') Expanded(child: TextField(key: ValueKey('bulk-$kind-secondary-$id'), controller: secondary[id], keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(isDense: true, labelText: 'Monthly EMI'))),
              ];
              final saveButton = IconButton(tooltip: 'Save this employee', onPressed: rowSaving ? null : () => saveOne(id), icon: const Icon(Icons.save_outlined));
              final check = Checkbox(value: selected.contains(id), onChanged: (v) => update(() { if (v == true) { selected.add(id); } else { selected.remove(id); } }));
              return Card(key: ValueKey('bulk-$kind-row-$id'), child: Padding(padding: const EdgeInsets.all(8), child: narrow
                ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [check, Expanded(child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis)), saveButton]),
                    Row(children: fields),
                  ])
                : Row(children: [
                    check,
                    Expanded(flex: 3, child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis)),
                    Expanded(flex: 4, child: Row(children: fields)),
                    saveButton,
                  ])));
            })),
            if (kind == 'advance') const Align(alignment: Alignment.centerLeft, child: Text('Recovery is recorded for the selected payroll month; this does not disburse money.')),
            if (kind == 'loan') const Align(alignment: Alignment.centerLeft, child: Text('Creates a loan record for each selected employee. Check for existing loans before saving.')),
          ])),
          actions: [TextButton(onPressed: saving || savingIds.isNotEmpty ? null : () => Navigator.pop(ctx), child: const Text('Close')), FilledButton.icon(onPressed: saving || savingIds.isNotEmpty || selected.isEmpty ? null : () async {
            if (saving) return;
            // Common value is used for every selected employee whose own amount is empty/0.
            final commonValue = double.tryParse(common.text.trim()) ?? 0; final commonValue2 = double.tryParse(commonSecond.text.trim()) ?? 0;
            for (final id in selected) {
              if (commonValue > 0 && (double.tryParse(primary[id]!.text.trim()) ?? 0) == 0) primary[id]!.text = common.text.trim();
              if (kind == 'loan' && commonValue2 > 0 && (double.tryParse(secondary[id]!.text.trim()) ?? 0) == 0) secondary[id]!.text = commonSecond.text.trim();
            }
            update(() => saving = true); var success = 0; final failures = <String>[]; final saved = <String>[];
            for (final id in selected.toList()) { try { await saveEmployee(id); success++; saved.add(id); } catch (e) { failures.add('${employeeName(id)}: ${smartHrErrorMessage(e)}'); } }
            if (!ctx.mounted) return;
            // Deselect rows that were saved so a retry only repeats the failed ones (no duplicate saves).
            update(() { saving = false; selected.removeAll(saved); });
            ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(failures.isEmpty ? '$success employee(s) saved.' : '$success saved; ${failures.length} failed (${failures.first}). Fix the entries and retry.')));
            if (failures.isEmpty) Navigator.pop(ctx);
          }, icon: saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.save), label: Text(saving ? 'Saving…' : 'Save All'))],
        ));
      }));
    } finally { smarthrDisposeLater([...primary.values, ...secondary.values, common, commonSecond]); }
    if (mounted) await load();
  }

  Future<void> prorationDialog() async {
    if(employees.isEmpty)return;
    String employee=employees.first['id'].toString();
    bool enabled=false;
    final days=TextEditingController(text:'26');
    await showDialog<void>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>_PayrollDialog(
      title:const Text('Attendance salary proration'),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        employeePicker(ctx, employee, (v) => update(() => employee = v)),
        SwitchListTile(title:const Text('Prorate base salary'),value:enabled,onChanged:(v)=>update(()=>enabled=v)),
        SmartHrKeyboardField(controller:days,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Expected work days (1–31)',border:OutlineInputBorder())),
        const SmartHrHelpNote('Pay is based on eligible attendance and paid days. Review before saving.'),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
      FilledButton(onPressed:()=>action(()async{final d=int.tryParse(days.text);if(d==null||d<1||d>31)throw Exception('Enter 1–31 days');await db.rpc('payroll_set_proration',params:{'p_employee':employee,'p_enabled':enabled,'p_days':d});if(ctx.mounted)Navigator.pop(ctx);}),child:const Text('Save'))],
    )));
    smarthrDisposeLater([days]);
  }
  Future<void> advanceDialog() async {
    if(employees.isEmpty)return;
    String employee=employees.first['id'].toString();
    final amount=TextEditingController(text:'0');
    final notes=TextEditingController();
    await showDialog<void>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>_PayrollDialog(
      title:const Text('Salary advance recovery'),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        employeePicker(ctx, employee, (v) => update(() => employee = v)),
        Text('Recovery month: ${month.year}-${month.month.toString().padLeft(2,'0')}'),
        SmartHrKeyboardField(controller:amount,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Amount to recover (0 to remove)',border:OutlineInputBorder())),
        SmartHrKeyboardField(controller:notes,decoration:const InputDecoration(labelText:'Notes',border:OutlineInputBorder())),
        const SmartHrHelpNote('Record verified advances only. Regenerate draft payroll after saving. No money is disbursed.'),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
      FilledButton(onPressed:()=>action(()async{final a=double.tryParse(amount.text);if(a==null||a<0)throw Exception('Enter a valid amount');await db.rpc('payroll_set_advance',params:{'p_employee':employee,'p_month':'${month.year}-${month.month.toString().padLeft(2,'0')}-01','p_amount':a,'p_notes':notes.text});if(ctx.mounted)Navigator.pop(ctx);}),child:const Text('Save'))],
    )));
    smarthrDisposeLater([amount,notes]);
  }
  Future<void> adjust(Map<String,dynamic> item) async {
    final controllers=[TextEditingController(text:'${item['bonus']}'),TextEditingController(text:'${item['incentive'] ?? 0}'),TextEditingController(text:'${item['arrears'] ?? 0}'),TextEditingController(text:'${item['overtime_pay']}'),TextEditingController(text:'${item['deductions']}')];
    await showDialog<void>(context:context,builder:(ctx)=>_PayrollDialog(title:Text('Adjust ${employeeName(item['employee_id'].toString())}'),content:Column(mainAxisSize:MainAxisSize.min,children:[for(int i=0;i<5;i++)Padding(padding:const EdgeInsets.only(bottom:10),child:SmartHrKeyboardField(controller:controllers[i],keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:['Bonus','Incentive','Arrears','OT pay','Total deductions'][i],border:const OutlineInputBorder())))]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:()=>action(()async{final values=controllers.map((c)=>double.tryParse(c.text.trim())).toList();if(values.any((v)=>v==null||v<0))throw Exception('Enter valid non-negative amounts for all payroll components');await db.rpc('payroll_adjust_typed',params:{'p_item':item['id'],'p_bonus':values[0],'p_incentive':values[1],'p_arrears':values[2],'p_overtime':values[3],'p_deductions':values[4]});if(ctx.mounted)Navigator.pop(ctx);}),child:const Text('Save'))]));
    smarthrDisposeLater(controllers);
  }
  Future<void> deductionDialog(Map<String,dynamic> item) async {
    const names=['PF','ESI','Professional Tax','TDS','Other deductions'];
    const keys=['pf_deduction','esi_deduction','pt_deduction','tds_deduction','other_deduction'];
    final controllers=List.generate(5,(i)=>TextEditingController(text:'${item[keys[i]]??0}'));
    await showDialog<void>(context:context,builder:(ctx)=>_PayrollDialog(
      title:const Text('Manual statutory deductions'),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        const Text('Enter verified deduction amounts. No statutory rates are calculated automatically.'),
        for(int i=0;i<5;i++)Padding(padding:const EdgeInsets.only(top:10),child:SmartHrKeyboardField(controller:controllers[i],keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:names[i],border:const OutlineInputBorder()))),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
        FilledButton(onPressed:()=>action(()async{
          final amounts=controllers.map((c)=>double.tryParse(c.text)).toList();
          if(amounts.any((v)=>v==null||v<0))throw Exception('Enter valid non-negative amounts');
          await db.rpc('payroll_set_deduction_breakdown',params:{'p_item':item['id'],'p_pf':amounts[0],'p_esi':amounts[1],'p_pt':amounts[2],'p_tds':amounts[3],'p_other':amounts[4]});
          if(ctx.mounted)Navigator.pop(ctx);
        }),child:const Text('Save'))],
    ));
    smarthrDisposeLater(controllers);
  }
  String get payrollMonth {
    for (final run in runs) {
      if (run['id'].toString() == selectedRun) return run['pay_month'].toString();
    }
    return 'unknown';
  }
  String get payslipCreatedDate {
    for (final run in runs) {
      if (run['id'].toString() == selectedRun) {
        final date = DateTime.tryParse('${run['created_at'] ?? ''}')?.toLocal();
        if (date == null) return 'Not available';
        String two(int v) => v.toString().padLeft(2, '0');
        return '${two(date.day)}/${two(date.month)}/${date.year}';
      }
    }
    return 'Not available';
  }
  String get payslipMonthLabel {
    final d = DateTime.tryParse(payrollMonth);
    if (d == null) return payrollMonth;
    const names = ['January','February','March','April','May','June','July','August','September','October','November','December'];
    return '${names[d.month - 1]} ${d.year}';
  }
  // Prevent spreadsheet programs from evaluating user-controlled cells as formulas.
  String csvCell(Object? value) {
    var cell = (value ?? '').toString();
    final first = cell.trimLeft();
    if ((cell.isNotEmpty && '\t\r'.contains(cell[0])) ||
        (first.isNotEmpty && '=+-@'.contains(first[0]))) {
      cell = "'$cell";
    }
    return '"${cell.replaceAll('"', '""')}"';
  }

  Future<void> exportBankSheet() async {
    if (!widget.admin || selectedStatus != 'approved' || items.isEmpty) return;
    try {
      // Export fresh approved records, not a possibly stale dashboard snapshot.
      final runId = selectedRun;
      if (runId == null) return;
      final currentRun = await db.from('payroll_runs')
          .select('status,pay_month').eq('id', runId).single();
      if (currentRun['status'] != 'approved') {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Payroll is not approved. Refresh and try again.')));
        }
        return;
      }
      final exportItems = await db.from('payroll_items')
          .select('employee_id,net').eq('run_id', runId).order('employee_id');
      if (exportItems.isEmpty) return;
      final exportMonth = currentRun['pay_month'].toString();
      final employeeCodes = await loadAssignedEmployeeCodes(db, exportItems.map((r) => r['employee_id'].toString()));
      final lines = <String>[
        ['Employee ID','Employee name','Payroll month','Net payable INR','Bank account','IFSC','Payment reference'].map(csvCell).join(','),
        for (final item in exportItems)
          [requiredAssignedEmployeeCode(employeeCodes, item['employee_id']),employeeName(item['employee_id'].toString()),exportMonth,numValue(item['net']).toStringAsFixed(2),'','',''].map(csvCell).join(','),
      ];
      final bytes = Uint8List.fromList(utf8.encode('\uFEFF${lines.join('\r\n')}\r\n'));
      await csv_export.saveCsv(bytes, 'smarthr_bank_payment_$exportMonth.csv');
    } catch (e, stack) {
      assert(() { debugPrint('SmartHr bank export error: $e\n$stack'); return true; }());
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Export failed: ${smartHrErrorMessage(e)}')));
    }
  }

  Future<void> sharePayslip(Map<String,dynamic> item) async {
    if (selectedStatus != 'approved') return;
    try {
      final empId = item['employee_id'].toString();
      final codes = await loadAssignedEmployeeCodes(db, [empId]);
      final assignedCode = widget.admin
          ? requiredAssignedEmployeeCode(codes, empId)
          : (codes[empId]?.trim().isNotEmpty == true ? codes[empId]!.trim() : 'EMP');
      final name = employeeName(empId);
      final bytes = await buildSmartHrPayslipPdfBytes(
        item: item,
        employeeName: name,
        employeeCode: assignedCode,
        payMonth: payrollMonth,
      );
      await Printing.sharePdf(
        bytes: bytes,
        filename: 'smarthr_payslip_${safeEmployeeCodeFilename(assignedCode)}_$payrollMonth.pdf',
      );
    } catch(e) {
      if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Payslip export failed: ${smartHrErrorMessage(e)}')));
    }
  }

  Future<void> loanDialog() async {
    if(employees.isEmpty)return;
    String employee=employees.first['id'].toString();
    final principal=TextEditingController(),installment=TextEditingController(),notes=TextEditingController();
    await showDialog<void>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>_PayrollDialog(
      title:const Text('Record employee loan'),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        employeePicker(ctx, employee, (v) => update(() => employee = v)),
        SmartHrKeyboardField(controller:principal,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Loan principal (INR)')),
        SmartHrKeyboardField(controller:installment,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Monthly installment (INR)')),
        SmartHrKeyboardField(controller:notes,decoration:const InputDecoration(labelText:'Notes')),
        Text('Recovery starts ${month.year}-${month.month.toString().padLeft(2,'0')}. No money is disbursed.'),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
      FilledButton(onPressed:busy?null:()async{final a=double.tryParse(principal.text),b=double.tryParse(installment.text);if(a==null||b==null||a<=0||b<=0||b>a){if(ctx.mounted)ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content:Text('Enter valid loan and installment amounts')));return;}try{await db.rpc('payroll_create_loan',params:{'p_employee':employee,'p_principal':a,'p_installment':b,'p_start':'${month.year}-${month.month.toString().padLeft(2,'0')}-01','p_notes':notes.text});if(ctx.mounted)Navigator.pop(ctx);if(mounted)await load();}catch(e){if(ctx.mounted)ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content:Text(smartHrErrorMessage(e))));}},child:const Text('Save loan'))],
    )));
    smarthrDisposeLater([principal,installment,notes]);
  }
  Future<void> loanOverview() async {
    try {
      final rows=await db.from('employee_loans').select('id,employee_id,principal,monthly_installment,status,start_month,loan_repayments(amount)').order('created_at',ascending:false).limit(300);
      if(!mounted)return;
      await showDialog<void>(context:context,builder:(ctx)=>_PayrollDialog(title:const Text('Employee loans'),content:SizedBox(width:(MediaQuery.of(ctx).size.width-64).clamp(260.0,550.0).toDouble(),child:ListView(shrinkWrap:true,children:[for(final l in rows)Builder(builder:(_){final rep=l['loan_repayments'] as List? ?? [];final paid=rep.fold<double>(0,(s,r)=>s+numValue(r['amount']));return ListTile(title:Text(employeeName('${l['employee_id']}')),subtitle:Text('Principal ${money(l['principal'])} | Repaid ${money(paid)} | Balance ${money((numValue(l['principal'])-paid).clamp(0,double.infinity))} | ${l['status']}'),trailing:PopupMenuButton<String>(onSelected:(v)async{try{await db.rpc('payroll_set_loan_status',params:{'p_loan':l['id'],'p_status':v});if(ctx.mounted)Navigator.pop(ctx);if(mounted)await loanOverview();}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(smartHrErrorMessage(e))));}},itemBuilder:(_)=>['active','paused','closed'].map((s)=>PopupMenuItem(value:s,child:Text(s))).toList()));})])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))]));
    }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Loan report failed: ${smartHrErrorMessage(e)}')));}
  }
  // Export the complete selected payroll run, never just the visible table page.
  Future<List<Map<String, dynamic>>> _allPayrollExportRows(String runId) async {
    final rows = await db.from('payroll_items').select(
      'employee_id,basic,hra,allowances,overtime_pay,attended_days,'
      'expected_work_days,attendance_prorated,pf_deduction,esi_deduction,'
      'employer_esi_contribution,tds_deduction,bonus,incentive,arrears,'
      'other_deduction,deductions,gross,net').eq('run_id', runId)
      .order('employee_id').limit(10000);
    if (rows.isEmpty) throw StateError('No payroll entries to export.');
    if (rows.length == 10000) {
      throw StateError(
        'Export reached the safety limit. Please contact the administrator.');
    }
    var result = List<Map<String, dynamic>>.from(rows);
    try {
      final run = await db.from('payroll_runs').select('pay_month').eq('id', runId).single();
      final payMonth = DateTime.tryParse(run['pay_month'].toString());
      if (payMonth != null) {
        final key = '${payMonth.year}-${payMonth.month.toString().padLeft(2, '0')}-01';
        try {
          result = _attachLopDays(result, await _loadLopDays(key));
        } catch (_) {}
        result = await _attachFixedAndLopAmounts(result, key);
      }
    } catch (_) {}
    return result;
  }

  Future<void> exportPayrollReport() async {
    if (!widget.admin || selectedRun == null || items.isEmpty || busy) return;
    try {
      final runId = selectedRun!;
      final run = await db.from('payroll_runs').select('id,pay_month,status')
          .eq('id', runId).single();
      final entries = await _allPayrollExportRows(runId);
      final codes = await loadAssignedEmployeeCodes(db,
        entries.map((r) => r['employee_id'].toString()));
      final lines = <String>[
        _registerHeaders.map(csvCell).join(','),
        for (final r in entries) _registerCells(r,
          requiredAssignedEmployeeCode(codes, r['employee_id']),
          employeeName(r['employee_id'].toString())).map(csvCell).join(','),
      ];
      await csv_export.saveCsv(Uint8List.fromList(
        utf8.encode('\uFEFF${lines.join('\r\n')}\r\n')),
        'smarthr_payroll_register_${run['pay_month']}.csv');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('All-employee payroll CSV exported.')));
      }
    } catch (e, stack) {
      assert(() { debugPrint('SmartHr CSV export: $e\n$stack'); return true; }());
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('CSV export failed: ${smartHrErrorMessage(e)}')));
      }
    }
  }

  Future<void> exportPayrollXlsx() async {
    if (!widget.admin || selectedRun == null || items.isEmpty || busy) return;
    try {
      final runId = selectedRun!;
      final run = await db.from('payroll_runs').select('id,pay_month,status')
          .eq('id', runId).single();
      final entries = await _allPayrollExportRows(runId);
      final codes = await loadAssignedEmployeeCodes(db,
        entries.map((r) => r['employee_id'].toString()));
      final book = xl.Excel.createExcel();
      final sheet = book['Payroll Register'];
      book.delete('Sheet1');
      sheet.appendRow(_registerHeaders.map((v) => xl.TextCellValue(v)).toList());
      for (final r in entries) {
        final cells = _registerCells(r,
          requiredAssignedEmployeeCode(codes, r['employee_id']),
          employeeName(r['employee_id'].toString()));
        sheet.appendRow(cells.asMap().entries.map((entry) {
          // Employee IDs/names stay text. Financial amounts stay numeric.
          if (entry.key == 0 || entry.key == 1 || entry.value == '—') {
            return xl.TextCellValue(entry.value);
          }
          final numeric = double.tryParse(entry.value.replaceAll('₹', '').replaceAll(',', ''));
          return numeric == null ? xl.TextCellValue(entry.value)
              : xl.DoubleCellValue(numeric);
        }).toList());
      }
      SmartHrExcelStyle.apply(sheet, columns: _registerHeaders.length,
        rows: entries.length + 1);
      final bytes = book.encode();
      if (bytes == null) throw StateError('Could not encode payroll workbook.');
      await xlsx_export.saveXlsx(Uint8List.fromList(bytes),
        'smarthr_payroll_register_${run['pay_month']}.xlsx');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('All-employee payroll Excel exported.')));
      }
    } catch (e, stack) {
      assert(() { debugPrint('SmartHr XLSX export: $e\n$stack'); return true; }());
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('XLSX export failed: ${smartHrErrorMessage(e)}')));
      }
    }
  }

  Future<void> exportAnalyticsCsv(List<Map<String, dynamic>> summaries) async {
    if (!widget.admin || summaries.isEmpty) return;
    try {
      final lines = <String>[
        ['Month', 'Status', 'Employees', 'Gross', 'Deductions',
         'Net', 'Overtime', 'Loans', 'Advances'].map(csvCell).join(','),
        for (final row in summaries)
          [row['month'], row['status'], row['count'], row['gross'],
           row['deductions'], row['net'], row['overtime'],
           row['loans'], row['advances']].map(csvCell).join(','),
      ];
      final bytes = Uint8List.fromList(utf8.encode(
          '\uFEFF${lines.join('\r\n')}\r\n'));
      await csv_export.saveCsv(bytes, 'smarthr_payroll_analytics.csv');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Analytics CSV export failed: ${smartHrErrorMessage(e)}')),
        );
      }
    }
  }

  Future<void> showPayrollAnalytics() async {
    if (!widget.admin) return;
    try {
      final records = await db.from('payroll_runs')
          .select('id,pay_month,status').order('pay_month', ascending: false).limit(12);
      final runItemsList = await Future.wait(records.map((run) => db
          .from('payroll_items')
          .select('gross,deductions,net,overtime_pay,loan_deduction,advance_deduction')
          .eq('run_id', run['id'])));
      final summaries = <Map<String, dynamic>>[];
      for (var idx = 0; idx < records.length; idx++) {
        final run = records[idx];
        final rows = runItemsList[idx];
        double sum(String key) => rows.fold<double>(0, (total, row) => total + numValue(row[key]));
        summaries.add({
          'month': run['pay_month'].toString(),
          'status': run['status'].toString(),
          'count': rows.length,
          'gross': sum('gross'),
          'deductions': sum('deductions'),
          'net': sum('net'),
          'overtime': sum('overtime_pay'),
          'loans': sum('loan_deduction'),
          'advances': sum('advance_deduction'),
        });
      }
      if (!mounted) return;
      await showDialog<void>(context: context, builder: (ctx) => _PayrollDialog(
        title: const Text('Payroll analytics · Last 12 runs'),
        content: SizedBox(
          width: (MediaQuery.of(ctx).size.width - 64).clamp(260.0, 750.0).toDouble(),
          height: (MediaQuery.of(ctx).size.height * 0.72).clamp(280.0, 470.0).toDouble(),
          child: summaries.isEmpty
          ? const Center(child: Text('No payroll runs yet'))
          : ListView(children: [
              const Text('Figures are from saved payroll runs; draft runs may change.'),
              const SizedBox(height: 12),
              for (final row in summaries) Card(child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${row['month']} · ${row['status']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  Text('Employees: ${row['count']}  |  Gross: ${money(row['gross'])}'),
                  Text('Deductions: ${money(row['deductions'])}  |  Net: ${money(row['net'])}'),
                  Text('OT: ${money(row['overtime'])}  |  Loans: ${money(row['loans'])}  |  Advances: ${money(row['advances'])}'),
                ]),
              )),
            ])),
        actions: [
          TextButton(
            onPressed: summaries.isEmpty ? null : () => exportAnalyticsCsv(summaries),
            child: const Text('Export analytics CSV'),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Analytics failed: ${smartHrErrorMessage(e)}')));
      }
    }
  }

  Future<void> showSalaryHistory() async {
    if (!widget.admin || employees.isEmpty) return;
    String employee = employees.first['id'].toString();
    await showDialog<void>(context: context, builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => _PayrollDialog(
        title: const Text('Employee salary history'),
        content: SizedBox(width: 550, child: Column(mainAxisSize: MainAxisSize.min, children: [
          employeePicker(ctx, employee, (v) => update(() => employee = v)),
          const SizedBox(height: 12),
          Flexible(child: FutureBuilder<List<Map<String, dynamic>>>(
            key: ValueKey(employee),
            future: db.from('payroll_items').select('basic,hra,allowances,bonus,incentive,arrears,overtime_pay,deductions,gross,net,payroll_runs!inner(pay_month,status)').eq('employee_id', employee).limit(36),
            builder: (context, snapshot) {
              if (snapshot.hasError) return const Text('Salary history is unavailable. Please try again.');
              if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
              final records = List<Map<String, dynamic>>.from(snapshot.data!);
              records.sort((a, b) {
                final aRun = a['payroll_runs'] as Map<String, dynamic>? ?? {};
                final bRun = b['payroll_runs'] as Map<String, dynamic>? ?? {};
                return '${bRun['pay_month'] ?? ''}'.compareTo(
                    '${aRun['pay_month'] ?? ''}');
              });
              if (records.isEmpty) return const Text('No salary history found.');
              return ListView.builder(shrinkWrap: true, itemCount: records.length, itemBuilder: (context, index) {
                final record = records[index];
                final run = record['payroll_runs'] as Map<String, dynamic>? ?? {};
                return ListTile(
                  title: Text('${run['pay_month'] ?? 'Unknown month'} · ${run['status'] ?? ''}'),
                  subtitle: Text('Gross ${money(record['gross'])} · Deductions ${money(record['deductions'])}'),
                  trailing: Text(money(record['net']), style: const TextStyle(fontWeight: FontWeight.bold)),
                );
              });
            },
          )),
        ])),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
      ),
    ));
  }

  // Pre-approval review checks are computed locally from the selected run.
  // They are informational; the database remains the authority for approvals.
  List<String> payrollReviewIssues() {
    final issues = <String>[];
    if (items.isEmpty) {
      issues.add('No employees in this payroll run.');
      return issues;
    }
    final seen = <String>{};
    const moneyFields = <String>[
      'basic', 'hra', 'allowances', 'bonus', 'incentive', 'arrears', 'overtime_pay',
      'gross', 'deductions', 'net', 'advance_deduction',
      'loan_deduction', 'pf_deduction', 'esi_deduction',
      'pt_deduction', 'tds_deduction', 'other_deduction'
    ];
    for (final item in items) {
      final id = (item['employee_id'] ?? '').toString();
      final name = id.isEmpty ? 'Unknown employee' : employeeName(id);
      if (id.isEmpty) {
        issues.add('Payroll entry is missing an employee ID.');
      } else if (!seen.add(id)) {
        issues.add('$name: duplicate payroll entry.');
      }
      for (final field in moneyFields) {
        final raw = item[field];
        final value = raw == null ? null : double.tryParse(raw.toString());
        if (value == null || !value.isFinite) {
          issues.add('$name: invalid $field amount.');
        } else if (value < 0) {
          issues.add('$name: negative $field amount.');
        }
      }
      final gross = double.tryParse('${item['gross']}');
      final deductions = double.tryParse('${item['deductions']}');
      final net = double.tryParse('${item['net']}');
      if (gross != null && deductions != null && net != null &&
          gross.isFinite && deductions.isFinite && net.isFinite) {
        if (deductions > gross) {
          issues.add('$name: deductions exceed gross salary.');
        }
        if ((gross - deductions - net).abs() > 0.02) {
          issues.add('$name: gross minus deductions does not match net.');
        }
        if (gross == 0) {
          issues.add('$name: zero gross salary; verify salary assignment.');
        }
      }
      if (item['attendance_prorated'] == true) {
        final days = int.tryParse('${item['expected_work_days']}');
        if (days == null || days < 1 || days > 31) {
          issues.add('$name: expected work days must be between 1 and 31.');
        }
        final attended = int.tryParse('${item['attended_days']}');
        if (attended == null || attended < 0) {
          issues.add('$name: invalid attended days.');
        }
      }
      final overtimeMinutes = int.tryParse('${item['approved_overtime_minutes']}');
      if (overtimeMinutes == null || overtimeMinutes < 0) {
        issues.add('$name: invalid approved OT minutes.');
      }
    }
    return issues;
  }



  // Export the same HR-authorized audit records shown in the history dialog.
  // CSV cells are escaped to avoid spreadsheet formula execution.
  Future<void> exportPayrollAudit(List<Map<String, dynamic>> entries) async {
    if (!widget.admin || entries.isEmpty) return;
    final rows = <String>[
      ['Timestamp (UTC)', 'Actor ID', 'Table', 'Action', 'Record ID',
       'Payroll Run ID', 'Details'].map(csvCell).join(','),
      for (final entry in entries)
        [entry['created_at'], entry['actor_id'], entry['table_name'],
         entry['action'], entry['record_id'], entry['run_id'],
         jsonEncode(entry['details'] ?? {})].map(csvCell).join(','),
    ];
    try {
      final bytes = Uint8List.fromList(
          utf8.encode('\uFEFF${rows.join('\r\n')}\r\n'));
      await csv_export.saveCsv(bytes, 'smarthr_payroll_audit.csv');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Audit export failed: ${smartHrErrorMessage(e)}')));
      }
    }
  }

  Future<void> showPayrollAuditHistory() async {
    if (!widget.admin) return;
    try {
      final result = await db.from('payroll_audit_logs')
          .select('id,created_at,actor_id,table_name,action,record_id,run_id,details')
          .order('created_at', ascending: false).limit(150);
      if (!mounted) return;
      final entries = List<Map<String, dynamic>>.from(result);
      await showDialog<void>(context: context, builder: (ctx) => _PayrollDialog(
        title: const Text('Payroll audit & approval history (latest 150)'),
        content: SizedBox(width: 680, height: 480, child: entries.isEmpty
          ? const Center(child: Text('No audit events recorded yet.'))
          : ListView.builder(itemCount: entries.length, itemBuilder: (context, index) {
              final e = entries[index];
              final details = e['details'] as Map<String, dynamic>? ?? {};
              final timestamp = DateTime.tryParse('${e['created_at']}')?.toLocal().toString() ?? '${e['created_at']}';
              final status = details['new_status'] == null ? '' : ' • Status: ${details['new_status']}';
              return ListTile(
                leading: const Icon(Icons.history),
                title: Text('${e['table_name']} • ${e['action']}$status'),
                subtitle: SelectableText('$timestamp\nActor: ${e['actor_id'] ?? 'unknown'}\nRecord: ${e['record_id']}'),
                isThreeLine: true,
              );
            })),
        actions: [
          TextButton(
            onPressed: entries.isEmpty ? null : () => exportPayrollAudit(entries),
            child: const Text('Export audit CSV'),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Audit history unavailable: ${smartHrErrorMessage(e)}')));
      }
    }
  }

  Future<void> showPayslipBreakdown(Map<String, dynamic> item) async {
    final hasFixed = item['fixed_basic'] != null;
    final rows = <(String, dynamic, bool)>[
      if (hasFixed) ('Monthly Basic (Fixed)', item['fixed_basic'], false),
      if (hasFixed && numValue(item['fixed_hra']) > 0) ('Monthly HRA (Fixed)', item['fixed_hra'], false),
      if (hasFixed && numValue(item['fixed_allowances']) > 0) ('Monthly Allowances (Fixed)', item['fixed_allowances'], false),
      if (numValue(item['lop_amount']) > 0) ('LOP deduction (attendance)', item['lop_amount'], true),
      (hasFixed ? 'Earned Basic' : 'Basic salary', item['basic'], false),
      ('HRA', item['hra'], false),
      ('Allowances', item['allowances'], false),
      ('Bonus', item['bonus'], false),
      ('Incentive', item['incentive'], false),
      ('Arrears', item['arrears'], false),
      ('OT pay', item['overtime_pay'], false),
      ('Gross earnings (Earned)', item['gross'], false),
      ('PF deduction', item['pf_deduction'], false),
      ('ESI deduction', item['esi_deduction'], false),
      ('Professional tax', item['pt_deduction'], false),
      ('TDS deduction', item['tds_deduction'], false),
      ('Other deduction', item['other_deduction'], false),
      ('Salary advance', item['advance_deduction'], false),
      ('Loan deduction', item['loan_deduction'], false),
      ('Total deductions', item['deductions'], false),
      ('Net salary', item['net'], false),
    ];
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => _PayrollDialog(
        title: Text(widget.admin
            ? 'Salary breakdown — ${employeeName(item['employee_id'].toString())}'
            : 'My salary breakdown'),
        content: SizedBox(
          width: 520,
          child: ListView(
            shrinkWrap: true,
            children: [
              Text('Payroll month: $payrollMonth',
                style: const TextStyle(color: Color(0xFF637395))),
              const SizedBox(height: 10),
              for (final row in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    Expanded(child: Text(row.$1,
                      style: TextStyle(fontWeight:
                        row.$1 == 'Net salary' || row.$1 == 'Gross earnings (Earned)' || row.$1 == 'Total deductions'
                            ? FontWeight.w800
                            : FontWeight.normal))),
                    const SizedBox(width: 12),
                    Text(row.$3 ? '- ${money(row.$2)}' : money(row.$2),
                      style: TextStyle(
                        color: row.$3 ? const Color(0xFFB42318) : null,
                        fontWeight:
                          row.$1 == 'Net salary' || row.$1 == 'Gross earnings (Earned)' || row.$1 == 'Total deductions'
                              ? FontWeight.w800
                              : FontWeight.w600)),
                  ]),
                ),
              const Divider(),
              Text('Attended days: ${item['attended_days'] ?? '—'}'
                '  •  Approved OT: ${item['approved_overtime_minutes'] ?? 0} min'),
              const SizedBox(height: 8),
              const Text('Figures come from the saved payroll record. '
                'Payslip availability depends on payroll approval.',
                style: TextStyle(fontSize: 12, color: Color(0xFF637395))),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close')),
          if (selectedStatus == 'approved')
            FilledButton.icon(
              onPressed: () {
                Navigator.pop(dialogContext);
                sharePayslip(item);
              },
              icon: const Icon(Icons.picture_as_pdf_outlined),
              label: const Text('Share payslip'),
            ),
        ],
      ),
    );
  }

  Widget _payrollInfoChip(IconData icon, String label) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
    decoration: BoxDecoration(color: Colors.white.withValues(alpha: .14), borderRadius: BorderRadius.circular(12)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 15, color: Colors.white),
      const SizedBox(width: 7),
      Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 12)),
    ]),
  );


  // Payroll register: one consistent all-employee table in each workflow stage.
  // All totals and exports are based on the full selected run, not visible page.
  static const _registerHeaders = <String>[
    'Employee ID', 'Employee Name', 'Monthly Basic', 'LOP Cut', 'Earned Basic',
    'HRA', 'Other Allowances', 'OT Earnings', 'Present Days', 'LOP Days',
    'PF', 'ESI', 'Tax', 'Bonus',
    'Incentive', 'Arrears', 'Other Deductions', 'Total Deductions',
    'Gross Salary', 'Net Salary'
  ];

  List<String> _registerCells(Map<String, dynamic> i, String code, String name) {
    return [code, name, money(i['fixed_basic'] ?? i['basic']), money(i['lop_amount'] ?? 0),
      money(i['basic']), money(i['hra']), money(i['allowances']),
      money(i['overtime_pay']), '${i['attended_days'] ?? '—'}',
      '${i['lop_days'] ?? '—'}', money(i['pf_deduction']),
      money(i['esi_deduction']), money(i['tds_deduction']),
      money(i['bonus']), money(i['incentive']), money(i['arrears']),
      money(i['other_deduction']), money(i['deductions']),
      money(i['gross']), money(i['net'])];
  }

  Widget _payrollRegister() {
    const navy = Color(0xFF0A3D91);
    const blue = Color(0xFF0755C7);
    const ink = Color(0xFF102A52);
    final net = items.fold<double>(0, (a, b) => a + numValue(b['net']));
    final filtered = items.where((i) {
      final id = i['employee_id'].toString();
      if (employeeFilter != 'all' && employeeFilter != id) return false;
      if (searchFilter.isNotEmpty &&
          !employeeName(id).toLowerCase().contains(searchFilter) &&
          !employeeCode(id).toLowerCase().contains(searchFilter)) {
        return false;
      }
      final n = numValue(i['net']);
      return statusFilter == 'all' ||
          (statusFilter == 'positive' && n > 0) ||
          (statusFilter == 'zero' && n <= 0);
    }).toList();
    final maxPage = filtered.isEmpty ? 0 : (filtered.length - 1) ~/ _registerPageSize;
    final page = _registerPage.clamp(0, maxPage).toInt();
    final visible = filtered.skip(page * _registerPageSize).take(_registerPageSize).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 18),
      Row(children: [
        Expanded(child: _registerMetric('Total Employees', '${items.length}',
          Icons.groups_outlined, const Color(0xFFE6F2FF), blue)),
        const SizedBox(width: 10),
        Expanded(child: _registerMetric('Total Net Salary', money(net),
          Icons.account_balance_wallet_outlined, const Color(0xFFE1F9EE), const Color(0xFF08743D))),
      ]),
      const SizedBox(height: 20),
      Row(children: [
        const Expanded(child: Text('All Employees · Salary Register',
          style: TextStyle(fontSize: 17, color: ink, fontWeight: FontWeight.w800))),
        PopupMenuButton<String>(tooltip: 'Export complete payroll run',
          enabled: !busy && items.isNotEmpty,
          onSelected: (v) {
            if (v == 'pdf') exportPayrollRegisterPdf();
            if (v == 'csv') exportPayrollReport();
            if (v == 'xlsx') exportPayrollXlsx();
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'pdf', child: Text('PDF · All employees')),
            PopupMenuItem(value: 'csv', child: Text('CSV · All employees')),
            PopupMenuItem(value: 'xlsx', child: Text('XLSX · All employees')),
          ],
          child: const Padding(padding: EdgeInsets.all(8), child: Row(
            mainAxisSize: MainAxisSize.min, children: [Icon(Icons.download_outlined, size: 17),
              SizedBox(width: 4), Text('Export', style: TextStyle(fontSize: 12)),
              Icon(Icons.arrow_drop_down, size: 18)])),
        ),
      ]),
      const SizedBox(height: 10),
      const Row(children: [Icon(Icons.swipe, size: 15, color: Color(0xFF64748B)), SizedBox(width: 6), Text('Scroll horizontally to view all salary columns', style: TextStyle(fontSize: 11, color: Color(0xFF64748B)))]),
      const SizedBox(height: 6),
      Container(clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFD5E3F5))),
        child: Scrollbar(controller: _registerHorizontalController, thumbVisibility: true, trackVisibility: true, scrollbarOrientation: ScrollbarOrientation.bottom, child: SingleChildScrollView(controller: _registerHorizontalController, scrollDirection: Axis.horizontal, child: DataTable(
          headingRowColor: WidgetStateProperty.all(navy),
          dataRowMinHeight: 48, dataRowMaxHeight: 54,
          columnSpacing: 24, horizontalMargin: 16,
          columns: [
            for (final h in _registerHeaders) ...[
              DataColumn(label: SizedBox(
                width: h == 'Employee Name' ? 130 : 95,
                child: Text(h, style: const TextStyle(color: Colors.white,
                  fontSize: 12, fontWeight: FontWeight.w800)))),
              if (h == 'Employee Name')
                const DataColumn(label: SizedBox(
                  width: 64,
                  child: Text('Payslip', style: TextStyle(color: Colors.white,
                    fontSize: 12, fontWeight: FontWeight.w800)))),
            ],
          ],
          rows: [for (var j = 0; j < visible.length; j++) DataRow(
            color: WidgetStateProperty.all(j.isEven ? Colors.white : const Color(0xFFF1F6FD)),
            onSelectChanged: (_) => showPayslipBreakdown(visible[j]),
            cells: [
              for (var c = 0; c < _registerHeaders.length; c++) ...[
                DataCell(
                  Text(_registerCells(visible[j], employeeCode(visible[j]['employee_id'].toString()),
                    employeeName(visible[j]['employee_id'].toString()))[c],
                    style: TextStyle(fontSize: 12,
                      fontWeight: _registerHeaders[c] == 'Net Salary' ? FontWeight.w800 : FontWeight.w500,
                      color: _registerHeaders[c] == 'Net Salary'
                          ? const Color(0xFF08743D)
                          : (_registerHeaders[c] == 'LOP Cut' || _registerHeaders[c] == 'Total Deductions'
                              ? const Color(0xFFB42318)
                              : ink)))),
                if (_registerHeaders[c] == 'Employee Name')
                  DataCell(IconButton(
                    tooltip: selectedStatus == 'approved'
                        ? 'Download individual payslip PDF'
                        : 'Payslip PDF available after approval',
                    onPressed: selectedStatus == 'approved'
                        ? () => sharePayslip(visible[j])
                        : null,
                    icon: Icon(
                      Icons.picture_as_pdf_outlined,
                      color: selectedStatus == 'approved'
                          ? const Color(0xFF1763BD)
                          : Colors.grey,
                    ),
                  )),
              ],
            ])],
        )))),
      if (filtered.isEmpty) const Padding(padding: EdgeInsets.all(14),
        child: Text('No employees match the selected filters.')),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(child: Text('Showing ${filtered.isEmpty ? 0 : page * _registerPageSize + 1}–${(page * _registerPageSize + visible.length)} of ${filtered.length} employees',
          style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)))),
        IconButton(tooltip: 'Previous page', onPressed: page == 0 ? null :
          () => setState(() => _registerPage = page - 1), icon: const Icon(Icons.chevron_left)),
        Text('${page + 1} / ${maxPage + 1}', style: const TextStyle(fontSize: 12)),
        IconButton(tooltip: 'Next page', onPressed: page >= maxPage ? null :
          () => setState(() => _registerPage = page + 1), icon: const Icon(Icons.chevron_right)),
      ]),
      const Text('LOP estimate = calendar days of the month − payable days (present, weekly off, paid holiday, paid leave). Absent and unpaid leave days are deducted; payroll amounts remain unchanged.',
        style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
    ]);
  }

  Widget _registerMetric(String title, String value, IconData icon, Color bg, Color accent) =>
    Container(padding: const EdgeInsets.all(16), decoration: BoxDecoration(
      color: bg, borderRadius: BorderRadius.circular(12),
      border: Border.all(color: const Color(0xFFC6DCF7))),
      child: Row(children: [Icon(icon, size: 29, color: accent),
        const SizedBox(width: 12), Expanded(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontSize: 12, color: Color(0xFF244264))),
          const SizedBox(height: 5),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
            child: Text(value, style: TextStyle(fontSize: 22, color: accent,
              fontWeight: FontWeight.w800))),
        ]))]));

  Future<void> exportPayrollRegisterPdf() async {
    if (selectedRun == null || items.isEmpty || busy) return;
    try {
      final run = await db.from('payroll_runs').select('id,pay_month,status')
          .eq('id', selectedRun!).single();
      final records = await _allPayrollExportRows(selectedRun!);
      if (records.isEmpty) throw StateError('No payroll entries to export.');
      final codes = await loadAssignedEmployeeCodes(db,
          records.map((r) => r['employee_id'].toString()));
      final rows = <List<String>>[];
      for (final r in records) {
        final id = r['employee_id'].toString();
        rows.add(_registerCells(r, requiredAssignedEmployeeCode(codes, r['employee_id']), employeeName(id))
          .map((cell) => cell.replaceAll('₹', 'INR ')).toList());
      }
      final doc = pw.Document();
      doc.addPage(pw.MultiPage(pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(12),
        footer: (ctx) => pw.Align(alignment: pw.Alignment.centerRight,
          child: pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 7))),
        build: (_) => [
          pw.Text('SmartHr  |  Payroll Salary Register', style: pw.TextStyle(
            fontSize: 17, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 5),
          pw.Text('Month: ${run['pay_month']}     Status: ${run['status']}     Employees: ${records.length}',
            style: const pw.TextStyle(fontSize: 9)),
          pw.SizedBox(height: 10),
          pw.TableHelper.fromTextArray(headers: _registerHeaders, data: rows,
            columnWidths: {for (var c = 0; c < _registerHeaders.length; c++) c: pw.FlexColumnWidth(c == 1 ? 1.8 : (c == 0 ? 1.15 : 1.0))},
            headerDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFF0A3D91)),
            headerStyle: pw.TextStyle(color: PdfColors.white,
              fontWeight: pw.FontWeight.bold, fontSize: 6),
            cellStyle: const pw.TextStyle(fontSize: 6),
            cellPadding: const pw.EdgeInsets.symmetric(horizontal: 2, vertical: 4),
            oddRowDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF1F6FD))),
        ]));
      await Printing.sharePdf(bytes: await doc.save(),
        filename: 'smarthr_payroll_register_${run['pay_month']}.pdf');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Payroll PDF export failed: ${smartHrErrorMessage(e)}')));
      }
    }
  }

  void openExtra(String kind) { Navigator.push(context, MaterialPageRoute(builder: (_) => AdvancedPayrollPage(admin: true, kind: kind))); }
  List<Map<String, dynamic>> extraPayments = [];
  String? extraError;

  Future<void> loadExtraPayments(int request, String requestedMonth) async {
    try {
      final user = db.auth.currentUser;
      if (user == null) return;
      final rows = await db.from('payroll_extra_payments').select()
          .eq('employee_id', user.id).eq('period', '$requestedMonth-01')
          .eq('status', 'Paid').eq('mode', 'Separate')
          .order('paid_at', ascending: true);
      if (mounted && request == _loadSequence) {
        setState(() => extraPayments = List<Map<String, dynamic>>.from(rows));
      }
    } catch (_) {
      if (mounted && request == _loadSequence) {
        setState(() => extraError = 'Unable to load additional payments.');
      }
    }
  }

  String extraDate(dynamic value) {
    final date = DateTime.tryParse('${value ?? ''}')?.toLocal();
    if (date == null) return 'Not available';
    return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
  }

  Future<void> shareExtraPayment(Map<String, dynamic> row) async {
    try {
      await shareExtraPaymentPdf(row);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to download payment slip.')));
      }
    }
  }

  Widget extraPaymentCard(Map<String, dynamic> row) {
    final kind = row['kind'].toString();
    final label = kind == 'Arrears' ? 'Increment Arrears' : kind;
    const names = ['January','February','March','April','May','June','July','August','September','October','November','December'];
    final monthLabel = '${names[month.month - 1]} ${month.year}';
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(children: [
          Container(padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: const Color(0xFFFFF0E3), borderRadius: BorderRadius.circular(12)),
            child: Icon(kind == 'Bonus' ? Icons.card_giftcard : kind == 'Incentive' ? Icons.emoji_events_outlined : Icons.trending_up, color: const Color(0xFFE87919))),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$monthLabel – $label', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            const SizedBox(height: 4),
            Text('Credited: ${extraDate(row['paid_at'])}', style: const TextStyle(fontSize: 12, color: Color(0xFF637395))),
            const SizedBox(height: 4),
            Text('$label amount: ${money(row['amount'])}  •  Paid', style: const TextStyle(fontWeight: FontWeight.w600)),
          ])),
          IconButton(tooltip: 'Download / share PDF', onPressed: () => shareExtraPayment(row),
            icon: const Icon(Icons.picture_as_pdf_outlined, color: Color(0xFF1763BD))),
        ])),
    );
  }

  @override Widget build(BuildContext context) => widget.admin ? Theme(data:phase19Theme(context),child:Builder(builder:buildContent)) : buildContent(context);
 Widget buildContent(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(widget.admin?'Payroll Management':'My Payslips')),body:ListView(padding:const EdgeInsets.all(16),children:[
      const SmartHrSectionHeader(title: 'Payroll', subtitle: 'SmartHr • Workforce management', icon: Icons.account_balance_wallet_outlined),
      SmartHrReveal(delayMs: 80, child: Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          gradient: const LinearGradient(colors: [Color(0xFF07346C), Color(0xFF0758B8), Color(0xFF1594E5)]),
          borderRadius: BorderRadius.circular(24),
          boxShadow: const [BoxShadow(color: Color(0x25234F99), blurRadius: 18, offset: Offset(0, 8))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.white.withValues(alpha: .15), borderRadius: BorderRadius.circular(14)), child: const Icon(Icons.account_balance_wallet_outlined, color: Colors.white, size: 27)),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(widget.admin ? 'PAYROLL WORKSPACE' : 'MY SALARY', style: const TextStyle(color: Color(0xFFD1E1FF), fontSize: 11, letterSpacing: 1.2, fontWeight: FontWeight.w700)),
              const SizedBox(height: 5),
              Text(widget.admin ? 'Manage salary & payouts' : 'Payslips & earnings', style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800)),
            ])),
          ]),
          const SizedBox(height: 16),
          Wrap(spacing: 8, runSpacing: 8, children: [
            _payrollInfoChip(Icons.calendar_today, '${month.year}-${month.month.toString().padLeft(2, '0')}'),
            if (widget.admin) _payrollInfoChip(Icons.receipt_long_outlined, '${items.length} payroll items'),
            if (widget.admin) _payrollInfoChip(Icons.verified_outlined, selectedStatus ?? 'Not generated'),
          ]),
        ]),
      )),
    if(widget.admin) ...[
      CorporateMetricStrip(items: [
        CorporateMetricItem('Payroll items loaded', '${items.length}',
          Icons.receipt_long_rounded, const Color(0xFF0756B8)),
        CorporateMetricItem('Available payroll runs', '${runs.length}',
          Icons.calendar_month_rounded, const Color(0xFF8646CB)),
        CorporateMetricItem('Selected month',
          '${month.year}-${month.month.toString().padLeft(2, '0')}',
          Icons.date_range_rounded, const Color(0xFF008F88)),
        CorporateMetricItem('Run status', selectedStatus ?? 'Not selected',
          Icons.fact_check_outlined, const Color(0xFFD48A0C)),
      ]),
      const SizedBox(height: 16),
    ],
    if(widget.admin)Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18), border: Border.all(color: const Color(0xFFDCE7F5))), child: Wrap(spacing:10,runSpacing:10,children:[_PayrollTile(onPressed:busy?null:bulkSalaryStructureDialog,icon:const Icon(Icons.groups),label:const Text('Salary Structure')),_PayrollTile(onPressed:busy||items.isEmpty||selectedStatus!='draft'?null:bulkPayrollAdjustments,icon:const Icon(Icons.edit_note),label:const Text('Bulk payroll adjustments')),_PayrollTile(onPressed:busy?null:showPaidDayPreview,icon:const Icon(Icons.calendar_month),label:const Text('Paid day preview')),_PayrollTile(onPressed:busy?null:dailyWageDialog,icon:const Icon(Icons.currency_rupee),label:const Text('Daily wage')),_PayrollTile(onPressed:busy?null:()=>openExtra('Bonus'),icon:const Icon(Icons.card_giftcard),label:const Text('Bonus')),_PayrollTile(onPressed:busy?null:()=>openExtra('Incentive'),icon:const Icon(Icons.emoji_events),label:const Text('Incentive')),_PayrollTile(onPressed:busy?null:()=>openExtra('Arrears'),icon:const Icon(Icons.layers),label:const Text('Arrears')),_PayrollTile(onPressed:busy?null:()=>openExtra('Payment History'),icon:const Icon(Icons.receipt_long),label:const Text('Payment history')),_PayrollTile(onPressed:busy?null:()=>bulkEmployeePayrollDialog('proration'),icon:const Icon(Icons.event_available),label:const Text('Attendance proration')),_PayrollTile(onPressed:busy?null:()=>bulkEmployeePayrollDialog('advance'),icon:const Icon(Icons.payments),label:const Text('Salary advances')),_PayrollTile(onPressed:busy?null:()=>bulkEmployeePayrollDialog('loan'),icon:const Icon(Icons.account_balance_wallet),label:const Text('Employee loan')),_PayrollTile(onPressed:busy?null:loanOverview,icon:const Icon(Icons.list_alt),label:const Text('Loan ledger')),_PayrollTile(onPressed:busy?null:showPayrollAnalytics,icon:const Icon(Icons.analytics),label:const Text('Payroll analytics')),_PayrollTile(onPressed:busy?null:showPayrollAuditHistory,icon:const Icon(Icons.manage_history),label:const Text('Audit history')),_PayrollTile(onPressed:busy||items.isEmpty?null:exportPayrollReport,icon:const Icon(Icons.table_chart),label:const Text('Export detailed payroll CSV')),_PayrollTile(onPressed:busy||items.isEmpty?null:exportPayrollXlsx,icon:const Icon(Icons.grid_on),label:const Text('Export payroll Excel XLSX')),_PayrollTile(onPressed:busy?null:_pickMonth,icon:const Icon(Icons.calendar_month),label:Text('${month.year}-${month.month.toString().padLeft(2,'0')}')),
    _PayrollTile(
      onPressed: busy ? null : load,
      icon: const Icon(Icons.refresh),
      label: const Text('Refresh payroll'),
    ),
    FilledButton(onPressed:busy||selectedMonthHasRun||!_monthUnlockChecked||!_monthUnlocked?null:generatePayrollSafely,child:Text(selectedMonthApproved?'Payroll Already Approved':selectedMonthHasRun?'Payroll Already Generated':!_monthUnlockChecked?'Checking payroll date...':!_monthUnlocked?'Available from ${_monthUnlockDate ?? 'next month'}':'Generate payroll')),
    if (widget.admin && selectedMonthHasRun && !selectedMonthApproved && selectedStatus == 'draft')
      OutlinedButton.icon(
        onPressed: busy || !_monthUnlockChecked || !_monthUnlocked ? null : regenerateDraftPayroll,
        icon: const Icon(Icons.restart_alt),
        label: const Text('Regenerate draft'),
      ),
    ])),
    if (widget.admin && _monthUnlockError != null && !selectedMonthHasRun)
      Padding(padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(_monthUnlockError!, style: const TextStyle(color: Colors.red))),
    if(widget.admin && selectedStatus=='approved' && items.isNotEmpty)Padding(padding:const EdgeInsets.symmetric(vertical:8),child:OutlinedButton.icon(onPressed:busy?null:exportBankSheet,icon:const Icon(Icons.file_download),label:const Text('Export bank payment CSV'))),
    if(widget.admin && !selectedMonthHasRun && !busy)
      const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text('No payroll generated for the selected month. Review salary settings before generating.'),
      ),
    if (!widget.admin)
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          OutlinedButton.icon(
            onPressed: busy ? null : _pickMonth,
            icon: const Icon(Icons.calendar_month_outlined),
            label: Text('Month: ${month.year}-${month.month.toString().padLeft(2, '0')}'),
          ),
          OutlinedButton.icon(
            onPressed: busy ? null : load,
            icon: const Icon(Icons.refresh),
            label: const Text('Refresh'),
          ),
        ]),
      ),
    if(busy)const LinearProgressIndicator(),
    if(error!=null)Padding(padding:const EdgeInsets.all(12),child:SelectableText(error!,style:const TextStyle(color:Colors.red))),
    if(!widget.admin && runs.isNotEmpty)
      DropdownButtonFormField<String>(
        key: ValueKey('emp-run-$selectedRun'),
        initialValue: runs.any((r) => r['id'].toString() == selectedRun) ? selectedRun : null,
        decoration: const InputDecoration(labelText: 'Select payslip month'),
        items: runs.map((r) => DropdownMenuItem<String>(
          value: r['id'].toString(),
          child: Text('${r['pay_month']} — ${r['status']}'),
        )).toList(),
        onChanged: busy ? null : (v) {
          if (v == null) return;
          final chosen = runs.where((r) => r['id'].toString() == v).firstOrNull;
          final parsed = DateTime.tryParse('${chosen?['pay_month'] ?? ''}');
          setState(() {
            _hasPickedMonthManually = true;
            selectedRun = v;
            if (parsed != null) month = DateTime(parsed.year, parsed.month);
          });
          load();
        },
      )
    else if(widget.admin && runs.any((r) => r['pay_month'].toString().startsWith(selectedMonthKey.substring(0, 7))))
      DropdownButtonFormField<String>(
        key: ValueKey('run-$selectedMonthKey-$selectedRun'),
        initialValue: selectedRun,
        decoration: const InputDecoration(labelText: 'Payroll run'),
        items: runs.where((r) => r['pay_month'].toString().startsWith(selectedMonthKey.substring(0, 7)))
            .map((r) => DropdownMenuItem<String>(
                value: r['id'].toString(),
                child: Text('${r['pay_month']} — ${r['status']}'))).toList(),
        onChanged: busy ? null : (v) { if (v != null) { setState(() => selectedRun = v); load(); } },
      ),
    if(widget.admin && items.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Wrap(spacing: 12, runSpacing: 8, children: [
      SizedBox(width: 250, child: DropdownButtonFormField<String>(
        key: ValueKey('employee-filter-$employeeFilter'), initialValue: (employeeFilter == 'all' || employees.any((e) => e['id'].toString() == employeeFilter)) ? employeeFilter : 'all',
        isExpanded: true, decoration: const InputDecoration(labelText: 'Filter employee', border: OutlineInputBorder()),
        items: [const DropdownMenuItem(value: 'all', child: Text('All employees')),
          ...employees.where((e) => items.any((i) => i['employee_id'].toString() == e['id'].toString())).map((e) => DropdownMenuItem(value: e['id'].toString(), child: Text('${e['full_name'] ?? 'Employee'} • ${employeeCode(e['id'].toString())}', overflow: TextOverflow.ellipsis)))],
        onChanged: (v) => setState(() => employeeFilter = v ?? 'all'),
      )),
      SizedBox(width: 260, child: SmartHrKeyboardField(decoration: const InputDecoration(labelText: 'Search employee name / ID', prefixIcon: Icon(Icons.search), border: OutlineInputBorder()), onChanged: (v) => setState(() => searchFilter = v.trim().toLowerCase()))),
      SizedBox(width: 190, child: DropdownButtonFormField<String>(
        key: ValueKey('salary-status-$statusFilter'), initialValue: ['all', 'positive', 'zero'].contains(statusFilter) ? statusFilter : 'all', isExpanded: true, decoration: const InputDecoration(labelText: 'Salary status', border: OutlineInputBorder()),
        items: const [DropdownMenuItem(value: 'all', child: Text('All salaries')), DropdownMenuItem(value: 'positive', child: Text('Net above zero')), DropdownMenuItem(value: 'zero', child: Text('Zero / negative net'))],
        onChanged: (v) => setState(() => statusFilter = v ?? 'all'),
      )),
    ])),
    if(widget.admin && selectedRun!=null && selectedStatus=='approved')
      Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: OutlinedButton.icon(icon: const Icon(Icons.payments_outlined), label: const Text('Salary payment management'), onPressed: busy ? null : () async { final user=db.auth.currentUser; if(user==null)return; try { final p=await db.from('profiles').select('role,status').eq('id',user.id).single(); if(!context.mounted)return; if(p['role']=='super_admin' && p['status']=='active') Navigator.push(context, MaterialPageRoute(builder:(_)=>PayrollPaymentPage(runId:selectedRun!))); } catch (_) { if(context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Unable to open payment management.'))); } })),
    if(widget.admin && widget.canDistributeSalary && selectedRun != null && selectedStatus == 'approved')
      Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: OutlinedButton.icon(
        onPressed: busy ? null : () async {
          final runId = selectedRun;
          if (runId == null) return;
          final user = db.auth.currentUser;
          if(user == null) return;
          try {
            final p = await db.from('profiles').select('role,status').eq('id',user.id).single();
            if(!context.mounted) return;
            if(p['role'] != 'super_admin' || p['status'] != 'active') {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Only the administrator can send salary emails.'))); return;
            }
            Navigator.push(context, MaterialPageRoute(builder: (_) => SalaryEmailPage(runId: runId, month: payrollMonth)));
          } catch (_) { if(context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Unable to open salary emails. Please try again.'))); }
        }, icon: const Icon(Icons.mail_outline), label: const Text('Salary email distribution'))),
    if(widget.admin && selectedRun!=null && selectedStatus=='draft')Padding(padding:const EdgeInsets.symmetric(vertical:12),child:FilledButton.icon(icon:const Icon(Icons.verified),label:const Text('Approve and lock payroll'),onPressed:busy?null:()async{final yes = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        bool reviewed = false;
        return StatefulBuilder(builder: (dialogContext, updateDialog) => _PayrollDialog(
          title: const Row(children: [
            Icon(Icons.lock_outline, color: Colors.white),
            SizedBox(width: 10),
            Expanded(child: Text('Approve and lock payroll')),
          ]),
          content: SizedBox(width: 420, child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('This will finalize the selected payroll run. Employees will be able to view their payslips.'),
              const SizedBox(height: 12),
              const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.warning_amber_rounded, color: Color(0xFFB45309)),
                SizedBox(width: 8),
                Expanded(child: Text('Approved payroll cannot be edited. Review the salary amounts and deductions before continuing.')),
              ]),
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: reviewed,
                onChanged: (value) => updateDialog(() => reviewed = value ?? false),
                title: const Text('I have reviewed the payroll details.'),
              ),
            ]),
          )),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton.icon(
              onPressed: reviewed ? () => Navigator.pop(dialogContext, true) : null,
              icon: const Icon(Icons.lock_outline, size: 18),
              label: const Text('Approve and lock'),
            ),
          ],
        ));
      },
    );if(yes==true){
      // Refresh the selected run before approval to avoid approving a stale view.
      // Server-side payroll_approve must still enforce authorization and locking.
      final runId = selectedRun;
      if (runId == null) return;
      try {
        final latestRun = await db.from('payroll_runs')
            .select('status').eq('id', runId).single();
        if (!context.mounted) return;
        if (latestRun['status'] != 'draft') {
          await load();
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Payroll status changed. Data refreshed; review again.')));
          return;
        }
        final latestItems = await db.from('payroll_items')
            .select('id,employee_id,basic,hra,allowances,deductions,bonus,incentive,arrears,overtime_pay,gross,net,approved_overtime_minutes,attended_days,expected_work_days,attendance_prorated,advance_deduction,loan_deduction,pf_deduction,esi_deduction,pt_deduction,tds_deduction,other_deduction,employer_esi_contribution')
            .eq('run_id', runId).order('employee_id');
        if (!context.mounted) return;
        // Always review the freshly fetched payroll, not the old UI snapshot.
        var refreshedItems = List<Map<String, dynamic>>.from(latestItems);
        try {
          final runMonth = month;
          final key = '${runMonth.year}-${runMonth.month.toString().padLeft(2, '0')}-01';
          final lop = await _loadLopDays(key);
          refreshedItems = _attachLopDays(refreshedItems, lop);
          refreshedItems = await _attachFixedAndLopAmounts(refreshedItems, key);
        } catch (_) {}
        if (!mounted) return;
        setState(() => items = refreshedItems);
      } catch (e) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Could not refresh payroll for approval: ${smartHrErrorMessage(e)}')));
        return;
      }
      final issues = payrollReviewIssues();
      if (issues.isNotEmpty) {
        if (!context.mounted) return;
        await showDialog<void>(context:context,builder:(c)=>_PayrollDialog(
          title:const Text('Payroll review required'),
          content:SizedBox(width:(MediaQuery.of(c).size.width-64).clamp(260.0,500.0).toDouble(),child:SingleChildScrollView(child:Text(
            'Approval blocked until these warnings are resolved:\n\n${issues.join('\n')}'))),
          actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Close'))],
        ));
        return;
      }
      // Use the same run ID that was reviewed, even if selection changes.
      if (!context.mounted || selectedRun != runId) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Selected payroll changed. Review again before approval.')));
        }
        return;
      }
      await action(() async {
        try {
          await db.rpc('payroll_mark_reviewed', params: {'p_run': runId});
        } catch (e) {
          final msg = '$e';
          if (!(msg.contains('payroll_mark_reviewed') &&
              (msg.contains('PGRST202') ||
                  msg.contains('Could not find') ||
                  msg.contains('does not exist')))) {
            rethrow;
          }
        }
        await db.rpc('payroll_approve', params: {'p_run': runId});
      });
    }})),
    if (widget.admin) _payrollRegister(),
    if(items.isEmpty && !busy)Padding(padding:const EdgeInsets.all(16),child:Text(widget.admin || runs.isEmpty ? 'No payroll entries available.' : 'No payslip available for ${month.year}-${month.month.toString().padLeft(2, '0')}. Choose another month above.')),
    if(items.isNotEmpty)const Padding(
      padding: EdgeInsets.symmetric(vertical: 8),
      child: Text('Tap any payroll entry to view a detailed salary breakdown.',
        style: TextStyle(fontSize: 12, color: Color(0xFF637395))),
    ),
    if (!widget.admin) ...[
    for(final item in items.where((item) {
      if (!widget.admin) return true;
      final id = item['employee_id'].toString();
      if (employeeFilter != 'all' && employeeFilter != id) return false;
      if (searchFilter.isNotEmpty && !employeeName(id).toLowerCase().contains(searchFilter) && !employeeCode(id).toLowerCase().contains(searchFilter)) return false;
      final net = numValue(item['net']);
      if (statusFilter == 'positive' && net <= 0) return false;
      if (statusFilter == 'zero' && net > 0) return false;
      return true;
    }))Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(children: [
          Container(padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: const Color(0xFFEAF2FF), borderRadius: BorderRadius.circular(12)),
            child: const Icon(Icons.receipt_long_outlined, color: Color(0xFF1763BD))),
          const SizedBox(width: 12),
          Expanded(child: InkWell(onTap: () => showPayslipBreakdown(item),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(widget.admin ? '${employeeName(item['employee_id'].toString())} • ${employeeCode(item['employee_id'].toString())}' : payslipMonthLabel,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              const SizedBox(height: 4),
              Text('Month: $payslipMonthLabel  •  Created: $payslipCreatedDate',
                style: const TextStyle(fontSize: 12, color: Color(0xFF637395))),
              const SizedBox(height: 4),
              Text('Net salary: ${money(item['net'])}  •  ${selectedStatus ?? 'Unknown'}',
                style: const TextStyle(fontWeight: FontWeight.w600)),
            ]))),
          IconButton(tooltip: selectedStatus == 'approved' ? 'Download / share PDF' : 'PDF available after approval',
            onPressed: selectedStatus == 'approved' ? () => sharePayslip(item) : null,
            icon: const Icon(Icons.picture_as_pdf_outlined, color: Color(0xFF1763BD))),
          if (widget.admin && selectedStatus == 'draft')
            PopupMenuButton<String>(tooltip: 'Payroll actions',
              onSelected: (action) { if (action == 'adjust') { adjust(item); }
                else if (action == 'deductions') { deductionDialog(item); } },
              itemBuilder: (_) => [const PopupMenuItem(value: 'adjust', child: Text('Adjust bonus / overtime')),
                const PopupMenuItem(value: 'deductions', child: Text('Deduction breakdown'))]),
        ]))),
    ],
    if (!widget.admin) ...[
      if (extraError != null) Text(extraError!),
      for (final row in extraPayments) extraPaymentCard(row),
    ],
    const SizedBox(height:12), const SmartHrHelpNote('Review salary, paid days, overtime and deductions before approval. Payment exports do not transfer funds.'),
  ]));
}


class _PayrollTile extends StatelessWidget {
  const _PayrollTile({required this.onPressed, required this.icon, required this.label});
  final VoidCallback? onPressed;
  final Widget icon;
  final Widget label;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 185, height: 60,
    child: Material(
      color: const Color(0xFFF8FAFF),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: const BorderSide(color: Color(0xFFD5E4F8))),
      child: InkWell(onTap: onPressed, borderRadius: BorderRadius.circular(12), child: Padding(
        padding: const EdgeInsets.all(8), child: Row(children: [
          Container(padding: const EdgeInsets.all(8), decoration: BoxDecoration(color: const Color(0xFFE4EFFF), borderRadius: BorderRadius.circular(9)), child: IconTheme(data: IconThemeData(color: onPressed == null ? Colors.grey : const Color(0xFF0964CE), size: 20), child: icon)),
          const SizedBox(width: 8), Expanded(child: DefaultTextStyle(style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: onPressed == null ? Colors.grey : const Color(0xFF102C52)), child: label)),
        ]),
      )),
    ),
  );
}

class _PayrollDialog extends StatelessWidget {
  const _PayrollDialog({required this.title, required this.content, this.actions});
  final Widget title;
  final Widget content;
  final List<Widget>? actions;
  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: Colors.white,
    surfaceTintColor: Colors.transparent,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
    title: Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: const Color(0xFF0B438A), borderRadius: BorderRadius.circular(12)), child: DefaultTextStyle(style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700), child: title)),
    contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
    content: Theme(data: Theme.of(context).copyWith(inputDecorationTheme: Theme.of(context).inputDecorationTheme.copyWith(isDense: true, contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10))), child: content),
    actionsPadding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
    actions: actions,
  );
}
