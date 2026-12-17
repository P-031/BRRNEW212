import 'package:flutter/foundation.dart';

import 'package:brr/features/map/data/parcel_local_store.dart';
import 'package:brr/features/map/data/plot_cache_policy.dart';
import 'package:brr/features/map/data/plot_db.dart';
import 'package:brr/features/map/data/plot_record.dart';

/// write-through cache ของแผนที่แปลงทั้งหมด (plots_uid_season.db)
/// หลัง API สร้าง/แก้/ลบ/กู้คืนสำเร็จ เขียนผลลงเครื่องทันที แผนที่ไม่ต้องรอซิงก์รอบหน้า
/// พลาดก็ไม่ทำให้การบันทึกล้ม (ซิงก์รอบถัดไปตามมาแก้ให้เอง)
class PlotCacheWriter {
  PlotCacheWriter._();

  /// เขียนรายละเอียดแปลงจาก API (POST /plots, PATCH /plots/:id, POST /plots/:id/restore)
  /// - แปลงรออนุมัติ → ไม่ขึ้นแผนที่รวม (เอาออกถ้าเคยมี)
  /// - เขียนเฉพาะปีที่เครื่องนี้ซิงก์ไว้แล้ว (ไม่สร้างไฟล์ปีครึ่ง ๆ กลาง ๆ)
  /// - ถ้าแปลงย้ายปี เอาแถวเก่าออกจากไฟล์ปีอื่นด้วย
  /// คืน true เมื่อเขียนลงแผนที่จริง
  static Future<bool> upsertDetail(Map<String, dynamic> detail) async {
    final uid = ParcelLocalStore.userScope;
    if (uid == null) return false;
    final decision = writeThroughDecision(detail);
    final id = '${detail['id'] ?? ''}';
    try {
      switch (decision.action) {
        case PlotCacheAction.skip:
          return false;
        case PlotCacheAction.remove:
          await removePlot(id);
          return false;
        case PlotCacheAction.upsert:
          final season = decision.season!;
          final synced = await PlotDb.syncedSeasons(uid);
          for (final other in synced.keys) {
            if (other == season) continue;
            final db = await PlotDb.open(uid, other);
            await db.removeLive(id);
          }
          if (!synced.containsKey(season)) return false;
          final row = compactPlotRow(
            detail,
            id: id,
            updatedAt: detail['updatedAt']?.toString(),
          );
          final db = await PlotDb.open(uid, season);
          await db.upsertLive(row);
          return true;
      }
    } catch (e) {
      debugPrint('plot write-through failed: $e');
      return false;
    }
  }

  /// เอาแปลงออกจากทุกไฟล์ปีในเครื่อง (หลังลบ / แปลงถูกลบไปแล้ว 410)
  static Future<bool> removePlot(String id) async {
    final uid = ParcelLocalStore.userScope;
    if (uid == null || id.isEmpty) return false;
    var removed = false;
    try {
      final synced = await PlotDb.syncedSeasons(uid);
      for (final season in synced.keys) {
        final db = await PlotDb.open(uid, season);
        if (await db.removeLive(id)) removed = true;
      }
    } catch (e) {
      debugPrint('plot cache remove failed: $e');
    }
    return removed;
  }
}
