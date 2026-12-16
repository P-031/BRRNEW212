import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:brr/core/utils/fuzzy_search.dart';
import 'package:brr/features/map/data/location_service.dart';
import 'package:brr/features/map/data/parcel_service.dart';
import 'package:brr/features/map/models/parcel.dart';
import 'package:brr/features/map/viewmodels/map_viewmodel.dart';

/// GPS ปลอม — ไม่แตะ platform channel ใน test
class _NoLocation extends LocationService {
  @override
  Future<LatLng?> currentPosition() async => null;
}

Parcel _square() => Parcel(
  id: 'p1',
  name: 'แปลง A',
  points: [
    LatLng(14.99, 103.11),
    LatLng(14.998, 103.11),
    LatLng(14.998, 103.12),
    LatLng(14.99, 103.12),
  ],
);

MapViewModel _vm({List<Parcel>? parcels}) => MapViewModel(
  service: ParcelService(null),
  location: _NoLocation(),
  initialParcels: parcels,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  group('Parcel.containsPoint', () {
    test('จุดในสี่เหลี่ยม = true, นอก = false', () {
      final p = _square();
      expect(p.containsPoint(const LatLng(14.994, 103.115)), isTrue);
      expect(p.containsPoint(const LatLng(15.5, 103.5)), isFalse);
      expect(p.containsPoint(const LatLng(14.98, 103.115)), isFalse);
      expect(p.containsPoint(const LatLng(14.994, 103.13)), isFalse);
    });

    test('polygon จุด < 3 = false เสมอ', () {
      final p = Parcel(id: 'x', name: '', points: [LatLng(1, 1)]);
      expect(p.containsPoint(const LatLng(1, 1)), isFalse);
    });
  });

  group('MapViewModel.coordQuery', () {
    test('parse "lat,lng" / "lat lng" ได้', () {
      final vm = _vm();
      vm.setSearchQuery('14.994, 103.115');
      expect(vm.coordQuery!.latitude, closeTo(14.994, 1e-9));
      expect(vm.coordQuery!.longitude, closeTo(103.115, 1e-9));
      vm.setSearchQuery('14.994 103.115');
      expect(vm.coordQuery, isNotNull);
      vm.dispose();
    });

    test('ข้อความธรรมดา/พิกัดเกินช่วง = null', () {
      final vm = _vm();
      vm.setSearchQuery('แปลง A');
      expect(vm.coordQuery, isNull);
      vm.setSearchQuery('200, 999');
      expect(vm.coordQuery, isNull);
      vm.setSearchQuery('');
      expect(vm.coordQuery, isNull);
      vm.dispose();
    });
  });

  group('แผนที่แปลงทั้งหมดไม่โชว์ร่าง', () {
    test('includeDrafts(false) ตัดร่างออกจากแปลงที่วาด', () {
      final draft = Parcel(
        id: 'd1',
        name: 'ร่าง',
        isDraft: true,
        points: [
          LatLng(14.99, 103.11),
          LatLng(14.998, 103.11),
          LatLng(14.998, 103.12),
          LatLng(14.99, 103.12),
        ],
      );
      final vm = _vm(parcels: [_square(), draft]);
      expect(vm.visibleParcels.map((p) => p.id), ['p1', 'd1']);
      vm.includeDrafts(false);
      expect(vm.visibleParcels.map((p) => p.id), ['p1']);
      vm.dispose();
    });
  });

  group('MapViewModel.parcelAt', () {
    test('คืนแปลงที่ครอบจุด / null ถ้าไม่มี', () {
      final vm = _vm(parcels: [_square()]);
      expect(vm.parcelAt(const LatLng(14.994, 103.115))?.id, 'p1');
      expect(vm.parcelAt(const LatLng(15.5, 103.5)), isNull);
      vm.dispose();
    });
  });

  group('remote suggestions (debounce → backend/mock)', () {
    test('พิมพ์แล้วหน่วง 450ms ยิง search — ผลนอก _parcels มาแสดง', () async {
      final vm = _vm(); // ไม่มีแปลงในเครื่อง — local search ว่างเปล่า
      vm.setSearchQuery('แปลงอ้อย A');
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(vm.searchSuggestions.map((p) => p.id), contains('p1'));
      vm.dispose();
    });

    test('ผลเก่าถูกทิ้งเมื่อพิมพ์ต่อระหว่างรอ', () async {
      final vm = _vm();
      vm.setSearchQuery('แปลงอ้อย A');
      vm.setSearchQuery('คำที่ไม่มีในระบบ');
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(vm.searchSuggestions, isEmpty);
      vm.dispose();
    });

    test('adoptSearchResult — ผล backend วาดบนแผนที่ได้ทันที', () {
      final vm = _vm();
      final p = Parcel(
        id: 'remote1',
        name: 'แปลงไกล',
        points: [LatLng(15, 103), LatLng(15.01, 103), LatLng(15.01, 103.01)],
      );
      vm.adoptSearchResult(p);
      expect(vm.parcels.map((x) => x.id), contains('remote1'));
      expect(vm.visibleParcels.map((x) => x.id), contains('remote1'));
      vm.dispose();
    });
  });

  group('_matchesSearch — ทนช่องว่าง/หลายคำ', () {
    test('พิมพ์มีเว้นวรรค เจอชื่อที่ไม่มีเว้นวรรค', () {
      final p = Parcel(
        id: 'w1',
        name: 'แปลงบ้านสะเดา',
        points: [LatLng(15, 103), LatLng(15.01, 103), LatLng(15, 103.01)],
      );
      final vm = _vm(parcels: [p]);
      vm.setSearchQuery('แปลง บ้าน');
      expect(vm.searchSuggestions.map((x) => x.id), contains('w1'));
      vm.dispose();
    });

    test('หลายคำ — ทุกคำต้องเจอ ไม่สนลำดับ', () {
      final p = Parcel(
        id: 'w2',
        name: 'แปลงอ้อย บ้านสะเดา #5569',
        owner: 'นางดาวดาว ใจดี',
        points: [LatLng(15, 103), LatLng(15.01, 103), LatLng(15, 103.01)],
      );
      final vm = _vm(parcels: [p]);
      vm.setSearchQuery('สะเดา ดาว');
      expect(vm.searchSuggestions.map((x) => x.id), contains('w2'));
      vm.setSearchQuery('สะเดา คำที่ไม่มี');
      expect(vm.searchSuggestions, isEmpty);
      vm.dispose();
    });

    test('ทนวรรณยุกต์ผิด — "อ่อย" เจอ "อ้อย"', () {
      final p = Parcel(
        id: 'w3',
        name: 'แปลงอ้อย บ้านสี่เหลี่ยม',
        points: [LatLng(15, 103), LatLng(15.01, 103), LatLng(15, 103.01)],
      );
      final vm = _vm(parcels: [p]);
      vm.setSearchQuery('แปลงอ่อยบ้านสี่เหลี่ยม');
      expect(vm.searchSuggestions.map((x) => x.id), contains('w3'));
      vm.dispose();
    });
  });

  group('thaiSearchVariants — variant เผื่อพิมพ์ผิดฝั่ง server', () {
    test('พิมพ์ติดกัน "แปลงบ" → มี "แปลง บ"', () {
      expect(thaiSearchVariants('แปลงบ'), contains('แปลง บ'));
    });

    test(
      'ผิดทั้งวรรณยุกต์+ช่องว่าง → "แปลงอ้อย บ้านสี่เหลี่ยม" ไม่โดน cap',
      () {
        expect(
          thaiSearchVariants('แปลงอ่อยบ้านสี่เหลี่ยม'),
          contains('แปลงอ้อย บ้านสี่เหลี่ยม'),
        );
      },
    );

    test('พิมพ์เผลอเว้น "แปลง บ้าน" → "แปลงบ้าน" มาก่อน', () {
      expect(thaiSearchVariants('แปลง บ้าน').first, 'แปลงบ้าน');
    });

    test('ไม่มีตัวเดิมใน list + ไม่เกิน cap', () {
      for (final q in ['แปลงบ', 'แปลงอ่อยบ้านสี่เหลี่ยม', 'ดาวดาว']) {
        final vs = thaiSearchVariants(q);
        expect(vs, isNot(contains(q)));
        expect(vs.length, lessThanOrEqualTo(14));
      }
    });
  });

  group('search history', () {
    test('recordSearch — คำใหม่ขึ้นหัว, dedupe, cap 5', () async {
      final vm = _vm();
      for (var i = 0; i < 7; i++) {
        vm.recordSearch('คำค้น $i');
      }
      vm.recordSearch('คำค้น 6'); // dedupe — ขึ้นหัวไม่ซ้ำ
      expect(vm.searchHistory.length, 5);
      expect(vm.searchHistory.first, 'คำค้น 6');
      expect(vm.searchHistory.toSet().length, 5);
      vm.dispose();
    });

    test('removeSearchHistoryItem ลบออก + persist รอบหน้า', () async {
      final vm = _vm();
      vm.recordSearch('ทดสอบลบ');
      vm.removeSearchHistoryItem('ทดสอบลบ');
      expect(vm.searchHistory, isNot(contains('ทดสอบลบ')));
      vm.dispose();
      // push/remove เป็น fire-and-forget ผ่าน write queue — รอ
      // queue drain ก่อน instance ใหม่อ่าน (mock prefs เร็วมาก)
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final vm2 = _vm();
      await vm2.loadSearchHistory();
      expect(vm2.searchHistory, isNot(contains('ทดสอบลบ')));
      vm2.dispose();
    });
  });
}
