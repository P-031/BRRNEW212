import 'package:brr/features/all_areas_map/models/geo_point.dart';
import 'package:brr/features/all_areas_map/utils/polygon_helper.dart';
import 'package:brr/features/map/data/plot_ring_codec.dart';
import 'package:brr/features/map/models/parcel.dart';

/// แปลงที่เพิ่งสร้างในแอป (คำตอบของ POST /plots) -> แถวตาราง area
Map<String, Object?>? localPlotRow(Parcel p, {required String yearId}) {
  if (p.id.isEmpty || p.points.length < 3) return null;
  final box = boundsOf([
    for (final pt in p.points) GeoPoint(pt.latitude, pt.longitude),
  ]);
  if (box == null) return null;
  final sqm = p.areaSquareMeters;
  return {
    'id': p.id,
    'year': yearId,
    'name': p.name,
    'farmer_name': p.owner ?? '',
    'zone_name': p.meta?.zone ?? '',
    'area_amt': sqm / 1600, // ตร.ม. -> ไร่ (หน้าแอปแสดง area_amt เป็น "ไร่")
    'center_lat': (box.south + box.north) / 2,
    'center_lng': (box.west + box.east) / 2,
    'min_lat': box.south,
    'max_lat': box.north,
    'min_lng': box.west,
    'max_lng': box.east,
    'ring': encodeRing(p.points),
    'search_text': [
      p.name,
      p.owner ?? '',
    ].where((s) => s.isNotEmpty).join(' ').toLowerCase(),
    'sync_gen': 0,
    'local_only': 1,
  };
}
