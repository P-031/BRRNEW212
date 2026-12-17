import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import 'package:brr/features/map/data/plot_cache_policy.dart';
import 'package:brr/features/map/data/plot_record.dart';

/// เวอร์ชันรูปแบบข้อมูลแปลงที่เก็บใน SQLite
/// 1 = สำเนาเดิม (backend ยังไม่ส่ง meta เช่น zone/caneType/caneGroup)
/// 2 = มี meta ครบ เก็บเป็น JSON ทั้งก้อน
/// 3 = พิกัดไบนารี + คอลัมน์ — สำเนาเวอร์ชัน 2 ย้ายในเครื่องได้โดยไม่ต้องโหลดใหม่
const plotPayloadVersion = '3';

/// แจ้งแผนที่ที่เปิดอยู่ว่าสำเนาในเครื่องถูกสลับชุดแล้ว
final plotStoreRevision = ValueNotifier<int>(0);

void bumpPlotStoreRevision() {
  plotStoreRevision.value++;
}

class PlotDb {
  PlotDb._(this._db, {this.uid, this.season});
  final Database _db;

  /// เจ้าของไฟล์/ปีของไฟล์ (null = เปิดจาก path ตรง ๆ เช่นตอนย้ายรูปแบบ)
  final String? uid;
  final String? season;

  // ---- รายการปีที่ซิงก์แล้ว จำไว้ในหน่วยความจำ ----
  // เดิม renderPlotTile เรียก syncedSeasons ทุกช่อง = list โฟลเดอร์ + เปิดไฟล์ทุกปี
  static final Map<String, Map<String, DateTime>> _syncedCache = {};
  static int _syncedGen = 0;

  /// ล้างรายการปีที่จำไว้ (เรียกเมื่อซิงก์จบ / ลบไฟล์ปี)
  static void forgetSyncedSeasons([String? uid]) {
    _syncedGen++;
    if (uid == null) {
      _syncedCache.clear();
    } else {
      _syncedCache.remove(uid);
    }
  }

  // เก็บ handle ต่อไฟล์ไว้ใช้ซ้ำ — เดิมเปิด/ปิดใหม่ทุกครั้งที่เลื่อนแผนที่
  static final Map<String, Future<PlotDb>> _cache = {};

  Future<void> _chain = Future.value();

  /// อ่าน/เขียนทีละงานต่อไฟล์ กันสลับตารางชนกับคำถามกรอบหรือการวาดช่อง
  Future<T> locked<T>(Future<T> Function() op) {
    final done = Completer<void>();
    final previous = _chain;
    _chain = done.future;
    return previous.then((_) => op()).whenComplete(done.complete);
  }

  /// หนึ่งไฟล์ต่อผู้ใช้ต่อปีการผลิต เช่น plots_uid_season.db
  static Future<PlotDb> open(String uid, String season) async {
    final path = await pathFor(uid, season);
    final key = _normPath(path);

    final cached = _cache[key];
    if (cached != null) {
      try {
        final live = await cached;
        if (live._db.isOpen) return live;
      } catch (_) {}
      if (identical(_cache[key], cached)) _cache.remove(key);
    }

    final opening = _openFile(path, uid: uid, season: season);
    _cache[key] = opening;
    try {
      return await opening;
    } catch (_) {
      if (identical(_cache[key], opening)) _cache.remove(key);
      rethrow;
    }
  }

  /// คีย์ cache ต้องตรงกับ f.path จาก Directory.list (Windows ใช้ \ และไม่สนตัวพิมพ์)
  /// ใช้เฉพาะเป็นคีย์ — ชื่อไฟล์จริงไม่ถูกแก้
  static String fileNameFor(String uid, String season) {
    final safe = season.replaceAll(RegExp(r'[^A-Za-z0-9ก-๙_-]'), '_');
    return 'plots_${uid}_$safe.db';
  }

  static Future<String> pathFor(String uid, String season) async =>
      '${await getDatabasesPath()}/${fileNameFor(uid, season)}';

  static String _normPath(String p) =>
      Platform.isWindows ? p.replaceAll('/', '\\').toLowerCase() : p;

  static Future<void> _createSeen(Database db) =>
      db.execute('CREATE TABLE IF NOT EXISTS seen(id TEXT PRIMARY KEY)');

  static Future<void> _createIndexes(DatabaseExecutor db, String table) async {
    final suffix = table == 'plot' ? '' : '_$table';
    await db.execute(
      'CREATE INDEX IF NOT EXISTS plot_bbox$suffix ON $table(minLng, maxLng, minLat, maxLat)',
    );
    // ซิงก์ส่วนต่างเทียบ updatedAt / ตัวกรองบนแผนที่อ่านตามปี
    await db.execute(
      'CREATE INDEX IF NOT EXISTS plot_updated$suffix ON $table(updatedAt, id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS plot_season$suffix ON $table(season)',
    );
  }

  static Future<PlotDb> _openFile(
    String path, {
    String? uid,
    String? season,
  }) async {
    final db = await openDatabase(
      path,
      version: 2,
      // WAL + synchronous=NORMAL เหมือน all_areas.db — แผนที่อ่านได้ระหว่างซิงก์เขียน
      // และ commit ทีละหน้าไม่ต้อง fsync หนักทุกครั้ง
      onConfigure: (db) async {
        try {
          await db.rawQuery('PRAGMA journal_mode=WAL');
          await db.execute('PRAGMA synchronous=NORMAL');
          // ตารางชั่วคราว/เรียงลำดับในแรม และ cache ~16 MB (ปลอดภัยบนเครื่องแรมน้อย)
          await db.execute('PRAGMA temp_store=MEMORY');
          await db.execute('PRAGMA cache_size=-16000');
        } catch (_) {}
      },
      onCreate: (db, _) async {
        await db.execute(createPlotTableSql('plot'));
        await _createIndexes(db, 'plot');
        await db.execute('CREATE TABLE meta(k TEXT PRIMARY KEY, v TEXT)');
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) await _migrateToCompact(db);
      },
    );
    final handle = PlotDb._(db, uid: uid, season: season);
    await handle._ensureCompact();
    // ไฟล์ที่มีอยู่ก่อนรุ่นนี้ยังไม่มี index ใหม่ — CREATE IF NOT EXISTS ถูกมาก
    try {
      await _createIndexes(db, 'plot');
      // จำเวลาเปิดล่าสุด ใช้ตัดสินล้างปีเก่า (LRU)
      await handle.setMeta(
        'lastOpenedAt',
        DateTime.now().toUtc().toIso8601String(),
      );
    } catch (_) {}
    return handle;
  }

  Future<void> _ensureCompact() async {
    final info = await _db.rawQuery('PRAGMA table_info(plot)');
    final names = {for (final row in info) '${row['name']}'};
    if (names.contains('json') || !names.contains('ring')) {
      await _migrateToCompact(_db);
    }
    final version = await getMeta('payloadVersion');
    if (version == '2') {
      await setMeta('payloadVersion', plotPayloadVersion);
    }
  }

  static Future<void> _migrateToCompact(Database db) async {
    final info = await db.rawQuery('PRAGMA table_info(plot)');
    if (info.isEmpty) {
      await db.execute(createPlotTableSql('plot'));
      await _createIndexes(db, 'plot');
      return;
    }
    final names = {for (final row in info) '${row['name']}'};
    if (!names.contains('json')) {
      if (!names.contains('ring')) {
        await db.execute('DROP TABLE IF EXISTS plot');
        await db.execute(createPlotTableSql('plot'));
        await _createIndexes(db, 'plot');
      }
      return;
    }

    await db.execute('DROP TABLE IF EXISTS plot_compact');
    await db.execute(createPlotTableSql('plot_compact'));
    const page = 200;
    var offset = 0;
    while (true) {
      final rows = await db.query('plot', limit: page, offset: offset);
      if (rows.isEmpty) break;
      final batch = db.batch();
      for (final row in rows) {
        final raw = row['json'];
        if (raw is! String) continue;
        try {
          final decoded = jsonDecode(raw);
          if (decoded is! Map) continue;
          final box = _boxFromLegacy(row);
          batch.insert(
            'plot_compact',
            compactPlotRow(
              Map<String, dynamic>.from(decoded),
              id: '${row['id'] ?? decoded['id'] ?? ''}',
              updatedAt: row['updatedAt']?.toString(),
              box: box,
            ),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        } catch (_) {}
      }
      await batch.commit(noResult: true);
      if (rows.length < page) break;
      offset += page;
      await Future<void>.delayed(Duration.zero);
    }
    await db.execute('DROP TABLE plot');
    await db.execute('ALTER TABLE plot_compact RENAME TO plot');
    await _createIndexes(db, 'plot');
    await db.insert('meta', {
      'k': 'payloadVersion',
      'v': plotPayloadVersion,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static (double, double, double, double)? _boxFromLegacy(
    Map<String, Object?> row,
  ) {
    final w = (row['minLng'] as num?)?.toDouble();
    final s = (row['minLat'] as num?)?.toDouble();
    final e = (row['maxLng'] as num?)?.toDouble();
    final n = (row['maxLat'] as num?)?.toDouble();
    if (w == null || s == null || e == null || n == null) return null;
    return (w, s, e, n);
  }

  Future<void> insertRows(
    List<Map<String, Object?>> rows, {
    String table = 'plot',
  }) async {
    if (rows.isEmpty) return;
    await _db.transaction((txn) async {
      final batch = txn.batch();
      for (final row in rows) {
        batch.insert(table, row, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> deleteIds(List<String> ids, {String table = 'plot'}) async {
    if (ids.isEmpty) return;
    await _db.transaction((txn) async {
      final batch = txn.batch();
      for (final id in ids) {
        batch.delete(table, where: 'id = ?', whereArgs: [id]);
      }
      await batch.commit(noResult: true);
    });
  }

  /// เขียนหนึ่งหน้าของ /plots/changes ในทรานแซกชันเดียว:
  /// 1) ลบ id ใน deleted (และแปลงที่กลับไปรออนุมัติ) ก่อน
  /// 2) upsert แถวใหม่ (ข้อมูลใน items ใหม่กว่ารายการลบเสมอ)
  /// 3) จำ id ที่เห็น (ตอนโหลดทั้งปี) + บันทึก cursor ไปพร้อมกัน
  /// คืนจำนวนแถวที่เปลี่ยนจริง — [skipUnchanged] ข้ามแถวที่ updatedAt/version
  /// เท่าของเดิม (ช่วงเผื่อเวลาของเซิร์ฟเวอร์ส่งแถวเดิมซ้ำ) จะได้ไม่ล้างแผนที่เปล่า ๆ
  Future<int> applyPage(
    String table, {
    required List<Map<String, Object?>> rows,
    required List<String> deleted,
    bool markSeen = false,
    bool skipUnchanged = false,
    Map<String, String> meta = const {},
  }) async {
    final plan = planPageWrite(rows, deleted);
    if (markSeen) await _createSeen(_db);
    return _db.transaction((txn) async {
      var changes = 0;
      for (final id in plan.deletes) {
        changes += await txn.delete(table, where: 'id = ?', whereArgs: [id]);
      }
      var upserts = plan.upserts;
      if (skipUnchanged && upserts.isNotEmpty) {
        final known = <String, String>{};
        const chunk = 400;
        for (var i = 0; i < upserts.length; i += chunk) {
          final ids = [
            for (final r in upserts.skip(i).take(chunk)) '${r['id']}',
          ];
          final marks = List.filled(ids.length, '?').join(',');
          final found = await txn.rawQuery(
            'SELECT id, updatedAt, version FROM $table WHERE id IN ($marks)',
            ids,
          );
          for (final r in found) {
            known['${r['id']}'] = plotRowStamp(r);
          }
        }
        upserts = [
          for (final r in upserts)
            if (known['${r['id']}'] != plotRowStamp(r)) r,
        ];
      }
      final batch = txn.batch();
      for (final row in upserts) {
        batch.insert(table, row, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      if (markSeen) {
        for (final row in plan.upserts) {
          batch.insert('seen', {
            'id': row['id'],
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      }
      for (final e in meta.entries) {
        batch.insert('meta', {
          'k': e.key,
          'v': e.value,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await batch.commit(noResult: true);
      return changes + upserts.length;
    });
  }

  static Future<bool> _hasTable(DatabaseExecutor db, String name) async {
    final rows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
      [name],
    );
    return rows.isNotEmpty;
  }

  /// write-through หลัง API สร้าง/แก้/กู้คืนสำเร็จ — เขียนแถวจากเซิร์ฟเวอร์
  /// ลงตารางที่แผนที่อ่านทันที (ถ้ากำลังโหลดใหม่ทั้งปีลงตารางพักอยู่
  /// ก็เขียนลงตารางพัก + จำว่าเห็นแล้ว ไม่ให้การสลับตารางทับของใหม่ทิ้ง)
  /// แถวมี id/updatedAt/version จากเซิร์ฟเวอร์ — ซิงก์รอบหน้าทับด้วยค่าเดิม ไม่ซ้ำ
  Future<void> upsertLive(Map<String, Object?> row) async {
    await _db.transaction((txn) async {
      await txn.insert(
        'plot',
        row,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      if (await _hasTable(txn, 'plot_next')) {
        await txn.insert(
          'plot_next',
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        if (await _hasTable(txn, 'seen')) {
          await txn.insert('seen', {
            'id': row['id'],
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      }
    });
    await bumpGen();
  }

  /// write-through หลังลบ (soft delete) — เอาออกจากแผนที่ทันที
  /// คืน true ถ้ามีแถวถูกลบจริง (ไม่มีก็ไม่ล้างแผนที่)
  Future<bool> removeLive(String id) async {
    final removed = await _db.transaction((txn) async {
      var n = await txn.delete('plot', where: 'id = ?', whereArgs: [id]);
      if (await _hasTable(txn, 'plot_next')) {
        n += await txn.delete('plot_next', where: 'id = ?', whereArgs: [id]);
      }
      return n;
    });
    if (removed > 0) await bumpGen();
    return removed > 0;
  }

  /// จำ id ที่เซิร์ฟเวอร์ส่งมาระหว่างโหลดใหม่ทั้งปี
  Future<void> markSeen(List<String> ids) async {
    if (ids.isEmpty) return;
    await _createSeen(_db);
    await _db.transaction((txn) async {
      final batch = txn.batch();
      for (final id in ids) {
        batch.insert('seen', {
          'id': id,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> clearSeen() async {
    await _createSeen(_db);
    await _db.delete('seen');
  }

  /// ลบแปลงที่เซิร์ฟเวอร์ไม่ได้ส่งมาเลยในรอบโหลดใหม่ทั้งปี (ถูกลบ/ยกเลิกเผยแพร่ไปแล้ว)
  Future<int> deleteUnseen({String table = 'plot'}) async {
    await _createSeen(_db);
    return _db.delete(table, where: 'id NOT IN (SELECT id FROM seen)');
  }

  Future<String?> getMeta(String k) async {
    final r = await _db.query('meta', where: 'k = ?', whereArgs: [k]);
    return r.isEmpty ? null : r.first['v'] as String?;
  }

  Future<void> setMeta(String k, String v) async {
    await _db.insert('meta', {
      'k': k,
      'v': v,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    // รายการปีที่ซิงก์แล้วอ่านจาก season/syncedAt — เปลี่ยนแล้วต้องอ่านใหม่
    if (k == 'syncedAt' || k == 'season') forgetSyncedSeasons(uid);
  }

  Future<void> clearMeta(List<String> keys) async {
    if (keys.isEmpty) return;
    await _db.transaction((txn) async {
      final batch = txn.batch();
      for (final k in keys) {
        batch.delete('meta', where: 'k = ?', whereArgs: [k]);
      }
      await batch.commit(noResult: true);
    });
  }

  Future<int> count({String table = 'plot'}) async =>
      Sqflite.firstIntValue(
        await _db.rawQuery('SELECT COUNT(*) FROM $table'),
      ) ??
      0;

  Future<bool> hasStaging() async {
    final rows = await _db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'plot_next'",
    );
    return rows.isNotEmpty;
  }

  /// คัดลอกชุดที่ใช้อยู่ไปตารางพัก แล้วเขียนของใหม่ลงตารางพัก
  /// แผนที่ยังอ่านตาราง plot ได้ตลอด จนกว่าจะสลับ
  Future<void> beginStaging({required bool copyCurrent}) async {
    await _db.execute('DROP TABLE IF EXISTS plot_next');
    await _db.execute(createPlotTableSql('plot_next'));
    if (copyCurrent) {
      await _db.execute('INSERT INTO plot_next SELECT * FROM plot');
    }
    await setMeta('syncTarget', 'plot_next');
  }

  Future<void> discardStaging() async {
    await _db.execute('DROP TABLE IF EXISTS plot_next');
    await clearMeta(['syncTarget']);
  }

  Future<void> commitStaging() async {
    if (!await hasStaging()) return;
    await _db.transaction((txn) async {
      await txn.execute('DROP TABLE IF EXISTS plot');
      await txn.execute('ALTER TABLE plot_next RENAME TO plot');
    });
    await _createIndexes(_db, 'plot');
    final gen = int.tryParse(await getMeta('dataGen') ?? '0') ?? 0;
    await setMeta('dataGen', '${gen + 1}');
    await clearMeta(['syncTarget']);
    bumpPlotStoreRevision();
  }

  Future<int> dataGen() async =>
      int.tryParse(await getMeta('dataGen') ?? '0') ?? 0;

  Future<void> bumpGen() async {
    final gen = await dataGen();
    await setMeta('dataGen', '${gen + 1}');
    bumpPlotStoreRevision();
  }

  String get writeTableHint => 'plot';

  Future<String> activeWriteTable() async {
    final target = await getMeta('syncTarget');
    if (target == 'plot_next' && await hasStaging()) return 'plot_next';
    return 'plot';
  }

  bool _boxesBackfilled = false;

  /// แถวที่ไม่มี bbox จะไม่ถูกเจอในคำถามกรอบ — เติมจากจุดกลางครั้งเดียว
  Future<void> _backfillBoxes() async {
    if (_boxesBackfilled) return;
    _boxesBackfilled = true;
    await _db.rawUpdate('''
      UPDATE plot
      SET minLng = centerLng, maxLng = centerLng, minLat = centerLat, maxLat = centerLat
      WHERE (minLng IS NULL OR minLat IS NULL OR maxLng IS NULL OR maxLat IS NULL)
        AND centerLat IS NOT NULL AND centerLng IS NOT NULL
    ''');
  }

  /// แปลงที่ขอบเขตตัดกับกรอบ — คืนแถวคอลัมน์ (ใช้ index bbox)
  /// เรียงจากแปลงที่ใกล้กลางกรอบก่อน ถ้ามี [limit]
  Future<List<Map<String, Object?>>> queryBoxRows(
    double w,
    double s,
    double e,
    double n, {
    int? limit,
    int offset = 0,
    List<String>? columns,
  }) async {
    await _backfillBoxes();
    final cx = (w + e) / 2;
    final cy = (s + n) / 2;
    return _db.query(
      'plot',
      columns: columns,
      where: 'maxLng >= ? AND minLng <= ? AND maxLat >= ? AND minLat <= ?',
      whereArgs: [w, e, s, n],
      orderBy:
          '((minLng + maxLng) / 2.0 - $cx) * ((minLng + maxLng) / 2.0 - $cx) + '
          '((minLat + maxLat) / 2.0 - $cy) * ((minLat + maxLat) / 2.0 - $cy), id',
      limit: limit,
      offset: offset == 0 ? null : offset,
    );
  }

  /// คงชื่อเดิมไว้ให้ผู้เรียกที่ยังอ่าน JSON — คืนรายการว่างหลังย้ายรูปแบบ
  Future<List<String>> queryBox(
    double w,
    double s,
    double e,
    double n, {
    int limit = 500,
  }) async {
    return const [];
  }

  Future<List<Map<String, Object?>>> columnPage(
    int offset,
    int limit, {
    List<String>? columns,
  }) {
    return _db.query('plot', columns: columns, limit: limit, offset: offset);
  }

  /// JSON ทีละหน้า — รูปแบบใหม่ไม่มี JSON แล้ว คืนว่าง
  Future<List<String>> jsonPage(int offset, int limit) async => const [];

  Future<Map<String, Object?>?> rowById(String id) async {
    final rows = await _db.query('plot', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : rows.first;
  }

  Future<void> updateColumns(String id, Map<String, Object?> values) async {
    if (values.isEmpty) return;
    await _db.update('plot', values, where: 'id = ?', whereArgs: [id]);
  }

  static const _distinctColumns = {
    'productionYear',
    'zone',
    'caneType',
    'caneGroup',
  };

  Future<List<String>> distinctValues(String column) async {
    if (!_distinctColumns.contains(column)) return const [];
    final rows = await _db.rawQuery(
      'SELECT DISTINCT $column AS v FROM plot '
      'WHERE $column IS NOT NULL AND TRIM($column) != \'\' '
      'ORDER BY $column',
    );
    return [for (final row in rows) '${row['v']}'];
  }

  /// จำนวนแปลงที่กรอบขอบตัดกับจอ — ใช้ตัวเลข "พบ N แปลง" ตอนออฟไลน์
  Future<int> countBox(double w, double s, double e, double n) async {
    await _backfillBoxes();
    return Sqflite.firstIntValue(
          await _db.rawQuery(
            'SELECT COUNT(*) FROM plot WHERE maxLng >= ? AND minLng <= ? AND maxLat >= ? AND minLat <= ?',
            [w, e, s, n],
          ),
        ) ??
        0;
  }

  /// กรอบครอบแปลงทั้งปีในเครื่อง
  Future<({double w, double s, double e, double n})?> bounds() async {
    await _backfillBoxes();
    final rows = await _db.rawQuery(
      'SELECT MIN(minLng) AS w, MIN(minLat) AS s, MAX(maxLng) AS e, MAX(maxLat) AS n FROM plot',
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    final w = (row['w'] as num?)?.toDouble();
    final s = (row['s'] as num?)?.toDouble();
    final e = (row['e'] as num?)?.toDouble();
    final n = (row['n'] as num?)?.toDouble();
    if (w == null || s == null || e == null || n == null) return null;
    if (w >= e || s >= n) return null;
    return (w: w, s: s, e: e, n: n);
  }

  static void _collectSeason(
    List<Map<String, Object?>> r,
    Map<String, DateTime> out,
  ) {
    final m = {for (final e in r) e['k'] as String: e['v'] as String?};
    final s = m['season'];
    final at = DateTime.tryParse(m['syncedAt'] ?? '');
    if (s != null && at != null) out[s] = at;
  }

  /// ปีที่ซิงก์สำเร็จแล้วของผู้ใช้ [uid] บนเครื่องนี้
  /// ถ้าไฟล์นั้นมี handle ค้างอยู่ใน cache ให้อ่านผ่านตัวนั้น ไม่เปิดซ้ำ
  static Future<Map<String, DateTime>> syncedSeasons(String uid) async {
    final hit = _syncedCache[uid];
    if (hit != null) return Map.of(hit);
    final gen = _syncedGen;
    final out = await _scanSyncedSeasons(uid);
    // ระหว่างอ่านมีคนสั่งล้าง (ซิงก์จบ/ลบไฟล์) — ไม่จำผลที่อาจเก่าไว้
    if (gen == _syncedGen) _syncedCache[uid] = Map.of(out);
    return out;
  }

  static Future<Map<String, DateTime>> _scanSyncedSeasons(String uid) async {
    final dir = Directory(await getDatabasesPath());
    final out = <String, DateTime>{};
    if (!await dir.exists()) return out;
    final prefix = 'plots_${uid}_';
    await for (final f in dir.list()) {
      final name = f.uri.pathSegments.last;
      if (!name.startsWith(prefix) || !name.endsWith('.db')) continue;
      try {
        final cached = _cache[_normPath(f.path)];
        if (cached != null) {
          final live = await cached;
          if (live._db.isOpen) {
            _collectSeason(
              await live._db.query('meta', where: "k IN ('season','syncedAt')"),
              out,
            );
            continue;
          }
        }
        final db = await openDatabase(f.path, readOnly: true);
        try {
          _collectSeason(
            await db.query('meta', where: "k IN ('season','syncedAt')"),
            out,
          );
        } finally {
          await db.close();
        }
      } catch (_) {}
    }
    return out;
  }

  /// ล้างไฟล์ปีเก่าตามนโยบาย (ดู [pickSeasonsToEvict])
  /// ปิด handle ที่ค้างอยู่ก่อน แล้วลบทั้ง .db, -wal, -shm — คืนรายชื่อปีที่ลบ
  static Future<List<String>> evictSeasons(
    String uid, {
    required Set<String> keep,
    Duration maxAge = const Duration(days: 30),
    int maxBytes = 300 * 1024 * 1024,
  }) async {
    final dir = Directory(await getDatabasesPath());
    if (!await dir.exists()) return const [];
    final prefix = 'plots_${uid}_';
    final infos = <SeasonFileInfo>[];
    final pathOf = <String, String>{};
    await for (final f in dir.list()) {
      final name = f.uri.pathSegments.last;
      if (!name.startsWith(prefix) || !name.endsWith('.db')) continue;
      try {
        Map<String, String?> meta;
        final cached = _cache[_normPath(f.path)];
        final live = cached == null ? null : await cached;
        if (live != null && live._db.isOpen) {
          final rows = await live._db.query(
            'meta',
            where: "k IN ('season','lastOpenedAt')",
          );
          meta = {for (final r in rows) '${r['k']}': r['v'] as String?};
        } else {
          final db = await openDatabase(f.path, readOnly: true);
          try {
            final rows = await db.query(
              'meta',
              where: "k IN ('season','lastOpenedAt')",
            );
            meta = {for (final r in rows) '${r['k']}': r['v'] as String?};
          } finally {
            await db.close();
          }
        }
        final season = meta['season'];
        if (season == null || season.isEmpty) continue;
        var bytes = 0;
        for (final suffix in const ['', '-wal', '-shm']) {
          final file = File('${f.path}$suffix');
          if (await file.exists()) bytes += await file.length();
        }
        infos.add(
          SeasonFileInfo(
            season: season,
            bytes: bytes,
            lastOpenedAt: DateTime.tryParse(meta['lastOpenedAt'] ?? ''),
          ),
        );
        pathOf[season] = f.path;
      } catch (_) {}
    }
    final victims = pickSeasonsToEvict(
      infos,
      keep: keep,
      now: DateTime.now().toUtc(),
      maxAge: maxAge,
      maxBytes: maxBytes,
    );
    final removed = <String>[];
    for (final season in victims) {
      final path = pathOf[season];
      if (path == null) continue;
      try {
        final key = _normPath(path);
        final cached = _cache.remove(key);
        if (cached != null) {
          try {
            final live = await cached;
            if (live._db.isOpen) await live._db.close();
          } catch (_) {}
        }
        for (final suffix in const ['', '-wal', '-shm']) {
          final file = File('$path$suffix');
          if (await file.exists()) await file.delete();
        }
        removed.add(season);
      } catch (_) {}
    }
    if (removed.isNotEmpty) forgetSyncedSeasons(uid);
    return removed;
  }

  /// แปลงในกรอบตามตัวกรอง SQL — แบ่งหน้าด้วย rowid (keyset) แบบหน้าพี่เลี้ยง
  /// ไม่ ORDER BY ระยะ + OFFSET ที่ต้องเรียงทั้งกรอบใหม่ทุกหน้า
  Future<List<Map<String, Object?>>> queryTileRows(
    String where,
    List<Object?> args,
    double w,
    double s,
    double e,
    double n, {
    required List<String> columns,
    int limit = 500,
    int afterRowId = 0,
  }) async {
    await _backfillBoxes();
    return _db.query(
      'plot',
      columns: columns,
      where:
          '($where) AND maxLng >= ? AND minLng <= ? AND maxLat >= ? AND minLat <= ? AND rowid > ?',
      whereArgs: [...args, w, e, s, n, afterRowId],
      orderBy: 'rowid',
      limit: limit,
    );
  }

  /// ซูมไกล: รวมแปลงเป็นช่องตารางใน SQLite (แบบ AreaDb.gridCells)
  /// คืนแถวละช่อง gx, gy, cls (1 ปลูกใหม่, 2 ตอ, 3 อื่น ๆ — ช่องเดียวกันเอาค่าน้อยก่อน)
  Future<List<Map<String, Object?>>> gridCells(
    String where,
    List<Object?> args,
    double w,
    double s,
    double e,
    double n, {
    required String classSql,
    required double cellLng,
    required double cellLat,
  }) async {
    await _backfillBoxes();
    return _db.rawQuery(
      'SELECT CAST(((minLng + maxLng) / 2.0) / ? AS INTEGER) AS gx, '
      'CAST(((minLat + maxLat) / 2.0) / ? AS INTEGER) AS gy, '
      'MIN($classSql) AS cls '
      'FROM plot WHERE ($where) '
      'AND maxLng >= ? AND minLng <= ? AND maxLat >= ? AND minLat <= ? '
      'GROUP BY gx, gy',
      [cellLng, cellLat, ...args, w, e, s, n],
    );
  }

  /// นับแปลงในกรอบตามตัวกรอง SQL (ไม่ต้องดึงแถวมานับใน Dart)
  Future<int> countWhere(
    String where,
    List<Object?> args,
    double w,
    double s,
    double e,
    double n,
  ) async {
    await _backfillBoxes();
    return Sqflite.firstIntValue(
          await _db.rawQuery(
            'SELECT COUNT(*) FROM plot WHERE ($where) '
            'AND maxLng >= ? AND minLng <= ? AND maxLat >= ? AND minLat <= ?',
            [...args, w, e, s, n],
          ),
        ) ??
        0;
  }

  /// handle ถูกใช้ร่วมกัน จึงไม่ปิดจริงที่นี่ (ผู้เรียกเดิมที่เรียก close() ยังทำงานได้)
  Future<void> close() async {}
}
