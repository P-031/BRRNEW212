import 'dart:typed_data';

import 'package:latlong2/latlong.dart';

/// พิกัดขอบแปลงเก็บเป็นจำนวนเต็มหน่วย 1e-6 องศา
/// ตรงกับทศนิยม 6 ตำแหน่งของ GeoJSON และ encoded polyline ของเซิร์ฟเวอร์
Uint8List encodeRing(List<LatLng> points) {
  final data = ByteData(4 + points.length * 8);
  data.setUint32(0, points.length, Endian.little);
  for (var i = 0; i < points.length; i++) {
    final lat = (points[i].latitude * 1e6).round();
    final lng = (points[i].longitude * 1e6).round();
    data.setInt32(4 + i * 8, lat, Endian.little);
    data.setInt32(8 + i * 8, lng, Endian.little);
  }
  return data.buffer.asUint8List();
}

Uint8List ringBytes(Object? raw) {
  if (raw is Uint8List) return raw;
  if (raw is List<int>) return Uint8List.fromList(raw);
  return Uint8List(0);
}

List<LatLng> decodeRing(Object? raw) {
  final bytes = ringBytes(raw);
  if (bytes.length < 4) return const [];
  final data = ByteData.sublistView(bytes);
  final count = data.getUint32(0, Endian.little);
  if (count <= 0 || bytes.length < 4 + count * 8) return const [];
  return [
    for (var i = 0; i < count; i++)
      LatLng(
        data.getInt32(4 + i * 8, Endian.little) / 1e6,
        data.getInt32(8 + i * 8, Endian.little) / 1e6,
      ),
  ];
}

/// จุดอยู่ในวง — ray casting ชุดเดียวกับ Parcel.containsPoint
bool ringContains(List<LatLng> points, double lat, double lng) {
  if (points.length < 3) return false;
  var inside = false;
  var j = points.length - 1;
  for (var i = 0; i < points.length; j = i++) {
    final a = points[i];
    final b = points[j];
    if ((a.latitude > lat) != (b.latitude > lat) &&
        lng <
            (b.longitude - a.longitude) *
                    (lat - a.latitude) /
                    (b.latitude - a.latitude) +
                a.longitude) {
      inside = !inside;
    }
  }
  return inside;
}

/// พื้นที่สัมพัทธ์สำหรับเลือกแปลงที่เล็กกว่าเมื่อจุดตกทับกันหลายแปลง
double ringAreaHint(List<LatLng> points) {
  if (points.length < 3) return double.infinity;
  var sum = 0.0;
  var j = points.length - 1;
  for (var i = 0; i < points.length; j = i++) {
    sum +=
        (points[j].longitude + points[i].longitude) *
        (points[j].latitude - points[i].latitude);
  }
  return sum.abs();
}
