import 'dart:convert';

import 'package:brr/features/all_areas_map/data/area_db.dart';
import 'package:brr/features/all_areas_map/data/local_plot_row.dart';
import 'package:brr/features/map/models/parcel.dart';

const _pendingKey = 'pendingLocalPlots';

Map<String, dynamic> _pendingJson(Parcel p) => {
  ...p.toJson(),
  'farmer': {'displayName': p.owner},
};

/// ใส่แปลงที่เพิ่งสร้าง/กู้คืนลง cache ของหน้าแปลงทั้งหมด (พลาดก็ไม่ทำให้การบันทึกล้ม)
/// ถ้ายังไม่รู้ id ปีของ API พี่เลี้ยง (ยังไม่เคยเปิดหน้านั้น) เก็บเข้าคิวไว้
/// แล้วเขียนตอนหน้านั้นโหลดรายชื่อปีเสร็จ ([flushPendingCreatedPlots]) — เดิม return เงียบ ๆ
Future<void> cacheCreatedPlot(Parcel p) async {
  // ร่าง/รออนุมัติ ยังไม่ขึ้นแผนที่
  if (p.isDraft || p.pendingApproval) {
    return;
  }
  final yearName = p.productionYear;
  if (yearName == null) {
    return;
  }
  try {
    final db = await AreaDb.open();
    final yearId = await db.yearIdByName(yearName);
    if (yearId == null) {
      await _queuePending(db, p);
      return;
    }
    final row = localPlotRow(p, yearId: yearId);
    if (row != null) {
      await db.upsert([row]);
    }
  } catch (_) {}
}

Future<List<Map<String, dynamic>>> _readPending(AreaDb db) async {
  final raw = await db.getMeta(_pendingKey);
  if (raw == null || raw.isEmpty) return [];
  try {
    final list = jsonDecode(raw);
    if (list is! List) return [];
    return [
      for (final item in list)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
  } catch (_) {
    return [];
  }
}

Future<void> _queuePending(AreaDb db, Parcel p) async {
  final list = await _readPending(db)
    ..removeWhere((j) => '${j['id']}' == p.id);
  list.add(_pendingJson(p));
  await db.setMeta(_pendingKey, jsonEncode(list));
}

/// เขียนแปลงที่ค้างคิว (รู้ id ปีแล้ว) — เรียกหลังหน้าแปลงทั้งหมดบันทึกรายชื่อปี
/// คืนจำนวนแปลงที่เขียนลง cache
Future<int> flushPendingCreatedPlots() async {
  try {
    final db = await AreaDb.open();
    final list = await _readPending(db);
    if (list.isEmpty) return 0;
    final left = <Map<String, dynamic>>[];
    final rows = <Map<String, Object?>>[];
    for (final j in list) {
      final p = Parcel.fromJson(j);
      final yearName = p.productionYear;
      final yearId = yearName == null ? null : await db.yearIdByName(yearName);
      if (yearId == null) {
        left.add(j);
        continue;
      }
      final row = localPlotRow(p, yearId: yearId);
      if (row != null) rows.add(row);
    }
    if (rows.isNotEmpty) await db.upsert(rows);
    await db.setMeta(_pendingKey, jsonEncode(left));
    return rows.length;
  } catch (_) {
    return 0;
  }
}

/// ลบแปลงออกจาก cache ของหน้าแปลงทั้งหมด (ใช้หลังลบแปลงสำเร็จ) — รวมคิวที่ค้างด้วย
Future<void> uncacheDeletedPlot(String id) async {
  try {
    final db = await AreaDb.open();
    await db.deleteById(id);
    final list = await _readPending(db);
    final before = list.length;
    list.removeWhere((j) => '${j['id']}' == id);
    if (list.length != before) await db.setMeta(_pendingKey, jsonEncode(list));
  } catch (_) {}
}
