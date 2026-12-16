import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:brr/features/map/data/plot_record.dart';
import 'package:brr/features/map/data/plot_ring_codec.dart';
import 'package:brr/features/map/data/plot_tile_math.dart';

void main() {
  test('พิกัดไบนารีคืนค่าทศนิยม 6 ตำแหน่งชุดเดิม', () {
    final points = [
      const LatLng(14.983378, 102.962648),
      const LatLng(14.98362, 102.962773),
      const LatLng(14.983131, 102.962655),
    ];
    final decoded = decodeRing(encodeRing(points));
    expect(decoded, hasLength(3));
    for (var i = 0; i < points.length; i++) {
      expect(decoded[i].latitude, points[i].latitude);
      expect(decoded[i].longitude, points[i].longitude);
    }
  });

  test('แถวแบบกะทัดรัดเก็บขอบจากพิกัดชุดเดิมได้ครบ', () {
    final outline = [
      {'latitude': 14.983378, 'longitude': 102.962648},
      {'latitude': 14.98362, 'longitude': 102.962773},
      {'latitude': 14.983131, 'longitude': 102.962655},
      {'latitude': 14.983378, 'longitude': 102.962648},
    ];
    final row = compactPlotRow({
      'id': 'plot-1',
      'name': 'แปลงทดสอบ #12',
      'season': '2568',
      'center': {'latitude': 14.983378, 'longitude': 102.962648},
      'farmer': {
        'id': 'f1',
        'username': 'farmer1',
        'displayName': 'สมชาย',
        'phone': '0810000000',
      },
      'meta': {
        'productionYear': '2568',
        'zone': '1',
        'caneType': 'ปลูกใหม่',
        'caneGroup': 'กลุ่มบำรุง',
        'rootNo': '12',
        'soilNote': 'ดินร่วน',
      },
      'outline': outline,
      'updatedAt': '2026-12-01T00:00:00.000Z',
    });
    final parcel = parcelFromPlotRow(row);
    expect(parcel.id, 'plot-1');
    expect(parcel.productionYear, '2568');
    expect(parcel.meta?.zone, '1');
    expect(parcel.meta?.rootNo, '12');
    expect(parcel.meta?.str('soilNote'), 'ดินร่วน');
    expect(parcel.points, hasLength(4));
    expect(parcel.points.first.latitude, 14.983378);
    expect(parcel.points.first.longitude, 102.962648);
    expect(parcel.points[2].latitude, 14.983131);
    expect(parcel.points[2].longitude, 102.962655);
    expect(row['ring'], isNotNull);
    expect('${row['searchText']}', contains('สมชาย'));
    expect(row['farmerPhone'], '0810000000');
    expect(
      plotRowMatchesFilters(row, zones: {'1'}, caneTypes: {'ปลูกใหม่'}),
      isTrue,
    );
    expect(plotRowMatchesFilters(row, zones: {'2'}), isFalse);
  });

  test('จุดในแปลงและจุดนอกแปลงแยกได้', () {
    final ring = [
      const LatLng(14.0, 102.0),
      const LatLng(14.0, 102.2),
      const LatLng(14.2, 102.2),
      const LatLng(14.2, 102.0),
    ];
    expect(ringContains(ring, 14.1, 102.1), isTrue);
    expect(ringContains(ring, 15.0, 102.1), isFalse);
  });

  test('ช่องแผนที่ครอบพิกัดที่อยู่ในช่องนั้น', () {
    const lat = 14.995;
    const lng = 103.113;
    const zoom = 15;
    final n = 1 << zoom;
    final x = ((lng + 180) / 360 * n).floor();
    final latRad = lat * math.pi / 180;
    final y =
        ((1 - math.log(math.tan(latRad) + 1 / math.cos(latRad)) / math.pi) /
                2 *
                n)
            .floor();
    final box = tileBounds(x, y, zoom);
    expect(lng, greaterThanOrEqualTo(box.west));
    expect(lng, lessThanOrEqualTo(box.east));
    expect(lat, lessThanOrEqualTo(box.north + 1e-9));
    expect(lat, greaterThanOrEqualTo(box.south - 1e-9));

    final pixel = projectToTile(
      lat: lat,
      lng: lng,
      tileX: x,
      tileY: y,
      zoom: zoom,
      size: 256,
    );
    expect(pixel.x, inInclusiveRange(-1, 257));
    expect(pixel.y, inInclusiveRange(-1, 257));

    final padded = padTileBounds(box, zoom, 256);
    expect(padded.west, lessThan(box.west));
    expect(padded.east, greaterThan(box.east));
  });
}
