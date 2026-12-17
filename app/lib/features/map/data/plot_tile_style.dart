import 'dart:ui' as ui;

import 'package:brr/features/all_areas_map/data/area_tile_source.dart';

/// หน้าตาแปลงบน "แผนที่แปลงทั้งหมด" ของเรา — ใช้สี/ขอบ/ตารางชุดเดียวกับ
/// หน้าพี่เลี้ยง (area_tile_source.dart) ตั้งไว้ที่เดียวแก้ง่าย
///
/// จับคู่ประเภทอ้อยของเรากับกลุ่มสีหน้าพี่เลี้ยง:
/// - 1 เขียว อ้อยปลูกใหม่: มีคำว่า "ปลูก" หรือ "ฝน" (ต้นฝน/ปลายฝน) และ "ปลายฝนรื้อตอ"
/// - 2 เหลือง อ้อยตอ: มีคำว่า "ตอ" (ตอ1, ตอ2, ตอ3, >ตอ3 …)
/// - 3 เทา อื่น ๆ: ไม่มีประเภท / ค่าอื่น
/// (แดง = สถานะพิเศษ ของหน้าพี่ใช้ area_sts 5-8 ซึ่งระบบเรายังไม่มีค่าตรงกัน — ปิดไว้ก่อน)
const plotCaneClassSql =
    "CASE WHEN caneType LIKE '%รื้อตอ%' THEN 1 "
    "WHEN caneType LIKE '%ตอ%' THEN 2 "
    "WHEN caneType LIKE '%ปลูก%' OR caneType LIKE '%ฝน%' THEN 1 "
    'ELSE 3 END';

/// กลุ่มสีของประเภทอ้อย — ต้องให้ผลเหมือน [plotCaneClassSql] ทุกกรณี
int plotCaneClass(String? caneType) {
  final t = caneType?.trim() ?? '';
  if (t.isEmpty) return 3;
  if (t.contains('รื้อตอ')) return 1;
  if (t.contains('ตอ')) return 2;
  if (t.contains('ปลูก') || t.contains('ฝน')) return 1;
  return 3;
}

/// สีพื้นแปลงตามประเภทอ้อย (โปร่ง 50% เท่าหน้าพี่เลี้ยง)
ui.Color plotFillForCane(String? caneType) =>
    areaFillColor(areaFillOfClass(plotCaneClass(caneType)));

/// ขอบแปลงสีขาว (ความหนาตามซูมใช้ [areaStrokeWidth])
const plotStrokeWhite = ui.Color(0xFFFFFFFF);

/// ตัวกรองแผนที่เป็น WHERE ของตาราง plot — ให้ SQLite กรองก่อนอ่าน ring (BLOB)
/// ความหมายเหมือน plotRowMatchesFilters ทุกข้อ (ยกเว้นคำค้นแบบคลาดเคลื่อนได้
/// ซึ่งยังกรองใน Dart)
({String where, List<Object?> args}) plotFilterSql({
  Set<String?> filterYears = const {},
  Set<String> zones = const {},
  Set<String> caneTypes = const {},
  Set<bool> planted = const {},
  Set<String> groups = const {},
}) {
  final parts = <String>[];
  final args = <Object?>[];
  String marks(int n) => List.filled(n, '?').join(',');

  if (filterYears.isNotEmpty) {
    final values = [for (final y in filterYears) (y ?? '').trim()];
    parts.add(
      "TRIM(COALESCE(productionYear, '')) IN (${marks(values.length)})",
    );
    args.addAll(values);
  }
  if (zones.isNotEmpty) {
    parts.add("COALESCE(zone, '') IN (${marks(zones.length)})");
    args.addAll(zones);
  }
  if (caneTypes.isNotEmpty) {
    parts.add("COALESCE(caneType, '') IN (${marks(caneTypes.length)})");
    args.addAll(caneTypes);
  }
  if (planted.length == 1) {
    parts.add(
      planted.first
          ? "TRIM(COALESCE(caneType, '')) != ''"
          : "TRIM(COALESCE(caneType, '')) = ''",
    );
  }
  if (groups.isNotEmpty) {
    parts.add("COALESCE(caneGroup, '') IN (${marks(groups.length)})");
    args.addAll(groups);
  }
  return (where: parts.isEmpty ? '1 = 1' : parts.join(' AND '), args: args);
}
