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
    required this.onFollowUp});
  final String customerId;
  final String companyId;
  final String phone;
  final String? existingNote;
  final bool canWrite;
  final Widget leftBelow;
  final Widget rightBelow;
  final ValueChanged<DateTime?> onFollowUp;

  @override
  SharedCustomerNotesState createState() => SharedCustomerNotesState();
}

class SharedCustomerNotesState extends State<SharedCustomerNotes> {
  final _input = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  late Future<List<Map<String, dynamic>>> _notes;
  bool _busy = false;
  String? _outcome;
  DateTime? _followUp;
  SupabaseClient get _client => Supabase.instance.client;

  @override
  void initState() { super.initState(); _notes = _load(); }
  @override
  void didUpdateWidget(covariant SharedCustomerNotes oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.customerId != widget.customerId || oldWidget.companyId != widget.companyId) {
      _input.clear(); _outcome = null; _followUp = null;
      _notes = _load();
    }
  }
  @override
  void dispose() { _input.dispose(); super.dispose(); }

  Future<List<Map<String, dynamic>>> _load() async {
    final company = widget.companyId;
    final customer = widget.customerId;
    if (company.isEmpty) throw StateError('Firma doğrulanamadı');
    final rows = <Map<String, dynamic>>[];
    while (true) {
      final page = List<Map<String,dynamic>>.from(await _client
          .from('motus_customer_notes')
          .select('id,kind,body,author_name,created_at,outcome,follow_up_date')
          .eq('company_id', company).eq('customer_id', customer)
          .order('created_at', ascending: false).order('id', ascending: false)
          .range(rows.length, rows.length + 99));
      if (page.isEmpty) break;
      rows.addAll(page);
    }
    final latest = rows.where((r) => r['outcome'] != null || r['follow_up_date'] != null).firstOrNull;
    final date = DateTime.tryParse(latest?['follow_up_date']?.toString() ?? '');
    if (mounted && widget.customerId == customer && widget.companyId == company) {
      widget.onFollowUp(date);
    }
    return rows;
  }

  Future<void> callCustomer() => _save(call: true);

  Future<void> _save({bool call = false}) async {
    if (_busy || !widget.canWrite || widget.companyId.isEmpty) return;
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

  bool get _canPickDate => _outcome != null && _outcome != 'wrong_number' && _outcome != 'do_not_call';
  List<String> get _legacyLines => (widget.existingNote ?? '')
      .split(RegExp(r'[\r\n]+'))
      .map((line) => line.trim().replaceFirst(RegExp(r'^Eski not:\s*', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s*\|\s*Kaynak:.*$', caseSensitive: false), ''))
      .where((line) => line.isNotEmpty && !RegExp(
        r'^(MEHMET\s+(kaynak müşteri|geçmiş)|Kaynak:|Bakım periyodu:)',
        caseSensitive: false).hasMatch(line)).toList();

  Widget _panel(Widget child) => Container(
    decoration: BoxDecoration(color: Colors.white, border: Border.all(color: const Color(0xFFDCE6F0)),
      borderRadius: BorderRadius.circular(12)),
    padding: const EdgeInsets.all(15), child: child);

  Widget _heading(String title) => Text(title, style: const TextStyle(
    color: Color(0xFF1857A8), fontSize: 17, fontWeight: FontWeight.w800));

  Widget _composer() => _panel(Form(key: _formKey, child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _heading('Arama sonucu ve not'),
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
      if (rows.isEmpty) return const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Henüz arama veya not kaydı yok.'));
      return Column(children: rows.map((row) {
        final date = DateTime.tryParse(row['created_at']?.toString() ?? '')?.toLocal();
        final when = date == null ? '' : DateFormat('dd.MM.yyyy HH:mm', 'tr_TR').format(date);
        final outcome = _outcomes[row['outcome']];
        final follow = DateTime.tryParse(row['follow_up_date']?.toString() ?? '');
        final body = row['body']?.toString() ?? '';
        return Container(
          width: double.infinity, margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xFFF4F8FC), borderRadius: BorderRadius.circular(9),
            border: const Border(left: BorderSide(color: Color(0xFF287BE5), width: 3))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              CircleAvatar(radius: 12, backgroundColor: const Color(0xFF2168CE), child: const Icon(Icons.person, size: 15, color: Colors.white)),
              Text(row['author_name']?.toString() ?? 'Personel', style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF102033))),
              Text(when, style: const TextStyle(fontSize: 11, color: Color(0xFF65778A))),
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
      ExpansionTile(tilePadding: EdgeInsets.zero, title: const Text('Önceki müşteri notları', style: TextStyle(fontSize: 13)),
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
