import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/auth/app_role.dart';
import '../core/widgets/management_shell.dart';
import 'note_text.dart';

const _types = {'maintenance':'Bakım','filter_change':'Filtre değişimi','new_installation':'Montaj / cihaz satışı','fault':'Arıza','repair':'Onarım','service':'Servis','other':'Diğer'};
const _statuses = {'pending':'Bekliyor','completed':'Yapıldı','could_not_complete':'Yapılmadı','deferred':'Tehir'};
typedef _Rec = Map<String,dynamic>;
String _date(DateTime d)=>DateFormat('yyyy-MM-dd').format(d);
DateTime _today()=>DateUtils.dateOnly(DateTime.now().toUtc().add(const Duration(hours:3)));
String _money(num n)=>NumberFormat.currency(locale:'tr_TR',symbol:'₺').format(n);
num? _number(String s)=>num.tryParse(s.trim().replaceAll(',','.'));

class JobResultScreen extends StatelessWidget {
  const JobResultScreen({super.key,required this.jobId});
  final String jobId;
  @override Widget build(BuildContext context)=>ManagementShell(role:AppRole.technician,title:'İş sonucu',child:ListView(padding:const EdgeInsets.all(18),children:[
    Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:900),child:Card(child:Padding(padding:const EdgeInsets.all(20),child:JobResultEditor(jobId:jobId, onAdvanced:()=>context.push('/technician/jobs/$jobId/advanced').then((value){if(value!=null&&context.mounted){if(context.canPop())context.pop(value);else context.go('/technician/jobs');}}),onSaved:(status){if(context.canPop()){context.pop(status);}else{context.go('/technician/jobs?refresh=${DateTime.now().millisecondsSinceEpoch}');}})))))
  ]));
}
Future<bool> showJobResult(BuildContext context,String id,{String? initialStatus}) async {
  final changed=await showDialog<bool>(
    context:context,
    barrierDismissible:false,
    builder:(ctx)=>Dialog(
      child:ConstrainedBox(
        constraints:const BoxConstraints(maxWidth:820,maxHeight:740),
        child:SingleChildScrollView(
          padding:const EdgeInsets.all(22),
          child:JobResultEditor(
            jobId:id,
            initialStatus:initialStatus,
            onSaved:(_)=>Navigator.pop(ctx,true),
            onCancel:()=>Navigator.pop(ctx,false),
          ),
        ),
      ),
    ),
  );
  return changed??false;
}
class _Item{
 _Item({this.id='',String quantity='1',String price='0'}):qty=TextEditingController(text:quantity),amount=TextEditingController(text:price);
 String id;
 final TextEditingController qty,amount;
 void dispose(){qty.dispose();amount.dispose();}
}
class JobResultEditor extends StatefulWidget{
 const JobResultEditor({super.key,required this.jobId,required this.onSaved,this.onCancel,this.initialStatus,this.onAdvanced});
 final String jobId;final ValueChanged<String> onSaved;final VoidCallback? onCancel,onAdvanced;final String? initialStatus;
 @override State<JobResultEditor> createState()=>_JobResultEditorState();
}
class _JobResultEditorState extends State<JobResultEditor>{
 final db=Supabase.instance.client;
 _Rec? details; bool loading=true,saving=false;
 String error='',status='completed',type='maintenance',tech='',payment='open_account',cashTarget='technician';
 DateTime paymentDate=_today();
 DateTime date=_today();
 final note=TextEditingController(),collected=TextEditingController(text:'0');
 final items=<_Item>[];
 final labor=TextEditingController(text:'0');
 int installments=1;
 bool get serviceOnly=>const ['fault','repair','service'].contains(type);
 bool serviceLabel(dynamic name)=>const ['servis','arıza','ariza'].contains(name.toString().trim().replaceAll('İ','i').toLowerCase());
 String get iban=>details?['transfer_info']?['iban']?.toString()??'';
 String get payee=>details?['transfer_info']?['name']?.toString()??'';
 List<_Rec> _list(dynamic value)=>List<_Rec>.from((value as List?)??[]);
 _Rec get job=>_Rec.from(details?['job']??{});
 _Rec get result=>_Rec.from(details?['result']??{});
 _Rec get plan=>_Rec.from(result['original_plan']??{'items':job['planned_items'],'product':job['planned_product_name'],'price':job['price'],'type':job['service_type'],'date':job['planned_date']});
 bool get locked=>details?['locked']==true;
 bool get technicianUser=>details?['role']=='technician';
 num get paid=>num.tryParse(job['collected_amount']?.toString()??'')??0;
 num get remaining=>((locked?(num.tryParse(job['price']?.toString()??'')??0):total)-(locked?paid:0)).clamp(0,100000000);
 Map<String,String> get destinations=>{'technician':'Teknisyen kasası${technicians[tech]==null?'':' · ${technicians[tech]}'}',if(!technicianUser)'main':'Ana kasa',if(details?['role']=='secretary')'self':'Kendi personel kasam'};

 Map<String,String> get products=>{for(final e in _list(details?['products']))if(!serviceLabel(e['name']))e['id'].toString():e['name'].toString()};
 Map<String,String> get technicians=>{for(final e in _list(details?['technicians']))e['id'].toString():e['full_name'].toString()};
 num get total=>(_number(labor.text)??0)+items.fold<num>(0,(sum,i)=>sum+(_number(i.qty.text)??0)*(_number(i.amount.text)??0));
 @override void initState(){super.initState();load();}
 @override void dispose(){labor.dispose();note.dispose();collected.dispose();for(final i in items){i.dispose();}super.dispose();}
 Future<void> load()async{
  setState((){loading=true;error='';});
  try{
   final data=await db.rpc('motus_job_result_details',params:{'p_id':widget.jobId}).timeout(const Duration(seconds:12));
   if(!mounted)return;
   details=_Rec.from(data);final j=job;
   status=widget.initialStatus??(j['status']=='could_not_complete'?'could_not_complete':j['status']=='deferred'?'deferred':'completed');
   type=_types.containsKey(result['actual_type']??j['service_type'])?(result['actual_type']??j['service_type']).toString():'other';
   tech=technicians.containsKey(j['assigned_technician_id'])?j['assigned_technician_id'].toString():'';
   if(tech.isEmpty&&technicians.length==1)tech=technicians.keys.first;
   note.text=visibleNote(result['note']??j['completion_note']);
   date=status=='deferred'?_today().add(const Duration(days:1)):_today();
   paymentDate=_today();payment='open_account';cashTarget='technician';collected.text='0';
   for(final i in items){i.dispose();} items.clear();
   final planned=_list(j['planned_items']);
   num fee=0;
   for(final r in planned){
    if(serviceLabel(r['product_name'])){
     fee+=_number(r['line_total'].toString())??((_number(r['unit_price'].toString())??0)*(_number(r['quantity'].toString())??1));
     continue;
    }
    final id=r['product_id']?.toString()??'';
    if(products.containsKey(id)&&!items.any((i)=>i.id==id))items.add(_Item(id:id,quantity:(r['quantity']??1).toString(),price:(r['unit_price']??0).toString()));
   }
   if(items.isEmpty&&(serviceOnly||serviceLabel(j['planned_product_name'])))fee=_number(j['price'].toString())??fee;
   labor.text=fee.toString();
   if(items.isEmpty&&!serviceOnly&&!serviceLabel(j['planned_product_name'])){final id=j['planned_product_id']?.toString()??'';items.add(_Item(id:products.containsKey(id)?id:'',quantity:'1',price:(j['price']??0).toString()));}
  }catch(e){error='İş bilgileri yüklenemedi.';}
  finally{if(mounted)setState(()=>loading=false);}
 }
 Widget choice(String label,String value,Map<String,String> options,ValueChanged<String>? onChange)=>DropdownButtonFormField<String>(
  key:ValueKey('$label-$value'),value:options.containsKey(value)?value:null,isExpanded:true,decoration:InputDecoration(labelText:label,border:const OutlineInputBorder()),
  items:options.entries.map((e)=>DropdownMenuItem(value:e.key,child:Text(e.value,overflow:TextOverflow.ellipsis))).toList(),onChanged:onChange==null?null:(v){if(v!=null)onChange(v);});
 Widget textField(String label,TextEditingController c,{int maxLines=1,bool numeric=false,VoidCallback? changed})=>TextField(controller:c,enabled:!saving,maxLines:maxLines,keyboardType:numeric?const TextInputType.numberWithOptions(decimal:true):TextInputType.text,decoration:InputDecoration(labelText:label,border:const OutlineInputBorder()),onChanged:(_)=>changed?.call());
 Future<void> chooseDate()async{
  final d=await showDatePicker(context:context,initialDate:date,firstDate:status=='deferred'?_today():DateTime(1990),lastDate:status=='deferred'?DateTime(2100):_today());
  if(d!=null&&mounted)setState(()=>date=d);
 }
 Future<void> save()async{
  if(saving||locked)return;
  final amount=_number(collected.text);
  String? issue;
  if(status=='completed'){
   if(tech.isEmpty)issue='İşi yapan teknisyeni seçin.';
   else if((_number(labor.text)??-1)<0||!(_number(labor.text)?.isFinite??false))issue='Servis bedelini kontrol edin.';
   else if((items.isEmpty&&!serviceOnly)||items.any((i)=>i.id.isEmpty||(_number(i.qty.text)??0)<=0||_number(i.amount.text)==null||_number(i.amount.text)! < 0)||items.map((i)=>i.id).toSet().length!=items.length)issue='Her ürün için geçerli adet ve fiyat girin; aynı ürünü tek satırda yazın.';
   else if(amount==null||!amount.isFinite||amount<0||amount>total||(payment!='open_account'&&amount<=0&&!(serviceOnly&&payment=='cash'))||(payment=='open_account'&&amount>0))issue='Ödeme şekli ve tahsilat tutarını kontrol edin.';
   else if(amount>0&&paymentDate.isBefore(date))issue='Tahsilat tarihi işlem tarihinden önce olamaz.';
  }else if(status!='pending'&&note.text.trim().isEmpty){issue='Nedeni yazın.';}
  if(issue!=null){setState(()=>error=issue!);return;}
  setState((){saving=true;error='';});
  try{
   await db.rpc('motus_save_job_result',params:{'p':{'id':widget.jobId,'expected':job['updated_at'],'status':status,'type':type,'tech':tech,'date':_date(date),'note':note.text.trim(),'collected':status=='completed'?amount:0,'payment':payment,'labor':_number(labor.text),'installments':installments,'payment_date':_date(paymentDate),'cash_target':cashTarget,'items':status=='completed'?items.map((i)=>{'product_id':i.id,'quantity':_number(i.qty.text),'unit_price':_number(i.amount.text)}).toList():[]}});
   if(mounted)widget.onSaved(status);
  }catch(e){if(mounted)setState(()=>error=e is PostgrestException?e.message:'Sonuç kaydedilemedi; tekrar denemeden önce güncel kaydı kontrol edin.');}
  finally{if(mounted)setState(()=>saving=false);}
 }
 Future<void> choosePaymentDate()async{
  final completed=DateTime.tryParse(job['completed_at']?.toString()??'');
  final first=locked&&completed!=null?DateUtils.dateOnly(completed.toUtc().add(const Duration(hours:3))):date;
  final d=await showDatePicker(context:context,initialDate:paymentDate.isBefore(first)?first:paymentDate,firstDate:first.isAfter(_today())?_today():first,lastDate:_today());
  if(d!=null&&mounted)setState(()=>paymentDate=d);
 }
 Future<void> savePayment()async{
  if(saving||!locked)return;
  final amount=_number(collected.text);
  if(amount==null||!amount.isFinite||amount<=0||amount>remaining||payment=='open_account'){setState(()=>error='Ödeme şekli ve kalan tahsilat tutarını kontrol edin.');return;}
  setState((){saving=true;error='';});
  try{
   await db.rpc('motus_add_job_payment',params:{'p':{'id':widget.jobId,'expected':paid,'amount':amount,'method':payment,'installments':installments,'cash_target':cashTarget,'date':_date(paymentDate)}});
   if(mounted)widget.onSaved('completed');
  }catch(e){if(mounted)setState(()=>error=e is PostgrestException?e.message:'Tahsilat doğrulanamadı. Tekrar denemeden önce iş sonucunu yeniden açın.');}
  finally{if(mounted)setState(()=>saving=false);}
 }
 Widget paymentFields()=>Container(padding:const EdgeInsets.all(12),decoration:BoxDecoration(color:const Color(0xffeaf4fb),borderRadius:BorderRadius.circular(10)),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
  const Text('Tahsilat ve kasa',style:TextStyle(fontSize:16,fontWeight:FontWeight.w800)),
  const SizedBox(height:8),
  Wrap(spacing:10,runSpacing:10,children:[
   SizedBox(width:235,child:choice('Ödeme şekli',payment,{'open_account':'Tahsilat yok / açık hesap','cash':'Nakit alındı','card':'Kart ile alındı','transfer':'Havale / EFT alındı'},saving?null:(v)=>setState((){payment=v;if(v=='open_account')collected.text='0';}))),
   if(payment!='open_account')...[
    SizedBox(width:175,child:textField('Tahsil edilen TL',collected,numeric:true,changed:()=>setState((){}))),
    OutlinedButton(onPressed:saving?null:()=>setState(()=>collected.text=remaining.toStringAsFixed(2)),child:const Text('Kalanın tamamı')),
    OutlinedButton.icon(onPressed:saving?null:choosePaymentDate,icon:const Icon(Icons.calendar_month),label:Text('Tahsilat: ${DateFormat('dd.MM.yyyy').format(paymentDate)}')),
    if(payment=='card')SizedBox(width:200,child:choice('Taksit',installments.toString(),{for(final n in [1,2,3,4,5,6,9,12])n.toString():n==1?'Tek çekim':'$n taksit'},saving?null:(v)=>setState(()=>installments=int.parse(v)))),
    if(payment=='cash')SizedBox(width:300,child:choice('Para hangi kasada?',cashTarget,destinations,saving?null:(v)=>setState(()=>cashTarget=v))),
   ]
  ]),
  if(payment=='transfer'&&iban.isNotEmpty)Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   Text(payee,style:const TextStyle(fontWeight:FontWeight.w800,fontSize:17)),
   SelectableText(iban,style:const TextStyle(fontWeight:FontWeight.w700,fontSize:16)),
   TextButton.icon(icon:const Icon(Icons.copy),label:const Text('IBAN kopyala'),onPressed:()async{await Clipboard.setData(ClipboardData(text:iban.replaceAll(' ','')));if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('IBAN kopyalandı')));})
  ]))),
  if(payment=='cash'&&serviceOnly&&!locked&&(_number(collected.text)??0)==0)Text(total==0?'Ücretsiz servis · Kasa hareketi oluşmaz.':'Tahsilat yok · Kalan tutar açık hesapta kalır.'),
  if(payment!='open_account')Padding(padding:const EdgeInsets.only(top:8),child:Text('Kalan: ${_money((remaining-(_number(collected.text)??0)).clamp(0,100000000))}',style:const TextStyle(fontWeight:FontWeight.w700))),
  if(payment=='open_account')const Padding(padding:EdgeInsets.only(top:8),child:Text('Tahsilat girilmezse tutar açık hesapta kalır.')),
  if(payment=='card')const Padding(padding:EdgeInsets.only(top:8),child:Text('Kart ödemesi nakit kasaya eklenmez. Komisyon bu formda girilmez.')),
 ]));
 @override Widget build(BuildContext context){
  if(loading)return const Center(child:Padding(padding:EdgeInsets.all(30),child:CircularProgressIndicator()));
  if(details==null)return Column(mainAxisSize:MainAxisSize.min,children:[Text(error),TextButton(onPressed:load,child:const Text('Tekrar dene')),if(widget.onCancel!=null)TextButton(onPressed:widget.onCancel,child:const Text('Kapat'))]);
  final original=_list(plan['items']).map((e)=>e['product_name']).whereType<String>().join(' + ');
  final dateText=DateTime.tryParse(plan['date']?.toString()??'');
  return Column(crossAxisAlignment:CrossAxisAlignment.stretch,mainAxisSize:MainAxisSize.min,children:[
   Row(children:[Expanded(child:Text('İş sonucu · ${details!['customer']}',style:Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight:FontWeight.w800))),if(widget.onCancel!=null)IconButton(onPressed:saving?null:widget.onCancel,icon:const Icon(Icons.close))]),
   const SizedBox(height:12),
   Container(padding:const EdgeInsets.all(14),decoration:BoxDecoration(color:const Color(0xffedf4fb),borderRadius:BorderRadius.circular(10)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    const Text('İlk alınan iş',style:TextStyle(fontWeight:FontWeight.w800)),
    const SizedBox(height:5),Text('${original.isEmpty?plan['product']??'Servis':original}  ·  ${_types[plan['type']]??''}  ·  ${_money(num.tryParse(plan['price'].toString())??0)}'),
    if(dateText!=null)Text('Randevu: ${DateFormat('dd.MM.yyyy').format(dateText.toUtc().add(const Duration(hours:3)))}'),
    if(visibleNote(job['description']).isNotEmpty)Text(visibleNote(job['description'])),
   ])),
   const SizedBox(height:16),
   if(locked)...[
    const Text('Kaydedilen sonuç',style:TextStyle(fontSize:18,fontWeight:FontWeight.bold)),
    if((_number(details?['labor'].toString()??'')??0)>0)Text('Servis bedeli · ${_money(_number(details!['labor'].toString())!)}'),
    for(final i in _list(details!['items']))Padding(padding:const EdgeInsets.symmetric(vertical:6),child:Text('${i['product_name']} × ${i['quantity']}  ·  ${_money(num.tryParse(i['line_total'].toString())??0)}')),
    Text('Toplam: ${_money(num.tryParse(job['price'].toString())??0)}',style:const TextStyle(fontWeight:FontWeight.bold)),
    Text('Teknisyen: ${job['assigned_technician_name_snapshot']??technicians[tech]??'—'}'),
    if(result['recorder']!=null)Text('Kaydeden: ${result['recorder']}'),
    if(visibleNote(result['note']??job['completion_note']).isNotEmpty)Text(visibleNote(result['note']??job['completion_note'])),
    const SizedBox(height:12),
    Text('Tahsil edilen: ${_money(paid)}  ·  Kalan: ${_money(remaining)}',style:const TextStyle(fontSize:16,fontWeight:FontWeight.w800)),
    for(final pay in _list(details!['payment_rows']))Padding(padding:const EdgeInsets.symmetric(vertical:4),child:Text('${_money(num.tryParse(pay['amount'].toString())??0)} · ${{'cash':'Nakit','card':'Kart','transfer':'Havale'}[pay['method']]??pay['method']}${pay['method']=='card'?' · ${(pay['installments']??1)==1?'Tek çekim':"${pay['installments']} taksit"}':''} · ${pay['cash_destination']=='main'?'Ana kasa':pay['holder']??pay['recorder']??'—'}')),
    if(remaining>0)...[const SizedBox(height:10),paymentFields(),if(error.isNotEmpty)Text(error,style:TextStyle(color:Theme.of(context).colorScheme.error)),const SizedBox(height:10),FilledButton(onPressed:saving||payment=='open_account'?null:savePayment,child:Text(saving?'Kaydediliyor…':'Tahsilatı kaydet'))],
    const SizedBox(height:8),const Text('İş sonucu sabittir; kalan tahsilat ayrıca kaydedilebilir.'),
   ]else...[
    choice('Sonuç',status,_statuses,saving?null:(v)=>setState((){status=v;date=v=='deferred'?_today().add(const Duration(days:1)):_today();})),
    const SizedBox(height:12),
    if(status=='completed')...[
     Wrap(spacing:10,runSpacing:10,children:[SizedBox(width:230,child:choice('Yapılan işlem',type,_types,saving?null:(v)=>setState(()=>type=v))),SizedBox(width:230,child:choice('İşi yapan teknisyen',tech,technicians,saving?null:(v)=>setState(()=>tech=v))),OutlinedButton.icon(onPressed:saving?null:chooseDate,icon:const Icon(Icons.calendar_month),label:Text('İşlem: ${DateFormat('dd.MM.yyyy').format(date)}'))]),
     const SizedBox(height:14),
     textField('Servis / işçilik bedeli (₺)',labor,numeric:true,changed:()=>setState((){})),
     const SizedBox(height:16),const Text('Gerçekte yapılan / satılan ürünler',style:TextStyle(fontSize:16,fontWeight:FontWeight.w800)),const SizedBox(height:8),
     for(final i in items)Padding(key:ObjectKey(i),padding:const EdgeInsets.only(bottom:8),child:Wrap(spacing:8,runSpacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:[
      SizedBox(width:220,child:choice('Ürün',i.id,products,saving?null:(v)=>setState(()=>i.id=v))),
      SizedBox(width:85,child:textField('Adet',i.qty,numeric:true,changed:()=>setState((){}))),
      SizedBox(width:130,child:textField('Birim fiyat TL',i.amount,numeric:true,changed:()=>setState((){}))),
      Text(_money((_number(i.qty.text)??0)*(_number(i.amount.text)??0)),style:const TextStyle(fontWeight:FontWeight.w700)),
      IconButton(onPressed:saving||(!serviceOnly&&items.length==1)?null:()=>setState((){items.remove(i);i.dispose();}),icon:const Icon(Icons.delete_outline),tooltip:'Ürünü kaldır')
     ])),
     Align(alignment:Alignment.centerLeft,child:TextButton.icon(onPressed:saving||items.length>=30?null:()=>setState(()=>items.add(_Item())),icon:const Icon(Icons.add),label:const Text('Ürün ekle'))),
     Align(alignment:Alignment.centerRight,child:Text('Toplam: ${_money(total)}',style:const TextStyle(fontSize:22,fontWeight:FontWeight.w900,color:Color(0xff087951)))),
     const SizedBox(height:12),paymentFields(),
    ],
    if(status=='deferred')Align(alignment:Alignment.centerLeft,child:OutlinedButton.icon(onPressed:saving?null:chooseDate,icon:const Icon(Icons.calendar_month),label:Text('Yeni randevu: ${DateFormat('dd.MM.yyyy').format(date)}'))),
    const SizedBox(height:12),
    textField(status=='could_not_complete'?'Yapılmama nedeni':status=='deferred'?'Tehir nedeni':'İşlem notu',note,maxLines:3),
    if(error.isNotEmpty)Padding(padding:const EdgeInsets.only(top:10),child:Text(error,style:TextStyle(color:Theme.of(context).colorScheme.error))),
    const SizedBox(height:16),
    FilledButton(onPressed:saving?null:save,child:Text(saving?'Kaydediliyor…':'Sonucu kaydet')),
   ],
   if(widget.onAdvanced!=null&&!locked)TextButton(onPressed:saving?null:widget.onAdvanced,child:const Text('Ayrıntılı servis formu')),
   if(widget.onCancel!=null)TextButton(onPressed:saving?null:widget.onCancel,child:Text(locked?'Kapat':'Vazgeç'))
  ]);
 }
}

