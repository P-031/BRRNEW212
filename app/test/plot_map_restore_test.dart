import 'package:flutter_test/flutter_test.dart';

import 'package:brr/features/all_areas_map/data/area_tile_source.dart';
import 'package:brr/features/map/data/parcel_service.dart';
import 'package:brr/features/map/data/plot_record.dart';
import 'package:brr/features/map/data/plot_tile_style.dart';
import 'package:brr/features/map/models/deleted_plot.dart';
import 'package:brr/features/map/models/parcel.dart';
import 'package:brr/features/map/viewmodels/deleted_plots_viewmodel.dart';

class _FakeService extends ParcelService {
  _FakeService({this.restoreError});

  final PlotRestoreException? restoreError;
  final restored = <String>[];

  @override
  Future<List<DeletedPlot>> fetchDeletedPlots({String? season}) async =>
      parseDeletedPlots({
        'items': [
          {'id': 'a', 'name': 'แปลง A', 'season': '2569/70', 'areaSqm': 3200},
          {'id': 'b', 'name': 'แปลง B', 'season': '2569/70', 'areaSqm': 1600},
        ],
      });

  @override
  Future<Parcel> restorePlot(String id) async {
    final error = restoreError;
    if (error != null) throw error;
    restored.add(id);
    return Parcel(id: id, name: 'x', points: const []);
  }
}

void main() {
  group('สีแผนที่เหมือนหน้าพี่เลี้ยง', () {
    test('ประเภทอ้อย → กลุ่มสี', () {
      expect(plotCaneClass('อ้อยปลูกใหม่'), 1);
      expect(plotCaneClass('ต้นฝน'), 1);
      expect(plotCaneClass('ปลายฝนขยาย'), 1);
      expect(plotCaneClass('ปลายฝนรื้อตอ'), 1);
      expect(plotCaneClass('ตอ1'), 2);
      expect(plotCaneClass('>ตอ3'), 2);
      expect(plotCaneClass('อ้อยตอ'), 2);
      expect(plotCaneClass(null), 3);
      expect(plotCaneClass('  '), 3);
      expect(plotCaneClass('อื่นๆ'), 3);
    });

    test('สีพื้นเท่าหน้าพี่เลี้ยง (เขียว/เหลือง/เทา โปร่ง 50%)', () {
      expect(plotFillForCane('ปลูก').toARGB32(), 0x804CAF50);
      expect(plotFillForCane('ตอ2').toARGB32(), 0x80FFEB3B);
      expect(plotFillForCane(null).toARGB32(), 0x80424242);
    });

    test('ขอบขาว 0/2/4 px ตามซูม และรวมเป็นตารางเมื่อซูม < 12', () {
      expect(areaStrokeWidth(11), 0);
      expect(areaStrokeWidth(13), 2);
      expect(areaStrokeWidth(16), 4);
      expect(areaShapeMinZoom, 12);
      expect(plotStrokeWhite.toARGB32(), 0xFFFFFFFF);
    });

    test('SQL จัดกลุ่มสีเรียงตามความสำคัญเหมือน Dart', () {
      expect(plotCaneClassSql, contains("LIKE '%รื้อตอ%' THEN 1"));
      expect(
        plotCaneClassSql.indexOf('รื้อตอ'),
        lessThan(plotCaneClassSql.indexOf("'%ตอ%'")),
      );
      expect(plotCaneClassSql, endsWith('ELSE 3 END'));
    });
  });

  group('ตัวกรองแผนที่ย้ายไปอยู่ใน SQL', () {
    test('ไม่มีตัวกรอง → 1 = 1', () {
      final f = plotFilterSql();
      expect(f.where, '1 = 1');
      expect(f.args, isEmpty);
    });

    test('ตัวกรองครบทุกช่อง สร้าง WHERE และ args ตามลำดับ', () {
      final f = plotFilterSql(
        filterYears: {'2569/70', null},
        zones: {'1'},
        caneTypes: {'ตอ1', 'ต้นฝน'},
        planted: {true},
        groups: {'กลุ่มบำรุง'},
      );
      expect(f.where, contains("TRIM(COALESCE(productionYear, '')) IN (?,?)"));
      expect(f.where, contains("COALESCE(zone, '') IN (?)"));
      expect(f.where, contains("COALESCE(caneType, '') IN (?,?)"));
      expect(f.where, contains("TRIM(COALESCE(caneType, '')) != ''"));
      expect(f.where, contains("COALESCE(caneGroup, '') IN (?)"));
      expect(f.args, ['2569/70', '', '1', 'ตอ1', 'ต้นฝน', 'กลุ่มบำรุง']);
    });

    test('ปลูก/ไม่ปลูกเลือกทั้งคู่ = ไม่กรอง (เหมือน plotRowMatchesFilters)', () {
      expect(plotFilterSql(planted: {true, false}).where, '1 = 1');
      final noType = <String, Object?>{'caneType': ''};
      expect(plotRowMatchesFilters(noType, planted: {true, false}), isTrue);
      expect(plotFilterSql(planted: {false}).where, contains("= ''"));
      expect(plotRowMatchesFilters(noType, planted: {false}), isTrue);
    });
  });

  group('กู้คืนแปลง (POST /plots/:plotId/restore)', () {
    test('409 PLOT_OVERLAP → ข้อความชัดเจน + ชื่อแปลงที่ทับ', () {
      final e = restoreErrorFrom(
        409,
        '{"error":"กู้คืนไม่ได้","code":"PLOT_OVERLAP","conflicts":['
        '{"own":true,"plotId":"p9","name":"แปลงนาย ก","overlapSqm":120,"overlapPercent":35.5},'
        '{"own":false,"overlapSqm":40,"overlapPercent":12}]}',
      );
      expect(e.statusCode, 409);
      expect(e.overlap, isTrue);
      expect(e.message, contains('มีแปลงอื่นวาดทับพื้นที่เดิม'));
      expect(e.message, contains('แปลงนาย ก (ทับ 35.5%)'));
      expect(e.message, contains('แปลงของชาวไร่รายอื่น (ทับ 12%)'));
    });

    test('403 / 404 / 500 มีข้อความไทยที่เข้าใจได้', () {
      expect(restoreErrorFrom(403, '{}').message, contains('เฉพาะเจ้าหน้าที่'));
      expect(restoreErrorFrom(404, '').message, contains('ไม่พบแปลง'));
      final e = restoreErrorFrom(500, '{"error":"ฐานข้อมูลล่ม"}');
      expect(e.message, 'กู้คืนแปลงไม่สำเร็จ: ฐานข้อมูลล่ม');
      expect(e.overlap, isFalse);
      expect(restoreErrorFrom(502, 'not json').message, contains('HTTP 502'));
    });

    test('อ่านรายการแปลงที่ถูกลบ (GET /plots/deleted)', () {
      final items = parseDeletedPlots({
        'items': [
          {
            'id': 'p1',
            'name': 'แปลงหนองกี่',
            'season': '2569/70',
            'areaSqm': 3200,
            'published': false,
            'farmer': {'id': 'f1', 'username': 'somchai', 'displayName': 'สมชาย'},
            'deletedAt': '2026-12-17T03:00:00.000Z',
            'deletedBy': 'f1',
            'version': 4,
          },
          {'name': 'ไม่มี id ถูกตัดทิ้ง'},
        ],
      });
      expect(items, hasLength(1));
      final p = items.single;
      expect(p.id, 'p1');
      expect(p.areaRai, 2);
      expect(p.published, isFalse);
      expect(p.farmerName, 'สมชาย');
      expect(p.deletedAt, isNotNull);
      expect(p.version, 4);
      expect(parseDeletedPlots(null), isEmpty);
    });

    test('410 แก้แปลงที่ถูกลบไปแล้ว → ข้อความสุภาพ', () {
      expect('${const PlotGoneException()}', contains('แปลงนี้ถูกลบไปแล้ว'));
    });

    test('กู้คืนสำเร็จ → เอาออกจากรายการ', () async {
      final service = _FakeService();
      final vm = DeletedPlotsViewModel(service);
      await vm.load();
      expect(vm.items, hasLength(2));
      final error = await vm.restore(vm.items.first);
      expect(error, isNull);
      expect(service.restored, ['a']);
      expect(vm.items.map((p) => p.id), ['b']);
      expect(vm.restoring, isFalse);
    });

    test('กู้คืนติด 409 → คืนข้อผิดพลาดให้หน้าจอ และรายการยังอยู่', () async {
      final vm = DeletedPlotsViewModel(
        _FakeService(
          restoreError: restoreErrorFrom(409, '{"code":"PLOT_OVERLAP"}'),
        ),
      );
      await vm.load();
      final error = await vm.restore(vm.items.first);
      expect(error?.overlap, isTrue);
      expect(vm.items, hasLength(2));
    });
  });
}
