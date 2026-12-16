import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import 'package:brr/core/services/api_client.dart';
import 'package:brr/core/utils/fuzzy_search.dart';
import 'package:brr/features/map/data/location_service.dart';
import 'package:brr/features/map/data/parcel_service.dart';
import 'package:brr/features/map/data/satellite_thumb_service.dart';
import 'package:brr/features/map/models/sat_thumb.dart';
import 'package:brr/features/map/viewmodels/plot_download_viewmodel.dart';
import 'package:brr/features/plot_activities/models/plot_list_item.dart';

/// หน้ากิจกรรมแปลง — รายการแปลงแบบเพจ (30/ครั้ง) + ตัวกรองจาก backend
/// ตัวเลือกฟิลเตอร์ (ปี/เขต/ประเภทอ้อย) ดึงจาก /plots/years + /meta/options
/// ไม่ hardcode ค่าใน UI
class PlotActivitiesViewModel extends ChangeNotifier {
  PlotActivitiesViewModel(ParcelService service) : _service = service {
    unawaited(_loadFilterOptions());
    unawaited(refresh());
  }

  /// สร้างจาก session api — view ส่งแค่นี้ ไม่ต้องเห็น ParcelService
  PlotActivitiesViewModel.forApi(ApiClient? api) : this(ParcelService(api));

  final ParcelService _service;
  final LocationService _location = LocationService();

  /// loader รูปดาวเทียมให้ widget SatelliteThumb — view ไม่เห็น
  /// ชั้น data ตรงๆ
  SatThumbLoader get satThumb => SatelliteThumbService.load;

  /// สร้าง VM หน้าดาวน์โหลดข้อมูลแปลง (เลือกปีก่อนโหลด) —
  /// view ไม่เห็น ParcelService ตรงๆ เหมือน MapViewModel
  PlotDownloadViewModel createDownloadVm() => PlotDownloadViewModel(_service);

  /// ดาวน์โหลดข้อมูลแปลง+จุดเสี่ยงล่าสุด — ปุ่มข้างฟิลเตอร์
  /// จุดเสี่ยงพังไม่ขวางแปลง (refresh ทำต่อเสมอ)
  /// คืน error text เมื่อล้มเหลว ให้ view แจ้งผล
  Future<String?> downloadFresh() async {
    String? err;
    try {
      await _service.downloadRiskPoints();
    } catch (e) {
      err = '$e'.replaceFirst('Exception: ', '');
    }
    await refresh();
    return err ?? _error;
  }

  /// ตำแหน่งผู้ใช้ปัจจุบัน (ปุ่มโฟกัส GPS บนแผนที่ย่อ)
  Future<LatLng?> currentPosition() => _location.currentPosition();

  /// ความคลาดเคลื่อน (ม.) ของ fix ล่าสุด — วาดวงกลมรอบจุดผู้ใช้
  double? get lastAccuracy => _location.lastAccuracy;

  // ---------- ตัวเลือกฟิลเตอร์ (จาก backend) ----------
  List<String> _yearOptions = const [];
  List<String> _zoneOptions = const [];
  List<String> _caneTypeOptions = const [];
  bool _optionsLoaded = false;

  List<String> get yearOptions => _yearOptions;
  List<String> get zoneOptions => _zoneOptions;
  List<String> get caneTypeOptions => _caneTypeOptions;
  bool get optionsLoaded => _optionsLoaded;

  // ---------- ฟิลเตอร์ที่เลือก (เลือกได้หลายค่า) ----------
  // null = "ไม่มีปีการผลิต" — backend รองรับ nullYear ตรงๆ
  final Set<String?> _years = {};
  final Set<String> _zones = {};
  final Set<String> _caneTypes = {};
  final Set<bool> _planted = {}; // true=ปลูกแล้ว false=ยังไม่ปลูก
  final Set<String> _groupKinds =
      {}; // 'harvest'=กลุ่มตัด 'maintain'=กลุ่มบำรุง
  String _search = '';
  Timer? _searchDebounce;
  // เลขรุ่น fetch — refresh ใหม่ทำให้ loadMore ที่ค้างอยู่เป็น stale
  // ทิ้งผลลัพธ์ของมัน ไม่ให้ย้อนไป merge ทับรายการล่าสุด
  int _fetchEpoch = 0;

  Set<String?> get years => _years;
  Set<String> get zones => _zones;
  Set<String> get caneTypes => _caneTypes;
  Set<bool> get planted => _planted;
  Set<String> get groupKinds => _groupKinds;

  /// แสดงเลขรูทบนการ์ด — ไม่ยิงโหลดใหม่ แค่สลับข้อความ
  bool _showRoots = false;
  bool get showRoots => _showRoots;
  void toggleShowRoots() {
    _showRoots = !_showRoots;
    _safeNotify();
  }

  int get rootLabelCount =>
      _items.where((p) => p.rootNo != null && p.rootNo!.isNotEmpty).length;

  /// จำนวนค่าฟิลเตอร์ที่เลือกทั้งหมด — badge บนปุ่มฟิลเตอร์
  int get activeFilterCount =>
      _years.length +
      _zones.length +
      _caneTypes.length +
      _planted.length +
      _groupKinds.length;

  // ---------- รายการ + เพจจิเนชัน ----------
  List<PlotListItem> _items = const [];
  String? _nextCursor;
  int _total = 0;
  bool _loading = false;
  bool _loadingMore = false;
  String? _error;

  List<PlotListItem> get items => _items;
  bool get loading => _loading;
  bool get loadingMore => _loadingMore;
  bool get hasMore => _nextCursor != null;
  String? get error => _error;

  /// จำนวนแปลงทั้งหมดตามฟิลเตอร์ (จาก backend ไม่ใช่แค่ที่โหลดมา)
  int get total => _total;

  /// เวลาของข้อมูลที่กำลังแสดง — ของ cache = เวลาเขียนไฟล์, ของสด
  /// = เวลา fetch สำเร็จ; ป้าย "อัปเดตล่าสุด" กันงงตอนข้อมูลคลาด
  DateTime? _dataAsOf;
  DateTime? get dataAsOf => _dataAsOf;

  // ---------- แปลงที่เลือก (โฟกัสบนแผนที่ย่อ) ----------
  String? _selectedId;
  String? get selectedId => _selectedId;

  void select(String id) {
    _selectedId = _selectedId == id ? null : id;
    _safeNotify();
  }

  PlotListItem? get selected {
    if (_selectedId == null) return null;
    for (final p in _items) {
      if (p.id == _selectedId) return p;
    }
    return null;
  }

  Future<void> _loadFilterOptions() async {
    try {
      final index = await _service.fetchYearIndex();
      _yearOptions = index.years.keys.whereType<String>().toList()
        ..sort((a, b) => b.compareTo(a));
      _optionsLoaded = true;
    } catch (_) {}
    try {
      final options = await _service.fetchOptions();
      _zoneOptions = options.zones;
      _caneTypeOptions = options.caneTypes;
    } catch (_) {}
    _safeNotify();
  }

  /// ตัวกรอง/ค้นหาว่างหมด — cache list เก็บแค่ state นี้
  /// (filter อื่นคีย์เยอะไม่คุ้มเก็บ)
  bool get _filtersEmpty =>
      _years.isEmpty &&
      _zones.isEmpty &&
      _caneTypes.isEmpty &&
      _planted.isEmpty &&
      _groupKinds.isEmpty &&
      _search.isEmpty;

  Future<void> refresh() async {
    final epoch = ++_fetchEpoch;
    _loading = true;
    _error = null;
    _items = const [];
    _nextCursor = null;
    _safeNotify();
    // SWR — ตัวกรองว่าง: เสิร์ฟเพจเก่าจากเครื่องทันที (เปิดหน้า
    // เห็น list เลย ไม่มี skeleton ค้าง/ออฟไลน์ก็มีของโชว์)
    // แล้ว fetch สดมาทับต่อ
    if (_filtersEmpty) {
      final cached = await _service.loadCachedPlotsList();
      if (epoch != _fetchEpoch) return;
      if (cached != null) {
        _items = cached.items;
        _nextCursor = cached.nextCursor;
        _total = cached.total;
        // ป้าย "อัปเดตล่าสุด" ตามเวลาเขียน cache — รู้ว่าของที่เห็น
        // เก่าแค่ไหนระหว่างรอ fetch สด
        _dataAsOf = await _service.plotsListCacheTime();
        if (epoch != _fetchEpoch) return;
        _safeNotify();
      }
    }
    try {
      final page = await _fetch(
        cursor: null,
        // ค้นหลายคำ: เพจคำตัดช่องว่างมาก่อน → โชว์เลยไม่ต้องรอ
        // query ทีละคำ — ผล union ตัวเต็มทับต่อเมื่อเสร็จ
        onPartial: (p) {
          if (epoch != _fetchEpoch) return;
          _items = p.items;
          _nextCursor = p.nextCursor;
          _total = p.total;
          _safeNotify();
        },
      );
      if (epoch != _fetchEpoch) return;
      _items = page.items;
      _nextCursor = page.nextCursor;
      _total = page.total;
      _dataAsOf = DateTime.now();
    } catch (e) {
      if (epoch == _fetchEpoch) {
        _error = '$e'.replaceFirst('Exception: ', '');
      }
    }
    // epoch stale → refresh ใหม่กำลังทำงาน เป็นคนเคลียร์ _loading เอง
    if (epoch != _fetchEpoch) return;
    _loading = false;
    _safeNotify();
  }

  Future<void> loadMore() async {
    if (_nextCursor == null || _loadingMore || _loading) return;
    final epoch = _fetchEpoch;
    _loadingMore = true;
    _safeNotify();
    try {
      final page = await _fetch(cursor: _nextCursor);
      // refresh มาแทรกระหว่างรอ → ผลของเพจเก่าไม่เอามาต่อ list ใหม่
      if (epoch != _fetchEpoch) return;
      _items = [..._items, ...page.items];
      _nextCursor = page.nextCursor;
      _total = page.total;
    } catch (e) {
      if (epoch == _fetchEpoch) {
        _error = '$e'.replaceFirst('Exception: ', '');
      }
    } finally {
      // finally ไม่ใช่ tail ปกติ — return ตอน epoch stale ข้างบน
      // ก็ต้องเคลียร์ flag ไม่งั้น _loadingMore ค้างตลอด (ปุ่มตาย)
      _loadingMore = false;
      _safeNotify();
    }
  }

  Future<PlotPage> _fetch({
    required String? cursor,
    void Function(PlotPage)? onPartial,
  }) {
    // server เทียบ ilike ตรงเป๊ะรวมช่องว่าง — ค้นหลายคำเลียน
    // looseContains (trick เดียวกับ searchParcels ของแผนที่):
    // ยิงคำตัดช่องว่าง + ทีละคำแล้วเอาตัวที่เจอทุกคำ
    final tokens = _search
        .split(RegExp(r'\s+'))
        .where((x) => x.isNotEmpty)
        .toSet()
        .toList();
    if (cursor != null) {
      return _fetchPlots(
        cursor: cursor,
        search: _search.isEmpty ? null : _search,
      );
    }
    // คำเดียว — compact ตรงกับ token อยู่แล้ว เหลือแค่ fallback
    // เผื่อพิมพ์ผิด (วรรณยุกต์/ไม่เว้นวรรค)
    if (tokens.length <= 1) {
      return _fetchPlotsWithFallback(_search.isEmpty ? null : _search);
    }
    return _fetchLoose(tokens, onPartial: onPartial);
  }

  Future<PlotPage> _fetchPlots({
    required String? cursor,
    required String? search,
  }) => _service.fetchPlots(
    limit: 30,
    cursor: cursor,
    years: _years.isEmpty ? null : {..._years},
    zones: _zones,
    caneTypes: _caneTypes,
    planted: _planted,
    groupKinds: _groupKinds,
    search: search,
  );

  /// ค้นคำเดียว — ผลว่าง → ลอง variant เผื่อพิมพ์ผิดต่อ
  /// ("อ่อย"→"อ้อย" / "แปลงบ"→"แปลง บ" server เทียบ ilike ดิบ
  /// ไม่เจอ) merge เพจของทุก variant ที่เจอ
  Future<PlotPage> _fetchPlotsWithFallback(String? search) async {
    final page = await _fetchPlots(cursor: null, search: search);
    if (page.items.isNotEmpty || search == null) return page;
    final variants = thaiSearchVariants(search);
    if (variants.isEmpty) return page;
    final parts = await Future.wait([
      for (final v in variants) _fetchPlots(cursor: null, search: v),
    ]);
    final seen = {for (final i in page.items) i.id};
    final items = [...page.items];
    for (final pg in parts) {
      for (final i in pg.items) {
        if (seen.add(i.id)) items.add(i);
      }
    }
    return (items: items, nextCursor: null, total: items.length);
  }

  /// ค้นหลายคำ — ผลคำตัดช่องว่างก่อน ต่อด้วยแปลงที่เจอทุกคำ
  /// (ไม่มี nextCursor เพราะผลมาจากหลาย query รวมกัน paginate
  /// ต่อไม่ได้ — ปกติผลค้นแคบอยู่แล้ว)
  /// [onPartial] แจ้งผลเพจคำตัดช่องว่างทันทีที่ได้ — UI โชว์ก่อน
  /// ไม่ต้องรอ query ทีละคำเสร็จ
  Future<PlotPage> _fetchLoose(
    List<String> tokens, {
    void Function(PlotPage)? onPartial,
  }) async {
    final compact = _search.replaceAll(RegExp(r'\s+'), '');
    final compactF = _fetchPlotsWithFallback(compact);
    if (onPartial != null) {
      unawaited(
        compactF.then((p) {
          try {
            onPartial(p);
          } catch (_) {}
        }, onError: (_) {}),
      );
    }
    final pages = await Future.wait([
      compactF,
      for (final tok in tokens.take(4)) _fetchPlotsWithFallback(tok),
    ]);
    final items = <PlotListItem>[...pages.first.items];
    final seen = {for (final i in items) i.id};
    var inter = pages[1].items;
    for (final pg in pages.skip(2)) {
      final ids = {for (final i in pg.items) i.id};
      inter = [
        for (final i in inter)
          if (ids.contains(i.id)) i,
      ];
    }
    for (final i in inter) {
      if (seen.add(i.id)) items.add(i);
    }
    return (items: items, nextCursor: null, total: items.length);
  }

  /// ช่องค้นหา — debounce 400ms กันยิง API ทุก keystroke
  void setSearch(String v) {
    _search = v.trim();
    _searchDebounce?.cancel();
    _searchDebounce = Timer(
      const Duration(milliseconds: 400),
      () => unawaited(refresh()),
    );
  }

  /// กดค้นบนคีย์บอร์ด/ไอคอนแว่นขยาย — ยิงทันทีไม่รอ debounce
  void submitSearch() {
    _searchDebounce?.cancel();
    unawaited(refresh());
  }

  // ---------- set ฟิลเตอร์แล้วรีเฟรช ----------
  /// apply ครั้งเดียวจาก filter sheet — refresh รอบเดียวไม่ยิงซ้ำ
  void applyFilters({
    required Set<String?> years,
    required Set<String> zones,
    required Set<String> caneTypes,
    required Set<bool> planted,
    required Set<String> groupKinds,
  }) => _apply(() {
    _years
      ..clear()
      ..addAll(years);
    _zones
      ..clear()
      ..addAll(zones);
    _caneTypes
      ..clear()
      ..addAll(caneTypes);
    _planted
      ..clear()
      ..addAll(planted);
    _groupKinds
      ..clear()
      ..addAll(groupKinds);
  });

  void clearFilters() => _apply(() {
    _years.clear();
    _zones.clear();
    _caneTypes.clear();
    _planted.clear();
    _groupKinds.clear();
  });

  void _apply(void Function() change) {
    change();
    _safeNotify();
    unawaited(refresh());
  }

  bool _disposed = false;

  /// fetch/timer ที่กลับมาหลังหน้าปิด — notify บน VM ที่ disposed
  /// แล้ว crash "used after disposed" ข้ามเงียบๆ แทน
  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _searchDebounce?.cancel();
    super.dispose();
  }
}
