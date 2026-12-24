import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'employee_code_lookup.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_payslip_pdf.dart';
import 'smarthr_theme.dart';
class PayrollPaymentPage extends StatefulWidget {
 const PayrollPaymentPage({super.key,required this.runId});
 final String runId;
 @override State<PayrollPaymentPage> createState()=>_PayrollPaymentPageState();
}
class _PayrollPaymentPageState extends State<PayrollPaymentPage>{
 final db=Supabase.instance.client;
 List<Map<String,dynamic>> rows=[];
 Set<String> paid={};
 Set<String> selected={};
 String payMonth = '';
 String runStatus = 'approved';
 String search = '';
 bool busy=true;
 String? error;
 @override void initState(){super.initState();load();}
 Future<void> load() async {
  if (!mounted) return;
  setState((){busy=true;error=null;});
  try {
   final items=<Map<String,dynamic>>[];
   for(var offset=0;;offset+=500){
    final batch=await db.from('payroll_items').select(
     'id,employee_id,basic,hra,allowances,deductions,bonus,incentive,arrears,overtime_pay,gross,net,'
     'approved_overtime_minutes,attended_days,expected_work_days,attendance_prorated,'
     'advance_deduction,loan_deduction,pf_deduction,esi_deduction,pt_deduction,tds_deduction,other_deduction'
    ).eq('run_id',widget.runId).order('id').range(offset,offset+499);
    items.addAll(batch);
    if(batch.length<500)break;
   }
   final runRow = await db.from('payroll_runs').select('pay_month,status').eq('id', widget.runId).maybeSingle();
   final resolvedMonth = runRow?['pay_month']?.toString() ?? '';
   final resolvedStatus = runRow?['status']?.toString() ?? 'approved';
   final empIds = items.map((e) => '${e['employee_id'] ?? ''}').where((s) => s.isNotEmpty).toSet().toList();
   final itemIds = items.map((e) => '${e['id'] ?? ''}').where((s) => s.isNotEmpty).toSet().toList();
   final nameMap = <String, String>{};
   final codeMap = <String, dynamic>{};
   final confirmations = <String>{};
   if (empIds.isNotEmpty || itemIds.isNotEmpty) {
    final profileBatches = <Future<List<Map<String, dynamic>>>>[];
    final recordBatches = <Future<List<Map<String, dynamic>>>>[];
    final confBatches = <Future<List<Map<String, dynamic>>>>[];
    for (var i = 0; i < empIds.length; i += 100) {
     final chunk = empIds.skip(i).take(100).toList();
     profileBatches.add(db.from('profiles').select('id,full_name').inFilter('id', chunk).then((v) => List<Map<String, dynamic>>.from(v)));
     recordBatches.add(db.from('employee_records').select('user_id,employee_code').inFilter('user_id', chunk).then((v) => List<Map<String, dynamic>>.from(v)));
    }
    for (var i = 0; i < itemIds.length; i += 100) {
     final chunk = itemIds.skip(i).take(100).toList();
     confBatches.add(db.from('payroll_payment_confirmations').select('item_id').inFilter('item_id', chunk).then((v) => List<Map<String, dynamic>>.from(v)));
    }
    final allResults = await Future.wait([
     Future.wait(profileBatches),
     Future.wait(recordBatches),
     Future.wait(confBatches),
    ]);
    for (final batch in allResults[0]) {
     for (final p in batch) { nameMap['${p['id']}'] = '${p['full_name'] ?? 'Employee'}'; }
    }
    for (final batch in allResults[1]) {
     for (final r in batch) { codeMap['${r['user_id']}'] = r['employee_code']; }
    }
    for (final batch in allResults[2]) {
     for (final c in batch) { confirmations.add('${c['item_id']}'); }
    }
   }
   final enriched = resolvedMonth.isNotEmpty
       ? await attachPayslipBreakupDetails(db, items, resolvedMonth)
       : items;
   for(final item in enriched){
    final empId = '${item['employee_id']}';
    item['name'] = nameMap[empId] ?? 'Employee';
    item['code'] = codeMap[empId];
   }
   if(mounted)setState((){payMonth=resolvedMonth;runStatus=resolvedStatus;rows=enriched;paid=confirmations;selected.removeWhere((id)=>confirmations.contains(id));});
  }catch(e){if(mounted)setState(()=>error=smartHrErrorMessageOr(e,'Payment records are unavailable. Complete setup or try again.'));}finally{if(mounted)setState(()=>busy=false);}
 }

 Future<void> downloadPayslip(Map<String, dynamic> item) async {
  try {
   final code = '${item['code'] ?? ''}'.trim();
   final safeCode = code.isEmpty ? 'ID_not_assigned' : code;
   final bytes = await buildSmartHrPayslipPdfBytes(
    item: item,
    employeeName: '${item['name'] ?? 'Employee'}',
    employeeCode: code.isEmpty ? 'Not assigned' : code,
    payMonth: payMonth,
    statusLabel: runStatus.toUpperCase(),
    paymentConfirmed: paid.contains('${item['id']}'),
   );
   await Printing.sharePdf(
    bytes: bytes,
    filename: 'smarthr_payslip_${safeEmployeeCodeFilename(safeCode)}_$payMonth.pdf',
   );
  } catch (e) {
   if (mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
     SnackBar(content: Text('Payslip download failed: ${smartHrErrorMessage(e)}')),
    );
   }
  }
 }
 Future<void> confirm(Map<String,dynamic> item) async {
  final yes=await showDialog<bool>(context:context,builder:(c)=>_VerifiedPaymentDialog(
   title:const Row(children:[Icon(Icons.account_balance_wallet_outlined,color:Color(0xFF0B438A)),SizedBox(width:10),Expanded(child:Text('Confirm salary payment'))]),
   content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('${item['name']}',style:const TextStyle(fontSize:17,fontWeight:FontWeight.w700)),
    Text('${item['code']??'Employee ID not assigned'}',style:const TextStyle(color:Colors.black54)),
    const SizedBox(height:12),
    Text('INR ${item['net']}',style:const TextStyle(fontSize:22,fontWeight:FontWeight.bold,color:Color(0xFF0B438A))),
    const SizedBox(height:12),
    const Text('Confirm only after the bank transfer is completed. SmartHr records payment; it does not transfer money.'),
   ]),
   confirmLabel:'Mark as paid',
   confirmIcon:Icons.check_circle_outline,
  ));
  if(yes!=true||!mounted)return;
  setState(()=>busy=true);
  try{await db.rpc('confirm_payroll_payment',params:{'p_item_id':item['id']});if(mounted)await load();}catch(e){if(mounted){setState(()=>busy=false);ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(smartHrErrorMessageOr(e,'Unable to confirm payment. Please try again.'))));}}
 }
 Future<void> confirmSelected() async {
  final target=rows.where((r)=>selected.contains('${r['id']}') && !paid.contains('${r['id']}')).toList();
  if(target.isEmpty)return;
  final total=target.fold<double>(0,(sum,r)=>sum+(double.tryParse('${r['net']}')??0));
  final yes=await showDialog<bool>(context:context,builder:(c)=>_VerifiedPaymentDialog(
   title:const Row(children:[Icon(Icons.groups_outlined,color:Color(0xFF0B438A)),SizedBox(width:10),Expanded(child:Text('Confirm bulk payments'))]),
   content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('${target.length} employees',style:const TextStyle(fontSize:17,fontWeight:FontWeight.w700)),
    const SizedBox(height:8),
    Text('Total: INR ${total.toStringAsFixed(2)}',style:const TextStyle(fontSize:20,fontWeight:FontWeight.bold,color:Color(0xFF0B438A))),
    const SizedBox(height:12),
    const Text('Only selected unpaid records will be confirmed. Ensure all bank transfers are complete. SmartHr does not transfer money.'),
   ]),
   confirmLabel:'Mark selected as paid',
   confirmIcon:Icons.done_all,
  ));
  if(yes!=true||!mounted)return;
  setState(()=>busy=true);
  var succeeded=0;
  try {
   for(final item in target){
    try{await db.rpc('confirm_payroll_payment',params:{'p_item_id':item['id']});succeeded++;}
    catch(_){/* Keep processing the remaining employees; never mark failed items paid. */}
   }
   if (!mounted) return;
   await load();
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$succeeded of ${target.length} payment confirmations saved.')));
  }catch(e){if(mounted)setState(()=>error=smartHrErrorMessageOr(e,'Unable to refresh payment confirmations.'));}
  finally{if(mounted)setState(()=>busy=false);}
 }
 @override Widget build(BuildContext context){
  final visible=rows.where((r)=>'${r['name']} ${r['code']??''}'.toLowerCase().contains(search.toLowerCase())).toList();
  final eligible=visible.where((r)=>!paid.contains('${r['id']}')&&(double.tryParse('${r['net']}')??0)>0).toList();
  final allSelected=eligible.isNotEmpty&&eligible.every((r)=>selected.contains('${r['id']}'));
  return Scaffold(appBar:AppBar(title:const Text('Salary Payment Management'),actions:[IconButton(onPressed:busy?null:load,icon:const Icon(Icons.refresh))]),body:ListView(padding:const EdgeInsets.all(18),children:[
   SmartHrSectionHeader(
    title:'Salary Payments • ${paid.length} confirmed',
    subtitle:'Record completed bank payments. No money is transferred by SmartHr.',
    icon:Icons.payments_outlined,
   ),
   const SizedBox(height:8),
   TextField(decoration:const InputDecoration(prefixIcon:Icon(Icons.search),labelText:'Search employee name or ID',border:OutlineInputBorder()),onChanged:(v)=>setState(()=>search=v)),
   const SizedBox(height:8),
   Wrap(spacing:12,runSpacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:[
    Row(mainAxisSize:MainAxisSize.min,children:[Checkbox(value:allSelected,onChanged:busy||eligible.isEmpty?null:(v)=>setState((){for(final r in eligible){if(v==true){selected.add('${r['id']}');}else{selected.remove('${r['id']}');}}})),const Text('Select all matching unpaid')]),
    Text('${selected.length} selected'),
    FilledButton.icon(onPressed:busy||selected.isEmpty?null:confirmSelected,icon:const Icon(Icons.check_circle_outline),label:const Text('Mark selected as paid')),
   ]),
   if(busy)const LinearProgressIndicator(),if(error!=null)Text(error!,style:const TextStyle(color:Colors.red)),
   for(final r in visible)Card(child:Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Checkbox(
              value: paid.contains('${r['id']}') ? true : selected.contains('${r['id']}'),
              onChanged: busy || paid.contains('${r['id']}') || (double.tryParse('${r['net']}') ?? 0) <= 0
                  ? null
                  : (v) => setState(() {
                        if (v == true) {
                          selected.add('${r['id']}');
                        } else {
                          selected.remove('${r['id']}');
                        }
                      }),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${r['name']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                  const SizedBox(height: 2),
                  Text('${r['code'] ?? 'ID not assigned'} • INR ${r['net']}', style: const TextStyle(fontSize: 12.5, color: Color(0xFF60758F))),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            OutlinedButton.icon(
              onPressed: busy ? null : () => downloadPayslip(r),
              icon: const Icon(Icons.picture_as_pdf_outlined, size: 18, color: Color(0xFF0B438A)),
              label: const Text('PDF'),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: paid.contains('${r['id']}')
                  ? Container(
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFDCFCE7),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: const Color(0xFFBBF7D0)),
                      ),
                      child: const Text('Paid', style: TextStyle(color: Color(0xFF15803D), fontWeight: FontWeight.w700, fontSize: 12.5)),
                    )
                  : OutlinedButton(
                      onPressed: busy || (double.tryParse('${r['net']}') ?? 0) <= 0 ? null : () => confirm(r),
                      child: const Text('Confirm paid'),
                    ),
            ),
          ],
        ),
      ],
    ),
   )),
  ]));
 }
}


/// Requires a deliberate acknowledgement before a payment can be recorded.
/// This is a UI safeguard; the existing Supabase RPC remains authoritative.
class _VerifiedPaymentDialog extends StatefulWidget {
 const _VerifiedPaymentDialog({required this.title, required this.content,
  required this.confirmLabel, required this.confirmIcon});
 final Widget title;
 final Widget content;
 final String confirmLabel;
 final IconData confirmIcon;
 @override State<_VerifiedPaymentDialog> createState()=>_VerifiedPaymentDialogState();
}
class _VerifiedPaymentDialogState extends State<_VerifiedPaymentDialog> {
 bool verified=false;
 @override Widget build(BuildContext context)=>AlertDialog(
  title:widget.title,
  content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,
   crossAxisAlignment:CrossAxisAlignment.start,children:[
    widget.content,
    const SizedBox(height:12),
    CheckboxListTile(
     contentPadding:EdgeInsets.zero,
     controlAffinity:ListTileControlAffinity.leading,
     value:verified,
     onChanged:(value)=>setState(()=>verified=value??false),
     title:const Text('I verified the bank transfer is complete',
      style:TextStyle(fontSize:13,fontWeight:FontWeight.w600)),
    ),
   ])),
  actions:[
   TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('Cancel')),
   FilledButton.icon(
    onPressed:verified?()=>Navigator.pop(context,true):null,
    icon:Icon(widget.confirmIcon),label:Text(widget.confirmLabel)),
  ],
 );
}
