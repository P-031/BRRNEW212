import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:latlong2/latlong.dart';

import 'package:brr/features/map/data/plot_tile_math.dart';

class PlotTileShape {
  const PlotTileShape({
    required this.points,
    required this.fill,
    required this.stroke,
    this.rootNo,
    this.centerLat,
    this.centerLng,
    this.dotLat,
    this.dotLng,
  });

  final List<LatLng> points;
  final ui.Color fill;
  final ui.Color stroke;
  final String? rootNo;
  final double? centerLat;
  final double? centerLng;
  final double? dotLat;
  final double? dotLng;
}

ui.Color plotFillForRisk(String type, {required bool showRisk}) {
  if (!showRisk || type.isEmpty) return const ui.Color(0x4D9C27B0);
  if (type.contains('ต่ำ') || type.contains('50')) {
    return const ui.Color(0x99FFEB3B);
  }
  if (type.contains('สูง') || type.contains('น้ำ')) {
    return const ui.Color(0x99FFCDD2);
  }
  if (type.contains('กลาง') || type.contains('แล้ง')) {
    return const ui.Color(0x99FFCC80);
  }
  return const ui.Color(0x99E0E0E0);
}

ui.Color plotStrokeForRisk(String type, {required bool showRisk}) {
  if (!showRisk || type.isEmpty) return const ui.Color(0xFF9C27B0);
  if (type.contains('ต่ำ') || type.contains('50')) {
    return const ui.Color(0xFF7A5C00);
  }
  if (type.contains('สูง') || type.contains('น้ำ')) {
    return const ui.Color(0xFFC62828);
  }
  if (type.contains('กลาง') || type.contains('แล้ง')) {
    return const ui.Color(0xFFBF4D00);
  }
  return const ui.Color(0xFF616161);
}

/// วาดขอบแปลงทุกใบในช่องลงรูปโปร่งใส แล้วเข้ารหัส PNG
Future<Uint8List?> paintPlotTile({
  required int tileX,
  required int tileY,
  required int zoom,
  required int size,
  required List<PlotTileShape> shapes,
  required bool showRoots,
  double? strokeWidth,
}) async {
  if (shapes.isEmpty) return null;
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  // ส่ง 0 = ระบายพื้นอย่างเดียว ไม่วาดเส้นขอบ (ซูมออกไกล แปลงเล็กมาก)
  final stroke = strokeWidth ?? (size >= 512 ? 4.0 : 2.5);

  for (final shape in shapes) {
    if (shape.points.length < 3) {
      final lat = shape.dotLat;
      final lng = shape.dotLng;
      if (lat == null || lng == null) continue;
      final xy = projectToTile(
        lat: lat,
        lng: lng,
        tileX: tileX,
        tileY: tileY,
        zoom: zoom,
        size: size,
      );
      canvas.drawRect(
        ui.Rect.fromLTWH(xy.x, xy.y, 1.4, 1.4),
        ui.Paint()..color = shape.fill,
      );
      continue;
    }
    final path = ui.Path();
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = -double.infinity;
    var maxY = -double.infinity;
    for (var i = 0; i < shape.points.length; i++) {
      final p = shape.points[i];
      final xy = projectToTile(
        lat: p.latitude,
        lng: p.longitude,
        tileX: tileX,
        tileY: tileY,
        zoom: zoom,
        size: size,
      );
      if (xy.x < minX) minX = xy.x;
      if (xy.y < minY) minY = xy.y;
      if (xy.x > maxX) maxX = xy.x;
      if (xy.y > maxY) maxY = xy.y;
      if (i == 0) {
        path.moveTo(xy.x, xy.y);
      } else {
        path.lineTo(xy.x, xy.y);
      }
    }
    path.close();
    // ซูมออกมาก แปลงเล็กกว่าหนึ่งพิกเซลยังต้องเห็นตำแหน่งจริง
    if ((maxX - minX) < 1.2 && (maxY - minY) < 1.2) {
      canvas.drawRect(
        ui.Rect.fromLTWH(minX, minY, 1.4, 1.4),
        ui.Paint()..color = shape.fill,
      );
    } else {
      canvas.drawPath(path, ui.Paint()..color = shape.fill);
      if (stroke > 0) {
        canvas.drawPath(
          path,
          ui.Paint()
            ..color = shape.stroke
            ..style = ui.PaintingStyle.stroke
            ..strokeWidth = stroke
            ..strokeJoin = ui.StrokeJoin.round,
        );
      }
    }

    final root = shape.rootNo;
    if (showRoots && zoom >= 15 && root != null && root.isNotEmpty) {
      final lat = shape.centerLat;
      final lng = shape.centerLng;
      if (lat == null || lng == null) continue;
      final c = projectToTile(
        lat: lat,
        lng: lng,
        tileX: tileX,
        tileY: tileY,
        zoom: zoom,
        size: size,
      );
      if (c.x < -8 || c.y < -8 || c.x > size + 8 || c.y > size + 8) continue;
      final builder =
          ui.ParagraphBuilder(
              ui.ParagraphStyle(
                fontSize: size >= 512 ? 22 : 12,
                fontWeight: ui.FontWeight.w700,
                fontFamily: 'Prompt',
                textAlign: ui.TextAlign.center,
              ),
            )
            ..pushStyle(
              ui.TextStyle(
                color: const ui.Color(0xFF000000),
                fontSize: size >= 512 ? 22 : 12,
                fontWeight: ui.FontWeight.w700,
                fontFamily: 'Prompt',
              ),
            )
            ..addText(root);
      final paragraph = builder.build()
        ..layout(ui.ParagraphConstraints(width: size.toDouble()));
      canvas.drawParagraph(
        paragraph,
        ui.Offset(c.x - size / 2, c.y - paragraph.height / 2),
      );
    }
  }

  final picture = recorder.endRecording();
  final image = await picture.toImage(size, size);
  try {
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    return bytes?.buffer.asUint8List();
  } finally {
    image.dispose();
    picture.dispose();
  }
}
