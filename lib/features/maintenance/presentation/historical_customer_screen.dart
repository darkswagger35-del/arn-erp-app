import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/app_role.dart';
import '../../../core/widgets/management_shell.dart';
import '../../../core/services/supabase_client_provider.dart';
import '../data/maintenance_repository.dart';

class HistoricalCustomerScreen extends ConsumerStatefulWidget {
  const HistoricalCustomerScreen({required this.role, super.key});
  final AppRole role;

  @override
  ConsumerState<HistoricalCustomerScreen> createState() => _HistoricalCustomerScreenState();
}

class _HistoricalCustomerScreenState extends ConsumerState<HistoricalCustomerScreen> {
  final _formKey = GlobalKey<FormState>();
  final _firstName = TextEditingController();
  final _lastName = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _city = TextEditingController();
  final _district = TextEditingController();
  final _neighborhood = TextEditingController();
  final _address = TextEditingController();
  final _customerNote = TextEditingController();
  final List<_OldTransactionRow> _transactions = <_OldTransactionRow>[_OldTransactionRow()];
  bool _saving = false;
  bool _loadingProducts = true;
  List<MaintenanceProduct> _products = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadProducts());
  }

  Future<void> _loadProducts() async {
    try {
      final products = await _repo.getProducts();
      if (!mounted) return;
      setState(() {
        _products = products;
        _loadingProducts = false;
        for (final row in _transactions) {
          row.productId ??= products.isEmpty ? null : products.first.id;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingProducts = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Ürünler yüklenemedi: $e')));
    }
  }

  MaintenanceRepository get _repo => MaintenanceRepository(ref.read(supabaseClientProvider));

  @override
  void dispose() {
    for (final c in [_firstName, _lastName, _phone, _email, _city, _district, _neighborhood, _address, _customerNote]) {
      c.dispose();
    }
    for (final row in _transactions) { row.dispose(); }
    super.dispose();
  }

  String? _required(String? value) => value == null || value.trim().isEmpty ? 'Zorunlu alan' : null;

  void _addTransaction() => setState(() => _transactions.add(_OldTransactionRow(productId: _products.isEmpty ? null : _products.first.id)));

  void _removeTransaction(int index) {
    if (_transactions.length == 1) return;
    final row = _transactions.removeAt(index);
    row.dispose();
    setState(() {});
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_transactions.any((row) => row.productId == null)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Her işlem için mevcut ürünlerden birini seçin.')));
      return;
    }
    if (_transactions.any((row) => row.date == null)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Her işlem için tarih seçin.')));
      return;
    }
    setState(() => _saving = true);
    try {
      final customerId = await _repo.createSimpleHistoricalCustomer(
        firstName: _firstName.text,
        lastName: _lastName.text,
        phone: _phone.text,
        email: _email.text,
        city: _city.text,
        district: _district.text,
        neighborhood: _neighborhood.text,
        address: _address.text,
        customerNote: _customerNote.text,
        transactions: _transactions.map((row) => HistoricalTransactionInput(
          date: row.date!,
          productId: row.productId!,
          description: _products.firstWhere((p) => p.id == row.productId).name,
          quantity: double.tryParse(row.quantity.text.replaceAll(',', '.')) ?? 1,
          amount: double.tryParse(row.amount.text.replaceAll('.', '').replaceAll(',', '.')) ?? 0,
        )).toList(growable: false),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Müşteri ve işlem geçmişi kaydedildi.')));
      final prefix = widget.role == AppRole.secretary ? '/secretary' : '/manager';
      context.go('$prefix/customers/$customerId');
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Kayıt oluşturulamadı: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ManagementShell(
      role: widget.role,
      title: 'Eski Müşteri Kaydı',
      subtitle: 'Müşteri bilgilerini ve eski işlem satırlarını tek ekrandan kaydedin.',
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1180),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _Section(
                  title: 'Müşteri Bilgileri',
                  child: Column(children: [
                    Row(children: [
                      Expanded(child: TextFormField(controller: _firstName, decoration: const InputDecoration(labelText: 'Ad *'), validator: _required)),
                      const SizedBox(width: 12),
                      Expanded(child: TextFormField(controller: _lastName, decoration: const InputDecoration(labelText: 'Soyad *'), validator: _required)),
                    ]),
                    const SizedBox(height: 12),
                    Row(children: [
                      Expanded(child: TextFormField(controller: _phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Telefon *'), validator: _required)),
                      const SizedBox(width: 12),
                      Expanded(child: TextFormField(controller: _email, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'E-posta'))),
                    ]),
                    const SizedBox(height: 12),
                    Row(children: [
                      Expanded(child: TextFormField(controller: _city, decoration: const InputDecoration(labelText: 'İl'))),
                      const SizedBox(width: 12),
                      Expanded(child: TextFormField(controller: _district, decoration: const InputDecoration(labelText: 'İlçe'))),
                      const SizedBox(width: 12),
                      Expanded(child: TextFormField(controller: _neighborhood, decoration: const InputDecoration(labelText: 'Mahalle'))),
                    ]),
                    const SizedBox(height: 12),
                    TextFormField(controller: _address, minLines: 2, maxLines: 3, decoration: const InputDecoration(labelText: 'Adres', alignLabelWithHint: true)),
                    const SizedBox(height: 12),
                    TextFormField(controller: _customerNote, minLines: 2, maxLines: 3, decoration: const InputDecoration(labelText: 'Müşteri Notu', alignLabelWithHint: true)),
                  ]),
                ),
                const SizedBox(height: 18),
                _Section(
                  title: 'Eski İşlem Geçmişi',
                  child: Column(children: [
                    for (var i = 0; i < _transactions.length; i++) ...[
                      _TransactionEditor(
                        index: i,
                        row: _transactions[i],
                        products: _products,
                        loadingProducts: _loadingProducts,
                        canDelete: _transactions.length > 1,
                        onDelete: () => _removeTransaction(i),
                        requiredValidator: _required,
                      ),
                      if (i != _transactions.length - 1) const Divider(height: 28),
                    ],
                    const SizedBox(height: 14),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(onPressed: _addTransaction, icon: const Icon(Icons.add), label: const Text('+ İşlem Ekle')),
                    ),
                  ]),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: _saving ? null : _save,
                    icon: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.save_outlined),
                    label: Text(_saving ? 'Kaydediliyor...' : 'Müşteri ve Geçmişini Kaydet'),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _OldTransactionRow {
  _OldTransactionRow({this.productId});
  String? productId;
  final quantity = TextEditingController(text: '1');
  final amount = TextEditingController();
  DateTime? date;
  void dispose() { quantity.dispose(); amount.dispose(); }
}

class _TransactionEditor extends StatefulWidget {
  const _TransactionEditor({required this.index, required this.row, required this.products, required this.loadingProducts, required this.canDelete, required this.onDelete, required this.requiredValidator});
  final int index;
  final _OldTransactionRow row;
  final List<MaintenanceProduct> products;
  final bool loadingProducts;
  final bool canDelete;
  final VoidCallback onDelete;
  final String? Function(String?) requiredValidator;
  @override
  State<_TransactionEditor> createState() => _TransactionEditorState();
}

class _TransactionEditorState extends State<_TransactionEditor> {
  @override
  Widget build(BuildContext context) {
    final f = DateFormat('dd.MM.yyyy', 'tr_TR');
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Text('İşlem ${widget.index + 1}', style: const TextStyle(fontWeight: FontWeight.w800)),
        const Spacer(),
        if (widget.canDelete) IconButton(onPressed: widget.onDelete, tooltip: 'İşlemi kaldır', icon: const Icon(Icons.delete_outline, color: Colors.red)),
      ]),
      const SizedBox(height: 8),
      LayoutBuilder(builder: (context, constraints) {
        final narrow = constraints.maxWidth < 850;
        final fields = <Widget>[
          InkWell(
            onTap: () async {
              final d = await showDatePicker(context: context, initialDate: widget.row.date ?? DateTime.now(), firstDate: DateTime(1990), lastDate: DateTime.now());
              if (d != null) setState(() => widget.row.date = d);
            },
            child: InputDecorator(decoration: const InputDecoration(labelText: 'İşlem Tarihi *'), child: Text(widget.row.date == null ? 'Tarih seçin' : f.format(widget.row.date!))),
          ),
          DropdownButtonFormField<String>(
            value: widget.products.any((p) => p.id == widget.row.productId) ? widget.row.productId : null,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Kullanılan Malzeme / Yapılan İşlem *'),
            hint: Text(widget.loadingProducts ? 'Ürünler yükleniyor...' : 'Mevcut ürünlerden seçin'),
            items: widget.products.map((p) => DropdownMenuItem(value: p.id, child: Text(p.name, overflow: TextOverflow.ellipsis))).toList(),
            onChanged: widget.loadingProducts ? null : (v) => setState(() => widget.row.productId = v),
            validator: (v) => v == null ? 'Ürün seçin' : null,
          ),
          TextFormField(controller: widget.row.quantity, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Adet *'), validator: (v) => (double.tryParse((v ?? '').replaceAll(',', '.')) ?? 0) <= 0 ? 'Geçerli adet girin' : null),
          TextFormField(controller: widget.row.amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Tutar (₺)')),
        ];
        if (narrow) return Column(children: fields.expand((w) => [w, const SizedBox(height: 10)]).toList()..removeLast());
        return Row(children: [
          Expanded(flex: 2, child: fields[0]), const SizedBox(width: 10),
          Expanded(flex: 5, child: fields[1]), const SizedBox(width: 10),
          Expanded(flex: 1, child: fields[2]), const SizedBox(width: 10),
          Expanded(flex: 2, child: fields[3]),
        ]);
      }),
    ]);
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});
  final String title;
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFFDCE5EC))),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: Color(0xFF102033))),
      const SizedBox(height: 16),
      child,
    ]),
  );
}
