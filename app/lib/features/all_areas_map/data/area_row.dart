import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:latlong2/latlong.dart';

import 'package:brr/features/all_areas_map/models/area_map_model.dart';
import 'package:brr/features/all_areas_map/models/geo_point.dart';
import 'package:brr/features/all_areas_map/utils/polygon_helper.dart';
import 'package:brr/features/map/data/plot_ring_codec.dart';

/// ตัวกรองแผนที่แปลงทั้งหมด — แปลงเป็น WHERE ของตาราง area ในเครื่อง
/// (เดิมส่งไปกรองที่ API ทุกครั้ง ตอนนี้กรองจาก SQLite ทันที)
class AreaFilter {
  const AreaFilter({
    required this.year,
    this.zoneId,
    this.approveSts,
    this.mainPlantCategory,
    this.search = '',
  });

  final String year;
  final String? zoneId;
  final String? approveSts;
  final String? mainPlantCategory;
  final String search;

  String get key => [
    year,
    zoneId ?? '',
    approveSts ?? '',
    mainPlantCategory ?? '',
    search.trim().toLowerCase(),
  ].join('|');

  ({String where, List<Object?> args}) toSql() {
    final parts = <String>['year = ?'];
    final args = <Object?>[year];
    final zone = zoneId;
    if (zone != null && zone.isNotEmpty) {
      parts.add('zone_id = ?');
      args.add(zone);
    }
    final approve = approveSts;
    if (approve != null && approve.isNotEmpty) {
      parts.add('approve_sts = ?');
      args.add(approve);
    }
    final plant = mainPlantCategory;
    if (plant != null && plant.isNotEmpty) {
      final id = int.tryParse(plant);
      if (id != null) {
        parts.add('main_plant_id = ?');
        args.add(id);
      } else {
        parts.add('CAST(main_plant_id AS TEXT) = ?');
        args.add(plant);
      }
    }
    final q = search.trim().toLowerCase();
    if (q.isNotEmpty) {
      parts.add("search_text LIKE ? ESCAPE '\\'");
      args.add('%${escapeLike(q)}%');
    }
    return (where: parts.join(' AND '), args: args);
  }
}

String escapeLike(String value) => value
    .replaceAll('\\', '\\\\')
    .replaceAll('%', '\\%')
    .replaceAll('_', '\\_');

String areaSearchText(AreaMapModel area) => [
  area.landNo,
  area.farmerName,
  area.farmerCode,
  area.name,
].where((s) => s.isNotEmpty).join(' ').toLowerCase();

/// แปลงหนึ่งรายการจาก API เป็นแถวตาราง area
/// พิกัดเก็บแบบไบนารีชุดเดียวกับ plot_db (encodeRing) + กรอบสี่เหลี่ยมไว้ค้นด้วย index
Map<String, Object?>? areaRowFromJson(
  Map<String, dynamic> json, {
  required String year,
  required int gen,
  String? zoneId,
}) {
  final area = AreaMapModel.fromJson(json);
  if (area.id.isEmpty) return null;
  final zone = json['zone'];
  String? zid;
  if (zone is Map && zone['id'] != null && '${zone['id']}'.isNotEmpty) {
    zid = '${zone['id']}';
  } else if (json['zone_id'] != null && '${json['zone_id']}'.isNotEmpty) {
    zid = '${json['zone_id']}';
  } else {
    zid = zoneId;
  }
  final center = area.center;
  final box =
      boundsOf(area.points) ??
      (center == null
          ? null
          : (
              south: center.lat,
              west: center.lng,
              north: center.lat,
              east: center.lng,
            ));
  return {
    'id': area.id,
    'year': year,
    'zone_id': zid,
    'land_no': area.landNo,
    'name': area.name,
    'farmer_name': area.farmerName,
    'farmer_code': area.farmerCode,
    'zone_name': area.zoneName,
    'approve_sts': area.approveSts,
    'approve_name': area.approveName,
    'area_sts': area.areaSts,
    'main_plant_id': area.mainPlantCategoryId,
    'main_plant_name': area.mainPlantCategoryName,
    'plant_name': area.plantCategoryName,
    'area_amt': area.areaAmt,
    'yield_amt': area.yieldAmt,
    'center_lat': center?.lat,
    'center_lng': center?.lng,
    'min_lat': box?.south,
    'max_lat': box?.north,
    'min_lng': box?.west,
    'max_lng': box?.east,
    'ring': area.points.length >= 3
        ? encodeRing([for (final p in area.points) LatLng(p.lat, p.lng)])
        : null,
    'search_text': areaSearchText(area),
    'sync_gen': gen,
  };
}

/// แถวจาก SQLite กลับเป็นโมเดลที่แผ่นรายละเอียดแปลงใช้อยู่เดิม
AreaMapModel areaFromRow(Map<String, Object?> row) {
  String str(String key) => row[key] == null ? '' : '${row[key]}';
  double? dbl(String key) => (row[key] as num?)?.toDouble();
  final lat = dbl('center_lat');
  final lng = dbl('center_lng');
  return AreaMapModel(
    id: str('id'),
    landNo: str('land_no'),
    name: str('name'),
    areaAmt: dbl('area_amt'),
    yieldAmt: dbl('yield_amt'),
    approveSts: str('approve_sts'),
    approveName: str('approve_name'),
    areaSts: str('area_sts'),
    points: [
      for (final p in decodeRing(row['ring']))
        GeoPoint(p.latitude, p.longitude),
    ],
    center: lat == null || lng == null ? null : GeoPoint(lat, lng),
    farmerName: str('farmer_name'),
    farmerCode: str('farmer_code'),
    zoneName: str('zone_name'),
    mainPlantCategoryId: (row['main_plant_id'] as num?)?.toInt(),
    mainPlantCategoryName: str('main_plant_name'),
    plantCategoryName: str('plant_name'),
    imageUrls: const [],
  );
}

/// งานแปลงหนึ่งหน้า — ส่งเข้า isolate ด้วย compute() ไม่ให้ jsonDecode บล็อกจอ
class AreaPageJob {
  const AreaPageJob({
    required this.bytes,
    required this.year,
    required this.gen,
    required this.page,
    this.zoneId,
  });

  final Uint8List bytes;
  final String year;
  final int gen;
  final int page;
  final String? zoneId;
}

class AreaPageRows {
  const AreaPageRows({
    required this.rows,
    required this.page,
    required this.lastPage,
    required this.total,
    this.fetchMs = 0,
    this.parseMs = 0,
  });

  final List<Map<String, Object?>> rows;
  final int page;
  final int lastPage;
  final int total;

  /// เวลาโหลด/แปลงหน้านี้ — ไว้ดู log ตอน debug ว่าช้าตรงไหน
  final int fetchMs;
  final int parseMs;

  AreaPageRows withTiming({required int fetchMs, required int parseMs}) =>
      AreaPageRows(
        rows: rows,
        page: page,
        lastPage: lastPage,
        total: total,
        fetchMs: fetchMs,
        parseMs: parseMs,
      );
}

AreaPageRows parseAreaPage(AreaPageJob job) {
  final Object? body;
  try {
    body = jsonDecode(utf8.decode(job.bytes));
  } catch (_) {
    throw const FormatException('อ่านข้อมูลจากเซิร์ฟเวอร์ไม่ได้');
  }
  if (body is! Map) throw const FormatException('รายการแปลงไม่ถูกต้อง');
  final rows = <Map<String, Object?>>[];
  final raw = body['data'];
  if (raw is List) {
    for (final item in raw) {
      if (item is! Map) continue;
      final row = areaRowFromJson(
        Map<String, dynamic>.from(item),
        year: job.year,
        gen: job.gen,
        zoneId: job.zoneId,
      );
      if (row != null) rows.add(row);
    }
  }
  final meta = body['meta'] is Map ? body['meta'] as Map : const {};
  return AreaPageRows(
    rows: rows,
    page: _int(meta['current_page']) ?? job.page,
    lastPage: _int(meta['last_page']) ?? job.page,
    total: _int(meta['total']) ?? rows.length,
  );
}

/// ระยะจิ้มเป็นองศา — [pixels] พิกเซลจอที่ระดับซูม [zoom]
double tapToleranceDegrees(double zoom, {double pixels = 12}) =>
    pixels * 360.0 / (256.0 * math.pow(2, zoom.clamp(0, 22)));

/// เลือกแปลงจากแถวที่กรอบอยู่ใกล้จุดจิ้ม:
/// 1) แปลงที่ครอบจุดจริง (point-in-polygon) — ทับกันเลือกแปลงเล็กสุด
/// 2) ไม่โดนแปลงไหนเลย (ซูมไกล แปลงเล็กไม่กี่พิกเซล) — เอากรอบที่ใกล้สุดภายใน [tolerance]
String? pickAreaAt(
  List<Map<String, Object?>> rows,
  double lat,
  double lng, {
  double tolerance = 0,
}) {
  String? best;
  var bestArea = double.infinity;
  for (final row in rows) {
    final points = decodeRing(row['ring']);
    if (!ringContains(points, lat, lng)) continue;
    final area = ringAreaHint(points);
    if (area < bestArea) {
      bestArea = area;
      best = '${row['id']}';
    }
  }
  if (best != null || tolerance <= 0) return best;
  var bestGap = double.infinity;
  for (final row in rows) {
    final w = (row['min_lng'] as num?)?.toDouble();
    final s = (row['min_lat'] as num?)?.toDouble();
    final e = (row['max_lng'] as num?)?.toDouble();
    final n = (row['max_lat'] as num?)?.toDouble();
    if (w == null || s == null || e == null || n == null) continue;
    final dx = lng < w ? w - lng : (lng > e ? lng - e : 0.0);
    final dy = lat < s ? s - lat : (lat > n ? lat - n : 0.0);
    final gap = math.max(dx, dy);
    if (gap <= tolerance && gap < bestGap) {
      bestGap = gap;
      best = '${row['id']}';
    }
  }
  return best;
}

int? _int(Object? value) {
  if (value is num) return value.toInt();
  return int.tryParse('${value ?? ''}');
}
