String firstName(dynamic name)=>(name?.toString().trim()??'').split(RegExp(r'\s+')).first;
String visibleNote(dynamic raw){
 final result=<String>{};
 for(var s in (raw?.toString()??'').split(RegExp(r'[\r\n]+'))){
  s=s.trim();
  if(RegExp(r'^(MEHMET\s+(kaynak|geçmiş)|Kaynak\b|Özel arama tarihi\s*:|Bakım periyodu\s*:|KARA LİSTE:|Tamamlanmış iş \d|Randevu saati belirtilmemiş|İşlem:)',caseSensitive:false).hasMatch(s))continue;
  if(RegExp(r'^Arama \d{4}-').hasMatch(s)){
   final fields=s.split('|');if(fields.length<3)continue;
   s=fields.skip(2).takeWhile((v)=>!v.trim().startsWith('Tekrar:')).join(' ').trim();
  }
  final tag=RegExp(r'\s*\|?\s*Kaynak\s*:\s*(.*)$',caseSensitive:false).firstMatch(s);
  if(tag!=null)s=s.substring(0,tag.start).trim();
  s=s.replaceFirst(RegExp(r'^Eski not:\s*',caseSensitive:false),'').replaceAll(RegExp(r'(?:MEHMET\s+)?kaynak\s+(?:müşteri|iş)\s*#?\d+',caseSensitive:false),'').trim();
  if(s.isEmpty||s=='—'||RegExp(r'^Kaynak',caseSensitive:false).hasMatch(s))continue;
  final who=(tag?.group(1)??'').split(',').map(firstName).where((v)=>RegExp(r'^[a-zA-ZçÇğĞıİöÖşŞüÜ]+$').hasMatch(v)).toSet().join(', ');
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
