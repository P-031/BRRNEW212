import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import 'package:brr/features/all_areas_map/data/area_tile_source.dart';

import 'package:brr/core/utils/fuzzy_search.dart';
import 'package:brr/features/map/data/parcel_local_store.dart';
import 'package:brr/features/map/data/plot_db.dart';
import 'package:brr/features/map/data/plot_record.dart';
import 'package:brr/features/map/data/plot_ring_codec.dart';
import 'package:brr/features/map/data/plot_tile_math.dart';
import 'package:brr/features/map/data/plot_tile_painter.dart';
import 'package:brr/features/map/data/plot_tile_style.dart';
import 'package:brr/features/map/models/parcel.dart';

const plotTileSize = 512;

class PlotTileQuery {
  const PlotTileQuery({
    required this.years,
    this.filterYears = const {},
    this.zones = const {},
    this.caneTypes = const {},
    this.planted = const {},
    this.groups = const {},
    this.search = '',
    this.showRisk = true,
    this.showRoots = false,
    this.risks = const {},
    this.epoch = 0,
  });

  final Set<String?> years;
  final Set<String?> filterYears;
  final Set<String> zones;
  final Set<String> caneTypes;
  final Set<bool> planted;
  final Set<String> groups;
  final String search;
  final bool showRisk;
  final bool showRoots;
  final Map<String, String> risks;
  final int epoch;

  String get cacheKey => [
    epoch,
    plotStoreRevision.value,
    years.map((y) => y ?? '').join(','),
    filterYears.map((y) => y ?? '').join(','),
    zones.join(','),
    caneTypes.join(','),
    planted.map((v) => v ? '1' : '0').join(','),
    groups.join(','),
    search,
    showRisk ? '1' : '0',
    showRoots ? '1' : '0',
    risks.length,
    Object.hashAll(risks.entries.map((e) => Object.hash(e.key, e.value))),
  ].join('|');
}

final _tileCache = <String, Uint8List>{};

// ตั้งค่าการวาดเท่าหน้าพี่เลี้ยง (area_tile_source.dart): พร้อมกัน 3 ช่อง จำ 96 ช่อง
const _tileCacheMax = 96;
const _maxConcurrentTiles = 3;
const _rowsPerQuery = 500;

int _activeTiles = 0;
final _tileWaiters = <Completer<void>>[];

Future<void> _acquireTileSlot() async {
  if (_activeTiles < _maxConcurrentTiles) {
    _activeTiles++;
    return;
  }
  final waiter = Completer<void>();
  _tileWaiters.add(waiter);
  await waiter.future;
}

void _releaseTileSlot() {
  if (_tileWaiters.isNotEmpty) {
    _tileWaiters.removeAt(0).complete();
  } else if (_activeTiles > 0) {
    _activeTiles--;
  }
}

void _rememberTile(String key, Uint8List bytes) {
  _tileCache.remove(key);
  _tileCache[key] = bytes;
  while (_tileCache.length > _tileCacheMax) {
    _tileCache.remove(_tileCache.keys.first);
  }
}

/// ล้างรูปช่องที่จำไว้ — คืนหน่วยความจำ (ข้อมูลเปลี่ยนจะได้ key ใหม่อยู่แล้ว)
void clearPlotTileCache() => _tileCache.clear();

List<String> _seasonsOf(Set<String?> years, Map<String, DateTime> synced) {
  final wanted = years.whereType<String>().toSet();
  if (wanted.isEmpty) return synced.keys.toList();
  return [
    for (final season in wanted)
      if (synced.containsKey(season)) season,
  ];
}

bool _rowVisible(Map<String, Object?> row, PlotTileQuery query) {
  if (!plotRowMatchesFilters(
    row,
    filterYears: query.filterYears,
    zones: query.zones,
    caneTypes: query.caneTypes,
    planted: query.planted,
    groups: query.groups,
  )) {
    return false;
  }
  if (query.search.trim().isEmpty) return true;
  return looseContains('${row['searchText'] ?? ''}', query.search);
}

({String where, List<Object?> args}) _filterSqlOf(PlotTileQuery query) =>
    plotFilterSql(
      filterYears: query.filterYears,
      zones: query.zones,
      caneTypes: query.caneTypes,
      planted: query.planted,
      groups: query.groups,
    );

/// วาดช่องแผนที่แปลงทั้งหมด — วิธีเดียวกับหน้าพี่เลี้ยง:
/// - ตัวกรองอยู่ใน WHERE ของ SQL (ไม่อ่าน ring มากรองใน Dart)
/// - ซูม < 12 ให้ SQLite รวมเป็นช่องตาราง 2 พิกเซล (GROUP BY) ไม่ดึงแปลงทีละแถว
/// - ซูมใกล้อ่านทีละ 500 แถวแบบ keyset rowid และอ่าน ring เฉพาะตอนนี้
/// - สีตามประเภทอ้อย โปร่ง 50% ขอบขาว 0/2/4 px ตามซูม
Future<Uint8List?> renderPlotTile({
  required int x,
  required int y,
  required int zoom,
  required PlotTileQuery query,
}) async {
  final key = '${query.cacheKey}|$zoom|$x|$y';
  final hit = _tileCache[key];
  if (hit != null) {
    _tileCache.remove(key);
    _tileCache[key] = hit;
    return hit;
  }

  await _acquireTileSlot();
  try {
    final again = _tileCache[key];
    if (again != null) return again;
    final clock = Stopwatch()..start();
    final uid = ParcelLocalStore.userScope;
    if (uid == null) return null;
    // จำในหน่วยความจำแล้ว (PlotDb) ไม่ list โฟลเดอร์ทุกช่องแบบเดิม
    final synced = await PlotDb.syncedSeasons(uid);
    final seasons = _seasonsOf(query.years, synced);
    if (seasons.isEmpty) return null;

    final pad = padTileBounds(tileBounds(x, y, zoom), zoom, plotTileSize);
    final filter = _filterSqlOf(query);
    final search = query.search.trim();
    final detailed = zoom >= areaShapeMinZoom;
    final shapes = <PlotTileShape>[];
    final columns = [
      'rowid',
      'id',
      'minLng',
      'minLat',
      'maxLng',
      'maxLat',
      'caneType',
      'rootNo',
      'centerLat',
      'centerLng',
      if (detailed) 'ring',
      if (search.isNotEmpty) 'searchText',
    ];

    for (final season in seasons) {
      final db = await PlotDb.open(uid, season);
      if (!detailed && search.isEmpty) {
        final cell = areaGridCell(zoom, (pad.north + pad.south) / 2);
        final cells = await db.gridCells(
          filter.where,
          filter.args,
          pad.west,
          pad.south,
          pad.east,
          pad.north,
          classSql: plotCaneClassSql,
          cellLng: cell.lng,
          cellLat: cell.lat,
        );
        for (final row in cells) {
          final gx = (row['gx'] as num?)?.toInt();
          final gy = (row['gy'] as num?)?.toInt();
          if (gx == null || gy == null) continue;
          final w = gx * cell.lng;
          final s = gy * cell.lat;
          final e = w + cell.lng;
          final n = s + cell.lat;
          shapes.add(
            PlotTileShape(
              points: [LatLng(n, w), LatLng(n, e), LatLng(s, e), LatLng(s, w)],
              fill: areaFillColor(
                areaFillOfClass((row['cls'] as num?)?.toInt() ?? 3),
              ),
              stroke: plotStrokeWhite,
            ),
          );
        }
        continue;
      }
      var after = 0;
      while (true) {
        final rows = await db.queryTileRows(
          filter.where,
          filter.args,
          pad.west,
          pad.south,
          pad.east,
          pad.north,
          columns: columns,
          limit: _rowsPerQuery,
          afterRowId: after,
        );
        if (rows.isEmpty) break;
        for (final row in rows) {
          if (search.isNotEmpty &&
              !looseContains('${row['searchText'] ?? ''}', search)) {
            continue;
          }
          final shape = _plotShape(row, detailed: detailed, query: query);
          if (shape != null) shapes.add(shape);
        }
        after = (rows.last['rowid'] as num).toInt();
        if (rows.length < _rowsPerQuery) break;
        await Future<void>.delayed(Duration.zero);
      }
    }

    final png = await paintPlotTile(
      tileX: x,
      tileY: y,
      zoom: zoom,
      size: plotTileSize,
      shapes: shapes,
      showRoots: query.showRoots,
      strokeWidth: areaStrokeWidth(zoom),
    );
    if (png != null) _rememberTile(key, png);
    if (kDebugMode && clock.elapsedMilliseconds > 250) {
      debugPrint(
        '[plots] slow tile z$zoom ($x,$y) shapes=${shapes.length} '
        '${clock.elapsedMilliseconds}ms',
      );
    }
    return png;
  } finally {
    _releaseTileSlot();
  }
}

/// แปลงหนึ่งแถว → รูปที่จะวาด: พื้นสีตามประเภทอ้อย ขอบขาว
/// ถ้าเปิดชั้นจุดเสี่ยงและแปลงมีจุดเสี่ยง ขอบเป็นสีจุดเสี่ยงแทน (พื้นยังเหมือนหน้าพี่เลี้ยง)
PlotTileShape? _plotShape(
  Map<String, Object?> row, {
  required bool detailed,
  required PlotTileQuery query,
}) {
  final w = (row['minLng'] as num?)?.toDouble();
  final s = (row['minLat'] as num?)?.toDouble();
  final e = (row['maxLng'] as num?)?.toDouble();
  final n = (row['maxLat'] as num?)?.toDouble();
  if (w == null || s == null || e == null || n == null) return null;
  var stroke = plotStrokeWhite;
  if (query.showRisk) {
    final risk = query.risks['${row['id']}'] ?? '';
    if (risk.isNotEmpty) stroke = plotStrokeForRisk(risk, showRisk: true);
  }
  var points = detailed ? decodeRing(row['ring']) : const <LatLng>[];
  if (points.length < 3) {
    points = [LatLng(n, w), LatLng(n, e), LatLng(s, e), LatLng(s, w)];
  }
  return PlotTileShape(
    points: points,
    fill: plotFillForCane(row['caneType'] as String?),
    stroke: stroke,
    rootNo: row['rootNo']?.toString(),
    centerLat: (row['centerLat'] as num?)?.toDouble(),
    centerLng: (row['centerLng'] as num?)?.toDouble(),
  );
}

Future<Parcel?> localParcelAt({
  required double lat,
  required double lng,
  required PlotTileQuery query,
}) async {
  final uid = ParcelLocalStore.userScope;
  if (uid == null) return null;
  final synced = await PlotDb.syncedSeasons(uid);
  final seasons = _seasonsOf(query.years, synced);
  Parcel? best;
  var bestArea = double.infinity;
  const pad = 0.00001;
  for (final season in seasons) {
    final db = await PlotDb.open(uid, season);
    final rows = await db.queryBoxRows(
      lng - pad,
      lat - pad,
      lng + pad,
      lat + pad,
    );
    for (final row in rows) {
      if (!_rowVisible(row, query)) continue;
      final points = decodeRing(row['ring']);
      if (!ringContains(points, lat, lng)) continue;
      final area = ringAreaHint(points);
      if (area < bestArea) {
        bestArea = area;
        best = parcelFromPlotRow(row);
      }
    }
  }
  return best;
}

Future<Parcel?> localParcelById(String id, Set<String?> years) async {
  final uid = ParcelLocalStore.userScope;
  if (uid == null) return null;
  final synced = await PlotDb.syncedSeasons(uid);
  for (final season in _seasonsOf(years, synced)) {
    final db = await PlotDb.open(uid, season);
    final row = await db.rowById(id);
    if (row != null) return parcelFromPlotRow(row);
  }
  return null;
}

Future<List<Parcel>> searchLocalParcels({
  required String query,
  required PlotTileQuery filter,
  int limit = 12,
}) async {
  final q = query.trim();
  if (q.isEmpty) return const [];
  final uid = ParcelLocalStore.userScope;
  if (uid == null) return const [];
  final synced = await PlotDb.syncedSeasons(uid);
  final ids = <String>[];
  final seasonsForId = <String, String>{};
  for (final season in _seasonsOf(filter.years, synced)) {
    final db = await PlotDb.open(uid, season);
    for (var offset = 0; ; offset += 300) {
      final page = await db.columnPage(
        offset,
        300,
        columns: const [
          'id',
          'searchText',
          'productionYear',
          'zone',
          'caneType',
          'caneGroup',
        ],
      );
      if (page.isEmpty) break;
      for (final row in page) {
        if (!_rowVisible(row, filter)) continue;
        if (!looseContains('${row['searchText'] ?? ''}', q)) continue;
        final id = '${row['id']}';
        ids.add(id);
        seasonsForId[id] = season;
        if (ids.length >= limit) break;
      }
      if (ids.length >= limit || page.length < 300) break;
      await Future<void>.delayed(Duration.zero);
    }
    if (ids.length >= limit) break;
  }
  final out = <Parcel>[];
  for (final id in ids) {
    final season = seasonsForId[id];
    if (season == null) continue;
    final db = await PlotDb.open(uid, season);
    final row = await db.rowById(id);
    if (row != null) out.add(parcelFromPlotRow(row));
  }
  return out;
}

Future<int> countLocalPlots({
  required double west,
  required double south,
  required double east,
  required double north,
  required PlotTileQuery query,
}) async {
  final uid = ParcelLocalStore.userScope;
  if (uid == null) return 0;
  final synced = await PlotDb.syncedSeasons(uid);
  var total = 0;
  final filter = _filterSqlOf(query);
  final search = query.search.trim();
  for (final season in _seasonsOf(query.years, synced)) {
    final db = await PlotDb.open(uid, season);
    if (search.isEmpty) {
      // นับใน SQLite ทั้งหมด — ไม่ดึงแถวมานับใน Dart
      total += await db.countWhere(
        filter.where,
        filter.args,
        west,
        south,
        east,
        north,
      );
      continue;
    }
    var after = 0;
    while (true) {
      final rows = await db.queryTileRows(
        filter.where,
        filter.args,
        west,
        south,
        east,
        north,
        columns: const ['rowid', 'searchText'],
        limit: _rowsPerQuery,
        afterRowId: after,
      );
      if (rows.isEmpty) break;
      for (final row in rows) {
        if (looseContains('${row['searchText'] ?? ''}', search)) total++;
      }
      after = (rows.last['rowid'] as num).toInt();
      if (rows.length < _rowsPerQuery) break;
    }
  }
  return total;
}

Future<
  ({
    List<String> years,
    List<String> zones,
    List<String> caneTypes,
    List<String> groups,
  })
>
localFilterOptions(Set<String?> years) async {
  final uid = ParcelLocalStore.userScope;
  final yearSet = <String>{};
  final zones = <String>{};
  final caneTypes = <String>{};
  final groups = <String>{};
  if (uid != null) {
    final synced = await PlotDb.syncedSeasons(uid);
    for (final season in _seasonsOf(years, synced)) {
      final db = await PlotDb.open(uid, season);
      yearSet.addAll(await db.distinctValues('productionYear'));
      zones.addAll(await db.distinctValues('zone'));
      caneTypes.addAll(await db.distinctValues('caneType'));
      groups.addAll(await db.distinctValues('caneGroup'));
    }
  }
  final yearList = yearSet.toList()..sort((a, b) => b.compareTo(a));
  final zoneList = zones.toList()..sort();
  final typeList = caneTypes.toList()..sort();
  final groupList = groups.toList()..sort();
  return (
    years: yearList,
    zones: zoneList,
    caneTypes: typeList,
    groups: groupList,
  );
}

Future<List<Parcel>> localParcelsInBox({
  required Set<String?> years,
  required double west,
  required double south,
  required double east,
  required double north,
  required int limit,
}) async {
  final uid = ParcelLocalStore.userScope;
  if (uid == null) return const [];
  final synced = await PlotDb.syncedSeasons(uid);
  final seasons = _seasonsOf(years, synced);
  final out = <Parcel>[];
  var roomLeft = limit;
  for (var i = 0; i < seasons.length; i++) {
    if (roomLeft <= 0) break;
    final room = (roomLeft / (seasons.length - i)).ceil();
    final db = await PlotDb.open(uid, seasons[i]);
    final rows = await db.queryBoxRows(
      west,
      south,
      east,
      north,
      limit: room + 1,
    );
    for (final row in rows.take(room)) {
      try {
        out.add(parcelFromPlotRow(row));
      } catch (_) {}
    }
    roomLeft = limit - out.length;
  }
  return out;
}

Future<({int total, bool truncated})> localBoxStats({
  required Set<String?> years,
  required double west,
  required double south,
  required double east,
  required double north,
  required int limit,
}) async {
  final uid = ParcelLocalStore.userScope;
  if (uid == null) return (total: 0, truncated: false);
  final synced = await PlotDb.syncedSeasons(uid);
  var total = 0;
  for (final season in _seasonsOf(years, synced)) {
    final db = await PlotDb.open(uid, season);
    total += await db.countBox(west, south, east, north);
  }
  return (total: total, truncated: total > limit);
}

Future<void> patchLocalPlotMeta(
  String id, {
  String? rootNo,
  String? sequenceNo,
  String? caneType,
  String? productionYear,
  String? officerName,
  String? project,
  String? caneGroup,
  String? zone,
  String? prevPlotNo,
  String? caneVariety,
  String? ownership,
  String? terrain,
  String? hasLoss,
  String? lossRai,
  String? targetYield,
  String? note,
}) async {
  final uid = ParcelLocalStore.userScope;
  if (uid == null) return;
  final synced = await PlotDb.syncedSeasons(uid);
  for (final season in synced.keys) {
    final db = await PlotDb.open(uid, season);
    final row = await db.rowById(id);
    if (row == null) continue;
    final next = Map<String, Object?>.from(row);
    void put(String key, String? value) {
      if (value != null) next[key] = value;
    }

    put('rootNo', rootNo);
    put('sequenceNo', sequenceNo);
    put('caneType', caneType);
    put('productionYear', productionYear);
    put('officerName', officerName);
    put('project', project);
    put('caneGroup', caneGroup);
    put('zone', zone);
    put('prevPlotNo', prevPlotNo);
    put('caneVariety', caneVariety);
    put('ownership', ownership);
    put('terrain', terrain);
    put('hasLoss', hasLoss);
    put('lossRai', lossRai);
    put('targetYield', targetYield);
    put('note', note);
    next['searchText'] = plotSearchText(next);
    await db.updateColumns(id, {
      for (final key in [
        'rootNo',
        'sequenceNo',
        'caneType',
        'productionYear',
        'officerName',
        'project',
        'caneGroup',
        'zone',
        'prevPlotNo',
        'caneVariety',
        'ownership',
        'terrain',
        'hasLoss',
        'lossRai',
        'targetYield',
        'note',
        'searchText',
      ])
        key: next[key],
    });
    await db.bumpGen();
    return;
  }
}
