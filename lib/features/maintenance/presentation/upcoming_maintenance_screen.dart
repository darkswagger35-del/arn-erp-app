import '../../../app/simple_desk.dart' as desk;
import '../../../app/note_text.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/auth/app_role.dart';
import '../../../core/widgets/management_shell.dart';
import '../../../core/services/supabase_client_provider.dart';
import '../data/maintenance_repository.dart';
import '../../settings/data/company_app_settings.dart';

class UpcomingMaintenanceScreen extends ConsumerStatefulWidget {
  const UpcomingMaintenanceScreen({
    required this.role,
    this.assignedOnly = false,
    super.key,
  });

  final AppRole role;
  final bool assignedOnly;

  @override
  ConsumerState<UpcomingMaintenanceScreen> createState() =>
      _UpcomingMaintenanceScreenState();
}

class _UpcomingMaintenanceScreenState
    extends ConsumerState<UpcomingMaintenanceScreen> {
  bool _loading = true;
  bool _hasMore = false;
  int _generation = 0;
  Timer? _debounce;
  final _searchField = TextEditingController();
  static const _pageSize = 50;
  String? _error;
  List<MaintenanceReminder> _items = const [];
  String _customerState = 'active';
  String _dateState = 'all';
  String _search = '';
  CompanyAppSettings _appSettings = const CompanyAppSettings(companyId: '');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() { _searchField.dispose(); _debounce?.cancel(); super.dispose(); }

  void _searchChanged(String value) {
    _search = value;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () { if (mounted) _load(); });
  }

  Future<void> _load({bool more = false}) async {
    if (!mounted) return;
    _debounce?.cancel();
    final generation = ++_generation;
    final offset = more ? _items.length : 0;
    setState(() { _loading = true; _error = null; });
    try {
      final repository = MaintenanceRepository(ref.read(supabaseClientProvider));
      if (ref.read(companyAppSettingsProvider).hasError) ref.invalidate(companyAppSettingsProvider);
      final settings = await ref.read(companyAppSettingsProvider.future).timeout(const Duration(seconds:10));
      if (!mounted || generation != _generation) return;
      final result = widget.assignedOnly && widget.role == AppRole.technician
        ? await repository.getAssignedToCurrentUser().timeout(const Duration(seconds: 12))
        : await repository.getUpcoming(days: settings.maintenanceReminderDays,
          limit: _pageSize, offset: offset, latest: settings.onlyLatestProductMaintenance,
          overdue: settings.showOverdueMaintenances, hideZero: settings.hideProductsWithoutMaintenance,
          search: _search, customerState: _customerState, dateState: _dateState);
      if (!mounted || generation != _generation) return;
      setState(() { _appSettings = settings; _items = more ? [..._items, ...result] : result;
        _hasMore = !(widget.assignedOnly && widget.role == AppRole.technician) && result.length == _pageSize; _loading = false; });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() { _error = error is TimeoutException ? 'Bakım sorgusu zaman aşımına uğradı.' : 'Bakım verileri yüklenemedi (${error.runtimeType}).'; _loading = false; });
    }
  }

  List<MaintenanceReminder> get _filteredItems {
    if (!(widget.assignedOnly && widget.role == AppRole.technician)) return _items;
    final query = _search.trim().toLowerCase();
    Iterable<MaintenanceReminder> source = _items;

    if (widget.assignedOnly && widget.role == AppRole.technician && _appSettings.onlyLatestProductMaintenance) {
      final latest = <String, MaintenanceReminder>{};
      for (final item in source) {
        final key = '${item.customerId}|${item.productName.trim().toLowerCase()}';
        final current = latest[key];
        if (current == null || item.performedAt.isAfter(current.performedAt)) {
          latest[key] = item;
        }
      }
      source = latest.values;
    }

    return source.where((item) {
      final customerMatches = switch (_customerState) {
        'active' => item.isCustomerActive,
        'passive' => !item.isCustomerActive,
        _ => true,
      };
      final dateMatches = switch (_dateState) {
        'overdue' => item.daysRemaining < 0,
        'today' => item.daysRemaining == 0,
        'upcoming' => item.daysRemaining > 0,
        _ => true,
      };
      final overdueAllowed =
          _appSettings.showOverdueMaintenances || item.daysRemaining >= 0;
      final productAllowed = !_appSettings.hideProductsWithoutMaintenance ||
          item.maintenanceMonths > 0;
      final textMatches = query.isEmpty ||
          item.customerName.toLowerCase().contains(query) ||
          item.phone.toLowerCase().contains(query) ||
          item.productName.toLowerCase().contains(query) ||
          item.address.toLowerCase().contains(query);
      return customerMatches &&
          dateMatches &&
          overdueAllowed &&
          productAllowed &&
          textMatches;
    }).toList(growable: false);
  }

  Future<void> _sendWhatsApp(MaintenanceReminder item) async {
    final digits = item.phone.replaceAll(RegExp(r'[^0-9]'), '');
    final international =
        digits.startsWith('0') ? '90${digits.substring(1)}' : digits;
    final message = Uri.encodeComponent(
      item.daysRemaining < 0
          ? 'Merhaba ${item.customerName}, ${item.productName} bakım tarihiniz ${item.daysRemaining.abs()} gün geçti. Uygun olduğunuz günü bize yazabilirsiniz.'
          : 'Merhaba ${item.customerName}, ${item.productName} bakım zamanınız yaklaştı. Uygun olduğunuz günü bize yazabilirsiniz.',
    );
    final uri = Uri.parse('https://wa.me/$international?text=$message');
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) &&
        mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('WhatsApp açılamadı.')),
      );
    }
  }


  Future<void> _callCustomer(MaintenanceReminder item) async {
    if (item.phone.trim().isEmpty) return;
    final uri = Uri(scheme: 'tel', path: item.phone.trim());
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Telefon araması açılamadı.')));
    }
  }

  Future<void> _showCustomerDetails(MaintenanceReminder item) async {
    final date = DateFormat('dd.MM.yyyy', 'tr_TR');
    final notesFuture=ref.read(supabaseClientProvider).from('motus_customer_notes').select('body,author_name').eq('customer_id',item.customerId).isFilter('removed_at',null).order('created_at',ascending:false).limit(30).timeout(const Duration(seconds:8));
    final legacy=visibleNote(item.customerNotes),maintenance=visibleNote(item.notes);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Row(children: [
          const Icon(Icons.person_search_outlined, color: Color(0xFF0AAEC0)),
          const SizedBox(width: 8),
          Expanded(child: Text(item.customerName)),
        ]),
        content: SizedBox(
          width: 620,
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _DetailLine('Telefon', item.phone.isEmpty ? 'Telefon bilgisi yok' : compactPhone(item.phone)),
              _DetailLine('E-posta', item.email.isEmpty ? '-' : item.email),
              _DetailLine('İl / İlçe', [item.city, item.district].where((e) => e.isNotEmpty).join(' / ').isEmpty ? '-' : [item.city, item.district].where((e) => e.isNotEmpty).join(' / ')),
              _DetailLine('Mahalle', item.neighborhood.isEmpty ? '-' : item.neighborhood),
              _DetailLine('Adres', item.address.isEmpty ? 'Adres bilgisi yok' : item.address),
              const Divider(height: 24),
              _DetailLine('Bakım / Ürün', item.productName),
              _DetailLine('Son İşlem', date.format(item.performedAt)),
              _DetailLine('Bakım Tarihi', date.format(item.nextMaintenanceDate)),
              const Divider(height:24),
              desk.heading('Müşteri notları'),
              FutureBuilder<List<Map<String,dynamic>>>(future:notesFuture,builder:(context,snapshot){
                if(snapshot.connectionState==ConnectionState.waiting)return const LinearProgressIndicator();
                final entries=<String>{};
                for(final row in snapshot.data??<Map<String,dynamic>>[]){
                  final body=visibleNote(row['body']);
                  if(body.isEmpty)continue;
                  final who=firstName(row['author_name']);
                  entries.add(who.isEmpty?body:'$who · $body');
                }
                if(legacy.isNotEmpty)entries.addAll(legacy.split('\n'));
                if(maintenance.isNotEmpty)entries.addAll(maintenance.split('\n'));
                return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                  if(snapshot.hasError)const Text('Yeni notlar yüklenemedi; müşteri kartından tekrar deneyin.'),
                  if(entries.isEmpty)const Padding(padding:EdgeInsets.symmetric(vertical:10),child:Text('Not bulunmuyor.')),
                  for(final entry in entries)Container(margin:const EdgeInsets.only(top:8),padding:const EdgeInsets.all(10),decoration:BoxDecoration(color:const Color(0xfff3f7fc),borderRadius:BorderRadius.circular(8)),child:Text(entry,style:const TextStyle(fontSize:14,color:desk.ink))),
                ]);
              }),
            ]),
          ),
        ),
        actions: [
          OutlinedButton.icon(onPressed: item.phone.isEmpty ? null : () => _callCustomer(item), icon: const Icon(Icons.phone_outlined), label: const Text('Ara')),
          OutlinedButton.icon(onPressed: item.phone.isEmpty ? null : () => _sendWhatsApp(item), icon: const Icon(Icons.chat_outlined), label: const Text('WhatsApp')),
          if (item.customerId.isNotEmpty)
            FilledButton.icon(onPressed: () { Navigator.pop(dialogContext); final prefix = widget.role == AppRole.secretary ? '/secretary' : '/manager'; context.push('$prefix/customers/${item.customerId}'); }, icon: const Icon(Icons.badge_outlined), label: const Text('Müşteri Kartı')),
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Kapat')),
        ],
      ),
    );
  }

  Future<void> _setMaintenanceFollowUp(MaintenanceReminder item) async {
    final currentMarkers = (item.notes ?? '')
        .split('\n')
        .where((line) => line.trim().startsWith('Bakım Takibi:'))
        .map((line) => line.trim().substring('Bakım Takibi:'.length).trim())
        .toList(growable: false);
    final currentMarker = currentMarkers.isEmpty ? '' : currentMarkers.first;
    final noteController = TextEditingController(text: currentMarker);
    bool clearNote = false;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('${item.customerName} • Bakım Takip Notu'),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Notu sekreter serbestçe yazar. Müşteri bakım listesinde kalır; not sadece takip durumunu açıklar.',
                  style: TextStyle(color: Color(0xFF718096)),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: noteController,
                  minLines: 3,
                  maxLines: 5,
                  enabled: !clearNote,
                  decoration: const InputDecoration(
                    labelText: 'Takip notu',
                    hintText: 'Örn: Müşteri ekimde tekrar aranacak / başka yerde yaptırmış / şu an istemiyor...',
                    prefixIcon: Icon(Icons.edit_note_outlined),
                  ),
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: clearNote,
                  onChanged: (value) => setDialogState(() => clearNote = value ?? false),
                  title: const Text('Takip notunu temizle / tekrar aktif takibe al'),
                  controlAffinity: ListTileControlAffinity.leading,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Vazgeç')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Kaydet')),
          ],
        ),
      ),
    );
    if (saved != true) {
      noteController.dispose();
      return;
    }

    final text = clearNote ? '' : noteController.text.trim();
    noteController.dispose();
    try {
      await MaintenanceRepository(ref.read(supabaseClientProvider)).setMaintenanceFollowUpNote(
        recordId: item.id,
        currentNotes: item.notes,
        followUpLabel: text.isEmpty ? null : text,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(text.isEmpty ? 'Bakım tekrar aktif takibe alındı.' : 'Bakım takip notu kaydedildi.')),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Takip notu kaydedilemedi: $error')));
    }
  }

  void _resetFilters() {
    _searchField.clear();
    setState(() {
      _customerState = 'active';
      _dateState = 'all';
      _search = '';
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final date = DateFormat('dd.MM.yyyy', 'tr_TR');
    final items = _filteredItems;
    final overdueCount = items.where((e) => e.daysRemaining < 0).length;
    final todayCount = items.where((e) => e.daysRemaining == 0).length;
    final upcomingCount = items.where((e) => e.daysRemaining > 0).length;
    return ManagementShell(
      role: widget.role,
      title: widget.assignedOnly && widget.role == AppRole.technician ? 'Bana Atanan Bakımlar' : 'Bakımı Yaklaşanlar',
      subtitle: 'Yaklaşan bakım müşterilerini takip edin ve tek tıkla iletişime geçin.',
      actions: [IconButton(tooltip: 'Yenile', onPressed: _loading ? null : () => _load(), icon: const Icon(Icons.refresh_rounded))],
      child: _loading && _items.isEmpty && _appSettings.companyId.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [Text(_error!, textAlign: TextAlign.center), FilledButton(onPressed: () => _load(), child: const Text('Tekrar dene'))]))
              : Padding(
                  padding: const EdgeInsets.all(24),
                  child: CustomScrollView(slivers: [
                    SliverToBoxAdapter(child: Column(children: [
                    if (_loading) const LinearProgressIndicator(),
                    desk.stats(['Yaklaşan','Bugün','Geciken','Yüklenen'],[upcomingCount,todayCount,overdueCount,items.length],(i){setState(()=>_dateState=['upcoming','today','overdue','all'][i]);_load();}),
                    desk.panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                      desk.heading('Bakım arama ve filtreleme'),const SizedBox(height:12),
                      desk.line([
                        desk.field('Müşteri adı / telefon / ürün',TextField(controller:_searchField,onChanged:_searchChanged,decoration:desk.dec),300),
                        desk.pick('Müşteri durumu',_customerState,['active','all'],(v){setState(()=>_customerState=v.isEmpty?'all':v);_load();},names:const {'active':'Aktif müşteriler','all':'Tümü'},width:188),
                        desk.pick('Bakım zamanı',_dateState,['all','overdue','today','upcoming'],(v){setState(()=>_dateState=v.isEmpty?'all':v);_load();},names:const {'all':'Tümü','overdue':'Gecikenler','today':'Bugün','upcoming':'Yaklaşanlar'},width:185),
                        desk.button('Filtrele',()=>_load()),TextButton(onPressed:_resetFilters,child:const Text('Sıfırla')),
                      ]),
                      const SizedBox(height:10),Text('Bakım aralığı: ${_appSettings.maintenanceReminderDays} gün · ${items.length} yüklenen kayıt',style:const TextStyle(color:Color(0xFF65778A),fontSize:13)),
                    ])),
                    ])),
                    SliverToBoxAdapter(child:desk.panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                      Row(children:[desk.heading('Bakım listesi'),const SizedBox(width:8),desk.deskBadge('${items.length} kayıt',desk.blue)]),const SizedBox(height:12),
                      desk.deskGrid(['Müşteri','Telefon','Bölge / adres','Ürün','Son işlem','Bakım tarihi','Durum / not','İşlemler'],[190,230,190,145,108,110,190,220],items.map((item){
                        final overdue=item.daysRemaining<0;
                        final status=overdue?'${item.daysRemaining.abs()} gün gecikti':item.daysRemaining==0?'Bugün':'${item.daysRemaining} gün kaldı';
                        final markers=(item.notes??'').split('\n').where((l)=>l.trim().startsWith('Bakım Takibi:')).map((l)=>l.trim().substring('Bakım Takibi:'.length).trim()).toList();
                        return <Widget>[
                          desk.deskPerson(item.customerName,onTap:()=>_showCustomerDetails(item)),
                          desk.deskPhone(item.phone,enabled:item.isCustomerActive),
                          Column(crossAxisAlignment:CrossAxisAlignment.start,children:[desk.deskText([item.city,item.district].where((v)=>v.isNotEmpty).join(' / '),bold:true),desk.deskText(item.address)]),
                          desk.deskText(item.productName,bold:true),
                          desk.deskText(date.format(item.performedAt)),
                          desk.deskText(date.format(item.nextMaintenanceDate),bold:true),
                          Column(crossAxisAlignment:CrossAxisAlignment.start,children:[desk.deskBadge(status,overdue?Colors.red.shade800:item.daysRemaining==0?Colors.orange.shade900:Colors.teal),if(markers.isNotEmpty)desk.deskText(visibleNote(markers.first))]),
                          Wrap(spacing:5,runSpacing:5,children:[
                            desk.deskDetail(()=>_showCustomerDetails(item)),
                            if(item.customerId.isNotEmpty)OutlinedButton(onPressed:()async{final prefix=widget.role==AppRole.technician?'/technician':widget.role==AppRole.secretary?'/secretary':'/manager';await context.push('$prefix/customers/${item.customerId}');if(mounted)_load();},child:const Text('Müşteri')),
                            if(widget.role!=AppRole.technician)...[
                              OutlinedButton(onPressed:()=>_setMaintenanceFollowUp(item),child:const Text('Takip notu')),
                              desk.button('Servis aç',()async{final prefix=widget.role==AppRole.secretary?'/secretary':'/manager';await context.push('$prefix/service-requests/new/${item.customerId}');if(mounted)_load();}),
                            ],
                          ]),
                        ];
                      }).toList(),busy:_loading),
                    ]))),
                    if (_hasMore) SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.all(14), child: OutlinedButton(
                      onPressed: _loading ? null : () => _load(more: true), child: Text(_loading ? 'Yükleniyor...' : 'Daha fazla bakım kaydı göster')))),
                  ]),
                ),
    );
  }

}

class _DetailLine extends StatelessWidget {
  const _DetailLine(this.label, this.value);
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(width: 120, child: Text(label, style: const TextStyle(color: Color(0xFF718096), fontWeight: FontWeight.w700))),
      Expanded(child: SelectableText(value, style: const TextStyle(fontWeight: FontWeight.w700))),
    ]),
  );
}

class _MaintenanceStat extends StatelessWidget {
  const _MaintenanceStat({required this.label, required this.value, required this.icon, required this.tone});
  final String label; final int value; final IconData icon; final Color tone;
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.all(18), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFFE1E8F0))), child: Row(children: [CircleAvatar(radius: 23, backgroundColor: tone.withOpacity(0.12), child: Icon(icon, color: tone)), const SizedBox(width: 12), Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(label, style: const TextStyle(color: Color(0xFF718096), fontSize: 12)), const SizedBox(height: 3), Text('$value', style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w900, color: Color(0xFF0B1F35)))]) ]));
}

class _CompactFilterBar extends StatelessWidget {
  const _CompactFilterBar({
    required this.visibleCount,
    required this.totalCount,
    required this.customerState,
    required this.dateState,
    required this.search,
    required this.onSearchChanged,
    required this.onCustomerStateChanged,
    required this.onDateStateChanged,
    required this.onReset,
  });

  final int visibleCount;
  final int totalCount;
  final String customerState;
  final String dateState;
  final String search;
  final ValueChanged<String> onSearchChanged;
  final ValueChanged<String> onCustomerStateChanged;
  final ValueChanged<String> onDateStateChanged;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 42,
              child: TextField(
                onChanged: onSearchChanged,
                decoration: const InputDecoration(
                  isDense: true,
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Müşteri, telefon veya ürün ara',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          PopupMenuButton<String>(
            tooltip: 'Filtreler',
            icon: Badge(
              isLabelVisible: customerState != 'active' ||
                  dateState != 'all' ||
                  search.isNotEmpty,
              child: const Icon(Icons.filter_list),
            ),
            itemBuilder: (context) => [
              const PopupMenuItem(enabled: false, child: Text('Müşteri durumu')),
              CheckedPopupMenuItem(
                value: 'customer:active',
                checked: customerState == 'active',
                child: const Text('Yalnızca aktif müşteriler'),
              ),
              CheckedPopupMenuItem(
                value: 'customer:passive',
                checked: customerState == 'passive',
                child: const Text('Yalnızca pasif müşteriler'),
              ),
              CheckedPopupMenuItem(
                value: 'customer:all',
                checked: customerState == 'all',
                child: const Text('Aktif ve pasif'),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(enabled: false, child: Text('Bakım durumu')),
              CheckedPopupMenuItem(
                value: 'date:all',
                checked: dateState == 'all',
                child: const Text('Tümü'),
              ),
              CheckedPopupMenuItem(
                value: 'date:overdue',
                checked: dateState == 'overdue',
                child: const Text('Gecikenler'),
              ),
              CheckedPopupMenuItem(
                value: 'date:today',
                checked: dateState == 'today',
                child: const Text('Bugün'),
              ),
              CheckedPopupMenuItem(
                value: 'date:upcoming',
                checked: dateState == 'upcoming',
                child: const Text('Yaklaşanlar'),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: 'reset',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.restart_alt),
                  title: Text('Filtreleri sıfırla'),
                ),
              ),
            ],
            onSelected: (value) {
              if (value == 'reset') {
                onReset();
              } else if (value.startsWith('customer:')) {
                onCustomerStateChanged(value.split(':').last);
              } else if (value.startsWith('date:')) {
                onDateStateChanged(value.split(':').last);
              }
            },
          ),
          const SizedBox(width: 6),
          Text('$visibleCount/$totalCount'),
        ],
      ),
    );
  }
}


