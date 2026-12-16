import 'package:brr/core/utils/json_safe.dart';

String? _str(Map<String, dynamic> raw, String k) {
  final v = '${raw[k] ?? ''}'.trim();
  return v.isEmpty ? null : v;
}

/// record ยืนยันแปลงที่บันทึกในเครื่อง — wire format อยู่ชั้น model
class ParcelConfirmRecord {
  const ParcelConfirmRecord(this.raw);

  final Map<String, dynamic> raw;

  String? get targetYear => _str(raw, 'targetYear');
  String? get status => _str(raw, 'status');
  String? get note => _str(raw, 'note');

  List<String> get photos => raw['photos'] is List
      ? [for (final p in raw['photos'] as List) '$p']
      : [];
}

/// record สถานะแปลงตัด — จับคู่กับ option ด้วย code ก่อน ค่อยเทียบชื่อ
class CutStatusRecord {
  const CutStatusRecord(this.raw);

  final Map<String, dynamic> raw;

  String? get statusCode => _str(raw, 'statusCode');
  String? get status => _str(raw, 'status');
  String? get cutCaneTons => _str(raw, 'cutCaneTons');
  String? get estimateTons => _str(raw, 'estimateTons');

  DateTime? get startDate => DateTime.tryParse('${raw['startDate']}');
  DateTime? get endDate => DateTime.tryParse('${raw['endDate']}');
}

/// record โครงการแปลง — items = ชื่อเกณฑ์ที่เลือก, choices = ตัวเลือกย่อย
class PlotProjectRecord {
  const PlotProjectRecord(this.raw);

  final Map<String, dynamic> raw;

  /// ชื่อเกณฑ์ที่เคยเลือกไว้
  List<String> get items =>
      raw['items'] is List ? [for (final s in raw['items'] as List) '$s'] : [];

  /// {ชื่อเกณฑ์: ชนิดที่เลือก}
  Map<String, String> get choices => {
    if (raw['choices'] is Map)
      for (final e in (raw['choices'] as Map).entries) '${e.key}': '${e.value}',
  };
}

/// record จุดเสี่ยงภัย
class RiskPointRecord {
  const RiskPointRecord(this.raw);

  final Map<String, dynamic> raw;

  String? get type => _str(raw, 'type');
  String? get name => _str(raw, 'name');
  String? get note => _str(raw, 'note');

  int? get severity => toIntOrNull(raw['severity']);
}

/// record แก้ไขที่ส่งไม่สำเร็จ — key ใช้เทียบรายการคือ
/// `plotId|queuedAt` (อยู่ใน getter `key` ให้ callsite เดียว)
class FailedEditRecord {
  const FailedEditRecord(this.raw);

  final Map<String, dynamic> raw;

  String get key => '${raw['plotId']}|${raw['queuedAt']}';

  String? get plotId => _str(raw, 'plotId');
  String? get plotName => _str(raw, 'plotName');
  String? get plotNo => _str(raw, 'plotNo');
  String? get detail => _str(raw, 'detail');
  String? get queuedAt => _str(raw, 'queuedAt');
  String? get failedAt => _str(raw, 'failedAt');

  /// kind ของคิวที่จะ retry ('patch'/'activityDelete'/...) —
  /// default 'patch' อยู่ที่ caller
  String? get kind => _str(raw, 'kind');

  /// http status ที่ทำให้คิวค้าง — ใช้เลือกข้อความเหตุผลใน view
  int? get status => toIntOrNull(raw['status']);

  /// body ที่ตั้งใจ PATCH — view แสดงชื่อ field ที่แก้
  Map<String, dynamic>? get body => asStringMap(raw['body']);
}
