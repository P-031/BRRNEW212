import 'package:flutter_test/flutter_test.dart';

import 'package:brr/features/map/models/activity_draft.dart';
import 'package:brr/features/map/models/fert_round.dart';
import 'package:brr/features/map/models/parcel_meta.dart';
import 'package:brr/features/map/models/plot_detail.dart';
import 'package:brr/features/map/models/saved_records.dart';
import 'package:brr/features/notifications/models/notification_item.dart';

void main() {
  group('FertRound', () {
    test('toJson ออก keys/format เดิม (date=yyyy-MM-dd, null-aware)', () {
      final j = FertRound(
        date: DateTime(2025, 3, 7),
        rate: '50',
        npk: '15-5-30',
        n: '15',
        p: '5',
        k: '30',
      ).toJson();
      expect(j['date'], '2025-03-07');
      expect(j['rate'], '50');
      expect(j['npk'], '15-5-30');
      expect(j['npkN'], '15');
      expect(j['npkP'], '5');
      expect(j['npkK'], '30');
    });

    test('toJson ข้าม field ที่ null (เดิมเขียนด้วย ? null-aware)', () {
      final j = FertRound(date: null, rate: null, npk: null).toJson();
      expect(j.containsKey('date'), isFalse);
      expect(j.containsKey('rate'), isFalse);
      expect(j.containsKey('npk'), isFalse);
    });

    test('fromJson parse ครบ + trim ค่าเหมือน view เดิม', () {
      final r = FertRound.fromJson({
        'date': '2025-03-07',
        'rate': ' 50 ',
        'npk': ' 15-5-30 ',
      });
      expect(r.date, DateTime(2025, 3, 7));
      expect(r.rate, '50');
      expect(r.npk, '15-5-30');
    });
  });

  group('ActivityDraft', () {
    Map<String, dynamic> base() => {
      'id': 'act-1',
      'photos': ['/p/1.jpg', '/p/2.jpg'],
      'submitStatus': 'sent',
      'detailPending': false,
      'createdAt': '2025-03-07T10:00:00Z',
      'plantedAt': '2025-03-01',
      'recordedBy': 'officer1',
      'recordedByRole': 'officer',
    };

    test('getter โครงสร้างอ่านครบ', () {
      final a = ActivityDraft(base());
      expect(a.id, 'act-1');
      expect(a.photos, ['/p/1.jpg', '/p/2.jpg']);
      expect(a.isSent, isTrue);
      expect(a.isPending, isFalse);
      expect(a.detailPending, isFalse);
      expect(a.plantedAt, '2025-03-01');
      expect(a.recordedBy, 'officer1');
      expect(a.recordedByRole, 'officer');
    });

    test('photoCount นับ photos จริงก่อนเสมอ (server count อาจ stale)', () {
      final a = ActivityDraft({
        'id': 'x',
        'photos': ['a.jpg'],
        'photoCount': 99,
      });
      expect(a.photoCount, 1);
    });

    test(
      'photoCount fallback photoCount ตอนไม่มีไฟล์ (record จากเครื่องอื่น)',
      () {
        final a = ActivityDraft({'id': 'x', 'photoCount': 3});
        expect(a.photoCount, 3);
        expect(ActivityDraft({'id': 'x'}).photoCount, 0);
      },
    );

    test('idOrNull เป็น null เมื่อไม่มี id (ไม่ใช่ string "null")', () {
      expect(ActivityDraft({}).idOrNull, isNull);
      expect(ActivityDraft({'id': ''}).idOrNull, isNull);
      // id ที่เป็น non-string ก็ได้ค่าครบ เหมือน '${raw['id']}' เดิม
      expect(ActivityDraft({'id': 7}).id, '7');
    });

    test('submitStatus ว่าง/ไม่มี → pending เหมือนเดิม', () {
      expect(ActivityDraft({}).submitStatus, 'pending');
      expect(ActivityDraft({'submitStatus': ' '}).submitStatus, 'pending');
      expect(ActivityDraft({'submitStatus': 'queued'}).isQueued, isTrue);
      expect(ActivityDraft({'submitStatus': 'failed'}).isFailed, isTrue);
    });

    test('fertilizerRounds parse + ข้าม entry ที่ไม่ใช่ map', () {
      final a = ActivityDraft({
        'fertilizerRounds': [
          {'date': '2025-03-07', 'rate': '50', 'npkN': '15'},
          'not-a-map',
          {'rate': '10'},
        ],
      });
      expect(a.fertilizerRounds.length, 2);
      expect(a.fertilizerRounds[0].rate, '50');
      expect(a.fertilizerRounds[0].n, '15');
      expect(a.fertilizerRounds[1].rate, '10');
      expect(ActivityDraft({}).fertilizerRounds, isEmpty);
    });

    test('str/boolOf — trim, ว่าง→null, ชนิดเสีย→null', () {
      final a = ActivityDraft({
        'name': '  hello  ',
        'empty': '   ',
        'mpiApplied': 'true', // ร่างเก่าเก็บเป็น string — ต้อง null
        'weedPresent': true,
      });
      expect(a.str('name'), 'hello');
      expect(a.str('empty'), isNull);
      expect(a.strOrEmpty('empty'), '');
      expect(a.boolOf('mpiApplied'), isNull);
      expect(a.boolOf('weedPresent'), isTrue);
    });
  });

  group('PlotDetail + FarmerInfo', () {
    Map<String, dynamic> base() => {
      'meta': {
        'caneType': 'อ้อยตอ',
        'photos': ['x.jpg'],
      },
      'area': {'rai': 10, 'ngan': 2, 'wa': 50.0, 'raiDecimal': 10.625},
      'farmer': {
        'username': 'f001',
        'id': 'cuid1',
        'displayName': 'สมชาย',
        'email': 'a@b.c',
        'phone': '081',
      },
      'variety': ' KK3 ',
      'status': 'ปลูกแล้ว',
      'imageUrl': 'https://x/y.jpg',
      'version': 4,
      'createdAt': '2025-03-01T08:00:00Z',
    };

    test('อ่านครบทุก field จาก payload จริง', () {
      final d = PlotDetail.of(base())!;
      expect(d.meta?.caneType, 'อ้อยตอ');
      expect(d.area?.raiDecimal, 10.625);
      expect(d.area?.label, '10 ไร่ 2 งาน 50 ตร.วา');
      expect(d.farmer?.username, 'f001');
      expect(d.farmer?.displayName, 'สมชาย');
      expect(d.farmer?.email, 'a@b.c');
      expect(d.farmer?.phone, '081');
      expect(d.variety, 'KK3'); // trim
      expect(d.status, 'ปลูกแล้ว');
      expect(d.photoUrl, 'https://x/y.jpg');
      expect(d.version, 4);
      expect(d.createdAt, DateTime.utc(2025, 3, 1, 8));
    });

    test('meta หาย/ชนิดเสีย → null ให้ caller fallback ไป p.meta', () {
      expect(PlotDetail.of({})?.meta, isNull);
      expect(PlotDetail.of({'meta': 'oops'})?.meta, isNull);
      // map ว่างถือว่ามี meta (เดิม ParcelMeta.of ก็ไม่ fallback)
      // — jsonDecode จริงได้ Map<String,dynamic> เสมอ
      expect(
        PlotDetail.of({'meta': <String, dynamic>{}})?.meta?.isEmpty,
        isTrue,
      );
    });

    test('photoUrl fallback photoUrl→imageUrl', () {
      expect(
        PlotDetail.of({'photoUrl': 'a.jpg', 'imageUrl': 'b.jpg'})?.photoUrl,
        'a.jpg',
      );
      expect(PlotDetail.of({'imageUrl': 'b.jpg'})?.photoUrl, 'b.jpg');
    });

    test('version ต้องเป็น int เท่านั้น (guard optimistic lock)', () {
      expect(PlotDetail.of({'version': '4'})?.version, isNull);
      expect(PlotDetail.of({'version': 4})?.version, 4);
    });

    test('farmer ไม่ใช่ map → null ไม่ throw', () {
      expect(PlotDetail.of({'farmer': 'x'})?.farmer, isNull);
    });

    test('of(null) → null', () {
      expect(PlotDetail.of(null), isNull);
    });
  });

  group('SavedRecords', () {
    test('ParcelConfirmRecord', () {
      final r = ParcelConfirmRecord({
        'targetYear': '2569',
        'status': 'ยืนยัน',
        'note': 'หมายเหตุ',
        'photos': ['a.jpg'],
      });
      expect(r.targetYear, '2569');
      expect(r.status, 'ยืนยัน');
      expect(r.note, 'หมายเหตุ');
      expect(r.photos, ['a.jpg']);
      expect(ParcelConfirmRecord({}).photos, isEmpty);
    });

    test('CutStatusRecord — code/status + date + ตัวเลข string', () {
      final r = CutStatusRecord({
        'statusCode': 'CUT_DONE',
        'status': 'ตัดแล้ว',
        'startDate': '2025-03-01',
        'endDate': '2025-03-10',
        'cutCaneTons': '120',
        'estimateTons': '150',
      });
      expect(r.statusCode, 'CUT_DONE');
      expect(r.status, 'ตัดแล้ว');
      expect(r.startDate, DateTime(2025, 3, 1));
      expect(r.endDate, DateTime(2025, 3, 10));
      expect(r.cutCaneTons, '120');
      expect(r.estimateTons, '150');
    });

    test('PlotProjectRecord — items list + choices map', () {
      final r = PlotProjectRecord({
        'items': ['ปุ๋ย', 'น้ำ'],
        'choices': {'ปุ๋ย': 'อินทรีย์'},
      });
      expect(r.items, ['ปุ๋ย', 'น้ำ']);
      expect(r.choices, {'ปุ๋ย': 'อินทรีย์'});
      expect(PlotProjectRecord({}).choices, isEmpty);
    });

    test('RiskPointRecord — severity parse int', () {
      final r = RiskPointRecord({
        'type': 'น้ำท่วม',
        'name': 'จุด A',
        'note': 'ด่วน',
        'severity': '3',
      });
      expect(r.type, 'น้ำท่วม');
      expect(r.severity, 3);
      expect(RiskPointRecord({'severity': 'x'}).severity, isNull);
    });

    test('FailedEditRecord — key + body + kind', () {
      final r = FailedEditRecord({
        'plotId': 'p1',
        'queuedAt': '2025-03-07T10:00:00Z',
        'failedAt': '2025-03-07T10:05:00Z',
        'plotName': 'แปลง A',
        'plotNo': '42',
        'status': 409,
        'detail': 'conflict',
        'kind': 'patch',
        'body': {'rootNo': '1', 'version': 4},
      });
      expect(r.key, 'p1|2025-03-07T10:00:00Z');
      expect(r.plotId, 'p1');
      expect(r.plotName, 'แปลง A');
      expect(r.plotNo, '42');
      expect(r.status, 409);
      expect(r.kind, 'patch');
      expect(r.body, {'rootNo': '1', 'version': 4});
      expect(FailedEditRecord({}).body, isNull);
    });
  });

  group('NotificationItem.fromJson', () {
    test('parse + unread เมื่อ read != true', () {
      final n = NotificationItem.fromJson({
        'title': 'แจ้งเตือน',
        'body': 'เนื้อหา',
        'createdAt': '2025-03-07T10:00:00Z',
        'read': true,
      });
      expect(n.title, 'แจ้งเตือน');
      expect(n.body, 'เนื้อหา');
      expect(n.time.isNotEmpty, isTrue);
      expect(n.unread, isFalse);
      expect(NotificationItem.fromJson({'read': false}).unread, isTrue);
      expect(NotificationItem.fromJson({}).unread, isTrue);
    });
  });

  group('ParcelMeta (ของเดิม — sanity)', () {
    test('str/strFirst/operator[]/photos', () {
      final m = ParcelMeta({
        'caneType': ' อ้อยตอ ',
        'a': '  ',
        'b': 'y',
        'photos': ['p1', 'p2'],
      });
      expect(m.str('caneType'), 'อ้อยตอ');
      expect(m.str('a'), isNull);
      expect(m['caneType'], ' อ้อยตอ '); // [] ดิบไม่ trim
      expect(m.photos, ['p1', 'p2']);
      expect(m.str('missing'), isNull);
    });
  });
}
