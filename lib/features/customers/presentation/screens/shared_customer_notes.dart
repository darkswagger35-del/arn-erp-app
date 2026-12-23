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
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(call ? 'Arama kaydedildi.' : 'Not kaydedildi.'),
      ));
    } on PostgrestException catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(launched ? 'Arama açıldı ancak kayıt oluşturulamadı.' :
          error.code == '42501' ? 'Not ekleme yetkiniz doğrulanamadı.' :
          'Not kaydedilemedi. Bağlantıyı kontrol edip tekrar deneyin.')));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(launched ? 'Arama açıldı ancak işlem kaydı oluşturulamadı.' : call ? 'Arama başlatılamadı.' : 'Not kaydedilemedi. Tekrar deneyin.')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<String> get _legacyLines => (widget.existingNote ?? '')
      .split(RegExp(r'[\r\n]+'))
      .map((line) => line.trim()
        .replaceFirst(RegExp(r'^Eski not:\s*', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s*\|\s*Kaynak:.*$', caseSensitive: false), ''))
      .where((line) => line.isNotEmpty && !RegExp(
        r'^(MEHMET\s+(kaynak müşteri|geçmiş)|Kaynak:|Bakım periyodu:)',
        caseSensitive: false).hasMatch(line))
      .toList();

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: const Color(0xFFE1EAF0)),
      borderRadius: BorderRadius.circular(14),
    ),
    padding: const EdgeInsets.all(16),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        const Icon(Icons.chat_bubble_outline, color: Color(0xFF078C98), size: 20),
        const SizedBox(width: 8),
        const Expanded(child: Text('Notlar ve Görüşmeler',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Color(0xFF102033)))),
        IconButton(tooltip: 'Yenile', onPressed: _busy ? null : () => setState(() => _notes = _load()), icon: const Icon(Icons.refresh, size: 19)),
      ]),
      if (widget.canWrite) ...[
        const SizedBox(height: 6),
        TextField(controller: _input, enabled: !_busy, maxLength: 2000,
          minLines: 2, maxLines: 5, onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: 'Görüşme veya müşteri notu yazın...',
            filled: true, fillColor: const Color(0xFFF7FAFC), counterText: '',
            contentPadding: const EdgeInsets.all(12),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          )),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.icon(
            onPressed: _busy || _input.text.trim().isEmpty ? null : () => _save(),
            icon: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.check, size: 18),
            label: const Text('Notu kaydet')),
          OutlinedButton.icon(onPressed: _busy || widget.phone.trim().isEmpty ? null : () => _save(call: true),
            icon: const Icon(Icons.phone_outlined, size: 18), label: const Text('Müşteriyi ara')),
        ]),
        const SizedBox(height: 14),
      ],
      const Divider(height: 1),
      FutureBuilder<List<Map<String,dynamic>>>(future: _notes, builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) return const LinearProgressIndicator();
        if (snapshot.hasError) return const Padding(padding: EdgeInsets.symmetric(vertical: 14), child: Text('Notlar yüklenemedi. Yenilemeyi deneyin.'));
        final rows = snapshot.data ?? const [];
        if (rows.isEmpty) return const Padding(padding: EdgeInsets.symmetric(vertical: 16),
          child: Text('Henüz yeni not veya görüşme yok.', style: TextStyle(color: Color(0xFF65778A))));
        return Column(children: rows.map((row) {
          final date = DateTime.tryParse(row['created_at']?.toString() ?? '')?.toLocal();
          final when = date == null ? '' : DateFormat('dd.MM.yyyy HH:mm', 'tr_TR').format(date);
          final call = row['kind'] == 'call';
          return Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFE8EFF3)))),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CircleAvatar(radius: 15, backgroundColor: const Color(0xFFE0F5F6),
                child: Icon(call ? Icons.phone_outlined : Icons.notes_outlined, size: 16, color: const Color(0xFF087D89))),
              const SizedBox(width: 9),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Wrap(spacing: 8, runSpacing: 4, children: [
                  Text(row['author_name']?.toString() ?? 'Personel', style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF102033))),
                  Text(when, style: const TextStyle(fontSize: 12, color: Color(0xFF65778A))),
                ]),
                const SizedBox(height: 5),
                Text(row['body']?.toString() ?? ''),
              ])),
            ]),
          );
        }).toList());
      }),
      if (_legacyLines.isNotEmpty)
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 8),
          title: const Text('Önceki müşteri notları', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          children: _legacyLines.map((line) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Align(alignment: Alignment.centerLeft, child: Text(line)),
          )).toList(),
        ),
    ]),
  );
}
