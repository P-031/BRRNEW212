import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:brr/features/all_areas_map/data/area_db.dart';
import 'package:brr/features/all_areas_map/data/local_plot_cache.dart';
import 'package:brr/features/all_areas_map/data/area_map_service.dart';
import 'package:brr/features/all_areas_map/data/area_parse_worker.dart';
import 'package:brr/features/all_areas_map/data/area_row.dart';
import 'package:brr/features/all_areas_map/data/area_tile_source.dart';
import 'package:brr/features/all_areas_map/models/area_map_model.dart';
import 'package:brr/features/all_areas_map/models/geo_point.dart';
import 'package:brr/features/all_areas_map/models/production_year_model.dart';
import 'package:brr/features/all_areas_map/models/zone_model.dart';
import 'package:brr/features/map/data/location_service.dart';

class MapCameraMove {
  const MapCameraMove({
    required this.token,
    this.center,
    this.zoom,
    this.fit = const [],
  });

  final int token;
  final GeoPoint? center;
  final double? zoom;
  final List<GeoPoint> fit;
}

/// แผนที่แปลงทั้งหมด (API เครื่องพี่เลี้ยง)
/// ปีละ 3–4 หมื่นแปลง: โหลดทีละหน้าลง SQLite (area_db) แล้ววาดเป็นช่องแผนที่
/// (TileOverlay) — ไม่ถือแปลงทั้งหมดไว้ใน RAM และไม่สร้าง Polygon ทีละแปลง
class AllAreasMapViewModel extends ChangeNotifier {
  AllAreasMapViewModel(
    this._service,
    this._location, {
    Future<AreaDb> Function()? openDb,
  }) : _openDb = openDb ?? AreaDb.open;

  final AreaMapService _service;
  final LocationService _location;
  final Future<AreaDb> Function() _openDb;

  /// แปลงต่อหน้า (~0.95 MB/หน้า) — วัดโหลดตามเขตจากโน้ตบุ๊ก (15 ธ.ค. 2026):
  /// 200×4 ≈ 720–780 แปลง/วินาที, 300×6 ≈ 1,100–1,300, 500×6–8 ≈ 1,060–1,950 (แกว่งมาก)
  /// 300 เร็วพอ ๆ กับ 500 แต่ก้อนเล็กกว่า — แปลงทีละหน้าใน isolate เดียว RAM ไม่พุ่ง
  static const pageSize = 300;

  /// ยิงพร้อมกันกี่หน้า — 6 เร็วกว่า 4 ชัดเจน, 8 ไม่เร็วขึ้นอีก (เซิร์ฟเวอร์อิ่มแล้ว)
  static const syncConcurrency = 6;

  /// ข้อมูลในเครื่องเก่ากว่านี้ ค่อยโหลดใหม่เบื้องหลังตอนเปิดหน้า/เปลี่ยนปี
  static const staleAfter = Duration(minutes: 30);

  static const _pageRetries = 2;

  /// ยังไม่มีปีการผลิต/ข้อมูลอะไรให้แสดง
  bool loading = false;

  /// กำลังโหลดแปลงจาก API ลงเครื่อง (เบื้องหลัง)
  bool syncing = false;
  int syncDone = 0;
  int syncTotal = 0;

  bool loadingDetail = false;
  String? error;
  String? notice;
  String? detailError;

  List<ProductionYearModel> years = const [];
  List<ZoneModel> zones = const [];
  List<List<GeoPoint>> zoneRings = const [];
  List<(String, String)> approveOptions = const [];
  List<(String, String)> plantOptions = const [];

  String? yearId;
  String? zoneId;
  String? approveSts;
  String? mainPlantCategory;
  String searchText = '';

  /// จำนวนแปลงในเครื่องที่ตรงตัวกรอง
  int total = 0;

  /// เปลี่ยนเมื่อข้อมูลหรือตัวกรองเปลี่ยน — หน้าจอล้าง cache ช่องแผนที่ตามเลขนี้
  int tileRevision = 0;

  String? selectedId;
  AreaMapModel? _selected;
  AreaDetailModel? detail;
  bool showDetail = false;

  String mapType = 'hybrid';
  bool legendOpen = false;

  MapCameraMove? cameraMove;
  int _cameraToken = 0;
  int _filterGen = 0;
  int _syncGen = 0;
  int _selectGen = 0;
  String? _syncScope;
  bool _disposed = false;
  Timer? _progressTimer;

  GeoPoint? myLocation;

  AreaMapModel? get selected => _selected;

  bool get hasData => total > 0;

  AreaFilter? get filter {
    final year = yearId;
    if (year == null) return null;
    return AreaFilter(
      year: year,
      zoneId: zoneId,
      approveSts: approveSts,
      mainPlantCategory: mainPlantCategory,
      search: searchText,
    );
  }

  String get countLabel {
    if (syncing && syncTotal > 0) {
      return 'แสดง $total แปลง · กำลังโหลด $syncDone / $syncTotal';
    }
    if (syncing) return 'แสดง $total แปลง · กำลังโหลด…';
    return 'แสดง $total แปลง';
  }

  double? get syncProgress {
    if (!syncing || syncTotal <= 0) return null;
    return (syncDone / syncTotal).clamp(0.0, 1.0);
  }

  /// ช่องแผนที่หนึ่งช่อง (PNG) จาก SQLite — TileProvider ของหน้าจอเรียก
  Future<Uint8List?> loadTile(int x, int y, int zoom) async {
    final current = filter;
    if (current == null) return null;
    return renderAreaTile(
      x: x,
      y: y,
      zoom: zoom,
      filter: current,
      revision: tileRevision,
    );
  }

  Future<void> loadInitial() async {
    loading = true;
    error = null;
    notice = null;
    notifyListeners();
    try {
      await _loadYears();
      if (_disposed) return;
      await _loadZones();
      if (_disposed) return;
      await _refreshLocal(fit: true);
      unawaited(_loadZoneRings());
    } catch (e) {
      error = e.toString();
    }
    loading = false;
    if (yearId == null && error == null) error = 'ไม่พบปีการผลิต';
    notifyListeners();
    unawaited(_ensureSync(force: false));
  }

  /// ปุ่มลองใหม่ — ถ้ามีปีอยู่แล้ว บังคับโหลดแปลงใหม่ทันที
  Future<void> retry() async {
    if (years.isEmpty) {
      await loadInitial();
      return;
    }
    error = null;
    notifyListeners();
    await _ensureSync(force: true);
  }

  /// ปุ่มโหลดล่าสุด — โหลดใหม่ทั้งปี (หรือทั้งเขตที่เลือก) จากเครื่องพี่เลี้ยง
  Future<void> refresh() => _ensureSync(force: true);

  Future<void> selectYear(String id) async {
    if (yearId == id) return;
    yearId = id;
    zoneId = null;
    approveOptions = const [];
    plantOptions = const [];
    zoneRings = const [];
    _clearSelection();
    notifyListeners();
    try {
      await _loadZones();
    } catch (e) {
      notice = e.toString();
    }
    await _refreshLocal(fit: true);
    unawaited(_ensureSync(force: false));
  }

  Future<void> selectZone(String? id) async {
    zoneId = (id == null || id.isEmpty) ? null : id;
    ZoneModel? zone;
    for (final item in zones) {
      if (item.id == zoneId) zone = item;
    }
    if (zone?.center != null) {
      _moveCamera(center: zone!.center, zoom: 13);
    }
    _clearSelection();
    await _refreshLocal(fit: zone?.center == null);
    unawaited(_loadZoneRings());
    unawaited(_ensureSync(force: false));
  }

  Future<void> selectApprove(String? value) async {
    approveSts = (value == null || value.isEmpty) ? null : value;
    _clearSelection();
    await _refreshLocal(fit: true);
    unawaited(_loadZoneRings());
  }

  Future<void> selectPlantCategory(String? value) async {
    mainPlantCategory = (value == null || value.isEmpty) ? null : value;
    _clearSelection();
    await _refreshLocal(fit: true);
    unawaited(_loadZoneRings());
  }

  /// ค้นจากสำเนาในเครื่อง — รหัสแปลง ชื่อ/รหัสชาวไร่ ชื่อแปลง
  Future<void> search(String raw) async {
    searchText = raw.trim();
    _clearSelection();
    await _refreshLocal(fit: true);
    unawaited(_loadZoneRings());
    final current = filter;
    if (searchText.isEmpty || current == null) return;
    if (total == 0) {
      notice = syncing
          ? 'ยังไม่พบแปลงที่ค้นหา — กำลังโหลดแปลงอยู่ ลองค้นอีกครั้งเมื่อโหลดเสร็จ'
          : 'ไม่พบแปลงที่ค้นหา';
      notifyListeners();
      return;
    }
    final db = await _openDb();
    final row = await db.firstMatch(current);
    if (row == null || _disposed) return;
    await selectArea('${row['id']}');
  }

  /// แตะแผนที่ — หาแปลงที่จุดนั้นจาก SQLite (กรอบ + point-in-polygon)
  /// ใช้ได้ทุกระดับซูม ซูมไกลมีระยะเผื่อ 12 พิกเซล
  Future<void> tapAt(double lat, double lng, double zoom) async {
    final current = filter;
    if (current == null) return;
    final tolerance = tapToleranceDegrees(zoom);
    final db = await _openDb();
    final rows = await db.queryBox(
      current,
      lng - tolerance,
      lat - tolerance,
      lng + tolerance,
      lat + tolerance,
      columns: const ['id', 'min_lng', 'min_lat', 'max_lng', 'max_lat', 'ring'],
      limit: 300,
    );
    final id = pickAreaAt(rows, lat, lng, tolerance: tolerance);
    if (id == null) {
      clearSelection();
      return;
    }
    await selectArea(id);
  }

  Future<void> selectArea(String id) async {
    final year = yearId;
    if (year == null) return;
    final gen = ++_selectGen;
    final db = await _openDb();
    final row = await db.rowById(year, id);
    if (gen != _selectGen || _disposed) return;
    if (row == null) {
      clearSelection();
      return;
    }
    selectedId = id;
    _selected = areaFromRow(row);
    showDetail = false;
    detail = null;
    detailError = null;
    notifyListeners();
  }

  void clearSelection() {
    _clearSelection();
    notifyListeners();
  }

  void _clearSelection() {
    _selectGen++;
    selectedId = null;
    _selected = null;
    showDetail = false;
    detail = null;
  }

  Future<void> loadDetail() async {
    final id = selectedId;
    if (id == null) return;
    loadingDetail = true;
    detailError = null;
    showDetail = true;
    notifyListeners();
    try {
      detail = await _service.fetchArea(id);
    } catch (e) {
      detailError = e.toString();
    } finally {
      loadingDetail = false;
      notifyListeners();
    }
  }

  void clearNotice() {
    notice = null;
    notifyListeners();
  }

  void closeDetail() {
    showDetail = false;
    notifyListeners();
  }

  void cycleMapType() {
    mapType = switch (mapType) {
      'hybrid' => 'satellite',
      'satellite' => 'normal',
      _ => 'hybrid',
    };
    notifyListeners();
  }

  void toggleLegend() {
    legendOpen = !legendOpen;
    notifyListeners();
  }

  Future<void> locateMe() async {
    final point = await _location.currentPosition();
    if (point == null) {
      notice = 'หาตำแหน่งปัจจุบันไม่ได้ — ตรวจสิทธิ์ตำแหน่ง';
      notifyListeners();
      return;
    }
    myLocation = GeoPoint(point.latitude, point.longitude);
    notice = null;
    _moveCamera(center: myLocation, zoom: 16);
    notifyListeners();
  }

  // ---------------------------------------------------------------- ปี / เขต

  /// ปีการผลิตจาก API — ออฟไลน์ใช้รายการที่จำไว้ครั้งก่อน
  Future<void> _loadYears() async {
    final db = await _openDb();
    try {
      years = await _service.fetchYears();
      await db.setMeta(
        'years',
        jsonEncode([
          for (final y in years)
            {'id': y.id, 'name': y.name, 'setActive': y.active ? 'Y' : 'N'},
        ]),
      );
      // แปลงที่สร้าง/กู้คืนตอนยังไม่รู้ id ปี — รู้แล้วเขียนลง cache ให้ขึ้นแผนที่
      if (await flushPendingCreatedPlots() > 0) tileRevision++;
    } catch (e) {
      final cached = _decodeList(await db.getMeta('years'));
      if (cached.isEmpty) rethrow;
      years = [for (final item in cached) ProductionYearModel.fromJson(item)];
      notice = 'ออฟไลน์ — แสดงแปลงที่เคยโหลดไว้ในเครื่อง';
    }
    final current = yearId;
    if (current != null && years.any((y) => y.id == current)) return;
    ProductionYearModel? active;
    for (final year in years) {
      if (year.active) {
        active = year;
        break;
      }
    }
    yearId = active?.id ?? (years.isEmpty ? null : years.first.id);
  }

  Future<void> _loadZones() async {
    final year = yearId;
    if (year == null) {
      zones = const [];
      return;
    }
    final db = await _openDb();
    try {
      zones = await _service.fetchZones(year);
      await db.setMeta(
        'zones:$year',
        jsonEncode([
          for (final z in zones)
            {
              'id': z.id,
              'name': z.name,
              'lat': z.center?.lat,
              'lng': z.center?.lng,
            },
        ]),
      );
    } catch (_) {
      final cached = _decodeList(await db.getMeta('zones:$year'));
      zones = [for (final item in cached) ZoneModel.fromJson(item)];
    }
  }

  Future<void> _loadZoneRings() async {
    final zone = zoneId;
    final year = yearId;
    final filtered =
        (approveSts != null && approveSts!.isNotEmpty) ||
        (mainPlantCategory != null && mainPlantCategory!.isNotEmpty) ||
        searchText.isNotEmpty;
    if (zone == null || year == null || filtered) {
      if (zoneRings.isNotEmpty) {
        zoneRings = const [];
        notifyListeners();
      }
      return;
    }
    try {
      final rings = await _service.fetchZoneCoordinates(
        zoneId: zone,
        productionYear: year,
      );
      if (zoneId != zone || yearId != year) return;
      zoneRings = rings;
    } catch (_) {
      zoneRings = const [];
    }
    notifyListeners();
  }

  // ------------------------------------------------------------- ข้อมูลในเครื่อง

  /// นับใหม่ + ตัวเลือกตัวกรอง + เปลี่ยนเลขช่องแผนที่ (ให้วาดใหม่)
  /// [options] = false ข้ามการ GROUP BY ตัวเลือกตัวกรอง (ระหว่างโหลด ทำครั้งเดียวตอนจบ)
  Future<void> _refreshLocal({bool fit = false, bool options = true}) async {
    final current = filter;
    final gen = ++_filterGen;
    if (current == null) {
      total = 0;
      tileRevision++;
      notifyListeners();
      return;
    }
    final db = await _openDb();
    final count = await db.count(current);
    final approve = options
        ? await db.approveOptions(current.year)
        : approveOptions;
    final plant = options ? await db.plantOptions(current.year) : plantOptions;
    final box = fit && count > 0 ? await db.bounds(current) : null;
    if (gen != _filterGen || _disposed) return;
    total = count;
    approveOptions = approve;
    plantOptions = plant;
    tileRevision++;
    if (box != null) {
      _moveCamera(fit: [GeoPoint(box.s, box.w), GeoPoint(box.n, box.e)]);
    }
    notifyListeners();
  }

  // ------------------------------------------------------------------ ซิงก์

  String _syncKey(String year, String? zone) => 'synced:$year:${zone ?? '*'}';

  bool _alive(int gen) => gen == _syncGen && !_disposed;

  Future<bool> _fresh(AreaDb db, String year, String? zone) async {
    final keys = [_syncKey(year, null), if (zone != null) _syncKey(year, zone)];
    for (final key in keys) {
      final at = DateTime.tryParse(await db.getMeta(key) ?? '');
      if (at != null && DateTime.now().difference(at) < staleAfter) return true;
    }
    return false;
  }

  /// โหลดแปลงของปี (หรือเขตที่เลือก) ลงเครื่อง ทีละ [pageSize] พร้อมกัน [syncConcurrency] หน้า
  /// ระหว่างโหลดยังเห็นข้อมูลเดิมในเครื่องได้ตลอด — ลบแปลงที่หายไปเฉพาะตอนโหลดครบ
  /// จุดกลางกล้องล่าสุด — โหลดเขตที่ใกล้จอก่อน
  double? _focusLat;
  double? _focusLng;

  /// หน้าจอเรียกตอนกล้องหยุด (ไม่ต้อง notify)
  void setFocus(double lat, double lng) {
    _focusLat = lat;
    _focusLng = lng;
  }

  /// ลำดับเขตที่จะโหลด — ใกล้จุดกลางจอก่อน; ไม่มีรายการเขต = โหลดทั้งปีแบบเดิม
  List<String?> _zoneOrder() {
    final list = [
      for (final z in zones)
        if (z.id.isNotEmpty) z,
    ];
    if (list.isEmpty) return const [null];
    final lat = _focusLat;
    final lng = _focusLng;
    if (lat != null && lng != null) {
      double gap(ZoneModel z) {
        final c = z.center;
        if (c == null) return double.infinity;
        final dx = c.lng - lng;
        final dy = c.lat - lat;
        return dx * dx + dy * dy;
      }

      list.sort((a, b) => gap(a).compareTo(gap(b)));
    }
    return [for (final z in list) z.id];
  }

  /// โหลดแปลงของปี (หรือเขตที่เลือก) ลงเครื่อง ทีละ [pageSize] พร้อมกัน [syncConcurrency] หน้า
  /// ไม่เลือกเขต = ไล่โหลดทีละเขต (zoneId) แทนทั้งปีก้อนเดียว — วัดจริง:
  /// API ทั้งปีหน้าแรก ๆ ~1.3 s แต่เลยแปลงที่ ~10,000 ไปแล้ว ~3–4 s/หน้า (OFFSET ฝั่งเซิร์ฟเวอร์)
  /// ส่วนแบ่งตามเขต offset ไม่เกินไม่กี่พัน ~1.5–1.9 s/หน้าตลอด
  /// ระหว่างโหลดยังเห็นข้อมูลเดิมในเครื่องได้ตลอด — ลบแปลงที่หายไปเฉพาะตอนโหลดครบ
  Future<void> _ensureSync({required bool force}) async {
    final year = yearId;
    if (year == null || _disposed) return;
    final zone = zoneId;
    final scope = '$year|${zone ?? '*'}';
    final running = _syncScope;
    if (!force &&
        running != null &&
        (running == '$year|*' || running == scope)) {
      return;
    }
    final db = await _openDb();
    if (!force && await _fresh(db, year, zone)) {
      // ปีใหม่ยังสดอยู่ แต่ยังโหลดปีเก่าค้าง — หยุดตัวเก่า
      if (_syncScope != null &&
          _syncScope != '$year|*' &&
          _syncScope != scope) {
        _cancelSync();
      }
      return;
    }
    if (_disposed) return;

    final gen = ++_syncGen;
    _syncScope = scope;
    syncing = true;
    syncDone = 0;
    syncTotal = 0;
    error = null;
    notifyListeners();
    final hadData = total > 0;
    final runGen = DateTime.now().millisecondsSinceEpoch;
    final clock = Stopwatch()..start();
    _redrawStep = 0;
    _totalsKnown = false;
    _sinceRedraw
      ..reset()
      ..start();
    try {
      final scopes = zone != null ? <String?>[zone] : _zoneOrder();
      // งาน = (เขต, หน้า) — หน้า 1 ของทุกเขตก่อน (รู้จำนวนหน้า) แล้วค่อยต่อหน้าที่เหลือ
      final jobs = <(String?, int)>[for (final z in scopes) (z, 1)];
      var cursor = 0;
      var pendingFirst = scopes.length;
      var fitted = hadData;
      Object? failure;

      Future<void> worker() async {
        while (_alive(gen) && failure == null) {
          if (cursor >= jobs.length) {
            if (pendingFirst <= 0) return;
            await Future<void>.delayed(const Duration(milliseconds: 60));
            continue;
          }
          final (jobZone, page) = jobs[cursor++];
          try {
            final result = await _fetchPage(year, jobZone, page, runGen);
            if (!_alive(gen)) return;
            final insertClock = Stopwatch()..start();
            await db.upsert(result.rows);
            final insertMs = insertClock.elapsedMilliseconds;
            if (page == 1) {
              syncTotal += result.total;
              for (var p = 2; p <= result.lastPage; p++) {
                jobs.add((jobZone, p));
              }
            }
            syncDone += result.rows.length;
            _logPage(jobZone, page, result, insertMs);
            if (!fitted && result.rows.isNotEmpty && yearId == year) {
              fitted = true;
              _sinceRedraw
                ..reset()
                ..start();
              await _refreshLocal(fit: true, options: false);
            } else {
              _onPageStored(redraw: !hadData);
            }
          } catch (e) {
            failure ??= e;
          } finally {
            if (page == 1) {
              pendingFirst--;
              _totalsKnown = pendingFirst <= 0;
            }
          }
        }
      }

      await Future.wait([for (var i = 0; i < syncConcurrency; i++) worker()]);
      if (!_alive(gen)) return;
      if (failure != null) throw failure!;
      await db.deleteStale(year: year, zoneId: zone, gen: runGen);
      await db.setMeta(_syncKey(year, zone), DateTime.now().toIso8601String());
      if (kDebugMode) {
        debugPrint(
          '[areas] sync done year=$year zone=${zone ?? '*'} rows=$syncDone/$syncTotal '
          'zones=${scopes.length} ${(clock.elapsedMilliseconds / 1000).toStringAsFixed(1)}s',
        );
      }
    } catch (e) {
      if (_alive(gen)) {
        if (kDebugMode) {
          debugPrint('[areas] sync failed after $syncDone rows: $e');
        }
        if (total > 0 || syncDone > 0) {
          notice = 'โหลดแปลงล่าสุดไม่ครบ — แสดงข้อมูลที่มีในเครื่อง ($e)';
        } else {
          error = e.toString();
        }
      }
    } finally {
      if (gen == _syncGen && !_disposed) {
        _syncScope = null;
        syncing = false;
        _progressTimer?.cancel();
        await _refreshLocal();
      }
    }
  }

  void _logPage(String? zone, int page, AreaPageRows r, int insertMs) {
    if (!kDebugMode) return;
    debugPrint(
      '[areas] z=${zone ?? '*'} p$page/${r.lastPage} rows=${r.rows.length} '
      'fetch=${r.fetchMs}ms parse=${r.parseMs}ms insert=${insertMs}ms '
      'done=$syncDone/$syncTotal',
    );
  }

  void _cancelSync() {
    _syncGen++;
    _syncScope = null;
    syncing = false;
    _progressTimer?.cancel();
    notifyListeners();
  }

  Future<AreaPageRows> _fetchPage(
    String year,
    String? zone,
    int page,
    int runGen,
  ) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await _service.fetchAreaRows(
          page: page,
          perPage: pageSize,
          productionYear: year,
          zoneId: zone,
          gen: runGen,
        );
      } catch (_) {
        if (attempt >= _pageRetries) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 700 * (attempt + 1)));
      }
    }
  }

  /// วาดช่องแผนที่ใหม่ระหว่างโหลดครั้งแรกแค่ที่สัดส่วนเหล่านี้ของทั้งหมด (+หน้าแรก +ตอนจบ)
  /// ทุกครั้งที่วาดใหม่ ทุกช่องบนจอต้องถาม SQLite ใหม่ (คิวเดียวกับการเขียน) — ยิ่งบ่อยยิ่งมีช่วงสะดุด
  /// เดิม: ทุก 1.5 s (รอบ 1) → ทุก 5,000 แถว (รอบ 2, ~6 ครั้ง/ปี) → ตอนนี้ 2 ครั้ง
  static const redrawAt = [0.3, 0.65];
  static const redrawMinGap = Duration(seconds: 8);
  int _redrawStep = 0;
  bool _totalsKnown = false;
  final Stopwatch _sinceRedraw = Stopwatch();

  /// รวบการอัปเดตจอระหว่างโหลด — ตัวเลขความคืบหน้าทุก 1.5 s (ไม่แตะฐานข้อมูล)
  /// [redraw] = เครื่องยังไม่มีข้อมูลเลย ให้ช่องแผนที่วาดแปลงที่เพิ่งมาเป็นช่วง ๆ
  /// (มีข้อมูลเดิมอยู่แล้วจะวาดใหม่ครั้งเดียวตอนโหลดเสร็จ ไม่ให้แผนที่กระพริบ)
  void _onPageStored({required bool redraw}) {
    if (redraw &&
        _totalsKnown &&
        _redrawStep < redrawAt.length &&
        syncDone >= syncTotal * redrawAt[_redrawStep] &&
        _sinceRedraw.elapsed >= redrawMinGap) {
      while (_redrawStep < redrawAt.length &&
          syncDone >= syncTotal * redrawAt[_redrawStep]) {
        _redrawStep++;
      }
      _sinceRedraw
        ..reset()
        ..start();
      if (kDebugMode) debugPrint('[areas] redraw at $syncDone/$syncTotal');
      unawaited(_refreshLocal(options: false));
      return;
    }
    if (_progressTimer?.isActive ?? false) return;
    _progressTimer = Timer(const Duration(milliseconds: 1500), notifyListeners);
  }

  void _moveCamera({
    GeoPoint? center,
    double? zoom,
    List<GeoPoint> fit = const [],
  }) {
    _cameraToken += 1;
    cameraMove = MapCameraMove(
      token: _cameraToken,
      center: center,
      zoom: zoom,
      fit: fit,
    );
  }

  List<Map<String, dynamic>> _decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final body = jsonDecode(raw);
      if (body is! List) return const [];
      return [
        for (final item in body)
          if (item is Map) Map<String, dynamic>.from(item),
      ];
    } catch (_) {
      return const [];
    }
  }

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _syncGen++;
    _filterGen++;
    _progressTimer?.cancel();
    clearAreaTileCache();
    AreaParseWorker.close();
    super.dispose();
  }
}
