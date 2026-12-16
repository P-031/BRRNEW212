import 'package:latlong2/latlong.dart';

/// แปลง `outline`/`points` จาก backend เป็นรายการพิกัด — รับได้หลาย
/// shape เพราะ endpoint ต่างกันส่งคนละรูปแบบ:
/// - `/plots/map` + `/plots/:id` → `[{latitude, longitude}, ...]`
/// - `/plots` (list) → GeoJSON `{type:'Polygon', coordinates:[[[lng,lat]...]]}`
///   (MultiPolygon ใช้ชิ้นแรก) — ไม่รองรับทั้งสองจะทำแปลงหลุดเงียบๆ
/// - `/plots/changes?pack=1` (สำเนาใน SQLite) → encoded polyline 1e6
/// - พิกัดเสีย/field ผิดชนิด → ข้ามตัวนั้น ไม่ล้มทั้งแปลง
List<LatLng> outlineLatLngs(Object? raw) {
  if (raw is String) return decodePolyline(raw);
  final points = <LatLng>[];

  // `is num` ผ่าน NaN/Infinity — พิกัดเสียต้องตัดทิ้งเหมือนชนิดผิด
  // (computeArea แตกเป็น NaN ต่อ → .round() throw จอแดงทั้งหน้า)
  bool finiteNum(Object? v) => v is num && v.toDouble().isFinite;

  void addMap(Object? c) {
    if (c is Map && finiteNum(c['latitude']) && finiteNum(c['longitude'])) {
      points.add(
        LatLng(
          (c['latitude'] as num).toDouble(),
          (c['longitude'] as num).toDouble(),
        ),
      );
    }
  }

  void addPair(Object? c) {
    // GeoJSON เรียง [longitude, latitude]
    if (c is List && c.length >= 2 && finiteNum(c[0]) && finiteNum(c[1])) {
      points.add(LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()));
    }
  }

  if (raw is List) {
    for (final c in raw) {
      addMap(c);
      addPair(c);
    }
    return points;
  }

  if (raw is Map) {
    // Feature wrapper → แกะ geometry ออกมาจัดการต่อ
    if (raw['type'] == 'Feature' && raw['geometry'] is Map) {
      return outlineLatLngs(raw['geometry']);
    }
    final coords = raw['coordinates'];
    if (raw['type'] == 'Polygon' && coords is List) {
      // coordinates[0] = วงนอก (holes ไม่เอา — thumbnail/polygon เดียวพอ)
      if (coords.isNotEmpty && coords.first is List) {
        for (final c in coords.first as List) {
          addPair(c);
        }
      }
    } else if (raw['type'] == 'MultiPolygon' && coords is List) {
      final firstPoly = coords.isNotEmpty ? coords.first : null;
      if (firstPoly is List &&
          firstPoly.isNotEmpty &&
          firstPoly.first is List) {
        for (final c in firstPoly.first as List) {
          addPair(c);
        }
      }
    }
  }
  return points;
}

/// Google encoded polyline ความละเอียด 1e6 — หารด้วย 1e6 ได้ double
/// ตัวเดียวกับที่ parse จากทศนิยม 6 ตำแหน่ง ขอบแปลงไม่เพี้ยน
/// ข้อความเสีย/ตัดกลางคัน → คืนเท่าที่ถอดได้ครบคู่
List<LatLng> decodePolyline(String encoded) {
  final points = <LatLng>[];
  var index = 0;
  var lat = 0;
  var lng = 0;
  int? next() {
    var shift = 0;
    var result = 0;
    while (index < encoded.length) {
      final b = encoded.codeUnitAt(index++) - 63;
      if (b < 0 || b > 63) return null;
      result |= (b & 0x1f) << shift;
      shift += 5;
      if (b < 0x20) {
        return (result & 1) != 0 ? ~(result >> 1) : result >> 1;
      }
    }
    return null;
  }

  while (index < encoded.length) {
    final dLat = next();
    final dLng = next();
    if (dLat == null || dLng == null) break;
    lat += dLat;
    lng += dLng;
    points.add(LatLng(lat / 1e6, lng / 1e6));
  }
  return points;
}
