import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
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
 String search = '';
 bool busy=true;
 String? error;
 @override void initState(){super.initState();load();}
 Future<void> load() async {
  setState((){busy=true;error=null;});
  try {
   final items=<Map<String,dynamic>>[];
   for(var offset=0;;offset+=500){final batch=await db.from('payroll_items').select('id,employee_id,net').eq('run_id',widget.runId).order('id').range(offset,offset+499);items.addAll(batch);if(batch.length<500)break;}
   final confirmations=<String>{};
   for(final item in items){final p=await db.from('profiles').select('full_name').eq('id',item['employee_id']).maybeSingle();item['name']=p?['full_name']??'Employee';final e=await db.from('employee_records').select('employee_code').eq('user_id',item['employee_id']).maybeSingle();item['code']=e?['employee_code'];final c=await db.from('payroll_payment_confirmations').select('item_id').eq('item_id',item['id']).maybeSingle();if(c!=null)confirmations.add('${item['id']}');}
   if(mounted)setState((){rows=items;paid=confirmations;selected.removeWhere((id)=>confirmations.contains(id));});
  }catch(_){if(mounted)setState(()=>error='Payment records are unavailable. Complete setup or try again.');}finally{if(mounted)setState(()=>busy=false);}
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
  try{await db.rpc('confirm_payroll_payment',params:{'p_item_id':item['id']});if(mounted)await load();}catch(_){if(mounted)setState((){busy=false;error='Unable to confirm payment. Please try again.';});}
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
   await load();
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$succeeded of ${target.length} payment confirmations saved.')));
  }catch(_){if(mounted)setState(()=>error='Unable to refresh payment confirmations.');}
  finally{if(mounted)setState(()=>busy=false);}
 }
 @override Widget build(BuildContext context){
  final visible=rows.where((r)=>'${r['name']} ${r['code']??''}'.toLowerCase().contains(search.toLowerCase())).toList();
  final eligible=visible.where((r)=>!paid.contains('${r['id']}')&&(double.tryParse('${r['net']}')??0)>0).toList();
  final allSelected=eligible.isNotEmpty&&eligible.every((r)=>selected.contains('${r['id']}'));
  return Scaffold(appBar:AppBar(title:const Text('Salary Payment Management'),actions:[IconButton(onPressed:busy?null:load,icon:const Icon(Icons.refresh))]),body:ListView(padding:const EdgeInsets.all(18),children:[
   Card(color:const Color(0xFF0B438A),child:Padding(padding:const EdgeInsets.all(20),child:Text('Salary payments • ${paid.length} confirmed',style:const TextStyle(color:Colors.white,fontSize:22,fontWeight:FontWeight.bold)))),
   const Padding(padding:EdgeInsets.symmetric(vertical:12),child:Text('Record completed bank payments. No money is transferred by SmartHr.')),
   TextField(decoration:const InputDecoration(prefixIcon:Icon(Icons.search),labelText:'Search employee name or ID',border:OutlineInputBorder()),onChanged:(v)=>setState(()=>search=v)),
   const SizedBox(height:8),
   Wrap(spacing:12,runSpacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:[
    Row(mainAxisSize:MainAxisSize.min,children:[Checkbox(value:allSelected,onChanged:busy||eligible.isEmpty?null:(v)=>setState((){for(final r in eligible){if(v==true){selected.add('${r['id']}');}else{selected.remove('${r['id']}');}}})),const Text('Select all matching unpaid')]),
    Text('${selected.length} selected'),
    FilledButton.icon(onPressed:busy||selected.isEmpty?null:confirmSelected,icon:const Icon(Icons.check_circle_outline),label:const Text('Mark selected as paid')),
   ]),
   if(busy)const LinearProgressIndicator(),if(error!=null)Text(error!,style:const TextStyle(color:Colors.red)),
   for(final r in visible)Card(child:ListTile(
    leading:Checkbox(value:paid.contains('${r['id']}')?true:selected.contains('${r['id']}'),onChanged:busy||paid.contains('${r['id']}')||(double.tryParse('${r['net']}')??0)<=0?null:(v)=>setState((){if(v==true){selected.add('${r['id']}');}else{selected.remove('${r['id']}');}})),
    title:Text('${r['name']}'),subtitle:Text('${r['code']??'ID not assigned'} • INR ${r['net']}'),
    trailing:paid.contains('${r['id']}')?const Text('Paid',style:TextStyle(color:Colors.green)):OutlinedButton(onPressed:busy||error!=null||(double.tryParse('${r['net']}')??0)<=0?null:()=>confirm(r),child:const Text('Confirm paid')))),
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
