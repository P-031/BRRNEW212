import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import 'package:brr/features/all_areas_map/data/area_db.dart';
import 'package:brr/features/all_areas_map/data/area_row.dart';
import 'package:brr/features/all_areas_map/utils/polygon_helper.dart';
import 'package:brr/features/map/data/plot_ring_codec.dart';
import 'package:brr/features/map/data/plot_tile_math.dart';
import 'package:brr/features/map/data/plot_tile_painter.dart';

/// ช่องแผนที่แปลงทั้งหมด — วาดจาก SQLite เฉพาะแปลงที่อยู่ในช่อง
/// แทนการสร้าง Polygon หลายหมื่นชิ้น (ใช้คณิตช่อง/ตัววาดชุดเดียวกับแผนที่หลัก)
const areaTileSize = 512;

/// ซูมต่ำกว่านี้ไม่อ่านแปลงทีละแถว — ให้ SQLite รวมเป็นช่องตาราง [areaGridPixels] พิกเซล
/// (แปลงเหลือไม่กี่พิกเซลอยู่แล้ว) ช่องหนึ่งจึงอ่านแค่หลักร้อย/พันแถวแทนหลายหมื่น
const areaShapeMinZoom = 12;

const areaGridPixels = 2.0;

const _rowsPerQuery = 500;
const _maxConcurrent = 3;
const _cacheMax = 96;
final _cache = <String, Uint8List>{};

int _active = 0;
final _waiters = <Completer<void>>[];

Future<void> _acquire() async {
  if (_active < _maxConcurrent) {
    _active++;
    return;
  }
  final waiter = Completer<void>();
  _waiters.add(waiter);
  await waiter.future;
}

void _release() {
  if (_waiters.isNotEmpty) {
    _waiters.removeAt(0).complete();
  } else if (_active > 0) {
    _active--;
  }
}

void _remember(String key, Uint8List bytes) {
  _cache.remove(key);
  _cache[key] = bytes;
  while (_cache.length > _cacheMax) {
    _cache.remove(_cache.keys.first);
  }
}

/// ล้างรูปช่องที่จำไว้ — เรียกตอนออกจากหน้า คืนหน่วยความจำ
void clearAreaTileCache() => _cache.clear();

/// สีเดียวกับ Polygon เดิมของหน้านี้ (Colors.* alpha 0.5)
ui.Color areaFillColor(AreaFill fill) => switch (fill) {
  AreaFill.planted => const ui.Color(0x804CAF50),
  AreaFill.ratoon => const ui.Color(0x80FFEB3B),
  AreaFill.special => const ui.Color(0x80F44336),
  AreaFill.other => const ui.Color(0x80424242),
};

const _strokeWhite = ui.Color(0xFFFFFFFF);

/// เส้นขอบขาวตามระดับซูม — ซูมไกลไม่วาดขอบ ไม่งั้นทั้งช่องกลายเป็นสีขาว
double areaStrokeWidth(int zoom) {
  if (zoom >= 15) return 4.0;
  if (zoom >= 13) return 2.0;
  return 0;
}

/// ขนาดช่องตาราง (องศา) ที่ระดับซูม [zoom] ละติจูดราว ๆ [lat]
({double lng, double lat}) areaGridCell(int zoom, double lat) {
  final z = zoom < 0 ? 0 : zoom;
  final lng = areaGridPixels * 360.0 / (areaTileSize * (1 << z));
  final scale = math.cos(lat.clamp(-85.0, 85.0) * math.pi / 180.0);
  return (lng: lng, lat: lng * scale);
}

/// กลุ่มสีจาก SQL (ดู AreaDb.gridCells) กลับเป็น [AreaFill]
AreaFill areaFillOfClass(int cls) => switch (cls) {
  0 => AreaFill.special,
  1 => AreaFill.planted,
  2 => AreaFill.ratoon,
  _ => AreaFill.other,
};

Future<Uint8List?> renderAreaTile({
  required int x,
  required int y,
  required int zoom,
  required AreaFilter filter,
  required int revision,
}) async {
  final key = '${filter.key}|$revision|$zoom|$x|$y';
  final hit = _cache[key];
  if (hit != null) {
    _cache.remove(key);
    _cache[key] = hit;
    return hit;
  }

  await _acquire();
  try {
    final again = _cache[key];
    if (again != null) return again;
    final clock = Stopwatch()..start();
    final db = await AreaDb.open();
    final pad = padTileBounds(tileBounds(x, y, zoom), zoom, areaTileSize);
    final detailed = zoom >= areaShapeMinZoom;
    final shapes = <PlotTileShape>[];
    if (!detailed) {
      final cell = areaGridCell(zoom, (pad.north + pad.south) / 2);
      final cells = await db.gridCells(
        filter,
        pad.west,
        pad.south,
        pad.east,
        pad.north,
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
            stroke: _strokeWhite,
          ),
        );
      }
    }
    final columns = [
      'rowid',
      'min_lng',
      'min_lat',
      'max_lng',
      'max_lat',
      'area_sts',
      'main_plant_id',
      if (detailed) 'ring',
    ];
    var after = 0;
    while (detailed) {
      final rows = await db.queryBox(
        filter,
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
        final shape = _shapeOf(row, detailed: detailed);
        if (shape != null) shapes.add(shape);
      }
      after = (rows.last['rowid'] as num).toInt();
      if (rows.length < _rowsPerQuery) break;
      await Future<void>.delayed(Duration.zero);
    }
    final png = await paintPlotTile(
      tileX: x,
      tileY: y,
      zoom: zoom,
      size: areaTileSize,
      shapes: shapes,
      showRoots: false,
      strokeWidth: areaStrokeWidth(zoom),
    );
    if (png != null) _remember(key, png);
    if (kDebugMode && clock.elapsedMilliseconds > 250) {
      debugPrint(
        '[areas] slow tile z$zoom ($x,$y) shapes=${shapes.length} '
        '${clock.elapsedMilliseconds}ms',
      );
    }
    return png;
  } finally {
    _release();
  }
}

PlotTileShape? _shapeOf(Map<String, Object?> row, {required bool detailed}) {
  final w = (row['min_lng'] as num?)?.toDouble();
  final s = (row['min_lat'] as num?)?.toDouble();
  final e = (row['max_lng'] as num?)?.toDouble();
  final n = (row['max_lat'] as num?)?.toDouble();
  if (w == null || s == null || e == null || n == null) return null;
  final fill = areaFillColor(
    areaFillOf(
      areaSts: '${row['area_sts'] ?? ''}',
      mainPlantCategoryId: (row['main_plant_id'] as num?)?.toInt(),
    ),
  );
  var points = detailed ? decodeRing(row['ring']) : const <LatLng>[];
  if (points.length < 3) {
    points = [LatLng(n, w), LatLng(n, e), LatLng(s, e), LatLng(s, w)];
  }
  return PlotTileShape(points: points, fill: fill, stroke: _strokeWhite);
}
