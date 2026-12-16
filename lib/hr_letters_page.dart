import 'corporate_module_ui.dart';
import 'phase19_theme.dart';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

class HrLettersPage extends StatefulWidget {
  final bool admin;
  final String? employeeId;
  const HrLettersPage({super.key, required this.admin, this.employeeId});
  @override
  State<HrLettersPage> createState() => _HrLettersPageState();
}
class _HrLettersPageState extends State<HrLettersPage> {
  final db = Supabase.instance.client;
  static const types = ['Warning Letter','Appreciation Letter','Show Cause Notice','Suspension Letter','Other Letter'];
  List<Map<String,dynamic>> letters=[], people=[];
  bool busy=false;
  String search='', filter='All';
  String? error;
  @override
  void initState(){super.initState(); load();}
  Future<void> load() async {
    if (!mounted) return;
    setState(() {busy=true; error=null;});
    try {
      final lettersFuture = () async {
        final all=<Map<String,dynamic>>[];
        for(var offset=0;;offset+=100){
          var q=db.from('hr_letters').select();
          if(widget.employeeId!=null) q=q.eq('employee_id',widget.employeeId!);
          final page=await q.order('created_at',ascending:false).order('id').range(offset,offset+99);
          all.addAll(List<Map<String,dynamic>>.from(page)); if(page.length<100||all.length>=1000) break;
        }
        return all;
      }();
      final peopleFuture = () async {
        final p=<Map<String,dynamic>>[];
        if(widget.admin){for(var offset=0;;offset+=100){
          final page=await db.from('profiles').select('id,full_name,status,employee_records!employee_records_user_id_fkey(employee_code)').order('id').range(offset,offset+99);
          p.addAll(List<Map<String,dynamic>>.from(page)); if(page.length<100||p.length>=1000) break;
        }}
        return p;
      }();
      final settled = await Future.wait<List<Map<String,dynamic>>>([lettersFuture, peopleFuture]);
      if(mounted)setState((){letters=settled[0];people=settled[1];});
    }catch(e){if(mounted)setState(()=>error='Unable to load HR letters. Check connection and database setup.');}
    finally{if(mounted)setState(()=>busy=false);}
  }
  String person(String id){for(final p in people){if(p['id']==id){final r=p['employee_records']; final code=r is Map?r['employee_code']:null;return '${p['full_name'] ?? 'Employee'} ${code??''}';}}return 'Employee';}
  void message(String s){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s)));}
  Future<void> issue() async {
    final uid = db.auth.currentUser?.id;
    String? employee=widget.employeeId; String type=types.first, subject='',reason=''; DateTime date=DateTime.now(); PlatformFile? file; String query=''; bool saving=false; String? failure;
    await showDialog<void>(context:context,barrierDismissible:false,builder:(ctx)=>StatefulBuilder(builder:(ctx,change)=>AlertDialog(title:const Text('Issue HR Letter'),content:SizedBox(width:(MediaQuery.of(ctx).size.width-64).clamp(260.0,520.0).toDouble(),child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      TextField(decoration:const InputDecoration(labelText:'Search employee name / ID'),onChanged:(v)=>change(()=>query=v.toLowerCase())),
      DropdownButtonFormField<String>(isExpanded:true,initialValue:people.any((p)=>p['id'].toString()==employee)?employee:null,decoration:const InputDecoration(labelText:'Employee'),items:people.where((p)=>p['id']==employee||(p['status']=='active'&&person(p['id'].toString()).toLowerCase().contains(query))).map((p)=>DropdownMenuItem(value:p['id'].toString(),child:Text(person(p['id'].toString()),overflow:TextOverflow.ellipsis))).toList(),onChanged:saving?null:(v)=>change(()=>employee=v)),
      DropdownButtonFormField<String>(initialValue:type,items:types.map((t)=>DropdownMenuItem(value:t,child:Text(t))).toList(),onChanged:saving?null:(v){if(v!=null)change(()=>type=v);}),
      TextField(decoration:const InputDecoration(labelText:'Subject'),onChanged:(v)=>subject=v),TextField(decoration:const InputDecoration(labelText:'Reason / remarks (required)'),maxLines:3,onChanged:(v)=>reason=v),
      TextButton.icon(onPressed:saving?null:()async{final d=await showDatePicker(context:ctx,initialDate:date,firstDate:DateTime(2000),lastDate:DateTime(2100));if(d!=null&&ctx.mounted)change(()=>date=d);},icon:const Icon(Icons.calendar_today),label:Text(date.toIso8601String().substring(0,10))),
      OutlinedButton.icon(onPressed:saving?null:()async{final r=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['pdf'],withData:true);if(r!=null&&r.files.isNotEmpty&&ctx.mounted)change(()=>file=r.files.first);},icon:const Icon(Icons.upload_file),label:Text(file?.name??'Upload PDF (max 10 MB)')),
      if(failure!=null)Text(failure!,style:const TextStyle(color:Colors.red)),
    ]))),actions:[TextButton(onPressed:saving?null:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:saving?null:()async{
      if(uid==null){change(()=>failure='Session expired. Sign in again.');return;}
      final bytes=file?.bytes; if(employee==null||subject.trim().isEmpty||reason.trim().isEmpty||bytes==null||bytes.length>10485760||bytes.length<5||String.fromCharCodes(bytes.take(5))!='%PDF-'){change(()=>failure=employee==null?'Select an employee.':subject.trim().isEmpty?'Enter a subject.':reason.trim().isEmpty?'Enter a reason or remarks.':'Choose a valid PDF under 10 MB.');return;}
      change((){saving=true;failure=null;});String? uploadedPath;try{final path='$employee/$uid/${DateTime.now().microsecondsSinceEpoch}.pdf';await db.storage.from('hr-letters').uploadBinary(path,bytes,fileOptions:const FileOptions(contentType:'application/pdf'));uploadedPath=path;await db.from('hr_letters').insert({'employee_id':employee,'letter_type':type,'subject':subject.trim(),'reason':reason.trim(),'issue_date':date.toIso8601String().substring(0,10),'pdf_path':path});if(ctx.mounted)Navigator.pop(ctx);await load();}catch(e){if(uploadedPath!=null){await db.storage.from('hr-letters').remove([uploadedPath]).catchError((_)=><FileObject>[]); }if(ctx.mounted)change((){saving=false;failure='Could not issue letter. Check connection and permissions.';});}
    },child:Text(saving?'Issuing…':'Issue Letter'))])));
  }
  Future<void> action(Map<String,dynamic> l,String action) async {
    String reply='';
    final isReply = action == 'reply';
    final isWithdraw = action == 'withdraw';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(children: [
          Icon(isReply ? Icons.edit_note_outlined : isWithdraw ? Icons.warning_amber_rounded : Icons.fact_check_outlined,
              color: isWithdraw ? Colors.red.shade700 : const Color(0xFF0756B8)),
          const SizedBox(width: 10),
          Expanded(child: Text(isReply ? 'Submit explanation' : isWithdraw ? 'Withdraw HR letter' : 'Acknowledge HR letter')),
        ]),
        content: SizedBox(
          width: (MediaQuery.of(ctx).size.width - 64).clamp(260.0, 440.0).toDouble(),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${l['letter_type'] ?? 'HR Letter'}', style: Theme.of(ctx).textTheme.labelLarge),
            const SizedBox(height: 4),
            Text('${l['subject'] ?? ''}', style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: 14),
            if (isReply)
              TextField(
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Your explanation',
                  hintText: 'Enter your response to this letter',
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) => reply = v,
              )
            else
              Text(isWithdraw
                  ? 'Withdraw this letter? It will remain in the employee history.'
                  : 'Confirm receipt of this letter. This does not mean you agree with its contents.'),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: Icon(isReply ? Icons.send_outlined : isWithdraw ? Icons.undo_outlined : Icons.check_circle_outline),
            label: Text(isReply ? 'Submit' : isWithdraw ? 'Withdraw letter' : 'Acknowledge'),
            style: isWithdraw ? FilledButton.styleFrom(backgroundColor: Colors.red.shade700) : null,
          ),
        ],
      ),
    );
    if(ok!=true||!mounted)return;try{await db.rpc('hr_letter_action',params:{'p_id':l['id'],'p_action':action,'p_reply':action=='reply'?reply:null});await load();}catch(e){message('Unable to complete action.');}
  }
  Future<void> open(Map<String,dynamic> l)async{try{final url=await db.storage.from('hr-letters').createSignedUrl(l['pdf_path'].toString(),120);final uri=Uri.tryParse(url);if(uri==null||!uri.isScheme('https')||!await launchUrl(uri,mode:LaunchMode.externalApplication))message('Unable to open PDF.');}catch(e){message('Unable to open PDF.');}}
  @override Widget build(BuildContext context) => Theme(data:phase19Theme(context),child:Builder(builder:buildContent));
 Widget buildContent(BuildContext context){final visible=letters.where((l)=>(filter=='All'||l['letter_type']==filter)&&('${l['subject']} ${l['reason']} ${widget.admin?person(l['employee_id'].toString()):''}'.toLowerCase().contains(search))).toList();return Scaffold(appBar:AppBar(title:Text(widget.admin?'HR Letters':'My HR Letters'),actions:[IconButton(onPressed:busy?null:load,icon:const Icon(Icons.refresh)),if(widget.admin)IconButton(onPressed:busy?null:issue,icon:const Icon(Icons.add),tooltip:'Issue letter')]),floatingActionButton:widget.admin?FloatingActionButton.extended(onPressed:busy?null:issue,icon:const Icon(Icons.note_add_outlined),label:const Text('Issue letter')):null,body:busy?const Center(child:CircularProgressIndicator()):error!=null?Center(child:Text(error!)):ListView(padding:const EdgeInsets.all(16),children:[
    Card(child:Padding(padding:const EdgeInsets.all(16),child:Row(children:[const Icon(Icons.description_outlined,size:36,color:Color(0xFF0756B8)),const SizedBox(width:12),Expanded(child:Text(widget.admin?'Employee letter history':'Your official HR letters',style:Theme.of(context).textTheme.titleLarge)),Text('${letters.length} total')]))),
    CorporateMetricStrip(items:[for(final t in types) CorporateMetricItem(t,'${letters.where((l)=>l['letter_type']==t&&l['withdrawn_at']==null).length}',Icons.description_outlined,Colors.blue)]),const SizedBox(height:12),
    TextField(decoration:const InputDecoration(labelText:'Search letters / employee',prefixIcon:Icon(Icons.search)),onChanged:(v)=>setState(()=>search=v.toLowerCase())),
    DropdownButton<String>(value:filter,items:['All',...types].map((t)=>DropdownMenuItem(value:t,child:Text(t))).toList(),onChanged:(v)=>setState(()=>filter=v!)),
    if(visible.isEmpty)const Padding(padding:EdgeInsets.all(24),child:Text('No letters found.')),
    ...visible.map((l)=>Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('${l['letter_type']} • ${l['subject']}',style:Theme.of(context).textTheme.titleMedium),if(widget.admin)Text(person(l['employee_id'].toString())),Text('${l['issue_date']} • ${l['withdrawn_at']!=null?'Withdrawn':l['acknowledged_at']!=null?'Acknowledged':'Pending'}'),Text('${l['reason']}'),if(l['acknowledged_at']!=null)Text('Received: ${l['acknowledged_at']}'),if(l['reply']!=null)Text('Explanation: ${l['reply']}'),Wrap(spacing:8,children:[if(l['withdrawn_at']==null||widget.admin)TextButton(onPressed:()=>open(l),child:const Text('View / download PDF')),if(l['withdrawn_at']==null&&widget.admin)TextButton(onPressed:()=>action(l,'withdraw'),child:const Text('Withdraw')),if(l['withdrawn_at']==null&&!widget.admin&&l['acknowledged_at']==null)TextButton(onPressed:()=>action(l,'acknowledge'),child:const Text('Acknowledge')),if(l['withdrawn_at']==null&&!widget.admin&&l['letter_type']==types[2]&&l['reply']==null)TextButton(onPressed:()=>action(l,'reply'),child:const Text('Reply'))])]))))
  ]));}
}
