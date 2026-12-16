import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'employee_code_lookup.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_payslip_pdf.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SalaryEmailPage extends StatefulWidget {
  const SalaryEmailPage({super.key, required this.runId, required this.month});
  final String runId, month;
  @override
  State<SalaryEmailPage> createState() => _SalaryEmailPageState();
}
class _SalaryEmailPageState extends State<SalaryEmailPage> {
  final db = Supabase.instance.client;
  List<Map<String,dynamic>> rows = [];
  String get monthLabel {
    final d=DateTime.tryParse(month);
    return d==null?month:'${const ['January','February','March','April','May','June','July','August','September','October','November','December'][d.month-1]} ${d.year}';
  }
  late String runId=widget.runId;
  late String month=widget.month;
  String money(dynamic v)=>v==null?'—':'INR ${(double.tryParse('$v')??0).toStringAsFixed(2)}';
  bool busy = false;
  bool configured = false;
  bool loaded = false;
  String? message;
  Future<void> load() async {
    setState(() {busy=true; message=null; rows=[]; loaded=false; configured=false;});
    try {
      final r=await db.functions.invoke('salary-email',body:{'mode':'list','run_id':runId});
      final data=r.data as Map;
      final rawItems = List<Map<String,dynamic>>.from(data['items'] as List);
      final enriched = await attachPayslipBreakupDetails(db, rawItems, month);
      if(mounted) setState(() { rows=enriched; configured=data['configured']==true; loaded=true; });
    } catch (_) {
      try {
        final items = await db.from('payroll_items').select('*').eq('run_id', runId).order('id').limit(10000);
        final empIds = items.map((e) => '${e['employee_id'] ?? ''}').where((s) => s.isNotEmpty).toSet().toList();
        final names = <String, String>{};
        final codes = <String, dynamic>{};
        if (empIds.isNotEmpty) {
          final pBatches = <Future<List<Map<String, dynamic>>>>[];
          final rBatches = <Future<List<Map<String, dynamic>>>>[];
          for (var i = 0; i < empIds.length; i += 100) {
            final chunk = empIds.skip(i).take(100).toList();
            pBatches.add(db.from('profiles').select('id,full_name').inFilter('id', chunk).then((v) => List<Map<String, dynamic>>.from(v)));
            rBatches.add(db.from('employee_records').select('user_id,employee_code').inFilter('user_id', chunk).then((v) => List<Map<String, dynamic>>.from(v)));
          }
          final res = await Future.wait([Future.wait(pBatches), Future.wait(rBatches)]);
          for (final b in res[0]) { for (final p in b) { names['${p['id']}'] = '${p['full_name'] ?? 'Employee'}'; } }
          for (final b in res[1]) { for (final r in b) { codes['${r['user_id']}'] = r['employee_code']; } }
        }
        final preview = <Map<String, dynamic>>[
          for (final item in items) {
            ...item,
            'name': names['${item['employee_id']}'] ?? 'Employee',
            'employee_code': codes['${item['employee_id']}'],
            'status': 'unknown',
            'eligible': false,
          }
        ];
        final enrichedPreview = await attachPayslipBreakupDetails(db, preview, month);
        if(mounted) setState(() {rows=enrichedPreview;configured=false;loaded=true;});
      } catch (_) {if(mounted) setState(()=>message='Salary details are unavailable. Please try again.');}
    }
    finally {if(mounted) setState(()=>busy=false);}
  }
  @override void initState(){super.initState();load();}
  bool eligible(Map<String,dynamic> r)=>configured && r['eligible']==true && ['pending','failed'].contains(r['status']);
  Future<void> send(List<Map<String,dynamic>> targets) async {
    final yes=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(
      shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(18)),
      title:const Row(children:[Icon(Icons.mark_email_read_outlined,color:Color(0xFF175CD3)),SizedBox(width:10),Expanded(child:Text('Confirm salary payment'))]),
      content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text('Payroll month: $monthLabel',style:const TextStyle(fontWeight:FontWeight.w600)),
        const SizedBox(height:8),
        Text('Selected employees: ${targets.length}'),
        const SizedBox(height:14),
        const Text('Confirm only after salary has actually been credited. Each selected employee will receive their own payslip email.'),
        const SizedBox(height:8),
        Text('This action does not transfer money.',style:TextStyle(fontSize:12,color:Theme.of(c).colorScheme.onSurfaceVariant)),
      ]),
      actions:[OutlinedButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton.icon(icon:const Icon(Icons.send_outlined,size:18),onPressed:()=>Navigator.pop(c,true),label:const Text('Confirm paid & send'))]));
    if(yes!=true||!mounted||!configured)return;
    setState((){busy=true;message=null;});
    for(final row in targets){
      if(!mounted)break;
      try {
        final r=await db.functions.invoke('salary-email',body:{'run_id':runId,'item_id':row['id'],'confirmed_paid':true});
        final data=r.data as Map;
        if(mounted)setState(()=>row['status']=data['status']??'failed');
      }catch(_){if(mounted)setState(()=>row['status']='failed');}
    }
    if(mounted){setState(()=>busy=false);await load();}
  }
  Future<void> chooseMonth() async {
    try {
      final runs=await db.from('payroll_runs').select('id,pay_month').eq('status','approved').order('pay_month',ascending:false);
      if(!mounted)return;
      final selected=await showDialog<Map<String,dynamic>>(context:context,builder:(c)=>SimpleDialog(title:const Row(children:[Icon(Icons.calendar_month_outlined,color:Color(0xFF175CD3)),SizedBox(width:10),Expanded(child:Text('Select approved payroll month'))]),children:[
        for(final r in runs) SimpleDialogOption(onPressed:()=>Navigator.pop(c,r),child:Text('${r['pay_month']}')),
        if(runs.isEmpty) const Padding(padding:EdgeInsets.all(16),child:Text('No approved payroll available.')),
      ]));
      if(selected==null||!mounted)return;
      setState((){runId='${selected['id']}';month='${selected['pay_month']}';});
      await load();
    } catch(_){if(mounted)setState(()=>message='Unable to load payroll months. Please try again.');}
  }
  Future<void> previewPayslip(Map<String,dynamic> r) async {
    try {
      final code = '${r['employee_code'] ?? ''}'.trim();
      final bytes = await buildSmartHrPayslipPdfBytes(
        item: r,
        employeeName: '${r['name'] ?? 'Employee'}',
        employeeCode: code.isEmpty ? 'Not assigned' : code,
        payMonth: month,
        paymentConfirmed: r['paid'] == true,
      );
      if(!mounted)return;
      await Navigator.push(context,MaterialPageRoute(builder:(_)=>Scaffold(appBar:AppBar(title:const Text('Payslip Preview')),body:PdfPreview(build:(_)=>bytes,canChangePageFormat:false,canChangeOrientation:false))));
    } catch(e){if(mounted)setState(()=>message='Unable to open payslip: ${smartHrErrorMessage(e)}');}
  }
  Future<void> downloadPayslip(Map<String,dynamic> r) async {
    try {
      final code = '${r['employee_code'] ?? ''}'.trim();
      final bytes = await buildSmartHrPayslipPdfBytes(
        item: r,
        employeeName: '${r['name'] ?? 'Employee'}',
        employeeCode: code.isEmpty ? 'Not assigned' : code,
        payMonth: month,
        paymentConfirmed: r['paid'] == true,
      );
      await Printing.sharePdf(
        bytes: bytes,
        filename: 'smarthr_payslip_${safeEmployeeCodeFilename(code.isEmpty ? 'EMP' : code)}_$month.pdf',
      );
    } catch(e){if(mounted)setState(()=>message='Unable to download payslip: ${smartHrErrorMessage(e)}');}
  }
  Widget metric(String title,String value,IconData icon,Color color)=>SizedBox(width:165,child:Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Icon(icon,color:color),const SizedBox(height:8),Text(title),Text(value,style:TextStyle(fontSize:24,fontWeight:FontWeight.bold,color:color))]))));
  String count(String status)=>configured?rows.where((r)=>r['status']==status).length.toString():'—';
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Salary Email Distribution')),body:ListView(padding:const EdgeInsets.all(18),children:[
    Card(color:const Color(0xFF0B438A),child:Padding(padding:const EdgeInsets.all(22),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('Salary Distribution',style:TextStyle(color:Colors.white,fontSize:24,fontWeight:FontWeight.bold)),const SizedBox(height:8),Text('Salary month: $monthLabel',style:const TextStyle(color:Colors.white)),const SizedBox(height:6),const Text('Individual salary details and payslips',style:TextStyle(color:Color(0xFFDCEAFF)))]))),
    const SizedBox(height:12),
    OutlinedButton.icon(onPressed:busy?null:chooseMonth,icon:const Icon(Icons.calendar_month),label:Text('Select month • $monthLabel')),
    if(!configured) Card(child:ListTile(leading:const Icon(Icons.mail_outline,color:Color(0xFF0866D9)),title:const Text('Email Setup Required'),subtitle:const Text('Company email is not connected or the email service is unavailable. Salary details can still be reviewed.'),trailing:TextButton(onPressed:()=>showDialog<void>(context:context,builder:(c)=>AlertDialog(title:const Text('Company Email Settings'),content:const Text('Your administrator must configure a verified company sender and the secure email service before sending salary emails.'),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Close'))])),child:const Text('Setup info')))),
    Wrap(spacing:10,runSpacing:10,children:[metric('Employees',loaded?rows.length.toString():'—',Icons.groups,Colors.blue),metric('Sent',count('sent'),Icons.check_circle,Colors.green),metric('Pending',count('pending'),Icons.schedule,Colors.orange),metric('Failed',count('failed'),Icons.error_outline,Colors.red)]),
    const SizedBox(height:12),
    Wrap(spacing:8,runSpacing:8,children:[FilledButton.icon(onPressed:busy||!rows.any(eligible)?null:()=>send(rows.where(eligible).toList()),icon:const Icon(Icons.send),label:const Text('Send all paid / pending emails')),OutlinedButton.icon(onPressed:busy?null:load,icon:const Icon(Icons.refresh),label:const Text('Refresh'))]),
    if(busy)const LinearProgressIndicator(),if(message!=null)Text(message!),
    const SizedBox(height:12),const Text('Employee salary details',style:TextStyle(fontSize:18,fontWeight:FontWeight.bold)),
    if(loaded&&rows.isEmpty)const Padding(padding:EdgeInsets.all(16),child:Text('No salary records for this month.')),
    for(final r in rows) Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text('${r['name']}',style:const TextStyle(fontSize:17,fontWeight:FontWeight.bold)),
      Text('Employee ID: ${r['employee_code']??'Not assigned'}'),
      Text('Email: ${r['email']??'Not verified / unavailable'}'),
      Text('Payment: ${r['paid']==true?'Confirmed':'Not confirmed'} • Email: ${r['status']}'),
      const SizedBox(height:12),
      Wrap(spacing:24,runSpacing:8,children:[Text('Gross: ${money(r['gross'])}'),Text('Deductions: ${money(r['deductions'])}'),Text('Net: ${money(r['net'])}',style:const TextStyle(fontWeight:FontWeight.bold))]),
      const SizedBox(height:10),
      Wrap(spacing:8,runSpacing:8,children:[
        OutlinedButton.icon(onPressed:busy?null:()=>previewPayslip(r),icon:const Icon(Icons.visibility_outlined),label:const Text('View payslip')),
        OutlinedButton.icon(onPressed:busy?null:()=>downloadPayslip(r),icon:const Icon(Icons.picture_as_pdf_outlined),label:const Text('Download PDF')),
        TextButton(onPressed:busy||!eligible(r)?null:()=>send([r]),child:Text(r['status']=='failed'?'Resend':'Send')),
      ]),
    ]))),
    ExpansionTile(title:const Text('More information'),children:[const Padding(padding:EdgeInsets.all(12),child:Text('Record completed bank payments in Salary Payment Management before sending. Sending status may require manual reconciliation; do not resend uncertain deliveries. Sent means accepted by the email service, not confirmed inbox delivery. Select another month from Payroll.'))]),
  ]));
}
