import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:brr/features/map/models/parcel.dart';
import 'package:brr/features/map/models/parcel_meta.dart';

/// uuid v4 ในเครื่อง — ใช้เป็น serverId ของกิจกรรม (backend
/// บังคับ id เป็น uuid + dedup ด้วย id นี้ ห้ามเปลี่ยนข้าม retry)
String _newUuid() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
      '${hex.substring(20)}';
}

/// ชั้น local persistence ของแปลง — SharedPreferences + ไฟล์ใน
/// documents ทั้งหมด (ร่างแปลง/กิจกรรม/จุดเสี่ยง/โครงการ/ยืนยันแปลง/
/// สถานะตัด/คิว PATCH ค้างส่ง + รูปถ่ายที่ persist)
///
/// [ParcelService] delegate มาที่นี่ — service เหลือแค่ network;
/// view/VM เห็นแค่ API เดิมของ service ไม่ต้องรู้จัก store นี้
/// จำนวนการแก้ไขที่ server ปฏิเสธค้างอยู่ — UI ฟังตัวนี้เพื่อ
/// refresh badge/แจ้งเตือนทันที ไม่ต้องเปิดเมนูถึงจะเห็น
final failedEditsCount = ValueNotifier<int>(0);

/// จำนวนกิจกรรมที่คิวรอส่งอัตโนมัติ (กดนำส่งแล้วเน็ตหลุด) —
/// chip "รอส่ง" บน home listen ตัวนี้ ไม่ต้องเปิดหน้านำส่งก่อน
final queuedActivitiesCount = ValueNotifier<int>(0);

class ParcelLocalStore {
  ParcelLocalStore();

  /// SharedPreferences key holding device-only draft parcels.
  static const _draftsKey = 'draft_parcels';
  static const _activityKey = 'activity_drafts_v1';
  static const _activityDeletedKey = 'activity_deleted_v1';
  static const _activitySeenKey = 'activity_seen_v1';
  static const _riskKey = 'risk_points_v1';
  static const _projectKey = 'plot_projects_v1';
  static const _confirmKey = 'parcel_confirms_v1';
  static const _cutKey = 'cut_status_v1';
  static const _pendingEditKey = 'pending_plot_edits_v1';
  static const _failedEditKey = 'failed_plot_edits_v1';

  /// user ที่ login อยู่ — AuthViewModel เซ็ตตอน session เปลี่ยน
  /// (login/restore/logout); ทุก key ต่อท้าย scope ทำให้ร่าง/
  /// คิว/งานค้างของคนละบัญชีบนเครื่องเดียวไม่ปนกัน
  /// (static — store ถูกสร้างหลาย instance ตาม service ต้องแชร์)
  static String? _userScope;

  /// uid ที่ login อยู่ — ใช้ตั้งชื่อฐานข้อมูลแปลงต่อผู้ใช้
  static String? get userScope => _userScope;

  /// key ที่ scope ตาม user — ไม่รวม cache ไฟล์ที่ scope เหมือนกัน
  static const _scopedKeys = [
    _draftsKey,
    _activityKey,
    _activityDeletedKey,
    _activitySeenKey,
    _riskKey,
    _projectKey,
    _confirmKey,
    _cutKey,
    _pendingEditKey,
    _failedEditKey,
  ];

  /// key จริงที่อ่าน/เขียน — มี user ต่อท้าย '@uid' เมื่อ login แล้ว
  static String _k(String base) =>
      _userScope == null ? base : '$base@$_userScope';

  /// เรียกตอน session เปลี่ยน — login/restore เซ็ต uid, logout
  /// เซ็ต null; ครั้งแรกที่ scope ถูกเซ็ตจะ migrate key แบบไม่
  /// ต่อท้าย (ข้อมูลจากเวอร์ชันเก่า) เข้า user นั้น — เครื่องที่
  /// อัปเดตมีเจ้าของเดิมแค่คนเดียวอยู่แล้ว เลยสันนิษฐานว่าเป็นของ
  /// user ที่ login คนแรกหลังอัปเดต แล้วลบ key เก่าทิ้งไม่ให้
  /// user ถัดไปเห็นข้อมูลคนอื่น
  static Future<void> setUserScope(String? uid) async {
    if (uid == _userScope) return;
    _userScope = uid;
    // badge งานค้างเป็นของ user คนก่อน — รีเซ็ตรอ seedCountFor
    // อ่านค่า scoped ของ user ใหม่ (logout → 0 ทันที ไม่โชว์ของคนอื่น)
    failedEditsCount.value = 0;
    queuedActivitiesCount.value = 0;
    if (uid == null) return;
    final prefs = await SharedPreferences.getInstance();
    for (final base in _scopedKeys) {
      final scoped = _k(base);
      if (!prefs.containsKey(base)) continue;
      if (!prefs.containsKey(scoped)) {
        final v = prefs.getString(base);
        if (v != null) await prefs.setString(scoped, v);
      }
      // ลบ key เก่าเสมอ — ค้างไว้ user ถัดไปจะไป adopt ข้อมูลคนอื่น
      await prefs.remove(base);
    }
    // ไฟล์ cache ก็ย้ายเข้า scope — ทำ best-effort พลาดโหลดใหม่ได้
    try {
      final dir = await getApplicationDocumentsDirectory();
      for (final name in [_cacheName, _metaCacheName]) {
        final old = File('${dir.path}/$name');
        final scoped = File('${dir.path}/${_k(name)}');
        if (await old.exists() && !await scoped.exists()) {
          await old.rename(scoped.path);
        } else if (await old.exists()) {
          await old.delete();
        }
      }
    } catch (_) {}
  }

  /// ไฟล์ cache payload ดาวน์โหลดล่าสุด — fallback ตอนเน็ตล่ม.
  static const _cacheName = 'parcels_cache.json';

  /// ไฟล์ cache /meta/options ล่าสุด — master options เปลี่ยนน้อย
  /// แต่ endpoint หนัก (แนบ prevPlots) เก็บไว้เด้งทันทีรอบถัดไป
  static const _metaCacheName = 'meta_options.json';

  /// คิวเขียน prefs ทีละงานตามลำดับ — กัน load→แก้→save 2 งาน
  /// แข่งกันแล้วตัวหลังทับตัวแรกหาย (เช่น flushPendingEdits อัตโนมัติ
  /// ชนกับ queuePendingEdit ที่เขียนจาก PATCH ล้มพร้อมกัน)
  /// static เพราะ store ถูกสร้างหลาย instance ตาม service —
  /// คิวต้องแชร์ทั้งแอปไม่งั้น serialize ไม่ได้ผล
  static Future<void> _writeQueue = Future.value();

  /// @visibleForTesting — คิวเป็น static future ข้าม instance;
  /// teardown ของ widget test เผา FakeAsync zone ทิ้งทำ callback
  /// ปลดคิวของเทสก่อนค้างไม่ complete ลากเทสถัดไปรอไม่จบ —
  /// setUp ของเทสเรียกรีเซ็ตเพื่อ isolate คิวต่อเทส
  static void resetWriteQueueForTest() {
    _writeQueue = Future.value();
  }

  static Future<T> _serialized<T>(Future<T> Function() op) {
    // watchdog 15s — op ค้างถาวร (เคยเจอในเทสที่ future ผูก
    // FakeAsync zone ที่ตายไปแล้ว) จะลากทุก IO หลังรอไม่จบ;
    // timeout แล้วปล่อยคิวเดินต่อ — op เดิมอาจทำงานต่อข้างหลัง
    // แต่ยังดีกว่าคิวตายทั้งชุด
    final run = _writeQueue.then(
      (_) => op().timeout(const Duration(seconds: 15)),
    );
    _writeQueue = run.then((_) {}, onError: (_) {});
    return run;
  }

  // ---- ไฟล์ cache payload ดาวน์โหลด (เขียน/อ่านอย่างเดียว —
  // parse + merge ร่างเป็นหน้าที่ของ service) ----

  Future<File> _cacheFile() async => File(
    '${(await getApplicationDocumentsDirectory()).path}/${_k(_cacheName)}',
  );

  /// body ดิบของ /plots/map ครั้งล่าสุด — null ถ้าไม่เคยดาวน์โหลด
  Future<String?> readParcelCache() async {
    try {
      final f = await _cacheFile();
      if (!await f.exists()) return null;
      return await f.readAsString();
    } catch (_) {
      return null;
    }
  }

  Future<void> writeParcelCache(String body) async {
    try {
      final f = await _cacheFile();
      // เขียน tmp แล้ว rename — writeAsString ตรงๆ เสี่ยงไฟล์ค้าง
      // ครึ่งเดียวตอนแอปดับ/เขียนซ้อน → cache ออฟไลน์พังทั้งไฟล์
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(body, flush: true);
      await tmp.rename(f.path);
    } catch (_) {}
  }

  Future<File> _metaCacheFile() async => File(
    '${(await getApplicationDocumentsDirectory()).path}/${_k(_metaCacheName)}',
  );

  /// body ดิบของ /meta/options ครั้งล่าสุด — null ถ้าไม่เคยโหลดสำเร็จ
  Future<String?> readMetaOptions() async {
    try {
      final f = await _metaCacheFile();
      if (!await f.exists()) return null;
      return await f.readAsString();
    } catch (_) {
      return null;
    }
  }

  Future<void> writeMetaOptions(String body) async {
    try {
      final f = await _metaCacheFile();
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(body, flush: true);
      await tmp.rename(f.path);
    } catch (_) {}
  }

  // ---- list แปลงหน้ากิจกรรม (เพจแรกตัวกรองว่าง — SWR เช่นกัน) ----

  static const _plotsListCacheName = 'plots_list.json';

  Future<File> _plotsListFile() async => File(
    '${(await getApplicationDocumentsDirectory()).path}/${_k(_plotsListCacheName)}',
  );

  /// body ดิบของเพจแรก /plots ล่าสุด — null ถ้าไม่เคยโหลด
  Future<String?> readPlotsListCache() async {
    try {
      final f = await _plotsListFile();
      if (!await f.exists()) return null;
      return await f.readAsString();
    } catch (_) {
      return null;
    }
  }

  Future<void> writePlotsListCache(String body) async {
    try {
      final f = await _plotsListFile();
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(body, flush: true);
      await tmp.rename(f.path);
    } catch (_) {}
  }

  /// เวลาที่เขียน cache list ล่าสุด (mtime ไฟล์) — ป้าย "อัปเดต
  /// ล่าสุด" ให้ผู้ใช้รู้ว่าข้อมูลที่เห็นเก่าแค่ไหน
  Future<DateTime?> plotsListCacheTime() async {
    try {
      final f = await _plotsListFile();
      return await f.exists() ? await f.lastModified() : null;
    } catch (_) {
      return null;
    }
  }

  // ---- detail ต่อแปลง (SWR — เสิร์ฟของเก่าทันทีแล้ว fetch ทับ) ----

  /// ไฟล์เดียวเก็บ {plotId: {at, data}} — เขียนทุกครั้งที่
  /// /plots/:id สำเร็จ; prune เก็บเฉพาะล่าสุด [_plotDetailMax] แปลง
  static const _plotDetailCacheName = 'plot_details.json';
  static const _plotDetailMax = 200;

  Future<File> _plotDetailFile() async => File(
    '${(await getApplicationDocumentsDirectory()).path}/${_k(_plotDetailCacheName)}',
  );

  Future<Map<String, dynamic>> _readPlotDetailMap() async {
    try {
      final f = await _plotDetailFile();
      if (!await f.exists()) return {};
      final d = jsonDecode(await f.readAsString());
      return d is Map ? Map<String, dynamic>.from(d) : {};
    } catch (_) {
      return {};
    }
  }

  /// detail ที่ cache ไว้ของแปลง — null ถ้าไม่เคยเปิด/อ่านไม่ได้
  Future<Map<String, dynamic>?> readPlotDetail(String id) async {
    final e = (await _readPlotDetailMap())[id];
    if (e is! Map) return null;
    final data = e['data'];
    return data is Map ? Map<String, dynamic>.from(data) : null;
  }

  /// เวลาที่ fetch detail ของแปลงนี้ล่าสุด (`at` ใน entry) —
  /// ป้าย "อัปเดตล่าสุด" หน้ารายละเอียด
  Future<DateTime?> readPlotDetailAt(String id) async {
    final e = (await _readPlotDetailMap())[id];
    if (e is! Map) return null;
    final at = e['at'];
    return at is num ? DateTime.fromMillisecondsSinceEpoch(at.toInt()) : null;
  }

  Future<void> writePlotDetail(String id, Map<String, dynamic> data) =>
      _serialized(() async {
        final map = await _readPlotDetailMap();
        map[id] = {'at': DateTime.now().millisecondsSinceEpoch, 'data': data};
        if (map.length > _plotDetailMax) {
          final keys = map.keys.toList()
            ..sort(
              (a, b) => ((map[a]?['at'] as num?) ?? 0).compareTo(
                (map[b]?['at'] as num?) ?? 0,
              ),
            );
          for (final k in keys.take(map.length - _plotDetailMax)) {
            map.remove(k);
          }
        }
        try {
          final f = await _plotDetailFile();
          final tmp = File('${f.path}.tmp');
          await tmp.writeAsString(jsonEncode(map), flush: true);
          await tmp.rename(f.path);
        } catch (_) {}
      });

  // ---- รูปถ่าย — image_picker คืนไฟล์ใน temp cache ที่ระบบล้าง ----
  // ได้ทุกเมื่อ; draft/activity เก็บแค่ path เลยต้องย้ายมา documents

  static int _photoSeq = 0;
  static int _actSeq = 0;

  Future<Directory> _photosDir() async =>
      Directory('${(await getApplicationDocumentsDirectory()).path}/photos');

  /// คัดลอกรูปไปเก็บถาวรใน documents — คืน path ใหม่ (path เดิมถ้า
  /// copy ไม่ได้ ดีกว่าทิ้งรูป; path ที่ persist แล้วคืนตัวเดิม)
  /// ล้มเหลวจะ log เตือน — temp path อาจโดน OS ล้าง รูปหายเงียบ
  /// ไม่ควรเกิดขึ้นเงียบๆ โดยไม่มีร่องรอย
  Future<String> persistPhoto(String path) async {
    try {
      final dir = await _photosDir();
      if (path.startsWith('${dir.path}/')) return path;
      final src = File(path);
      if (!await src.exists()) {
        debugPrint('persistPhoto: ไฟล์ต้นทางไม่มีอยู่แล้ว $path');
        return path;
      }
      if (!await dir.exists()) await dir.create(recursive: true);
      final i = path.lastIndexOf('.');
      final ext = i < 0 ? '.jpg' : path.substring(i);
      final name =
          'p_${DateTime.now().microsecondsSinceEpoch}_${_photoSeq++}$ext';
      return (await src.copy('${dir.path}/$name')).path;
    } catch (e) {
      debugPrint('persistPhoto: copy ล้มเหลว $path ($e)');
      return path;
    }
  }

  /// ลบรูปที่ persist ไว้ — ลบเฉพาะไฟล์ใต้ photos/ เท่านั้น กัน
  /// เผลอลบไฟล์อื่นของผู้ใช้
  Future<void> deletePersistedPhoto(String path) async {
    try {
      final dir = await _photosDir();
      if (path.startsWith('${dir.path}/')) {
        final f = File(path);
        if (await f.exists()) await f.delete();
      }
    } catch (_) {}
  }

  /// path รูปทั้งหมดที่ records ยังอ้างอยู่ — persistPhoto คืน path
  /// เดิมให้ไฟล์ที่ persist แล้ว ทำให้ไฟล์เดียวถูกแชร์ข้ามร่างแปลง/
  /// กิจกรรม/ยืนยันแปลงได้ ลบไฟล์ที่ยังถูกอ้าง = รูปหน้าอื่นพังเงียบ
  /// ใช้เช็กก่อนลบทุกครั้ง (เรียกหลัง record ถูกเขียน/ลบแล้ว)
  Future<Set<String>> _referencedPhotos() async {
    final refs = <String>{};
    void collect(Object? v) {
      if (v is List) {
        for (final p in v) {
          refs.add('$p');
        }
      }
    }

    for (final d in await loadDrafts()) {
      collect(d.meta?.photos);
    }
    for (final a in await _loadActivities()) {
      collect(a['photos']);
    }
    for (final c in await _loadParcelConfirms()) {
      collect(c['photos']);
    }
    // รูปแปลงที่รอส่งในคิว pending (kind 'plotPhoto') — ห้ามลบก่อนส่ง
    for (final e in await loadPendingEdits()) {
      final b = e['body'];
      final p = b is Map ? b['photoPath'] : null;
      if (p is String && p.isNotEmpty) refs.add(p);
    }
    return refs;
  }

  /// ลบรูปที่ส่ง/ทิ้งจากคิวแล้ว ถ้าไม่มี record ไหนอ้างอยู่
  Future<void> releasePhoto(String path) => _deleteUnreferenced([path]);

  /// ลบเฉพาะไฟล์ที่ไม่มี record ไหนอ้างแล้ว — แชร์ไฟล์ข้ามชนิด
  /// record ได้ ลบเฉพาะ orphan จริงๆ เท่านั้น
  Future<void> _deleteUnreferenced(Iterable<Object?> paths) async {
    final refs = await _referencedPhotos();
    for (final p in paths) {
      final s = '$p';
      if (!refs.contains(s)) {
        try {
          await deletePersistedPhoto(s);
        } catch (_) {}
      }
    }
  }

  /// decode JSON list ทีละ entry — item เสียตัวเดียว (field ผิดชนิด/
  /// เวอร์ชันเก่า/เขียนค้าง) ข้ามไป ไม่ลากทั้งชุดให้หายหมด
  static List<Map<String, dynamic>> _decodeMapList(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return [];
    final out = <Map<String, dynamic>>[];
    for (final j in decoded) {
      if (j is Map) {
        try {
          out.add(Map<String, dynamic>.from(j));
        } catch (_) {}
      }
    }
    return out;
  }

  // ---- ประวัติค้นหาแปลงบนแผนที่ ----

  static const _searchHistoryKey = 'search_history';
  static const _searchHistoryMax = 5;

  /// คำค้นล่าสุดก่อน — prefs เสีย/ไม่เคยมี = list ว่าง (ไม่ throw)
  Future<List<String>> loadSearchHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_k(_searchHistoryKey));
    if (raw == null) return [];
    try {
      final d = jsonDecode(raw);
      if (d is! List) return [];
      return [
        for (final s in d)
          if (s is String) s,
      ];
    } catch (_) {
      return [];
    }
  }

  /// บันทึกคำค้น — คำเดิมขึ้นหัว list, cap [_searchHistoryMax];
  /// ผ่าน write queue เดียวกับอย่างอื่นกัน race ตอนบันทึกซ้อน
  Future<void> pushSearchHistory(String q) => _serialized(() async {
    final t = q.trim();
    if (t.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final items = await loadSearchHistory()
      ..remove(t)
      ..insert(0, t);
    if (items.length > _searchHistoryMax) {
      items.length = _searchHistoryMax;
    }
    await prefs.setString(_k(_searchHistoryKey), jsonEncode(items));
  });

  Future<void> removeSearchHistory(String q) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    final items = await loadSearchHistory()
      ..remove(q);
    await prefs.setString(_k(_searchHistoryKey), jsonEncode(items));
  });

  // ---- ตำแหน่งกล้องแผนที่ล่าสุด ----

  static const _lastCameraKey = 'last_camera';

  /// กล้องล่าสุดที่ผู้ใช้ดูอยู่ — null = ยังไม่เคยบันทึก/ข้อมูลเสีย
  /// (clamp zoom กันค่าเพี้ยนจากเวอร์ชันเก่า/เขียนพัง)
  Future<({double lat, double lng, double zoom})?> loadLastCamera() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_k(_lastCameraKey));
    if (raw == null) return null;
    try {
      final d = jsonDecode(raw);
      if (d is! Map) return null;
      final lat = (d['lat'] as num?)?.toDouble();
      final lng = (d['lng'] as num?)?.toDouble();
      final zoom = (d['zoom'] as num?)?.toDouble();
      if (lat == null || lng == null || zoom == null) return null;
      if (lat.abs() > 90 || lng.abs() > 180) return null;
      return (lat: lat, lng: lng, zoom: zoom.clamp(2.0, 21.0));
    } catch (_) {
      return null;
    }
  }

  /// จำกล้องล่าสุด (ยิงจาก onCameraIdle/dispose — gesture ละครั้ง
  /// ไม่บ่อย) เปิดแผนที่รอบหน้ากลับมาจุดเดิมแทน auto-locate
  Future<void> saveLastCamera(double lat, double lng, double zoom) =>
      _serialized(() async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          _k(_lastCameraKey),
          jsonEncode({'lat': lat, 'lng': lng, 'zoom': zoom}),
        );
      });

  // ---- ร่างแปลง ----

  Future<List<Parcel>> loadDrafts() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_k(_draftsKey));
    if (raw == null) return [];
    final List decoded;
    try {
      decoded = jsonDecode(raw) as List;
    } catch (_) {
      return [];
    }
    // parse ต่อ entry — ร่างเสียตัวเดียวไม่ให้ร่างดีตัวอื่นหายไปด้วย
    final out = <Parcel>[];
    for (final j in decoded) {
      if (j is! Map) continue;
      try {
        out.add(Parcel.fromJson(Map<String, dynamic>.from(j)));
      } catch (_) {}
    }
    return out;
  }

  Future<void> saveDraft(Parcel p) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    final drafts = await loadDrafts();
    drafts.add(p);
    await prefs.setString(
      _k(_draftsKey),
      jsonEncode([for (final d in drafts) d.toJson()]),
    );
  });

  /// ยืนยันร่างสำเร็จ — ไม่ลบ แต่ stamp `status = 'confirmed'` +
  /// `confirmedAt` ไว้ให้หน้าฉบับร่างกรอง + prune ตามอายุได้
  Future<void> markDraftConfirmed(String id) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    final drafts = await loadDrafts();
    final i = drafts.indexWhere((d) => d.id == id);
    if (i < 0) return;
    final d = drafts[i];
    drafts[i] = Parcel(
      id: d.id,
      name: d.name,
      variety: d.variety,
      owner: d.owner,
      productionYear: d.productionYear,
      meta: ParcelMeta({
        ...?d.meta?.raw,
        'confirmedAt': DateTime.now().toIso8601String(),
      }),
      status: 'confirmed',
      points: d.points,
      isDraft: d.isDraft,
      savedAt: d.savedAt,
      centerOverride: d.centerOverride,
    );
    await prefs.setString(
      _k(_draftsKey),
      jsonEncode([for (final d in drafts) d.toJson()]),
    );
  });

  /// รหัสที่ใช้ยิง POST จริงของร่างนี้ — จำไว้ในเครื่อง เพื่อกดยืนยันซ้ำแล้วไม่สร้างแปลงใบที่สอง
  /// [newId] = รหัสที่ caller gen มาให้ (store gen เองไม่ได้เพราะ
  /// newPlotId อยู่ชั้น service) — ถ้า meta มี clientId อยู่แล้ว
  /// คืนของเดิม ไม่เขียนทับ
  Future<String> ensureClientId(Parcel draft, String newId) =>
      _serialized(() async {
        final raw = draft.meta?.clientId;
        if (raw != null && raw.isNotEmpty) return raw;
        final prefs = await SharedPreferences.getInstance();
        final drafts = await loadDrafts();
        final i = drafts.indexWhere((d) => d.id == draft.id);
        if (i < 0) return newId;
        final d = drafts[i];
        // ระหว่างรอ queue อาจมีใคร stamp ไปแล้ว — เช็คซ้ำก่อนเขียน
        final existing = d.meta?.clientId;
        if (existing != null && existing.isNotEmpty) return existing;
        drafts[i] = Parcel(
          id: d.id,
          name: d.name,
          variety: d.variety,
          owner: d.owner,
          productionYear: d.productionYear,
          meta: ParcelMeta({...?d.meta?.raw, 'clientId': newId}),
          status: d.status,
          points: d.points,
          isDraft: d.isDraft,
          savedAt: d.savedAt,
          centerOverride: d.centerOverride,
        );
        await prefs.setString(
          _k(_draftsKey),
          jsonEncode([for (final item in drafts) item.toJson()]),
        );
        return newId;
      });

  /// ร่างที่ยืนยันแล้วเก็บไว้เป็นหลักฐานแค่ช่วงหนึ่ง — ข้อมูลจริง
  /// อยู่บน server แล้ว ปล่อยสะสมถาวรจะทำ prefs/หน้ารายการโต
  /// เกินจำเป็น (ปีการผลิตนึงอาจหลายร้อยแปลง)
  static const confirmedDraftMaxAge = Duration(days: 30);

  /// เวลา prune ล่าสุด — throttle กันทุก viewport refetch เรียก
  /// load+decode ร่างทั้งชุดซ้ำ (service เรียกทุก _drafts())
  static DateTime? _lastPrune;

  /// ตัดร่าง confirmed ที่เกิน [maxAge] ทิ้ง — ร่างเก่าก่อนมี
  /// `confirmedAt` ใช้ `savedAt` แทน; ไม่มีเวลาเลย = ยืนยันมานาน
  /// แล้วแน่ๆ ตัดออกได้เลย (ข้อมูลบน server ปลอดภัย)
  /// คืนจำนวนที่ตัด — รูปที่ไม่มีใครอ้างถูกลบตาม
  Future<int> pruneConfirmedDrafts({Duration maxAge = confirmedDraftMaxAge}) {
    final now = DateTime.now();
    final last = _lastPrune;
    if (last != null && now.difference(last) < const Duration(minutes: 5)) {
      return Future.value(0);
    }
    _lastPrune = now;
    return _serialized(() async {
      final prefs = await SharedPreferences.getInstance();
      final drafts = await loadDrafts();
      final cutoff = DateTime.now().subtract(maxAge);
      final removed = <Parcel>[];
      drafts.removeWhere((d) {
        if (d.status != 'confirmed') return false;
        final stamp = d.meta?.confirmedAt ?? d.savedAt;
        final prune = stamp == null || stamp.isBefore(cutoff);
        if (prune) removed.add(d);
        return prune;
      });
      if (removed.isEmpty) return 0;
      await prefs.setString(
        _k(_draftsKey),
        jsonEncode([for (final d in drafts) d.toJson()]),
      );
      await _deleteUnreferenced(
        removed.expand((d) => d.meta?.photos ?? const []),
      );
      return removed.length;
    });
  }

  Future<void> removeDraft(String id) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    final drafts = await loadDrafts();
    final removed = drafts.where((d) => d.id == id).toList();
    drafts.removeWhere((d) => d.id == id);
    await prefs.setString(
      _k(_draftsKey),
      jsonEncode([for (final d in drafts) d.toJson()]),
    );
    // ลบ record ไปแล้ว — ไฟล์รูปลบพลาด (ไฟล์หาย/path เสีย)
    // ไม่ให้ op ทั้งตัวรายงาน fail ทั้งที่ลบ entry สำเร็จ
    // ไฟล์ที่ record อื่นยังอ้าง (ร่างใหม่/กิจกรรม) ไม่ถูกลบ
    await _deleteUnreferenced(
      removed.expand((d) => d.meta?.photos ?? const []),
    );
  });

  // ---- กิจกรรมแปลง — สำเนาในเครื่อง ส่งขึ้น POST /plots/:id/activities เมื่อออนไลน์ ----

  Future<List<Map<String, dynamic>>> _loadActivities() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_k(_activityKey));
    if (raw == null) return [];
    try {
      return _decodeMapList(raw);
    } catch (_) {
      return [];
    }
  }

  /// บันทึกกิจกรรมลงเครื่อง — `detailPending` = บันทึกเฉพาะรูปไว้ก่อน
  /// รอกรอกรายละเอียด ("นำส่งกิจกรรมในเครื่อง" จะหยิบ list นี้ต่อ)
  Future<void> saveActivityDraft({
    required String plotId,
    required List<String> photoPaths,
    bool detailPending = false,
    String? plantedAt,
    String? caneGroup,
    String? herbicideUsed,
    String? fertilizerRate,
    String? npkN,
    String? npkP,
    String? npkK,
    bool? mpiApplied,
    List<Map<String, dynamic>>? fertilizerRounds,
    String? organicFertilizerType,
    String? organicRate,
    String? organicDate,
    String? dolomiteRate,
    String? dolomiteDate,
    bool? weedPresent,
    bool? subsoiled,
    String? subsoilDepth,
    bool? diseasePresent,
    String? diseaseType,
    String? diseaseSpread,
    bool? diseaseManaged,
    bool? pestPresent,
    String? pestType,
    String? pestSpread,
    String? pestDamage,
    bool? pestManaged,
    bool? hilled,
    String? germinationPercent,
    String? harvestGroupFarmerId,
    String? harvestGroupFarmer,
    String? lossReason,
    String? lossAreaRai,
    String? yieldEstimate,
    String? totalTons,
    String? cutVarietyDeduction,
    String? cutLossKgPerRai,
    String? cutLossTons,
    String? cutLossReason,
    String? actualHarvestTons,
    bool? seedCane,
    String? seedCaneNote,
    String? suggestion,
    // แก้ไขร่างเดิม — ส่ง id ของรายการเดิมมา จะเขียนทับแทนเพิ่มใหม่
    // (เก็บ id/createdAt/submitStatus เดิมไว้)
    String? activityId,
    // ผู้บันทึก (แสดงในหน้าประวัติ) — มาจาก profile ผู้ใช้ที่ล็อกอิน
    String? recordedBy,
    String? recordedByRole,
  }) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    final items = await _loadActivities();
    final entry = <String, dynamic>{
      // microseconds + counter — 2 รายการใน ms เดียวกัน (double-tap
      // เครื่องช้า) id ชนกัน → indexWhere เจอตัวแรกตลอด ลบ/ส่งผิดตัว
      'id':
          activityId ??
          'act-${DateTime.now().microsecondsSinceEpoch}-${_actSeq++}',
      // uuid สำหรับส่ง server — backend บังคับ id เป็น uuid และ
      // dedup ด้วยตัวนี้; id เครื่อง 'act-…' ใช้เป็น key ภายในต่อ
      'serverId': _newUuid(),
      'plotId': plotId,
      'photos': [for (final p in photoPaths) await persistPhoto(p)],
      'detailPending': detailPending,
      'plantedAt': ?plantedAt,
      'caneGroup': ?caneGroup,
      'herbicideUsed': ?herbicideUsed,
      'fertilizerRate': ?fertilizerRate,
      'npkN': ?npkN,
      'npkP': ?npkP,
      'npkK': ?npkK,
      'mpiApplied': ?mpiApplied,
      'fertilizerRounds': ?fertilizerRounds,
      'organicFertilizerType': ?organicFertilizerType,
      'organicRate': ?organicRate,
      'organicDate': ?organicDate,
      'dolomiteRate': ?dolomiteRate,
      'dolomiteDate': ?dolomiteDate,
      'weedPresent': ?weedPresent,
      'subsoiled': ?subsoiled,
      'subsoilDepth': ?subsoilDepth,
      'diseasePresent': ?diseasePresent,
      'diseaseType': ?diseaseType,
      'diseaseSpread': ?diseaseSpread,
      'diseaseManaged': ?diseaseManaged,
      'pestPresent': ?pestPresent,
      'pestType': ?pestType,
      'pestSpread': ?pestSpread,
      'pestDamage': ?pestDamage,
      'pestManaged': ?pestManaged,
      'hilled': ?hilled,
      'germinationPercent': ?germinationPercent,
      'harvestGroupFarmerId': ?harvestGroupFarmerId,
      'harvestGroupFarmer': ?harvestGroupFarmer,
      'lossReason': ?lossReason,
      'lossAreaRai': ?lossAreaRai,
      'yieldEstimate': ?yieldEstimate,
      'totalTons': ?totalTons,
      'cutVarietyDeduction': ?cutVarietyDeduction,
      'cutLossKgPerRai': ?cutLossKgPerRai,
      'cutLossTons': ?cutLossTons,
      'cutLossReason': ?cutLossReason,
      'actualHarvestTons': ?actualHarvestTons,
      'seedCane': ?seedCane,
      'seedCaneNote': ?seedCaneNote,
      'suggestion': ?suggestion,
      'recordedBy': ?recordedBy,
      'recordedByRole': ?recordedByRole,
    };
    // อัปเดตรายการเดิม — คงเวลาบันทึกแรก + สถานะการส่งไว้
    if (activityId != null) {
      final i = items.indexWhere((a) => a['id'] == activityId);
      if (i >= 0) {
        entry['createdAt'] = items[i]['createdAt'];
        // รายการที่ส่งแล้วถูกแก้ — ต้องนำส่งซ้ำ (PATCH ทับของเดิม
        // บน server) เลยกลับไปคิว 'pending' ไม่ใช่ค้างเป็น 'sent'
        // แบบเงียบๆ; version ของ server เก็บไว้ใช้ PATCH ต่อ
        entry['submitStatus'] = items[i]['submitStatus'] == 'sent'
            ? 'pending'
            : items[i]['submitStatus'] ?? 'pending';
        if (items[i]['version'] is int) {
          entry['version'] = items[i]['version'];
        }
        // ร่างเก่าอาจยังไม่มี serverId (สร้างก่อน schema นี้) —
        // คงของเดิมถ้ามี ไม่งั้น dedup ฝั่ง server พัง
        entry['serverId'] = items[i]['serverId'] ?? _newUuid();
        // ผู้บันทึกเดิม — ถ้า call นี้ไม่ได้ส่งมาให้คงค่าเดิมไว้
        entry['recordedBy'] ??= items[i]['recordedBy'];
        entry['recordedByRole'] ??= items[i]['recordedByRole'];
        entry['photosDone'] ??= items[i]['photosDone'];
        // รูป persist เก่าที่ถูกแทนด้วยรูปชุดใหม่ — ลบไฟล์ทิ้ง
        // ไม่งั้นทุกครั้งที่แก้ร่างไฟล์รูปเก่าค้างดิสก์เรื่อยๆ
        // (รูปที่ยังอยู่จะถูกส่งกลับมาแล้ว persist คืน path เดิม
        // → อยู่ใน list ใหม่ ไม่ถูกลบ)
        final rawOld = items[i]['photos'];
        final oldPhotos = rawOld is List ? rawOld : const [];
        final rawNew = entry['photos'];
        final newPhotos = rawNew is List ? rawNew : const [];
        items[i] = entry;
        await prefs.setString(_k(_activityKey), jsonEncode(items));
        await _deleteUnreferenced(
          oldPhotos.where((p) => !newPhotos.contains(p)),
        );
        return;
      }
    }
    entry['submitStatus'] = 'pending';
    entry['createdAt'] = DateTime.now().toIso8601String();
    items.add(entry);
    await prefs.setString(_k(_activityKey), jsonEncode(items));
  });

  /// จำนวนกิจกรรมในเครื่องของแปลง — ใช้ตั้งชื่อ "ครั้งที่ N"
  Future<int> activityDraftCount(String plotId) async =>
      (await _loadActivities()).where((a) => a['plotId'] == plotId).length;

  /// กิจกรรมที่บันทึกไว้ในเครื่องของแปลง — ใหม่สุดขึ้นก่อน
  /// (หน้า "นำส่งกิจกรรมที่บันทึกไว้ในเครื่อง" แสดง list นี้)
  Future<List<Map<String, dynamic>>> activitiesFor(String plotId) async {
    final items = (await _loadActivities())
        .where((a) => a['plotId'] == plotId)
        .toList();
    items.sort((a, b) => '${b['createdAt']}'.compareTo('${a['createdAt']}'));
    return items;
  }

  // ---- badge "กิจกรรมใหม่" — จำจำนวนที่เคยเปิดดูแล้วต่อแปลง ----

  /// {plotId: [id กิจกรรมที่ดูแล้ว]} — ค่า int เก่า (จำนวน) ยังอ่านได้
  /// โดยนับ id ตัวท้าย N ตัวเป็นดูแล้ว (ค่าเก่าแปลว่าดูแล้ว N รายการ
  /// แรกตอนที่ยังนับเป็นจำนวน — รายการเรียงใหม่สุดก่อน เลย take จากท้าย)
  Future<Map<String, List<String>>> _loadActivitySeen(
    String plotId,
    List<Map<String, dynamic>> acts,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_k(_activitySeenKey));
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw) as Map;
      return {
        for (final e in decoded.entries)
          e.key: e.value is List
              ? [for (final v in e.value as List) '$v']
              : e.value is num
              ? [
                  // legacy: จำนวนที่ดูแล้ว — acts เรียงใหม่สุดก่อน
                  // แต่ค่าเก่าบันทึกตอน append ท้าย = ที่ดูคือ N ตัว
                  // "เก่าสุด" เลยต้อง take จากท้าย list ไม่ใช่หัว
                  if (e.key == plotId)
                    for (final a in acts.reversed.take(
                      (e.value as num).toInt(),
                    ))
                      '${a['id']}',
                ]
              : const <String>[],
      };
    } catch (_) {
      return {};
    }
  }

  /// จำนวนกิจกรรมใหม่ที่ยังไม่เคยเปิดดู — ใช้เป็น badge บนปุ่มเมนู
  Future<int> unseenActivityCount(String plotId) async {
    final acts = await activitiesFor(plotId);
    final seen = (await _loadActivitySeen(plotId, acts))[plotId] ?? const [];
    return acts.where((a) => !seen.contains('${a['id']}')).length;
  }

  /// ทำเครื่องหมายว่าดูกิจกรรมของแปลงครบแล้ว — badge หาย
  Future<void> markActivitiesSeen(String plotId) => _serialized(() async {
    final acts = await activitiesFor(plotId);
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_k(_activitySeenKey));
    // prefs เสีย → ถือว่าไม่เคยดู แทนที่จะ throw ทำหน้าประวัติเปิดไม่ได้
    Map<dynamic, dynamic> decoded = const {};
    if (raw != null) {
      try {
        decoded = jsonDecode(raw) as Map;
      } catch (_) {}
    }
    final seen = <String, dynamic>{
      for (final e in decoded.entries) e.key: e.value,
    };
    seen[plotId] = [for (final a in acts) '${a['id']}'];
    await prefs.setString(_k(_activitySeenKey), jsonEncode(seen));
  });

  /// ล้างสถานะ "ดูแล้ว" ทั้งหมด — เรียกตอน logout เพราะเป็นข้อมูล
  /// ตามผู้ใช้ (อีกคน login เครื่องเดียวกันไม่ควรเห็น badge ตามของเก่า)
  /// ร่าง/คิวส่งไม่แตะ — งานค้างของผู้ใช้ต้องอยู่ครบ
  static Future<void> clearActivitySeen() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_k(_activitySeenKey));
  }

  /// กิจกรรมรายการเดียวจากเครื่อง — caller ต้องอ่านก่อนลบ
  /// (ดู serverId/submitStatus ว่าต้องคิว DELETE ฝั่ง server ไหม)
  Future<Map<String, dynamic>?> activityById(String id) async {
    for (final a in await _loadActivities()) {
      if (a['id'] == id) return a;
    }
    return null;
  }

  /// ลบกิจกรรมในเครื่อง + ลบรูปที่ persist ไว้ตามรายการด้วย
  /// กันไฟล์รกค้างในเครื่อง
  Future<void> removeActivityDraft(String id) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    final items = await _loadActivities();
    final removed = items.where((a) => a['id'] == id).toList();
    items.removeWhere((a) => a['id'] == id);
    await prefs.setString(_k(_activityKey), jsonEncode(items));
    _syncQueuedCount(items);
    for (final a in removed) {
      final ph = a['photos'];
      await _deleteUnreferenced(ph is List ? ph : const []);
    }
  });

  /// serverId ของกิจกรรมที่ลบแล้วแต่ DELETE ยังไม่ถึง server —
  /// activitiesFor merge ข้าม id เหล่านี้ ไม่งั้นการ์ดเด้งกลับ
  /// มาเหมือนลบไม่ได้จนกว่าคิวจะ flush สำเร็จ
  Future<Set<String>> deletedActivityIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_k(_activityDeletedKey));
      final decoded = raw == null ? null : jsonDecode(raw);
      return decoded is List ? {for (final x in decoded) '$x'} : {};
    } catch (_) {
      return {};
    }
  }

  Future<void> addDeletedActivityId(String serverId) => _serialized(() async {
    if (serverId.isEmpty) return;
    final ids = await deletedActivityIds()
      ..add(serverId);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_k(_activityDeletedKey), jsonEncode(ids.toList()));
  });

  /// เอา tombstone ออกหลัง DELETE ถึง server แล้ว — server ไม่
  /// คืน record ที่ลบแล้วอยู่ดี เก็บไว้ก็แค่เปลืองที่ list
  Future<void> removeDeletedActivityId(String serverId) => _serialized(
    () async {
      final ids = await deletedActivityIds();
      if (!ids.remove(serverId)) return;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_k(_activityDeletedKey), jsonEncode(ids.toList()));
    },
  );

  /// กิจกรรมทั้งหมดที่คิวรอส่งอัตโนมัติ (ตอนกดนำส่งแล้วเน็ต
  /// หลุด/timeout) — flush เมื่อ connectivity กลับมา
  Future<List<Map<String, dynamic>>> queuedActivities() async =>
      (await _loadActivities())
          .where((a) => a['submitStatus'] == 'queued')
          .toList();

  /// uuid ที่จะส่งขึ้น server ของกิจกรรม — ร่างเก่าที่สร้างก่อน
  /// schema นี้ยังไม่มี serverId → gen แล้ว persist กลับเลย
  /// (ห้าม gen ใหม่ทุก submit — backend dedup ด้วย id ถ้า
  /// เปลี่ยนข้าม retry จะสร้างกิจกรรมซ้ำใน DB)
  /// คืน null = ไม่เจอร่างในเครื่องแล้ว (ถูกลบระหว่าง submit)
  /// → caller ห้ามยิง POST ไม่งั้นเกิดกิจกรรมเรือนแม่ใน DB
  Future<String?> ensureActivityServerId(String id) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    final items = await _loadActivities();
    final i = items.indexWhere((a) => '${a['id']}' == id);
    if (i < 0) return null;
    final existing = items[i]['serverId'];
    if (existing is String && existing.isNotEmpty) return existing;
    final uuid = _newUuid();
    items[i]['serverId'] = uuid;
    await prefs.setString(_k(_activityKey), jsonEncode(items));
    return uuid;
  });

  /// นับรายการที่ submitStatus == 'queued' เข้า notifier กลาง —
  /// เรียกทุกครั้งหลังเขียน _activityKey (สถานะเปลี่ยนผ่าน
  /// setActivitySubmitStatus / รายการหายผ่าน remove เท่านั้น)
  void _syncQueuedCount(List<Map<String, dynamic>> items) {
    queuedActivitiesCount.value = items
        .where((a) => a['submitStatus'] == 'queued')
        .length;
  }

  /// อัปเดต submitStatus ของกิจกรรม (pending/queued/failed/sent) —
  /// หน้านำส่งใช้แยก tab ตามสถานะนี้
  Future<void> setActivitySubmitStatus(
    String id,
    String status, {
    int? version,
  }) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    final items = await _loadActivities();
    final i = items.indexWhere((a) => a['id'] == id);
    if (i < 0) return;
    items[i] = {
      ...items[i],
      'submitStatus': status,
      // version ที่ server คืนตอนรับ — guard ของ PATCH/DELETE
      // รอบถัดไป + ตัวบอกว่ารายการนี้อยู่บน server แล้ว
      'version': ?version,
    };
    await prefs.setString(_k(_activityKey), jsonEncode(items));
    _syncQueuedCount(items);
  });

  /// จดว่ารูปนี้ขึ้น server แล้ว (หรือ server ปฏิเสธถาวร) — กันส่งรูปซ้ำ
  /// เพราะ POST /activities/:id/photos ไม่ idempotent
  Future<void> markActivityPhotoDone(String id, String path) =>
      _serialized(() async {
        final prefs = await SharedPreferences.getInstance();
        final items = await _loadActivities();
        final i = items.indexWhere((a) => a['id'] == id);
        if (i < 0) return;
        final raw = items[i]['photosDone'];
        final done = <String>{
          if (raw is List)
            for (final p in raw) '$p',
          path,
        };
        items[i] = {...items[i], 'photosDone': done.toList()};
        await prefs.setString(_k(_activityKey), jsonEncode(items));
      });

  /// กิจกรรมที่ 'sent' แล้วแต่ยังมีรูปในเครื่องที่ยังไม่ส่ง
  Future<List<Map<String, dynamic>>> activitiesWithUnsentPhotos() async {
    final out = <Map<String, dynamic>>[];
    for (final a in await _loadActivities()) {
      if (a['submitStatus'] != 'sent') continue;
      final photos = a['photos'];
      if (photos is! List || photos.isEmpty) continue;
      final doneRaw = a['photosDone'];
      final done = doneRaw is List
          ? {for (final p in doneRaw) '$p'}
          : <String>{};
      if (photos.any((p) => !done.contains('$p'))) out.add(a);
    }
    return out;
  }

  // ---- จุดเสี่ยง — สำเนาในเครื่อง ส่งขึ้น PUT /plots/:id/risk-point เมื่อออนไลน์ ----

  Future<List<Map<String, dynamic>>> loadRiskPoints() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_k(_riskKey));
    if (raw == null) return [];
    try {
      return _decodeMapList(raw);
    } catch (_) {
      return [];
    }
  }

  /// จุดเสี่ยงล่าสุดของแปลง (เก็บทับรายการเดิมต่อ plotId)
  Future<Map<String, dynamic>?> riskPointFor(String plotId) async {
    for (final r in await loadRiskPoints()) {
      if (r['plotId'] == plotId) return r;
    }
    return null;
  }

  /// บันทึก/อัปเดตจุดเสี่ยงของแปลง — type จาก backend riskLevels,
  /// severity 1-5, name/note พิมพ์เอง
  Future<void> saveRiskPoint({
    required String plotId,
    required String type,
    String? name,
    int? severity,
    String? note,
  }) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    final items = await loadRiskPoints();
    items.removeWhere((r) => r['plotId'] == plotId);
    items.add({
      'plotId': plotId,
      'type': type,
      'name': ?name,
      'severity': ?severity,
      'note': ?note,
      'updatedAt': DateTime.now().toIso8601String(),
    });
    await prefs.setString(_k(_riskKey), jsonEncode(items));
  });

  /// โหลด→แก้→บันทึกจุดเสี่ยงภายใต้ write queue เดียว —
  /// downloadRiskPoints merge ผ่านนี้ ไม่งั้น list ที่โหลดก่อน
  /// ผู้ใช้บันทึกจุดใหม่จะทับจุดนั้นหาย (load/save คนละขั้นกัน)
  Future<T> updateRiskPoints<T>(
    Future<T> Function(List<Map<String, dynamic>> items) transform,
  ) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    final items = await loadRiskPoints();
    final result = await transform(items);
    await prefs.setString(_k(_riskKey), jsonEncode(items));
    return result;
  });

  // ---- โครงการส่งเสริม — สำเนาในเครื่อง ส่งขึ้น PUT /plots/:id/project เมื่อออนไลน์ ----

  Future<List<Map<String, dynamic>>> _loadPlotProjects() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_k(_projectKey));
    if (raw == null) return [];
    try {
      return _decodeMapList(raw);
    } catch (_) {
      return [];
    }
  }

  /// โครงการที่เลือกไว้ของแปลง — {items: [ชื่อ], passed: bool}
  Future<Map<String, dynamic>?> plotProjectFor(String plotId) async {
    for (final r in await _loadPlotProjects()) {
      if (r['plotId'] == plotId) return r;
    }
    return null;
  }

  /// บันทึกรายการโครงการที่ติ๊ก — passed = ครบเกณฑ์บังคับแล้ว
  /// choices = ตัวเลือกย่อยต่อเกณฑ์ {ชื่อเกณฑ์: ชนิด} (เช่น ชนิดปุ๋ยอินทรีย์)
  Future<void> savePlotProject({
    required String plotId,
    required List<String> items,
    Map<String, String> choices = const {},
    required bool passed,
  }) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    final rows = await _loadPlotProjects();
    rows.removeWhere((r) => r['plotId'] == plotId);
    rows.add({
      'plotId': plotId,
      'items': items,
      'choices': choices,
      'passed': passed,
      'updatedAt': DateTime.now().toIso8601String(),
    });
    await prefs.setString(_k(_projectKey), jsonEncode(rows));
  });

  // ---- ยืนยันแปลงข้ามปี — สำเนาในเครื่อง ส่งขึ้น PUT /plots/:id/confirm เมื่อออนไลน์ ----

  Future<List<Map<String, dynamic>>> _loadParcelConfirms() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_k(_confirmKey));
    if (raw == null) return [];
    try {
      return _decodeMapList(raw);
    } catch (_) {
      return [];
    }
  }

  /// การยืนยันข้ามปีล่าสุดของแปลง (เก็บทับรายการเดิมต่อ plotId)
  Future<Map<String, dynamic>?> parcelConfirmFor(String plotId) async {
    for (final r in await _loadParcelConfirms()) {
      if (r['plotId'] == plotId) return r;
    }
    return null;
  }

  /// บันทึกยืนยันแปลงข้ามปี — รูป copy เข้า documents เหมือน
  /// รูปกิจกรรม/รูปแปลง กัน temp cache ถูกระบบล้าง
  Future<void> saveParcelConfirm({
    required String plotId,
    String? targetYear,
    String? status,
    String? note,
    List<String> photoPaths = const [],
    String? recordedBy,
  }) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    final rows = await _loadParcelConfirms();
    // เก็บรูป persist ของแถวเดิมไว้ลบทีหลัง — เขียนทับแล้ว
    // รูปเก่าที่ไม่ได้ใช้ต่อจะค้างดิสก์
    final oldPhotos = [
      for (final r in rows.where((r) => r['plotId'] == plotId))
        for (final p in r['photos'] is List ? r['photos'] as List : const [])
          '$p',
    ];
    final newPhotos = [for (final p in photoPaths) await persistPhoto(p)];
    rows.removeWhere((r) => r['plotId'] == plotId);
    rows.add({
      'plotId': plotId,
      'targetYear': ?targetYear,
      'status': ?status,
      'note': ?note,
      'photos': newPhotos,
      'recordedBy': ?recordedBy,
      'updatedAt': DateTime.now().toIso8601String(),
    });
    await prefs.setString(_k(_confirmKey), jsonEncode(rows));
    await _deleteUnreferenced(oldPhotos.where((p) => !newPhotos.contains(p)));
  });

  // ---- สถานะแปลงตัด — สำเนาในเครื่อง ส่งขึ้น PUT /plots/:id/cut เมื่อออนไลน์ ----

  Future<List<Map<String, dynamic>>> _loadCutStatus() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_k(_cutKey));
    if (raw == null) return [];
    try {
      return _decodeMapList(raw);
    } catch (_) {
      return [];
    }
  }

  /// สถานะตัดล่าสุดของแปลง — {status, startDate, endDate,
  /// estimateTons, cutCaneTons, updatedAt}
  Future<Map<String, dynamic>?> cutStatusFor(String plotId) async {
    for (final r in await _loadCutStatus()) {
      if (r['plotId'] == plotId) return r;
    }
    return null;
  }

  /// บันทึก/อัปเดตสถานะแปลงตัด — status = ชื่อตัวเลือกที่แสดง,
  /// statusCode = รหัสสถานะจาก backend (กัน label เปลี่ยน)
  Future<void> saveCutStatus({
    required String plotId,
    required String status,
    String? statusCode,
    String? startDate,
    String? endDate,
    String? estimateTons,
    String? cutCaneTons,
  }) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    final rows = await _loadCutStatus();
    rows.removeWhere((r) => r['plotId'] == plotId);
    rows.add({
      'plotId': plotId,
      'status': status,
      'statusCode': ?statusCode,
      'startDate': ?startDate,
      'endDate': ?endDate,
      'estimateTons': ?estimateTons,
      'cutCaneTons': ?cutCaneTons,
      'updatedAt': DateTime.now().toIso8601String(),
    });
    await prefs.setString(_k(_cutKey), jsonEncode(rows));
  });

  // ---- คิว PATCH ที่ค้างเพราะออฟไลน์ — retry เมื่อเน็ตกลับ ----

  Future<List<Map<String, dynamic>>> loadPendingEdits() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_k(_pendingEditKey));
    if (raw == null) return [];
    try {
      return _decodeMapList(raw);
    } catch (_) {
      return [];
    }
  }

  /// โหลด→แก้→บันทึกคิว pending ภายใต้ write queue เดียว —
  /// service ใช้ทั้ง queue (เพิ่ม/merge) และ flush (ส่งแล้วตัดออก)
  Future<T> updatePendingEdits<T>(
    Future<T> Function(List<Map<String, dynamic>> items) transform,
  ) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    final items = await loadPendingEdits();
    final result = await transform(items);
    await prefs.setString(_k(_pendingEditKey), jsonEncode(items));
    return result;
  });

  // ---- การแก้ไขที่ server ปฏิเสธตอน flush — เก็บไว้แจ้งผู้ใช้
  // ภายหลัง แทนที่จะทิ้งเงียบ (ข้อมูลที่ผู้ใช้ตั้งใจแก้ห้ามหาย
  // โดยไม่มีหลักฐาน) ----

  static const _maxFailedEdits = 50;

  /// รายการแก้ไขที่ flush แล้ว server ปฏิเสธ (เช่น 409 ซ้ำ /
  /// 410 ถูกลบ) — เก็บ plotId+body+สาเหตุ ให้ UI/ซัพพอร์ตดูย้อนได้
  Future<List<Map<String, dynamic>>> loadFailedEdits() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_k(_failedEditKey));
    if (raw == null) return [];
    try {
      return _decodeMapList(raw);
    } catch (_) {
      return [];
    }
  }

  /// เก็บ entry ที่ถูกปฏิเสธ — จำกัด [_maxFailedEdits] รายการ
  /// ล่าสุด กัน prefs โตไม่รู้จบ
  Future<void> recordFailedEdit(Map<String, dynamic> entry) =>
      _serialized(() async {
        final prefs = await SharedPreferences.getInstance();
        final items = await loadFailedEdits()
          ..add({...entry, 'failedAt': DateTime.now().toIso8601String()});
        while (items.length > _maxFailedEdits) {
          items.removeAt(0);
        }
        await prefs.setString(_k(_failedEditKey), jsonEncode(items));
        failedEditsCount.value = items.length;
      });

  /// ล้างรายการที่ปฏิเสธ — เรียกหลังผู้ใช้รับทราบ/แก้ไขแล้ว
  Future<void> clearFailedEdits() => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_k(_failedEditKey));
    failedEditsCount.value = 0;
  });

  /// โหลด→แก้→บันทึก failed list ภายใต้ write queue เดียว —
  /// retry/discard ต่อ entry ต้อง serialized ไม่งั้นสองจอ
  /// ที่เปิดพร้อมกันเขียนทับกัน
  Future<T> updateFailedEdits<T>(
    Future<T> Function(List<Map<String, dynamic>> items) transform,
  ) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    final items = await loadFailedEdits();
    final result = await transform(items);
    await prefs.setString(_k(_failedEditKey), jsonEncode(items));
    failedEditsCount.value = items.length;
    return result;
  });
}
