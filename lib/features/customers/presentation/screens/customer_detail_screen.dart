import '../../../../app/job_result_screen.dart';
import '../../../../core/widgets/management_shell.dart' show WorkspaceNavigation;
import '../../../../app/note_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/auth/app_role.dart';
import '../../../../core/widgets/service_request_edit_dialog.dart';
import '../../../maintenance/data/maintenance_repository.dart';
import '../../../settings/data/company_app_settings.dart';
import '../../data/models/customer_model.dart';
import '../providers/customer_providers.dart';
import 'customer_module_shell.dart';
import 'shared_customer_notes.dart';
import '../../../maintenance/data/legacy_customer_import.dart';

class CustomerDetailScreen extends ConsumerStatefulWidget {
  const CustomerDetailScreen({super.key, required this.role, required this.customerId});
  final AppRole role;
  final String customerId;

  @override
  ConsumerState<CustomerDetailScreen> createState() => _CustomerDetailScreenState();
}

class _CustomerDetailScreenState extends ConsumerState<CustomerDetailScreen> {
  late Future<_CustomerCardData> _cardData;
  final _notesKey = GlobalKey<SharedCustomerNotesState>();
  DateTime? _followUpDate;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => ref.read(customerControllerProvider).loadCustomer(widget.customerId));
    _cardData = _loadCardData();
  }

  String _prefix() => widget.role == AppRole.secretary ? '/secretary' : widget.role == AppRole.technician ? '/technician' : '/manager';

  Future<_CustomerCardData> _loadCardData() async {
    final client = Supabase.instance.client;

    List<Map<String, dynamic>> services = const [];
    List<Map<String, dynamic>> devices = const [];
    List<CustomerMaintenanceRecord> history = const [];

    try {
      final rows = await client
          .from('service_requests')
          .select(
            'id, service_type, status, price, planned_date, completed_at, created_at, updated_at, created_by_name_snapshot, description, completion_note, cancellation_reason, technician_unavailable_reason, technician_unavailable_note, planned_product_id, planned_product_name, planned_quantity, planned_unit_price, assigned_technician_id, assigned_technician_name_snapshot, service_items(product_name, quantity, unit_price, line_total)',
          )
          .eq('customer_id', widget.customerId)
          .order('created_at', ascending: false)
          .limit(50);
      services = List<Map<String, dynamic>>.from(rows);
      final technicianIds = services
          .map((row) => row['assigned_technician_id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList(growable: false);
      final technicianNames = <String, String>{};
      if (technicianIds.isNotEmpty) {
        try {
          final profiles = List<Map<String, dynamic>>.from(
            await client.from('profiles').select('id, full_name').inFilter('id', technicianIds),
          );
          for (final profile in profiles) {
            final id = profile['id']?.toString() ?? '';
            final name = profile['full_name']?.toString().trim() ?? '';
            if (id.isNotEmpty && name.isNotEmpty) technicianNames[id] = name;
          }
        } catch (_) {}
      }
      for (final row in services) {
        final id = row['assigned_technician_id']?.toString() ?? '';
        final snapshot = row['assigned_technician_name_snapshot']?.toString().trim() ?? '';
        row['_technician_name'] = technicianNames[id] ?? snapshot;
      }
    } catch (_) {
      // Eski müşteri kayıtları service_requests tablosunda bulunmayabilir.
    }

    try {
      final rows = await client
          .from('customer_devices')
          .select()
          .eq('customer_id', widget.customerId)
          .order('created_at', ascending: false);
      devices = List<Map<String, dynamic>>.from(rows);
    } catch (_) {
      // Cihaz kaydı olmaması müşteri kartının kalanını engellememeli.
    }

    try {
      history = await MaintenanceRepository(client).getCustomerRecords(
        widget.customerId,
      );
    } catch (_) {
      // Excel/eski kayıt tabloları hazır değilse güncel servisler yine gösterilir.
    }

    return _CustomerCardData(
      services: services,
      devices: devices,
      history: history,
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(customerControllerProvider).state;
    final customer = state.currentCustomer;
    final appSettings = ref.watch(companyAppSettingsProvider).asData?.value ??
        const CompanyAppSettings(companyId: '');
    final canEditCustomer = widget.role == AppRole.admin ||
        widget.role == AppRole.manager ||
        (widget.role == AppRole.secretary
            ? appSettings.permission('secretary_edit_customers', fallback: true)
            : appSettings.permission('technician_edit_customers', fallback: true));
    final canCreateService = widget.role == AppRole.admin ||
        widget.role == AppRole.manager ||
        (widget.role == AppRole.secretary
            ? appSettings.permission('secretary_create_service', fallback: true)
            : appSettings.permission('technician_create_service'));
    final canEditCompleted = widget.role == AppRole.admin ||
        widget.role == AppRole.manager ||
        (widget.role == AppRole.secretary
            ? appSettings.permission('secretary_edit_completed_service', fallback: true)
            : appSettings.permission('technician_edit_completed_service'));
    return CustomerModuleShell(
      role: widget.role,
      title: 'Müşteri Kartı',
      actions: [
        if (customer != null && widget.role == AppRole.technician) ...[
          if (canCreateService) ...[
            FilledButton.icon(onPressed: () => context.push('${_prefix()}/service-requests/new/${customer.id}'), icon: const Icon(Icons.add), label: const Text('Yeni Servis Talebi')),
            const SizedBox(width: 10),
          ],
          if (canEditCustomer)
            OutlinedButton.icon(onPressed: () => context.push('${_prefix()}/customers/${customer.id}/edit'), icon: const Icon(Icons.edit_outlined), label: const Text('Düzenle')),
        ],
      ],
      child: state.isLoading
          ? const Center(child: CircularProgressIndicator())
          : customer == null || customer.id != widget.customerId
              ? const Center(child: Text('Müşteri bulunamadı.'))
              : FutureBuilder<_CustomerCardData>(
                  future: _cardData,
                  builder: (context, snapshot) => _content(
                    customer,
                    snapshot.data ?? const _CustomerCardData(services: [], devices: [], history: []),
                    canEditCompleted: canEditCompleted,
                    canEditCustomer: canEditCustomer,
                    canCreateService: canCreateService,
                  ),
                ),
    );
  }

  Widget _content(
    CustomerModel c,
    _CustomerCardData data, {
    required bool canEditCompleted,
    required bool canEditCustomer,
    required bool canCreateService,
  }) {
    final legacyHistory =
        data.history.where((item) => item.serviceId == null).toList(growable: false);
    final completedServiceRows = data.services
        .where((e) => e['status']?.toString() == 'completed')
        .toList(growable: false);
    final completedRequests = completedServiceRows.length;
    final completed = completedRequests + legacyHistory.length;
    final pending = data.services
        .where((e) => const {'pending','assigned','in_progress','approved','deferred'}.contains(e['status']?.toString()))
        .length;
    // Ciro ve toplam servis yalnızca GERÇEKTEN tamamlanan işlerden hesaplanır.
    // İptal/gidilemedi/açık talepler müşteri kartında not olarak tutulur ama satışa sayılmaz.
    final requestTotal = completedServiceRows.fold<double>(
      0,
      (sum, row) => sum + ((row['price'] as num?)?.toDouble() ?? 0),
    );
    final historyTotal = legacyHistory.fold<double>(
      0,
      (sum, row) => sum + row.amount,
    );
    final total = requestTotal + historyTotal;
    final totalServiceCount = completedServiceRows.length + legacyHistory.length;
    final lastServiceDate = _latestServiceDate(data);
    final sharedCard = widget.role != AppRole.technician;
    if (sharedCard) {
      return _sharedCustomerCard(c, data, totalServiceCount, pending, total,
          lastServiceDate, canEditCompleted, canEditCustomer, canCreateService);
    }
    return ListView(
      padding: const EdgeInsets.all(22),
      children: [
        Row(children: [TextButton.icon(onPressed: () => WorkspaceNavigation.back(context,GoRouterState.of(context).uri.toString(),'${_prefix()}/customers'), icon: const Icon(Icons.arrow_back), label: const Text('Müşteriler')), const Text(' / Müşteri Kartı', style: TextStyle(color: Colors.grey))]),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(24),
          decoration: _box(),
          child: LayoutBuilder(builder: (context, x) {
            final narrow = x.maxWidth < 850;
            final info = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CircleAvatar(radius: 42, backgroundColor: const Color(0xFF0DB6C1), child: Text(_initials(c.displayName), style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800))),
              const SizedBox(width: 18),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [Flexible(child: Text(c.displayName, style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w900, color: Color(0xFF102033)))), const SizedBox(width: 10), _status(c.isActive)]),
                const SizedBox(height: 18),
                Wrap(spacing: 25, runSpacing: 12, children: [
                  _info(Icons.phone_outlined, c.phone),
                  _info(Icons.email_outlined, c.email ?? '-'),
                  _info(Icons.location_on_outlined, '${c.city ?? '-'} / ${c.district ?? '-'}\n${c.address}'),
                  if (!sharedCard) _info(Icons.notes_outlined, c.notes?.trim().isNotEmpty == true ? visibleNote(c.notes) : 'Not eklenmemiş'),
                ]),
              ])),
            ]);
            final summary = Container(
              width: narrow ? double.infinity : 330,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(color: const Color(0xFFF8FAFC), borderRadius: BorderRadius.circular(14)),
              child: Column(children: [
                _line('Müşteri No', '#${widget.customerId.substring(0, 8)}'),
                _line('Kayıt Tarihi', _date(c.registrationDate ?? c.createdAt)),
                _line('Toplam Servis', '$totalServiceCount'),
                _line('Toplam Tutar', NumberFormat.currency(locale: 'tr_TR', symbol: '₺').format(total)),
                _line('Son Servis', _date(lastServiceDate)),
              ]),
            );
            return narrow ? Column(children: [info, const SizedBox(height: 18), summary]) : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: info), const SizedBox(width: 18), summary]);
          }),
        ),
        const SizedBox(height: 16),
        GridView.count(
          crossAxisCount: MediaQuery.sizeOf(context).width < 900 ? 2 : 5,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          childAspectRatio: 2.3,
          children: [
            _metric('Toplam Servis', '$totalServiceCount', Icons.calendar_month_outlined, const Color(0xFF2788E8)),
            _metric('Tamamlanan', '$completed', Icons.check_circle_outline, const Color(0xFF19A764)),
            _metric('Bekleyen', '$pending', Icons.schedule_outlined, const Color(0xFFF59E0B)),
            _metric('Kayıtlı Cihaz', '${data.devices.length}', Icons.devices_other_outlined, const Color(0xFF7457E8)),
            _metric('Toplam Tutar', NumberFormat.compactCurrency(locale: 'tr_TR', symbol: '₺').format(total), Icons.account_balance_wallet_outlined, const Color(0xFF0DB6C1)),
          ],
        ),
        const SizedBox(height: 16),
        LayoutBuilder(builder: (context, x) {
          final narrow = x.maxWidth < 900;
          final devices = _section('Kayıtlı Cihazlar', Icons.devices_other_outlined, data.devices.isEmpty
              ? const [Padding(padding: EdgeInsets.all(22), child: Text('Kayıtlı cihaz bulunamadı.'))]
              : data.devices.map((d) => ListTile(leading: const CircleAvatar(child: Icon(Icons.water_drop_outlined)), title: Text((d['brand'] ?? d['device_type'] ?? 'Su Arıtma Cihazı').toString(), style: const TextStyle(fontWeight: FontWeight.w800)), subtitle: Text('Model: ${d['model'] ?? '-'} • Seri No: ${d['serial_number'] ?? '-'}'), trailing: _status((d['is_active'] as bool?) ?? true))).toList());
          final historyWidgets = _serviceHistoryWidgets(data, canEdit: canEditCompleted);
          final services = _section(
            'Tamamlanan İşlemler ve Servis Geçmişi',
            Icons.history,
            historyWidgets.isEmpty
                ? const [Padding(padding: EdgeInsets.all(22), child: Text('Tamamlanan servis veya eski işlem kaydı bulunamadı.'))]
                : historyWidgets,
          );
          final openWidgets = _openServiceWidgets(data);
          final failedWidgets = _failedServiceWidgets(data);
          final serviceTracking = Column(children: [
            services,
            if (openWidgets.isNotEmpty) ...[
              const SizedBox(height: 16),
              _section('Açık Servis Talepleri', Icons.pending_actions_outlined, openWidgets),
            ],
            if (failedWidgets.isNotEmpty) ...[
              const SizedBox(height: 16),
              _section('Gidilemedi / İptal Geçmişi', Icons.warning_amber_rounded, failedWidgets),
            ],
          ]);
          return narrow
              ? Column(children: sharedCard ? [serviceTracking, const SizedBox(height: 16), devices] : [devices, const SizedBox(height: 16), serviceTracking])
              : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: devices), const SizedBox(width: 16), Expanded(child: serviceTracking)]);
        }),
      ],
    );
  }


  Widget _sharedCustomerCard(
    CustomerModel c, _CustomerCardData data, int totalServiceCount,
    int pending, double total, DateTime? lastServiceDate, bool canEditCompleted,
    bool canEditCustomer, bool canCreateService,
  ) {
    final records = [...data.history]..sort((a,b) => b.performedAt.compareTo(a.performedAt));
    final latest = records.firstOrNull;
    final maintenance = records.where((r) => r.nextMaintenanceDate != null).firstOrNull;
    final next = maintenance?.nextMaintenanceDate;
    final period = (next == null || maintenance == null) ? null :
        (next.year - maintenance.performedAt.year) * 12 + next.month - maintenance.performedAt.month;
    final today = DateUtils.dateOnly(DateTime.now());
    final overdue = next != null && DateUtils.dateOnly(next).isBefore(today);
    final lastCompleted = data.services.where((r) => r['status'] == 'completed').toList()
      ..sort((a,b) => (b['completed_at'] ?? b['created_at'] ?? '').toString().compareTo((a['completed_at'] ?? a['created_at'] ?? '').toString()));
    final lastRequest = lastCompleted.firstOrNull;
    final recordedDates=lastCompleted.map((r)=>DateTime.tryParse(r['updated_at']?.toString()??'')).whereType<DateTime>().toList()..sort((a,b)=>b.compareTo(a));
    final requestDate = DateTime.tryParse((lastRequest?['completed_at'] ?? lastRequest?['created_at'] ?? '').toString());
    final lastItemNames = (lastRequest?['service_items'] as List? ?? const []).whereType<Map>()
      .map((item) => item['product_name']?.toString() ?? '').where((name) => name.isNotEmpty).join(' + ');
    final lastProduct = latest != null && (requestDate == null || !requestDate.isAfter(latest.performedAt))
      ? latest.productName : lastItemNames.isNotEmpty ? lastItemNames : (lastRequest?['planned_product_name']?.toString() ?? latest?.productName ?? '—');
    final canWrite = widget.role == AppRole.admin || widget.role == AppRole.manager || widget.role == AppRole.secretary;
    final entries = <_CardTableRow>[];
    for (final r in data.history.where((r) => r.serviceId == null)) {
      entries.add(_CardTableRow(r.performedAt, r.productName, r.amount, r.quantity,
        canEditCompleted ? () => _editHistoryRecord(r) : null));
    }
    for (final r in lastCompleted) {
      final date = DateTime.tryParse((r['completed_at'] ?? r['planned_date'] ?? r['created_at'])?.toString() ?? '');
      if (date == null) continue;
      final items = (r['service_items'] as List? ?? const []).whereType<Map>().toList();
      if (items.isEmpty) {
        entries.add(_CardTableRow(date, r['planned_product_name']?.toString() ?? _serviceLabel(r['service_type']?.toString()),
          (r['price'] as num?)?.toDouble() ?? 0, (r['planned_quantity'] as num?)?.toDouble() ?? 1,
          canEditCompleted ? () => _editServiceRecord(r) : null));
      } else {
        for (final item in items) {
          entries.add(_CardTableRow(date, item['product_name']?.toString() ?? 'Servis işlemi',
            (item['line_total'] as num?)?.toDouble() ?? 0, (item['quantity'] as num?)?.toDouble() ?? 1,
            canEditCompleted ? () => _editServiceRecord(r) : null));
        }
      }
    }
    entries.sort((a,b) => b.date.compareTo(a.date));
    final grouped = <String,List<_CardTableRow>>{};
    for (final e in entries) {
      grouped.putIfAbsent(_dateWithDay(e.date), () => []).add(e);
    }

    final history = Container(
      decoration: _box(), padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xFF2379E5), Color(0xFF1948A8)]),
            borderRadius: BorderRadius.circular(8)),
          child: const Text('İşlem geçmişi', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800))),
        const SizedBox(height: 10),
        if (entries.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('Henüz tamamlanmış işlem yok.')),
        ...grouped.entries.map((group) => Container(
          margin: const EdgeInsets.only(bottom: 9),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFFD8E6F5))),
          child: ExpansionTile(initiallyExpanded: true, tilePadding: const EdgeInsets.symmetric(horizontal: 10),
            backgroundColor: Colors.white, collapsedBackgroundColor: const Color(0xFFDDEBFF),
            shape: const Border(), collapsedShape: const Border(),
            title: Row(children: [
              Expanded(child: Text(group.key, style: const TextStyle(fontSize: 14, color: Color(0xFF174C96), fontWeight: FontWeight.w800))),
              Text('${group.value.length} işlem', style: const TextStyle(fontSize: 11, color: Color(0xFF526C8E))),
            ]),
            children: [
              Container(color: const Color(0xFFEDF4FC), padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: const Row(children: [
                  Expanded(flex: 4, child: Text('Ürün', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700))),
                  Expanded(flex: 2, child: Text('Tutar', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700))),
                  SizedBox(width: 44, child: Text('Adet', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700))),
                  SizedBox(width: 42),
                ])),
              ...group.value.map((entry) => Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFFE7EEF5)))),
                child: Row(children: [
                  Expanded(flex: 4, child: Text(entry.title, style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF163F78)))),
                  Expanded(flex: 2, child: Text(NumberFormat.currency(locale:'tr_TR',symbol:'₺',decimalDigits:entry.amount % 1 == 0 ? 0 : 2).format(entry.amount),
                    style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF08764B)))),
                  SizedBox(width: 44, child: Text(entry.quantity.toStringAsFixed(entry.quantity % 1 == 0 ? 0 : 2))),
                  SizedBox(width: 42, child: entry.edit == null ? null : IconButton(tooltip:'İşlemi düzenle', onPressed: entry.edit, icon: const Icon(Icons.edit_outlined,size:18))),
                ]),
              )),
            ]),
        )),
        if (canEditCustomer && canEditCompleted) OutlinedButton.icon(
          style: OutlinedButton.styleFrom(backgroundColor: const Color(0xFFE5EFFF), foregroundColor: const Color(0xFF174C96),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
          onPressed: () => context.push('${_prefix()}/customers/${c.id}/edit'),
          icon: const Icon(Icons.add, size: 18), label: const Text('Tamamlanmış işlem ekle / düzenle')),
      ]),
    );
    final openRows = data.services.where((r) => const {'pending','assigned','in_progress','approved','deferred'}.contains(r['status'])).toList();
    final open = <Widget>[
      if (openRows.isNotEmpty)
        Container(color: const Color(0xFFEDF4FC), padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: const Row(children: [
            Expanded(flex: 2, child: Text('Tarih', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700))),
            Expanded(flex: 3, child: Text('Ürün', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700))),
            Expanded(flex: 2, child: Text('Durum', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700))),
            Expanded(flex: 2, child: Text('İşi alan', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700))),
            SizedBox(width: 38),
          ])),
      ...openRows.map((r) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFFE7EEF5)))),
        child: Row(children: [
          Expanded(flex: 2, child: Text(_date(DateTime.tryParse((r['planned_date'] ?? r['created_at'])?.toString() ?? '')), style: const TextStyle(fontSize: 12))),
          Expanded(flex: 3, child: Text(r['planned_product_name']?.toString() ?? _serviceLabel(r['service_type']?.toString()), style: const TextStyle(fontWeight: FontWeight.w700))),
          Expanded(flex: 2, child: Text(switch(r['status']) {'deferred'=>'Tehir','assigned' => 'Atandı', 'in_progress' => 'Sürüyor', _ => 'Bekliyor'}, style: const TextStyle(fontSize: 12))),
          Expanded(flex: 2, child: Text(r['created_by_name_snapshot']?.toString() ?? '—', style: const TextStyle(fontSize: 12))),
          SizedBox(width: 38, child: canEditCompleted ? IconButton(tooltip: 'İş sonucu gir', onPressed: () async {final saved=await showJobResult(context,r['id'].toString());if(mounted&&saved)setState(()=>_cardData=_loadCardData());}, icon: const Icon(Icons.fact_check_outlined, size: 17)) : null),
        ]),
      )),
    ];
    final failed = _failedServiceWidgets(data);
    final right = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _section('Alınan işler / randevular', Icons.event_outlined,
        open.isEmpty ? const [Padding(padding: EdgeInsets.all(14), child: Text('Aktif randevu bulunmuyor.'))] : open),
      if (failed.isNotEmpty) ...[const SizedBox(height: 12),
        _section('İptal / yapılamayan işler', Icons.warning_amber_rounded, failed)],
      if (data.devices.isNotEmpty) ...[const SizedBox(height: 12),
        _section('Kayıtlı cihazlar', Icons.devices_other_outlined, data.devices.map((d) => ListTile(
          title: Text((d['brand'] ?? d['device_type'] ?? 'Su Arıtma Cihazı').toString()),
          subtitle: Text('Model: ${d['model'] ?? '-'} • Seri No: ${d['serial_number'] ?? '-'}'))).toList())],
    ]);
    final tiles = [
      _detailTile('Adres', '${c.city ?? ''} / ${c.district ?? ''} · ${c.address}', const Color(0xFFEDF4FD)),
      _detailTile('Alternatif telefon', c.alternativePhone?.trim().isNotEmpty == true ? _displayPhone(c.alternativePhone!) : '—', const Color(0xFFEDF4FD)),
      _detailTile('Son ürün', lastProduct, const Color(0xFFEAF9F2)),
      _detailTile('Son bakım / işlem', _date(lastServiceDate), const Color(0xFFEAF9F2)),
      _detailTile('Sonraki bakım', next == null ? '—' : '${_date(next)}${overdue ? ' · Gecikmiş' : ''}', const Color(0xFFFFF0D8), color: const Color(0xFF8A4A06)),
      _detailTile('Özel arama tarihi', _followUpDate == null ? '—' : _date(_followUpDate), const Color(0xFFF1EDFB), color: const Color(0xFF6550A5)),
      _detailTile('Bakım periyodu', period != null && period > 0 ? '$period ay' : '—', const Color(0xFFEDF4FD)),
      _detailTile('Toplam tamamlanan tutar', NumberFormat.currency(locale:'tr_TR',symbol:'₺').format(total), const Color(0xFFEDF4FD)),
    ];
    return ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [
      Container(decoration: _box(), padding: const EdgeInsets.all(15), child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        LayoutBuilder(builder: (context, size) {
          final person = Row(mainAxisSize: MainAxisSize.min, children: [
            CircleAvatar(radius: 27, backgroundColor: const Color(0xFF2671D5), child: Text(_initials(c.displayName),
              style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800))),
            const SizedBox(width: 11),
            Flexible(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(c.displayName, style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w900, color: Color(0xFF102D46))),
              Text('${c.district ?? '—'} · Kayıt: ${_date(c.registrationDate ?? c.createdAt)}', style: const TextStyle(fontSize: 12,color: Color(0xFF65778A))),
            ])),
          ]);
          final actions = Wrap(spacing: 7, runSpacing: 7, alignment: WrapAlignment.end, children: [
            if (canWrite && c.phone.trim().isNotEmpty) FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF1766D3)),
              onPressed: () => _notesKey.currentState?.callCustomer(),
              icon: const Icon(Icons.phone, size: 17), label: Text(_displayPhone(c.phone))),
            if (c.phone.trim().isNotEmpty) OutlinedButton.icon(
              onPressed: () async {
                final ok = await launchUrl(Uri.parse(c.whatsappUrl), mode: LaunchMode.externalApplication);
                if (!ok && mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('WhatsApp açılamadı.')));
              }, icon: const Icon(Icons.chat_outlined, size: 17), label: const Text('WhatsApp')),
            OutlinedButton.icon(onPressed: () => WorkspaceNavigation.back(context,GoRouterState.of(context).uri.toString(),'${_prefix()}/customers'), icon: const Icon(Icons.arrow_back, size: 17), label: const Text('Geri dön')),
            if (canEditCustomer) OutlinedButton(onPressed: () => context.push('${_prefix()}/customers/${c.id}/edit'), child: const Text('Müşteriyi düzenle')),
            if (canCreateService) FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: const Color(0xFF13996C)),
              onPressed: () => context.push('${_prefix()}/service-requests/new/${c.id}'), icon: const Icon(Icons.add), label: const Text('Yeni iş al')),
          ]);
          return size.maxWidth >= 1100 ? Row(children: [Expanded(flex: 3,child:person), Expanded(flex: 7,child:actions)])
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children:[person,const SizedBox(height:12),actions]);
        }),
        const SizedBox(height: 16),
        LayoutBuilder(builder: (context, size) {
          final count = size.maxWidth >= 1000 ? 4 : size.maxWidth >= 470 ? 2 : 1;
          final width = (size.maxWidth - (count - 1) * 9) / count;
          return Wrap(spacing: 9, runSpacing: 9, children: tiles.map((t) => SizedBox(width: width, child: t)).toList());
        }),
      ])),
      const SizedBox(height: 12),
      SharedCustomerNotes(
        key: _notesKey, customerId: widget.customerId, companyId: c.companyId ?? '',
        phone: c.phone, existingNote: c.notes, canWrite: canWrite,lastCompletedAt:recordedDates.firstOrNull,
        leftBelow: history, rightBelow: right,
        onFollowUp: (value) { if (mounted && _followUpDate != value) setState(() => _followUpDate = value); },
      ),
    ]);
  }

  String _displayPhone(String raw) {
    var digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length == 12 && digits.startsWith('90')) digits = digits.substring(2);
    if (digits.length == 11 && digits.startsWith('0')) digits = digits.substring(1);
    if (digits.length != 10) return raw;
    return '${digits.substring(0,3)}-${digits.substring(3,6)}-${digits.substring(6)}';
  }

  Widget _detailTile(String label, String value, Color background, {Color color = const Color(0xFF102D46)}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    constraints: const BoxConstraints(minHeight: 65),
    decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(9),
      border: Border.all(color: const Color(0xFFE0E9F4))),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(fontSize: 11, color: Color(0xFF526C8E))),
      const SizedBox(height: 5), Text(value, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: color)),
    ]),
  );

  Widget _lastCompletedCard(_CustomerCardData data) {
    final entries = <(DateTime, String, double)>[];
    for (final row in data.services.where((row) => row['status'] == 'completed')) {
      final date = DateTime.tryParse((row['completed_at'] ?? row['planned_date'] ?? row['created_at'])?.toString() ?? '');
      if (date == null) continue;
      final names = (row['service_items'] as List? ?? const []).whereType<Map>()
          .map((item) => item['product_name']?.toString() ?? '').where((name) => name.isNotEmpty).join(' + ');
      entries.add((date, names.isEmpty ? (row['planned_product_name']?.toString() ?? _serviceLabel(row['service_type']?.toString())) : names,
          (row['price'] as num?)?.toDouble() ?? 0));
    }
    for (final row in data.history.where((row) => row.serviceId == null)) {
      entries.add((row.performedAt, row.productName, row.amount));
    }
    entries.sort((a, b) => b.$1.compareTo(a.$1));
    return _section('Son Yapılan İşlem', Icons.history, [
      if (entries.isEmpty)
        const Padding(padding: EdgeInsets.all(18), child: Text('Tamamlanan işlem bulunamadı.'))
      else
        ListTile(title: Text(entries.first.$2, style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text(_dateWithDay(entries.first.$1)),
          trailing: Text(entries.first.$3 > 0 ? NumberFormat.currency(locale: 'tr_TR', symbol: '₺').format(entries.first.$3) : '—',
            style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF19A764), fontSize: 17))),
    ]);
  }

  String _dateWithDay(DateTime? date) => date == null ? '-' : DateFormat('dd.MM.yyyy · EEEE', 'tr_TR').format(date.toLocal());

  DateTime? _latestServiceDate(_CustomerCardData data) {
    final dates = <DateTime>[];
    for (final row in data.services.where((row) => row['status']?.toString() == 'completed')) {
      final value = row['completed_at'] ?? row['planned_date'] ?? row['created_at'];
      final parsed = DateTime.tryParse(value?.toString() ?? '');
      if (parsed != null) dates.add(parsed);
    }
    dates.addAll(
      data.history
          .where((row) => row.serviceId == null)
          .map((row) => row.performedAt),
    );
    if (dates.isEmpty) return null;
    dates.sort((a, b) => b.compareTo(a));
    return dates.first;
  }

  List<Widget> _serviceHistoryWidgets(
    _CustomerCardData data, {
    required bool canEdit,
  }) {
    final entries = <_CustomerHistoryEntry>[];

    for (final row in data.services.where((row) => row['status']?.toString() == 'completed')) {
      final status = row['status']?.toString() ?? '';
      final date = DateTime.tryParse(
            (row['completed_at'] ?? row['planned_date'] ?? row['created_at'])?.toString() ?? '',
          ) ??
          DateTime.fromMillisecondsSinceEpoch(0);
      final completionNote = row['completion_note']?.toString().trim() ?? '';
      final description = visibleNote(row['description']);
      final rawItems = row['service_items'] is List
          ? List<Map<String, dynamic>>.from(row['service_items'] as List)
          : const <Map<String, dynamic>>[];
      final productText = rawItems
          .map((item) {
            final name = item['product_name']?.toString().trim() ?? '';
            final quantity = (item['quantity'] as num?)?.toDouble() ?? 0;
            if (name.isEmpty) return '';
            final q = quantity == quantity.roundToDouble()
                ? quantity.toInt().toString()
                : quantity.toStringAsFixed(2);
            return '$name × $q';
          })
          .where((item) => item.isNotEmpty)
          .join(', ');
      final technicianName = row['_technician_name']?.toString().trim() ?? '';
      final details = <String>[
        if (completionNote.isNotEmpty) completionNote,
        if (completionNote.isEmpty && description.isNotEmpty) description,
        if (productText.isNotEmpty) 'Ürün: $productText',
        if (technicianName.isNotEmpty) 'Tekniker: $technicianName',
      ];
      entries.add(
        _CustomerHistoryEntry(
          date: date,
          title: productText.isNotEmpty ? productText : (row['planned_product_name']?.toString() ?? _serviceLabel(row['service_type']?.toString())),
          subtitle: details.isEmpty ? 'Açıklama yok' : details.join(' • '),
          amount: (row['price'] as num?)?.toDouble() ?? 0,
          completed: status == 'completed',
          source: status == 'completed' ? 'Tamamlanan servis' : 'Servis talebi',
          serviceRecord: row,
        ),
      );
    }

    // service_id bulunan bakım kayıtları, aynı servisin ikinci bir kopyasıdır.
    // Güncel servis bilgisi service_requests üzerinden gösterilir. Böylece teknisyenin
    // sonradan değiştirdiği servis türü/not doğrudan müşteri kartına yansır ve
    // servis silindiğinde eski bakım satırı müşteri geçmişinde hayalet kayıt olarak kalmaz.
    for (final row in data.history.where((item) => item.serviceId == null)) {
      final staff = row.technicianName ??
          row.secretaryName ??
          row.assignedUserName;
      final details = <String>[
        if (customerFacingNote(row.notes)?.trim().isNotEmpty == true) customerFacingNote(row.notes)!.trim(),
        if (staff?.trim().isNotEmpty == true) 'Personel: ${staff!.trim()}',
        if (row.quantity != 1) 'Adet: ${row.quantity.toStringAsFixed(row.quantity % 1 == 0 ? 0 : 2)}',
      ];
      entries.add(
        _CustomerHistoryEntry(
          date: row.performedAt,
          title: row.productName,
          subtitle: details.join(' • '),
          amount: row.amount,
          completed: true,
          source: 'Excel / Eski Kayıt',
          historyRecord: row,
        ),
      );
    }

    entries.sort((a, b) => b.date.compareTo(a.date));
    return entries.take(20).map((entry) {
      final color = entry.completed
          ? const Color(0xFF19A764)
          : const Color(0xFFF59E0B);
      final amountText = entry.amount > 0
          ? NumberFormat.currency(locale: 'tr_TR', symbol: '₺')
              .format(entry.amount)
          : null;
      return ListTile(
        leading: CircleAvatar(
          backgroundColor: color.withOpacity(.12),
          child: Icon(
            entry.completed ? Icons.check : Icons.schedule,
            color: color,
          ),
        ),
        title: Text(
          entry.title,
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        subtitle: widget.role == AppRole.technician
            ? (entry.subtitle.isEmpty ? null : Text(entry.subtitle))
            : Text(_dateWithDay(entry.date), style: const TextStyle(fontSize: 12, color: Color(0xFF65778A))),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (widget.role == AppRole.technician) Text(_dateWithDay(entry.date)),
                if (amountText != null)
                  Text(
                    amountText,
                    style: const TextStyle(
                      color: Color(0xFF0DB6C1),
                      fontWeight: FontWeight.w800,
                    ),
                  ),
              ],
            ),
            if (canEdit && entry.serviceRecord != null) ...[
              const SizedBox(width: 8),
              Tooltip(message: 'Servis kaydını düzenle', child: IconButton(onPressed: () => _editServiceRecord(entry.serviceRecord!), icon: const Icon(Icons.edit_outlined))),
            ] else if (canEdit && entry.historyRecord != null) ...[
              const SizedBox(width: 8),
              Tooltip(
                message: 'Eski işlemi düzenle',
                child: IconButton(
                  onPressed: () => _editHistoryRecord(entry.historyRecord!),
                  icon: const Icon(Icons.edit_outlined),
                ),
              ),
            ],
          ],
        ),
      );
    }).toList(growable: false);
  }

  List<Widget> _openServiceWidgets(_CustomerCardData data) {
    final rows = data.services
        .where((row) => const {'pending','assigned','in_progress','approved','deferred'}.contains(row['status']?.toString()))
        .toList(growable: false);
    return rows.map((row) {
      final status = row['status']?.toString() ?? '';
      final label = switch (status) {
        'deferred'=>'Tehir', 'assigned' => 'Teknikerde',
        'in_progress' => 'Devam ediyor',
        _ => 'Atama / planlama bekliyor',
      };
      final date = DateTime.tryParse((row['planned_date'] ?? row['created_at'])?.toString() ?? '');
      final product = row['planned_product_name']?.toString().trim() ?? '';
      final qty = (row['planned_quantity'] as num?)?.toDouble() ?? 0;
      final unit = (row['planned_unit_price'] as num?)?.toDouble() ?? 0;
      final price = (row['price'] as num?)?.toDouble() ?? 0;
      final technicianName = row['_technician_name']?.toString().trim() ?? '';
      final details = <String>[
        if(visibleNote(row['description']).isNotEmpty) visibleNote(row['description']),
        if (product.isNotEmpty) 'Ürün: $product${qty > 0 ? ' × ${qty.toStringAsFixed(qty == qty.roundToDouble() ? 0 : 2)}' : ''}',
        if (unit > 0) 'Birim: ${NumberFormat.currency(locale: 'tr_TR', symbol: '₺').format(unit)}',
        if (price > 0) 'Toplam: ${NumberFormat.currency(locale: 'tr_TR', symbol: '₺').format(price)}',
        if (technicianName.isNotEmpty) 'Tekniker: $technicianName',
        label,
      ];
      final canEdit = widget.role == AppRole.secretary || widget.role == AppRole.admin || widget.role == AppRole.manager;
      return ListTile(
        leading: const CircleAvatar(backgroundColor: Color(0xFFEAF4FF), child: Icon(Icons.schedule_rounded, color: Color(0xFF2788E8))),
        title: Text(_serviceLabel(row['service_type']?.toString()), style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text(details.join(' • ')),
        trailing: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 6, children: [
          if (date != null) Text(_date(date)),
          if (canEdit) IconButton(tooltip: 'Açık servis talebini düzenle', onPressed: () => _editServiceRecord(row), icon: const Icon(Icons.edit_outlined)),
        ]),
      );
    }).toList(growable: false);
  }

  List<Widget> _failedServiceWidgets(_CustomerCardData data) {
    final rows = data.services
        .where((row) => const {'cancelled', 'could_not_complete'}.contains(row['status']?.toString()))
        .toList(growable: false);
    return rows.map((row) {
      final status = row['status']?.toString() ?? '';
      final reason = [
        row['technician_unavailable_reason']?.toString().trim(),
        row['technician_unavailable_note']?.toString().trim(),
        row['cancellation_reason']?.toString().trim(),
        row['completion_note']?.toString().trim(),
        visibleNote(row['description']),
      ].whereType<String>().firstWhere((v) => v.isNotEmpty, orElse: () => 'Not girilmemiş');
      final date = DateTime.tryParse((row['planned_date'] ?? row['updated_at'] ?? row['created_at'])?.toString() ?? '');
      return ListTile(
        leading: const CircleAvatar(backgroundColor: Color(0xFFFFECEC), child: Icon(Icons.warning_amber_rounded, color: Color(0xFFE75454))),
        title: Text(_serviceLabel(row['service_type']?.toString()), style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text('$reason\n${status == 'could_not_complete' ? 'Tekniker gidilemedi / tamamlanamadı' : 'İptal edildi'}'),
        isThreeLine: true,
        trailing: date == null ? null : Text(_date(date)),
      );
    }).toList(growable: false);
  }

  Future<void> _editServiceRecord(Map<String, dynamic> record) async {
    final id = record['id']?.toString() ?? '';
    if (id.isEmpty) return;
    // Recorded service items and financial entries cannot safely be changed through
    // the old planned-job form. Display the actual result instead.
    if (record['status']=='completed' && (record['service_items'] as List? ?? []).isNotEmpty) {
      await showJobResult(context,id);
      return;
    }

    final result = await showServiceRequestEditDialog(
      context: context,
      title: 'Servis Kaydını Düzenle',
      initialServiceType: record['service_type']?.toString() ?? 'other',
      initialPlannedDate: DateTime.tryParse(record['planned_date']?.toString() ?? ''),
      initialProductId: record['planned_product_id']?.toString(),
      initialProductName: record['planned_product_name']?.toString() ?? '',
      initialQuantity: (record['planned_quantity'] as num?)?.toDouble() ?? 0,
      initialUnitPrice: (record['planned_unit_price'] as num?)?.toDouble() ?? 0,
      initialPrice: (record['price'] as num?)?.toDouble() ?? 0,
      initialDescription: visibleNote(record['description']),
    );
    if (result == null || !mounted) return;

    try {
      await Supabase.instance.client.from('service_requests').update({
        'service_type': result.serviceType,
        'planned_date': result.plannedDate?.toUtc().toIso8601String(),
        'price': result.price,
        'description': result.description,
        'planned_product_id': result.productId,
        'planned_product_name': result.productName,
        'planned_quantity': result.quantity,
        'planned_unit_price': result.unitPrice,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', id);
      if (!mounted) return;
      await ref.read(customerControllerProvider).loadCustomer(widget.customerId);
      if (!mounted) return;
      setState(() => _cardData = _loadCardData());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Servis kaydı güncellendi.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Kaydedilemedi: $e')),
      );
    }
  }

  Future<void> _editHistoryRecord(CustomerMaintenanceRecord record) async {
    final repo = MaintenanceRepository(Supabase.instance.client);
    List<MaintenanceProduct> products;
    List<MaintenanceUser> staff;
    try {
      final results = await Future.wait([
        repo.getProducts(),
        repo.getHistoricalStaff(),
      ]);
      products = results[0] as List<MaintenanceProduct>;
      staff = results[1] as List<MaintenanceUser>;
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Düzenleme bilgileri yüklenemedi: $e')),
      );
      return;
    }
    if (!mounted) return;

    String? productId = record.productId;
    if (productId == null || !products.any((p) => p.id == productId)) {
      final matching = products.where(
        (p) => p.name.trim().toLowerCase() == record.productName.trim().toLowerCase(),
      );
      productId = matching.isEmpty ? null : matching.first.id;
    }
    String? secretaryId = record.secretaryId;
    String? technicianId = record.technicianId;
    if (secretaryId != null &&
        !staff.any((u) => u.role == 'secretary' && u.id == secretaryId)) {
      secretaryId = null;
    }
    if (technicianId != null &&
        !staff.any((u) => u.role == 'technician' && u.id == technicianId)) {
      technicianId = null;
    }
    DateTime performedAt = record.performedAt;
    String paymentStatus = record.paymentStatus == 'debt' ? 'debt' : 'paid';
    final quantityController = TextEditingController(
      text: record.quantity.toStringAsFixed(record.quantity % 1 == 0 ? 0 : 2),
    );
    final amountController = TextEditingController(
      text: record.amount.toStringAsFixed(2),
    );
    final notesController = TextEditingController(text: record.notes ?? '');
    final formKey = GlobalKey<FormState>();
    bool saving = false;

    DateTime? nextMaintenanceDate() {
      if (productId == null) return null;
      final matches = products.where((p) => p.id == productId);
      if (matches.isEmpty || matches.first.maintenanceMonths <= 0) return null;
      final months = matches.first.maintenanceMonths;
      return DateTime(performedAt.year, performedAt.month + months, performedAt.day);
    }

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final nextDate = nextMaintenanceDate();
          return AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.edit_note_rounded),
                SizedBox(width: 10),
                Text('Eski İşlemi Düzenle'),
              ],
            ),
            content: SizedBox(
              width: 720,
              child: Form(
                key: formKey,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DropdownButtonFormField<String>(
                        value: productId,
                        decoration: const InputDecoration(
                          labelText: 'Ürün / Yapılan İşlem *',
                          prefixIcon: Icon(Icons.inventory_2_outlined),
                        ),
                        items: products
                            .map((p) => DropdownMenuItem(
                                  value: p.id,
                                  child: Text(p.name),
                                ))
                            .toList(growable: false),
                        onChanged: saving
                            ? null
                            : (value) => setDialogState(() => productId = value),
                        validator: (value) => value == null ? 'Ürün seçin' : null,
                      ),
                      const SizedBox(height: 12),
                      InkWell(
                        onTap: saving
                            ? null
                            : () async {
                                final date = await showDatePicker(
                                  context: dialogContext,
                                  initialDate: performedAt,
                                  firstDate: DateTime(2000),
                                  lastDate: DateTime(2100),
                                  locale: const Locale('tr', 'TR'),
                                );
                                if (date != null) {
                                  setDialogState(() => performedAt = date);
                                }
                              },
                        child: InputDecorator(
                          decoration: const InputDecoration(
                            labelText: 'İşlem Tarihi *',
                            prefixIcon: Icon(Icons.calendar_month_outlined),
                          ),
                          child: Text(
                            DateFormat('dd.MM.yyyy').format(performedAt),
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                      ),
                      if (nextDate != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Sonraki bakım: ${DateFormat('dd.MM.yyyy').format(nextDate)}',
                          style: const TextStyle(color: Color(0xFF65778A)),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: quantityController,
                              enabled: !saving,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(
                                labelText: 'Adet *',
                                prefixIcon: Icon(Icons.numbers_rounded),
                              ),
                              validator: (value) =>
                                  (double.tryParse((value ?? '').replaceAll(',', '.')) ?? 0) <= 0
                                      ? '0’dan büyük girin'
                                      : null,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: amountController,
                              enabled: !saving,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(
                                labelText: 'Toplam Tutar (₺)',
                                prefixIcon: Icon(Icons.currency_lira_rounded),
                              ),
                              validator: (value) =>
                                  (double.tryParse((value ?? '').replaceAll(',', '.')) ?? -1) < 0
                                      ? 'Geçerli tutar girin'
                                      : null,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              value: secretaryId,
                              decoration: const InputDecoration(
                                labelText: 'Sekreter',
                                prefixIcon: Icon(Icons.support_agent_outlined),
                              ),
                              items: staff
                                  .where((u) => u.role == 'secretary')
                                  .map((u) => DropdownMenuItem(value: u.id, child: Text(u.fullName)))
                                  .toList(growable: false),
                              onChanged: saving
                                  ? null
                                  : (value) => setDialogState(() => secretaryId = value),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              value: technicianId,
                              decoration: const InputDecoration(
                                labelText: 'Tekniker',
                                prefixIcon: Icon(Icons.engineering_outlined),
                              ),
                              items: staff
                                  .where((u) => u.role == 'technician')
                                  .map((u) => DropdownMenuItem(value: u.id, child: Text(u.fullName)))
                                  .toList(growable: false),
                              onChanged: saving
                                  ? null
                                  : (value) => setDialogState(() => technicianId = value),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        value: paymentStatus,
                        decoration: const InputDecoration(
                          labelText: 'Ödeme Durumu',
                          prefixIcon: Icon(Icons.account_balance_wallet_outlined),
                        ),
                        items: const [
                          DropdownMenuItem(value: 'paid', child: Text('Ödendi')),
                          DropdownMenuItem(value: 'debt', child: Text('Borçlu')),
                        ],
                        onChanged: saving
                            ? null
                            : (value) => setDialogState(
                                  () => paymentStatus = value ?? 'paid',
                                ),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: notesController,
                        enabled: !saving,
                        minLines: 2,
                        maxLines: 4,
                        decoration: const InputDecoration(
                          labelText: 'Açıklama / Not',
                          prefixIcon: Icon(Icons.notes_outlined),
                          alignLabelWithHint: true,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.of(dialogContext).pop(false),
                child: const Text('Vazgeç'),
              ),
              FilledButton.icon(
                onPressed: saving
                    ? null
                    : () async {
                        if (!(formKey.currentState?.validate() ?? false) || productId == null) {
                          return;
                        }
                        setDialogState(() => saving = true);
                        try {
                          await repo.updateCustomerRecord(
                            record: record,
                            productId: productId!,
                            performedAt: performedAt,
                            nextMaintenanceDate: nextMaintenanceDate(),
                            secretaryId: secretaryId,
                            technicianId: technicianId,
                            notes: notesController.text,
                            quantity: double.parse(quantityController.text.replaceAll(',', '.')),
                            amount: double.parse(amountController.text.replaceAll(',', '.')),
                            paymentStatus: paymentStatus,
                          );
                          if (dialogContext.mounted) Navigator.of(dialogContext).pop(true);
                        } catch (e) {
                          setDialogState(() => saving = false);
                          if (dialogContext.mounted) {
                            ScaffoldMessenger.of(dialogContext).showSnackBar(
                              SnackBar(content: Text('Eski işlem güncellenemedi: $e')),
                            );
                          }
                        }
                      },
                icon: saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save_outlined),
                label: Text(saving ? 'Kaydediliyor...' : 'Kaydet'),
              ),
            ],
          );
        },
      ),
    );

    quantityController.dispose();
    amountController.dispose();
    notesController.dispose();

    if (saved == true && mounted) {
      setState(() => _cardData = _loadCardData());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Eski işlem güncellendi.')),
      );
    }
  }

  BoxDecoration _box() => BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18), border: Border.all(color: const Color(0xFFE1EAF0)));
  Widget _section(String title, IconData icon, List<Widget> children) => Container(decoration: _box(), child: Column(children: [Padding(padding: const EdgeInsets.all(18), child: Row(children: [Icon(icon, color: const Color(0xFF0DB6C1)), const SizedBox(width: 8), Expanded(child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)))])), const Divider(height: 1), ...children]));
  Widget _metric(String l, String v, IconData i, Color c) => Container(padding: const EdgeInsets.all(15), decoration: _box(), child: Row(children: [CircleAvatar(backgroundColor: c.withOpacity(.12), child: Icon(i, color: c)), const SizedBox(width: 10), Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [Text(l, style: const TextStyle(color: Colors.grey, fontSize: 12)), Text(v, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900))]))]));
  Widget _info(IconData i, String t) => SizedBox(width: 250, child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(i, size: 20, color: const Color(0xFF65778A)), const SizedBox(width: 8), Expanded(child: Text(t))]));
  Widget _line(String l, String v) => Padding(padding: const EdgeInsets.symmetric(vertical: 7), child: Row(children: [Expanded(child: Text(l, style: const TextStyle(color: Colors.grey))), Text(v, style: const TextStyle(fontWeight: FontWeight.w800))]));
  Widget _status(bool active) => Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5), decoration: BoxDecoration(color: active ? const Color(0xFFE3F7EC) : const Color(0xFFFFE8E8), borderRadius: BorderRadius.circular(10)), child: Text(active ? 'Aktif' : 'Pasif', style: TextStyle(color: active ? const Color(0xFF169B55) : const Color(0xFFD94B4B), fontWeight: FontWeight.w800, fontSize: 12)));
  String _date(DateTime? d) => d == null ? '-' : DateFormat('dd.MM.yyyy').format(d.toLocal());
  String _initials(String n) { final p = n.trim().split(RegExp(r'\s+')); return (p.first[0] + (p.length > 1 ? p.last[0] : '')).toUpperCase(); }
  String _serviceLabel(String? value) {
    switch (value) {
      case 'new_installation':
        return 'Cihaz Satışı / Montaj';
      case 'filter_change':
        return 'Filtre Değişimi';
      case 'maintenance':
        return 'Bakım';
      case 'repair':
        return 'Arıza / Onarım';
      case 'membrane_change':
        return 'Membran Değişimi';
      case 'pump_change':
        return 'Pompa Değişimi';
      case 'other':
        return 'Diğer';
      default:
        if (value == null || value.trim().isEmpty) return 'Servis';
        return value
            .replaceAll('_', ' ')
            .split(' ')
            .map((e) => e.isEmpty ? e : '${e[0].toUpperCase()}${e.substring(1)}')
            .join(' ');
    }
  }
}

class _CustomerCardData {
  const _CustomerCardData({
    required this.services,
    required this.devices,
    required this.history,
  });

  final List<Map<String, dynamic>> services;
  final List<Map<String, dynamic>> devices;
  final List<CustomerMaintenanceRecord> history;
}

class _CustomerHistoryEntry {
  const _CustomerHistoryEntry({
    required this.date,
    required this.title,
    required this.subtitle,
    required this.amount,
    required this.completed,
    required this.source,
    this.historyRecord,
    this.serviceRecord,
  });

  final DateTime date;
  final String title;
  final String subtitle;
  final double amount;
  final bool completed;
  final String source;
  final CustomerMaintenanceRecord? historyRecord;
  final Map<String, dynamic>? serviceRecord;
}



class _CardTableRow {
  const _CardTableRow(this.date, this.title, this.amount, this.quantity, this.edit);
  final DateTime date;
  final String title;
  final double amount;
  final double quantity;
  final VoidCallback? edit;
}


