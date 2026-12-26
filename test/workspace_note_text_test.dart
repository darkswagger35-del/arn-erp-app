import 'package:flutter_test/flutter_test.dart';
import '../lib/app/note_text.dart';

void main() {
  test('import details do not appear as customer notes', () {
    expect(visibleNote('MEHMET geçmiş #686\nİşlem: Bakım\nAdet: 1\nFiyat: 1500 TL\nÖdeme durumu: kaynakta belirtilmemiş\nKaynak: 2025 Eylül.xlsx / 26 | Bakım\nOrijinal ürün: 5li filtre değişimi'), isEmpty);
    expect(visibleNote('MEHMET kaynak müşteri #588\nBakım periyodu: 6 ay\nEski not: 21 inde ara | Kaynak: Sultan\nÖzel arama tarihi: 2026-12-21'), 'Sultan · 21 inde ara');
    expect(visibleNote('Eski not: Yeniden ara | Kaynak: 2025 Eylül.xlsx'), 'Yeniden ara');
    expect(visibleNote('Arama 2026-12-15 15:07:23 | İleri tarihte aranacak | durumu yok 21 inde ara | Tekrar: 2026-12-21'), 'durumu yok 21 inde ara');
    expect(visibleNote('Fiyat: 1500 TL teklif edildi'), 'Fiyat: 1500 TL teklif edildi');
  });
  test('phones use the customer directory format', () {
    expect(compactPhone('+90 542 352 53 48'), '542-352-5348');
    expect(compactPhone('05423525348'), '542-352-5348');
  });
}
