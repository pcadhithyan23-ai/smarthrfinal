import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'employee_code_lookup.dart';
import 'smarthr_dialog_utils.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_payslip_pdf.dart';
import 'smarthr_theme.dart';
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
        final items = <Map<String, dynamic>>[];
        const pageSize = 500;
        for (var offset = 0; ; offset += pageSize) {
          final batch = await db
              .from('payroll_items')
              .select('*')
              .eq('run_id', runId)
              .order('id')
              .range(offset, offset + pageSize - 1);
          if (!mounted) return;
          items.addAll(List<Map<String, dynamic>>.from(batch));
          if (batch.length < pageSize) break;
        }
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
      } catch (e) {if(mounted) setState(()=>message=smartHrErrorMessageOr(e,'Salary details are unavailable. Please try again.'));}
    }
    finally {if(mounted) setState(()=>busy=false);}
  }
  @override void initState(){super.initState();load();}
  bool eligible(Map<String,dynamic> r)=>configured && r['eligible']==true && ['pending','failed'].contains(r['status']);
  Future<void> send(List<Map<String,dynamic>> targets) async {
    final yes=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(
      title:const SmartHrDialogHeader(icon:Icons.mark_email_read_outlined,title:'Confirm Salary Payment',subtitle:'Send payslip emails after bank credit'),
      content:SmartHrDialogWidth(maxWidth:430,child:Column(mainAxisSize:MainAxisSize.min,children:[
        SmartHrDialogInfoCard(rows:[
          ('Payroll Month',monthLabel),
          ('Selected Staff','${targets.length} employees'),
        ]),
        const SizedBox(height:12),
        const SmartHrDialogNotice(text:'Confirm only after salary has actually been credited. Each selected employee receives their own payslip email. This does not transfer money.'),
      ])),
      actions:[OutlinedButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton.icon(icon:const Icon(Icons.send_outlined,size:18),onPressed:()=>Navigator.pop(c,true),label:const Text('Confirm paid & send'))]));
    if(yes!=true||!mounted||!configured)return;
    setState((){busy=true;message=null;});
    for(final row in targets){
      if(!mounted)break;
      try {
        final r=await db.functions.invoke('salary-email',body:{'run_id':runId,'item_id':row['id'],'confirmed_paid':true});
        final data=r.data as Map;
        if(mounted)setState(()=>row['status']=data['status']??'failed');
      }catch(e){if(mounted)setState((){row['status']='failed';message=smartHrErrorMessageOr(e,'Unable to send salary email.');});}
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
    } catch(e){if(mounted)setState(()=>message=smartHrErrorMessageOr(e,'Unable to load payroll months. Please try again.'));}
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
  Widget metric(String title,String value,IconData icon,Color color)=>Builder(builder:(ctx)=>Container(decoration:BoxDecoration(color:SmartHrTheme.surface(ctx),borderRadius:BorderRadius.circular(18),border:Border.all(color:SmartHrTheme.border(ctx)),boxShadow:[BoxShadow(color:color.withValues(alpha:SmartHrTheme.isDark(ctx)?0.14:0.07),blurRadius:14,offset:const Offset(0,4))]),child:ClipRRect(borderRadius:BorderRadius.circular(18),child:Container(padding:const EdgeInsets.fromLTRB(14,13,14,13),decoration:BoxDecoration(border:Border(left:BorderSide(color:color,width:4))),child:Row(children:[Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(value,style:TextStyle(fontSize:22,fontWeight:FontWeight.w800,color:SmartHrTheme.inkColor(ctx))),const SizedBox(height:4),Text(title,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:12,fontWeight:FontWeight.w600,color:SmartHrTheme.mutedInk(ctx)))])),const SizedBox(width:6),Container(padding:const EdgeInsets.all(9),decoration:BoxDecoration(color:color.withValues(alpha:SmartHrTheme.isDark(ctx)?0.20:0.11),borderRadius:BorderRadius.circular(12)),child:Icon(icon,color:color,size:20))])))));
  String count(String status)=>configured?rows.where((r)=>r['status']==status).length.toString():'—';
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Salary Email Distribution')),body:ListView(padding:const EdgeInsets.all(18),children:[
    SmartHrSectionHeader(title:'Salary Distribution • $monthLabel',subtitle:'Send verified payslip emails and download PDFs',icon:Icons.mark_email_read_outlined),
    const SizedBox(height:8),
    Align(alignment:Alignment.centerLeft,child:OutlinedButton.icon(onPressed:busy?null:chooseMonth,icon:const Icon(Icons.calendar_month),label:Text('Select month • $monthLabel'))),
    const SizedBox(height:8),
    if(!configured) Card(child:ListTile(leading:const Icon(Icons.mail_outline,color:Color(0xFF0866D9)),title:const Text('Email Setup Required'),subtitle:const Text('Company email is not connected or the email service is unavailable. Salary details can still be reviewed.'),trailing:TextButton(onPressed:()=>showDialog<void>(context:context,builder:(c)=>AlertDialog(title:const SmartHrDialogHeader(icon:Icons.mail_outline,title:'Company Email Settings'),content:const SmartHrDialogWidth(maxWidth:420,child:SmartHrDialogNotice(text:'Your administrator must configure a verified company sender and the secure email service before sending salary emails.')),actions:[FilledButton(onPressed:()=>Navigator.pop(c),child:const Text('Close'))])),child:const Text('Setup info')))),
    SmartHrResponsiveGrid(
      mobileColumns: 2,
      tabletColumns: 2,
      desktopColumns: 4,
      spacing: 10,
      runSpacing: 10,
      children: [
        metric('Employees', loaded ? rows.length.toString() : '—', Icons.groups, Colors.blue),
        metric('Sent', count('sent'), Icons.check_circle, Colors.green),
        metric('Pending', count('pending'), Icons.schedule, Colors.orange),
        metric('Failed', count('failed'), Icons.error_outline, Colors.red),
      ],
    ),
    const SizedBox(height:14),
    SmartHrResponsiveGrid(
      mobileColumns: 1,
      tabletColumns: 2,
      desktopColumns: 2,
      spacing: 10,
      runSpacing: 8,
      children: [
        FilledButton.icon(onPressed:busy||!rows.any(eligible)?null:()=>send(rows.where(eligible).toList()),icon:const Icon(Icons.send),label:const Text('Send all paid / pending emails')),
        OutlinedButton.icon(onPressed:busy?null:load,icon:const Icon(Icons.refresh),label:const Text('Refresh')),
      ],
    ),
    if(busy)const Padding(padding:EdgeInsets.only(top:8),child:LinearProgressIndicator()),if(message!=null)Padding(padding:const EdgeInsets.only(top:8),child:Text(message!,style:const TextStyle(color:Colors.red))),
    const SizedBox(height:12),const SmartHrSectionTitle(title:'Employee Salary Details',icon:Icons.receipt_long_outlined),
    if(loaded&&rows.isEmpty)const SmartHrEmptyCard(icon:Icons.receipt_outlined,title:'No salary records for this month',subtitle:'Select an approved payroll run month above.'),
    for(final r in rows) Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text('${r['name']}',style:const TextStyle(fontSize:16,fontWeight:FontWeight.w800,color:SmartHrTheme.ink)),
      const SizedBox(height:2),
      Text('${r['employee_code']??'Not assigned'} • ${r['email']??'Email unavailable'}',style:const TextStyle(fontSize:12.5,color:Color(0xFF64748B))),
      const SizedBox(height:8),
      Wrap(spacing:6,runSpacing:6,children:[
        SmartHrStatusPill(r['paid']==true?'Paid':'Unpaid',color:r['paid']==true?const Color(0xFF16A34A):const Color(0xFFD97706)),
        SmartHrStatusPill('Email: ${r['status'] ?? 'pending'}'),
      ]),
      const SizedBox(height:12),
      Container(
        width:double.infinity,
        padding:const EdgeInsets.symmetric(horizontal:14,vertical:10),
        decoration:BoxDecoration(color:const Color(0xFFF6F9FF),borderRadius:BorderRadius.circular(12),border:Border.all(color:const Color(0xFFDCE7F5))),
        child:SmartHrResponsiveGrid(
          mobileColumns: 2,
          tabletColumns: 3,
          desktopColumns: 3,
          spacing: 10,
          runSpacing: 8,
          children: [
            Text('Gross: ${money(r['gross'])}',style:const TextStyle(fontWeight:FontWeight.w600)),
            Text('Deductions: ${money(r['deductions'])}',style:const TextStyle(fontWeight:FontWeight.w600)),
            Text('Net: ${money(r['net'])}',style:const TextStyle(fontWeight:FontWeight.w800,color:SmartHrTheme.primary)),
          ],
        ),
      ),
      const SizedBox(height:12),
      SmartHrResponsiveGrid(
        mobileColumns: 2,
        tabletColumns: 3,
        desktopColumns: 3,
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(onPressed:busy?null:()=>previewPayslip(r),icon:const Icon(Icons.visibility_outlined,size:18),label:const Text('View payslip')),
          OutlinedButton.icon(onPressed:busy?null:()=>downloadPayslip(r),icon:const Icon(Icons.picture_as_pdf_outlined,size:18),label:const Text('Download PDF')),
          FilledButton.icon(onPressed:busy||!eligible(r)?null:()=>send([r]),icon:const Icon(Icons.send_outlined,size:18),label:Text(r['status']=='failed'?'Resend':'Send email')),
        ],
      ),
    ]))),
    ExpansionTile(title:const Text('More information'),children:[const Padding(padding:EdgeInsets.all(12),child:Text('Record completed bank payments in Salary Payment Management before sending. Sending status may require manual reconciliation; do not resend uncertain deliveries. Sent means accepted by the email service, not confirmed inbox delivery. Select another month from Payroll.'))]),
  ]));
}
