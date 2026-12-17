import 'dart:convert';

import 'dart:async';

import 'package:sqflite/sqflite.dart';

import 'package:brr/features/all_areas_map/data/area_row.dart';

/// สำเนาแปลงทั้งหมดจาก API เครื่องพี่เลี้ยง (นักส่งเสริมต้องเห็นทุกแปลง)
/// ไฟล์แยกจาก plots_*.db ของแผนที่หลัก — ไม่แตะ migration ของ PlotDb
/// แถวละหนึ่งแปลงต่อปีการผลิต: พิกัดไบนารี + กรอบสี่เหลี่ยมไว้ค้นด้วย index
class AreaDb {
  AreaDb._(this._db);
  final Database _db;

  static Future<AreaDb>? _opening;

  static const _createAreaSql = '''
    CREATE TABLE area(
      id TEXT NOT NULL,
      year TEXT NOT NULL,
      zone_id TEXT,
      land_no TEXT,
      name TEXT,
      farmer_name TEXT,
      farmer_code TEXT,
      zone_name TEXT,
      approve_sts TEXT,
      approve_name TEXT,
      area_sts TEXT,
      main_plant_id INTEGER,
      main_plant_name TEXT,
      plant_name TEXT,
      area_amt REAL,
      yield_amt REAL,
      center_lat REAL,
      center_lng REAL,
      min_lat REAL,
      max_lat REAL,
      min_lng REAL,
      max_lng REAL,
      ring BLOB,
      search_text TEXT,
      sync_gen INTEGER NOT NULL DEFAULT 0,
      PRIMARY KEY(year, id)
    )
  ''';

  static Future<void> _createIndexes(DatabaseExecutor db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS area_bbox ON area(year, min_lng, max_lng, min_lat, max_lat)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS area_zone ON area(year, zone_id)',
    );
  }

  /// เปิดครั้งเดียวแล้วใช้ handle ร่วมกัน (ตามแบบ PlotDb.open)
  static Future<AreaDb> open() async {
    final cached = _opening;
    if (cached != null) {
      try {
        final live = await cached;
        if (live._db.isOpen) return live;
      } catch (_) {}
      if (identical(_opening, cached)) _opening = null;
    }
    final opening = _openFile();
    _opening = opening;
    try {
      return await opening;
    } catch (_) {
      if (identical(_opening, opening)) _opening = null;
      rethrow;
    }
  }

  static Future<AreaDb> _openFile() async {
    final dir = await getDatabasesPath();
    final db = await openDatabase(
      '$dir/all_areas.db',
      version: 2,
      // WAL + synchronous=NORMAL: commit ทีละหน้าไม่ต้อง fsync หนักทุกครั้ง
      onConfigure: (db) async {
        try {
          await db.rawQuery('PRAGMA journal_mode=WAL');
          await db.execute('PRAGMA synchronous=NORMAL');
          // checkpoint ห่างขึ้น (~16 MB) — ไม่ให้ไปเกิดกลางการโหลดบ่อย ๆ
          await db.rawQuery('PRAGMA wal_autocheckpoint=4000');
        } catch (_) {}
      },
      onCreate: (db, _) async {
        await db.execute(_createAreaSql);
        await _createIndexes(db);
        await db.execute('CREATE TABLE meta(k TEXT PRIMARY KEY, v TEXT)');
        await db.execute(
          'ALTER TABLE area ADD COLUMN local_only INTEGER NOT NULL DEFAULT 0',
        );
      },
      onUpgrade: (db, pldversion, _) async {
        if (pldversion < 2) {
          await db.execute(
            'ALTER TABLE area ADD COLUMN local_only INTEGER NOT NULL DEFAULT 0',
          );
        }
      },
    );
    return AreaDb._(db);
  }

  Future<void> upsert(List<Map<String, Object?>> rows) async {
    if (rows.isEmpty) return;
    await _db.transaction((txn) async {
      final batch = txn.batch();
      for (final row in rows) {
        batch.insert('area', row, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await batch.commit(noResult: true);
    });
  }

  /// ลบแปลงที่เซิร์ฟเวอร์ไม่ส่งมาแล้วในรอบโหลดครบ (ถูกลบ/ย้ายไปแล้ว)
  /// เรียกเฉพาะตอนโหลดครบทุกหน้า — โหลดค้างกลางทางห้ามเรียก
  Future<int> deleteStale({
    required String year,
    String? zoneId,
    required int gen,
  }) {
    if (zoneId == null || zoneId.isEmpty) {
      return _db.delete(
        'area',
        where: 'year = ? AND sync_gen < ? AND local_only = 0',
        whereArgs: [year, gen],
      );
    }
    return _db.delete(
      'area',
      where: 'year = ? AND zone_id = ? AND sync_gen < ? AND local_only = 0',
      whereArgs: [year, zoneId, gen],
    );
  }

  Future<int> count(AreaFilter filter) async {
    final sql = filter.toSql();
    return Sqflite.firstIntValue(
          await _db.rawQuery(
            'SELECT COUNT(*) FROM area WHERE ${sql.where}',
            sql.args,
          ),
        ) ??
        0;
  }

  /// แปลงที่กรอบตัดกับกรอบที่ขอ (ใช้ index area_bbox)
  /// แบ่งหน้าด้วย rowid ([afterRowId]) — ไม่เพี้ยนแม้กำลังซิงก์เขียนแถวใหม่
  Future<List<Map<String, Object?>>> queryBox(
    AreaFilter filter,
    double w,
    double s,
    double e,
    double n, {
    List<String>? columns,
    int? limit,
    int afterRowId = 0,
  }) {
    final sql = filter.toSql();
    return _db.query(
      'area',
      columns: columns,
      where:
          '${sql.where} AND max_lng >= ? AND min_lng <= ? AND max_lat >= ? AND min_lat <= ? AND rowid > ?',
      whereArgs: [...sql.args, w, e, s, n, afterRowId],
      orderBy: 'rowid',
      limit: limit,
    );
  }

  /// ซูมไกล: รวมแปลงเป็นช่องตารางเล็ก ๆ (ขนาด [cellLng]×[cellLat] องศา) ใน SQLite
  /// คืนแถวละช่อง + กลุ่มสี (0 พิเศษ, 1 ปลูกใหม่, 2 ตอ, 3 อื่น ๆ — ช่องเดียวกันเอาพิเศษก่อน)
  /// แทนการส่งแปลงหลายหมื่นแถวข้าม platform channel มาวาดทีละแปลง
  Future<List<Map<String, Object?>>> gridCells(
    AreaFilter filter,
    double w,
    double s,
    double e,
    double n, {
    required double cellLng,
    required double cellLat,
  }) {
    final sql = filter.toSql();
    return _db.rawQuery(
      'SELECT CAST(((min_lng + max_lng) / 2.0) / ? AS INTEGER) AS gx, '
      'CAST(((min_lat + max_lat) / 2.0) / ? AS INTEGER) AS gy, '
      'MIN(CASE WHEN CAST(area_sts AS INTEGER) IN (5, 6, 7, 8) THEN 0 '
      'WHEN main_plant_id = 1 THEN 1 WHEN main_plant_id = 2 THEN 2 ELSE 3 END) AS cls '
      'FROM area WHERE ${sql.where} '
      'AND max_lng >= ? AND min_lng <= ? AND max_lat >= ? AND min_lat <= ? '
      'GROUP BY gx, gy',
      [cellLng, cellLat, ...sql.args, w, e, s, n],
    );
  }

  Future<({double w, double s, double e, double n})?> bounds(
    AreaFilter filter,
  ) async {
    final sql = filter.toSql();
    final rows = await _db.rawQuery(
      'SELECT MIN(min_lng) AS w, MIN(min_lat) AS s, MAX(max_lng) AS e, MAX(max_lat) AS n '
      'FROM area WHERE ${sql.where}',
      sql.args,
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    final w = (row['w'] as num?)?.toDouble();
    final s = (row['s'] as num?)?.toDouble();
    final e = (row['e'] as num?)?.toDouble();
    final n = (row['n'] as num?)?.toDouble();
    if (w == null || s == null || e == null || n == null) return null;
    return (w: w, s: s, e: e, n: n);
  }

  Future<Map<String, Object?>?> rowById(String year, String id) async {
    final rows = await _db.query(
      'area',
      where: 'year = ? AND id = ?',
      whereArgs: [year, id],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  /// ผลค้นหาตัวแรก — เรียงตามรหัสแปลง
  Future<Map<String, Object?>?> firstMatch(AreaFilter filter) async {
    final sql = filter.toSql();
    final rows = await _db.query(
      'area',
      where: sql.where,
      whereArgs: sql.args,
      orderBy: 'land_no',
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<List<(String, String)>> approveOptions(String year) async {
    final rows = await _db.rawQuery(
      'SELECT approve_sts AS k, MAX(approve_name) AS v FROM area '
      "WHERE year = ? AND approve_sts IS NOT NULL AND approve_sts != '' "
      'GROUP BY approve_sts ORDER BY approve_sts',
      [year],
    );
    return [
      for (final row in rows)
        (
          '${row['k']}',
          '${row['v'] ?? ''}'.isEmpty ? '${row['k']}' : '${row['v']}',
        ),
    ];
  }

  Future<List<(String, String)>> plantOptions(String year) async {
    final rows = await _db.rawQuery(
      'SELECT main_plant_id AS k, MAX(main_plant_name) AS v FROM area '
      'WHERE year = ? AND main_plant_id IS NOT NULL '
      'GROUP BY main_plant_id ORDER BY main_plant_id',
      [year],
    );
    return [
      for (final row in rows)
        (
          '${row['k']}',
          '${row['v'] ?? ''}'.isEmpty ? '${row['k']}' : '${row['v']}',
        ),
    ];
  }

  Future<String?> getMeta(String k) async {
    final r = await _db.query('meta', where: 'k = ?', whereArgs: [k]);
    return r.isEmpty ? null : r.first['v'] as String?;
  }

  Future<void> setMeta(String k, String v) => _db.insert('meta', {
    'k': k,
    'v': v,
  }, conflictAlgorithm: ConflictAlgorithm.replace);

  /// หา id ปีของ API พี่เลี้ยงจากชื่อปี เช่น "2569/70" (เก็บไว้ใน meta 'years')
  Future<String?> yearIdByName(String name) async {
    final raw = await getMeta('years');
    if (raw == null) return null;
    final list = jsonDecode(raw);
    if (list is! List) return null;
    for (final item in list) {
      if (item is Map && '${item['name']}' == name) return '${item['id']}';
    }
    return null;
  }

  /// ลบแปลงออกจาก cache ทุกปี (ใช้ตอนลบแปลง)
  Future<int> deleteById(String id) =>
      _db.delete('area', where: 'id = ?', whereArgs: [id]);
}
