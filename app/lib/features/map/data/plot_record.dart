import 'dart:convert';

import 'package:latlong2/latlong.dart';

import 'package:brr/features/map/data/plot_ring_codec.dart';
import 'package:brr/features/map/models/geo_outline.dart';
import 'package:brr/features/map/models/parcel.dart';
import 'package:brr/features/map/models/parcel_meta.dart';

const plotColumns = <String>[
  'id',
  'minLng',
  'minLat',
  'maxLng',
  'maxLat',
  'updatedAt',
  'name',
  'variety',
  'season',
  'productionYear',
  'status',
  'version',
  'surveyedAt',
  'createdAt',
  'photoUrl',
  'farmerId',
  'farmerUsername',
  'farmerName',
  'farmerPhone',
  'farmerEmail',
  'centerLat',
  'centerLng',
  'pendingApproval',
  'canEdit',
  'zone',
  'caneType',
  'caneGroup',
  'caneVariety',
  'officerName',
  'project',
  'province',
  'district',
  'subdistrict',
  'village',
  'rootNo',
  'sequenceNo',
  'prevPlotNo',
  'ownership',
  'terrain',
  'hasLoss',
  'lossRai',
  'targetYield',
  'note',
  'groupKind',
  'cutStatus',
  'plantedAt',
  'maintainGroup',
  'harvestGroup',
  'grade',
  'searchText',
  'ring',
  'extra',
];

String createPlotTableSql(String table) =>
    '''
    CREATE TABLE IF NOT EXISTS $table(
      id TEXT PRIMARY KEY,
      minLng REAL, minLat REAL, maxLng REAL, maxLat REAL,
      updatedAt TEXT,
      name TEXT,
      variety TEXT,
      season TEXT,
      productionYear TEXT,
      status TEXT,
      version INTEGER,
      surveyedAt TEXT,
      createdAt TEXT,
      photoUrl TEXT,
      farmerId TEXT,
      farmerUsername TEXT,
      farmerName TEXT,
      farmerPhone TEXT,
      farmerEmail TEXT,
      centerLat REAL,
      centerLng REAL,
      pendingApproval INTEGER,
      canEdit INTEGER,
      zone TEXT,
      caneType TEXT,
      caneGroup TEXT,
      caneVariety TEXT,
      officerName TEXT,
      project TEXT,
      province TEXT,
      district TEXT,
      subdistrict TEXT,
      village TEXT,
      rootNo TEXT,
      sequenceNo TEXT,
      prevPlotNo TEXT,
      ownership TEXT,
      terrain TEXT,
      hasLoss TEXT,
      lossRai TEXT,
      targetYield TEXT,
      note TEXT,
      groupKind TEXT,
      cutStatus TEXT,
      plantedAt TEXT,
      maintainGroup TEXT,
      harvestGroup TEXT,
      grade TEXT,
      searchText TEXT,
      ring BLOB NOT NULL,
      extra TEXT
    )
    ''';

String? _text(Object? value) {
  if (value == null) return null;
  final text = '$value'.trim();
  return text.isEmpty ? null : text;
}

double? _num(Object? value) {
  if (value is num) {
    final n = value.toDouble();
    return n.isFinite ? n : null;
  }
  if (value is String) return double.tryParse(value);
  return null;
}

int? _int(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

Map<String, dynamic> _map(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return <String, dynamic>{};
}

(double, double, double, double)? boxOfPoints(List<LatLng> points) {
  if (points.isEmpty) return null;
  var minLng = points.first.longitude;
  var maxLng = minLng;
  var minLat = points.first.latitude;
  var maxLat = minLat;
  for (final p in points) {
    if (p.longitude < minLng) minLng = p.longitude;
    if (p.longitude > maxLng) maxLng = p.longitude;
    if (p.latitude < minLat) minLat = p.latitude;
    if (p.latitude > maxLat) maxLat = p.latitude;
  }
  return (minLng, minLat, maxLng, maxLat);
}

String plotSearchText(Map<String, Object?> row) {
  return [
    row['name'],
    row['farmerName'],
    row['farmerUsername'],
    row['farmerId'],
    row['rootNo'],
    row['sequenceNo'],
  ].where((v) => v != null && '$v'.trim().isNotEmpty).join(' ');
}

/// แตก JSON แปลงหนึ่งใบครั้งเดียว แล้วเก็บพิกัดเป็นไบนารีกับข้อมูลเป็นคอลัมน์
Map<String, Object?> compactPlotRow(
  Map<String, dynamic> json, {
  String? id,
  String? updatedAt,
  (double, double, double, double)? box,
}) {
  final points = outlineLatLngs(json['outline'] ?? json['points']);
  final farmer = _map(json['farmer']);
  final meta = _map(json['meta']);
  final center = _map(json['center']);
  final year =
      _text(meta['productionYear']) ??
      _text(json['productionYear']) ??
      _text(json['season']);
  final computed = box ?? boxOfPoints(points);
  final centerLat = _num(center['latitude']);
  final centerLng = _num(center['longitude']);
  final fallbackBox =
      computed ??
      (centerLat != null && centerLng != null
          ? (centerLng, centerLat, centerLng, centerLat)
          : null);

  final knownMeta = {
    'productionYear',
    'officerName',
    'project',
    'caneGroup',
    'zone',
    'province',
    'district',
    'subdistrict',
    'village',
    'rootNo',
    'sequenceNo',
    'prevPlotNo',
    'caneType',
    'caneVariety',
    'ownership',
    'terrain',
    'hasLoss',
    'lossRai',
    'targetYield',
    'note',
    'groupKind',
    'cutStatus',
    'plantedAt',
    'maintainGroup',
    'harvestGroup',
    'grade',
    'plotGrade',
  };
  final extraMeta = <String, dynamic>{
    for (final e in meta.entries)
      if (!knownMeta.contains(e.key) && e.value != null) e.key: e.value,
  };

  final row = <String, Object?>{
    'id': id ?? '${json['id'] ?? ''}',
    'minLng': fallbackBox?.$1,
    'minLat': fallbackBox?.$2,
    'maxLng': fallbackBox?.$3,
    'maxLat': fallbackBox?.$4,
    'updatedAt': updatedAt ?? _text(json['updatedAt']),
    'name': _text(json['name']) ?? '',
    'variety': _text(json['variety']),
    'season': _text(json['season']) ?? year,
    'productionYear': year,
    'status': _text(json['status']),
    'version': _int(json['version']),
    'surveyedAt': _text(json['surveyedAt']),
    'createdAt': _text(json['createdAt']),
    'photoUrl': _text(json['photoUrl']) ?? _text(meta['photoUrl']),
    'farmerId': _text(farmer['id']),
    'farmerUsername': _text(farmer['username']),
    'farmerName': _text(farmer['displayName']),
    'farmerPhone': _text(farmer['phone']),
    'farmerEmail': _text(farmer['email']),
    'centerLat': centerLat,
    'centerLng': centerLng,
    'pendingApproval': json['pendingApproval'] == true ? 1 : 0,
    'canEdit': json['canEdit'] == false
        ? 0
        : json['canEdit'] == true
        ? 1
        : null,
    'zone': _text(meta['zone']),
    'caneType': _text(meta['caneType']),
    'caneGroup': _text(meta['caneGroup']),
    'caneVariety': _text(meta['caneVariety']),
    'officerName': _text(meta['officerName']),
    'project': _text(meta['project']),
    'province': _text(meta['province']),
    'district': _text(meta['district']),
    'subdistrict': _text(meta['subdistrict']),
    'village': _text(meta['village']),
    'rootNo': _text(meta['rootNo']),
    'sequenceNo': _text(meta['sequenceNo']),
    'prevPlotNo': _text(meta['prevPlotNo']),
    'ownership': _text(meta['ownership']),
    'terrain': _text(meta['terrain']),
    'hasLoss': _text(meta['hasLoss']),
    'lossRai': meta['lossRai'] == null ? null : '${meta['lossRai']}',
    'targetYield': meta['targetYield'] == null
        ? null
        : '${meta['targetYield']}',
    'note': _text(meta['note']),
    'groupKind': _text(meta['groupKind']),
    'cutStatus': _text(meta['cutStatus']),
    'plantedAt': _text(meta['plantedAt']),
    'maintainGroup': _text(meta['maintainGroup']),
    'harvestGroup': _text(meta['harvestGroup']),
    'grade': _text(meta['grade']) ?? _text(meta['plotGrade']),
    'ring': encodeRing(points),
    'extra': extraMeta.isEmpty ? null : jsonEncode(extraMeta),
  };
  row['searchText'] = plotSearchText(row);
  return row;
}

Map<String, dynamic> metaFromPlotRow(Map<String, Object?> row) {
  final meta = <String, dynamic>{};
  void put(String key, Object? value) {
    if (value == null) return;
    final text = '$value'.trim();
    if (text.isEmpty) return;
    meta[key] = value;
  }

  put('productionYear', row['productionYear']);
  put('officerName', row['officerName']);
  put('project', row['project']);
  put('caneGroup', row['caneGroup']);
  put('zone', row['zone']);
  put('province', row['province']);
  put('district', row['district']);
  put('subdistrict', row['subdistrict']);
  put('village', row['village']);
  put('rootNo', row['rootNo']);
  put('sequenceNo', row['sequenceNo']);
  put('prevPlotNo', row['prevPlotNo']);
  put('caneType', row['caneType']);
  put('caneVariety', row['caneVariety']);
  put('ownership', row['ownership']);
  put('terrain', row['terrain']);
  put('hasLoss', row['hasLoss']);
  put('lossRai', row['lossRai']);
  put('targetYield', row['targetYield']);
  put('note', row['note']);
  put('groupKind', row['groupKind']);
  put('cutStatus', row['cutStatus']);
  put('plantedAt', row['plantedAt']);
  put('maintainGroup', row['maintainGroup']);
  put('harvestGroup', row['harvestGroup']);
  put('grade', row['grade']);
  put('photoUrl', row['photoUrl']);
  put('farmerName', row['farmerName']);
  put('farmerId', row['farmerId']);
  put('phone', row['farmerPhone']);
  final extra = row['extra'];
  if (extra is String && extra.isNotEmpty) {
    try {
      final decoded = jsonDecode(extra);
      if (decoded is Map) {
        for (final e in decoded.entries) {
          meta.putIfAbsent('${e.key}', () => e.value);
        }
      }
    } catch (_) {}
  }
  return meta;
}

Parcel parcelFromPlotRow(Map<String, Object?> row) {
  final lat = _num(row['centerLat']);
  final lng = _num(row['centerLng']);
  final year = _text(row['productionYear']);
  final meta = metaFromPlotRow(row);
  return Parcel(
    id: '${row['id'] ?? ''}',
    name: '${row['name'] ?? ''}',
    variety: _text(row['variety']),
    owner: _text(row['farmerName']),
    status: _text(row['status']),
    productionYear: year,
    points: decodeRing(row['ring']),
    pendingApproval: row['pendingApproval'] == 1,
    meta: meta.isEmpty ? null : ParcelMeta(meta),
    centerOverride: lat == null || lng == null ? null : LatLng(lat, lng),
  );
}

bool plotRowMatchesFilters(
  Map<String, Object?> row, {
  Set<String?> filterYears = const {},
  Set<String> zones = const {},
  Set<String> caneTypes = const {},
  Set<bool> planted = const {},
  Set<String> groups = const {},
  String search = '',
}) {
  final year = _text(row['productionYear']);
  if (filterYears.isNotEmpty && !filterYears.contains(year)) return false;
  final zone = '${row['zone'] ?? ''}';
  if (zones.isNotEmpty && !zones.contains(zone)) return false;
  final caneType = '${row['caneType'] ?? ''}';
  if (caneTypes.isNotEmpty && !caneTypes.contains(caneType)) return false;
  if (planted.isNotEmpty && !planted.contains(caneType.trim().isNotEmpty)) {
    return false;
  }
  if (groups.isNotEmpty && !groups.contains('${row['caneGroup'] ?? ''}')) {
    return false;
  }
  return true;
}
