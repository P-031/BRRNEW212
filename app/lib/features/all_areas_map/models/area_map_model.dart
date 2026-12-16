import 'dart:convert';

import 'package:brr/features/all_areas_map/models/geo_point.dart';

/// แปลงพิกัดจาก API ให้ปลอดภัย — รับทั้ง lat/lng และ latitude/longitude
/// ทั้งตัวเลขและข้อความ และทั้ง list หรือ JSON ที่เป็นข้อความ
List<GeoPoint> parseAreaCoordinates(dynamic rawCoords) {
  if (rawCoords == null) return const [];

  List<dynamic> list = [];
  if (rawCoords is String) {
    if (rawCoords.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(rawCoords);
      if (decoded is List) list = decoded;
    } catch (_) {
      return const [];
    }
  } else if (rawCoords is List) {
    list = rawCoords;
  }

  final points = <GeoPoint>[];
  for (final item in list) {
    if (item is! Map) continue;
    final rawLat = item['lat'] ?? item['latitude'];
    final rawLng = item['lng'] ?? item['longitude'];
    final lat = rawLat is num ? rawLat.toDouble() : double.tryParse('$rawLat');
    final lng = rawLng is num ? rawLng.toDouble() : double.tryParse('$rawLng');
    if (lat != null &&
        lng != null &&
        lat >= -90 &&
        lat <= 90 &&
        lng >= -180 &&
        lng <= 180 &&
        (lat != 0 || lng != 0)) {
      points.add(GeoPoint(lat, lng));
    }
  }
  return points.length >= 3 ? points : const [];
}

class AreaMapModel {
  AreaMapModel({
    required this.id,
    required this.landNo,
    required this.name,
    required this.areaAmt,
    required this.yieldAmt,
    required this.approveSts,
    required this.approveName,
    required this.areaSts,
    required this.points,
    required this.center,
    required this.farmerName,
    required this.farmerCode,
    required this.zoneName,
    required this.mainPlantCategoryId,
    required this.mainPlantCategoryName,
    required this.plantCategoryName,
    required this.imageUrls,
  });

  final String id;
  final String landNo;
  final String name;
  final double? areaAmt;
  final double? yieldAmt;
  final String approveSts;
  final String approveName;
  final String areaSts;
  final List<GeoPoint> points;
  final GeoPoint? center;
  final String farmerName;
  final String farmerCode;
  final String zoneName;
  final int? mainPlantCategoryId;
  final String mainPlantCategoryName;
  final String plantCategoryName;
  final List<String> imageUrls;

  factory AreaMapModel.fromJson(Map<String, dynamic> json) {
    final farmer = json['farmer'] is Map
        ? Map<String, dynamic>.from(json['farmer'] as Map)
        : const <String, dynamic>{};
    final zone = json['zone'] is Map
        ? Map<String, dynamic>.from(json['zone'] as Map)
        : const <String, dynamic>{};
    final main = json['mainPlantCategory'] is Map
        ? Map<String, dynamic>.from(json['mainPlantCategory'] as Map)
        : const <String, dynamic>{};
    final plant = json['plantCategory'] is Map
        ? Map<String, dynamic>.from(json['plantCategory'] as Map)
        : const <String, dynamic>{};
    final status = json['status'] is Map
        ? Map<String, dynamic>.from(json['status'] as Map)
        : const <String, dynamic>{};
    final point = json['point'];
    GeoPoint? center;
    if (point is Map) {
      final lat = _num(point['lat'] ?? point['latitude']);
      final lng = _num(point['lng'] ?? point['longitude']);
      if (lat != null && lng != null) center = GeoPoint(lat, lng);
    }
    final images = <String>[];
    final rawImages = json['images'];
    if (rawImages is List) {
      for (final image in rawImages) {
        if (image is Map && image['imageUrl'] != null) {
          final url = '${image['imageUrl']}'.trim();
          if (url.isNotEmpty) images.add(url);
        }
      }
    }
    return AreaMapModel(
      id: '${json['id'] ?? ''}',
      landNo: '${json['land_no'] ?? ''}',
      name: '${json['name'] ?? ''}',
      areaAmt: _num(json['area_amt']),
      yieldAmt: _num(json['yield_amt']),
      approveSts: '${json['approveSts'] ?? ''}',
      approveName: '${status['name'] ?? ''}'.trim(),
      areaSts: '${json['areaSts'] ?? ''}',
      points: parseAreaCoordinates(json['coordinates']),
      center: center,
      farmerName: '${farmer['fullname'] ?? ''}'.trim(),
      farmerCode: '${farmer['code'] ?? ''}',
      zoneName: '${zone['name'] ?? ''}',
      mainPlantCategoryId: main['id'] is num
          ? (main['id'] as num).toInt()
          : int.tryParse('${main['id'] ?? ''}'),
      mainPlantCategoryName: '${main['name'] ?? ''}',
      plantCategoryName: '${plant['name'] ?? ''}',
      imageUrls: images,
    );
  }
}

class AreaDetailModel {
  AreaDetailModel({
    required this.area,
    required this.rows,
    required this.imageUrls,
  });

  final AreaMapModel area;
  final List<(String, String)> rows;
  final List<String> imageUrls;

  factory AreaDetailModel.fromJson(Map<String, dynamic> json) {
    final area = AreaMapModel.fromJson(json);
    final farmer = json['farmer'] is Map
        ? Map<String, dynamic>.from(json['farmer'] as Map)
        : const <String, dynamic>{};
    final supervisor = json['supervisor'] is Map
        ? Map<String, dynamic>.from(json['supervisor'] as Map)
        : const <String, dynamic>{};
    String named(Object? value) {
      if (value is Map) {
        return '${value['name'] ?? value['fullname'] ?? ''}'.trim();
      }
      return value == null ? '' : '$value'.trim();
    }

    final rows = <(String, String)>[
      ('รหัสแปลง', area.landNo),
      ('ชื่อแปลง', area.name),
      ('ชาวไร่', area.farmerName),
      ('รหัสชาวไร่', area.farmerCode),
      ('เบอร์ชาวไร่', '${farmer['phone'] ?? ''}'.trim()),
      (
        'นักส่งเสริม',
        '${supervisor['fullname'] ?? supervisor['supervisor_full_name'] ?? ''}'
            .trim(),
      ),
      ('พื้นที่ (ไร่)', area.areaAmt?.toString() ?? ''),
      ('ประมาณการ (ตัน)', area.yieldAmt?.toString() ?? ''),
      ('โซน', area.zoneName),
      ('ประเภทอ้อย', area.mainPlantCategoryName),
      ('ชนิดการปลูก', area.plantCategoryName),
      ('พันธุ์', named(json['plantSpecies'])),
      ('จังหวัด', named(json['province'])),
      ('อำเภอ', named(json['district'])),
      ('ตำบล', named(json['subdistrict'])),
      ('หมู่บ้าน', named(json['village'])),
      ('ที่อยู่', '${json['address'] ?? ''}'.trim()),
      ('รูท', '${json['root'] ?? ''}'.trim()),
      ('ลำดับ', '${json['sequence'] ?? ''}'.trim()),
      ('วันปลูก', '${json['plant_date'] ?? ''}'.trim()),
      (
        'สถานะอนุมัติ',
        named(json['status']).isEmpty ? area.approveSts : named(json['status']),
      ),
    ];
    final groups = json['groups'];
    if (groups is List && groups.isNotEmpty) {
      rows.add((
        'กลุ่ม',
        groups.map(named).where((s) => s.isNotEmpty).join(', '),
      ));
    }
    return AreaDetailModel(
      area: area,
      rows: [
        for (final row in rows)
          if (row.$2.isNotEmpty && row.$2 != '-' && row.$2 != 'null') row,
      ],
      imageUrls: area.imageUrls,
    );
  }
}

class AreaPage {
  const AreaPage({
    required this.items,
    required this.page,
    required this.lastPage,
    required this.total,
  });

  final List<AreaMapModel> items;
  final int page;
  final int lastPage;
  final int total;
}

double? _num(Object? value) {
  if (value is num) return value.toDouble();
  return double.tryParse('$value');
}
