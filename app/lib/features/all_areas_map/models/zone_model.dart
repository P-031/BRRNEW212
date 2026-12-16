import 'package:brr/features/all_areas_map/models/geo_point.dart';

class ZoneModel {
  const ZoneModel({required this.id, required this.name, required this.center});

  final String id;
  final String name;
  final GeoPoint? center;

  factory ZoneModel.fromJson(Map<String, dynamic> json) {
    final lat = _num(json['lat']);
    final lng = _num(json['lng']);
    return ZoneModel(
      id: '${json['id'] ?? ''}',
      name: '${json['name'] ?? ''}',
      center: lat == null || lng == null ? null : GeoPoint(lat, lng),
    );
  }
}

double? _num(Object? value) {
  if (value == null) return null;
  if (value is num) return value.toDouble();
  return double.tryParse('$value');
}
