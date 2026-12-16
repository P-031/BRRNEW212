import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:brr/features/all_areas_map/data/area_parse_worker.dart';
import 'package:brr/features/all_areas_map/data/area_row.dart';
import 'package:brr/features/all_areas_map/data/area_tile_source.dart';
import 'package:brr/features/all_areas_map/utils/polygon_helper.dart';

Map<String, dynamic> _area({
  required int id,
  required List<List<double>> ring,
  int zoneId = 7,
  int plant = 1,
  String areaSts = '1',
}) => {
  'id': id,
  'land_no': 'L-$id',
  'name': 'แปลง $id',
  'area_amt': '12.5',
  'approveSts': 'A',
  'areaSts': areaSts,
  'coordinates': [
    for (final p in ring) {'lat': p[0], 'lng': p[1]},
  ],
  'farmer': {'fullname': 'สมชาย ใจดี', 'code': 'F$id'},
  'zone': {'id': zoneId, 'name': 'เขต $zoneId'},
  'mainPlantCategory': {'id': plant, 'name': 'อ้อยปลูก'},
  'status': {'name': 'อนุมัติ'},
};

const _square = [
  [15.0, 103.0],
  [15.0, 103.01],
  [15.01, 103.01],
  [15.01, 103.0],
];

void main() {
  group('AreaFilter', () {
    test('ปีอย่างเดียว', () {
      final sql = const AreaFilter(year: '11').toSql();
      expect(sql.where, 'year = ?');
      expect(sql.args, ['11']);
    });

    test('ครบทุกตัวกรอง + escape LIKE', () {
      final sql = const AreaFilter(
        year: '11',
        zoneId: '7',
        approveSts: 'A',
        mainPlantCategory: '2',
        search: ' 50%_X ',
      ).toSql();
      expect(sql.where, contains('zone_id = ?'));
      expect(sql.where, contains('approve_sts = ?'));
      expect(sql.where, contains('main_plant_id = ?'));
      expect(sql.where, contains('search_text LIKE ?'));
      expect(sql.args, ['11', '7', 'A', 2, '%50\\%\\_x%']);
    });

    test('key เปลี่ยนตามตัวกรอง', () {
      expect(
        const AreaFilter(year: '1').key,
        isNot(const AreaFilter(year: '1', zoneId: '2').key),
      );
    });
  });

  group('areaRowFromJson / areaFromRow', () {
    test('กรอบ เขต ค้นหา และพิกัดไปกลับครบ', () {
      final row = areaRowFromJson(
        _area(id: 5, ring: _square),
        year: '11',
        gen: 99,
      )!;
      expect(row['id'], '5');
      expect(row['year'], '11');
      expect(row['zone_id'], '7');
      expect(row['min_lat'], 15.0);
      expect(row['max_lat'], 15.01);
      expect(row['min_lng'], 103.0);
      expect(row['max_lng'], 103.01);
      expect(row['sync_gen'], 99);
      expect(row['search_text'], contains('l-5'));
      expect(row['search_text'], contains('สมชาย'));
      expect(row['ring'], isA<Uint8List>());

      final area = areaFromRow(row);
      expect(area.id, '5');
      expect(area.landNo, 'L-5');
      expect(area.farmerName, 'สมชาย ใจดี');
      expect(area.points.length, 4);
      expect(area.points[2].lat, closeTo(15.01, 1e-6));
      expect(area.mainPlantCategoryId, 1);
      expect(area.areaAmt, 12.5);
    });

    test('ไม่มี id ข้าม', () {
      final json = _area(id: 1, ring: _square)..remove('id');
      expect(areaRowFromJson(json, year: '1', gen: 1), isNull);
    });

    test('ไม่มีเขตใน JSON ใช้เขตที่ขอ', () {
      final json = _area(id: 1, ring: _square)..remove('zone');
      final row = areaRowFromJson(json, year: '1', gen: 1, zoneId: '42')!;
      expect(row['zone_id'], '42');
    });
  });

  test('parseAreaPage อ่าน meta และแถว', () {
    final body = {
      'data': [_area(id: 1, ring: _square), _area(id: 2, ring: _square)],
      'meta': {'current_page': 2, 'last_page': 9, 'total': 1750},
    };
    final page = parseAreaPage(
      AreaPageJob(
        bytes: Uint8List.fromList(utf8.encode(jsonEncode(body))),
        year: '11',
        gen: 1,
        page: 2,
      ),
    );
    expect(page.rows.length, 2);
    expect(page.page, 2);
    expect(page.lastPage, 9);
    expect(page.total, 1750);
  });

  test(
    'AreaParseWorker แปลงหลายหน้าพร้อมกันใน isolate เดียว + ส่ง error กลับ',
    () async {
      AreaPageJob job(int page, String body) => AreaPageJob(
        bytes: Uint8List.fromList(utf8.encode(body)),
        year: '11',
        gen: 1,
        page: page,
      );
      final body = jsonEncode({
        'data': [_area(id: 1, ring: _square)],
        'meta': {'current_page': 1, 'last_page': 1, 'total': 1},
      });
      final pages = await Future.wait([
        for (var i = 1; i <= 3; i++) AreaParseWorker.parse(job(i, body)),
      ]);
      expect(pages.map((p) => p.rows.length), [1, 1, 1]);
      await expectLater(
        AreaParseWorker.parse(job(1, '<html>')),
        throwsFormatException,
      );
      AreaParseWorker.close();
    },
  );

  test('parseAreaPage ข้อมูลเสีย = FormatException', () {
    expect(
      () => parseAreaPage(
        AreaPageJob(
          bytes: Uint8List.fromList(utf8.encode('<html>')),
          year: '1',
          gen: 1,
          page: 1,
        ),
      ),
      throwsFormatException,
    );
  });

  group('pickAreaAt', () {
    final big = areaRowFromJson(
      _area(id: 1, ring: _square),
      year: '1',
      gen: 1,
    )!;
    final small = areaRowFromJson(
      _area(
        id: 2,
        ring: const [
          [15.004, 103.004],
          [15.004, 103.006],
          [15.006, 103.006],
          [15.006, 103.004],
        ],
      ),
      year: '1',
      gen: 1,
    )!;

    test('ทับกันเลือกแปลงเล็กกว่า', () {
      expect(pickAreaAt([big, small], 15.005, 103.005), '2');
    });

    test('จุดในแปลงใหญ่อย่างเดียว', () {
      expect(pickAreaAt([big, small], 15.001, 103.001), '1');
    });

    test('นอกแปลง ไม่มีระยะเผื่อ = ไม่เลือก', () {
      expect(pickAreaAt([big], 15.02, 103.0), isNull);
    });

    test('นอกแปลงแต่อยู่ในระยะเผื่อ (ซูมไกล)', () {
      expect(pickAreaAt([big], 15.0105, 103.005, tolerance: 0.001), '1');
      expect(pickAreaAt([big], 15.05, 103.005, tolerance: 0.001), isNull);
    });
  });

  test('ระยะจิ้มเล็กลงเมื่อซูมเข้า', () {
    final far = tapToleranceDegrees(10);
    final near = tapToleranceDegrees(16);
    expect(far, greaterThan(near));
    expect(far, closeTo(12 * 360 / (256 * 1024), 1e-12));
  });

  test('ช่องตารางซูมไกล: เล็กลงเมื่อซูมเข้า + กลุ่มสีกลับเป็น AreaFill', () {
    final z9 = areaGridCell(9, 15);
    final z11 = areaGridCell(11, 15);
    expect(z9.lng, closeTo(4 * z11.lng, 1e-12));
    expect(z9.lat, lessThan(z9.lng));
    expect(areaFillOfClass(0), AreaFill.special);
    expect(areaFillOfClass(1), AreaFill.planted);
    expect(areaFillOfClass(2), AreaFill.ratoon);
    expect(areaFillOfClass(9), AreaFill.other);
  });

  test('AreaPageRows.withTiming เก็บเวลาไว้ log', () {
    const page = AreaPageRows(rows: [], page: 1, lastPage: 2, total: 3);
    final timed = page.withTiming(fetchMs: 1500, parseMs: 80);
    expect(timed.fetchMs, 1500);
    expect(timed.parseMs, 80);
    expect(timed.lastPage, 2);
  });

  test('เส้นขอบตามซูม + สีตามสถานะ', () {
    expect(areaStrokeWidth(10), 0);
    expect(areaStrokeWidth(13), 2.0);
    expect(areaStrokeWidth(16), 4.0);
    expect(areaFillOf(areaSts: '6', mainPlantCategoryId: 1), AreaFill.special);
    expect(areaFillOf(areaSts: '1', mainPlantCategoryId: 2), AreaFill.ratoon);
    expect(areaFillColor(AreaFill.planted).a, closeTo(0x80 / 255, 0.01));
  });
}
