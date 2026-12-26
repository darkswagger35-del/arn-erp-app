String firstName(dynamic name)=>(name?.toString().trim()??'').split(RegExp(r'\s+')).first;
// Display-only cleaning: imported IDs, spreadsheets and structured metadata
// remain in the database for history and reconciliation.
String visibleNote(dynamic raw){
 final result=<String>{};
 final source=raw?.toString()??'';
 final imported=RegExp(r'(^|\n)\s*(MEHMET\s+(kaynak|geçmiş)|Eski not:|Arama \d{4}-)',caseSensitive:false).hasMatch(source);
 final envelope=RegExp(r'^(MEHMET\s+(kaynak|geçmiş)|Kaynak\b|Özel arama tarihi\s*:|Bakım periyodu\s*:|KARA LİSTE:|Tamamlanmış iş \d|Randevu saati belirtilmemiş|İşlem:|Adet:|Fiyat:|Ödeme durumu:|Orijinal ürün:|Tekniker:|Sekreter:|Tekrar:)',caseSensitive:false);
 for(var s in source.split(RegExp(r'[\r\n]+'))){
  s=s.trim();
  if(envelope.hasMatch(s)&&(imported||RegExp(r'^(MEHMET\s+|Kaynak\b|Özel arama tarihi\s*:|Bakım periyodu\s*:|KARA LİSTE:)',caseSensitive:false).hasMatch(s)))continue;
  if(RegExp(r'^Arama \d{4}-').hasMatch(s)){
   final fields=s.split('|');if(fields.length<3)continue;
   s=fields.skip(2).takeWhile((v)=>!v.trim().startsWith('Tekrar:')).join(' ').trim();
  }
  final tag=RegExp(r'\s*\|?\s*Kaynak\s*:\s*(.*)$',caseSensitive:false).firstMatch(s);
  if(tag!=null)s=s.substring(0,tag.start).trim();
  s=s.replaceFirst(RegExp(r'^Eski not:\s*',caseSensitive:false),'').replaceAll(RegExp(r'(?:MEHMET\s+)?kaynak\s+(?:müşteri|iş)\s*#?\d+',caseSensitive:false),'').trim();
  if(s.isEmpty||s=='—'||RegExp(r'^Kaynak',caseSensitive:false).hasMatch(s))continue;
  // An imported filename or worksheet label is not a person's name.
  final who=(tag?.group(1)??'').split(',').map((v)=>v.trim()).where((v)=>RegExp(r'^[a-zA-ZçÇğĞıİöÖşŞüÜ]+(?: [a-zA-ZçÇğĞıİöÖşŞüÜ]+){0,2}$').hasMatch(v)&&!['bakım','montaj','servis','excel','belirsiz','eski kayıt'].contains(v.toLowerCase())).map(firstName).toSet().join(', ');
  if(who.isNotEmpty){result.remove(s);result.add('$who · $s');}else if(!result.any((e)=>e.endsWith(' · $s'))){result.add(s);}
 }
 return result.join('\n');
}

String compactPhone(dynamic raw) {
 final s=raw?.toString()??'';
 var n=s.replaceAll(RegExp(r'\D'),'');
 if(n.length==12 && n.startsWith('90'))n=n.substring(2);
 if(n.length==11 && n.startsWith('0'))n=n.substring(1);
 return n.length==10?'${n.substring(0,3)}-${n.substring(3,6)}-${n.substring(6)}':s;
}

