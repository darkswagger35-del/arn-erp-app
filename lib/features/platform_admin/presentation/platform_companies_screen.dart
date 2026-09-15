import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/auth/app_role.dart';
import '../../../core/widgets/management_shell.dart';

class PlatformCompaniesScreen extends ConsumerStatefulWidget {
  const PlatformCompaniesScreen({super.key});

  @override
  ConsumerState<PlatformCompaniesScreen> createState() =>
      _PlatformCompaniesScreenState();
}

class _PlatformCompaniesScreenState
    extends ConsumerState<PlatformCompaniesScreen> {
  bool _loading = true;
  bool _saving = false;
  String? _error;
  List<_PlatformCompany> _companies = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<Map<String, dynamic>> _invoke(
    Map<String, dynamic> body,
  ) async {
    final response = await Supabase.instance.client.functions.invoke(
      'motus-company-admin',
      body: body,
    );
    final data = response.data;
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    return const {};
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    try {
      final data = await _invoke(const {'action': 'list_companies'});
      if (data['success'] != true) {
        throw Exception(
          data['message']?.toString() ?? 'Firmalar alınamadı.',
        );
      }

      final rows = (data['companies'] as List? ?? const [])
          .whereType<Map>()
          .map((row) => _PlatformCompany.fromJson(
                Map<String, dynamic>.from(row),
              ))
          .toList(growable: false);

      if (!mounted) return;
      setState(() => _companies = rows);
    } on FunctionException catch (e) {
      if (!mounted) return;
      setState(() {
        _error =
            'Süper yönetici servisine ulaşılamadı. V76 Edge Function kurulumunu kontrol edin. (${e.status})';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _createCompany() async {
    final result = await showDialog<_NewCompanyData>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _NewCompanyDialog(),
    );
    if (result == null || _saving) return;

    setState(() => _saving = true);
    try {
      final data = await _invoke({
        'action': 'create_company',
        'company_name': result.companyName,
        'legal_name': result.legalName,
        'company_phone': result.companyPhone,
        'company_email': result.companyEmail,
        'manager_full_name': result.managerFullName,
        'manager_username': result.managerUsername,
        'manager_email': result.managerEmail,
        'manager_phone': result.managerPhone,
        'invite_redirect_to': '${Uri.base.origin}/set-password',
      });

      if (data['success'] != true) {
        throw Exception(
          data['message']?.toString() ?? 'Firma oluşturulamadı.',
        );
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${result.companyName} oluşturuldu. ${result.managerFullName} için şifre oluşturma daveti e-posta ile gönderildi.',
          ),
        ),
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e.toString().replaceFirst('Exception: ', ''),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _toggleCompany(_PlatformCompany company) async {
    final next = !company.isActive;
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(next ? 'Firmayı Aktifleştir' : 'Firmayı Askıya Al'),
        content: Text(
          next
              ? '${company.name} tekrar giriş yapabilsin mi?'
              : '${company.name} askıya alınırsa firma kullanıcıları giriş yapamaz. Firma verileri silinmez.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(next ? 'Aktifleştir' : 'Askıya Al'),
          ),
        ],
      ),
    );
    if (approved != true) return;

    setState(() => _saving = true);
    try {
      final data = await _invoke({
        'action': 'set_company_active',
        'company_id': company.id,
        'is_active': next,
      });
      if (data['success'] != true) {
        throw Exception(
          data['message']?.toString() ?? 'Firma durumu değiştirilemedi.',
        );
      }
      if (!mounted) return;
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _deleteCompany(_PlatformCompany company) async {
    final controller = TextEditingController();
    final approved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Firmayı Kalıcı Olarak Sil'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('${company.name} ve bu firmaya bağlı kullanıcı hesapları kalıcı olarak silinecek.'),
            const SizedBox(height: 8),
            const Text(
              'Bu işlem geri alınamaz. Güvenlik için firma adını aşağıya aynen yazın.',
              style: TextStyle(color: Color(0xFFD24B4B), fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              decoration: InputDecoration(labelText: 'Firma adı', hintText: company.name),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Vazgeç')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFD24B4B)),
            onPressed: () => Navigator.pop(dialogContext, controller.text.trim() == company.name.trim()),
            child: const Text('Firmayı Sil'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (approved != true || _saving) return;

    setState(() => _saving = true);
    try {
      final data = await _invoke({'action': 'delete_company', 'company_id': company.id});
      if (data['success'] != true) {
        throw Exception(data['message']?.toString() ?? 'Firma silinemedi.');
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${company.name} silindi.')));
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _companies.where((e) => e.isActive).length;
    final managers = _companies.where((e) => e.managerName.isNotEmpty).length;
    final totalStaff = _companies.fold<int>(
      0,
      (sum, e) => sum + e.managerCount + e.secretaryCount + e.technicianCount,
    );
    final phone = MediaQuery.sizeOf(context).width < 760;

    return ManagementShell(
      role: AppRole.admin,
      title: 'MOTUS Firmaları',
      subtitle: 'Süper Yönetici • Firma ve yönetici oluşturma merkezi',
      actions: [
        if (!phone)
          FilledButton.icon(
            onPressed: _saving ? null : _createCompany,
            icon: const Icon(Icons.add_business_rounded),
            label: const Text('Yeni Firma'),
          ),
        if (phone)
          IconButton(
            tooltip: 'Yeni Firma',
            onPressed: _saving ? null : _createCompany,
            icon: const Icon(Icons.add_business_rounded),
          ),
        IconButton(
          tooltip: 'Yenile',
          onPressed: _loading ? null : _load,
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
      child: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: EdgeInsets.all(phone ? 12 : 18),
          children: [
            Container(
              padding: EdgeInsets.all(phone ? 14 : 18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF071C2D), Color(0xFF0C6375)],
                ),
                borderRadius: BorderRadius.circular(16),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final narrow = constraints.maxWidth < 760;
                  final info = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'MOTUS Süper Yönetici',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 21,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Yeni firmayı ve ilk yöneticisini buradan oluştur. Firma açıldıktan sonra yönetici kendi personelini MOTUS içinden ekler.',
                        style: TextStyle(
                          color: Color(0xFFD4E9EE),
                          height: 1.35,
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _saving ? null : _createCompany,
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('Firma + Yönetici Oluştur'),
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: const Color(0xFF0C6375),
                        ),
                      ),
                    ],
                  );
                  return info;
                },
              ),
            ),
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final columns = width >= 1000
                    ? 4
                    : width >= 620
                        ? 2
                        : 2;
                final metrics = [
                  _Metric(
                    'Toplam Firma',
                    '${_companies.length}',
                    Icons.apartment_rounded,
                    const Color(0xFF0A99A7),
                  ),
                  _Metric(
                    'Aktif Firma',
                    '$active',
                    Icons.verified_outlined,
                    const Color(0xFF14A160),
                  ),
                  _Metric(
                    'Firma Yöneticisi',
                    '$managers',
                    Icons.admin_panel_settings_outlined,
                    const Color(0xFF7559E8),
                  ),
                  _Metric(
                    'Toplam Personel',
                    '$totalStaff',
                    Icons.groups_2_outlined,
                    const Color(0xFFE87922),
                  ),
                ];
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: metrics.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: 9,
                    mainAxisSpacing: 9,
                    childAspectRatio: width < 620 ? 1.65 : 2.3,
                  ),
                  itemBuilder: (_, index) =>
                      _PlatformMetricCard(metric: metrics[index]),
                );
              },
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Firmalar',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                if (!_loading)
                  Text(
                    '${_companies.length} kayıt',
                    style: const TextStyle(color: Color(0xFF718096)),
                  ),
              ],
            ),
            const SizedBox(height: 9),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(48),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              _ErrorCard(message: _error!, onRetry: _load)
            else if (_companies.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(30),
                  child: Column(
                    children: [
                      const Icon(
                        Icons.apartment_outlined,
                        size: 48,
                        color: Color(0xFF0A99A7),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Henüz firma yok.',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _createCompany,
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('İlk Firmayı Oluştur'),
                      ),
                    ],
                  ),
                ),
              )
            else
              ..._companies.map(
                (company) => _CompanyCard(
                  company: company,
                  busy: _saving,
                  onToggle: () => _toggleCompany(company),
                  onDelete: () => _deleteCompany(company),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Metric {
  const _Metric(this.label, this.value, this.icon, this.color);

  final String label;
  final String value;
  final IconData icon;
  final Color color;
}

class _PlatformMetricCard extends StatelessWidget {
  const _PlatformMetricCard({required this.metric});

  final _Metric metric;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            CircleAvatar(
              radius: 19,
              backgroundColor: metric.color.withValues(alpha: .12),
              child: Icon(metric.icon, color: metric.color, size: 20),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    metric.label,
                    maxLines: 2,
                    style: const TextStyle(
                      color: Color(0xFF65758A),
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    metric.value,
                    style: const TextStyle(
                      color: Color(0xFF10243A),
                      fontSize: 21,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CompanyCard extends StatelessWidget {
  const _CompanyCard({
    required this.company,
    required this.busy,
    required this.onToggle,
    required this.onDelete,
  });

  final _PlatformCompany company;
  final bool busy;
  final VoidCallback onToggle;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final phone = MediaQuery.sizeOf(context).width < 720;
    final date = company.createdAt == null
        ? '-'
        : DateFormat('dd.MM.yyyy').format(company.createdAt!.toLocal());

    final details = Wrap(
      spacing: 8,
      runSpacing: 7,
      children: [
        _Tag(
          icon: Icons.admin_panel_settings_outlined,
          text: company.managerName.isEmpty
              ? 'Yönetici yok'
              : company.managerName,
        ),
        _Tag(
          icon: Icons.engineering_outlined,
          text: '${company.technicianCount} Tekniker',
        ),
        _Tag(
          icon: Icons.support_agent_outlined,
          text: '${company.secretaryCount} Sekreter',
        ),
        _Tag(
          icon: Icons.calendar_today_outlined,
          text: 'Açılış $date',
        ),
      ],
    );

    return Card(
      margin: const EdgeInsets.only(bottom: 9),
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: phone
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _CompanyTitle(company: company),
                  const SizedBox(height: 10),
                  details,
                  const SizedBox(height: 11),
                  OutlinedButton.icon(
                    onPressed: busy ? null : onToggle,
                    icon: Icon(
                      company.isActive
                          ? Icons.pause_circle_outline_rounded
                          : Icons.play_circle_outline_rounded,
                    ),
                    label: Text(
                      company.isActive ? 'Firmayı Askıya Al' : 'Aktifleştir',
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Firmayı Sil',
                    onPressed: busy ? null : onDelete,
                    icon: const Icon(Icons.delete_forever_outlined),
                    color: const Color(0xFFD24B4B),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: busy ? null : onDelete,
                    icon: const Icon(Icons.delete_forever_outlined),
                    label: const Text('Firmayı Sil'),
                    style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFD24B4B)),
                  ),
                ],
              )
            : Row(
                children: [
                  Expanded(flex: 3, child: _CompanyTitle(company: company)),
                  Expanded(flex: 5, child: details),
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    onPressed: busy ? null : onToggle,
                    icon: Icon(
                      company.isActive
                          ? Icons.pause_circle_outline_rounded
                          : Icons.play_circle_outline_rounded,
                    ),
                    label: Text(
                      company.isActive ? 'Askıya Al' : 'Aktifleştir',
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _CompanyTitle extends StatelessWidget {
  const _CompanyTitle({required this.company});

  final _PlatformCompany company;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        CircleAvatar(
          radius: 21,
          backgroundColor: company.isActive
              ? const Color(0xFFE7F8EE)
              : const Color(0xFFF1F3F5),
          child: Icon(
            Icons.apartment_rounded,
            color: company.isActive
                ? const Color(0xFF14A160)
                : const Color(0xFF8793A3),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                company.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 3),
              Row(
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: company.isActive
                          ? const Color(0xFFE7F8EE)
                          : const Color(0xFFFFECEC),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      company.isActive ? 'AKTİF' : 'ASKIDA',
                      style: TextStyle(
                        color: company.isActive
                            ? const Color(0xFF12814E)
                            : const Color(0xFFD24B4B),
                        fontSize: 9,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  if (company.managerUsername.isNotEmpty) ...[
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        '@${company.managerUsername}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF718096),
                          fontSize: 10.5,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF6F9FB),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: const Color(0xFFE3EAF0)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: const Color(0xFF60758A)),
          const SizedBox(width: 4),
          Text(
            text,
            style: const TextStyle(
              color: Color(0xFF4D6174),
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          children: [
            const Icon(
              Icons.error_outline_rounded,
              color: Color(0xFFD24B4B),
              size: 36,
            ),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Tekrar Dene'),
            ),
          ],
        ),
      ),
    );
  }
}

class _NewCompanyDialog extends StatefulWidget {
  const _NewCompanyDialog();

  @override
  State<_NewCompanyDialog> createState() => _NewCompanyDialogState();
}

class _NewCompanyDialogState extends State<_NewCompanyDialog> {
  final companyName = TextEditingController();
  final legalName = TextEditingController();
  final companyPhone = TextEditingController();
  final companyEmail = TextEditingController();

  final managerFullName = TextEditingController();
  final managerUsername = TextEditingController();
  final managerEmail = TextEditingController();
  final managerPhone = TextEditingController();

  @override
  void dispose() {
    companyName.dispose();
    legalName.dispose();
    companyPhone.dispose();
    companyEmail.dispose();
    managerFullName.dispose();
    managerUsername.dispose();
    managerEmail.dispose();
    managerPhone.dispose();
    super.dispose();
  }

  void _save() {
    final name = companyName.text.trim();
    final manager = managerFullName.text.trim();
    final username = managerUsername.text.trim();
    final email = managerEmail.text.trim();

    if (name.isEmpty ||
        manager.isEmpty ||
        username.isEmpty ||
        email.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Firma adı, yönetici adı, kullanıcı adı ve e-posta zorunlu.',
          ),
        ),
      );
      return;
    }

    Navigator.pop(
      context,
      _NewCompanyData(
        companyName: name,
        legalName: legalName.text.trim(),
        companyPhone: companyPhone.text.trim(),
        companyEmail: companyEmail.text.trim(),
        managerFullName: manager,
        managerUsername: username,
        managerEmail: email,
        managerPhone: managerPhone.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    return AlertDialog(
      title: const Text('Yeni Firma + Yönetici'),
      content: SizedBox(
        width: width < 720 ? width * .88 : 660,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _FormSectionTitle(
                icon: Icons.apartment_rounded,
                title: 'Firma Bilgileri',
              ),
              const SizedBox(height: 10),
              TextField(
                controller: companyName,
                decoration: const InputDecoration(
                  labelText: 'Firma Adı *',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: legalName,
                decoration: const InputDecoration(
                  labelText: 'Ticari Ünvan',
                ),
              ),
              const SizedBox(height: 10),
              LayoutBuilder(
                builder: (context, constraints) {
                  final stack = constraints.maxWidth < 540;
                  final children = [
                    TextField(
                      controller: companyPhone,
                      keyboardType: TextInputType.phone,
                      decoration:
                          const InputDecoration(labelText: 'Firma Telefonu'),
                    ),
                    TextField(
                      controller: companyEmail,
                      keyboardType: TextInputType.emailAddress,
                      decoration:
                          const InputDecoration(labelText: 'Firma E-posta'),
                    ),
                  ];
                  if (stack) {
                    return Column(
                      children: [
                        children[0],
                        const SizedBox(height: 10),
                        children[1],
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: children[0]),
                      const SizedBox(width: 10),
                      Expanded(child: children[1]),
                    ],
                  );
                },
              ),
              const SizedBox(height: 18),
              const Divider(),
              const SizedBox(height: 12),
              const _FormSectionTitle(
                icon: Icons.admin_panel_settings_outlined,
                title: 'İlk Firma Yöneticisi',
              ),
              const SizedBox(height: 5),
              const Text(
                'Yönetici şifresini Süper Yönetici belirlemez. Firma oluşturulunca yöneticinin e-postasına güvenli şifre oluşturma daveti gönderilir.',
                style: TextStyle(
                  color: Color(0xFF718096),
                  fontSize: 11,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: managerFullName,
                decoration: const InputDecoration(
                  labelText: 'Ad Soyad *',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: managerUsername,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Kullanıcı Adı *',
                ),
              ),
              const SizedBox(height: 10),
              LayoutBuilder(
                builder: (context, constraints) {
                  final stack = constraints.maxWidth < 540;
                  final email = TextField(
                    controller: managerEmail,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Yönetici E-posta *',
                    ),
                  );
                  final phone = TextField(
                    controller: managerPhone,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'Yönetici Telefonu',
                    ),
                  );
                  if (stack) {
                    return Column(
                      children: [
                        email,
                        const SizedBox(height: 10),
                        phone,
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: email),
                      const SizedBox(width: 10),
                      Expanded(child: phone),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Vazgeç'),
        ),
        FilledButton.icon(
          onPressed: _save,
          icon: const Icon(Icons.add_business_rounded),
          label: const Text('Firmayı Oluştur'),
        ),
      ],
    );
  }
}

class _FormSectionTitle extends StatelessWidget {
  const _FormSectionTitle({required this.icon, required this.title});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: const Color(0xFF0A99A7)),
        const SizedBox(width: 7),
        Text(
          title,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w900,
          ),
        ),
      ],
    );
  }
}

class _NewCompanyData {
  const _NewCompanyData({
    required this.companyName,
    required this.legalName,
    required this.companyPhone,
    required this.companyEmail,
    required this.managerFullName,
    required this.managerUsername,
    required this.managerEmail,
    required this.managerPhone,
  });

  final String companyName;
  final String legalName;
  final String companyPhone;
  final String companyEmail;
  final String managerFullName;
  final String managerUsername;
  final String managerEmail;
  final String managerPhone;
}

class _PlatformCompany {
  const _PlatformCompany({
    required this.id,
    required this.name,
    required this.isActive,
    required this.managerName,
    required this.managerUsername,
    required this.managerCount,
    required this.secretaryCount,
    required this.technicianCount,
    required this.createdAt,
  });

  final String id;
  final String name;
  final bool isActive;
  final String managerName;
  final String managerUsername;
  final int managerCount;
  final int secretaryCount;
  final int technicianCount;
  final DateTime? createdAt;

  factory _PlatformCompany.fromJson(Map<String, dynamic> json) {
    int i(Object? value) {
      if (value is int) return value;
      return int.tryParse(value?.toString() ?? '') ?? 0;
    }

    return _PlatformCompany(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      isActive: json['is_active'] == true,
      managerName: json['manager_name']?.toString() ?? '',
      managerUsername: json['manager_username']?.toString() ?? '',
      managerCount: i(json['manager_count']),
      secretaryCount: i(json['secretary_count']),
      technicianCount: i(json['technician_count']),
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? ''),
    );
  }
}
