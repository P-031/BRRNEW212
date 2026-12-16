import 'dart:typed_data';

import 'package:google_maps_flutter/google_maps_flutter.dart';

/// ส่งคำขอช่องแผนที่ต่อไปยัง ViewModel — ตัวนี้ไม่แตะฐานข้อมูลเอง
class PlotTileProvider implements TileProvider {
  PlotTileProvider(this.load);

  final Future<Uint8List?> Function(int x, int y, int zoom) load;

  @override
  Future<Tile> getTile(int x, int y, int? zoom) async {
    if (zoom == null || zoom < 0) return TileProvider.noTile;
    try {
      final bytes = await load(x, y, zoom);
      if (bytes == null || bytes.isEmpty) return TileProvider.noTile;
      return Tile(512, 512, bytes);
    } catch (_) {
      return TileProvider.noTile;
    }
  }
}
