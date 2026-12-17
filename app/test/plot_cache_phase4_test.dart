import 'package:flutter_test/flutter_test.dart';

import 'package:brr/features/map/data/plot_cache_policy.dart';

/// จำลองตารางแปลงในเครื่องด้วย Map — ใช้แผนจาก planPageWrite ตามลำดับจริง
/// (ลบก่อน แล้วค่อย upsert) แบบเดียวกับ PlotDb.applyPage
Map<String, Map<String, Object?>> applyPlan(
  Map<String, Map<String, Object?>> table,
  PlotPagePlan plan,
) {
  final next = Map<String, Map<String, Object?>>.of(table);
  for (final id in plan.deletes) {
    next.remove(id);
  }
  for (final row in plan.upserts) {
    next['${row['id']}'] = row;
  }
  return next;
}

Map<String, Object?> row(String id, {String at = 't1', int v = 1, int? pending}) =>
    {'id': id, 'updatedAt': at, 'version': v, 'pendingApproval': ?pending};

void main() {
  group('ซิงก์ส่วนต่าง: ลบก่อนเขียน', () {
    test('แปลงที่เพิ่งถูกกู้คืน (อยู่ทั้ง deleted และ items) ต้องเหลืออยู่', () {
      final plan = planPageWrite([row('A', at: 't2', v: 3)], ['A']);
      expect(plan.deletes, ['A']);
      expect(plan.upserts.map((r) => r['id']), ['A']);
      final table = applyPlan({'A': row('A')}, plan);
      expect(table.containsKey('A'), isTrue);
      expect(table['A']!['version'], 3);
    });

    test('ลำดับเดิม (เขียนก่อนลบ) จะทำแปลงหาย — ยืนยันว่าแผนใหม่ไม่ใช่แบบนั้น', () {
      // แบบเดิม: insert แล้ว delete → แปลง A หาย
      final old = <String, Object?>{'A': row('A', v: 3)}..remove('A');
      expect(old.containsKey('A'), isFalse);
      final plan = planPageWrite([row('A', v: 3)], ['A', 'B']);
      final table = applyPlan({'A': row('A'), 'B': row('B')}, plan);
      expect(table.keys, ['A']);
    });

    test('แปลงรออนุมัติไม่ขึ้นแผนที่รวม และถ้าเคยมีให้ลบออก', () {
      final plan = planPageWrite([
        row('P', pending: 1),
        row('Q'),
      ], const []);
      expect(plan.deletes, ['P']);
      expect(plan.upserts.map((r) => r['id']), ['Q']);
      final table = applyPlan({'P': row('P')}, plan);
      expect(table.keys.toSet(), {'Q'});
    });

    test('id ว่างถูกข้าม และ id ลบซ้ำไม่ซ้ำในแผน', () {
      final plan = planPageWrite([
        {'id': ''},
        row('X', pending: 1),
      ], ['X', 'X', '']);
      expect(plan.deletes, ['X']);
      expect(plan.upserts, isEmpty);
    });

    test('ลายเซ็นแถวเท่ากัน = ไม่เปลี่ยน (ไม่ต้องล้างรูปช่อง)', () {
      expect(plotRowStamp(row('A', at: 't1', v: 2)), plotRowStamp(row('A', at: 't1', v: 2)));
      expect(plotRowStamp(row('A', at: 't1', v: 2)) == plotRowStamp(row('A', at: 't2', v: 2)), isFalse);
      expect(plotRowStamp(row('A', at: 't1', v: 2)) == plotRowStamp(row('A', at: 't1', v: 3)), isFalse);
    });

    test('ผลซิงก์ที่ไม่มีการเปลี่ยน → changed = false', () {
      expect(const PlotSyncResult(saved: 12, changes: 0).changed, isFalse);
      expect(const PlotSyncResult(saved: 12, changes: 1).changed, isTrue);
    });
  });

  group('write-through หลังสร้าง/แก้/กู้คืน', () {
    test('แปลงเผยแพร่แล้ว → upsert ลงไฟล์ปีของแปลง', () {
      final d = writeThroughDecision({'id': 'p1', 'season': '2569/70'});
      expect(d.action, PlotCacheAction.upsert);
      expect(d.season, '2569/70');
    });

    test('ไม่มี season ใช้ productionYear แทน', () {
      final d = writeThroughDecision({'id': 'p1', 'productionYear': '2568/69'});
      expect(d.action, PlotCacheAction.upsert);
      expect(d.season, '2568/69');
    });

    test('แปลงที่เกษตรกรสร้าง (รออนุมัติ) → ไม่ขึ้นแผนที่รวม', () {
      final d = writeThroughDecision({
        'id': 'p2',
        'season': '2569/70',
        'pendingApproval': true,
      });
      expect(d.action, PlotCacheAction.remove);
    });

    test('ไม่มี id หรือไม่มีปี → ข้าม', () {
      expect(writeThroughDecision({'season': '2569/70'}).action, PlotCacheAction.skip);
      expect(writeThroughDecision({'id': 'p3', 'season': ''}).action, PlotCacheAction.skip);
    });
  });

  group('cache หลายปี: ล้างปีเก่า (LRU + อายุ + งบพื้นที่)', () {
    final now = DateTime.utc(2026, 12, 17);
    SeasonFileInfo f(String s, int daysAgo, {int mb = 10}) => SeasonFileInfo(
      season: s,
      bytes: mb * 1024 * 1024,
      lastOpenedAt: now.subtract(Duration(days: daysAgo)),
    );

    test('ปีล่าสุด 2 ปีเก็บไว้เสมอ ปีเก่าไม่ได้เปิดเกิน 30 วันถูกลบ', () {
      final victims = pickSeasonsToEvict([
        f('2569/70', 100),
        f('2568/69', 100),
        f('2567/68', 40),
        f('2566/67', 5),
      ], keep: const {}, now: now);
      expect(victims, ['2567/68']);
    });

    test('ปีที่เลือกดูอยู่ (keep) ไม่ถูกลบแม้เก่า', () {
      final victims = pickSeasonsToEvict([
        f('2569/70', 1),
        f('2568/69', 1),
        f('2565/66', 90),
      ], keep: {'2565/66'}, now: now);
      expect(victims, isEmpty);
    });

    test('เกินงบพื้นที่ → ลบปีที่เปิดล่าสุดเก่าสุดก่อน', () {
      final victims = pickSeasonsToEvict(
        [
          f('2569/70', 1, mb: 100),
          f('2568/69', 1, mb: 100),
          f('2567/68', 20, mb: 100),
          f('2566/67', 3, mb: 100),
        ],
        keep: const {},
        now: now,
        maxBytes: 300 * 1024 * 1024,
      );
      expect(victims, ['2567/68']);
    });

    test('ไฟล์ที่ไม่รู้เวลาเปิดล่าสุด (และไม่ได้ป้องกัน) ถูกลบ', () {
      final victims = pickSeasonsToEvict([
        f('2569/70', 1),
        f('2568/69', 1),
        const SeasonFileInfo(season: '2560/61', bytes: 10),
      ], keep: const {}, now: now);
      expect(victims, ['2560/61']);
    });
  });
}
