import 'smarthr_dialog_utils.dart';
import 'smarthr_error_messages.dart';
import 'corporate_module_ui.dart';
import 'phase19_theme.dart';
import 'smarthr_theme.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:file_picker/file_picker.dart';
import 'package:url_launcher/url_launcher.dart';

class HelpdeskPage extends StatefulWidget {
  final bool admin;
  const HelpdeskPage({super.key,required this.admin});
  @override State<HelpdeskPage> createState()=>_HelpdeskPageState();
}
class _HelpdeskPageState extends State<HelpdeskPage>{
 final db=Supabase.instance.client;
 List<Map<String,dynamic>> tickets=[],people=[];
 bool busy=false; String? error; String filter='All',search='';
 static const categories=['Attendance','Payroll','Leave','Workplace Complaint','HR Query','Technical','Other','Direct Message'];
 static const statuses=['Open','In Progress','Resolved','Closed'];
 @override void initState(){super.initState();load();}
 Future<void> load()async{if(!mounted)return;setState(()=>busy=true);try{
 final uid=db.auth.currentUser?.id;
 final ticketsFuture=()async{if(!widget.admin&&uid==null)return <Map<String,dynamic>>[];final rows=<Map<String,dynamic>>[];for(int i=0;;i+=100){var q=db.from('helpdesk_tickets').select();if(!widget.admin){q=q.eq('employee_id',uid!);}final r=await q.order('created_at',ascending:false).order('id').range(i,i+99);rows.addAll(List<Map<String,dynamic>>.from(r));if(r.length<100||rows.length>=1000)break;}return rows;}();
 final peopleFuture=()async{final p=<Map<String,dynamic>>[];if(widget.admin){for(int i=0;;i+=100){final r=await db.from('profiles').select('id,full_name,employee_records!employee_records_user_id_fkey(employee_code)').eq('status','active').order('id').range(i,i+99);p.addAll(List<Map<String,dynamic>>.from(r));if(r.length<100||p.length>=1000)break;}}return p;}();
 final settled=await Future.wait<List<Map<String,dynamic>>>([ticketsFuture,peopleFuture]);
 if(mounted)setState((){tickets=settled[0];people=settled[1];error=null;});}catch(e){if(mounted)setState(()=>error=smartHrErrorMessageOr(e,'Unable to load helpdesk. Check database setup and connection.'));}finally{if(mounted)setState(()=>busy=false);}}
 String name(dynamic id){for(final p in people){if(p['id']==id){final r=p['employee_records'];return '${p['full_name']??'Employee'} ${r is Map?r['employee_code']??'':''}';}}return 'Employee';}
 Future<void> create()async{final uid=db.auth.currentUser?.id;String? employee=widget.admin?null:uid;String subject='',body='',category=widget.admin?'Direct Message':'Attendance',priority='Medium',q='';bool saving=false;String? failure;
 await showDialog<void>(context:context,barrierDismissible:false,builder:(ctx)=>StatefulBuilder(builder:(ctx,change)=>AlertDialog(title:SmartHrDialogHeader(icon:Icons.support_agent_outlined,title:widget.admin?'New Employee Message':'New Support Ticket',subtitle:'Send a direct message or raise a ticket'),content:SmartHrDialogWidth(maxWidth:480,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
 if(widget.admin)...[TextField(decoration:const InputDecoration(labelText:'Search employee',prefixIcon:Icon(Icons.search)),onChanged:(v)=>change(()=>q=v.toLowerCase())),const SizedBox(height:12),DropdownButtonFormField<String>(isExpanded:true,initialValue:people.any((p)=>p['id'].toString()==employee)?employee:null,decoration:const InputDecoration(labelText:'Employee'),items:people.where((p)=>p['id']==employee||name(p['id']).toLowerCase().contains(q)).map((p)=>DropdownMenuItem(value:p['id'].toString(),child:Text(name(p['id']),overflow:TextOverflow.ellipsis))).toList(),onChanged:saving?null:(v)=>change(()=>employee=v)),const SizedBox(height:12)],
 TextField(decoration:const InputDecoration(labelText:'Subject *',helperText:'Minimum 1 character required'),maxLength:200,onChanged:(v)=>subject=v),const SizedBox(height:12),Row(children:[Expanded(child:DropdownButtonFormField<String>(isExpanded:true,initialValue:category,decoration:const InputDecoration(labelText:'Category'),items:categories.map((v)=>DropdownMenuItem(value:v,child:Text(v,overflow:TextOverflow.ellipsis))).toList(),onChanged:saving?null:(v){if(v!=null)change(()=>category=v);})),const SizedBox(width:10),Expanded(child:DropdownButtonFormField<String>(isExpanded:true,initialValue:priority,decoration:const InputDecoration(labelText:'Priority'),items:['Low','Medium','High','Urgent'].map((v)=>DropdownMenuItem(value:v,child:Text(v,overflow:TextOverflow.ellipsis))).toList(),onChanged:saving?null:(v){if(v!=null)change(()=>priority=v);}))]),const SizedBox(height:12),TextField(decoration:const InputDecoration(labelText:'Message / complaint *',helperText:'Required (1–10,000 characters)'),maxLines:4,maxLength:10000,onChanged:(v)=>body=v),if(failure!=null)...[const SizedBox(height:10),SmartHrDialogNotice(icon:Icons.error_outline_rounded,accent:Colors.red.shade700,text:failure!) ]]))),actions:[OutlinedButton(onPressed:saving?null:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton.icon(icon:const Icon(Icons.send_rounded,size:18),onPressed:saving?null:()async{if(employee==null||subject.trim().isEmpty||body.trim().isEmpty){change(()=>failure='Enter employee, subject and message.');return;}change((){saving=true;failure=null;});var ticketCreated=false;try{final t=await db.from('helpdesk_tickets').insert({'employee_id':employee,'subject':subject.trim(),'category':category,'priority':priority}).select().single();ticketCreated=true;await db.from('helpdesk_messages').insert({'ticket_id':t['id'],'body':body.trim()});if(ctx.mounted)Navigator.pop(ctx);await load();}catch(e){if(ticketCreated){if(ctx.mounted)Navigator.pop(ctx);await load();if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Ticket created, but initial message failed. Open the ticket to reply.')));}else if(ctx.mounted){change((){saving=false;failure=smartHrErrorMessageOr(e,'Unable to send. Refresh tickets before retrying.');});}}},label:Text(saving?'Sending…':'Send'))])));}
 @override Widget build(BuildContext context) => Theme(data:phase19Theme(context),child:Builder(builder:buildContent));
 Color _statusColor(String s) => s == 'Open' ? const Color(0xFF0756B8) : s == 'In Progress' ? const Color(0xFFD97706) : s == 'Resolved' ? const Color(0xFF059669) : const Color(0xFF64748B);
 Widget buildContent(BuildContext context){final filteredTickets=tickets.where((t)=>(filter=='All'||t['status']==filter)&&('${t['subject']} ${name(t['employee_id'])}'.toLowerCase().contains(search))).toList();return Scaffold(appBar:AppBar(title:Text(widget.admin?'Helpdesk & Messages':'My Helpdesk'),actions:[IconButton(onPressed:busy?null:load,icon:const Icon(Icons.refresh)),IconButton(onPressed:busy?null:create,icon:const Icon(Icons.add))]),floatingActionButton:FloatingActionButton.extended(onPressed:busy?null:create,icon:const Icon(Icons.add_comment_outlined),label:Text(widget.admin?'New message':'New ticket')),body:busy?const SmartHrSkeletonLoader.page(rows:5,withMetrics:false):error!=null?Center(child:Text(error!)):ListView(padding:const EdgeInsets.fromLTRB(16,16,16,84),children:[SmartHrSectionHeader(title:widget.admin?'Helpdesk & Messages':'My Helpdesk',subtitle:'Raise support tickets and chat directly with HR',icon:Icons.support_agent_outlined),const SizedBox(height:12),CorporateMetricStrip(items:[for(final s in statuses) CorporateMetricItem(s,'${tickets.where((t)=>t['status']==s).length}',Icons.support_agent,_statusColor(s))]),const SizedBox(height:12),SmartHrSearchFilterPanel(search:TextField(decoration:const InputDecoration(prefixIcon:Icon(Icons.search),labelText:'Search tickets'),onChanged:(v)=>setState(()=>search=v.toLowerCase())),filters:[DropdownButtonFormField<String>(isExpanded:true,initialValue:filter,decoration:const InputDecoration(labelText:'Ticket status'),items:['All',...statuses].map((s)=>DropdownMenuItem(value:s,child:Text(s,maxLines:1,overflow:TextOverflow.ellipsis))).toList(),onChanged:(v)=>setState(()=>filter=v??'All'))]),const SizedBox(height:10),if(filteredTickets.isEmpty)const SmartHrEmptyCard(icon:Icons.mark_chat_read_outlined,title:'No matching tickets',subtitle:'Adjust your filter or tap New ticket to start a conversation.'),...filteredTickets.map((t){final st='${t['status']??'Open'}';final sc=_statusColor(st);return Card(margin:const EdgeInsets.only(bottom:10),child:ListTile(contentPadding:const EdgeInsets.symmetric(horizontal:14,vertical:8),leading:Container(padding:const EdgeInsets.all(9),decoration:BoxDecoration(color:sc.withValues(alpha:.12),borderRadius:BorderRadius.circular(10)),child:Icon(Icons.support_agent_outlined,color:sc,size:20)),title:Text('${t['subject']}',style:const TextStyle(fontWeight:FontWeight.w700),maxLines:1,overflow:TextOverflow.ellipsis),subtitle:Padding(padding:const EdgeInsets.only(top:6),child:Wrap(spacing:6,runSpacing:6,crossAxisAlignment:WrapCrossAlignment.center,children:[SmartHrStatusPill(st,color:sc),SmartHrStatusPill('${t['priority']??'Medium'}',color:const Color(0xFFD97706)),Text('${t['category']??'Support'}${widget.admin?' • ${name(t['employee_id'])}':''}',style:TextStyle(fontSize:12,color:SmartHrTheme.mutedInk(context)))])),trailing:Icon(Icons.chevron_right,color:SmartHrTheme.mutedInk(context)),onTap:()async{await Navigator.push(context,MaterialPageRoute(builder:(_)=>_TicketChat(ticket:t,admin:widget.admin)));if(mounted)await load();}));}) ]));}
}
class _TicketChat extends StatefulWidget{final Map<String,dynamic> ticket;final bool admin;const _TicketChat({required this.ticket,required this.admin});@override State<_TicketChat> createState()=>_TicketChatState();}
class _TicketChatState extends State<_TicketChat>{final db=Supabase.instance.client;final text=TextEditingController();final ScrollController _chatScroll=ScrollController();PlatformFile? file;bool sending=false;late String status;late Stream<List<Map<String,dynamic>>> messages;int _lastMessageCount=0;
 @override void initState(){super.initState();status=widget.ticket['status'].toString();messages=db.from('helpdesk_messages').stream(primaryKey:['id']).eq('ticket_id',widget.ticket['id'].toString()).order('created_at',ascending:true);}
 @override void dispose(){_chatScroll.dispose();text.dispose();super.dispose();}
 void notice(String s){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s)));}
 Future<void> send()async{final uid=db.auth.currentUser?.id;if(sending||(text.text.trim().isEmpty&&file==null))return;if(uid==null){notice('Session expired. Sign in again.');return;}setState(()=>sending=true);String? path;try{final f=file;if(f!=null){final ext=(f.extension??'').toLowerCase();final bytes=f.bytes;if(bytes==null||!const {'pdf','png','jpg','jpeg'}.contains(ext)){notice('Unsupported or unreadable attachment.');return;}path='${widget.ticket['id']}/$uid/${DateTime.now().microsecondsSinceEpoch}.$ext';await db.storage.from('helpdesk').uploadBinary(path,bytes,fileOptions:FileOptions(contentType:ext=='pdf'?'application/pdf':ext=='png'?'image/png':'image/jpeg'));}await db.from('helpdesk_messages').insert({'ticket_id':widget.ticket['id'],'body':text.text.trim().isEmpty?'Attachment':text.text.trim(),'attachment_path':path});if(mounted){text.clear();setState(()=>file=null);}}catch(e){if(path!=null){await db.storage.from('helpdesk').remove([path]).catchError((_)=><FileObject>[]); }notice(smartHrErrorMessageOr(e,'Unable to send message. Check your connection and try again.'));}finally{if(mounted)setState(()=>sending=false);}}
 String stamp(dynamic value) {
   final d = DateTime.tryParse('$value')?.toLocal();
   if (d == null) return '';
   return '${d.day}/${d.month}/${d.year}  ${TimeOfDay.fromDateTime(d).format(context)}';
 }
 @override Widget build(BuildContext context) {
   final closed = status == 'Closed' || status == 'Resolved';
   final dark = SmartHrTheme.isDark(context);
   final statusColor = closed ? const Color(0xFF15803D) : const Color(0xFF0BA56D);
   return Scaffold(
     backgroundColor: dark ? const Color(0xFF0B1120) : const Color(0xFFEAF1FF),
     appBar: AppBar(
       backgroundColor: dark ? const Color(0xFF0F172A) : const Color(0xFF142B62),
       foregroundColor: Colors.white,
       elevation: 0,
       title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
         Text('${widget.ticket['subject']}', overflow: TextOverflow.ellipsis),
         Text(widget.admin ? 'Employee support' : 'HR Support', style: const TextStyle(fontSize: 12)),
       ]),
       actions: [if(widget.admin) PopupMenuButton<String>(
         tooltip: 'Update ticket status',
         onSelected: (v) async {
           if (v == status) return;
           final isClosing = v == 'Closed' || v == 'Resolved';
           final confirmed = await showDialog<bool>(
             context: context,
             builder: (dialogContext) => AlertDialog(
               title: SmartHrDialogHeader(
                 icon: isClosing ? Icons.task_alt_outlined : Icons.edit_note_outlined,
                 accent: isClosing ? const Color(0xFF15803D) : const Color(0xFF0756B8),
                 title: 'Update Ticket Status',
                 subtitle: 'Confirm status transition',
               ),
               content: SmartHrDialogWidth(
                 maxWidth: 420,
                 child: Column(
                   mainAxisSize: MainAxisSize.min,
                   children: [
                     SmartHrDialogInfoCard(
                       rows: [
                         ('Current Status', status),
                         ('New Status', v),
                       ],
                     ),
                     if (isClosing) ...[
                       const SizedBox(height: 12),
                       const SmartHrDialogNotice(
                         text: 'The employee cannot send more messages while this ticket is resolved or closed.',
                       ),
                     ],
                   ],
                 ),
               ),
               actions: [
                 OutlinedButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
                 FilledButton.icon(
                   onPressed: () => Navigator.pop(dialogContext, true),
                   icon: const Icon(Icons.check, size: 18),
                   label: const Text('Update status'),
                 ),
               ],
             ),
           );
           if (confirmed != true || !mounted) return;
           try {
             await db.rpc('helpdesk_status', params: {'p_id': widget.ticket['id'], 'p_status': v});
             if (mounted) setState(() => status = v);
           } catch (e) { notice(smartHrErrorMessageOr(e,'Unable to update ticket status.')); }
         },
         itemBuilder: (_) => _HelpdeskPageState.statuses.map((s)=>PopupMenuItem(value:s,child:Text(s))).toList(),
       )],
     ),
     body: Container(
       decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: dark ? const [Color(0xFF0B1120), Color(0xFF0F172A), Color(0xFF111C33)] : const [Color(0xFFF2F6FF), Color(0xFFD8E8FF), Color(0xFFEAF1FF)])),
       child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 960), child: Column(children: [
       Container(margin: const EdgeInsets.fromLTRB(14,14,14,8), padding: const EdgeInsets.symmetric(horizontal:16,vertical:14), decoration: BoxDecoration(color: SmartHrTheme.surface(context).withValues(alpha:0.95), borderRadius: BorderRadius.circular(20), border: Border.all(color: SmartHrTheme.border(context)), boxShadow: [BoxShadow(color: dark ? const Color(0x33000000) : const Color(0x140E3984), blurRadius: 16, offset: const Offset(0,6))]), child: Row(children:[
         CircleAvatar(radius: 24, backgroundColor: SmartHrTheme.primary.withValues(alpha: dark ? .20 : .12), child: Icon(Icons.support_agent,color: dark ? const Color(0xFF60A5FA) : const Color(0xFF0867CC),size:25)),
         const SizedBox(width:12),
         Expanded(child: Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
           Text('${widget.ticket['category'] ?? 'Support'}',style:const TextStyle(fontWeight:FontWeight.w700, fontSize: 15)),
           const SizedBox(height: 2),
           Text('Ticket #${(){final id=widget.ticket['id'].toString();return id.length>8?id.substring(0,8):id;}()}',style:TextStyle(fontSize:12,color:SmartHrTheme.mutedInk(context))),
         ])),
         SmartHrStatusPill(status, color: statusColor),
       ])),
       Expanded(child: StreamBuilder<List<Map<String,dynamic>>>(stream:messages,builder:(ctx,s){
         if(s.hasError)return const Center(child:Text('Unable to load messages.'));
         if(!s.hasData)return const Center(child:CircularProgressIndicator());
         final ordered=List<Map<String,dynamic>>.from(s.data!);
         ordered.sort((a,b){
           final da=DateTime.tryParse('${a['created_at']??''}');
           final dbTime=DateTime.tryParse('${b['created_at']??''}');
           if(da!=null&&dbTime!=null){
             final cmp=da.compareTo(dbTime);
             if(cmp!=0)return cmp;
           }else if(da==null&&dbTime!=null){
             return -1;
           }else if(da!=null&&dbTime==null){
             return 1;
           }
           return '${a['id']??''}'.compareTo('${b['id']??''}');
         });
         if(ordered.isEmpty)return const Center(child:Text('Start your conversation.'));
         final displayMessages=ordered.reversed.toList();
         if(displayMessages.length!=_lastMessageCount){
           final hadPrevious=_lastMessageCount>0;
           _lastMessageCount=displayMessages.length;
           WidgetsBinding.instance.addPostFrameCallback((_){
             if(!mounted||!_chatScroll.hasClients)return;
             if(!hadPrevious){
               _chatScroll.jumpTo(0);
             }else{
               _chatScroll.animateTo(0,duration:const Duration(milliseconds:220),curve:Curves.easeOutCubic);
             }
           });
         }
         return ListView.builder(controller:_chatScroll,reverse:true,padding:const EdgeInsets.symmetric(horizontal:18,vertical:16),itemCount:displayMessages.length,itemBuilder:(ctx,i){
           final m=displayMessages[i];
           final mine=m['sender_id']==db.auth.currentUser?.id;
           final fg=mine?Colors.white:SmartHrTheme.inkColor(context);
           return Align(alignment:mine?Alignment.centerRight:Alignment.centerLeft,child:Container(
             constraints:BoxConstraints(maxWidth:MediaQuery.sizeOf(context).width < 600 ? MediaQuery.sizeOf(context).width*0.78 : 540),
             margin:const EdgeInsets.only(bottom:12),padding:const EdgeInsets.symmetric(horizontal:16,vertical:12),
             decoration:BoxDecoration(gradient:mine?const LinearGradient(colors:[Color(0xFF0786ED),Color(0xFF1248B9)]):null,color:mine?null:SmartHrTheme.surface(context),borderRadius:BorderRadius.only(topLeft:const Radius.circular(20),topRight:const Radius.circular(20),bottomLeft:Radius.circular(mine?20:6),bottomRight:Radius.circular(mine?6:20)),border:Border.all(color:mine?const Color(0xFF0868CF):SmartHrTheme.border(context)),boxShadow:[BoxShadow(color:dark?const Color(0x28000000):const Color(0x130B3D87),blurRadius:14,offset:const Offset(0,5))]),
             child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
               Text(mine?'You':m['sender_id']==widget.ticket['employee_id']?'Employee':'HR Support',style:TextStyle(color:fg.withValues(alpha:0.9),fontWeight:FontWeight.w600,fontSize:12)),
               const SizedBox(height:5),
               SelectableText('${m['body']}',style:TextStyle(color:fg,fontSize:15,height:1.4)),
               if(m['attachment_path']!=null) TextButton.icon(style:TextButton.styleFrom(foregroundColor:fg),onPressed:()async{try{final u=await db.storage.from('helpdesk').createSignedUrl(m['attachment_path'].toString(),120);final uri=Uri.tryParse(u);if(uri==null||!uri.isScheme('https')||!await launchUrl(uri,mode:LaunchMode.externalApplication)){notice('Unable to open attachment.');}}catch(e){notice(smartHrErrorMessageOr(e,'Unable to open attachment.'));}},icon:Icon(Icons.attach_file,color:fg),label:const Text('View attachment')),
               const SizedBox(height:5),
               Text(stamp(m['created_at']),style:TextStyle(color:fg.withValues(alpha:0.75),fontSize:11)),
             ]),
           ));
         });
       })),
       if(closed) Padding(padding:const EdgeInsets.all(16),child:Text('This conversation is closed.', style: TextStyle(color: SmartHrTheme.mutedInk(context)))) else
       SafeArea(top:false,child:Container(decoration:BoxDecoration(color:SmartHrTheme.surface(context),border:Border(top:BorderSide(color:SmartHrTheme.border(context))),borderRadius:const BorderRadius.vertical(top:Radius.circular(24)),boxShadow:[BoxShadow(color:dark?const Color(0x33000000):const Color(0x180B3D87),blurRadius:16,offset:const Offset(0,-3))]),padding:const EdgeInsets.fromLTRB(14,14,14,16),child:Column(mainAxisSize:MainAxisSize.min,children:[
         if(file!=null) Row(children:[Expanded(child:Text(file!.name,overflow:TextOverflow.ellipsis)),IconButton(onPressed:sending?null:()=>setState(()=>file=null),icon:const Icon(Icons.close))]),
         Row(crossAxisAlignment:CrossAxisAlignment.end,children:[
           IconButton(tooltip:'Attach file',onPressed:sending?null:()async{final r=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['pdf','png','jpg','jpeg'],withData:true);if(r!=null&&r.files.isNotEmpty&&mounted){final picked=r.files.first;if(picked.size>10485760||picked.bytes==null){notice('Maximum attachment size is 10 MB.');return;}setState(()=>file=picked);}},icon:Icon(Icons.attach_file,color:dark?const Color(0xFF60A5FA):const Color(0xFF0A62BD))),
           Expanded(child:TextField(controller:text,enabled:!sending,minLines:1,maxLines:5,maxLength:10000,decoration:InputDecoration(hintText:'Type a message… (max 10,000 characters)',counterText:'',filled:true,fillColor:SmartHrTheme.subtleSurface(context),contentPadding:const EdgeInsets.symmetric(horizontal:20,vertical:14),border:OutlineInputBorder(borderRadius:BorderRadius.circular(28),borderSide:BorderSide(color:SmartHrTheme.border(context))),enabledBorder:OutlineInputBorder(borderRadius:BorderRadius.circular(28),borderSide:BorderSide(color:SmartHrTheme.border(context)))))),
           const SizedBox(width:8),
           FilledButton(onPressed:sending?null:send,style:FilledButton.styleFrom(backgroundColor:const Color(0xFF075BC2),shape:const CircleBorder(),padding:const EdgeInsets.all(16)),child:sending?const SizedBox(width:20,height:20,child:CircularProgressIndicator(strokeWidth:2,color:Colors.white)):const Icon(Icons.send_rounded)),
         ]),
       ]))),
     ])))),
   );
 }
}
