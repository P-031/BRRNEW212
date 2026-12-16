import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:brr/features/map/data/location_service.dart';
import 'package:brr/features/map/data/parcel_local_store.dart';
import 'package:brr/features/map/data/parcel_service.dart';
import 'package:brr/features/map/models/parcel.dart';
import 'package:brr/features/map/viewmodels/drafts_viewmodel.dart';
import 'package:brr/features/map/viewmodels/map_viewmodel.dart';
import 'package:brr/features/map/views/drafts_view.dart';
import 'package:brr/features/map/widgets/parcel_info_sheet.dart';

/// GPS ปลอม — ไม่แตะ platform channel ใน test
class _NoLocation extends LocationService {
  @override
  Future<LatLng?> currentPosition() async => null;
}

const _pts = [
  LatLng(14.99, 103.11),
  LatLng(14.998, 103.11),
  LatLng(14.998, 103.12),
];

/// รันงาน async จริง (prefs/ไฟล์) นอก FakeAsync — zone ของ test ตาย
/// ตอน teardown ทำ future ที่ผูกกับมันค้าง ลากงานถัดไปหมด
Future<T?> _io<T>(WidgetTester t, Future<T> Function() op) => t.runAsync(op);

/// service mock + ร่าง 1 ใบในเครื่อง (prefs ปลอมของ test)
Future<ParcelService> _seeded(WidgetTester t) async {
  final s = ParcelService(null);
  await _io(
    t,
    () => s.createParcel(
      id: 'draft-1',
      name: 'แปลงทดสอบ',
      draft: true,
      points: _pts,
    ),
  );
  return s;
}

/// pump หลายเฟรมแทน pumpAndSettle — หน้าเหล่านี้มี SkeletonPulse/
/// spinner ที่ animate ไม่รู้จบ pumpAndSettle เลย timeout เสมอ
Future<void> _settle(WidgetTester tester, [int times = 10]) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // คิวเขียน prefs เป็น static ข้าม instance — เทสก่อนทิ้ง future
  // ค้างไว้ (zone ตายก่อนปลดคิว) รีเซ็ตให้ทุกเทสเริ่มคิวว่าง
  setUp(ParcelLocalStore.resetWriteQueueForTest);

  testWidgets('หน้าร่าง — โชว์ร่าง + ลบออกจากเครื่องได้', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final service = await _seeded(tester);
    final vm = DraftsViewModel(service);
    await tester.pumpWidget(MaterialApp(home: DraftsView(vm: vm)));
    // refresh ใน ctor เสี่ยงค้างที่ fake-zone _serialized — ยิงซ้ำ
    // ผ่าน runAsync ให้โหลดจบจริง
    await _io(tester, () => vm.refresh());
    await _settle(tester);
    expect(find.text('แปลงทดสอบ'), findsOneWidget);

    await tester.tap(find.widgetWithText(OutlinedButton, 'ลบ'));
    await _settle(tester);
    // หัว dialog เป็น Text.rich (ไอคอน WidgetSpan + ข้อความ) — find.text ตรงตัวไม่เจอ
    expect(find.textContaining('ลบฉบับร่าง'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'ลบ'));
    await _settle(tester);
    expect(find.text('แปลงทดสอบ'), findsNothing);
    expect(find.text('ยังไม่มีข้อมูลฉบับร่าง'), findsOneWidget);
    vm.dispose();
  });

  testWidgets('ยืนยันร่าง → stamp "ยืนยันแล้ว" แทนปุ่ม', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final service = await _seeded(tester);
    final vm = DraftsViewModel(service);
    await tester.pumpWidget(MaterialApp(home: DraftsView(vm: vm)));
    await _settle(tester);
    // confirm ระดับ VM ผ่าน runAsync — _serialized ผูก prefs เขียน
    // จริง รันใน fake zone เสี่ยงคิวค้าง
    final err = await _io(tester, () => vm.confirm(vm.drafts.first));
    expect(err, isNull);
    await _settle(tester);
    expect(find.text('ยืนยันแล้ว'), findsOneWidget);
    vm.dispose();
  });

  testWidgets('info sheet — เด้งขึ้นโชว์ชื่อแปลง + เมนูทางลัด', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final vm = MapViewModel(
      service: ParcelService(null),
      location: _NoLocation(),
    );
    final p = Parcel(
      id: 'p-info',
      name: 'แปลงทดสอบ',
      owner: 'นางดาวดาว',
      points: _pts,
    );
    final dvm = vm.detailVmFor(null, p);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: TextButton(
                onPressed: () => showParcelInfoSheet(ctx, vm: dvm),
                child: const Text('เปิด'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('เปิด'));
    await _settle(tester);
    expect(find.textContaining('แปลงทดสอบ'), findsWidgets);
    // เมนูอยู่ใต้ fold ของ ListView ใน sheet — เลื่อนลงให้ build ก่อน
    await tester.scrollUntilVisible(
      find.text('นำทาง'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('นำทาง'), findsOneWidget);
    dvm.dispose();
    vm.dispose();
  });
}
