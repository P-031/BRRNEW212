import 'package:flutter_test/flutter_test.dart';

import 'package:brr/features/map/data/plot_cache_policy.dart';

void main() {
  group('PlotSyncResult + ป้ายเวลาซิงก์เล็ก ๆ', () {
    test('ฟิลด์เวลาเป็นค่าเริ่มต้น 0 — ผู้เรียก/เทสต์เดิมไม่พัง', () {
      const r = PlotSyncResult(saved: 12, changes: 0);
      expect(r.elapsedMs, 0);
      expect(r.fetchWaitMs, 0);
      expect(r.dbMs, 0);
      expect(r.pages, 0);
      expect(r.changed, isFalse);
    });

    test('เก็บเวลาและจำนวนหน้าได้', () {
      const r = PlotSyncResult(
        saved: 40000,
        changes: 40000,
        elapsedMs: 8400,
        fetchWaitMs: 5100,
        dbMs: 3000,
        pages: 20,
      );
      expect(r.elapsedMs, 8400);
      expect(r.fetchWaitMs, 5100);
      expect(r.dbMs, 3000);
      expect(r.pages, 20);
      expect(r.changed, isTrue);
    });

    test('ป้ายเวลา: ระหว่างโหลดใช้ "โหลด" จบแล้วใช้ "ซิงก์" คั่นหลักพัน', () {
      expect(
        plotSyncTimingLabel(
          const PlotSyncTiming(rows: 12000, elapsedMs: 3200, running: true),
        ),
        'โหลด 12,000 แปลง · 3.2 วิ',
      );
      expect(
        plotSyncTimingLabel(
          const PlotSyncTiming(rows: 40000, elapsedMs: 8400, running: false),
        ),
        'ซิงก์ 40,000 แปลง · 8.4 วิ',
      );
      expect(
        plotSyncTimingLabel(
          const PlotSyncTiming(rows: 950, elapsedMs: 120, running: false),
        ),
        'ซิงก์ 950 แปลง · 0.1 วิ',
      );
      expect(
        plotSyncTimingLabel(
          const PlotSyncTiming(rows: 100000, elapsedMs: 9000, running: false),
        ),
        'ซิงก์ 100,000 แปลง · 9.0 วิ',
      );
    });
  });
}
