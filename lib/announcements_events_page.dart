import 'smarthr_dialog_utils.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'smarthr_error_messages.dart';

class AnnouncementsEventsPage extends StatefulWidget {
  const AnnouncementsEventsPage({super.key, required this.admin});
  final bool admin;
  @override State<AnnouncementsEventsPage> createState() => _AnnouncementsEventsPageState();
}

class _AnnouncementsEventsPageState extends State<AnnouncementsEventsPage> {
  final db = Supabase.instance.client;
  List<Map<String,dynamic>> items = [], branches = [], departments = [];
  bool loading = true, saving = false;
  String? error;
  @override void initState(){ super.initState(); refresh(); }

  Future<void> refresh() async {
    if(mounted)setState(()=>loading=true);
    try {
      final results = await Future.wait<dynamic>([
        db.from('company_announcements').select('id,title,message,item_type,event_date,event_time,venue,target_type,created_at').eq('is_published',true).order('created_at',ascending:false).limit(100),
        if (widget.admin) db.from('branches').select('id,name').eq('active',true).order('name'),
        if (widget.admin) db.from('departments').select('id,name').eq('active',true).order('name'),
      ]);
      final rows = results[0] as List;
      if (widget.admin) {
        branches = List<Map<String,dynamic>>.from(results[1] as List);
        departments = List<Map<String,dynamic>>.from(results[2] as List);
      }
      if(mounted)setState(()=>items=List<Map<String,dynamic>>.from(rows));
    } catch(e){ if(mounted)setState(()=>error='Unable to load announcements. ${smartHrErrorMessage(e)}'); }
    finally{if(mounted)setState(()=>loading=false);}
  }

  String dateLabel(dynamic value){ final d=DateTime.tryParse('$value')?.toLocal(); return d==null?'': '${d.day.toString().padLeft(2,'0')}/${d.month.toString().padLeft(2,'0')}/${d.year}'; }
  Future<void> createItem() async {
    final title=TextEditingController(), message=TextEditingController(), venue=TextEditingController();
    String type='announcement', target='all'; String? branchId, departmentId; DateTime date=DateTime.now(); TimeOfDay time=TimeOfDay.now(); String? failure;
    bool publishing = false;
    await showDialog<void>(context:context,barrierDismissible:false,builder:(ctx)=>StatefulBuilder(builder:(ctx,change)=>AlertDialog(
      title:const Row(children:[Icon(Icons.campaign_outlined,color:Color(0xFF0756B8)),SizedBox(width:10),Expanded(child:Text('Create announcement / event'))]),
      content:SizedBox(width:520,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        DropdownButtonFormField<String>(initialValue:type,decoration:const InputDecoration(labelText:'Type'),items:const [DropdownMenuItem(value:'announcement',child:Text('Announcement')),DropdownMenuItem(value:'event',child:Text('Event'))],onChanged:publishing?null:(v)=>change(()=>type=v??'announcement')),
        TextField(controller:title,decoration:const InputDecoration(labelText:'Title *',hintText:'Enter a clear title'),maxLength:120),
        TextField(controller:message,decoration:const InputDecoration(labelText:'Message *'),maxLines:4,maxLength:1000),
        if(type=='event')...[
          ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.calendar_today_outlined),title:const Text('Event date'),subtitle:Text(dateLabel(date.toIso8601String())),onTap:()async{final d=await showDatePicker(context:ctx,initialDate:date,firstDate:DateTime.now().subtract(const Duration(days:1)),lastDate:DateTime(2100));if(d!=null&&ctx.mounted)change(()=>date=d);}),
          ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.access_time),title:const Text('Event time'),subtitle:Text(time.format(ctx)),onTap:()async{final t=await showTimePicker(context:ctx,initialTime:time);if(t!=null&&ctx.mounted)change(()=>time=t);}),
          TextField(controller:venue,decoration:const InputDecoration(labelText:'Venue / meeting link (optional)')),
        ],
        const SizedBox(height:8),DropdownButtonFormField<String>(initialValue:target,decoration:const InputDecoration(labelText:'Send to'),items:const [DropdownMenuItem(value:'all',child:Text('All active employees')),DropdownMenuItem(value:'branch',child:Text('Selected branch')),DropdownMenuItem(value:'department',child:Text('Selected department'))],onChanged:publishing?null:(v)=>change(()=>target=v??'all')),
        if(target=='branch')DropdownButtonFormField<String>(initialValue:branchId,decoration:const InputDecoration(labelText:'Branch'),items:branches.map((b)=>DropdownMenuItem(value:'${b['id']}',child:Text('${b['name']}'))).toList(),onChanged:publishing?null:(v)=>change(()=>branchId=v)),
        if(target=='department')DropdownButtonFormField<String>(initialValue:departmentId,decoration:const InputDecoration(labelText:'Department'),items:departments.map((d)=>DropdownMenuItem(value:'${d['id']}',child:Text('${d['name']}'))).toList(),onChanged:publishing?null:(v)=>change(()=>departmentId=v)),
        if(failure!=null)Padding(padding:const EdgeInsets.only(top:8),child:Text(failure!,style:const TextStyle(color:Colors.red))),
      ]))),
      actions:[TextButton(onPressed:publishing?null:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton.icon(onPressed:publishing?null:()async{
        if(title.text.trim().isEmpty||message.text.trim().isEmpty){change(()=>failure='Enter both title and message.');return;}
        if(target=='branch'&&branchId==null){change(()=>failure='Select a branch.');return;}
        if(target=='department'&&departmentId==null){change(()=>failure='Select a department.');return;}
        change((){publishing=true;failure=null;});
        try{
          await db.from('company_announcements').insert({'title':title.text.trim(),'message':message.text.trim(),'item_type':type,'event_date':type=='event'?date.toIso8601String().substring(0,10):null,'event_time':type=='event'?'${time.hour.toString().padLeft(2,'0')}:${time.minute.toString().padLeft(2,'0')}:00':null,'venue':type=='event'?venue.text.trim():null,'target_type':target,'branch_id':target=='branch'?branchId:null,'department_id':target=='department'?departmentId:null,'is_published':true});
          if(ctx.mounted)Navigator.pop(ctx); await refresh(); if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Published. Notifications sent to the selected audience.')));
        }catch(e){if(ctx.mounted)change((){publishing=false;failure='Could not publish. ${smartHrErrorMessage(e)}';});}
      },icon:publishing?const SizedBox(width:16,height:16,child:CircularProgressIndicator(strokeWidth:2)):const Icon(Icons.send_rounded),label:Text(publishing?'Publishing…':'Publish'))]
    )));
    smarthrDisposeLater([title,message,venue]);
  }

 
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Announcements & Events'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: loading ? null : refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
          if (widget.admin)
            IconButton(
              tooltip: 'Create',
              onPressed: loading ? null : createItem,
              icon: const Icon(Icons.add_rounded),
            ),
        ],
      ),
      floatingActionButton: widget.admin
          ? FloatingActionButton.extended(
              onPressed: loading ? null : createItem,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Create'),
            )
          : null,
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      error!,
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: refresh,
                  child: items.isEmpty
                      ? ListView(
                          children: const [
                            SizedBox(height: 90),
                            Icon(
                              Icons.campaign_outlined,
                              size: 54,
                              color: Colors.blueGrey,
                            ),
                            SizedBox(height: 12),
                            Center(
                              child: Text(
                                'No announcements or events yet.',
                              ),
                            ),
                          ],
                        )
                      : ListView(
                          padding: const EdgeInsets.all(16),
                          children: [
                            Container(
                              padding: const EdgeInsets.all(18),
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                  colors: [
                                    Color(0xFF123B78),
                                    Color(0xFF168BD5),
                                  ],
                                ),
                                borderRadius: BorderRadius.circular(18),
                              ),
                              child: const Row(
                                children: [
                                  Icon(
                                    Icons.campaign_rounded,
                                    color: Colors.white,
                                    size: 36,
                                  ),
                                  SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Company updates',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w800,
                                            fontSize: 18,
                                          ),
                                        ),
                                        Text(
                                          'Important announcements and upcoming events',
                                          style: TextStyle(
                                            color: Colors.white70,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                            ...items.map((a) {
                              final event = a['item_type'] == 'event';
                              final dt = a['event_date'];

                              return Card(
                                child: Padding(
                                  padding: const EdgeInsets.all(15),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Icon(
                                            event
                                                ? Icons.event_available_rounded
                                                : Icons.campaign_outlined,
                                            color: const Color(0xFF1769C2),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            event
                                                ? 'EVENT'
                                                : 'ANNOUNCEMENT',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w800,
                                              color: Color(0xFF1769C2),
                                              fontSize: 11,
                                            ),
                                          ),
                                          const Spacer(),
                                          Text(
                                            dateLabel(a['created_at']),
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall,
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      Text(
                                        '${a['title']}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.w800,
                                            ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text('${a['message']}'),
                                      if (event && dt != null) ...[
                                        const Divider(height: 20),
                                        Wrap(
                                          spacing: 16,
                                          runSpacing: 8,
                                          children: [
                                            Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                const Icon(
                                                  Icons.calendar_today_outlined,
                                                  size: 17,
                                                ),
                                                const SizedBox(width: 6),
                                                Text(dateLabel(dt)),
                                              ],
                                            ),
                                            if (a['event_time'] != null)
                                              Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  const Icon(
                                                    Icons.access_time,
                                                    size: 17,
                                                  ),
                                                  const SizedBox(width: 6),
                                                  Text('${a['event_time']}'),
                                                ],
                                              ),
                                            if (a['venue'] != null &&
                                                '${a['venue']}'.isNotEmpty)
                                              Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  const Icon(
                                                    Icons.location_on_outlined,
                                                    size: 17,
                                                  ),
                                                  const SizedBox(width: 6),
                                                  Text('${a['venue']}'),
                                                ],
                                              ),
                                          ],
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              );
                            }),
                          ],
                        ),
                ),
    );
  }
}