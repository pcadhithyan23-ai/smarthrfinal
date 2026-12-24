import 'bulk_extra_payment_page.dart';
import 'smarthr_dialog_utils.dart';
import 'corporate_module_ui.dart';
import 'phase19_theme.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'extra_payment_pdf.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';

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
  Future<void> load() async {
    if (!mounted) return;
    final uid = db.auth.currentUser?.id;
    if (!widget.admin && uid == null) {
      setState(() {
        busy = false;
        rows = [];
      });
      return;
    }
    setState(() => busy = true);
    try {
    final dataFuture = () async {
      final rowsList = <Map<String, dynamic>>[];
      for (var offset = 0; ; offset += 500) {
        var q = db.from('payroll_extra_payments').select();
        if (!widget.admin) {
          q = q.eq('employee_id', uid!);
        }
        final batch = List<Map<String, dynamic>>.from(
          await (widget.kind == 'Payment History' ? q : q.eq('kind', widget.kind))
              .order('created_at', ascending: false)
              .order('id')
              .range(offset, offset + 499),
        );
        rowsList.addAll(batch);
        if (batch.length < 500) break;
      }
      return rowsList;
    }();
    final peopleFuture = widget.admin
        ? () async {
            final list = <Map<String, dynamic>>[];
            for (var offset = 0; ; offset += 500) {
              final batch = List<Map<String, dynamic>>.from(
                await db
                    .from('profiles')
                    .select('id,full_name,status')
                    .order('full_name')
                    .order('id')
                    .range(offset, offset + 499),
              );
              list.addAll(batch);
              if (batch.length < 500) break;
            }
            return list;
          }()
        : Future.value(<Map<String, dynamic>>[]);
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
  }catch(e){if(mounted)setState(()=>error=smartHrErrorMessageOr(e,'Unable to load payments. Check payroll setup.'));}finally{if(mounted)setState(()=>busy=false);}}
  String name(dynamic id)=>people.where((p)=>p['id']==id).firstOrNull?['full_name']?.toString()??'Employee';
  Future<void> run(Future<void> Function() f) async {if(!mounted||busy)return;setState(()=>busy=true);try{await f();if(mounted)await load();}catch(e){if(mounted)setState(()=>error=smartHrErrorMessage(e));}finally{if(mounted)setState(()=>busy=false);}}
  Future<void> create() async {final activePeople = people.where((p) => p['status'] == 'active').toList(); if(activePeople.isEmpty)return;String? employee; String employeeQuery='',mode='Separate'; final amount=TextEditingController(),reason=TextEditingController();DateTime period=DateTime.now();
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh){
      final empMatches = activePeople.where((p)=>employeeQuery.isEmpty||('${p['full_name']??''} ${p['employee_code']??''}').toLowerCase().contains(employeeQuery)).toList();
      final size = smartHrBulkDialogSize(ctx, maxWidth: 560, maxHeight: 680);
      return AlertDialog(
      insetPadding: smartHrDialogInsetPadding,
      title:SmartHrDialogHeader(icon:Icons.payments_outlined,title:'New ${widget.kind}',subtitle:'Select employee, amount, and payout mode'),
      content:SizedBox(width:size.width,height:size.height,child:SmartHrDialogScrollView(slivers:[
        SliverToBoxAdapter(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          TextField(autofocus:true,decoration:const InputDecoration(labelText:'Search employee name or ID',prefixIcon:Icon(Icons.search)),onChanged:(v)=>refresh((){employeeQuery=v.trim().toLowerCase();})),
          const SizedBox(height:10),
          TextField(controller:amount,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Amount (INR)',prefixIcon:Icon(Icons.currency_rupee))),
          const SizedBox(height:10),
          TextField(controller:reason,maxLength:500,decoration:const InputDecoration(labelText:'Reason / type *',helperText:'Minimum 1 character required')),
          const SizedBox(height:10),
          Row(children:[
            Expanded(child:DropdownButtonFormField<String>(initialValue:mode,isExpanded:true,decoration:const InputDecoration(labelText:'Payment mode'),items:const ['Separate','With salary'].map((v)=>DropdownMenuItem(value:v,child:Text(v,maxLines:1,overflow:TextOverflow.ellipsis))).toList(),onChanged:(v){if(v!=null)refresh(()=>mode=v);})),
            const SizedBox(width:10),
            Expanded(child:OutlinedButton.icon(icon:const Icon(Icons.calendar_month_outlined,size:18),onPressed:()async{final d=await showDatePicker(context:ctx,initialDate:period,firstDate:DateTime(2020),lastDate:DateTime(2100));if(d!=null&&ctx.mounted)refresh(()=>period=d);},label:Text('Period: ${period.year}-${period.month.toString().padLeft(2,'0')}'))),
          ]),
          if(employee!=null) ...[const SizedBox(height:8), SmartHrDialogNotice(icon:Icons.check_circle_outline,accent:const Color(0xFF15803D),text:'Selected: ${name(employee)}')],
          const Divider(height:16),
          Text('Employees (${empMatches.length})',style:const TextStyle(fontWeight:FontWeight.w700,fontSize:13)),
          const SizedBox(height:6),
        ])),
        if(empMatches.isEmpty)
          const SliverFillRemaining(hasScrollBody:false,child:Center(child:Text('No matching employees')))
        else
          SliverList.builder(itemCount:empMatches.length,itemBuilder:(_,idx){
            final p=empMatches[idx];
            final pid=p['id'].toString();
            return Card(margin:const EdgeInsets.only(bottom:6),child:ListTile(dense:true,leading:const Icon(Icons.person_outline),title:Text('${p['full_name']??'Employee'}',style:const TextStyle(fontWeight:FontWeight.w600)),subtitle:Text('${p['employee_code']??'ID not assigned'}'),trailing:employee==pid?const Icon(Icons.check_circle,color:Colors.green):const Icon(Icons.chevron_right),onTap:()=>refresh(()=>employee=pid)));
          }),
      ])),
      actions:[OutlinedButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton.icon(icon:const Icon(Icons.save_outlined,size:18),onPressed:()=>Navigator.pop(ctx,true),label:const Text('Save'))]);
    }));
    final a=double.tryParse(amount.text);final r=reason.text.trim();smarthrDisposeLater([amount,reason]);if(ok!=true)return;if(employee==null||a==null||!a.isFinite||a<=0||r.isEmpty){if(mounted){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Select an employee and enter a valid amount and reason (min 1 character).')));}return;}
    await run(()async{await db.rpc('extra_create',params:{'p_employee':employee!,'p_kind':widget.kind,'p_amount':a,'p_period':DateTime(period.year,period.month).toIso8601String().substring(0,10),'p_reason':r,'p_mode':mode});});}
  Future<void> bulkCreate() async {
    final activePeople = people.where((p) => p['status'] == 'active').toList();
    if (activePeople.isEmpty) return;
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => BulkExtraPaymentPage(
          kind: widget.kind,
          people: activePeople,
          branchLabels: branchLabels,
          departmentLabels: departmentLabels,
        ),
      ),
    );
    if (changed == true && mounted) {
      await load();
    }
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
      var ok=0;
      var failed=0;
      for(final row in targets) {
        if(!mounted)break;
        try {
          await db.rpc('extra_action',params:{
            'p_id':row['id'], 'p_action':verb,
            'p_reference':verb=='pay'?'HR payment confirmation':null,
          });
          ok++;
        } catch (_) {
          failed++;
        }
      }
      if(!mounted)return;
      setState(()=>selected.clear());
      if (failed > 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$ok updated, $failed failed. Please refresh and retry failed items.')),
        );
      }
    });
  }
  Future<void> pdf(Map<String,dynamic> r) async {try{await shareExtraPaymentPdf(r);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(smartHrErrorMessageOr(e,'Unable to download payment slip.'))));}}
  @override Widget build(BuildContext context) => Theme(data:phase19Theme(context),child:Builder(builder:buildContent));
 Widget buildContent(BuildContext context)=>Scaffold(
  appBar:widget.embedded?null:AppBar(title:Text(widget.kind),actions:[IconButton(onPressed:busy?null:load,icon:const Icon(Icons.refresh))]),
  floatingActionButton:widget.admin&&widget.kind!='Payment History'?FloatingActionButton(onPressed:busy?null:create,child:const Icon(Icons.add)):null,
  body:ListView(padding:const EdgeInsets.all(16),children:[
    if(!widget.embedded)...[SmartHrSectionHeader(title:widget.kind,subtitle:widget.admin?'Manage approvals, payroll linking and payouts':'Track your bonus, incentive and reimbursement records',icon:Icons.account_balance_wallet_outlined),const SizedBox(height:12)],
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
    if(visible.isEmpty&&!busy)const SmartHrEmptyCard(icon:Icons.receipt_long_outlined,title:'No payments found',subtitle:'Approved or pending extra payments will appear here.'),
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
