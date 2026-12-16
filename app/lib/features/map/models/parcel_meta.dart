/// Typed accessor บน `meta` object ของแปลงจาก backend —
/// view/VM อ่าน field มีชื่อแทนการ index `meta['key']` ดิบ
/// ทำให้ wire format (ชื่อ key/ชนิด) ซ่อนอยู่ชั้น model ตาม MVVM;
/// backend เพิ่ม/เปลี่ยน key แก้ที่เดียว
///
/// ใช้ 2 ทาง: `Parcel.meta` (typed แล้ว) หรือ `PlotDetail.meta`
/// ที่ parse จาก payload `/plots/:id` ให้แล้ว
class ParcelMeta {
  const ParcelMeta([this.raw = const {}]);

  bool get isEmpty => raw.isEmpty;
  bool get isNotEmpty => raw.isNotEmpty;

  /// map ดิบ — ใช้เฉพาะจุดที่ต้องส่งต่อทั้งก้อน (เช่น merge เขียน
  /// กลับลง draft) อย่า index จาก view
  final Map<String, dynamic> raw;

  /// ค่าเป็น string ตัดช่องว่าง — ว่าง/ไม่มีคืน null
  String? str(String key) {
    final s = '${raw[key] ?? ''}'.trim();
    return s.isEmpty ? null : s;
  }

  /// ลองหลาย key ตามลำดับ คืนตัวแรกที่มีค่า (fallback chain)
  String? strFirst(Iterable<String> keys) {
    for (final k in keys) {
      final v = str(k);
      if (v != null) return v;
    }
    return null;
  }

  /// ค่าดิบตาม key — เผื่อ key พิเศษ/ไดนามิกที่ยังไม่มี getter
  /// (เช่น '${prefix}Code' ของกลุ่มอ้อย) ใช้แทน raw[key] ตรง
  Object? operator [](String key) => raw[key];

  DateTime? date(String key) => DateTime.tryParse('${raw[key] ?? ''}');

  /// list ดิบของ key (เช่น photos) — คืน null ถ้าไม่ใช่ List
  List<Object?>? list(String key) => raw[key] is List ? raw[key] as List : null;

  // ---- ข้อมูลแปลง ----
  String? get productionYear => str('productionYear');
  String? get caneType => str('caneType');
  String? get caneGroup => str('caneGroup');
  String? get caneVariety => str('caneVariety');
  String? get grade => strFirst(const ['grade', 'plotGrade']);
  String? get photoUrl => strFirst(const ['photoUrl', 'imageUrl']);
  String? get project => str('project');
  String? get prevPlotNo => str('prevPlotNo');
  String? get ownership => str('ownership');
  String? get terrain => str('terrain');
  String? get hasLoss => str('hasLoss');
  String? get lossRai => str('lossRai');
  String? get targetYield => str('targetYield');
  String? get note => str('note');
  String? get zone => str('zone');
  String? get rootNo => str('rootNo');
  String? get sequenceNo => str('sequenceNo');

  // ---- ชาวไร่/นักส่งเสริม ----
  String? get farmerName => str('farmerName');
  String? get farmerId => str('farmerId');
  String? get farmer => str('farmer');
  String? get officerCode => str('officerCode');
  String? get officerName => str('officerName');
  String? get officerEmail => str('officerEmail');
  String? get phone => strFirst(const ['phone', 'farmerPhone', 'tel']);

  // ---- ที่ตั้ง ----
  String? get province => str('province');
  String? get district => str('district');
  String? get subdistrict => str('subdistrict');
  String? get village => str('village');

  // ---- โครงการ/สำรวจ ----
  String? get groupCode => str('groupCode');
  String? get survey => str('survey');
  String? get clientId => str('clientId');
  DateTime? get confirmedAt => date('confirmedAt');

  /// path รูปที่ persist ไว้ในแปลง/ร่าง
  List<Object?>? get photos => list('photos');
}

/// `area` object ของ detail payload — `{rai, ngan, wa, raiDecimal}`
/// ผลของ splitThaiArea ฝั่ง backend (area.ts) — parse โดย
/// `PlotDetail.area`
class AreaInfo {
  const AreaInfo({this.rai, this.ngan, this.wa, this.raiDecimal});

  final int? rai;
  final int? ngan;
  final double? wa;
  final double? raiDecimal;

  /// "x ไร่ y งาน z ตร.วา" — format เดียวกับ Parcel.formatThaiArea
  String get label =>
      '${rai ?? 0} ไร่ ${ngan ?? 0} งาน ${(wa ?? 0).toStringAsFixed(0)} ตร.วา';
}
