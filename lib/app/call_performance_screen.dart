import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/auth/app_role.dart';
import '../core/widgets/management_shell.dart';
import 'simple_desk.dart';

class CallPerformanceScreen extends StatefulWidget{
 const CallPerformanceScreen({super.key});
 @override State<CallPerformanceScreen> createState()=>_CallPerformanceScreenState();
}
class _CallPerformanceScreenState extends State<CallPerformanceScreen>{
 DateTime get today=>DateUtils.dateOnly(DateTime.now().toUtc().add(const Duration(hours:3)));
 late DateTime start=today,end=today;
 List<Rec> data=[];bool busy=false;String error='';int generation=0;
 @override void initState(){super.initState();load();}
 Future<void> load()async{
  final g=++generation;setState((){busy=true;error='';});
  try{
   final rows=await Supabase.instance.client.rpc('motus_call_performance',params:{'p_start':day(start),'p_end':day(end)}).timeout(const Duration(seconds:12));
   if(mounted&&generation==g)setState(()=>data=List<Rec>.from(rows));
  }catch(e){if(mounted&&generation==g)setState((){data=[];error='Rapor yüklenemedi. Yetkinizi kontrol edin.';});}
  finally{if(mounted&&generation==g)setState(()=>busy=false);}
 }
 void range(DateTime a,DateTime b){setState((){start=a;end=b;});load();}
 Future<void> custom()async{
  final r=await showDateRangePicker(context:context,firstDate:DateTime(2020),lastDate:today,initialDateRange:DateTimeRange(start:start,end:end));
  if(r!=null&&mounted)range(r.start,r.end);
 }
 int sum(String key)=>data.fold(0,(a,b)=>a+(b[key] as num? ??0).toInt());
 @override Widget build(BuildContext context)=>ManagementShell(role:AppRole.manager,title:'Sekreter arama performansı',actions:[IconButton(onPressed:busy?null:load,icon:const Icon(Icons.refresh))],child:ListView(padding:const EdgeInsets.all(18),children:[
  panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   line([button('Bugün',()=>range(today,today)),button('Bu hafta',()=>range(today.subtract(Duration(days:today.weekday-1)),today)),button('Bu ay',()=>range(DateTime(today.year,today.month),today)),OutlinedButton.icon(onPressed:custom,icon:const Icon(Icons.calendar_month),label:Text('${stamp(day(start))} – ${stamp(day(end))}'))]),
   const SizedBox(height:10),const Text('Arama sayısı yalnızca sonuç kaydı bulunan görüşmelerden hesaplanır. Sadece not ve arama başlatma kayıtları sayılmaz.'),
  ])),
  if(busy)const LinearProgressIndicator(),
  if(error.isNotEmpty)panel(Text(error)),
  if(error.isEmpty)...[
   stats(['Arama','Görüşme','Cevapsız','İleri tarihli','Alınan iş'],busy&&data.isEmpty?[]:[sum('calls'),sum('conversations'),sum('missed'),sum('future'),sum('jobs')],null),
   panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[heading('Personel bazında'),const SizedBox(height:12),
    deskGrid(['Sekreter','Arama','Görüşme','Cevapsız','İleri tarihli','Farklı müşteri','Alınan iş','İş / görüşme'],[200,90,100,100,100,120,100,120],data.map((r)=><Widget>[
     deskPerson(r['name'].toString()),deskText(r['calls']),deskText(r['conversations']),deskText(r['missed']),deskText(r['future']),deskText(r['customers']),deskText(r['jobs']),
     deskText((r['conversations'] as num? ??0)==0?'—':NumberFormat.decimalPattern('tr_TR').format((r['jobs'] as num)*100/(r['conversations'] as num))+'%',bold:true)
    ]).toList(),busy:busy),
    const SizedBox(height:8),const Text('İş / görüşme oranı aynı tarih aralığındaki alınan işler ve görüşmelerdir; tek tek müşteri dönüşümü değildir.',style:TextStyle(color:Colors.blueGrey,fontSize:12))
   ]))
  ]
 ]));
}

