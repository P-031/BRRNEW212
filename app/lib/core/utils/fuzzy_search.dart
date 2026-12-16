/// วรรณยุกต์+การันต์ไทย (่ ้ ๊ ๋ ์ = U+0E48–0E4C) — ตัดออกก่อนเทียบ
/// ทนการพิมพ์ผิดวรรณยุกต์ "อ่อย"≡"อ้อย" ซึ่งเป็นพิมพ์ผิดที่พบบ่อย
/// สุดในชื่อแปลง/ชาวไร่ (ไม่ตัด ํ เพราะเป็นส่วนของสระ อำ)
final _thaiToneMarks = RegExp('[่-์]');

/// normalize ก่อนเทียบ — lowercase + ตัดวรรณยุกต์
String _norm(String s) => s.toLowerCase().replaceAll(_thaiToneMarks, '');

/// วรรณยุกต์ที่คนพิมพ์สลับกันบ่อย (รวมการันต์)
const _thaiTones = ['่', '้', '๊', '๋', '์'];

/// variant ของ [q] โดยสลับวรรณยุกต์แต่ละตำแหน่งเป็นตัวอื่น — server
/// เทียบ ilike ดิบไม่ทนพิมพ์ผิด ("อ่อย" ไม่เจอ "อ้อย") ฝั่ง client
/// เลยต้องยิงทางเลือกเพิ่มเอง เฉพาะตอนค้นปกติไม่เจอเท่านั้น
/// [cap] จำกัดจำนวน variant รวม — คำที่มีวรรณยุกต์เยอะไม่ให้ query ระเบิด
List<String> thaiToneVariants(String q, {int cap = 6}) {
  final chars = q.split('');
  final out = <String>[];
  for (var i = 0; i < chars.length && out.length < cap; i++) {
    if (!_thaiTones.contains(chars[i])) continue;
    for (final t in _thaiTones) {
      if (t == chars[i]) continue;
      if (out.length >= cap) return out;
      out.add(([...chars]..[i] = t).join());
    }
  }
  return out;
}

/// คำนำหน้าที่มักตามหลังช่องว่างในชื่อแปลง ("แปลงอ้อย บ้านสี่เหลี่ยม")
/// — ใช้เดาจุดแทรกช่องว่างเพราะคนพิมพ์ไทยรวดเดียวไม่เว้นวรรค
const _spaceBoundaryWords = [
  'บ้าน',
  'โคก',
  'หนอง',
  'ดอน',
  'ทุ่ง',
  'ห้วย',
  'บ่อ',
  'คลอง',
  'หมู่',
  'ตำบล',
  'อำเภอ',
  'วัง',
  'เกาะ',
  'ป่า',
];

/// ตัวอักษรประกบ (สระบน/ล่าง วรรณยุกต์ การันต์) — แทรกช่องว่าง
/// ก่อนตัวพวกนี้จะฉีกอักษรออกจากตัวสะกดได้ variant ขยะ
bool _isCombining(int cu) =>
    cu == 0x0E31 ||
    (cu >= 0x0E34 && cu <= 0x0E3A) ||
    (cu >= 0x0E47 && cu <= 0x0E4E);

/// สระนำหน้า (เ แ โ ใ ไ) — แทรกช่องว่างหลังพวกนี้จะแยกสระจากพยัญชนะ
bool _isLeadingVowel(int cu) => cu >= 0x0E40 && cu <= 0x0E44;

/// variant ของ [q] สำหรับยิงหา server เผื่อพิมพ์ผิด — server เทียบ
/// ilike ดิบไม่ทนช่องว่าง/วรรณยุกต์ ("แปลงอ่อยบ้านสี่เหลี่ยม" ไม่เจอ
/// "แปลงอ้อย บ้านสี่เหลี่ยม") ฝั่ง client เลยยิงทางเลือกเพิ่มเอง
/// เฉพาะตอนค้นปกติไม่เจอเท่านั้น — ยิงทีเดียวพร้อมกันทั้งชุดเลย
/// ลำดับมีผลแค่ว่าอันไหนโดน [cap] ตัดทิ้ง ลำดับตามความน่าจะเป็น:
/// 1. ตัดช่องว่างทิ้งทั้งหมด (พิมพ์เผลอเว้น แต่ DB เก็บติดกัน)
/// 2. แทรกช่องว่างจุดน่าจะเป็น (หลัง "แปลง" / ก่อน บ้าน/โคก/หนอง…)
///    + variant วรรณยุกต์ของแต่ละแบบ — ครอบพิมพ์ผิดทั้งคู่พร้อมกัน
/// 3. สลับวรรณยุกต์ของ q ดิบ ("อ่อย"→"อ้อย")
/// 4. แทรกช่องว่างตำแหน่งอื่นที่เหลือ ซ้าย→ขวา
List<String> thaiSearchVariants(String q, {int cap = 14}) {
  final out = <String>[];
  final seen = {q};
  void add(String s) {
    if (out.length < cap && seen.add(s)) out.add(s);
  }

  void addWithTones(String s) {
    add(s);
    for (final v in thaiToneVariants(s, cap: 4)) {
      add(v);
    }
  }

  add(q.replaceAll(RegExp(r'\s+'), ''));

  // จุดแทรกช่องว่างที่น่าจะเป็นก่อน — หลัง "แปลง" กับก่อนคำนำหน้า
  final priority = <int>{
    if (q.startsWith('แปลง') && q.length > 4) 4,
    for (final w in _spaceBoundaryWords)
      for (var i = q.indexOf(w); i > 0; i = q.indexOf(w, i + 1)) i,
  };
  bool okPos(int pos) {
    final before = q.codeUnitAt(pos - 1);
    final after = q.codeUnitAt(pos);
    // ติดช่องว่างเดิม = variant เว้นสองช่อง ไร้ประโยชน์
    if (before == 0x20 || after == 0x20) return false;
    return !(_isCombining(after) ||
        _isCombining(before) ||
        _isLeadingVowel(before) ||
        _isLeadingVowel(after));
  }

  for (final pos in priority.toList()..sort()) {
    if (out.length >= cap) return out;
    if (okPos(pos)) {
      addWithTones('${q.substring(0, pos)} ${q.substring(pos)}');
    }
  }
  for (final v in thaiToneVariants(q)) {
    add(v);
  }
  for (var pos = 1; pos < q.length && out.length < cap; pos++) {
    if (priority.contains(pos) || !okPos(pos)) continue;
    addWithTones('${q.substring(0, pos)} ${q.substring(pos)}');
  }
  return out;
}

/// เทียบข้อความแบบทนช่องว่าง — "แปลง บ้าน" เจอ "แปลงบ้านสะเดา"
/// (ตัดช่องว่างทั้งสองข้างก่อนเทียบ); พิมพ์หลายคำได้ ทุกคำต้อง
/// ปรากฏในข้อมูลไม่สนลำดับ ("ดาว สะเดา" เจอ "ดาวดาว บ้านสะเดา")
/// + ทนวรรณยุกต์ผิด — "อ่อย" เจอ "อ้อย"
/// ใช้ร่วมกันทุกช่องค้นหา — แผนที่/option popup/picker sheet
bool looseContains(String haystack, String query) {
  final hay = _norm(haystack);
  final q = _norm(query);
  final compactQ = q.replaceAll(RegExp(r'\s+'), '');
  if (compactQ.isEmpty) return true;
  if (hay.replaceAll(RegExp(r'\s+'), '').contains(compactQ)) return true;
  return q
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty)
      .every((t) => hay.contains(t));
}

/// ค้นหารายการแบบใช้ร่วมทั้งแอป — ตรงก่อน (`contains`) ถ้าไม่เจอ
/// เลยค่อยหา "คำใกล้เคียง" ด้วย LCS similarity ≥ [threshold]
/// (เช่น "อ้อยตน" เจอ "อ้อยต้นฝน", พิมพ์เกิน/ตก 1-2 ตัวก็ยังเจอ)
///
/// คืน: รายการที่ตรง หรือใกล้เคียงเรียงมาก→น้อย (สูงสุด [limit] รายการ)
List<T> fuzzySearch<T>(
  Iterable<T> items,
  String query,
  String Function(T) labelOf, {
  double threshold = 0.6,
  int limit = 10,
}) {
  if (query.isEmpty) return items.toList();
  // เทียบตัวพิมพ์เล็ก + ทนช่องว่าง/วรรณยุกต์ — ชื่ออังกฤษพิมพ์
  // เล็ก/ใหญ่ต่างกันก็เจอ พิมพ์เว้นวรรค/วรรณยุกต์ผิดก็เจอ
  final q = _norm(query);
  final direct = [
    for (final i in items)
      if (looseContains(labelOf(i), q)) i,
  ];
  if (direct.isNotEmpty) return direct;
  final scored = [
    for (final i in items) (item: i, score: _lcsRatio(q, _norm(labelOf(i)))),
  ]..sort((a, b) => b.score.compareTo(a.score));
  return [
    for (final s in scored)
      if (s.score >= threshold) s.item,
  ].take(limit).toList();
}

/// สัดส่วนตัวอักษรของ [query] ที่เรียงลำดับตรงกันใน [target]
/// (longest common subsequence / ความยาว query)
double _lcsRatio(String query, String target) {
  final n = target.length;
  var prev = List<int>.filled(n + 1, 0);
  for (var i = 1; i <= query.length; i++) {
    final cur = List<int>.filled(n + 1, 0);
    for (var j = 1; j <= n; j++) {
      cur[j] = query[i - 1] == target[j - 1]
          ? prev[j - 1] + 1
          : (prev[j] > cur[j - 1] ? prev[j] : cur[j - 1]);
    }
    prev = cur;
  }
  return prev[n] / query.length;
}
