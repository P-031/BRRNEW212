import 'dart:convert';

import 'package:brr/features/map/data/offline_filter_outline.dart';
import 'package:flutter_test/flutter_test.dart';

FilterDot dot(double lat, double lng, {String risk = ''}) => FilterDot(
  latitude: lat,
  longitude: lng,
  zone: '1',
  caneType: 'ข้ามแล้ง',
  caneGroup: 'กลุ่มตัด',
  risk: risk,
);

int ringsOf(List<({String type, List<List<OutlinePoint>> rings})> parts) =>
    parts.fold<int>(0, (n, part) => n + part.rings.length);

void main() {
  test('ไม่มีจุด ได้รูปว่าง', () {
    expect(mergeFilteredDots(dots: const [], radius: 0.003), isEmpty);
  });

  test('จุดเดียวได้วงปิดอย่างน้อย 3 มุม', () {
    final parts = mergeFilteredDots(dots: [dot(14.5, 102.5)], radius: 0.003);
    expect(ringsOf(parts), 1);
    expect(parts.single.rings.single.length, greaterThanOrEqualTo(3));
  });

  test('สองจุดใกล้กันหลอมเป็นวงเดียว', () {
    final parts = mergeFilteredDots(
      dots: [dot(14.5, 102.5), dot(14.501, 102.5)],
      radius: 0.003,
    );
    expect(ringsOf(parts), 1);
  });

  test('สองจุดห่างกันได้สองวง', () {
    final parts = mergeFilteredDots(
      dots: [dot(14.5, 102.5), dot(14.55, 102.5)],
      radius: 0.003,
    );
    expect(ringsOf(parts), 2);
  });

  test('สีจุดเสี่ยงคนละแบบไม่หลอมรวมกัน', () {
    final parts = mergeFilteredDots(
      dots: [
        dot(14.5, 102.5, risk: 'สูง'),
        dot(14.501, 102.5, risk: ''),
      ],
      radius: 0.003,
    );
    expect(parts.length, 2);
    expect(ringsOf(parts), 2);
  });

  test('ดัชนีเก็บแค่จุดกลางกับช่องกรอง', () {
    final raw = jsonEncode({
      'id': 'p1',
      'center': {'latitude': 14.2, 'longitude': 102.2},
      'meta': {'zone': '3', 'caneType': '', 'caneGroup': 'บำรุง'},
      'outline': [
        {'latitude': 0, 'longitude': 0},
        {'latitude': 1, 'longitude': 1},
      ],
    });
    final parsed = compactPlot(raw, {'p1': 'ต่ำ'});
    expect(parsed, isNotNull);
    expect(parsed!.zone, '3');
    expect(parsed.caneType, '');
    expect(parsed.caneGroup, 'บำรุง');
    expect(parsed.risk, 'ต่ำ');
    final again = decodeFilterIndex(encodeFilterIndex([parsed]));
    expect(again, isNotNull);
    expect(again!.single.latitude, closeTo(14.2, 1e-9));
    expect(again.single.caneGroup, 'บำรุง');
  });
}
