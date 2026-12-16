import 'package:brr/core/network/api_client.dart';
import 'package:brr/features/all_areas_map/data/area_parse_worker.dart';
import 'package:brr/features/all_areas_map/data/area_row.dart';
import 'package:brr/features/all_areas_map/models/area_map_model.dart';
import 'package:brr/features/all_areas_map/models/geo_point.dart';
import 'package:brr/features/all_areas_map/models/production_year_model.dart';
import 'package:brr/features/all_areas_map/models/zone_model.dart';

class AreaMapService {
  AreaMapService({AreasHttpClient? client})
    : _client = client ?? AreasHttpClient();

  final AreasHttpClient _client;

  /// ผล parse พิกัดเก็บไว้ตามรหัสแปลง ไม่แปลงซ้ำตอนหน้าจอวาดใหม่
  final Map<String, AreaMapModel> _parsed = {};
  final Map<String, List<List<GeoPoint>>> _zoneRings = {};

  Future<List<ProductionYearModel>> fetchYears() async {
    final body = await _client.getJson('/api/v1/productionYears', {
      'sort': 'desc',
    });
    if (body is! List) {
      throw const AreasApiException('รายการปีการผลิตไม่ถูกต้อง');
    }
    return [
      for (final item in body)
        if (item is Map)
          ProductionYearModel.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  Future<List<ZoneModel>> fetchZones(String productionYear) async {
    final body = await _client.getJson('/api/v1/zones', {
      'productionYear': productionYear,
    });
    if (body is! List) throw const AreasApiException('รายการเขตไม่ถูกต้อง');
    return [
      for (final item in body)
        if (item is Map) ZoneModel.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  Future<AreaPage> fetchAreas({
    required int page,
    int perPage = 50,
    String? productionYear,
    String? zoneId,
    String? landNo,
    String? farmerName,
    String? approveSts,
    String? mainPlantCategory,
  }) async {
    final query = <String, String>{
      'page': '$page',
      'per_page': '$perPage',
      if (productionYear != null && productionYear.isNotEmpty)
        'productionYear': productionYear,
      if (zoneId != null && zoneId.isNotEmpty) 'zoneId': zoneId,
      if (landNo != null && landNo.isNotEmpty) 'landNo': landNo,
      if (farmerName != null && farmerName.isNotEmpty) 'farmerName': farmerName,
      if (approveSts != null && approveSts.isNotEmpty) 'approveSts': approveSts,
      if (mainPlantCategory != null && mainPlantCategory.isNotEmpty)
        'mainPlantCategory': mainPlantCategory,
    };
    final body = await _client.getJson('/api/v1/areas', query);
    if (body is! Map) throw const AreasApiException('รายการแปลงไม่ถูกต้อง');
    final map = Map<String, dynamic>.from(body);
    final raw = map['data'];
    final items = <AreaMapModel>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is! Map) continue;
        final json = Map<String, dynamic>.from(item);
        final id = '${json['id'] ?? ''}';
        final cached = _parsed[id];
        if (cached != null && cached.points.isNotEmpty) {
          items.add(cached);
        } else {
          final parsed = AreaMapModel.fromJson(json);
          if (id.isNotEmpty) _parsed[id] = parsed;
          items.add(parsed);
        }
      }
    }
    final meta = map['meta'] is Map
        ? Map<String, dynamic>.from(map['meta'] as Map)
        : const <String, dynamic>{};
    return AreaPage(
      items: items,
      page: _int(meta['current_page']) ?? page,
      lastPage: _int(meta['last_page']) ?? page,
      total: _int(meta['total']) ?? items.length,
    );
  }

  /// หนึ่งหน้าของแปลงทั้งปี (หรือทั้งเขต) เป็นแถวพร้อมเขียนลง SQLite
  /// jsonDecode + แปลงพิกัดทำใน isolate — หน้าละหลายร้อย KB ไม่ให้จอค้าง
  Future<AreaPageRows> fetchAreaRows({
    required int page,
    required int perPage,
    required String productionYear,
    String? zoneId,
    required int gen,
  }) async {
    final fetchClock = Stopwatch()..start();
    final bytes = await _client.getBytes('/api/v1/areas', {
      'page': '$page',
      'per_page': '$perPage',
      'productionYear': productionYear,
      if (zoneId != null && zoneId.isNotEmpty) 'zoneId': zoneId,
    });
    final fetchMs = fetchClock.elapsedMilliseconds;
    final parseClock = Stopwatch()..start();
    try {
      final rows = await AreaParseWorker.parse(
        AreaPageJob(
          bytes: bytes,
          year: productionYear,
          gen: gen,
          page: page,
          zoneId: zoneId,
        ),
      );
      return rows.withTiming(
        fetchMs: fetchMs,
        parseMs: parseClock.elapsedMilliseconds,
      );
    } on FormatException catch (e) {
      throw AreasApiException(e.message);
    }
  }

  Future<List<List<GeoPoint>>> fetchZoneCoordinates({
    required String zoneId,
    required String productionYear,
  }) async {
    final key = '$productionYear:$zoneId';
    final cached = _zoneRings[key];
    if (cached != null) return cached;
    final body = await _client.getJson('/api/v1/areas/getCoordinatesByZoneId', {
      'zone_id': zoneId,
      'production_year_id': productionYear,
    });
    if (body is! Map || body['data'] is! List) {
      throw const AreasApiException('พิกัดทั้งเขตไม่ถูกต้อง');
    }
    final rings = <List<GeoPoint>>[];
    for (final ring in body['data'] as List) {
      final points = parseAreaCoordinates(ring);
      if (points.length >= 3) rings.add(points);
    }
    _zoneRings[key] = rings;
    return rings;
  }

  Future<AreaDetailModel> fetchArea(String id) async {
    final body = await _client.getJson('/api/v1/areas/$id');
    if (body is! Map || body['data'] is! Map) {
      throw const AreasApiException('รายละเอียดแปลงไม่ถูกต้อง');
    }
    return AreaDetailModel.fromJson(
      Map<String, dynamic>.from(body['data'] as Map),
    );
  }
}

int? _int(Object? value) {
  if (value is num) return value.toInt();
  return int.tryParse('$value');
}
