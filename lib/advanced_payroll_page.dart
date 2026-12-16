import 'smarthr_dialog_utils.dart';
import 'corporate_module_ui.dart';
import 'phase19_theme.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'extra_payment_pdf.dart';
import 'smarthr_error_messages.dart';

class AdvancedPayrollPage extends StatefulWidget {
  const AdvancedPayrollPage({super.key, required this.admin, required this.kind, this.embedded = false});
  final bool embedded;
  final bool admin;
  final String kind;
  @override State<AdvancedPayrollPage> createState()=>_AdvancedPayrollPageState();
}
class _AdvancedPayrollPageState extends State<AdvancedPayrollPage> {
  final db=Supabase.instance.client;
  List<Map<String,dynamic>> rows=[], people=[];
  String search='';
  bool busy=false;
  String? error;
  final Set<String> selected = <String>{};
  final Map<String,String> branchLabels = {};
  final Map<String,String> departmentLabels = {};
  @override void initState(){super.initState();load();}
  Future<void> load() async {if(!mounted)return;setState(()=>busy=true);try {
    final q=db.from('payroll_extra_payments').select();
    final dataFuture=(widget.kind=='Payment History'?q:q.eq('kind',widget.kind)).order('created_at',ascending:false);
    final peopleFuture=widget.admin
        ? db.from('profiles').select('id,full_name').eq('status','active').order('full_name')
            .then((v)=>List<Map<String,dynamic>>.from(v))
        : Future.value(<Map<String,dynamic>>[]);
    final branchesFuture=db.from('branches').select('id,name').then((v)=>List<Map<String,dynamic>>.from(v)).catchError((_)=><Map<String,dynamic>>[]);
    final deptsFuture=db.from('departments').select('id,name').then((v)=>List<Map<String,dynamic>>.from(v)).catchError((_)=><Map<String,dynamic>>[]);
    final settled=await Future.wait<dynamic>([dataFuture, peopleFuture, branchesFuture, deptsFuture]);
    final data=settled[0] as List;
    final p=settled[1] as List<Map<String,dynamic>>;
    final bs=settled[2] as List<Map<String,dynamic>>;
    final ds=settled[3] as List<Map<String,dynamic>>;
    if (p.isNotEmpty) {
      final codes = <String,String>{};
      for (var i=0; i<p.length; i+=100) {
        final ids=p.skip(i).take(100).map((e)=>e['id'].toString()).toList();
        try {
          final records=await db.from('employee_records')
              .select('user_id,employee_code,branch_id,department_id').inFilter('user_id',ids);
          for (final record in records) {
            final uid=record['user_id'].toString();
            codes[uid]=record['employee_code']?.toString()??'';
            final person=p.firstWhere((x)=>x['id'].toString()==uid,orElse:()=>{});
            if(person.isNotEmpty){person['branch_id']=record['branch_id'];person['department_id']=record['department_id'];}
          }
        } catch (_) {
          final records=await db.from('employee_records')
              .select('user_id,employee_code').inFilter('user_id',ids);
          for (final record in records) {
            codes[record['user_id'].toString()]=record['employee_code']?.toString()??'';
          }
        }
      }
      for (final person in p) {
        person['employee_code']=codes[person['id'].toString()]??'';
      }
    }
    final nextBranches=<String,String>{};
    for(final b in bs) { nextBranches[b['id'].toString()]=b['name'].toString(); }
    final nextDepts=<String,String>{};
    for(final d in ds) { nextDepts[d['id'].toString()]=d['name'].toString(); }
    if(mounted)setState((){branchLabels..clear()..addAll(nextBranches);departmentLabels..clear()..addAll(nextDepts);rows=List<Map<String,dynamic>>.from(data);people=List<Map<String,dynamic>>.from(p);selected.removeWhere((id)=>!rows.any((r)=>r['id'].toString()==id));error=null;});
  }catch(e){if(mounted)setState(()=>error='Unable to load payments. Check payroll setup.');}finally{if(mounted)setState(()=>busy=false);}}
  String name(dynamic id)=>people.where((p)=>p['id']==id).firstOrNull?['full_name']?.toString()??'Employee';
  Future<void> run(Future<void> Function() f) async {if(!mounted||busy)return;setState(()=>busy=true);try{await f();if(mounted)await load();}catch(e){if(mounted)setState(()=>error=smartHrErrorMessage(e));}finally{if(mounted)setState(()=>busy=false);}}
  Future<void> create() async {if(people.isEmpty)return;String? employee; String employeeQuery='',mode='Separate'; final amount=TextEditingController(),reason=TextEditingController();DateTime period=DateTime.now();
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(title:Text('New ${widget.kind}'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[TextField(autofocus:true,decoration:const InputDecoration(labelText:'Search employee name or ID',prefixIcon:Icon(Icons.search)),onChanged:(v)=>refresh((){employeeQuery=v.trim().toLowerCase();employee=null;})),if(employeeQuery.isNotEmpty)...[const SizedBox(height:8),SizedBox(height:180,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[for(final p in people.where((p)=>('${p['full_name']??''} ${p['employee_code']??''}').toLowerCase().contains(employeeQuery)).take(20))ListTile(dense:true,title:Text('${p['full_name']??'Employee'}'),subtitle:Text('${p['employee_code']??''}'),trailing:employee==p['id'].toString()?const Icon(Icons.check_circle,color:Colors.green):null,onTap:()=>refresh(()=>employee=p['id'].toString()))]))),if(employee!=null)const Text('Employee confirmed',style:TextStyle(color:Colors.green))],TextField(controller:amount,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Amount (INR)')),TextField(controller:reason,decoration:const InputDecoration(labelText:'Reason / type')),DropdownButtonFormField<String>(initialValue:mode,items:const ['Separate','With salary'].map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),onChanged:(v){if(v!=null)refresh(()=>mode=v);}),TextButton(onPressed:()async{final d=await showDatePicker(context:ctx,initialDate:period,firstDate:DateTime(2020),lastDate:DateTime(2100));if(d!=null&&ctx.mounted)refresh(()=>period=d);},child:Text('Period: ${period.year}-${period.month}'))])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Save'))])));
    final a=double.tryParse(amount.text);final r=reason.text.trim();smarthrDisposeLater([amount,reason]);if(ok!=true||employee==null||a==null||!a.isFinite||a<=0||r.isEmpty)return;
    await run(()async{await db.rpc('extra_create',params:{'p_employee':employee!,'p_kind':widget.kind,'p_amount':a,'p_period':DateTime(period.year,period.month).toIso8601String().substring(0,10),'p_reason':r,'p_mode':mode});});}
  Future<void> bulkCreate() async {
    if(people.isEmpty)return;
    final amounts=<String,TextEditingController>{};
    final reasons=<String,TextEditingController>{};
    final chosen=<String>{};
    final commonAmount=TextEditingController();
    String query='', branch='All', department='All', mode='Separate';
    DateTime period=DateTime(DateTime.now().year,DateTime.now().month);
    for(final person in people){
      final id=person['id'].toString();
      amounts[id]=TextEditingController();
      reasons[id]=TextEditingController(text:widget.kind);
    }
    bool saving=false;
    bool anySaved=false;
    Future<void> saveOne(String id, StateSetter refresh, BuildContext dialogCtx) async {
      if (saving) return;
      final amount=double.tryParse(amounts[id]!.text.trim());
      final reason=reasons[id]!.text.trim();
      if(amount==null||!amount.isFinite||amount<=0||reason.isEmpty) {
        if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Enter a valid amount and remarks for this employee.')));
        return;
      }
      refresh(() => saving = true);
      try {
        await db.rpc('extra_create',params:{'p_employee':id,'p_kind':widget.kind,'p_amount':amount,'p_period':DateTime(period.year,period.month).toIso8601String().substring(0,10),'p_reason':reason,'p_mode':mode});
        anySaved = true;
        if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('${name(id)} saved successfully.')));
      } catch(e) {
        if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(smartHrErrorMessage(e))));
      } finally {
        if (dialogCtx.mounted) refresh(() => saving = false);
      }
    }
    try {
      final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
        title:Text('Bulk ${widget.kind} Update'),
        content:SizedBox(
          width:(MediaQuery.of(ctx).size.width-64).clamp(260.0,720.0).toDouble(),
          height:(MediaQuery.of(ctx).size.height*0.72).clamp(300.0,560.0).toDouble(),
          child:Column(mainAxisSize:MainAxisSize.min,children:[
          TextField(decoration:const InputDecoration(labelText:'Search employee name or ID',prefixIcon:Icon(Icons.search)),onChanged:(v)=>refresh(()=>query=v.trim().toLowerCase())),
          const SizedBox(height:8),
          Wrap(spacing:8,runSpacing:8,children:[
            SizedBox(width:190,child:DropdownButtonFormField<String>(initialValue:branch=='All'||branchLabels.containsKey(branch)?branch:'All',decoration:const InputDecoration(labelText:'Branch',isDense:true),items:[const DropdownMenuItem(value:'All',child:Text('All branches')), ...branchLabels.entries.map((e)=>DropdownMenuItem(value:e.key,child:Text(e.value,overflow:TextOverflow.ellipsis)))],onChanged:(v)=>refresh(()=>branch=v??'All'))),
            SizedBox(width:190,child:DropdownButtonFormField<String>(initialValue:department=='All'||departmentLabels.containsKey(department)?department:'All',decoration:const InputDecoration(labelText:'Department',isDense:true),items:[const DropdownMenuItem(value:'All',child:Text('All departments')), ...departmentLabels.entries.map((e)=>DropdownMenuItem(value:e.key,child:Text(e.value,overflow:TextOverflow.ellipsis)))],onChanged:(v)=>refresh(()=>department=v??'All'))),
            SizedBox(width:150,child:DropdownButtonFormField<String>(initialValue:mode,decoration:const InputDecoration(labelText:'Payment mode',isDense:true),items:const [DropdownMenuItem(value:'Separate',child:Text('Separate')),DropdownMenuItem(value:'With salary',child:Text('With salary'))],onChanged:(v)=>refresh(()=>mode=v??'Separate'))),
          ]),
          const SizedBox(height:8),
          Align(alignment:Alignment.centerLeft,child:Text('Selected: ${chosen.length} employees')),
          Row(children:[Expanded(child:TextField(controller:commonAmount,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Common amount (INR)',isDense:true,border:OutlineInputBorder()))),const SizedBox(width:8),OutlinedButton(onPressed:()=>refresh(()=>chosen.addAll(people.where((p){final term='${p['full_name']??''} ${p['employee_code']??''}'.toLowerCase();return (query.isEmpty||term.contains(query))&&(branch=='All'||p['branch_id']?.toString()==branch)&&(department=='All'||p['department_id']?.toString()==department);}).map((p)=>p['id'].toString()))),child:const Text('Select All')),TextButton(onPressed:()=>refresh(()=>chosen.clear()),child:const Text('Clear'))]),
          Align(alignment:Alignment.centerRight,child:TextButton.icon(onPressed:()=>refresh((){final value=double.tryParse(commonAmount.text.trim());if(value!=null&&value>0){for(final id in chosen){amounts[id]!.text=value.toStringAsFixed(2).replaceAll(RegExp(r'\.00$'), '');}}}),icon:const Icon(Icons.done_all),label:const Text('Apply to Selected'))),
          Expanded(child:ListView(children:[for(final person in people.where((p){
            final text='${p['full_name']??''} ${p['employee_code']??''}'.toLowerCase();
            return (query.isEmpty||text.contains(query)) && (branch=='All'||p['branch_id']?.toString()==branch) && (department=='All'||p['department_id']?.toString()==department);
          })) Builder(builder:(context){
            final id=person['id'].toString();
            return Card(margin:const EdgeInsets.symmetric(vertical:3),child:Padding(padding:const EdgeInsets.all(8),child:Column(children:[
              Row(children:[Checkbox(value:chosen.contains(id),onChanged:(v)=>refresh(()=>v==true?chosen.add(id):chosen.remove(id))),Expanded(child:Text('${person['full_name']??'Employee'}  •  ${person['employee_code']??'ID not assigned'}',style:const TextStyle(fontWeight:FontWeight.w600))),]),
              Row(children:[Expanded(child:TextField(controller:amounts[id],keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Amount (INR)',isDense:true,border:OutlineInputBorder()))),const SizedBox(width:8),Expanded(child:TextField(controller:reasons[id],decoration:const InputDecoration(labelText:'Remarks',isDense:true,border:OutlineInputBorder()))),IconButton(tooltip:'Save this employee',onPressed:saving?null:()=>saveOne(id, refresh, ctx),icon:const Icon(Icons.save_outlined))])
            ])));
          })])),
          TextButton(onPressed:()async{final d=await showDatePicker(context:ctx,initialDate:period,firstDate:DateTime(2020),lastDate:DateTime(2100));if(d!=null&&ctx.mounted)refresh(()=>period=DateTime(d.year,d.month));},child:Text('Payroll period: ${period.year}-${period.month.toString().padLeft(2,'0')}')),
        ])),
        actions:[TextButton(onPressed:saving?null:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:saving||chosen.isEmpty?null:(){final cv=double.tryParse(commonAmount.text.trim())??0;if(cv>0){for(final id in chosen){if((double.tryParse(amounts[id]!.text.trim())??0)==0)amounts[id]!.text=commonAmount.text.trim();}}Navigator.pop(ctx,true);},child:Text('Save All (${chosen.length})'))],
      )));
      if(ok!=true||chosen.isEmpty){
        if(anySaved&&mounted) await load();
        return;
      }
      final payload=<Map<String,dynamic>>[];
      for(final id in chosen){
        final amount=double.tryParse(amounts[id]!.text.trim());
        final reason=reasons[id]!.text.trim();
        if(amount==null||!amount.isFinite||amount<=0||reason.isEmpty){
          if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Each selected employee needs a valid amount and remarks.')));
          return;
        }
        payload.add({'id':id,'amount':amount,'reason':reason});
      }
      await run(()async{
        for(final item in payload){
          await db.rpc('extra_create',params:{'p_employee':item['id'],'p_kind':widget.kind,'p_amount':item['amount'],'p_period':DateTime(period.year,period.month).toIso8601String().substring(0,10),'p_reason':item['reason'],'p_mode':mode});
        }
      });
    } finally {smarthrDisposeLater([...amounts.values,...reasons.values,commonAmount]);}
  }

  Future<void> action(Map<String,dynamic> row,String action) async {
    await run(() async {
      if (action == 'link') {
        await db.rpc('extra_link_to_salary', params: {'p_id': row['id']});
      }
    });
  }
  Iterable<Map<String,dynamic>> get visible => rows.where((r)=>('${name(r['employee_id'])} ${r['kind']} ${r['reason']} ${r['period']}').toLowerCase().contains(search));
  List<Map<String,dynamic>> get selectedRows => rows.where((r)=>selected.contains(r['id'].toString())).toList();
  Future<void> bulkAction(String verb) async {
    final targets=selectedRows;
    if(targets.isEmpty)return;
    await run(() async {
      for(final row in targets) {
        await db.rpc('extra_action',params:{
          'p_id':row['id'], 'p_action':verb,
          'p_reference':verb=='pay'?'HR payment confirmation':null,
        });
      }
      if(mounted)setState(()=>selected.clear());
    });
  }
  Future<void> pdf(Map<String,dynamic> r) async {try{await shareExtraPaymentPdf(r);}catch(_){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Unable to download payment slip.')));}}
  @override Widget build(BuildContext context) => Theme(data:phase19Theme(context),child:Builder(builder:buildContent));
 Widget buildContent(BuildContext context)=>Scaffold(
  appBar:widget.embedded?null:AppBar(title:Text(widget.kind),actions:[IconButton(onPressed:busy?null:load,icon:const Icon(Icons.refresh))]),
  floatingActionButton:widget.admin&&widget.kind!='Payment History'?FloatingActionButton(onPressed:busy?null:create,child:const Icon(Icons.add)):null,
  body:ListView(padding:const EdgeInsets.all(16),children:[
    if(busy)const LinearProgressIndicator(),if(error!=null)Text(error!,style:const TextStyle(color:Colors.red)),
    CorporateMetricStrip(items:[CorporateMetricItem('Total records','${rows.length}',Icons.receipt_long,Colors.blue),CorporateMetricItem('Pending','${rows.where((r)=>r['status']=='Pending').length}',Icons.schedule,Colors.orange),CorporateMetricItem('Paid','${rows.where((r)=>r['status']=='Paid').length}',Icons.check_circle,Colors.green)]),
    const SizedBox(height:16),TextField(decoration:const InputDecoration(prefixIcon:Icon(Icons.search),labelText:'Search employee or payment'),onChanged:(v)=>setState(()=>search=v.toLowerCase())),
    const SizedBox(height:12),
    if(widget.admin && widget.kind!='Payment History') Align(alignment:Alignment.centerRight,child:OutlinedButton.icon(onPressed:busy?null:bulkCreate,icon:const Icon(Icons.playlist_add),label:Text('Bulk ${widget.kind} Update'))),
    if(widget.admin && visible.any((r)=>['Pending','Approved'].contains(r['status']))) Wrap(spacing:8,runSpacing:4,crossAxisAlignment:WrapCrossAlignment.center,children:[
      TextButton.icon(onPressed:busy?null:()=>setState((){selected.addAll(visible.where((r)=>['Pending','Approved'].contains(r['status'])).map((r)=>r['id'].toString()));}),icon:const Icon(Icons.select_all),label:const Text('Select all filtered')),
      TextButton(onPressed:busy||selected.isEmpty?null:()=>setState(selected.clear),child:const Text('Clear selection')),
    ]),
    if(widget.admin && selectedRows.isNotEmpty) ...[
      Wrap(spacing:8,runSpacing:8,children:[
        Chip(label:Text('${selectedRows.length} selected')),
        if(selectedRows.every((r)=>r['status']=='Pending')) ...[
          FilledButton.icon(onPressed:busy?null:()=>bulkAction('approve'),icon:const Icon(Icons.check_circle_outline),label:const Text('Approve Selected')),
        ],
        if(selectedRows.every((r)=>r['status']=='Approved' && r['mode']=='Separate'))
          FilledButton.icon(onPressed:busy?null:()=>bulkAction('pay'),icon:const Icon(Icons.payments_outlined),label:const Text('Mark Selected as Paid')),
      ]),
      const SizedBox(height:8),
    ],
    if(visible.isEmpty&&!busy)const Text('No payments found.'),
    for(final r in visible) Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[
        if(widget.admin && ['Pending','Approved'].contains(r['status'])) Checkbox(
          value:selected.contains(r['id'].toString()),
          onChanged:busy?null:(v)=>setState(()=>v==true?selected.add(r['id'].toString()):selected.remove(r['id'].toString())),
        ),
        const Icon(Icons.receipt_long,color:Color(0xFF1763BD)),const SizedBox(width:12),
        Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(widget.admin?name(r['employee_id']):'${r['kind']}',style:const TextStyle(fontWeight:FontWeight.w600,fontSize:15)),Text('${r['kind']} • ${r['period']} • ${r['mode']}',style:Theme.of(context).textTheme.bodySmall),if('${r['reason']??''}'.isNotEmpty)Text('${r['reason']}',style:Theme.of(context).textTheme.bodySmall)])),
        Column(crossAxisAlignment:CrossAxisAlignment.end,children:[Text('₹${(num.tryParse('${r['amount']}')??0).toStringAsFixed(2)}',style:const TextStyle(fontWeight:FontWeight.w600)),Text('${r['status']}',style:TextStyle(fontSize:12,color:r['status']=='Paid'?Colors.green:Colors.blueGrey))]),
        if(r['status']=='Paid')IconButton(tooltip:'Download PDF',onPressed:()=>pdf(r),icon:const Icon(Icons.picture_as_pdf_outlined,color:Color(0xFF1763BD))),
      ]),
      if(r['item_id']!=null)const Text('Included in monthly salary (not an additional payment)'),
      if(widget.admin)Wrap(spacing:8,children:[
        if(r['status']=='Approved'&&r['mode']=='With salary'&&r['item_id']==null)TextButton(onPressed:busy?null:()=>action(r,'link'),child:const Text('Add to draft salary')),
        if(r['status']=='Paid'&&r['email_status']!='sent')TextButton(onPressed:busy?null:()=>run(()async{await db.functions.invoke('extra-payment-email',body:{'id':r['id']});}),child:const Text('Send email')),
      ]),
    ]))),
  ]));
}
