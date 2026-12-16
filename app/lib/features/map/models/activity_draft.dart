import 'package:brr/features/map/models/fert_round.dart';

/// record กิจกรรมแปลง (ร่างในเครื่อง/ส่งแล้ว) — ห่อ wire map ไว้
/// ชั้น model; view อ่านผ่าน getter/`str`/`boolOf` ไม่ index map ดิบ
///
/// field ฟอร์ม ~35 ตัวเป็น key ไดนามิกตาม schema ที่ backend
/// เก็บเป็น JSON bag — ใช้ `str(k)`/`boolOf(k)` เหมือน ParcelMeta
/// ส่วน key โครงสร้าง (id/photos/status) มี getter มีชื่อ
class ActivityDraft {
  const ActivityDraft(this.raw);

  final Map<String, dynamic> raw;

  /// ค่า string — trim แล้ว, ว่าง → null
  String? str(String k) {
    final v = '${raw[k] ?? ''}'.trim();
    return v.isEmpty ? null : v;
  }

  /// ค่า string เหมือน `str` แต่คืน '' แทน null — ช่องแสดงผล
  String strOrEmpty(String k) => str(k) ?? '';

  /// bool — ชนิดเสีย (ร่างเวอร์ชันเก่าเก็บ "true" เป็น string) → null
  bool? boolOf(String k) => raw[k] is bool ? raw[k] as bool : null;

  String get id => '${raw['id']}';

  /// id แบบ nullable — รายการเสียไม่มี id ไม่ถือว่าเป็นรายการเดียวกัน
  String? get idOrNull => str('id');

  /// uuid บน server (ถ้าเคยส่งขึ้นแล้ว) — record ที่ merge
  /// มาจาก GET /activities ล้วนจะมีแต่ serverId ไม่มี local id
  String? get serverId => str('serverId');

  List<String> get photos => raw['photos'] is List
      ? [for (final p in raw['photos'] as List) '$p']
      : [];

  /// จำนวนรูป — นับ photos ที่มีจริงก่อนเสมอ (photoCount จาก
  /// server อาจ stale ตอน merge กับรูปในเครื่อง); record ที่ส่งจาก
  /// เครื่อง/อุปกรณ์อื่นไม่มีไฟล์จึง fallback photoCount
  int get photoCount => photos.isNotEmpty
      ? photos.length
      : raw['photoCount'] is int
      ? raw['photoCount'] as int
      : 0;

  bool get detailPending => raw['detailPending'] == true;
  bool get seedCane => raw['seedCane'] == true;

  /// 'pending'|'queued'|'sent'|'failed' — ว่าง/ไม่มี = pending
  String get submitStatus => str('submitStatus') ?? 'pending';
  bool get isSent => submitStatus == 'sent';
  bool get isQueued => submitStatus == 'queued';
  bool get isFailed => submitStatus == 'failed';
  bool get isPending => submitStatus == 'pending';

  /// iso string ดิบ — view format เองผ่าน fmtThai* helpers
  String? get plantedAt => str('plantedAt');
  String? get createdAt => str('createdAt');
  String? get recordedBy => str('recordedBy');
  String? get recordedByRole => str('recordedByRole');

  /// รอบใส่ปุ๋ย — parse เป็น FertRound; ชนิดเสียข้ามตัวนั้น
  List<FertRound> get fertilizerRounds {
    final raw = this.raw['fertilizerRounds'];
    if (raw is! List) return const [];
    return [
      for (final r in raw)
        if (r is Map) FertRound.fromJson(r),
    ];
  }
}
