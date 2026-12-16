import 'package:brr/features/all_areas_map/models/area_map_model.dart';
import 'package:brr/features/all_areas_map/models/geo_point.dart';

enum AreaFill { planted, ratoon, special, other }

/// สีแปลงตามประเภทอ้อยและสถานะ — หน้าจอเป็นคนแปลงเป็นสีจริง
AreaFill areaFill(AreaMapModel area) => areaFillOf(
  areaSts: area.areaSts,
  mainPlantCategoryId: area.mainPlantCategoryId,
);

/// ตัวเดียวกับ [areaFill] แต่รับค่าดิบ — ใช้กับแถวจาก SQLite ตอนวาดช่องแผนที่
AreaFill areaFillOf({required String areaSts, int? mainPlantCategoryId}) {
  final status = int.tryParse(areaSts);
  if (status == 5 || status == 6 || status == 7 || status == 8) {
    return AreaFill.special;
  }
  if (mainPlantCategoryId == 1) return AreaFill.planted;
  if (mainPlantCategoryId == 2) return AreaFill.ratoon;
  return AreaFill.other;
}

({double south, double west, double north, double east})? boundsOf(
  Iterable<GeoPoint> points,
) {
  var any = false;
  var south = 90.0;
  var north = -90.0;
  var west = 180.0;
  var east = -180.0;
  for (final point in points) {
    any = true;
    if (point.lat < south) south = point.lat;
    if (point.lat > north) north = point.lat;
    if (point.lng < west) west = point.lng;
    if (point.lng > east) east = point.lng;
  }
  if (!any) return null;
  return (south: south, west: west, north: north, east: east);
}
