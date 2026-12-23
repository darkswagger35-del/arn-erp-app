import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

/// Append-only notes and call attempts. Author and timestamp are supplied by the server.
class SharedCustomerNotes extends StatefulWidget {
  const SharedCustomerNotes({super.key, required this.customerId,
    required this.companyId, required this.phone, this.existingNote, required this.canWrite});
  final String customerId;
  final String companyId;
  final String phone;
  final String? existingNote;
  final bool canWrite;

  @override
  State<SharedCustomerNotes> createState() => _SharedCustomerNotesState();
}

class _SharedCustomerNotesState extends State<SharedCustomerNotes> {
  final _input = TextEditingController();
  late Future<List<Map<String, dynamic>>> _notes;
  bool _busy = false;
  SupabaseClient get _client => Supabase.instance.client;

  @override
  void initState() { super.initState(); _notes = _load(); }
  @override
  void didUpdateWidget(covariant SharedCustomerNotes oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.customerId != widget.customerId || oldWidget.companyId != widget.companyId) {
      _input.clear();
      _notes = _load();
    }
  }
  @override
  void dispose() { _input.dispose(); super.dispose(); }

  Future<List<Map<String, dynamic>>> _load() async {
    if (widget.companyId.isEmpty) throw StateError('Firma doğrulanamadı');
    final rows = <Map<String, dynamic>>[];
    while (true) {
      final page = List<Map<String,dynamic>>.from(await _client
          .from('motus_customer_notes').select('id,kind,body,author_name,created_at')
          .eq('company_id', widget.companyId).eq('customer_id', widget.customerId)
          .order('created_at', ascending: false).order('id', ascending: false)
          .range(rows.length, rows.length + 99));
      if (page.isEmpty) return rows;
      rows.addAll(page);
    }
  }

  Future<void> _save({bool call = false}) async {
    if (_busy || !widget.canWrite || widget.companyId.isEmpty) return;
    final value = _input.text.trim();
    if (!call && value.isEmpty) return;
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
        'body': call ? 'Arama başlatıldı' : value,
      });
      if (!mounted || widget.customerId != customer || widget.companyId != company) return;
      if (!call) _input.clear();
      setState(() => _notes = _load());
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(launched ? 'Arama açıldı ancak işlem kaydı oluşturulamadı.' : call ? 'Arama başlatılamadı.' : 'Not kaydedilemedi. Tekrar deneyin.')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Icon(Icons.sticky_note_2_outlined, color: Color(0xFF0DB6C1)),
          const SizedBox(width: 8),
          const Expanded(child: Text('Müşteri Notları ve Görüşmeler', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
          IconButton(tooltip: 'Yenile', onPressed: _busy ? null : () => setState(() => _notes = _load()), icon: const Icon(Icons.refresh)),
        ]),
        if (widget.existingNote?.trim().isNotEmpty == true) ...[
          const SizedBox(height: 8),
          Text(widget.existingNote!, style: Theme.of(context).textTheme.bodyMedium),
          const Text('Önceden kayıtlı müşteri notu', style: TextStyle(color: Colors.grey, fontSize: 12)),
        ],
        const Divider(),
        FutureBuilder<List<Map<String,dynamic>>>(future: _notes, builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) return const LinearProgressIndicator();
          if (snapshot.hasError) return const Text('Notlar yüklenemedi. Yenilemeyi deneyin.');
          final rows = snapshot.data ?? const [];
          if (rows.isEmpty) return const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Henüz görüşme veya yeni not kaydı yok.'));
          return Column(children: rows.map((row) {
            final date = DateTime.tryParse(row['created_at']?.toString() ?? '')?.toLocal();
            final when = date == null ? '' : DateFormat('dd.MM.yyyy EEEE HH:mm', 'tr_TR').format(date);
            return ListTile(
              dense: true, contentPadding: EdgeInsets.zero,
              leading: Icon(row['kind'] == 'call' ? Icons.phone_in_talk_outlined : Icons.notes_outlined, color: const Color(0xFF0DB6C1)),
              title: Text(row['body']?.toString() ?? ''),
              subtitle: Text('${row['author_name'] ?? 'Personel'} · $when'),
            );
          }).toList());
        }),
        if (widget.canWrite) ...[
          const SizedBox(height: 10),
          TextField(controller: _input, maxLength: 2000, minLines: 2, maxLines: 4,
            decoration: const InputDecoration(hintText: 'Yeni müşteri notu...', border: OutlineInputBorder())),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(onPressed: _busy ? null : () => _save(), icon: const Icon(Icons.add), label: const Text('Not ekle')),
            OutlinedButton.icon(onPressed: _busy || widget.phone.trim().isEmpty ? null : () => _save(call: true),
              icon: const Icon(Icons.phone_outlined), label: const Text('Müşteriyi ara')),
          ]),
        ],
      ]),
    ),
  );
}
