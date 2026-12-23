import 'package:flutter_test/flutter_test.dart';
import 'package:arn_erp_app/features/maintenance/data/legacy_customer_import.dart';

void main() {
  test('legacy imported prices remain intact', () {
    expect(legacyImportedAmount('MEHMET geçmiş #1\nFiyat: 1500 TL\nKaynak: eski.xlsx'), 1500);
    expect(legacyImportedAmount('MEHMET geçmiş #2\nFiyat: 1100 tl TL'), 1100);
    expect(legacyImportedAmount('MEHMET geçmiş #3\nFiyat: belirtilmemiş'), isNull);
    expect(legacyImportedAmount('Fiyat: 1500 TL'), isNull);
  });
  test('digital maintenance is separate from device sales', () {
    expect(legacyProductName('Tam Takım + Dijital TDS'), 'Dijital Tam Takım');
    expect(legacyProductName('Dijital TDS + Çekvalf'), 'Dijital Tam Takım + Çekvalf');
    expect(legacyProductName('LG Premium Diğital'), 'LG Premium Diğital');
    expect(legacyProductName('Eco LG + Alkali Filtre + Pompa'), 'LG Eco + Mineral Filtre + Pompa Seti');
    expect(legacyProductName('Montaj'), 'Montaj');
  });
  test('only import metadata is hidden', () {
    expect(customerFacingNote('MEHMET geçmiş #1\nFiyat: 1500 TL\nKaynak: eski.xlsx\nMüşteri cuma aransın'), 'Müşteri cuma aransın');
    expect(customerFacingNote('Gerçek müşteri notu'), 'Gerçek müşteri notu');
  });
}
