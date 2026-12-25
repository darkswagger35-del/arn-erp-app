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
String stamp(dynamic x)=>x==null?'—':DateFormat('dd.MM.yyyy').format(DateTime.parse(x.toString()).toLocal());
String digits(dynamic x)=>x.toString().replaceAll(RegExp('[^0-9]'),'');
String phone(dynamic x){
 final n=digits(x); if(n.length<10)return x?.toString()??'—';
 final p=n.substring(n.length-10);return '${p.substring(0,3)}-${p.substring(3,6)}-${p.substring(6)}';
}
const types={'maintenance':'Bakım','filter_change':'Filtre değişimi','new_installation':'Montaj','fault':'Arıza','repair':'Onarım','service':'Servis','other':'Diğer'};
Widget panel(Widget child)=>Container(width:double.infinity,padding:const EdgeInsets.all(16),margin:const EdgeInsets.only(bottom:14),decoration:BoxDecoration(color:Colors.white,border:Border.all(color:const Color(0xffdce6f2)),borderRadius:BorderRadius.circular(15)),child:child);
Widget heading(String s)=>Text(s,style:const TextStyle(fontWeight:FontWeight.w900,fontSize:17,color:ink));
Widget button(String s,VoidCallback? fn)=>FilledButton(onPressed:fn,style:FilledButton.styleFrom(backgroundColor:blue,foregroundColor:Colors.white,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(9))),child:Text(s));
Widget field(String label,Widget w,[double width=185])=>SizedBox(width:width,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(label,style:const TextStyle(fontSize:12,fontWeight:FontWeight.w700,color:ink)),const SizedBox(height:5),w]));
const dec=InputDecoration(isDense:true,border:OutlineInputBorder(),contentPadding:EdgeInsets.symmetric(horizontal:10,vertical:13),filled:true,fillColor:Color(0xfff9fbfe));
Widget pick(String label,String v,Iterable<String> values,ValueChanged<String> change,{double width=165,String empty='Tümü',Map<String,String>? names})=>field(label,DropdownButtonFormField<String>(key:ValueKey('$label-$v'),value:v,isExpanded:true,decoration:dec,items:{'',...values}.map((e)=>DropdownMenuItem(value:e,child:Text(e==''?empty:names?[e]??e,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:13,color:ink)))).toList(),onChanged:(x)=>change(x??'')),width);
Widget line(List<Widget> children)=>Wrap(spacing:10,runSpacing:12,crossAxisAlignment:WrapCrossAlignment.end,children:children);
Widget stats(List<String> labels,List<int> values,void Function(int) tap)=>LayoutBuilder(builder:(ctx,c){
 final n=c.maxWidth>990?labels.length:c.maxWidth>610?3:2;
 return Padding(padding:const EdgeInsets.only(bottom:14),child:Wrap(spacing:10,runSpacing:10,children:List.generate(labels.length,(i){
 final color=[blue,const Color(0xff783ad8),const Color(0xffcc650e),const Color(0xffd5800b),const Color(0xff008564),const Color(0xff7443ce)][i];
 return InkWell(onTap:()=>tap(i),child:Container(width:(c.maxWidth-10*(n-1))/n,padding:const EdgeInsets.symmetric(horizontal:14,vertical:18),decoration:BoxDecoration(borderRadius:BorderRadius.circular(14),gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:[[const Color(0xff0aaae4),const Color(0xffb24df4),const Color(0xffffad10),const Color(0xffffad10),const Color(0xff18b978),const Color(0xffb24df4)][i],color])),child:Row(children:[CircleAvatar(radius:18,backgroundColor:Colors.white24,child:Icon([Icons.people,Icons.campaign,Icons.block,Icons.phone,Icons.phone_missed,Icons.event][i],color:Colors.white,size:18)),const SizedBox(width:10),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(labels[i],style:const TextStyle(color:Colors.white,fontSize:12,fontWeight:FontWeight.w700)),Text(values.isEmpty?'…':NumberFormat.decimalPattern('tr_TR').format(values[i]),style:const TextStyle(color:Colors.white,fontSize:23,fontWeight:FontWeight.w900))]))])));
 })));
});
class SimpleDesk extends StatefulWidget{
 const SimpleDesk({super.key,required this.role,this.mode='customers',this.customerId});
 final AppRole role;final String mode;final String? customerId;
 @override State<SimpleDesk> createState()=>_Desk();
}
class _Desk extends State<SimpleDesk>{
 final db=Supabase.instance.client;
 String get prefix=>widget.role==AppRole.secretary?'/secretary':'/manager';
 final search=TextEditingController(), product=TextEditingController();
 List<Rec> rows=[],products=[],staff=[];List<int> counts=[];List<String> regions=[];
 int page=0,total=0,gen=0;bool busy=false,saving=false,assign=false,job=true;
 List<String> catalog=[];
 String type='',state='',region='',person='',dateKind='Randevu günü',error='';
 DateTime? start,end;DateTime date=DateTime.now();
 final data=List.generate(9,(_)=>TextEditingController());
 final ids=List.filled(4,'');String service='maintenance';
 bool get jobs=>widget.mode=='jobs';
 bool get intake=>widget.mode=='new';
 @override void initState(){super.initState();if(!jobs&&!intake)type='Sabit';load();}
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
 regions=rows.map((e)=>e['district']?.toString()??'').where((e)=>e.isNotEmpty).toSet().toList()..sort();
 }else{
 final r=await db.rpc('motus_directory',params:{'p':{'q':search.text.trim(),'product':product.text.trim(),'state':state,'type':type,'region':region,'start':start==null?null:day(start!),'end':end==null?null:day(end!),'offset':page*50}}).timeout(const Duration(seconds:12));
 if(!mounted||g!=gen)return;
 catalog=List<String>.from(r['catalog']??[]);rows=List<Rec>.from(r['rows']??[]);counts=List<int>.from(r['counts']);total=r['total'];regions=List<String>.from(r['regions']??[]);
 }
 }catch(e){if(mounted&&g==gen)error='Kayıtlar yüklenemedi. ${e is PostgrestException?e.code??'':e.runtimeType}';}
 finally{if(mounted&&g==gen)setState(()=>busy=false);}
 }
 Future<List<Rec>> allJobs()async{
 final all=<Rec>[];
 while(true){
 final part=await db.from('motus_job_pool').select().order('planned_date',ascending:false).order('id').range(all.length,all.length+499);
 all.addAll(part);if(part.length<500)return all;
 }
 }
 void reset(){search.clear();product.clear();region=state=person=type='';start=end=null;page=0;dateKind='Randevu günü';}
 void filter(){page=0;if(jobs){setState((){});}else{load();}}
 Widget calendar(String label,DateTime? value,ValueChanged<DateTime> change)=>field(label,OutlinedButton.icon(onPressed:()async{
 final d=await showDatePicker(context:context,initialDate:value??DateTime.now(),firstDate:DateTime(1990),lastDate:DateTime(2100));if(d!=null&&mounted)setState(()=>change(d));},icon:const Icon(Icons.calendar_month,size:17),label:Text(value==null?'Tarih seç':stamp(day(value)))),155);
 Widget input(String label,TextEditingController c,[double w=200])=>field(label,TextField(controller:c,decoration:dec,onSubmitted:intake?null:(_)=>filter()),w);
 Future<void> open(String id)async{await context.push('$prefix/customers/$id');if(mounted)load();}
 @override Widget build(BuildContext context)=>ManagementShell(role:widget.role,title:intake?'Yeni müşteri / İş al':jobs?'Alınan işler':state.isNotEmpty?state:type=='Sabit'?'Sabit müşteriler':type=='Reklam'?'Reklam müşterileri':'Müşteriler',
 actions:[if(!intake)...[if(jobs)button('+ Yeni müşteri',()=>context.go('$prefix/customers/new')),IconButton(onPressed:busy?null:load,icon:const Icon(Icons.refresh))]],
 child:ListView(padding:const EdgeInsets.all(18),children:[
 if(busy)const LinearProgressIndicator(),
 if(error.isNotEmpty)panel(TextButton(onPressed:load,child:Text('$error Tekrar dene'))),
 if(intake)form() else if(jobs)pool() else directory()
 ]));
 Widget badge(String label,Color color)=>Container(padding:const EdgeInsets.symmetric(horizontal:7,vertical:4),decoration:BoxDecoration(color:color.withAlpha(22),borderRadius:BorderRadius.circular(8)),child:Text(label,style:TextStyle(color:color,fontWeight:FontWeight.w700,fontSize:11)));
 Widget directory(){
 const labels=['Sabit müşteri','Reklam müşterisi','Kara liste','Arama zamanı geldi','Ulaşılamayan','İleri tarihli'];
 return Column(children:[
 stats(labels,counts,(i){reset();if(i<2){type=i==0?'Sabit':'Reklam';}else{state=labels[i];}filter();}),
 panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
 line([heading('Müşteri arama ve filtreleme'),button('+ Yeni müşteri',()=>context.go('$prefix/customers/new')),TextButton(onPressed:()=>context.go('$prefix/customers/historical'),child:const Text('Eski müşteri kaydı')),if(widget.role==AppRole.manager)TextButton(onPressed:()=>context.go('/manager/excel-transfer'),child:const Text('Excel aktar'))]),
 const SizedBox(height:12),line([input('Müşteri adı / telefon',search,235),pick('Müşteri türü',type,['Sabit','Reklam'],(v)=>type=v,width:134),pick('Bölge',region,regions,(v)=>region=v),pick('Ürün / işlem',product.text,catalog,(v)=>product.text=v,width:185),calendar('Son işlem başlangıcı',start,(v)=>start=v),calendar('Son işlem bitişi',end,(v)=>end=v),pick('Durum',state,['Aktif','Pasif',...labels.skip(2)],(v)=>setState((){state=v;if(v=='Kara liste'||v=='Pasif')type='';}),width:185),button('Filtrele',filter),TextButton(onPressed:(){reset();filter();},child:const Text('Sıfırla'))])
 ])),
 panel(Column(children:[Row(children:[heading('Müşteri listesi'),const SizedBox(width:7),badge('$total kayıt',ink),const Spacer(),IconButton(onPressed:page>0&&!busy?(){page--;load();}:null,icon:const Icon(Icons.chevron_left)),Text('${page+1}'),IconButton(onPressed:!busy&&(page+1)*50<total?(){page++;load();}:null,icon:const Icon(Icons.chevron_right))]),
 grid(['Müşteri','Telefon','Bölge','Son ürün / işlem','Son işlem','Arama tarihi','Son not / arayan','Durum',''],[196,242,100,193,96,112,190,152,78],rows.map((r){
 final n=phone(r['phone']);final enabled=r['is_active']==true&&r['blocked']!=true&&digits(n).length==10;
 final name=r['full_name'].toString();
 final initials=name.trim().split(RegExp(r'\s+')).where((w)=>w.isNotEmpty).take(2).map((w)=>w[0].toUpperCase()).join();
 final blocked=r['blocked']==true;
 final label=blocked?r['reason']??'Kara liste':r['state']=='Aktif'&&r['due']!=null?'Bakım tarihi bekleniyor':r['state'];
 final note=visibleNote(r['note']);
 final who=firstName(r['author_name']);
 return <Widget>[
 InkWell(onTap:()=>open(r['id']),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[CircleAvatar(radius:14,backgroundColor:const Color(0xffdef5ee),child:Text(initials,style:const TextStyle(fontSize:11,color:Color(0xff00785b),fontWeight:FontWeight.w900))),const SizedBox(width:8),Expanded(child:Text(name,style:const TextStyle(color:ink,fontSize:13,fontWeight:FontWeight.w900)))]),const SizedBox(height:10),badge(r['ad']==true?'Reklam':'Sabit',blue)])),
 Row(children:[TextButton.icon(style:TextButton.styleFrom(backgroundColor:const Color(0xffe4f8fa),foregroundColor:const Color(0xff007b87),padding:const EdgeInsets.symmetric(horizontal:7)),onPressed:enabled?()=>launchUrl(Uri.parse('tel:+90${digits(n)}')):null,icon:const Icon(Icons.call,size:15),label:Text(n,style:const TextStyle(fontWeight:FontWeight.w900,fontSize:14))),const SizedBox(width:6),if(!blocked&&r['is_active']==true)FilledButton(style:FilledButton.styleFrom(backgroundColor:const Color(0xff087951),foregroundColor:Colors.white,padding:const EdgeInsets.symmetric(horizontal:10),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(8))),onPressed:enabled?()=>launchUrl(Uri.parse('https://wa.me/90${digits(n)}')):null,child:const Text('WhatsApp',style:TextStyle(fontWeight:FontWeight.bold,fontSize:12)))]),
 txt(r['district']),txt(r['product']),txt(stamp(r['performed_at'])),txt(stamp(r['due'])),Tooltip(message:note,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[txt(note),if(who.isNotEmpty)Text(who,style:const TextStyle(color:Colors.blueGrey,fontSize:12))])),Align(alignment:Alignment.centerLeft,child:badge(label,blocked?Colors.red.shade800:r['state']=='İleri tarihli'?blue:ink)),OutlinedButton(style:OutlinedButton.styleFrom(padding:EdgeInsets.zero),onPressed:()=>open(r['id']),child:const Text('Detay →',style:TextStyle(fontSize:12)))];
 }).toList())]))]);
 }
 Widget txt(dynamic v)=>Text(v?.toString()??'—',maxLines:3,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:13,color:ink));
 Widget grid(List<String> titles,List<double> widths,List<List<Widget>> cells){
 if(cells.isEmpty)return Padding(padding:const EdgeInsets.all(26),child:Text(busy?'Yükleniyor…':'Kayıt bulunamadı.'));
 return LayoutBuilder(builder:(context,c){
 final min=widths.fold<double>(0,(a,b)=>a+b);
 Widget row(List<Widget> values,int index)=>Container(color:index<0?const Color(0xffeaf2ff):index.isEven?Colors.white:const Color(0xfff7faff),child:Row(children:List.generate(values.length,(i)=>SizedBox(width:widths[i]*(c.maxWidth>min?c.maxWidth/min:1),child:Padding(padding:const EdgeInsets.symmetric(vertical:10,horizontal:4),child:values[i])))));
 return SingleChildScrollView(scrollDirection:Axis.horizontal,child:Column(children:[row(titles.map((e)=>Text(e,style:const TextStyle(fontWeight:FontWeight.bold,fontSize:12))).toList(),-1),for(int i=0;i<cells.length;i++)row(cells[i],i)]));
 });
 }
 String jobName(Rec r){
 final names=(r['planned_items'] as List? ?? []).map((e)=>e['product_name']).whereType<String>().join(' + ');
 return names.isEmpty?r['product']??types[r['service_type']]??'Servis':names;
 }
 static const states={'pending':'Bekliyor','completed':'Yapıldı','could_not_complete':'Yapılmadı','deferred':'Tehir'};
 String status(Rec r)=>states[r['status']]??'Bekliyor';
 Future<void> changeStatus(Rec r,String next)async{
 if(saving||states[next]==status(r))return;
 DateTime? date;
 if(next=='deferred'){
 final now=DateTime.now();
 date=await showDatePicker(context:context,helpText:'Yeni randevu günü',initialDate:now.add(const Duration(days:1)),firstDate:DateUtils.dateOnly(now),lastDate:DateTime(2100));
 if(date==null||!mounted)return;
 }
 final title=states[next]!;
 final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text(r['full_name']),content:Text('Yeni durum · $title'+(date==null?'':' · '+stamp(day(date!)))),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Vazgeç')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Kaydet'))]));
 if(!mounted||yes!=true)return;
 setState(()=>saving=true);
 try{
 final now=DateTime.now().toUtc().toIso8601String();
 final old=DateTime.tryParse(r['planned_date']?.toString()??'')?.toUtc().add(const Duration(hours:3));
 final data=<String,dynamic>{'status':next=='pending'&&r['tech']!=null?'assigned':next,'updated_at':now,'completed_at':next=='completed'?now:null,
 if(date!=null)...{'planned_date':day(date!)+'T'+(old==null?'09:00':DateFormat('HH:mm').format(old))+':00+03:00','route_plan_date':null,'route_order':null}};
 await db.from('service_requests').update(data).eq('id',r['id']).eq('updated_at',r['updated_at']).eq('status',r['status']).select('id').single();
 msg('Durum kaydedildi.');
 }catch(_){msg('Durum kaydedilemedi. Güncel kaydı kontrol edin.');}
 if(mounted){setState(()=>saving=false);await load();}
 }
 Widget statusMenu(Rec r)=>PopupMenuButton<String>(enabled:!saving,tooltip:'Durumu değiştir',onSelected:(v)=>changeStatus(r,v),itemBuilder:(_)=>states.entries.map((e)=>PopupMenuItem<String>(value:e.key,child:Text(e.value))).toList(),child:Row(children:[Flexible(child:badge(status(r),switch(r['status']){'completed'=>Colors.teal,'deferred'=>Colors.indigo,'could_not_complete'=>Colors.red,_=>Colors.orange.shade900})),const Icon(Icons.expand_more,size:16)]));
 String technician(Rec r)=>staff.where((t)=>t['id']==r['tech']).firstOrNull?['full_name']??r['technician']??'Atanmadı';
 Future<void> assignTo(Rec r,String id)async{
 if(id.isEmpty||saving)return;
 setState(()=>saving=true);
 try{
 await db.from('service_requests').update({'assigned_technician_id':id,'status':'assigned','route_order':null,'route_plan_date':null,'updated_at':DateTime.now().toUtc().toIso8601String()}).eq('id',r['id']).eq('status',r['status']).eq('updated_at',r['updated_at']).select('id').single();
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
 Widget pool(){
 final names={for(final r in rows)if(r['created_by']!=null)r['created_by'].toString():r['staff']?.toString()??'Personel'};
 final list=rows.where((r)=>(start==null||stamp(r[dateKind=='Randevu günü'?'planned_date':'created_at'])==stamp(day(start!)))&&(region==''||region==r['district'])&&(person==''||person==r['created_by'])&&('${r['full_name']} ${r['phone']}'.toLowerCase().contains(search.text.toLowerCase().trim()))).toList();
 final visible=list.where((r)=>assign?r['status']!='completed':state==''||status(r)==state).toList();
 return Column(children:[
 stats(['Toplam iş',...states.values],[list.length,for(final v in states.values)list.where((r)=>status(r)==v).length],(i)=>setState((){assign=false;state=['',...states.values][i];page=0;})),
 panel(line([ChoiceChip(label:const Text('Alınan işler'),selected:!assign,onSelected:(_)=>setState((){assign=false;page=0;})),ChoiceChip(label:const Text('Atama'),selected:assign,onSelected:(_)=>setState((){assign=true;state='';page=0;})),input('Müşteri / telefon',search),calendar('Tarih',start,(v){start=v;page=0;}),pick('Tarih türü',dateKind,['Randevu günü','Kayıt günü'],(v)=>dateKind=v==''?'Randevu günü':v,empty:'Randevu günü'),pick('Bölge',region,regions,(v)=>region=v),pick('Sekreter',person,names.keys,(v)=>person=v,names:names),if(!assign)pick('Durum',state,states.values,(v)=>state=v),button('Göster',filter),TextButton(onPressed:(){reset();filter();},child:const Text('Sıfırla')),TextButton(onPressed:visible.isEmpty?null:()=>exportRows(visible),child:const Text('Excel oluştur'))])),
 panel(Column(children:[Row(children:[Expanded(child:heading('Ortak havuz · ${visible.length} iş')),IconButton(onPressed:page>0?()=>setState(()=>page--):null,icon:const Icon(Icons.chevron_left)),Text('${page+1}'),IconButton(onPressed:(page+1)*50<visible.length?()=>setState(()=>page++):null,icon:const Icon(Icons.chevron_right))]),
 grid(['Randevu','Müşteri','Bölge / adres','Ürün / işlem','Tutar','Sekreter','Durum','Teknisyen','Notlar'],[125,190,185,165,90,125,130,180,200],visible.skip(page*50).take(50).map((r)=><Widget>[
 txt('${stamp(r['planned_date'])} \n${r['appointment_slot']??''}'),TextButton(onPressed:()=>open(r['customer_id']),child:Text("${r['full_name']}\n${phone(r['phone'])}")),txt("${r['district']??''} · ${r['address']??''}"),txt(jobName(r)),txt("${r['price']??0} TL"),txt(r['staff']),statusMenu(r),
 if(assign)DropdownButton<String>(isExpanded:true,hint:txt(technician(r)),items:staff.map((t)=>DropdownMenuItem<String>(value:t['id'],child:txt(t['full_name']))).toList(),onChanged:saving?null:(v){if(v!=null&&v!=r['tech'])assignTo(r,v);}) else txt(technician(r)),
 Tooltip(message:[visibleNote(r['description']),visibleNote(r['appointment_message'])].whereType<String>().join('\n'),child:txt([visibleNote(r['description']),visibleNote(r['appointment_message'])].whereType<String>().where((s)=>s.isNotEmpty).join(' · ')))
 ]).toList())]))]);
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
