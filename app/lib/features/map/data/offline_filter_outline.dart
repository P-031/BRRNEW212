import 'dart:convert';

/// จุดกลางแปลงที่เก็บไว้กรองตอนออฟไลน์ — ไม่มีขอบแปลง เพื่อไม่ให้ดัชนีใหญ่
class FilterDot {
  const FilterDot({
    required this.latitude,
    required this.longitude,
    required this.zone,
    required this.caneType,
    required this.caneGroup,
    required this.risk,
  });

  final double latitude;
  final double longitude;
  final String zone;
  final String caneType;
  final String caneGroup;
  final String risk;
}

class OutlinePoint {
  const OutlinePoint(this.latitude, this.longitude);

  final double latitude;
  final double longitude;
}

/// อ่าน center + ช่องที่ใช้กรองจาก JSON แปลงหนึ่งใบ ข้ามขอบแปลง
FilterDot? compactPlot(String body, Map<String, String> risks) {
  final decoded = jsonDecode(body);
  if (decoded is! Map) return null;
  final center = decoded['center'];
  if (center is! Map) return null;
  final lat = (center['latitude'] as num?)?.toDouble();
  final lng = (center['longitude'] as num?)?.toDouble();
  if (lat == null || lng == null || !lat.isFinite || !lng.isFinite) return null;
  final meta = decoded['meta'] is Map ? decoded['meta'] as Map : const {};
  final id = '${decoded['id'] ?? ''}';
  return FilterDot(
    latitude: lat,
    longitude: lng,
    zone: '${meta['zone'] ?? ''}',
    caneType: '${meta['caneType'] ?? ''}',
    caneGroup: '${meta['caneGroup'] ?? ''}',
    risk: risks[id] ?? '',
  );
}

List<FilterDot>? decodeFilterIndex(String raw) {
  try {
    final body = jsonDecode(raw);
    if (body is! Map || body['v'] != 1 || body['rows'] is! List) return null;
    final dots = <FilterDot>[];
    for (final row in body['rows'] as List) {
      if (row is! List || row.length < 6) continue;
      final lat = (row[0] as num?)?.toDouble();
      final lng = (row[1] as num?)?.toDouble();
      if (lat == null || lng == null) continue;
      dots.add(
        FilterDot(
          latitude: lat,
          longitude: lng,
          zone: '${row[2]}',
          caneType: '${row[3]}',
          caneGroup: '${row[4]}',
          risk: '${row[5]}',
        ),
      );
    }
    return dots;
  } catch (_) {
    return null;
  }
}

String encodeFilterIndex(List<FilterDot> dots) => jsonEncode({
  'v': 1,
  'rows': [
    for (final dot in dots)
      [
        dot.latitude,
        dot.longitude,
        dot.zone,
        dot.caneType,
        dot.caneGroup,
        dot.risk,
      ],
  ],
});

/// รวมจุดที่ผ่านตัวกรองเป็นก้อน แบบเดียวกับตอนมีเน็ต:
/// วงรอบจุดกลางที่ซ้อนกันหลอมติด สีแยกตามจุดเสี่ยง
/// ถ้าวงเกิน [maxRings] ขยายระยะรวมจนไม่เกิน หรือถึง [maxRadius]
List<({String type, List<List<OutlinePoint>> rings})> mergeFilteredDots({
  required List<FilterDot> dots,
  required double radius,
  int maxRings = 160,
  double maxRadius = 0.03,
}) {
  if (dots.isEmpty) return const [];
  var used = radius;
  var parts = _mergeAt(dots, used);
  while (_ringCount(parts) > maxRings && used < maxRadius) {
    used = used * 1.6 < maxRadius ? used * 1.6 : maxRadius;
    parts = _mergeAt(dots, used);
    if (used >= maxRadius) break;
  }
  if (_ringCount(parts) > maxRings) parts = _mergeAt(dots, 0.08);
  return parts;
}

int _ringCount(List<({String type, List<List<OutlinePoint>> rings})> parts) =>
    parts.fold<int>(0, (n, part) => n + part.rings.length);

List<({String type, List<List<OutlinePoint>> rings})> _mergeAt(
  List<FilterDot> dots,
  double radius,
) {
  final cell = radius * 0.5;
  if (cell <= 0) return const [];
  final grids = <String, Set<int>>{};
  for (final dot in dots) {
    final ix0 = (dot.longitude / cell).floor();
    final iy0 = (dot.latitude / cell).floor();
    final reach = (radius / cell).ceil();
    final cells = grids.putIfAbsent(dot.risk, () => <int>{});
    for (var dx = -reach; dx <= reach; dx++) {
      for (var dy = -reach; dy <= reach; dy++) {
        final cx = (ix0 + dx + 0.5) * cell;
        final cy = (iy0 + dy + 0.5) * cell;
        final dLat = cy - dot.latitude;
        final dLng = cx - dot.longitude;
        if (dLat * dLat + dLng * dLng <= radius * radius) {
          cells.add(_cellKey(ix0 + dx, iy0 + dy));
        }
      }
    }
  }
  final parts = <({String type, List<List<OutlinePoint>> rings})>[];
  for (final entry in grids.entries) {
    final rings = <List<OutlinePoint>>[];
    for (final component in _components(entry.value)) {
      for (final ring in _boundary(component, cell)) {
        if (ring.length >= 3) rings.add(ring);
      }
    }
    if (rings.isNotEmpty) parts.add((type: entry.key, rings: rings));
  }
  return parts;
}

const _keySpan = 2000003;

int _cellKey(int ix, int iy) => (ix + 1000000) * _keySpan + (iy + 1000000);

(int, int) _cellAt(int key) {
  final ix = key ~/ _keySpan - 1000000;
  final iy = key % _keySpan - 1000000;
  return (ix, iy);
}

List<Set<int>> _components(Set<int> cells) {
  final left = Set<int>.of(cells);
  final out = <Set<int>>[];
  while (left.isNotEmpty) {
    final start = left.first;
    left.remove(start);
    final component = <int>{start};
    final queue = <int>[start];
    while (queue.isNotEmpty) {
      final key = queue.removeLast();
      final (ix, iy) = _cellAt(key);
      for (final (dx, dy) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
        final next = _cellKey(ix + dx, iy + dy);
        if (left.remove(next)) {
          component.add(next);
          queue.add(next);
        }
      }
    }
    out.add(component);
  }
  return out;
}

List<List<OutlinePoint>> _boundary(Set<int> cells, double cell) {
  final next = <String, List<String>>{};
  void edge(int x1, int y1, int x2, int y2) {
    next.putIfAbsent('$x1,$y1', () => []).add('$x2,$y2');
  }

  bool has(int ix, int iy) => cells.contains(_cellKey(ix, iy));

  for (final key in cells) {
    final (ix, iy) = _cellAt(key);
    if (!has(ix, iy + 1)) edge(ix, iy + 1, ix + 1, iy + 1);
    if (!has(ix + 1, iy)) edge(ix + 1, iy + 1, ix + 1, iy);
    if (!has(ix, iy - 1)) edge(ix + 1, iy, ix, iy);
    if (!has(ix - 1, iy)) edge(ix, iy, ix, iy + 1);
  }

  final rings = <List<OutlinePoint>>[];
  final starts = next.keys.toList();
  for (final start in starts) {
    if (next[start]?.isEmpty ?? true) continue;
    final ring = <OutlinePoint>[_point(start, cell)];
    var cursor = start;
    var guard = 0;
    while (guard++ < cells.length * 8) {
      final outs = next[cursor];
      if (outs == null || outs.isEmpty) break;
      final step = outs.removeLast();
      ring.add(_point(step, cell));
      if (step == start) break;
      cursor = step;
    }
    if (ring.length >= 4 &&
        ring.first.latitude == ring.last.latitude &&
        ring.first.longitude == ring.last.longitude) {
      ring.removeLast();
    }
    final simple = _dropCollinear(ring);
    if (simple.length >= 3) rings.add(_stride(simple, 120));
  }
  return rings;
}

OutlinePoint _point(String key, double cell) {
  final parts = key.split(',');
  return OutlinePoint(int.parse(parts[1]) * cell, int.parse(parts[0]) * cell);
}

List<OutlinePoint> _dropCollinear(List<OutlinePoint> ring) {
  if (ring.length <= 3) return ring;
  final out = <OutlinePoint>[];
  for (var i = 0; i < ring.length; i++) {
    final prev = ring[(i - 1 + ring.length) % ring.length];
    final cur = ring[i];
    final next = ring[(i + 1) % ring.length];
    final cross =
        (cur.longitude - prev.longitude) * (next.latitude - cur.latitude) -
        (cur.latitude - prev.latitude) * (next.longitude - cur.longitude);
    if (cross.abs() > 1e-12) out.add(cur);
  }
  return out.length >= 3 ? out : ring;
}

List<OutlinePoint> _stride(List<OutlinePoint> ring, int max) {
  if (ring.length <= max) return ring;
  final step = (ring.length / max).ceil();
  return [for (var i = 0; i < ring.length; i += step) ring[i]];
}
