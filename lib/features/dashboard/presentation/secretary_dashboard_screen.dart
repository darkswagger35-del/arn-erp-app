import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../app/simple_desk.dart';
import '../../../core/auth/app_role.dart';
import '../../../core/auth/auth_provider.dart';
import '../../../core/widgets/management_shell.dart';

class SecretaryDashboardScreen extends ConsumerStatefulWidget{
 const SecretaryDashboardScreen({super.key});
 @override ConsumerState<SecretaryDashboardScreen> createState()=>_SecretaryDashboardState();
}
class _SecretaryDashboardState extends ConsumerState<SecretaryDashboardScreen>{
 final db=Supabase.instance.client;
 List<int> counts=[];List<Rec> jobs=[];
 bool busy=false;String error='';int generation=0;
 static const labels=['Tüm müşteriler','Bugün aranacak','Geciken','Bakımı yaklaşan','Cevapsız','İleri tarihli','Kara liste','Kapandı'];
 @override void initState(){super.initState();load();}
 Future<void> load()async{
  final g=++generation;setState((){busy=true;error='';});
  try{
   final r=await Future.wait<dynamic>([
    db.rpc('motus_workspace_directory',params:{'p':{'q':'','product':'','state':'','region':'','offset':0}}),
    db.from('motus_workspace_job_pool').select('id,customer_id,full_name,phone,district,product,planned_date,staff,technician,status').inFilter('status',['pending','approved','assigned','in_progress','deferred']).order('planned_date').limit(12)
   ]).timeout(const Duration(seconds:12));
   if(mounted&&generation==g)setState((){counts=List<int>.from(r[0]['counts']);jobs=List<Rec>.from(r[1]);});
  }catch(e){if(mounted&&generation==g)setState(()=>error='Veriler yüklenemedi. Yeniden deneyin.');}
  finally{if(mounted&&generation==g)setState(()=>busy=false);}
 }
 @override Widget build(BuildContext context){
  final name=ref.watch(authControllerProvider).profile?.fullName??'Sekreter';
  return ManagementShell(role:AppRole.secretary,title:'Merhaba, $name',actions:[IconButton(onPressed:busy?null:load,icon:const Icon(Icons.refresh))],child:ListView(padding:const EdgeInsets.all(18),children:[
   if(busy)const LinearProgressIndicator(),
   if(error.isNotEmpty)panel(TextButton(onPressed:load,child:Text(error))),
   stats(labels,counts,(i)=>context.go('/secretary/customers?group=${Uri.encodeComponent(i==0?'':labels[i])}')),
   panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[heading('Hızlı işlemler'),const SizedBox(height:10),line([button('+ Yeni müşteri / iş al',()=>context.push('/secretary/customers/new')),button('Müşteriler',()=>context.go('/secretary/customers')),button('Alınan işler',()=>context.go('/secretary/service-requests'))])])),
   panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[Expanded(child:heading('Açık işler')),TextButton(onPressed:()=>context.go('/secretary/service-requests'),child:const Text('Tüm işler →'))]),deskGrid(['Müşteri','Telefon','Bölge','Randevu','Ürün','İşi alan','Teknisyen',''],[190,140,115,115,145,130,130,90],jobs.map((j)=><Widget>[
    deskPerson(j['full_name'].toString()),deskPhone(j['phone'],whatsapp:false),deskText(j['district']),deskText(stamp(j['planned_date'])),deskText(j['product']),deskText(j['staff']),deskText(j['technician']??'Atanmadı'),deskDetail(()=>context.push('/secretary/customers/${j['customer_id']}'))
   ]).toList(),busy:busy)]))
  ]));
 }
}
