import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:brr/features/map/models/parcel.dart';
import 'package:brr/features/map/models/parcel_meta.dart';
import 'package:brr/features/map/views/measurement_save_view.dart';

Widget _form({Parcel? initial}) => MaterialApp(
  home: MeasurementSaveView(
    areaSquareMeters: 1600,
    officers: () async => const ['นายวิชัย ส่งเสริม'],
    farmers: () async => const [],
    options: () async =>
        const FormOptions(productionYears: ['2568/69', '2569/70', '2570/71']),
    isOfficer: false,
    initial: initial,
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  testWidgets('ฟอร์มบันทึก — ช่องปีเป็น picker จาก options backend', (
    tester,
  ) async {
    await tester.pumpWidget(_form());
    await tester.pumpAndSettle();

    // ยังไม่เลือก — โชว์ hint แตะเพื่อเลือก
    expect(find.text('ปีการผลิต'), findsWidgets);
    expect(find.text('แตะเพื่อเลือก'), findsWidgets);

    // เปิด picker → options จาก backend ขึ้นให้เลือก
    await tester.tap(find.text('แตะเพื่อเลือก').first);
    await tester.pumpAndSettle();
    expect(find.text('เลือกปีการผลิต'), findsOneWidget);
    expect(find.text('ชื่อ: 2569/70'), findsOneWidget);
    await tester.tap(find.text('ชื่อ: 2569/70'));
    await tester.pumpAndSettle();
    // เลือกแล้วช่องแสดงค่า ไม่ใช่ hint
    expect(find.text('2569/70'), findsOneWidget);
  });

  testWidgets('ร่างเก่าปี "2568" → normalize เป็น "2568/69"', (tester) async {
    final draft = Parcel(
      id: 'local-1',
      name: 'แปลงทดสอบ',
      points: const [
        LatLng(14.99, 103.11),
        LatLng(14.998, 103.11),
        LatLng(14.998, 103.12),
      ],
      productionYear: '2568',
      meta: const ParcelMeta({'productionYear': '2568'}),
      isDraft: true,
    );
    await tester.pumpWidget(_form(initial: draft));
    await tester.pumpAndSettle();

    // prefill normalize — picker แสดง format ใหม่ตรง options
    expect(find.text('2568/69'), findsOneWidget);
    expect(find.text('แปลงทดสอบ'), findsOneWidget);
  });
}
