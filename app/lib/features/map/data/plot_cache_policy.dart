/// กติกา cache แปลงหลายปีแบบ "ฟังก์ชันล้วน" (ไม่แตะ SQLite / เน็ต)
/// แยกไว้ให้เทสได้ตรง ๆ โดยไม่ต้องล็อกอินหรือมีฐานข้อมูลจริง
library;

import 'package:flutter/foundation.dart';

/// แผนเขียนหนึ่งหน้าของ /plots/changes ลงตารางแปลง
/// ลำดับบังคับ: ลบ [deletes] ให้หมดก่อน แล้วค่อยเขียน [upserts]
/// (id เดียวกันอยู่ทั้งสองฝั่ง = เพิ่งถูกกู้คืน/แก้ใหม่ → ต้องเหลืออยู่)
class PlotPagePlan {
  const PlotPagePlan({required this.deletes, required this.upserts});

  final List<String> deletes;
  final List<Map<String, Object?>> upserts;
}

bool _isPending(Object? v) => v == 1 || v == true || v == '1';

/// จัดลำดับหน้าเดียว: ลบก่อนเขียนเสมอ และแปลงที่ยังรออนุมัติ
/// (pendingApproval) ไม่ขึ้นแผนที่รวม — ถ้าเคยมีในเครื่องให้ลบออก
PlotPagePlan planPageWrite(
  List<Map<String, Object?>> rows,
  List<String> deleted,
) {
  final deletes = <String>[];
  final seen = <String>{};
  void addDelete(String id) {
    if (id.isEmpty || !seen.add(id)) return;
    deletes.add(id);
  }

  for (final id in deleted) {
    addDelete(id);
  }
  final upserts = <Map<String, Object?>>[];
  for (final row in rows) {
    final id = '${row['id'] ?? ''}';
    if (id.isEmpty) continue;
    if (_isPending(row['pendingApproval'])) {
      addDelete(id);
      continue;
    }
    upserts.add(row);
  }
  return PlotPagePlan(deletes: deletes, upserts: upserts);
}

/// ลายเซ็นแถวไว้เทียบว่าแถวที่ซิงก์มาซ้ำ (ช่วงเผื่อเวลา) เปลี่ยนจริงไหม
String plotRowStamp(Map<String, Object?> row) =>
    '${row['updatedAt'] ?? ''}|${row['version'] ?? ''}';

/// ผลการซิงก์หนึ่งปี — [changes] = จำนวนแถวที่เปลี่ยนจริงในเครื่อง
/// (0 = ไม่ต้องล้างรูปช่องแผนที่)
class PlotSyncResult {
  const PlotSyncResult({
    required this.saved,
    required this.changes,
    this.elapsedMs = 0,
    this.fetchWaitMs = 0,
    this.dbMs = 0,
    this.pages = 0,
  });

  final int saved;
  final int changes;

  /// เวลาซิงก์ทั้งรอบ (ms)
  final int elapsedMs;

  /// เวลารอหน้าจากเน็ต/isolate รวม (ms) — หน้าที่ขอไว้ล่วงหน้าเสร็จแล้วจะแทบเป็น 0
  final int fetchWaitMs;

  /// เวลาเขียนลง SQLite รวม (ms)
  final int dbMs;

  /// จำนวนหน้าที่ดึงในรอบนี้
  final int pages;

  bool get changed => changes > 0;
}

/// สรุปเวลาซิงก์ลงเครื่องรอบล่าสุด — ให้แผนที่โชว์ป้ายเวลาเล็ก ๆ (ไม่เกี่ยวกับ API)
class PlotSyncTiming {
  const PlotSyncTiming({
    required this.rows,
    required this.elapsedMs,
    required this.running,
  });

  final int rows;
  final int elapsedMs;
  final bool running;
}

final plotSyncTiming = ValueNotifier<PlotSyncTiming?>(null);

String _commaNumber(int n) {
  final s = '$n';
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

/// เช่น "โหลด 12,000 แปลง · 3.2 วิ" / "ซิงก์ 40,000 แปลง · 8.4 วิ"
String plotSyncTimingLabel(PlotSyncTiming t) {
  final sec = (t.elapsedMs / 1000).toStringAsFixed(1);
  final verb = t.running ? 'โหลด' : 'ซิงก์';
  return '$verb ${_commaNumber(t.rows)} แปลง · $sec วิ';
}

/// สิ่งที่ต้องทำกับ cache หลัง API ตอบรายละเอียดแปลงกลับมา
enum PlotCacheAction { upsert, remove, skip }

/// write-through: แปลงที่เผยแพร่แล้ว → เขียนลงไฟล์ปีของมัน
/// แปลงรออนุมัติ → ห้ามขึ้นแผนที่รวม (เอาออกถ้ามี)
/// ไม่มี id / ไม่มีปี → ข้าม
({PlotCacheAction action, String? season}) writeThroughDecision(
  Map<String, dynamic> detail,
) {
  final id = '${detail['id'] ?? ''}'.trim();
  if (id.isEmpty) return (action: PlotCacheAction.skip, season: null);
  final rawSeason = detail['season'] ?? detail['productionYear'];
  final season = rawSeason == null ? null : '$rawSeason'.trim();
  if (detail['pendingApproval'] == true) {
    return (
      action: PlotCacheAction.remove,
      season: season == null || season.isEmpty ? null : season,
    );
  }
  if (season == null || season.isEmpty) {
    return (action: PlotCacheAction.skip, season: null);
  }
  return (action: PlotCacheAction.upsert, season: season);
}

/// ไฟล์ปีหนึ่งไฟล์ในเครื่อง (ใช้ตัดสินว่าจะล้างปีไหน)
class SeasonFileInfo {
  const SeasonFileInfo({
    required this.season,
    required this.bytes,
    this.lastOpenedAt,
  });

  final String season;
  final int bytes;
  final DateTime? lastOpenedAt;
}

/// เลือกปีที่ควรลบไฟล์ทิ้ง (LRU + อายุ + งบพื้นที่)
/// - เก็บเสมอ: [keep] (ปีที่เลือกดูอยู่/เพิ่งซิงก์) + ปีล่าสุด [keepNewest] ปีตามชื่อ
/// - ปีอื่นที่ไม่ได้เปิดเกิน [maxAge] → ลบ
/// - ถ้ารวมแล้วยังเกิน [maxBytes] → ลบปีที่เปิดล่าสุดเก่าสุดก่อน
List<String> pickSeasonsToEvict(
  List<SeasonFileInfo> files, {
  required Set<String> keep,
  required DateTime now,
  Duration maxAge = const Duration(days: 30),
  int maxBytes = 300 * 1024 * 1024,
  int keepNewest = 2,
}) {
  final byName = [for (final f in files) f.season]
    ..sort((a, b) => b.compareTo(a));
  final protected = {...keep, ...byName.take(keepNewest)};
  final victims = <String>[];
  final survivors = <SeasonFileInfo>[];
  for (final f in files) {
    if (protected.contains(f.season)) {
      survivors.add(f);
      continue;
    }
    final opened = f.lastOpenedAt;
    if (opened == null || now.difference(opened) > maxAge) {
      victims.add(f.season);
    } else {
      survivors.add(f);
    }
  }
  var total = survivors.fold<int>(0, (sum, f) => sum + f.bytes);
  if (total > maxBytes) {
    final epoch = DateTime.fromMillisecondsSinceEpoch(0);
    final candidates =
        survivors.where((f) => !protected.contains(f.season)).toList()
          ..sort(
            (a, b) =>
                (a.lastOpenedAt ?? epoch).compareTo(b.lastOpenedAt ?? epoch),
          );
    for (final f in candidates) {
      if (total <= maxBytes) break;
      victims.add(f.season);
      total -= f.bytes;
    }
  }
  return victims;
}
