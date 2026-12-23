/// Existing import metadata is kept intact; only the customer-facing view is normalized.
bool isLegacyImport(String? notes) =>
    RegExp(r'^\s*MEHMET geçmiş\s+#\d+', caseSensitive: false).hasMatch(notes ?? '');

String legacyProductName(String name, {String? notes}) {
  final installation = RegExp(r'^İşlem:\s*Montaj\s*$', multiLine: true).hasMatch(notes ?? '');
  // Device sales are not digital filter maintenance.
  if (installation && name.toLowerCase() == 'dijital tds') {
    final original = RegExp(r'^Orijinal ürün:\s*([^\r\n]+)', multiLine: true).firstMatch(notes ?? '')?.group(1);
    return original?.trim().isNotEmpty == true ? original!.trim() : name;
  }
  final parts = name.split('+').map((part) => part.trim()).toList();
  const digitalNames = ['dijital', 'diğital', 'dijital tds', 'diğital tds', 'dijital tam takım'];
  final digital = parts.any((part) => digitalNames.contains(part.toLowerCase()));
  final normalized = <String>[];
  if (digital) normalized.add('Dijital Tam Takım');
  for (final part in parts) {
    final key = part.toLowerCase();
    if (digital && (key == 'tam takım' || digitalNames.contains(key))) continue;
    final value = switch (key) {
      'alkali' || 'alkali filtre' || 'b12' => 'Mineral Filtre',
      'pompa' || 'pompa seti' => 'Pompa Seti',
      'eco lg' || 'lg eco' => 'LG Eco',
      'yumuşatma' || 'yumuşatma cihazı' => 'Yumuşatma Cihazı',
      "5'li filtre" || '5’li filtre' || '5li filtre' || 'tam takım' => 'Tam Takım',
      '300 gbt' => '300 GPD',
      '500 gbt' => '500 GPD',
      'ön takım' => 'Ön Takım',
      _ => part,
    };
    if (value.isNotEmpty && !normalized.contains(value)) normalized.add(value);
  }
  return normalized.isEmpty ? name : normalized.join(' + ');
}

double? legacyImportedAmount(String? notes) {
  if (!isLegacyImport(notes)) return null;
  final raw = notes!;
  final value = RegExp(r'^Fiyat:\s*(\d+(?:[.,]\d+)?)(?:[ \t]*(?:TL|tl|₺))+[ \t]*$', multiLine: true)
      .firstMatch(raw)?.group(1);
  if (value != null) return double.tryParse(value.replaceAll(',', '.'));
  final installment = RegExp(r'^Fiyat:\s*(\d{1,3}(?:\.\d{3})+|\d+)[ \t]*/[^\r\n]+[ \t]*TL[ \t]*$', multiLine: true)
      .firstMatch(raw)?.group(1);
  return installment == null ? null : double.tryParse(installment.replaceAll('.', ''));
}

String? customerFacingNote(String? notes) {
  if (!isLegacyImport(notes)) return notes;
  final text = notes!.split('\n').where((line) =>
      !RegExp(r'^\s*(MEHMET geçmiş\s+#\d+|İşlem:|Adet:|Fiyat:|Ödeme durumu:|Tekniker:|Sekreter:|Kaynak:|Orijinal ürün:)', caseSensitive: false)
          .hasMatch(line)).join('\n').trim();
  return text.isEmpty ? null : text;
}
