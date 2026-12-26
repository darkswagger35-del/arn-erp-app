import '../../../../app/note_text.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

const _outcomes = <String, String>{
  'unanswered': 'Telefonu açmadı',
  'later': 'İleri tarihte aranacak',
  'contacted': 'Görüşüldü',
  'maintained': 'Bakım yaptırmış',
  'wrong_number': 'Numara hatalı',
  'do_not_call': 'Aranmayacak',
};

class SharedCustomerNotes extends StatefulWidget {
  const SharedCustomerNotes({super.key, required this.customerId,
    required this.companyId, required this.phone, this.existingNote,
    required this.canWrite, required this.leftBelow, required this.rightBelow,
    required this.onFollowUp,this.lastCompletedAt});
  final String customerId;
  final String companyId;
  final String phone;
  final String? existingNote;
  final bool canWrite;
  final Widget leftBelow;
  final Widget rightBelow;
  final ValueChanged<DateTime?> onFollowUp;
  final DateTime? lastCompletedAt;

  @override
  SharedCustomerNotesState createState() => SharedCustomerNotesState();
}

class SharedCustomerNotesState extends State<SharedCustomerNotes> {
  final _input = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  late Future<List<Map<String, dynamic>>> _notes;
  bool _busy = false;
  String _reason='';
  bool _blocked = false;
  bool _blockLoaded = false;
  String? _outcome;
  DateTime? _followUp;
  SupabaseClient get _client => Supabase.instance.client;

  @override
  void initState() { super.initState(); _notes = _load(); _loadBlock(); }
  @override
  void didUpdateWidget(covariant SharedCustomerNotes oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.customerId != widget.customerId || oldWidget.companyId != widget.companyId) {
      _input.clear(); _outcome = null; _followUp = null;
      _notes = _load(); _blocked = false; _blockLoaded = false; _loadBlock();
    } else if(oldWidget.lastCompletedAt!=widget.lastCompletedAt) { _notes=_load(); }
  }
  @override
  void dispose() { _input.dispose(); super.dispose(); }

  Future<List<Map<String,dynamic>>> _loadLinked(String customer) async {
    try {
      final legacy=await _client.rpc('motus_linked_lead_notes',params:{'p_customer':customer}).timeout(const Duration(seconds:6));
      return List<Map<String,dynamic>>.from(legacy as List);
    } catch (_) {return [];}
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final company = widget.companyId;
    final customer = widget.customerId;
    if (company.isEmpty) throw StateError('Firma doğrulanamadı');
    final linked=_loadLinked(customer);
    final rows = <Map<String, dynamic>>[];
    while (true) {
      final page = List<Map<String,dynamic>>.from(await _client
          .from('motus_customer_notes')
          .select('id,kind,body,author_name,created_at,outcome,follow_up_date,edited_at')
          .eq('company_id', company).eq('customer_id', customer).isFilter('removed_at',null)
          .order('created_at', ascending: false).order('id', ascending: false)
          .range(rows.length, rows.length + 99).timeout(const Duration(seconds:10)));
      if (page.isEmpty) break;
      rows.addAll(page); if(page.length<100) break;
    }
    // Preserve old customer-linked application notes without copying them or
    // claiming a different author. New call records supersede old follow-ups.
    final legacyRows=await linked;
    final callRows=rows.any((r)=>r['outcome']!=null)?rows:legacyRows;
    final latest = callRows.where((r) {
      final recorded=DateTime.tryParse(r['created_at']?.toString()??'');
      return (r['outcome'] != null || r['follow_up_date'] != null) && (widget.lastCompletedAt==null||(recorded!=null&&recorded.isAfter(widget.lastCompletedAt!)));
    }).firstOrNull;
    final date = DateTime.tryParse(latest?['follow_up_date']?.toString() ?? '');
    if (mounted && widget.customerId == customer && widget.companyId == company) {
      widget.onFollowUp(date);
    }
    rows.addAll(legacyRows);
    rows.sort((a,b)=>(b['created_at']??'').toString().compareTo((a['created_at']??'').toString()));
    return rows;
  }

  Future<void> callCustomer() => _save(call: true);

  Future<void> _save({bool call = false}) async {
    if (_busy || !widget.canWrite || widget.companyId.isEmpty) return;
    if (call && (!_blockLoaded || _blocked)) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Kara liste durumunu kontrol edin.'))); return; }
    final value = _input.text.trim();
    if (!call && !_formKey.currentState!.validate()) return;
    if (!call && value.isEmpty && _outcome == null) return;
    final customer = widget.customerId;
    final company = widget.companyId;
    setState(() => _busy = true);
    var launched = false;
    try {
      if (call) {
        final phone = widget.phone.replaceAll(RegExp(r'[^0-9+]'), '');
        if (phone.isEmpty) throw StateError('Telefon numarası bulunamadı');
        launched = await launchUrl(Uri(scheme: 'tel', path: phone));
        if (!launched) throw StateError('Arama uygulaması açılamadı');
      }
      await _client.from('motus_customer_notes').insert({
        'customer_id': customer, 'company_id': company,
        'kind': call ? 'call' : 'note',
        'body': call ? 'Arama başlatıldı' : value.isEmpty ? _outcomes[_outcome]! : value,
        if (!call) 'outcome': _outcome,
        if (!call) 'follow_up_date': _followUp == null ? null : DateFormat('yyyy-MM-dd').format(_followUp!),
      });
      if (!mounted || widget.customerId != customer || widget.companyId != company) return;
      if (!call) { _input.clear(); _outcome = null; _followUp = null; }
      setState(() => _notes = _load());
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(call ? 'Arama kaydedildi.' : 'Not kaydedildi.')));
    } on PostgrestException catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(launched ? 'Arama açıldı ancak kayıt oluşturulamadı.' :
          error.code == '42501' ? 'Not ekleme yetkiniz doğrulanamadı.' : 'Not kaydedilemedi. Tekrar deneyin.')));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(launched ? 'Arama açıldı ancak kayıt oluşturulamadı.' : call ? 'Arama başlatılamadı.' : 'Not kaydedilemedi. Tekrar deneyin.')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadBlock() async {
    final customer = widget.customerId;
    final company = widget.companyId;
    try {
      final row = await _client.from('motus_customer_blacklist').select('reason').eq('company_id', company).eq('customer_id', customer).maybeSingle().timeout(const Duration(seconds: 8));
      if (mounted && widget.customerId == customer && widget.companyId == company) setState(() { _reason=visibleNote(row?['reason']); _blocked = row != null; _blockLoaded = true; });
    } catch (_) { if (mounted) setState(() => _blockLoaded = false); }
  }

  Future<void> _toggleBlock() async {
    final ctrl = TextEditingController();
    final wasBlocked = _blocked;
    final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text(wasBlocked ? 'Kara listeden çıkar' : 'Kara listeye al'),
      content: wasBlocked ? const Text('Müşteri tekrar arama ve bakım listelerine dahil olabilir.') : TextField(controller: ctrl, maxLength: 500, decoration: const InputDecoration(labelText: 'Sebep', hintText: 'Müşteri aranmak istemiyor')),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Onayla'))]));
    final reason = ctrl.text.trim();
    ctrl.dispose();
    if (confirmed != true || !mounted) return;
    try {
      await _client.rpc('motus_set_blacklist',params:{'p_customer':widget.customerId,'p_block':!wasBlocked,'p_reason':reason});
      await _loadBlock();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(wasBlocked ? 'Kara listeden çıkarıldı.' : 'Kara listeye alındı.')));
    } catch (_) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Kara liste işlemi kaydedilemedi.'))); }
  }

  Future<void> _editNote(Map<String,dynamic> row) async {
    final ctrl = TextEditingController(text: visibleNote(row['body']));
    String? outcome = row['outcome']?.toString();
    DateTime? follow = DateTime.tryParse(row['follow_up_date']?.toString() ?? '');
    final key = GlobalKey<FormState>();
    final saved = await showDialog<bool>(context: context,builder: (ctx) => StatefulBuilder(builder:(ctx, update) => AlertDialog(
      title: const Text('Arama kaydını düzenle'),
      content: SizedBox(width: 480, child: Form(key:key, child: Column(mainAxisSize:MainAxisSize.min,children:[
        DropdownButtonFormField<String>(value: outcome ?? '', isExpanded:true, decoration:const InputDecoration(labelText:'Arama sonucu'),
          items:[const DropdownMenuItem(value:'',child:Text('Sadece not')), ..._outcomes.entries.map((e)=>DropdownMenuItem(value:e.key,child:Text(e.value)))],
          onChanged:(v)=>update(() { outcome = v == '' ? null : v; if (outcome == null || outcome == 'wrong_number' || outcome == 'do_not_call') follow=null; })),
        const SizedBox(height:12),
        Row(children:[Expanded(child:OutlinedButton.icon(icon:const Icon(Icons.calendar_today),label:Text(follow == null ? 'Tekrar arama tarihi' : DateFormat('dd.MM.yyyy').format(follow!)),
          onPressed:outcome == null || outcome == 'wrong_number' || outcome == 'do_not_call' ? null : () async {
            final picked=await showDatePicker(context:ctx,initialDate:follow ?? DateTime.now(),firstDate:DateTime(2020),lastDate:DateTime(2100));
            if(picked!=null) update(()=>follow=picked);
          })), if(follow!=null) IconButton(onPressed:()=>update(()=>follow=null),icon:const Icon(Icons.close))]),
        const SizedBox(height:12),
        TextFormField(controller:ctrl,minLines:2,maxLines:4,maxLength:2000,decoration:const InputDecoration(labelText:'Not'),
          validator:(v)=>(v?.trim().isEmpty ?? true) && outcome==null ? 'Not veya sonuç gerekli' : null),
      ]))),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Vazgeç')),
        FilledButton(onPressed:(){ if(!key.currentState!.validate()) return; if(outcome=='later' && follow==null) {ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Tekrar arama tarihi seçin.')));return;} Navigator.pop(ctx,true);},child:const Text('Kaydet'))],
    )));
    final value=ctrl.text.trim(); ctrl.dispose();
    if(saved!=true || !mounted) return;
    try {
      await _client.from('motus_customer_notes').update({'kind':'note','body':value.isEmpty ? _outcomes[outcome] : value,'outcome':outcome,'follow_up_date':follow==null?null:DateFormat('yyyy-MM-dd').format(follow!)}).eq('id',row['id']).eq('company_id',widget.companyId).eq('customer_id',widget.customerId).select('id').single();
      if(mounted) setState(()=>_notes=_load());
    } catch (_) {if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Arama kaydı düzenlenemedi.')));}
  }

  bool get _canPickDate => _outcome != null && _outcome != 'wrong_number' && _outcome != 'do_not_call';
  Future<void> _remove(Map<String,dynamic> row) async {
    final customer=widget.customerId;
    if(!widget.canWrite || await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Arama kaydı silinsin mi?'),content:const Text('Bu kayıt ortak geçmişten kaldırılacak.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Vazgeç')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Sil'))]))!=true || !mounted || customer!=widget.customerId) return;
    try {
      await _client.from('motus_customer_notes').update({'removed_at':DateTime.now().toUtc().toIso8601String()}).eq('id',row['id']).eq('company_id',widget.companyId).eq('customer_id',customer).select('id').single();
      if(mounted) setState(()=>_notes=_load());
    } catch (_) {
      if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Kayıt silinemedi. Geçmişi yenileyin.')));
    }
  }

  List<String> get _legacyLines => visibleNote(widget.existingNote).split('\n').where((e)=>e.isNotEmpty).toList();

  Widget _panel(Widget child) => Container(
    decoration: BoxDecoration(color: Colors.white, border: Border.all(color: const Color(0xFFDCE6F0)),
      borderRadius: BorderRadius.circular(12)),
    padding: const EdgeInsets.all(15), child: child);

  Widget _heading(String title) => Text(title, style: const TextStyle(
    color: Color(0xFF1857A8), fontSize: 17, fontWeight: FontWeight.w800));

  Widget _composer() => _panel(Form(key: _formKey, child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children:[Expanded(child:_heading('Arama sonucu ve not')), if(_blockLoaded) OutlinedButton.icon(onPressed:_toggleBlock,icon:Icon(_blocked?Icons.check_circle_outline:Icons.block,size:16),label:Text(_blocked?'Kara listeden çıkar':'Kara listeye al'),style:OutlinedButton.styleFrom(foregroundColor:_blocked?Colors.green:Colors.red)) else IconButton(onPressed:_loadBlock,icon:const Icon(Icons.refresh),tooltip:'Kara liste durumunu yenile')]),
      if(_blocked) Padding(padding:const EdgeInsets.only(top:8),child:Text('Kara listede · $_reason',style:TextStyle(color:Colors.red))),
      const SizedBox(height: 14),
      LayoutBuilder(builder: (context, size) {
        final result = DropdownButtonFormField<String>(
          value: _outcome, isExpanded: true,
          decoration: const InputDecoration(labelText: 'Arama sonucu', border: OutlineInputBorder(), isDense: true),
          hint: const Text('Sonuç seçin (isteğe bağlı)'),
          items: [
            const DropdownMenuItem<String>(value: null, child: Text('Sadece not')),
            ..._outcomes.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value))),
          ],
          onChanged: _busy ? null : (value) => setState(() { _outcome = value; if (!_canPickDate) _followUp = null; }),
        );
        final date = InkWell(
          onTap: !_canPickDate || _busy ? null : () async {
            final now = DateTime.now();
            final selected = await showDatePicker(context: context,
              initialDate: _followUp ?? now, firstDate: DateTime(now.year, now.month, now.day),
              lastDate: DateTime(now.year + 5), locale: const Locale('tr','TR'));
            if (selected != null && mounted) setState(() => _followUp = selected);
          },
          child: FormField<DateTime>(validator: (_) => _outcome == 'later' && _followUp == null ? 'Tekrar arama tarihi seçin' : null,
            builder: (field) => InputDecorator(decoration: InputDecoration(
              labelText: 'Tekrar arama tarihi', border: const OutlineInputBorder(), isDense: true,
              enabled: _canPickDate, errorText: field.errorText,
              suffixIcon: _followUp == null ? const Icon(Icons.calendar_today_outlined, size: 18)
                : IconButton(icon: const Icon(Icons.close, size: 17), onPressed: _busy ? null : () => setState(() => _followUp = null))),
              child: Text(_followUp == null ? 'gg.aa.yyyy' : DateFormat('dd.MM.yyyy').format(_followUp!)))),
        );
        return size.maxWidth < 420
          ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [result, const SizedBox(height: 12), date])
          : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: result), const SizedBox(width: 10), Expanded(child: date)]);
      }),
      const SizedBox(height: 12),
      TextFormField(controller: _input, enabled: !_busy, maxLength: 2000, minLines: 2, maxLines: 5,
        onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(labelText: 'Not', hintText: 'Görüşme notu...',
          border: OutlineInputBorder(), counterText: '')),
      const SizedBox(height: 10),
      FilledButton(
        style: FilledButton.styleFrom(backgroundColor: const Color(0xFF1766D3), minimumSize: const Size.fromHeight(42),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
        onPressed: _busy || (_input.text.trim().isEmpty && _outcome == null) ? null : () => _save(),
        child: Text(_busy ? 'Kaydediliyor...' : 'Notu kaydet')),
    ],
  )));

  Widget _history() => _panel(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Row(children: [Expanded(child: _heading('Arama geçmişi')),
      IconButton(tooltip: 'Yenile', onPressed: _busy ? null : () => setState(() => _notes = _load()), icon: const Icon(Icons.refresh, size: 18))]),
    FutureBuilder<List<Map<String,dynamic>>>(future: _notes, builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) return const LinearProgressIndicator();
      if (snapshot.hasError) return const Text('Arama geçmişi yüklenemedi. Yenileyin.');
      final rows = snapshot.data ?? const [];
      if(rows.isEmpty && _legacyLines.isNotEmpty) return const SizedBox.shrink();
      if (rows.isEmpty) return const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Henüz arama veya not kaydı yok.'));
      return Column(children: rows.map((row) {
        final date = DateTime.tryParse(row['created_at']?.toString() ?? '')?.toLocal();
        final when = date == null ? '' : DateFormat('dd.MM.yyyy HH:mm', 'tr_TR').format(date);
        final outcome = _outcomes[row['outcome']];
        final follow = DateTime.tryParse(row['follow_up_date']?.toString() ?? '');
        final body = visibleNote(row['body']);
        return Container(
          width: double.infinity, margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xFFF4F8FC), borderRadius: BorderRadius.circular(9),
            border: const Border(left: BorderSide(color: Color(0xFF287BE5), width: 3))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              CircleAvatar(radius: 12, backgroundColor: const Color(0xFF2168CE), child: const Icon(Icons.person, size: 15, color: Colors.white)),
              Text(firstName(row['author_name'] ?? 'Personel'), style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF102033))),
              Text(when, style: const TextStyle(fontSize: 11, color: Color(0xFF65778A))),
              if(row['edited_at'] != null) const Text('Düzenlendi',style:TextStyle(fontSize:11,color:Colors.grey)),
              if(widget.canWrite&&row['legacy']!=true) IconButton(tooltip:'Düzenle',icon:const Icon(Icons.edit_outlined,size:17),onPressed:()=>_editNote(row)),
              if(widget.canWrite&&row['legacy']!=true) IconButton(tooltip:'Sil',icon:const Icon(Icons.delete_outline,color:Colors.red,size:18),onPressed:()=>_remove(row)),
            ]),
            if (outcome != null) ...[
              const SizedBox(height: 7),
              Container(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(color: const Color(0xFFE0F4EB), borderRadius: BorderRadius.circular(5)),
                child: Text(outcome, style: const TextStyle(fontSize: 12, color: Color(0xFF16704D), fontWeight: FontWeight.w700))),
            ],
            if (body != outcome) ...[ const SizedBox(height: 5), Text(body) ],
            if (follow != null) ...[const SizedBox(height: 5), Text('Tekrar arama: ${DateFormat('dd.MM.yyyy').format(follow)}', style: const TextStyle(fontSize: 12, color: Color(0xFF6550A5)))],
          ]),
        );
      }).toList());
    }),
    if (_legacyLines.isNotEmpty)
      ExpansionTile(initiallyExpanded:true,tilePadding: EdgeInsets.zero, title: const Text('Önceki müşteri notları', style: TextStyle(fontSize: 13)),
        children: _legacyLines.map((line) => Align(alignment: Alignment.centerLeft, child: Padding(padding: const EdgeInsets.all(4), child: Text(line)))).toList()),
  ]));

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, size) {
    final left = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.canWrite) ...[_composer(), const SizedBox(height: 12)], widget.leftBelow]);
    final right = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _history(), const SizedBox(height: 12), widget.rightBelow]);
    return size.maxWidth >= 850
      ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 6, child: left), const SizedBox(width: 12), Expanded(flex: 5, child: right)])
      : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (widget.canWrite) ...[_composer(), const SizedBox(height: 12)],
        right, const SizedBox(height: 12), widget.leftBelow]);
  });
}


