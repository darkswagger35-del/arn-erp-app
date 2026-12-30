import 'job_result_screen.dart';
import 'note_text.dart';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:excel/excel.dart' as xl;
import 'package:file_picker/file_picker.dart';
import '../core/auth/app_role.dart';
import '../core/widgets/management_shell.dart';

typedef Rec = Map<String,dynamic>;
const blue=Color(0xff1764d8), ink=Color(0xff122e49);
String day(DateTime d)=>DateFormat('yyyy-MM-dd').format(d);
DateTime deskToday()=>DateUtils.dateOnly(DateTime.now().toUtc().add(const Duration(hours:3)));
String stamp(dynamic x)=>x==null?'—':DateFormat('dd.MM.yyyy').format(DateTime.parse(x.toString()).isUtc?DateTime.parse(x.toString()).toUtc().add(const Duration(hours:3)):DateTime.parse(x.toString()));
String digits(dynamic x)=>x.toString().replaceAll(RegExp('[^0-9]'),'');
String phone(dynamic x){
 final n=digits(x); if(n.length<10)return x?.toString()??'—';
 final p=n.substring(n.length-10);return '${p.substring(0,3)}-${p.substring(3,6)}-${p.substring(6)}';
}
const types={'maintenance':'Bakım','filter_change':'Filtre değişimi','new_installation':'Montaj','fault':'Arıza','repair':'Onarım','service':'Servis','other':'Diğer'};
Widget panel(Widget child)=>Container(width:double.infinity,padding:const EdgeInsets.all(16),margin:const EdgeInsets.only(bottom:14),decoration:BoxDecoration(color:Colors.white,border:Border.all(color:const Color(0xffdce6f2)),borderRadius:BorderRadius.circular(15)),child:child);
Widget heading(String s)=>Text(s,style:const TextStyle(fontWeight:FontWeight.w900,fontSize:17,color:ink));
Widget button(String s,VoidCallback? fn)=>FilledButton(onPressed:fn,style:FilledButton.styleFrom(backgroundColor:blue,foregroundColor:Colors.white,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(9))),child:Text(s));
Widget field(String label,Widget w,[double width=185])=>SizedBox(width:width,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(label,style:const TextStyle(fontSize:13,fontWeight:FontWeight.w700,color:ink)),const SizedBox(height:5),w]));
const dec=InputDecoration(isDense:true,border:OutlineInputBorder(),contentPadding:EdgeInsets.symmetric(horizontal:10,vertical:13),filled:true,fillColor:Color(0xfff9fbfe));
Widget pick(String label,String v,Iterable<String> values,ValueChanged<String> change,{double width=165,String empty='Tümü',Map<String,String>? names})=>field(label,DropdownButtonFormField<String>(key:ValueKey('$label-$v'),value:v,isExpanded:true,decoration:dec,items:{'',...values}.map((e)=>DropdownMenuItem(value:e,child:Text(e==''?empty:names?[e]??e,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:14,color:ink)))).toList(),onChanged:(x)=>change(x??'')),width);
Widget line(List<Widget> children)=>Wrap(spacing:10,runSpacing:12,crossAxisAlignment:WrapCrossAlignment.end,children:children);
Widget stats(List<String> labels,List<int> values,void Function(int)? tap)=>LayoutBuilder(builder:(ctx,c){
 final n=c.maxWidth>1550?labels.length:c.maxWidth>1100?(labels.length>6?4:labels.length):c.maxWidth>610?3:2;
 final palette=<String,(Color,Color,IconData)>{
  'Tüm müşteriler':(const Color(0xff0aaae4),blue,Icons.people),
  'Bugün aranacak':(const Color(0xff16a9c3),const Color(0xff087d9c),Icons.phone_in_talk),
  'Geciken':(const Color(0xffea8d48),const Color(0xffbd501b),Icons.warning_amber_rounded),
  'Bakımı yaklaşan':(const Color(0xff38bba6),const Color(0xff008564),Icons.build_circle_outlined),
  'Cevapsız':(const Color(0xffa56fec),const Color(0xff7443ce),Icons.phone_missed),
  'İleri tarihli':(const Color(0xff7299ee),const Color(0xff4254c8),Icons.event),
  'Kara liste':(const Color(0xffc86b77),const Color(0xffa43a4a),Icons.block),
  'Kapandı':(const Color(0xff8e9aaa),const Color(0xff576577),Icons.check_circle_outline),
  'Toplam iş':(const Color(0xff0aaae4),blue,Icons.assignment_outlined),
  'Bekliyor':(const Color(0xffffad10),const Color(0xffcc650e),Icons.schedule),
  'Yapıldı':(const Color(0xff18b978),const Color(0xff008564),Icons.check_circle),
  'Yapılmadı':(const Color(0xffd98086),const Color(0xffa43a4a),Icons.cancel_outlined),
  'Arama':(const Color(0xff0aaae4),blue,Icons.phone),
  'Görüşme':(const Color(0xff18b978),const Color(0xff008564),Icons.forum),
  'Alınan iş':(const Color(0xffffad10),const Color(0xffcc650e),Icons.assignment),
  'Tehir':(const Color(0xffb24df4),const Color(0xff7443ce),Icons.event_repeat),
 };
 return Padding(padding:const EdgeInsets.only(bottom:14),child:Wrap(spacing:10,runSpacing:10,children:List.generate(labels.length,(i){
 final colors=palette[labels[i]]??(const Color(0xff0aaae4),blue,Icons.bar_chart);
 return InkWell(onTap:tap==null?null:()=>tap(i),child:Container(
  width:(c.maxWidth-10*(n-1))/n,padding:const EdgeInsets.symmetric(horizontal:14,vertical:16),
  decoration:BoxDecoration(borderRadius:BorderRadius.circular(14),gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:[colors.$1,colors.$2])),
  child:Row(children:[CircleAvatar(radius:18,backgroundColor:Colors.white24,child:Icon(colors.$3,color:Colors.white,size:18)),const SizedBox(width:10),
   Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(labels[i],style:const TextStyle(color:Colors.white,fontSize:12,fontWeight:FontWeight.w700)),
    Text(values.length<=i?'…':NumberFormat.decimalPattern('tr_TR').format(values[i]),style:const TextStyle(color:Colors.white,fontSize:23,fontWeight:FontWeight.w900))
   ]))
  ])
 ));
 })));
});
Widget deskText(dynamic value,{int lines=3,bool bold=false,Color color=ink}) =>
 Text(value?.toString().trim().isNotEmpty==true?value.toString():'—',maxLines:lines,overflow:TextOverflow.ellipsis,
 style:TextStyle(fontSize:14,height:1.32,color:color,fontWeight:bold?FontWeight.w700:FontWeight.w400));
Widget deskBadge(String label,Color color)=>Container(
 padding:const EdgeInsets.symmetric(horizontal:9,vertical:5),
 decoration:BoxDecoration(color:color.withAlpha(23),borderRadius:BorderRadius.circular(8)),
 child:Text(label,style:TextStyle(color:color,fontWeight:FontWeight.w700,fontSize:12)));
Widget deskPerson(String name,{String? category,VoidCallback? onTap}) {
 final initials=name.trim().split(RegExp(r'\s+')).where((w)=>w.isNotEmpty).take(2).map((w)=>w[0].toUpperCase()).join();
 return InkWell(onTap:onTap,borderRadius:BorderRadius.circular(8),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
 Row(children:[CircleAvatar(radius:15,backgroundColor:const Color(0xffdef5ee),child:Text(initials,style:const TextStyle(fontSize:11,color:Color(0xff00785b),fontWeight:FontWeight.w900))),
 const SizedBox(width:8),Expanded(child:deskText(name,bold:true))]),
 if(category!=null)Padding(padding:const EdgeInsets.only(top:7),child:deskBadge(category,blue))]));
}
Widget deskPhone(dynamic raw,{bool enabled=true,bool whatsapp=true}){
 final number=phone(raw),n=digits(number),valid=enabled&&n.length==10;
 return Wrap(spacing:5,runSpacing:5,crossAxisAlignment:WrapCrossAlignment.center,children:[
 TextButton.icon(style:TextButton.styleFrom(backgroundColor:const Color(0xffe4f8fa),foregroundColor:const Color(0xff007b87),padding:const EdgeInsets.symmetric(horizontal:7)),onPressed:valid?()=>launchUrl(Uri.parse('tel:+90$n')):null,icon:const Icon(Icons.call,size:15),label:Text(number,style:const TextStyle(fontWeight:FontWeight.w800,fontSize:14))),
 if(whatsapp&&enabled)FilledButton(style:FilledButton.styleFrom(backgroundColor:const Color(0xff087951),foregroundColor:Colors.white,padding:const EdgeInsets.symmetric(horizontal:9),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(8))),onPressed:valid?()=>launchUrl(Uri.parse('https://wa.me/90$n')):null,child:const Text('WhatsApp',style:TextStyle(fontWeight:FontWeight.bold,fontSize:12)))]);
}
Widget deskDetail(VoidCallback? onTap)=>OutlinedButton(style:OutlinedButton.styleFrom(padding:const EdgeInsets.symmetric(horizontal:9),foregroundColor:blue),onPressed:onTap,child:const Text('Detay →',style:TextStyle(fontSize:13,fontWeight:FontWeight.w600)));
Widget deskGrid(List<String> titles,List<double> widths,List<List<Widget>> cells,{bool busy=false}){
 if(cells.isEmpty)return Padding(padding:const EdgeInsets.all(26),child:Text(busy?'Yükleniyor…':'Kayıt bulunamadı.'));
 return LayoutBuilder(builder:(context,c){
 final min=widths.fold<double>(0,(a,b)=>a+b);
 Widget row(List<Widget> values,int index)=>Container(
 constraints:BoxConstraints(minHeight:index<0?42:70),
 decoration:BoxDecoration(color:index<0?const Color(0xffe9f1fc):index.isEven?Colors.white:const Color(0xfff4f8fc),border:const Border(bottom:BorderSide(color:Color(0xffe6edf5)))),
 child:Row(children:List.generate(values.length,(i)=>SizedBox(width:widths[i]*(c.maxWidth>min?c.maxWidth/min:1),child:Padding(padding:const EdgeInsets.symmetric(vertical:10,horizontal:8),child:values[i])))));
 return SingleChildScrollView(scrollDirection:Axis.horizontal,child:Column(children:[row(titles.map((e)=>deskText(e,bold:true,lines:2)).toList(),-1),for(int i=0;i<cells.length;i++)row(cells[i],i)]));
 });
}
bool deskSearch(String query,Iterable<dynamic> values) {
 final q=query.trim().toLowerCase();
 if(q.isEmpty)return true;
 if(values.map((v)=>v?.toString()??'').join(' ').toLowerCase().contains(q))return true;
 final n=digits(q);
 return n.length>=3&&RegExp(r'^[+0-9\s().-]+$').hasMatch(q)&&values.any((v)=>digits(v).contains(n.startsWith('0')&&n.length==11?n.substring(1):n));
}
class SimpleDesk extends StatefulWidget{
 const SimpleDesk({super.key,required this.role,this.mode='customers',this.customerId,this.initialGroup=''});
 final AppRole role;final String mode;final String? customerId;final String initialGroup;
 @override State<SimpleDesk> createState()=>_Desk();
}
class _Desk extends State<SimpleDesk>{
 final db=Supabase.instance.client;
 String get prefix=>widget.role==AppRole.secretary?'/secretary':'/manager';
 final search=TextEditingController(), product=TextEditingController();
 List<Rec> rows=[],products=[],staff=[];List<int> counts=[];List<String> regions=[];
 int page=0,total=0,gen=0;bool busy=false,saving=false,assign=false,job=true;
 List<String> catalog=[];
 String state='',region='',person='',techFilter='',dateKind='Randevu günü',error='';
 DateTime? start,end;DateTime date=DateTime.now();
 final data=List.generate(9,(_)=>TextEditingController());
 final ids=List.filled(4,'');String service='maintenance';
 bool get jobs=>widget.mode=='jobs';
 bool get intake=>widget.mode=='new';
 @override void initState(){super.initState();if(jobs){start=end=deskToday();}else if(!intake)state=widget.initialGroup;load();}
 @override void dispose(){for(final c in [search,product,...data]){c.dispose();}super.dispose();}
 void msg(String t){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(t)));}
 Future<void> load()async{
 final g=++gen;setState((){busy=true;error='';});
 try{
 if(intake){
 final list=await db.from('products').select('id,name').eq('is_active',true).order('name').timeout(const Duration(seconds:10));
 if(!mounted)return;products=list;
 }else if(jobs){
 final results=await Future.wait<dynamic>([allJobs(),db.rpc('motus_technicians')]).timeout(const Duration(seconds:14));
 if(!mounted||g!=gen)return; rows=results[0];staff=List<Rec>.from(results[1]);
 catalog=rows.map(jobName).toSet().toList()..sort();
 regions=rows.map((e)=>e['district']?.toString()??'').where((e)=>e.isNotEmpty).toSet().toList()..sort();
 }else{
 final r=await db.rpc('motus_workspace_directory',params:{'p':{'q':search.text.trim(),'product':product.text.trim(),'state':state,'region':region,'start':start==null?null:day(start!),'end':end==null?null:day(end!),'offset':page*50}}).timeout(const Duration(seconds:12));
 if(!mounted||g!=gen)return;
 catalog=List<String>.from(r['catalog']??[]);rows=List<Rec>.from(r['rows']??[]);counts=List<int>.from(r['counts']);total=r['total'];regions=List<String>.from(r['regions']??[]);
 }
 }catch(e){if(mounted&&g==gen)error='Kayıtlar yüklenemedi. ${e is PostgrestException?e.code??'':e.runtimeType}';}
 finally{if(mounted&&g==gen)setState(()=>busy=false);}
 }
 Future<List<Rec>> allJobs()async{
 final all=<Rec>[];
 while(true){
 final part=await db.from('motus_workspace_job_pool').select().order('planned_date',ascending:false).order('id').range(all.length,all.length+499);
 all.addAll(part);if(part.length<500)return all;
 }
 }
 void reset(){search.clear();product.clear();region=state=person=techFilter='';start=end=jobs?deskToday():null;page=0;dateKind='Randevu günü';}
 void filter(){page=0;if(jobs){setState((){});}else{load();}}
 Widget calendar(String label,DateTime? value,ValueChanged<DateTime> change)=>field(label,OutlinedButton.icon(onPressed:()async{
 final d=await showDatePicker(context:context,initialDate:value??DateTime.now(),firstDate:DateTime(1990),lastDate:DateTime(2100));if(d!=null&&mounted)setState(()=>change(d));},icon:const Icon(Icons.calendar_month,size:17),label:Text(value==null?'Tarih seç':stamp(day(value)))),155);
 Widget input(String label,TextEditingController c,[double w=200])=>field(label,TextField(controller:c,decoration:dec,onSubmitted:intake?null:(_)=>filter()),w);
 Future<void> open(String id)async{await context.push('$prefix/customers/$id');if(mounted)load();}
 @override Widget build(BuildContext context)=>ManagementShell(role:widget.role,title:intake?'Yeni müşteri / İş al':jobs?'Alınan işler':'Müşteriler',
 actions:[if(!intake)...[if(jobs)button('+ Yeni müşteri',()=>context.push('$prefix/customers/new')),IconButton(onPressed:busy?null:load,icon:const Icon(Icons.refresh))]],
 child:ListView(padding:const EdgeInsets.all(18),children:[
 if(busy)const LinearProgressIndicator(),
 if(error.isNotEmpty)panel(TextButton(onPressed:load,child:Text('$error Tekrar dene'))),
 if(intake)form() else if(jobs)pool() else directory()
 ]));
 Widget badge(String label,Color color)=>Container(padding:const EdgeInsets.symmetric(horizontal:7,vertical:4),decoration:BoxDecoration(color:color.withAlpha(22),borderRadius:BorderRadius.circular(8)),child:Text(label,style:TextStyle(color:color,fontWeight:FontWeight.w700,fontSize:11)));
 Widget directory(){
 const labels=['Tüm müşteriler','Bugün aranacak','Geciken','Bakımı yaklaşan','Cevapsız','İleri tarihli','Kara liste','Kapandı'];
 return Column(children:[
 stats(labels,counts,(i){reset();state=i==0?'':labels[i];filter();}),
 panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
 line([heading('Müşteri arama ve filtreleme'),button('+ Yeni müşteri',()=>context.push('$prefix/customers/new')),TextButton(onPressed:()=>context.push('$prefix/customers/historical'),child:const Text('Eski müşteri kaydı')),if(widget.role==AppRole.manager)TextButton(onPressed:()=>context.go('/manager/excel-transfer'),child:const Text('Excel aktar'))]),
 const SizedBox(height:12),line([input('Müşteri adı / telefon / not',search,235),pick('Bölge',region,regions,(v)=>region=v),pick('Ürün / işlem',product.text,catalog,(v)=>product.text=v,width:185),calendar('Son işlem başlangıcı',start,(v)=>start=v),calendar('Son işlem bitişi',end,(v)=>end=v),pick('Durum',state,['Aktif','Randevu var','Görüşüldü',...labels.skip(1)],(v)=>setState(()=>state=v),width:185),button('Filtrele',filter),TextButton(onPressed:(){reset();filter();},child:const Text('Sıfırla'))])
 ])),
 panel(Column(children:[Row(children:[heading(state.isEmpty?'Müşteri listesi':state),const SizedBox(width:7),badge('$total kayıt',ink),const Spacer(),IconButton(onPressed:page>0&&!busy?(){page--;load();}:null,icon:const Icon(Icons.chevron_left)),Text('${page+1}'),IconButton(onPressed:!busy&&(page+1)*50<total?(){page++;load();}:null,icon:const Icon(Icons.chevron_right))]),
 grid(['Müşteri','Telefon','Bölge','Son ürün / işlem','Son işlem','Arama tarihi','Son not / arayan','Durum',''],[175,230,95,175,96,105,185,147,92],rows.map((r){
 final n=phone(r['phone']);final enabled=r['is_active']==true&&r['blocked']!=true&&digits(n).length==10;
 final name=r['full_name'].toString();
 final blocked=r['blocked']==true;
 final label=blocked?r['reason']??'Kara liste':r['state']=='Aktif'&&r['due']!=null?'Bakım tarihi bekleniyor':r['state'];
 final note=visibleNote(r['note']);
 final who=firstName(r['author_name']);
 return <Widget>[
 deskPerson(name,onTap:()=>open(r['id'])),
 deskPhone(r['phone'],enabled:enabled,whatsapp:!blocked&&r['is_active']==true),
 txt(r['district']),txt(r['product']),txt(stamp(r['performed_at'])),txt(stamp(r['due'])),Tooltip(message:note,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[txt(note),if(who.isNotEmpty)Text(who,style:const TextStyle(color:Colors.blueGrey,fontSize:12))])),Align(alignment:Alignment.centerLeft,child:deskBadge(label,blocked?Colors.red.shade800:switch(r['state']){'Geciken'=>Colors.red.shade800,'Bugün aranacak'=>Colors.orange.shade900,'İleri tarihli'=>blue,'Cevapsız'=>Colors.deepPurple,'Randevu var'=>Colors.teal,_=>ink})),deskDetail(()=>open(r['id']))];
 }).toList())]))]);
 }
 Widget txt(dynamic v)=>deskText(v);
 Widget grid(List<String> titles,List<double> widths,List<List<Widget>> cells)=>deskGrid(titles,widths,cells,busy:busy);
 String jobName(Rec r){
 final actual=(r['actual_items'] as List? ?? []).map((e)=>e['product_name']).whereType<String>().join(' + ');
 if(actual.isNotEmpty)return actual;
 final names=(r['planned_items'] as List? ?? []).map((e)=>e['product_name']).whereType<String>().join(' + ');
 return names.isEmpty?r['product']??types[r['service_type']]??'Servis':names;
 }
 static const states={'pending':'Bekliyor','completed':'Yapıldı','could_not_complete':'Yapılmadı','deferred':'Tehir'};
 String status(Rec r)=>states[r['status']]??'Bekliyor';
 Future<void> changeStatus(Rec r,String next)async{
 if(saving)return;
 final changed=await showJobResult(context,r['id'].toString(),initialStatus:next);
 if(mounted&&changed){msg('İş sonucu kaydedildi.');await load();}
 }
 Future<void> viewResult(Rec r)async{
 final changed=await showJobResult(context,r['id'].toString());
 if(mounted&&changed){msg('İş sonucu kaydedildi.');await load();}
 }
 Widget statusMenu(Rec r)=>PopupMenuButton<String>(enabled:!saving,tooltip:'Durumu değiştir',onSelected:(v)=>changeStatus(r,v),itemBuilder:(_)=>states.entries.map((e)=>PopupMenuItem<String>(value:e.key,child:Text(e.value))).toList(),child:Row(children:[Flexible(child:deskBadge(status(r),switch(r['status']){'completed'=>Colors.teal,'deferred'=>Colors.indigo,'could_not_complete'=>Colors.red,_=>Colors.orange.shade900})),const Icon(Icons.expand_more,size:16)]));
 String technician(Rec r)=>staff.where((t)=>t['id']==r['tech']).firstOrNull?['full_name']??r['technician']??'Atanmadı';
 Future<void> assignTo(Rec r,String id)async{
 if(id.isEmpty||saving||!openJob(r)||!staff.any((t)=>t['id']==id))return;
 setState(()=>saving=true);
 try{
 await db.from('service_requests').update({'assigned_technician_id':id,'status':r['status']=='deferred'?'deferred':'assigned','route_order':null,'route_plan_date':null,'updated_at':DateTime.now().toUtc().toIso8601String()}).eq('id',r['id']).eq('status',r['status']).eq('updated_at',r['updated_at']).select('id').single();
 msg('Atama kaydedildi.');}catch(_){msg('Atama yapılamadı. Güncel kaydı kontrol edin.');}
 if(mounted){setState(()=>saving=false);await load();}
 }
 Future<void> exportRows(List<Rec> list)async{
 try{
 final book=xl.Excel.createExcel();final sheet=book[book.getDefaultSheet()!];
 void add(List<dynamic> cells)=>sheet.appendRow(cells.map((e)=>xl.TextCellValue(e?.toString()??'')).toList());
 add(['Randevu','Saat','Müşteri','Telefon','İl','İlçe','Adres','Ürün','Tutar','Sekreter','Teknisyen','Durum','Şirket içi not','Randevu notu']);
 for(final r in list){add([stamp(r['planned_date']),r['appointment_slot'],r['full_name'],phone(r['phone']),r['city'],r['district'],r['address'],jobName(r),r['price'],r['staff'],technician(r),status(r),visibleNote(r['description']),visibleNote(r['appointment_message'])]);}
 await FilePicker.platform.saveFile(fileName:'MOTUS_Isler.xlsx',type:FileType.custom,allowedExtensions:['xlsx'],bytes:Uint8List.fromList(book.encode()!));
 }catch(_){msg('Excel kaydedilemedi.');}
 }
 bool openJob(Rec r)=>!['completed','could_not_complete','cancelled'].contains(r['status']);
 Widget technicianMenu(Rec r){
  if(!openJob(r))return deskText(technician(r));
  return PopupMenuButton<String>(
    enabled:!saving&&staff.isNotEmpty,tooltip:'Teknisyen ata / değiştir',
    onSelected:(id){if(id!=r['tech'])assignTo(r,id);},
    itemBuilder:(_)=>staff.map((t)=>CheckedPopupMenuItem<String>(value:t['id'].toString(),checked:t['id']==r['tech'],child:deskText(t['full_name']))).toList(),
    child:Container(padding:const EdgeInsets.symmetric(horizontal:8,vertical:9),decoration:BoxDecoration(color:const Color(0xffeef4ff),borderRadius:BorderRadius.circular(8),border:Border.all(color:const Color(0xffc9d9ef))),child:Row(children:[Expanded(child:deskText(technician(r),bold:true,color:blue)),const Icon(Icons.expand_more,size:17,color:blue)])));
 }
 Widget pool(){
 final names={for(final r in rows)if(r['created_by']!=null)r['created_by'].toString():r['staff']?.toString()??'Personel'};
 final techNames={'unassigned':'Atanmamış',for(final t in staff)t['id'].toString():t['full_name'].toString()};
 final list=rows.where((r){
  final d=DateTime.tryParse(r[dateKind=='Randevu günü'?'planned_date':'created_at']?.toString()??'');
  final local=d==null?null:day(d.toUtc().add(const Duration(hours:3)));
  return (start==null||(local!=null&&local.compareTo(day(start!))>=0))&&(end==null||(local!=null&&local.compareTo(day(end!))<=0))
  &&(region==''||region==r['district'])&&(person==''||person==r['created_by'])
  &&(techFilter==''||(techFilter=='unassigned'?r['tech']==null:r['tech']==techFilter))
  &&(product.text.isEmpty||jobName(r)==product.text)
  &&deskSearch(search.text,[r['full_name'],r['phone'],r['address'],r['district'],visibleNote(r['description'])]);
 }).toList();
 final visible=list.where((r)=>(!assign||openJob(r))&&(state==''||status(r)==state)).toList();
 final maxPage=visible.isEmpty?0:(visible.length-1)~/50;
 final shown=page.clamp(0,maxPage).toInt();
 return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
 stats(['Toplam iş',...states.values],[list.length,for(final v in states.values)list.where((r)=>status(r)==v).length],(i)=>setState((){assign=false;state=['',...states.values][i];page=0;})),
 panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
 Row(children:[Expanded(child:heading('İş arama ve filtreleme')),TextButton.icon(onPressed:visible.isEmpty?null:()=>exportRows(visible),icon:const Icon(Icons.download,size:18),label:const Text('Excel oluştur'))]),
 const SizedBox(height:10),
 line([IconButton(tooltip:'Önceki gün',onPressed:()=>setState((){start=end=(start??deskToday()).subtract(const Duration(days:1));page=0;}),icon:const Icon(Icons.chevron_left)),
 OutlinedButton.icon(onPressed:()=>setState((){start=end=deskToday();page=0;}),icon:const Icon(Icons.today),label:const Text('Bugün')),
 Text(start==null&&end==null?'Tüm tarihler':start!=null&&end!=null&&day(start!)==day(end!)?stamp(day(start!)):'${start==null?'—':stamp(day(start!))} – ${end==null?'—':stamp(day(end!))}',style:const TextStyle(fontWeight:FontWeight.w800,color:ink)),
 IconButton(tooltip:'Sonraki gün',onPressed:()=>setState((){start=end=(end??deskToday()).add(const Duration(days:1));page=0;}),icon:const Icon(Icons.chevron_right)),
 TextButton(onPressed:()=>setState((){start=end=null;page=0;}),child:const Text('Tüm tarihler'))]),
 const SizedBox(height:8),
 line([input('Müşteri adı / telefon',search,230),pick('Bölge',region,regions,(v)=>region=v,width:145),pick('Ürün / işlem',product.text,catalog,(v)=>product.text=v,width:175),pick('Sekreter',person,names.keys,(v)=>person=v,names:names,width:150),pick('Teknisyen',techFilter,techNames.keys,(v)=>techFilter=v,names:techNames,width:158),pick('Durum',state,states.values,(v)=>state=v,width:135),
 pick('Tarih türü',dateKind,['Randevu günü','Kayıt günü'],(v)=>dateKind=v==''?'Randevu günü':v,empty:'Randevu günü',width:140),
 calendar('Başlangıç',start,(v){start=v;page=0;}),calendar('Bitiş',end,(v){end=v;page=0;}),button('Filtrele',filter),TextButton(onPressed:(){reset();filter();},child:const Text('Sıfırla'))])
 ])),
 panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
 Wrap(spacing:8,runSpacing:8,children:[
 ChoiceChip(label:const Text('Tüm işler'),selected:!assign,onSelected:(_)=>setState((){assign=false;page=0;})),
 ChoiceChip(label:const Text('Atama / açık işler'),selected:assign,onSelected:(_)=>setState((){assign=true;state='';page=0;})),
 ]),
 const SizedBox(height:8),
 Row(children:[heading(assign?'Atama listesi':'Ortak iş havuzu'),const SizedBox(width:7),deskBadge('${visible.length} iş',blue),const Spacer(),IconButton(onPressed:shown>0?()=>setState(()=>page=shown-1):null,icon:const Icon(Icons.chevron_left)),Text('${shown+1}'),IconButton(onPressed:shown<maxPage?()=>setState(()=>page=shown+1):null,icon:const Icon(Icons.chevron_right))]),
 deskGrid(['Müşteri','Telefon','Randevu','Bölge / adres','Ürün / işlem','Tutar','Sekreter','Durum','Teknisyen','Not / detay'],[182,136,104,176,137,82,104,112,154,174],visible.skip(shown*50).take(50).map((r)=><Widget>[
 deskPerson(r['full_name']?.toString()??'Müşteri',onTap:()=>open(r['customer_id'])),
 deskPhone(r['phone'],whatsapp:false),
 Column(crossAxisAlignment:CrossAxisAlignment.start,children:[deskText(stamp(r['planned_date']),bold:true),if((r['appointment_slot']??'').toString().isNotEmpty)deskText(r['appointment_slot'])]),
 Column(crossAxisAlignment:CrossAxisAlignment.start,children:[deskText([r['city'],r['district']].where((e)=>e!=null&&e.toString().isNotEmpty).join(' / '),bold:true),deskText(r['address'])]),
 deskText(jobName(r),bold:true),deskText('${NumberFormat.decimalPattern('tr_TR').format(num.tryParse(r['price'].toString())??0)} TL',bold:true,color:const Color(0xff087951)),
 deskText(firstName(r['staff'])),statusMenu(r),technicianMenu(r),
 Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Tooltip(message:[visibleNote(r['description']),visibleNote(r['appointment_message'])].where((s)=>s.isNotEmpty).join('\n'),child:deskText([visibleNote(r['description']),visibleNote(r['appointment_message'])].where((s)=>s.isNotEmpty).join(' · '))),const SizedBox(height:5),Wrap(spacing:4,runSpacing:4,children:[deskDetail(()=>open(r['customer_id'])),button(r['status']=='completed'?'Sonuç':'Sonuç gir',saving?null:()=>viewResult(r))])])
 ]).toList(),busy:busy)]))]);
 }
 Future<void> save()async{
 if(saving||busy)return;
 final values=data.map((c)=>c.text.trim()).toList();
 if(widget.customerId==null&&(values[0].isEmpty||digits(values[1]).length<10||digits(values[1]).length>12||values[4].isEmpty)){msg('Ad, telefon ve adresi kontrol edin.');return;}
 final price=double.tryParse(values[6].replaceAll(',','.'));
 if(job&&(ids.first.isEmpty||price==null||!price.isFinite||price<0)){msg('Ürün ve toplam fiyat girin.');return;}
 final hm=RegExp(r'^(\d{1,2})(?:[:.](\d{2}))?').firstMatch(values[5]);
 final hour=int.tryParse(hm?.group(1)??'')??9,minute=int.tryParse(hm?.group(2)??'')??0;
 if(job&&(hour>23||minute>59)){msg('Saati kontrol edin.');return;}
 setState(()=>saving=true);
 try{
 final id=await db.rpc('motus_intake',params:{'p':{'id':widget.customerId,'name':values[0],'phone':values[1],'city':values[2],'district':values[3],'address':values[4],'job':job,'products':ids.where((e)=>e.isNotEmpty).toList(),'price':price,'date':'${day(date)}T${hour.toString().padLeft(2,'0')}:${minute.toString().padLeft(2,'0')}:00+03:00','slot':values[5],'internal':values[7],'message':values[8],'type':service}});
 if(mounted){msg(job?'İş ortak havuza kaydedildi.':'Müşteri kaydedildi.');context.go(job?'$prefix/service-requests':'$prefix/customers/$id');}
 }catch(e){msg(e.toString().contains('DUPLICATE_PHONE')?'Telefon kayıtlı. Müşteri kartından Yeni iş al seçin.':'Kayıt doğrulanamadı. Tekrar denemeden önce listeyi kontrol edin.');}
 finally{if(mounted)setState(()=>saving=false);}
 }
 Widget form(){
 final names={for(final p in products)p['id'].toString():p['name'].toString()};
 return panel(LayoutBuilder(builder:(context,c){
 final w=(c.maxWidth-31)/4; final size=w>190?w:c.maxWidth>460?(c.maxWidth-11)/2:c.maxWidth;
 return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
 if(widget.customerId==null)...[heading('Müşteri bilgileri'),const SizedBox(height:14),line([for(int i=0;i<5;i++)input(['Ad soyad','Telefon','İl','İlçe','Adres'][i],data[i],i==4?c.maxWidth:size)]),
 CheckboxListTile(contentPadding:EdgeInsets.zero,value:job,onChanged:saving?null:(v)=>setState(()=>job=v??true),title:const Text('Randevu ve iş ekle'),controlAffinity:ListTileControlAffinity.leading)],
 if(job)...[heading('Alınan iş'),const SizedBox(height:16),line([
 for(int i=0;i<4;i++)pick(i==0?'Ürün':'Ek ürün $i',ids[i],names.keys,(v)=>ids[i]=v,width:size,names:names,empty:'Ürün seçin'),
 pick('İşlem',service,types.keys,(v)=>service=v.isEmpty?'maintenance':v,width:size,names:types,empty:'Bakım'),calendar('Randevu tarihi',date,(v)=>date=v),input('Saat / aralık',data[5],size),input('Toplam fiyat (TL)',data[6],size),
 for(int i=7;i<=8;i++)field(i==7?'Şirket içi not':'Müşteriye iletilecek randevu notu',TextField(controller:data[i],minLines:2,maxLines:5,decoration:dec),c.maxWidth)])],
 const SizedBox(height:18),line([button(saving?'Kaydediliyor…':job?widget.customerId==null?'Müşteriyi ve işi kaydet':'İşi kaydet':'Müşteriyi kaydet',saving||busy?null:save),TextButton(onPressed:saving?null:()=>context.go('$prefix/customers'),child:const Text('Vazgeç'))])]);
 }));
 }
}


