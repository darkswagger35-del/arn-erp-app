/// Existing import metadata is kept intact; only the customer-facing view is normalized.
bool isLegacyImport(String? notes) =>
    RegExp(r'^\s*MEHMET geçmiş\s+#\d+', caseSensitive: false).hasMatch(notes ?? '');

String legacyProductName(String name) {
  final parts = name.split('+').map((part) => part.trim()).toList();
  final digital = parts.any((part) =>
      const ['dijital', 'diğital', 'dijital tds', 'diğital tds', 'dijital tam takım'].contains(part.toLowerCase()));
  final normalized = <String>[];
  if (digital) normalized.add('Dijital Tam Takım');
  for (final part in parts) {
    final key = part.toLowerCase();
    if (digital && const ['tam takım', 'dijital', 'diğital', 'dijital tds', 'diğital tds', 'dijital tam takım'].contains(key)) continue;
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
  final value = RegExp(r'^Fiyat:\s*(\d+(?:[.,]\d+)?)(?:\s*(?:TL|tl|₺))+\s*$', multiLine: true)
      .firstMatch(notes!)?.group(1);
  return value == null ? null : double.tryParse(value.replaceAll(',', '.'));
}

/// Don't remove user-authored notes. The source/import headers remain in the database.
String? customerFacingNote(String? notes) {
  if (!isLegacyImport(notes)) return notes;
  final text = notes!.split('\n').where((line) =>
      !RegExp(r'^\s*(MEHMET geçmiş\s+#\d+|İşlem:|Adet:|Fiyat:|Ödeme durumu:|Tekniker:|Sekreter:|Kaynak:|Orijinal ürün:)', caseSensitive: false)
          .hasMatch(line)).join('\n').trim();
  return text.isEmpty ? null : text;
}
