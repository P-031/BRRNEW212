/// รอบการใส่ปุ๋ยหนึ่งรอบ — ค่าที่กรอกจาก FertRoundDialog
/// `npk` = ข้อความสูตรปุ๋ยที่แสดง (ชื่อสินค้า หรือ N-P-K)
///
/// wire format อยู่ชั้น model — view สร้าง/อ่านผ่าน field
/// มีชื่อเท่านั้น ไม่ index map ดิบ
class FertRound {
  FertRound({this.date, this.rate, this.npk, this.n, this.p, this.k});

  final DateTime? date;
  final String? rate;
  final String? npk;
  final String? n;
  final String? p;
  final String? k;

  /// อ่านจาก record ที่ persist — ชนิดเสีย (ร่างเวอร์ชันเก่า)
  /// ค่าตกเป็น string ว่าง/null ตามเดิม ไม่ throw
  factory FertRound.fromJson(Map<dynamic, dynamic> j) => FertRound(
    date: DateTime.tryParse('${j['date']}'),
    rate: '${j['rate'] ?? ''}'.trim(),
    npk: '${j['npk'] ?? ''}'.trim(),
    n: '${j['npkN'] ?? ''}'.trim(),
    p: '${j['npkP'] ?? ''}'.trim(),
    k: '${j['npkK'] ?? ''}'.trim(),
  );

  Map<String, dynamic> toJson() {
    final d = date;
    return {
      if (d != null)
        'date':
            '${d.year.toString().padLeft(4, '0')}-'
            '${d.month.toString().padLeft(2, '0')}-'
            '${d.day.toString().padLeft(2, '0')}',
      'rate': ?rate,
      'npk': ?npk,
      'npkN': ?n,
      'npkP': ?p,
      'npkK': ?k,
    };
  }
}
