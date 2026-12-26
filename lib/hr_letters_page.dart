import 'dart:convert';
import 'smarthr_dialog_utils.dart';
import 'smarthr_error_messages.dart';
import 'corporate_module_ui.dart';
import 'phase19_theme.dart';
import 'smarthr_theme.dart';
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
  String? _sendingEmailId;
  String search='', filter='All';
  String? error;
  @override
  void initState(){super.initState(); load();}
  Future<void> load() async {
    if (!mounted) return;
    setState(() {busy=true; error=null;});
    try {
      final lettersFuture = () async {
        final targetId = widget.employeeId ?? (widget.admin ? null : db.auth.currentUser?.id);
        if (!widget.admin && targetId == null) return <Map<String, dynamic>>[];
        final all=<Map<String,dynamic>>[];
        for(var offset=0;;offset+=100){
          var q=db.from('hr_letters').select();
          if(targetId!=null) q=q.eq('employee_id',targetId);
          final page=await q.order('created_at',ascending:false).order('id').range(offset,offset+99);
          all.addAll(List<Map<String,dynamic>>.from(page)); if(page.length<100) break;
        }
        return all;
      }();
      final peopleFuture = () async {
        final p=<Map<String,dynamic>>[];
        if(widget.admin){for(var offset=0;;offset+=100){
          final page=await db.from('profiles').select('id,full_name,status,employee_records!employee_records_user_id_fkey(employee_code)').order('id').range(offset,offset+99);
          p.addAll(List<Map<String,dynamic>>.from(page)); if(page.length<100) break;
        }}
        return p;
      }();
      final settled = await Future.wait<List<Map<String,dynamic>>>([lettersFuture, peopleFuture]);
      if(mounted)setState((){letters=settled[0];people=settled[1];});
    }catch(e){if(mounted)setState(()=>error=smartHrErrorMessageOr(e,'Unable to load HR letters right now. Check your connection and try again.'));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  String person(String id){for(final p in people){if(p['id']==id){final r=p['employee_records']; final code=r is Map?r['employee_code']:null;return '${p['full_name'] ?? 'Employee'} ${code??''}';}}return 'Employee';}
  void message(String s){if(mounted)showSmartHrSnackBar(context,s);}

  String _extractEmailErrorMessage(Object error) {
    if (error is FunctionException) {
      if (error.status == 404) {
        return 'HR letter email service is temporarily unavailable. Contact your administrator.';
      }
      var details = error.details;
      if (details is String) {
        try {
          details = jsonDecode(details);
        } catch (_) {}
      }
      if (details is Map && details['message'] != null) {
        final code = details['code']?.toString().toUpperCase() ?? '';
        final m = details['message'].toString().trim();
        if (code == 'NOT_FOUND' || m.toLowerCase().contains('requested function was not found')) {
          return 'HR letter email service is temporarily unavailable. Contact your administrator.';
        }
        return smartHrErrorMessageOr(m, m);
      }
    }
    return 'Check employee email verification and email service settings.';
  }

  Future<String?> _sendLetterEmail(String letterId, {bool resend = false}) async {
    try {
      final res = await db.functions.invoke(
        'hr-letter-email',
        body: {'letter_id': letterId, 'resend': resend},
      );
      if (res.status >= 200 && res.status < 300) {
        return null;
      }
      final data = res.data;
      if (data is Map && data['message'] != null) {
        return data['message'].toString();
      }
      return 'Unable to deliver HR letter email.';
    } catch (e) {
      return _extractEmailErrorMessage(e);
    }
  }

  Future<void> _sendEmailForCard(Map<String, dynamic> letter) async {
    final letterId = letter['id']?.toString() ?? '';
    if (letterId.isEmpty || _sendingEmailId != null) return;
    setState(() => _sendingEmailId = letterId);
    try {
      final emailErr = await _sendLetterEmail(
        letterId,
        resend: letter['email_status'] == 'sent',
      );
      if (!mounted) return;
      await load();
      if (!mounted) return;
      if (emailErr == null) {
        message('HR letter emailed to employee with PDF attached.');
      } else {
        message('Email not sent: $emailErr');
      }
    } finally {
      if (mounted) setState(() => _sendingEmailId = null);
    }
  }

  String _isoDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> issue() async {
    final uid = db.auth.currentUser?.id;
    String? employee=widget.employeeId; String type=types.first;
    final subjectCtrl = TextEditingController();
    final reasonCtrl = TextEditingController();
    DateTime date=DateTime.now(); PlatformFile? file; String query=''; bool saving=false; String? failure;
    await showDialog<void>(context:context,barrierDismissible:false,builder:(ctx)=>StatefulBuilder(builder:(ctx,change)=>PopScope(canPop: !saving, child: AlertDialog(
      title:const SmartHrDialogHeader(icon:Icons.description_outlined,title:'Issue HR Letter',subtitle:'Attach PDF letter and email the employee'),
      content:SmartHrDialogWidth(maxWidth:500,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        TextField(decoration:const InputDecoration(labelText:'Search employee name / ID',prefixIcon:Icon(Icons.search)),onChanged:(v)=>change(()=>query=v.toLowerCase())),
        const SizedBox(height:12),
        DropdownButtonFormField<String>(isExpanded:true,initialValue:people.any((p)=>p['id'].toString()==employee)?employee:null,decoration:const InputDecoration(labelText:'Employee'),items:people.where((p)=>p['id']==employee||(p['status']=='active'&&person(p['id'].toString()).toLowerCase().contains(query))).map((p)=>DropdownMenuItem(value:p['id'].toString(),child:Text(person(p['id'].toString()),maxLines:1,overflow:TextOverflow.ellipsis))).toList(),onChanged:saving?null:(v)=>change(()=>employee=v)),
        const SizedBox(height:12),
        DropdownButtonFormField<String>(isExpanded:true,initialValue:type,decoration:const InputDecoration(labelText:'Letter type'),items:types.map((t)=>DropdownMenuItem(value:t,child:Text(t,maxLines:1,overflow:TextOverflow.ellipsis))).toList(),onChanged:saving?null:(v){if(v!=null)change(()=>type=v);}),
        const SizedBox(height:12),
        TextField(controller: subjectCtrl, decoration:const InputDecoration(labelText:'Subject *', helperText:'Minimum 1 character required'),maxLength:150),
        const SizedBox(height:12),
        TextField(controller: reasonCtrl, decoration:const InputDecoration(labelText:'Reason / remarks *', helperText:'Minimum 1 character required'),maxLines:3,maxLength:1000),
        const SizedBox(height:12),
        Row(children:[
          Expanded(child:OutlinedButton.icon(onPressed:saving?null:()async{final d=await showDatePicker(context:ctx,initialDate:date,firstDate:DateTime(2000),lastDate:DateTime(2100));if(d!=null&&ctx.mounted)change(()=>date=d);},icon:const Icon(Icons.calendar_today,size:18),label:Text(_isoDate(date)))),
          const SizedBox(width:10),
          Expanded(child:OutlinedButton.icon(onPressed:saving?null:()async{final r=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['pdf'],withData:true);if(r!=null&&r.files.isNotEmpty&&ctx.mounted)change(()=>file=r.files.first);},icon:Icon(file==null?Icons.upload_file:Icons.picture_as_pdf_rounded,size:18),label:Text(file?.name??'PDF (max 10 MB)',overflow:TextOverflow.ellipsis))),
        ]),
        if(failure!=null)...[const SizedBox(height:12),SmartHrDialogNotice(icon:Icons.error_outline_rounded,accent:Colors.red.shade700,text:failure!)],
      ]))),
      actions:[OutlinedButton(onPressed:saving?null:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton.icon(icon:const Icon(Icons.send_rounded,size:18),onPressed:saving?null:()async{
        if(uid==null){change(()=>failure='Session expired. Sign in again.');return;}
        final subjText = subjectCtrl.text.trim();
        final reasonText = reasonCtrl.text.trim();
        final bytes=file?.bytes; if(employee==null||subjText.isEmpty||reasonText.isEmpty||bytes==null||bytes.length>10485760||bytes.length<5||String.fromCharCodes(bytes.take(5))!='%PDF-'){change(()=>failure=employee==null?'Select an employee.':subjText.isEmpty?'Enter a subject.':reasonText.isEmpty?'Enter a reason or remarks.':'Choose a valid PDF under 10 MB.');return;}
        change((){saving=true;failure=null;});String? uploadedPath;try{final path='$employee/$uid/${DateTime.now().microsecondsSinceEpoch}.pdf';await db.storage.from('hr-letters').uploadBinary(path,bytes,fileOptions:const FileOptions(contentType:'application/pdf'));uploadedPath=path;final inserted=await db.from('hr_letters').insert({'employee_id':employee,'letter_type':type,'subject':subjText,'reason':reasonText,'issue_date':_isoDate(date),'pdf_path':path}).select('id').single();final emailErr=await _sendLetterEmail(inserted['id'].toString());if(ctx.mounted)Navigator.pop(ctx);await load();if(mounted){if(emailErr==null){message('HR letter issued and emailed with PDF attached.');}else{message('HR letter issued, but email failed: $emailErr');}}}catch(e){if(uploadedPath!=null){await db.storage.from('hr-letters').remove([uploadedPath]).catchError((_)=><FileObject>[]); }if(ctx.mounted)change((){saving=false;failure=smartHrErrorMessageOr(e,'Could not issue letter. Check connection and permissions.');});}
      },label:Text(saving?'Issuing…':'Issue Letter'))]))));
    smarthrDisposeLater([subjectCtrl, reasonCtrl]);
  }
  Future<void> action(Map<String,dynamic> l,String action) async {
    final replyCtrl = TextEditingController();
    String? dialogError;
    final isReply = action == 'reply';
    final isWithdraw = action == 'withdraw';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: SmartHrDialogHeader(
            icon: isReply ? Icons.edit_note_outlined : isWithdraw ? Icons.warning_amber_rounded : Icons.fact_check_outlined,
            accent: isWithdraw ? Colors.red.shade700 : const Color(0xFF0756B8),
            title: isReply ? 'Submit Explanation' : isWithdraw ? 'Withdraw HR Letter' : 'Acknowledge HR Letter',
            subtitle: '${l['letter_type'] ?? 'HR Letter'}',
          ),
          content: SmartHrDialogWidth(
            maxWidth: 440,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                SmartHrDialogInfoCard(
                  rows: [
                    ('Letter Type', '${l['letter_type'] ?? 'HR Letter'}'),
                    ('Subject', '${l['subject'] ?? '—'}'),
                  ],
                ),
                const SizedBox(height: 14),
                if (isReply)
                  TextField(
                    controller: replyCtrl,
                    maxLines: 4,
                    maxLength: 10000,
                    decoration: InputDecoration(
                      labelText: 'Your explanation *',
                      hintText: 'Enter your response to this letter',
                      helperText: 'Minimum 1 character required (max 10,000)',
                      errorText: dialogError,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (v) {
                      if (dialogError != null && v.trim().isNotEmpty) {
                        setDialogState(() => dialogError = null);
                      }
                    },
                  )
                else
                  SmartHrDialogNotice(
                    icon: isWithdraw ? Icons.warning_amber_rounded : Icons.verified_user_outlined,
                    accent: isWithdraw ? Colors.red.shade700 : const Color(0xFF0756B8),
                    text: isWithdraw
                        ? 'Withdraw this letter? It will remain visible in the employee audit history.'
                        : 'Confirm receipt of this letter. Acknowledging does not imply agreement with its contents.',
                  ),
              ]),
            ),
          ),
          actions: [
            OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton.icon(
              onPressed: () {
                if (isReply && replyCtrl.text.trim().isEmpty) {
                  setDialogState(() => dialogError = 'Please enter your explanation.');
                  return;
                }
                Navigator.pop(ctx, true);
              },
              icon: Icon(isReply ? Icons.send_outlined : isWithdraw ? Icons.undo_outlined : Icons.check_circle_outline, size: 18),
              label: Text(isReply ? 'Submit' : isWithdraw ? 'Withdraw letter' : 'Acknowledge'),
              style: isWithdraw ? FilledButton.styleFrom(backgroundColor: Colors.red.shade700) : null,
            ),
          ],
        ),
      ),
    );
    final replyText = replyCtrl.text.trim();
    smarthrDisposeLater([replyCtrl]);
    if(ok!=true||!mounted)return;try{await db.rpc('hr_letter_action',params:{'p_id':l['id'],'p_action':action,'p_reply':action=='reply'?replyText:null});await load();}catch(e){message(smartHrErrorMessageOr(e,'Unable to complete action. Please try again.'));}
  }
  Future<void> open(Map<String,dynamic> l)async{try{final url=await db.storage.from('hr-letters').createSignedUrl(l['pdf_path'].toString(),120);final uri=Uri.tryParse(url);if(uri==null||!uri.isScheme('https')||!await launchUrl(uri,mode:LaunchMode.externalApplication))message('Unable to open PDF.');}catch(e){message(smartHrErrorMessageOr(e,'Unable to open PDF. Please check your connection and try again.'));}}
  @override Widget build(BuildContext context) => Theme(data:phase19Theme(context),child:Builder(builder:buildContent));
 Widget buildContent(BuildContext context){
   final visible=letters.where((l)=>(filter=='All'||l['letter_type']==filter)&&('${l['subject']} ${l['reason']} ${widget.admin?person(l['employee_id'].toString()):''}'.toLowerCase().contains(search))).toList();
   const metricPalette = [Color(0xFF0756B8), Color(0xFF059669), Color(0xFFD97706), Color(0xFF7C3AED)];
   return Scaffold(appBar:AppBar(title:Text(widget.admin?'HR Letters':'My HR Letters'),actions:[IconButton(onPressed:busy?null:load,icon:const Icon(Icons.refresh)),if(widget.admin)IconButton(onPressed:busy?null:issue,icon:const Icon(Icons.add),tooltip:'Issue letter')]),floatingActionButton:widget.admin?FloatingActionButton.extended(onPressed:busy?null:issue,icon:const Icon(Icons.note_add_outlined),label:const Text('Issue letter')):null,body:busy?const SmartHrSkeletonLoader.page(rows:5,withMetrics:false):error!=null?Center(child:Padding(padding:const EdgeInsets.all(16),child:SmartHrErrorBanner(error!))):ListView(padding:const EdgeInsets.fromLTRB(16,16,16,84),children:[
    SmartHrSectionHeader(title:widget.admin?'HR Letters':'My HR Letters',subtitle:widget.admin?'Issue and track employee official letters (${letters.length} total)':'View and acknowledge your official HR letters',icon:Icons.description_outlined),const SizedBox(height:12),
    CorporateMetricStrip(items:[for(var i = 0; i < types.length; i++) CorporateMetricItem(types[i],'${letters.where((l)=>l['letter_type']==types[i]&&l['withdrawn_at']==null).length}',Icons.description_outlined,metricPalette[i % metricPalette.length])]),const SizedBox(height:12),
    SmartHrSearchFilterPanel(
      search: TextField(decoration:const InputDecoration(labelText:'Search letters / employee',prefixIcon:Icon(Icons.search)),onChanged:(v)=>setState(()=>search=v.toLowerCase())),
      filters: [
        DropdownButtonFormField<String>(isExpanded:true,initialValue:filter,decoration:const InputDecoration(labelText:'Letter type'),items:['All',...types].map((t)=>DropdownMenuItem(value:t,child:Text(t,maxLines:1,overflow:TextOverflow.ellipsis))).toList(),onChanged:(v)=>setState(()=>filter=v??'All')),
      ],
    ),
    const SizedBox(height:10),
    if(visible.isEmpty)const SmartHrEmptyCard(icon:Icons.description_outlined,title:'No letters found',subtitle:'Try another category or search filter.'),
    ...visible.map((l) {
      final letterId = l['id']?.toString() ?? '';
      final emailStatus = l['email_status']?.toString();
      final isSendingEmail = _sendingEmailId == letterId;
      final withdrawn = l['withdrawn_at'] != null;
      final acked = l['acknowledged_at'] != null;
      final stLabel = withdrawn ? 'Withdrawn' : acked ? 'Acknowledged' : 'Pending';
      final stColor = withdrawn ? const Color(0xFFDC2626) : acked ? const Color(0xFF059669) : const Color(0xFFD97706);
      final muted = SmartHrTheme.mutedInk(context);
      return Card(margin:const EdgeInsets.only(bottom:10),child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Container(
            padding:const EdgeInsets.all(9),
            decoration:BoxDecoration(color:stColor.withValues(alpha:.12),borderRadius:BorderRadius.circular(10)),
            child:Icon(Icons.description_outlined,color:stColor,size:20),
          ),
          const SizedBox(width:10),
          Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('${l['letter_type']} • ${l['subject']}',style:const TextStyle(fontWeight:FontWeight.w800,fontSize:15)),
            if(widget.admin) Padding(
              padding:const EdgeInsets.only(top:2),
              child:Text(person(l['employee_id'].toString()),style:TextStyle(fontSize:12.5,fontWeight:FontWeight.w600,color:muted)),
            ),
          ])),
          const SizedBox(width:8),
          SmartHrStatusPill(stLabel,color:stColor),
        ]),
        const SizedBox(height:10),
        Wrap(spacing:8,runSpacing:6,crossAxisAlignment:WrapCrossAlignment.center,children:[
          Text('Issued: ${l['issue_date']}',style:TextStyle(fontSize:12,color:muted)),
          if(widget.admin && !withdrawn && emailStatus != null)
            SmartHrStatusPill(
              'Email: ${emailStatus == 'sent' ? 'Sent' : emailStatus == 'failed' ? 'Failed' : emailStatus == 'sending' ? 'Sending...' : 'Pending'}',
              color: emailStatus == 'sent' ? const Color(0xFF059669) : emailStatus == 'failed' ? const Color(0xFFDC2626) : const Color(0xFF0756B8),
            ),
        ]),
        const SizedBox(height:6),
        Text('${l['reason']}',style:const TextStyle(height:1.4)),
        if(acked) Padding(padding:const EdgeInsets.only(top:4),child:Text('Received: ${l['acknowledged_at']}',style:TextStyle(fontSize:12,color:muted))),
        if(l['reply']!=null) Padding(padding:const EdgeInsets.only(top:4),child:Text('Explanation: ${l['reply']}',style:TextStyle(fontSize:12.5,color:muted))),
        const Divider(height:18),
        Wrap(spacing:8,runSpacing:4,children:[
          if(!withdrawn||widget.admin)TextButton.icon(onPressed:()=>open(l),icon:const Icon(Icons.picture_as_pdf_outlined,size:18),label:const Text('View PDF')),
          if(!withdrawn&&widget.admin)TextButton.icon(
            onPressed: _sendingEmailId != null ? null : () => _sendEmailForCard(l),
            icon: isSendingEmail
                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(emailStatus == 'sent' ? Icons.mark_email_read_outlined : Icons.mail_outline_rounded, size: 18),
            label: Text(isSendingEmail ? 'Sending email…' : (emailStatus == 'sent' ? 'Resend email' : 'Send email')),
          ),
          if(!withdrawn&&widget.admin)TextButton.icon(onPressed:()=>action(l,'withdraw'),icon:const Icon(Icons.undo_outlined,size:18),label:const Text('Withdraw')),
          if(!withdrawn&&!widget.admin&&!acked)FilledButton.tonalIcon(onPressed:()=>action(l,'acknowledge'),icon:const Icon(Icons.check_circle_outline,size:18),label:const Text('Acknowledge')),
          if(!withdrawn&&!widget.admin&&l['letter_type']==types[2]&&l['reply']==null)TextButton.icon(onPressed:()=>action(l,'reply'),icon:const Icon(Icons.reply_outlined,size:18),label:const Text('Reply')),
        ]),
      ])));
    })
  ]));}
}
