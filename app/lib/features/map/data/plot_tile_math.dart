import 'dart:math' as math;

/// กรอบพิกัดของช่องแผนที่ Google (Web Mercator)
class TileBounds {
  const TileBounds({
    required this.west,
    required this.south,
    required this.east,
    required this.north,
  });

  final double west;
  final double south;
  final double east;
  final double north;
}

double tileXToLng(int x, int zoom) {
  final n = 1 << zoom;
  return x / n * 360.0 - 180.0;
}

double tileYToLat(int y, int zoom) {
  final n = 1 << zoom;
  final merc = math.pi * (1 - 2 * y / n);
  return 180.0 / math.pi * math.atan(_sinh(merc));
}

double _sinh(double x) => (math.exp(x) - math.exp(-x)) / 2;

TileBounds tileBounds(int x, int y, int zoom) {
  final z = zoom < 0 ? 0 : zoom;
  return TileBounds(
    west: tileXToLng(x, z),
    east: tileXToLng(x + 1, z),
    north: tileYToLat(y, z),
    south: tileYToLat(y + 1, z),
  );
}

/// แปลงพิกัดเป็นพิกเซลในช่อง [size]×[size]
({double x, double y}) projectToTile({
  required double lat,
  required double lng,
  required int tileX,
  required int tileY,
  required int zoom,
  required int size,
}) {
  final z = zoom < 0 ? 0 : zoom;
  final world = size * (1 << z).toDouble();
  final clamped = lat.clamp(-85.05112878, 85.05112878);
  final latRad = clamped * math.pi / 180.0;
  final px = (lng + 180.0) / 360.0 * world - tileX * size;
  final py =
      (1 - math.log(math.tan(latRad) + 1 / math.cos(latRad)) / math.pi) /
          2 *
          world -
      tileY * size;
  return (x: px, y: py);
}

/// ขยายกรอบเล็กน้อยให้เส้นขอบที่คร่อมขอบช่องยังถูกวาดครบ
TileBounds padTileBounds(
  TileBounds box,
  int zoom,
  int size, {
  double pixels = 8,
}) {
  final z = zoom < 0 ? 0 : zoom;
  final world = size * (1 << z).toDouble();
  final lngPad = pixels / world * 360.0;
  final latSpan = (box.north - box.south).abs();
  final latPad = pixels / size * latSpan;
  return TileBounds(
    west: box.west - lngPad,
    east: box.east + lngPad,
    south: box.south - latPad,
    north: box.north + latPad,
  );
}
