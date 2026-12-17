import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../../core/config/api_endpoints.dart';
import '../../../core/services/api_client.dart';
import 'plot_cache_policy.dart';
import 'plot_db.dart';
import 'plot_record.dart';

typedef SeasonBox = ({double w, double s, double e, double n});

(double, double, double, double)? _outlineBox(Object? outline) {
  if (outline is! List || outline.isEmpty) return null;
  double? minLng, minLat, maxLng, maxLat;
  for (final p in outline) {
    if (p is! Map) continue;
    final lat = (p['latitude'] as num?)?.toDouble();
    final lng = (p['longitude'] as num?)?.toDouble();
    if (lat == null || lng == null) continue;
    minLat = minLat == null || lat < minLat ? lat : minLat;
    maxLat = maxLat == null || lat > maxLat ? lat : maxLat;
    minLng = minLng == null || lng < minLng ? lng : minLng;
    maxLng = maxLng == null || lng > maxLng ? lng : maxLng;
  }
  final a = minLng, b = minLat, c = maxLng, d = maxLat;
  if (a == null || b == null || c == null || d == null) return null;
  return (a, b, c, d);
}

(double, double, double, double)? _centerBox(Object? center) {
  if (center is! Map) return null;
  final lat = (center['latitude'] as num?)?.toDouble();
  final lng = (center['longitude'] as num?)?.toDouble();
  if (lat == null || lng == null || !lat.isFinite || !lng.isFinite) return null;
  return (lng, lat, lng, lat);
}

(double, double, double, double)? _packedBox(Object? box) {
  if (box is! List || box.length < 4) return null;
  final v = [for (final n in box.take(4)) (n as num?)?.toDouble()];
  if (v.any((n) => n == null || !n.isFinite)) return null;
  return (v[0]!, v[1]!, v[2]!, v[3]!);
}

Map<String, dynamic>? _asMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

/// utf8 + jsonDecode ครั้งเดียว แล้วแพ็กเป็นแถวคอลัมน์ + พิกัดไบนารี
Map<String, Object?> _decodeAndPack(Uint8List bytes) {
  final page = jsonDecode(utf8.decode(bytes)) as Map;
  final rows = <Map<String, Object?>>[];
  for (final e in page['items'] as List) {
    final it = e as Map;
    final packed = it['json'];
    final Map<String, dynamic>? body;
    final (double, double, double, double)? box;
    if (packed is String) {
      body = _asMap(jsonDecode(packed));
      box = _packedBox(it['box']);
    } else {
      body = _asMap(it);
      box = _outlineBox(it['outline']) ?? _centerBox(it['center']);
    }
    if (body == null) continue;
    rows.add(
      compactPlotRow(
        body,
        id: '${it['id'] ?? body['id'] ?? ''}',
        updatedAt: it['updatedAt']?.toString() ?? body['updatedAt']?.toString(),
        box: box,
      ),
    );
  }
  final cursor = page['cursor'] as Map?;
  final bounds = page['bounds'];
  return <String, Object?>{
    'rows': rows,
    'deleted': [for (final d in page['deleted'] as List) '$d'],
    'hasMore': page['hasMore'] == true,
    'cursorSince': cursor?['since'] as String?,
    'cursorAfterId': cursor?['afterId'] as String?,
    'syncedAt': page['syncedAt'] as String?,
    if (bounds is Map) ...{
      'west': (bounds['west'] as num?)?.toDouble(),
      'south': (bounds['south'] as num?)?.toDouble(),
      'east': (bounds['east'] as num?)?.toDouble(),
      'north': (bounds['north'] as num?)?.toDouble(),
    },
  };
}

/// ดาวน์โหลดแปลงของปีการผลิตหนึ่งปีลง SQLite แบบเป็นหน้าๆ และต่อจากเดิมได้
class PlotSync {
  PlotSync(this._api);
  final ApiClient _api;

  Future<Map<String, Object?>> _fetchPage(
    String season,
    String? since,
    String? afterId,
  ) async {
    final q = StringBuffer(
      '${ApiEndpoints.plotsChanges}?season=${Uri.encodeQueryComponent(season)}'
      '&limit=2000&scope=all&pack=1',
    );
    if (since != null) q.write('&since=${Uri.encodeQueryComponent(since)}');
    if (afterId != null) {
      q.write('&afterId=${Uri.encodeQueryComponent(afterId)}');
    }
    final res = await _api.getStreamed(q.toString());
    if (res.statusCode != 200) {
      throw Exception('โหลดแปลงไม่สำเร็จ (${res.statusCode})');
    }
    return compute(_decodeAndPack, res.bodyBytes);
  }

  /// ซิงก์ปี [season] ให้ [db] — ครั้งแรกโหลดทั้งหมด ครั้งต่อไปโหลดเฉพาะที่เปลี่ยน
  /// [forceFull] โหลดใหม่ทั้งปีลงตารางพัก แล้วสลับเมื่อครบ
  /// [onProgress] ส่งจำนวนแปลงที่บันทึกแล้วในรอบนี้
  /// [onBounds] เรียกครั้งเดียวเมื่อ server บอกกรอบของทั้งปี (หน้าแรก)
  /// คืน [PlotSyncResult] — changes = 0 แปลว่าไม่มีอะไรเปลี่ยน แผนที่ไม่ต้องล้างรูปช่อง
  Future<PlotSyncResult> sync(
    PlotDb db,
    String season, {
    bool forceFull = false,
    void Function(int saved)? onProgress,
    void Function(SeasonBox box)? onBounds,
  }) {
    return db.locked(
      () => _syncLocked(
        db,
        season,
        forceFull: forceFull,
        onProgress: onProgress,
        onBounds: onBounds,
      ),
    );
  }

  Future<PlotSyncResult> _syncLocked(
    PlotDb db,
    String season, {
    required bool forceFull,
    void Function(int saved)? onProgress,
    void Function(SeasonBox box)? onBounds,
  }) async {
    final totalSw = Stopwatch()..start();
    final fetchSw = Stopwatch();
    final dbSw = Stopwatch();
    var pages = 0;
    final syncedAt = await db.getMeta('syncedAt');
    final storedVersion = await db.getMeta('payloadVersion');
    // สำเนาที่โหลดก่อน backend ส่ง meta → โหลดใหม่ทั้งปีหนึ่งครั้ง
    // เวอร์ชัน 2 ถูกย้ายเป็นคอลัมน์ตอนเปิดไฟล์แล้ว ไม่ต้องโหลดใหม่เพราะรูปแบบนี้
    final refreshAll =
        forceFull ||
        (syncedAt != null &&
            storedVersion != null &&
            storedVersion != plotPayloadVersion &&
            storedVersion != '2');
    final resumeStaging =
        !refreshAll &&
        await db.getMeta('syncTarget') == 'plot_next' &&
        await db.hasStaging();

    if (refreshAll) {
      await db.clearMeta(['cursorSince', 'cursorAfterId', 'pendingSyncedAt']);
      await db.clearSeen();
      await db.discardStaging();
    }

    final liveCount = await db.count();
    // ตารางพักใช้กับ "โหลดใหม่ทั้งปี" (แผนที่ยังอ่านชุดเดิมได้ระหว่างโหลด)
    // และ "โหลดครั้งแรกตอนเครื่องยังว่าง" — plot_next ไม่มี index รอง
    // เขียนทีละแถวจึงไม่ต้องอัปเดต index แล้วค่อยสร้างครั้งเดียวตอนสลับตาราง
    // ซิงก์ส่วนต่างเขียนลงตาราง plot ตรง ๆ ทีละหน้า — เดิมคัดลอกทั้งตาราง
    // (INSERT INTO plot_next SELECT * FROM plot) ทุกครั้ง แม้เปลี่ยนแค่ไม่กี่แปลง
    // โหลดครั้งแรกที่ค้างกลางทาง (รุ่นก่อนเขียนลง plot ตรง ๆ และมี cursor ค้าง)
    // ยังเขียนต่อใน plot ตามเดิม ไม่ทิ้งหน้าที่บันทึกไปแล้ว
    final freshEmpty =
        liveCount == 0 &&
        syncedAt == null &&
        await db.getMeta('cursorSince') == null;
    final useStaging = (liveCount > 0 && refreshAll) || freshEmpty;
    if (useStaging && !resumeStaging) {
      await db.beginStaging(copyCurrent: false);
      await db.clearSeen();
    } else if (!useStaging && !resumeStaging) {
      await db.clearMeta(['syncTarget']);
    }

    final table = await db.activeWriteTable();
    final writingStaging = table == 'plot_next';

    String? since = refreshAll
        ? null
        : await db.getMeta('cursorSince') ?? (refreshAll ? null : syncedAt);
    if (refreshAll) since = null;
    String? afterId = refreshAll ? null : await db.getMeta('cursorAfterId');
    String? newSyncedAt = refreshAll
        ? null
        : await db.getMeta('pendingSyncedAt');
    var saved = 0;
    var changes = 0;
    var boundsSent = false;
    final fullReload = since == null;

    // ขอหน้าถัดไประหว่างเขียนหน้าปัจจุบันลง SQLite — เน็ตกับดิสก์ทำงานซ้อนกัน
    // ถือไว้ทีละไม่เกินสองหน้า แรมไม่พองบนเครื่อง 2 GB
    Future<Map<String, Object?>>? pending = _fetchPage(season, since, afterId);
    try {
      while (pending != null) {
        fetchSw.start();
        final page = await pending;
        fetchSw.stop();
        pages++;
        pending = null;

        final hasMore = page['hasMore'] == true;
        final nextSince = page['cursorSince'] as String?;
        final nextAfterId = page['cursorAfterId'] as String?;
        final more = hasMore && nextSince != null && nextAfterId != null;
        if (more) pending = _fetchPage(season, nextSince, nextAfterId);

        if (!boundsSent) {
          boundsSent = true;
          final w = page['west'] as double?;
          final s = page['south'] as double?;
          final e = page['east'] as double?;
          final n = page['north'] as double?;
          if (w != null &&
              s != null &&
              e != null &&
              n != null &&
              w < e &&
              s < n) {
            onBounds?.call((w: w, s: s, e: e, n: n));
          }
        }

        // แถวถูกแพ็กเป็น Map<String, Object?> ใน isolate แล้ว — ใช้ต่อตรง ๆ
        // ไม่ต้องคัดลอก Map ใหม่ทุกแถว (40,000–100,000 ก้อนต่อการโหลดทั้งปี)
        final packedRows = page['rows'];
        final rows = packedRows is List<Map<String, Object?>>
            ? packedRows
            : <Map<String, Object?>>[
                for (final r in packedRows as List)
                  r is Map<String, Object?>
                      ? r
                      : Map<String, Object?>.from(r as Map),
              ];
        final deleted = <String>[
          for (final d in page['deleted'] as List) d as String,
        ];
        newSyncedAt ??= page['syncedAt'] as String?;
        // ลบก่อนเขียน + บันทึก cursor ในทรานแซกชันเดียวกัน (ข้อมูลกับ cursor ไม่หลุดกัน)
        dbSw.start();
        changes += await db.applyPage(
          table,
          rows: rows,
          deleted: deleted,
          // ตารางพักเริ่มว่างและถูกสลับแทน plot ทั้งชุดตอนจบ — ไม่ต้องจำ seen
          markSeen: fullReload && !writingStaging,
          skipUnchanged: !writingStaging,
          meta: {
            if (more) 'cursorSince': nextSince,
            if (more) 'cursorAfterId': nextAfterId,
            if (more && newSyncedAt != null) 'pendingSyncedAt': newSyncedAt,
          },
        );
        dbSw.stop();
        saved += rows.length;
        onProgress?.call(saved);

        if (more) {
          since = nextSince;
          afterId = nextAfterId;
        }
      }
    } catch (_) {
      pending?.ignore();
      rethrow;
    }

    if (fullReload && !writingStaging) {
      // รอบนี้ได้ทุกแปลงจากเซิร์ฟเวอร์แล้ว — ตัดแปลงที่ไม่มีในเซิร์ฟเวอร์ออก
      // (รายการ deleted ไม่ถูกส่งเมื่อ since ว่าง)
      // ตารางพักไม่ต้องทำ: ในนั้นมีเฉพาะแปลงที่เซิร์ฟเวอร์ส่งมารอบนี้
      changes += await db.deleteUnseen(table: table);
      await db.clearSeen();
    }
    if (writingStaging) {
      await db.commitStaging();
      changes = changes == 0 ? 1 : changes;
    } else if (changes > 0) {
      // bump เฉพาะเมื่อมีแถวเปลี่ยนจริง — ไม่งั้นแผนที่ล้างรูปช่องทั้งจอเปล่า ๆ
      await db.bumpGen();
    }
    await db.setMeta('season', season);
    if (newSyncedAt != null) await db.setMeta('syncedAt', newSyncedAt);
    await db.setMeta('payloadVersion', plotPayloadVersion);
    await db.clearMeta(['cursorSince', 'cursorAfterId', 'pendingSyncedAt']);
    totalSw.stop();
    final elapsedMs = totalSw.elapsedMilliseconds;
    final fetchWaitMs = fetchSw.elapsedMilliseconds;
    final dbMs = dbSw.elapsedMilliseconds;
    if (kDebugMode) {
      String sec(int ms) => (ms / 1000).toStringAsFixed(2);
      debugPrint(
        '[PlotSync] $season (${fullReload ? 'full' : 'delta'}) '
        'pages=$pages rows=$saved staging=$writingStaging '
        'total=${sec(elapsedMs)}s (waitFetch=${sec(fetchWaitMs)}s, db=${sec(dbMs)}s)',
      );
    }
    return PlotSyncResult(
      saved: saved,
      changes: changes,
      elapsedMs: elapsedMs,
      fetchWaitMs: fetchWaitMs,
      dbMs: dbMs,
      pages: pages,
    );
  }
}
