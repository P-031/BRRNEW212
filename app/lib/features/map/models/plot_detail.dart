import 'package:brr/core/utils/json_safe.dart';
import 'package:brr/features/map/models/parcel_meta.dart';

/// ชาวไร่ใน detail payload — `{username,id,displayName,email,phone}`
/// wire format ซ่อนไว้ชั้น model; view อ่าน field มีชื่อเท่านั้น
class FarmerInfo {
  const FarmerInfo._(this.raw);

  /// ห่อ object `farmer` ของ detail — ไม่ใช่ map → null
  static FarmerInfo? of(Object? raw) {
    final m = asStringMap(raw);
    return m == null ? null : FarmerInfo._(m);
  }

  final Map<String, dynamic> raw;

  String? _s(String k) {
    final v = '${raw[k] ?? ''}'.trim();
    return v.isEmpty ? null : v;
  }

  String? get username => _s('username');
  String? get id => _s('id');
  String? get displayName => _s('displayName');
  String? get email => _s('email');
  String? get phone => _s('phone');
}

/// payload `GET /plots/:id` ทั้งก้อน — ห่อ key ระดับบนให้ view
/// อ่านผ่าน field มีชื่อแทน `detail['key']` ดิบ
class PlotDetail {
  const PlotDetail._(this.raw);

  /// ห่อ payload — null/map เสีย → null
  static PlotDetail? of(Map<String, dynamic>? json) =>
      json == null ? null : PlotDetail._(json);

  final Map<String, dynamic> raw;

  String? _s(String k) {
    final v = '${raw[k] ?? ''}'.trim();
    return v.isEmpty ? null : v;
  }

  /// meta object ของแปลง — null เมื่อไม่มี/ชนิดเสียให้ caller
  /// fallback ไป meta ที่ cache ไว้ใน Parcel (เดิม ParcelMeta.of
  /// ทำแบบเดียวกัน — ห้ามคืน empty เดี๋ยว fallback ไม่ทำงาน)
  ParcelMeta? get meta {
    final m = asStringMap(raw['meta']);
    return m == null ? null : ParcelMeta(m);
  }

  /// `area` object จาก splitThaiArea ฝั่ง backend
  AreaInfo? get area {
    final m = asStringMap(raw['area']);
    if (m == null) return null;
    return AreaInfo(
      rai: toIntOrNull(m['rai']),
      ngan: toIntOrNull(m['ngan']),
      wa: toDoubleOrNull(m['wa']),
      raiDecimal: toDoubleOrNull(m['raiDecimal']),
    );
  }

  FarmerInfo? get farmer => FarmerInfo.of(raw['farmer']);

  String? get name => _s('name');
  String? get variety => _s('variety');
  String? get status => _s('status');

  /// url รูปแปลง — schema ยังไม่มี ลองหลาย key เผื่ออนาคต
  String? get photoUrl => _s('photoUrl') ?? _s('imageUrl');

  /// version สำหรับ optimistic lock ของ PATCH — ต้องเป็น int
  /// ถ้า backend ส่งชนิดอื่นถือว่าไม่มี (caller block save)
  int? get version => raw['version'] is int ? raw['version'] as int : null;

  /// แก้ไขแปลงนี้ได้ไหม — backend ส่ง `canEdit`; ไม่มี field (cache เก่า/
  /// draft) ถือว่าแก้ได้เหมือนเดิม
  bool get canEdit => raw['canEdit'] != false;

  DateTime? get createdAt => DateTime.tryParse('${raw['createdAt']}');
}
