import '../../../app/note_text.dart';
import '../../../app/simple_desk.dart' as desk;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/auth/app_role.dart';
import '../../../core/auth/auth_provider.dart';
import '../../../core/widgets/management_shell.dart';
import '../../customers/data/models/customer_model.dart';
import '../../customers/presentation/providers/customer_providers.dart';
import '../data/secretary_crm_provider.dart';
import '../data/secretary_crm_repository.dart';

class SecretaryFollowUpScreen extends ConsumerStatefulWidget {
  const SecretaryFollowUpScreen({super.key, this.mode = 'all'});
  final String mode;

  @override
  ConsumerState<SecretaryFollowUpScreen> createState() => _SecretaryFollowUpScreenState();
}

class _SecretaryFollowUpScreenState extends ConsumerState<SecretaryFollowUpScreen> {
  late Future<List<SecretaryLead>> _future;
  late Future<List<Map<String,dynamic>>> _cardFuture;
  final _searchController = TextEditingController();
  String? _interestFilter;
  String? _outcomeFilter;
  String _region = '';
  int _cardPage=0, _leadPage=0;
  String _query='';
  List<String> _regions=[];

  @override
  void initState() {
    super.initState();
    _future = _load();
    _cardFuture = _loadCards();
  }

  Future<List<SecretaryLead>> _load() => widget.mode == 'blacklist' ? Future.value([]) : ref
      .read(secretaryCrmRepositoryProvider)
      .listLeads(mode: widget.mode)
      .timeout(const Duration(seconds: 12));

  void _refresh() => setState(() { _future = _load(); _cardFuture = _loadCards(); });
  @override
  void didUpdateWidget(covariant SecretaryFollowUpScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mode != widget.mode) { _cardPage=0;_leadPage=0;_region='';_interestFilter=null;_outcomeFilter=null;_future = _load(); _cardFuture = _loadCards(); }
  }
  Future<List<Map<String,dynamic>>> _loadCards() async {
    final client = ref.read(secretaryCrmRepositoryProvider).client;
    if (widget.mode == 'closed' || widget.mode == 'won') return [];
    final mode=widget.mode;
    final today = DateFormat('yyyy-MM-dd').format(DateTime.now().toUtc().add(const Duration(hours:3)));
    final rows=<Map<String,dynamic>>[];
    while(true){
      dynamic q;
      if(mode=='blacklist'){
        q=client.from('motus_customer_blacklist').select('customer_id,reason,created_at,customers(full_name,phone,district,city,notes)');
        q=q.order('created_at',ascending:false).order('customer_id');
      }else{
        q=client.from(mode=='unanswered'?'motus_missed_calls':'motus_card_callbacks').select('customer_id,full_name,phone,body,author_name,outcome,follow_up_date');
        switch(mode){
          case 'today': case 'now': q=q.eq('follow_up_date',today); break;
          case 'future': q=q.gt('follow_up_date',today); break;
          case 'overdue': q=q.lt('follow_up_date',today); break;
          case 'unanswered': q=q.eq('outcome','unanswered'); break;
        }
        q=q.order('follow_up_date',ascending:true).order('customer_id');
      }
      final part=List<Map<String,dynamic>>.from(await q.range(rows.length,rows.length+249).timeout(const Duration(seconds:10)));
      rows.addAll(part);
      if(part.length<250)break;
    }
    if(mode=='blacklist')return rows.map((r)=><String,dynamic>{...r,...(r['customers'] as Map<String,dynamic>? ?? {})}).toList();
    // Single batched customer lookup per chunk, never a request for each row.
    final ids=rows.map((r)=>r['customer_id'].toString()).toSet().toList();
    final customers=<String,Map<String,dynamic>>{};
    for(var i=0;i<ids.length;i+=150){
      final part=await client.from('customers').select('id,city,district').inFilter('id',ids.skip(i).take(150).toList()).timeout(const Duration(seconds:10));
      for(final r in part){customers[r['id'].toString()]=r;}
    }
    return rows.map((r)=><String,dynamic>{...r,...(customers[r['customer_id'].toString()]??{})}).toList();
  }
  Future<void> _openCustomer(dynamic id) async {
    final role=ref.read(authControllerProvider).profile?.role;
    final prefix=role==AppRole.secretary?'secretary':'manager';
    await context.push('/$prefix/customers/$id');
    if(mounted)_refresh();
  }
  String _cardStatus(String? outcome)=>switch(outcome){
    'unanswered'=>'Telefonu açmadı','later'||'call_later'=>'İleri tarihli','busy'=>'Meşgul','contacted'=>'Görüşüldü','reached'=>'Görüşüldü',
    'maintenance_done'=>'Bakım yaptırmış','wrong_number'=>'Numara hatalı','do_not_call'=>'Aranmayacak',_=>outcome==null?'Takipte':_outcomeLabel(outcome)
  };
  Widget _pageTitle(String title,int count,int page,ValueChanged<int> change){
    final max=count==0?0:(count-1)~/50;
    return Row(children:[desk.heading(title),const SizedBox(width:8),desk.deskBadge('$count kayıt',desk.blue),const Spacer(),
      IconButton(onPressed:page>0?()=>change(page-1):null,icon:const Icon(Icons.chevron_left)),Text('${page+1} / ${max+1}'),
      IconButton(onPressed:page<max?()=>change(page+1):null,icon:const Icon(Icons.chevron_right))]);
  }
  Widget _cardCallbacks() => FutureBuilder<List<Map<String,dynamic>>>(
    future: _cardFuture, builder:(context,snap) {
      if(snap.hasError) return desk.panel(ListTile(title:const Text('Müşteri takip kayıtları yüklenemedi.'),trailing:TextButton(onPressed:_refresh,child:const Text('Tekrar dene'))));
      if(!snap.hasData) return desk.panel(const LinearProgressIndicator());
      final black=widget.mode=='blacklist';
      final rows = snap.data!.where((r)=>desk.deskSearch(_query,[r['full_name'],r['phone'],visibleNote(r['body']),visibleNote(r['notes']),r['reason'],r['author_name'],r['district']])&&(_region.isEmpty||_region==r['district'])&&(_outcomeFilter==null||black||(r['outcome']==_outcomeFilter||(_outcomeFilter=='call_later'&&r['outcome']=='later')))).toList();
      final current=_cardPage.clamp(0,rows.isEmpty?0:(rows.length-1)~/50).toInt();
      return desk.panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        _pageTitle(black?'Kara listedeki müşteriler':'Müşteri geri aramaları',rows.length,current,(v)=>setState(()=>_cardPage=v)),
        desk.deskGrid(['Müşteri','Telefon','Bölge',black?'Kara liste tarihi':'Arama tarihi','Not / arayan','Durum',''],[192,236,144,128,275,185,92],
          rows.skip(current*50).take(50).map((r){
           final note=visibleNote(black?r['notes']:r['body']);
           final author=firstName(r['author_name']);
           final date=black?r['created_at']:r['follow_up_date'];
           final status=black?(r['reason']?.toString()??'Kara liste'):_cardStatus(r['outcome']?.toString());
           final group=black?'Kara liste':widget.mode=='future'?'İleri tarihli':widget.mode=='today'?'Bugün aranacak':widget.mode=='overdue'?'Geciken':'Takipte';
           return <Widget>[
             desk.deskPerson(r['full_name']?.toString()??'Müşteri',category:group,onTap:()=>_openCustomer(r['customer_id'])),
             desk.deskPhone(r['phone'],enabled:!black,whatsapp:!black),
             desk.deskText([r['city'],r['district']].where((v)=>v!=null&&v.toString().isNotEmpty).join(' / ')),
             desk.deskText(date==null?'—':desk.stamp(date),bold:true),
             Tooltip(message:note,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[if(author.isNotEmpty)desk.deskText(author,bold:true),desk.deskText(note)])),
             Align(alignment:Alignment.centerLeft,child:desk.deskBadge(status,black?Colors.red.shade800:widget.mode=='overdue'?Colors.orange.shade900:desk.blue)),
             desk.deskDetail(()=>_openCustomer(r['customer_id']))
           ];
          }).toList()),
      ]));
    });

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String get _title => switch (widget.mode) {
        'blacklist' => 'Kara Liste',
        'closed' => 'Kapandı',
        'tracking' => 'Takiptekiler',
        'unanswered' => 'Cevapsız Çağrılar',
        'today' => 'Bugün Aranacak',
        'overdue' => 'Geciken Takipler',
        'now' => 'Şimdi Aranacak',
        'future' => 'İleri tarihli aramalar',
        _ => 'Takip Listesi',
      };

  @override
  Widget build(BuildContext context) {
    return ManagementShell(
      role: ref.watch(authControllerProvider).role ?? AppRole.secretary,
      title: _title,
      
      actions: [
        if(widget.mode != 'blacklist') FilledButton.icon(
          onPressed: _newLead,
          icon: const Icon(Icons.person_add_alt_1_rounded),
          label: const Text('Yeni Başvuru'),
        ),
        const SizedBox(width: 8),
        IconButton.filledTonal(onPressed: _refresh, icon: const Icon(Icons.refresh_rounded)),
      ],
      child: ListView(
        padding:const EdgeInsets.all(18),
        children:[
          desk.panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            desk.heading('Takip grupları'),const SizedBox(height:12),_bucketRow(context),
          ])),
          FutureBuilder<List<Map<String,dynamic>>>(future:_cardFuture,builder:(context,snapshot){
            _regions=(snapshot.data??[]).map((r)=>r['district']?.toString()??'').where((v)=>v.isNotEmpty).toSet().toList()..sort();
            return _filterPanel();
          }),
          _cardCallbacks(),
          if(widget.mode!='blacklist')FutureBuilder<List<SecretaryLead>>(future:_future,builder:(context,snapshot){
            if(snapshot.hasError)return desk.panel(ListTile(title:const Text('Reklam başvuruları yüklenemedi.'),trailing:TextButton(onPressed:_refresh,child:const Text('Tekrar dene'))));
            if(!snapshot.hasData)return desk.panel(const LinearProgressIndicator());
            final rows=_applyLocalFilters(_defensiveFilter(snapshot.data??[]));
            final current=_leadPage.clamp(0,rows.isEmpty?0:(rows.length-1)~/50).toInt();
            return desk.panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              _pageTitle('Reklam başvuruları',rows.length,current,(v)=>setState(()=>_leadPage=v)),
              desk.deskGrid(['Başvuru','Telefon','Görüşme','Arama tarihi','Not','Durum','İşlemler'],[190,240,145,145,240,145,225],rows.skip(current*50).take(50).map(_leadCells).toList())
            ]));
          }),
        ],
      ),
    );
  }

  List<SecretaryLead> _applyLocalFilters(List<SecretaryLead> input) {
    final q = _query;
    return input.where((lead) {
      final haystack = [
        lead.fullName,
        lead.phone,
        lead.source ?? '',
        lead.note ?? '',
        _outcomeLabel(lead.outcomeCode),
        _interestLabel(lead.interestType),
        lead.referenceName ?? '',
        lead.quotedPrice?.toString() ?? '',
      ].join(' ').toLowerCase();
      final searchOk = desk.deskSearch(q,[haystack,lead.phone]);
      final interestOk = _interestFilter == null || lead.interestType == _interestFilter;
      final outcomeOk = _outcomeFilter == null || lead.outcomeCode == _outcomeFilter;
      return searchOk && interestOk && outcomeOk;
    }).toList(growable: false);
  }

  Widget _filterPanel() => desk.panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    desk.heading('Müşteri arama ve filtreleme'),const SizedBox(height:12),
    desk.line([
      desk.field('Müşteri adı / telefon / not',TextField(controller:_searchController,decoration:desk.dec,onSubmitted:(_)=>_applyFilters()),300),
      desk.pick('Bölge (müşteri)',_regions.contains(_region)?_region:'',_regions,(v)=>setState((){_region=v;_cardPage=0;}),width:170),
      if(widget.mode!='blacklist')...[
        desk.pick('Görüşme (reklam)',_interestFilter??'',['device_demo','filter','fault','maintenance','reference','other'],(v)=>setState((){_interestFilter=v.isEmpty?null:v;_leadPage=0;}),names:{for(final v in ['device_demo','filter','fault','maintenance','reference','other'])v:_interestLabel(v)},width:190),
        desk.pick('Sonuç',_outcomeFilter??'',['unanswered','busy','call_later','thinking','price_given','not_interested'],(v)=>setState((){_outcomeFilter=v.isEmpty?null:v;_cardPage=_leadPage=0;}),names:{for(final v in ['unanswered','busy','call_later','thinking','price_given','not_interested'])v:_outcomeLabel(v)},width:175),
      ],
      desk.button('Filtrele',_applyFilters),TextButton(onPressed:(){_searchController.clear();setState((){_query='';_region='';_interestFilter=null;_outcomeFilter=null;_cardPage=_leadPage=0;});},child:const Text('Sıfırla')),
    ])
  ]));
  void _applyFilters()=>setState((){_query=_searchController.text;_cardPage=_leadPage=0;});

  List<SecretaryLead> _defensiveFilter(List<SecretaryLead> input) {
    const closedCodes = {'not_interested', 'other_service', 'wrong_number', 'out_of_area'};
    bool isClosed(SecretaryLead lead) => lead.status == 'closed' || closedCodes.contains(lead.outcomeCode);
    bool isWon(SecretaryLead lead) => lead.status == 'won' || lead.outcomeCode == 'job_won';

    return input.where((lead) {
      switch (widget.mode) {
        case 'closed':
          return isClosed(lead) && !isWon(lead);
        case 'tracking':
        case 'unanswered':
        case 'today':
        case 'overdue':
        case 'now':
        case 'future':
          return !isClosed(lead) && !isWon(lead);
        default:
          // Ana Takip Listesi sadece sekreterin hâlâ aksiyon alacağı kayıtları gösterir.
          return !isClosed(lead) && !isWon(lead);
      }
    }).toList(growable: false);
  }

  Widget _bucketRow(BuildContext context) {
    final items = const [
      ('Takipte', 'tracking', Icons.schedule_rounded, Color(0xFFF59E0B)),
      ('Bugün Ara', 'today', Icons.phone_in_talk_rounded, Color(0xFFEA8A1A)),
      ('İleri Tarih', 'future', Icons.event_outlined, Color(0xFF2563EB)),
      ('Kara Liste', 'blacklist', Icons.block, Color(0xFFE75454)),
      ('Cevapsız', 'unanswered', Icons.phone_missed_rounded, Color(0xFF7C5CE7)),
      ('Geciken', 'overdue', Icons.warning_amber_rounded, Color(0xFFE75454)),
      ('Kapandı', 'closed', Icons.cancel_outlined, Color(0xFF66778A)),
    ];
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: items.map((item) {
        final selected = widget.mode == item.$2;
        return ChoiceChip(
          selected: selected,
          avatar: Icon(item.$3, size: 18, color: item.$4),
          label: Text(item.$1),
          onSelected: (_) => context.go('/secretary/follow-ups/${item.$2}'),
        );
      }).toList(growable: false),
    );
  }

  List<Widget> _leadCells(SecretaryLead lead) {
    final follow=lead.followUpAt?.toLocal();
    final note=visibleNote(lead.note);
    return [
      desk.deskPerson(lead.fullName,category:'Reklam',onTap:lead.customerId?.isNotEmpty==true?()=>_openCustomer(lead.customerId):null),
      desk.deskPhone(lead.phone,enabled:lead.status!='closed'),
      Column(crossAxisAlignment:CrossAxisAlignment.start,children:[desk.deskText(_interestLabel(lead.interestType),bold:true),if((lead.quotedPrice??0)>0)desk.deskText('₺${NumberFormat.decimalPattern('tr_TR').format(lead.quotedPrice)}')]),
      desk.deskText(follow==null?'—':DateFormat('dd.MM.yyyy HH:mm').format(follow),bold:true),
      Tooltip(message:note,child:desk.deskText(note)),
      Align(alignment:Alignment.centerLeft,child:desk.deskBadge(_outcomeLabel(lead.outcomeCode),_statusColor(lead))),
      Wrap(spacing:5,runSpacing:5,children:[
        if(lead.status!='won')OutlinedButton(onPressed:()=>_setOutcome(lead),child:Text(lead.status=='closed'?'Takibe al':'Sonuç')),
        if(lead.status!='won')desk.button(lead.customerId?.isNotEmpty==true?'Servis aç':'İş aldım',()=>_convertToJob(lead)),
        if(lead.customerId?.isNotEmpty==true)desk.deskDetail(()=>_openCustomer(lead.customerId)),
      ]),
    ];
  }

  String _interestLabel(String? value) => switch (value) {
        'device_demo' => 'Cihaz demosu',
        'filter' => 'Filtre',
        'fault' => 'Arıza',
        'maintenance' => 'Bakım',
        'reference' => 'Referans müşteri',
        'other' => 'Diğer',
        _ => 'Belirtilmedi',
      };

  Future<void> _newLead() async {
    final name = TextEditingController();
    final phone = TextEditingController();
    final source = TextEditingController(text: 'WhatsApp Reklam');
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Yeni Başvuru'),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, decoration: const InputDecoration(labelText: 'Ad Soyad *')),
            const SizedBox(height: 12),
            TextField(controller: phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Telefon *')),
            const SizedBox(height: 12),
            TextField(controller: source, decoration: const InputDecoration(labelText: 'Kaynak', hintText: 'WhatsApp Reklam')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Vazgeç')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Kaydet')),
        ],
      ),
    );
    if (ok != true) return;
    if (name.text.trim().length < 2 || phone.text.replaceAll(RegExp(r'\D'), '').length < 10) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ad soyad ve geçerli telefon girin.')));
      return;
    }
    await ref.read(secretaryCrmRepositoryProvider).createLead(
          fullName: name.text,
          phone: phone.text,
          source: source.text,
        );
    _refresh();
  }

  Future<void> _setOutcome(SecretaryLead lead) async {
    var code = lead.outcomeCode ?? 'unanswered';
    final note = TextEditingController(text: visibleNote(lead.note));
    final price = TextEditingController(text: lead.quotedPrice == null ? '' : lead.quotedPrice!.toStringAsFixed(0));
    final reference = TextEditingController(text: lead.referenceName ?? '');
    String? interestType = lead.interestType;
    DateTime? follow = lead.followUpAt?.toLocal();
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('${lead.fullName} • Görüşme Sonucu'),
          content: SizedBox(
            width: 520,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<String>(
                value: code,
                decoration: const InputDecoration(labelText: 'Sonuç'),
                items: const [
                  DropdownMenuItem(value: 'unanswered', child: Text('Cevapsız')),
                  DropdownMenuItem(value: 'busy', child: Text('Meşgul')),
                  DropdownMenuItem(value: 'call_later', child: Text('Daha sonra ara')),
                  DropdownMenuItem(value: 'thinking', child: Text('Düşünüyor')),
                  DropdownMenuItem(value: 'price_given', child: Text('Fiyat bilgisi verildi')),
                  DropdownMenuItem(value: 'not_interested', child: Text('İstemiyor')),
                  DropdownMenuItem(value: 'other_service', child: Text('Başka yerde yaptırdı')),
                  DropdownMenuItem(value: 'wrong_number', child: Text('Yanlış numara')),
                  DropdownMenuItem(value: 'out_of_area', child: Text('Bölge dışı')),
                ],
                onChanged: (v) => setDialogState(() => code = v ?? code),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                value: interestType,
                decoration: const InputDecoration(labelText: 'Görüşme / İlgi Türü'),
                items: const [
                  DropdownMenuItem<String?>(value: null, child: Text('Belirtilmedi')),
                  DropdownMenuItem(value: 'device_demo', child: Text('Cihaz demosu')),
                  DropdownMenuItem(value: 'filter', child: Text('Filtre')),
                  DropdownMenuItem(value: 'fault', child: Text('Arıza')),
                  DropdownMenuItem(value: 'maintenance', child: Text('Bakım')),
                  DropdownMenuItem(value: 'reference', child: Text('Referans müşteri')),
                  DropdownMenuItem(value: 'other', child: Text('Diğer')),
                ],
                onChanged: (v) => setDialogState(() => interestType = v),
              ),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: TextField(controller: price, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Verilen Fiyat', prefixText: '₺ '))),
                const SizedBox(width: 10),
                Expanded(child: TextField(controller: reference, decoration: const InputDecoration(labelText: 'Referans Müşteri / Kaynak'))),
              ]),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () async {
                  final now = DateTime.now();
                  final pickedDate = await showDatePicker(context: context, initialDate: follow ?? now, firstDate: now.subtract(const Duration(days: 1)), lastDate: now.add(const Duration(days: 365)));
                  if (pickedDate == null || !context.mounted) return;
                  final pickedTime = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(follow ?? now.add(const Duration(hours: 1))));
                  if (pickedTime == null) return;
                  setDialogState(() => follow = DateTime(pickedDate.year, pickedDate.month, pickedDate.day, pickedTime.hour, pickedTime.minute));
                },
                icon: const Icon(Icons.schedule_rounded),
                label: Text(follow == null ? 'Geri arama zamanı seç' : DateFormat('dd.MM.yyyy HH:mm').format(follow!)),
              ),
              const SizedBox(height: 12),
              TextField(controller: note, maxLines: 3, decoration: const InputDecoration(labelText: 'Not')),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Vazgeç')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Kaydet')),
          ],
        ),
      ),
    );
    if (result != true) return;
    await ref.read(secretaryCrmRepositoryProvider).setOutcome(
          leadId: lead.id,
          outcomeCode: code,
          note: note.text,
          followUpAt: follow,
          interestType: interestType,
          quotedPrice: double.tryParse(price.text.replaceAll('.', '').replaceAll(',', '.')),
          referenceName: reference.text,
        );
    _refresh();
  }

  Future<void> _convertToJob(SecretaryLead lead) async {
    final existingCustomerId = lead.customerId?.trim() ?? '';
    if (existingCustomerId.isNotEmpty) {
      try {
        final crm = ref.read(secretaryCrmRepositoryProvider);
        try {
          final existing = await crm.client
              .from('customers')
              .select('id,is_active')
              .eq('id', existingCustomerId)
              .maybeSingle();
          if (existing != null && existing['is_active'] != true) {
            await ref
                .read(customerRepositoryProvider)
                .toggleActive(existingCustomerId, true);
          }
        } catch (_) {}
        await crm.markWon(leadId: lead.id, customerId: existingCustomerId);
        if (mounted) {
          context.push('/secretary/service-requests/new/$existingCustomerId');
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Yeni servis açılamadı: $e')),
          );
        }
      }
      return;
    }

    final city = TextEditingController();
    final district = TextEditingController();
    final address = TextEditingController();
    final note = TextEditingController(text: visibleNote(lead.note));
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('İşi Aldım • Müşteriyi Aktifleştir'),
        content: SizedBox(
          width: 520,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('${lead.fullName} • ${lead.phone}', style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 14),
            TextField(controller: city, decoration: const InputDecoration(labelText: 'Şehir *')),
            const SizedBox(height: 10),
            TextField(controller: district, decoration: const InputDecoration(labelText: 'İlçe *')),
            const SizedBox(height: 10),
            TextField(controller: address, maxLines: 2, decoration: const InputDecoration(labelText: 'Açık Adres *')),
            const SizedBox(height: 10),
            TextField(controller: note, maxLines: 2, decoration: const InputDecoration(labelText: 'Müşteri Notu')),
            const SizedBox(height: 8),
            const Text('Kaydedince müşteri aktif olur ve servis talebi ekranı açılır.', style: TextStyle(color: Color(0xFF718096))),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Vazgeç')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Aktif Müşteri Yap')),
        ],
      ),
    );
    if (ok != true) return;
    if (city.text.trim().isEmpty || district.text.trim().isEmpty || address.text.trim().isEmpty) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Şehir, ilçe ve açık adres zorunlu.')));
      return;
    }
    try {
      final crm = ref.read(secretaryCrmRepositoryProvider);
      String? customerId;
      try {
        final existing = await crm.client
            .from('customers')
            .select('id,is_active')
            .eq('phone', lead.phone.trim())
            .filter('deleted_at', 'is', null)
            .limit(1)
            .maybeSingle();
        customerId = existing?['id']?.toString();
        if (customerId != null && customerId.isNotEmpty && existing?['is_active'] != true) {
          await ref.read(customerRepositoryProvider).toggleActive(customerId, true);
        }
      } catch (_) {}

      if (customerId == null || customerId.isEmpty) {
        final customer = await ref.read(customerRepositoryProvider).createCustomer(
              CustomerModel(
                customerType: CustomerType.individual,
                fullName: lead.fullName,
                phone: lead.phone,
                city: city.text.trim(),
                district: district.text.trim(),
                address: address.text.trim(),
                notes: note.text.trim().isEmpty ? null : note.text.trim(),
                isActive: true,
                registrationDate: DateTime.now(),
              ),
            );
        customerId = customer.id;
      }
      if (customerId == null || customerId.isEmpty) throw StateError('Müşteri kaydı oluşmadı.');
      await crm.markWon(leadId: lead.id, customerId: customerId);
      if (mounted) context.push('/secretary/service-requests/new/$customerId');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('İş aktif müşteriye çevrilemedi: $e')));
    }
  }

  Future<void> _call(String phone) async {
    final digits = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    await launchUrl(Uri.parse('tel:$digits'));
  }

  Color _statusColor(SecretaryLead lead) {
    if (lead.status == 'closed') return const Color(0xFFE75454);
    if (lead.status == 'won') return const Color(0xFF18A866);
    if (lead.outcomeCode == 'unanswered') return const Color(0xFF7C5CE7);
    return const Color(0xFFF59E0B);
  }

  IconData _statusIcon(SecretaryLead lead) {
    if (lead.status == 'closed') return Icons.cancel_outlined;
    if (lead.status == 'won') return Icons.check_circle_outline_rounded;
    if (lead.outcomeCode == 'unanswered') return Icons.phone_missed_rounded;
    return Icons.schedule_rounded;
  }

  String _outcomeLabel(String? value) => switch (value) {
        'unanswered' => 'Cevapsız',
        'busy' => 'Meşgul',
        'call_later' => 'Daha sonra ara',
        'thinking' => 'Düşünüyor',
        'price_given' => 'Fiyat verildi',
        'not_interested' => 'İstemiyor',
        'other_service' => 'Başka yerde yaptırdı',
        'wrong_number' => 'Yanlış numara',
        'out_of_area' => 'Bölge dışı',
        'job_won' => 'İş alındı',
        _ => 'Yeni başvuru',
      };
}


