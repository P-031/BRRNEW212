import 'package:flutter/foundation.dart';

import 'package:brr/features/map/data/parcel_service.dart';
import 'package:brr/features/map/models/parcel.dart';

/// ผลลัพธ์ที่หน้าดาวน์โหลด pop กลับให้หน้าแผนที่ — payload แปลง
/// ที่โหลดมา + ชุดปีที่ผู้ใช้ติ๊กไว้ (ใช้กรองต่อบนแผนที่)
typedef PlotDownloadResult = ({
  ParcelPage page,
  Set<String?> selected,
  bool local,
});

/// ViewModel for the plot-download selection screen — owns the year
/// index, the checked set, download progress and the offline cache
/// fallback. The view only renders this state and pops the result.
class PlotDownloadViewModel extends ChangeNotifier {
  PlotDownloadViewModel(ParcelService service, {Set<String?>? selected})
    : _service = service,
      _preset = selected {
    loadIndex();
  }

  final ParcelService _service;

  /// ปีที่แผนที่กำลังแสดง — เปิดหน้านี้ซ้ำให้ติ๊กชุดเดิมไว้
  /// null = ครั้งแรก ติ๊กทุกปี
  final Set<String?>? _preset;

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  /// จำนวนแปลงต่อปีจาก server (ไม่รวม draft) — null ขณะโหลดรอบแรก.
  Map<String?, int>? _serverYears;
  List<Parcel> _drafts = const [];
  String? _error;

  /// true ขณะกำลังดาวน์โหลดขอบแปลงจริงหลังกดปุ่ม.
  bool _downloading = false;
  String? _downloadError;

  /// ความคืบหน้าดาวน์โหลด — received bytes / total (null = ไม่ทราบขนาด).
  int _received = 0;
  int? _total;

  /// true ตอนรับ bytes ครบแล้วกำลัง gunzip+parse — UI เปลี่ยนเป็น
  /// "กำลังเตรียมข้อมูล" แทนที่จะปล่อยให้ดูเหมือนค้างที่ 100%
  bool _processing = false;

  /// true เมื่อผลที่ได้มาจากฐานข้อมูลในเครื่อง (SQLite) — แผนที่จะอ่านจากเครื่องต่อ
  bool _usedLocal = false;
  bool get usedLocal => _usedLocal;

  /// รายการปีมาจากเครื่อง เพราะขอเซิร์ฟเวอร์ไม่ได้ — ปุ่มเปิดแผนที่จากสำเนา
  bool _fromDevice = false;
  bool get fromDevice => _fromDevice;

  /// ปีที่ซิงก์ลงเครื่องแล้ว พร้อมเวลาล่าสุด
  Map<String, DateTime> _savedAt = const {};

  /// ข้อความบนการ์ดปีเมื่อมีสำเนาในเครื่อง
  String? deviceLabel(String? year) {
    final at = year == null ? null : _savedAt[year]?.toLocal();
    if (at == null) return null;
    String two(int n) => n.toString().padLeft(2, '0');
    return 'อยู่ในเครื่องแล้ว ${at.day}/${at.month}/${at.year + 543} '
        '${two(at.hour)}:${two(at.minute)}';
  }

  /// true ระหว่างซิงก์ลง SQLite — แถบความคืบหน้านับเป็น "จำนวนแปลง" ไม่ใช่ bytes
  bool _countMode = false;
  bool get countMode => _countMode;

  /// ปีที่ติ๊กเลือก — null inside = แปลงที่ไม่มีปีการผลิต.
  final Set<String?> _selected = {};

  Map<String?, int>? get serverYears => _serverYears;
  List<Parcel> get drafts => _drafts;
  String? get error => _error;
  bool get downloading => _downloading;
  String? get downloadError => _downloadError;
  int get received => _received;
  int? get total => _total;
  bool get processing => _processing;
  Set<String?> get selected => _selected;

  /// จำนวนแปลงต่อปีสำหรับแสดง — รวม draft ในเครื่องเข้ากลุ่มปีของมัน
  /// (draft ถูกดาวน์โหลดเสมอไม่ว่าจะติ๊กปีไหน).
  Map<String?, int> get displayYears {
    final merged = Map<String?, int>.from(_serverYears ?? const {});
    for (final d in _drafts) {
      merged.update(d.productionYear, (v) => v + 1, ifAbsent: () => 1);
    }
    return merged;
  }

  /// เรียงปีล่าสุดก่อนเป็นค่าเริ่มต้น — ปุ่มบนแถบเครื่องมือสลับได้
  bool _newestFirst = true;
  bool get newestFirst => _newestFirst;
  void toggleSort() {
    _newestFirst = !_newestFirst;
    _safeNotify();
  }

  /// เรียงตาม [newestFirst] ปีว่างไว้ท้ายสุดเสมอ.
  List<MapEntry<String?, int>> get sortedYears {
    final entries = displayYears.entries.toList()
      ..sort((a, b) {
        if (a.key == null) return 1;
        if (b.key == null) return -1;
        return _newestFirst
            ? b.key!.compareTo(a.key!)
            : a.key!.compareTo(b.key!);
      });
    return entries;
  }

  /// แปลงที่จะดาวน์โหลด = ปีที่ติ๊ก (นับจาก server) + draft ทั้งหมด.
  int get selectedCount {
    var n = _drafts.length;
    (_serverYears ?? const {}).forEach((y, c) {
      if (_selected.contains(y)) n += c;
    });
    return n;
  }

  /// เปอร์เซ็นต์ดาวน์โหลด — null เมื่อ server ไม่บอกขนาด (แถบเดินไม่รู้จบ).
  double? get progress => _total == null || _total! <= 0
      ? null
      : (_received / _total!).clamp(0.0, 1.0);

  /// รอบแรก — ดึงเฉพาะรายการปี + จำนวน (เบา ไม่มี geometry).
  Future<void> loadIndex() async {
    _error = null;
    _fromDevice = false;
    _serverYears = null;
    _safeNotify();
    try {
      _savedAt = await _service.localSyncedYears();
    } catch (_) {
      _savedAt = const {};
    }
    try {
      final index = await _service.fetchYearIndex();
      _serverYears = index.years;
      _drafts = index.drafts;
      _applyPreset();
    } catch (e) {
      final local = await _service.offlineYearIndex();
      if (local == null) {
        _error = '$e'.replaceFirst('Exception: ', '');
      } else {
        _serverYears = local.years;
        _drafts = local.drafts;
        _fromDevice = true;
        _applyPreset();
      }
    }
    _safeNotify();
  }

  void _applyPreset() {
    final preset = _preset;
    _selected
      ..clear()
      ..addAll(
        preset == null
            ? displayYears.keys
            : displayYears.keys.where(preset.contains),
      );
    if (_selected.isEmpty) _selected.addAll(displayYears.keys);
  }

  /// รอบสอง — กดปุ่มแล้วค่อยดาวน์โหลดขอบแปลงจริงพร้อม % bytes.
  /// คืน null เมื่อล้มเหลว (error อยู่ใน [downloadError]).
  Future<ParcelPage?> download() async {
    _downloading = true;
    _downloadError = null;
    _received = 0;
    _total = null;
    _processing = false;
    _usedLocal = false;
    _countMode = false;
    _safeNotify();
    if (_fromDevice) {
      _usedLocal = true;
      return (items: <Parcel>[], truncated: true, total: null);
    }
    final syncYears = _selected.whereType<String>().toSet();
    if (syncYears.isNotEmpty) {
      // ไม่รอสำเนาทั้งปี — 40,000 ขอบใช้เวลาเป็นนาทีบนเครื่องเก่า
      // แผนที่เปิดจากกรอบกล้องทันที แล้ว MapViewModel เก็บ
      // ออฟไลน์ต่อข้างหลัง
      return (items: <Parcel>[], truncated: true, total: null);
    }
    try {
      final page = await _service.fetchParcels(
        // ส่งปีที่เลือกไปให้ backend กรองใน SQL — payload เหลือ
        // เท่าที่จะใช้จริง ไม่ต้องโหลดทุกปีมาตัดในแอป
        years: _selected,
        onProgress: (received, total) {
          _received = received;
          _total = total;
          _safeNotify();
        },
        onProcessing: () {
          _processing = true;
          _safeNotify();
        },
      );
      // สำเร็จ — ไม่ notify กลับ: ถ้าเคลียร์ flag ตอนนี้ UI จะ
      // flash กลับไปแสดงรายการปี 1 เฟรมก่อน push หน้าแผนที่
      // ค้างสถานะ "กำลังเตรียมข้อมูล" ไว้ครอบช่วง map init ด้วย
      return page;
    } catch (e) {
      _downloading = false;
      _processing = false;
      _downloadError = '$e'.replaceFirst('Exception: ', '');
      _safeNotify();
      return null;
    }
  }

  /// ออฟไลน์ fallback — ดาวน์โหลดไม่ได้ แต่เคยสำเร็จมาก่อน:
  /// ใช้ payload จาก cache ไฟล์ล่าสุดแทน
  Future<ParcelPage?> useCache() async {
    _downloading = true;
    _downloadError = null;
    // อ่าน+parse จากไฟล์ทั้งหมดใน isolate — เป็นเฟส processing ตลอด
    _processing = true;
    _safeNotify();
    try {
      // มีแปลงที่ซิงก์ลง SQLite ไว้ → เปิดจากเครื่องได้เลย ไม่ต้องใช้เน็ต
      final synced = await _service.localSyncedYears();
      if (synced.isNotEmpty) {
        _selected
          ..clear()
          ..addAll(synced.keys);
        _usedLocal = true;
        // เปิดจากเครื่องแล้วให้แผนที่ดึงตามกรอบกล้อง — อย่าอ่านทั้งประเทศ
        return (items: <Parcel>[], truncated: true, total: null);
      }
      final page = await _service.loadCachedParcels();
      if (page == null || page.items.isEmpty) {
        _downloading = false;
        _processing = false;
        _downloadError = 'ไม่มีข้อมูลที่บันทึกไว้';
        _safeNotify();
        return null;
      }
      // ไม่ notify — เหตุผลเดียวกับ download(): กัน flash กลับ
      // ไปหน้ารายการปี 1 เฟรมก่อนสลับไปหน้าแผนที่
      return page;
    } catch (e) {
      _downloading = false;
      _processing = false;
      _downloadError = '$e'.replaceFirst('Exception: ', '');
      _safeNotify();
      return null;
    }
  }

  void toggleYear(String? year, bool on) {
    on ? _selected.add(year) : _selected.remove(year);
    _safeNotify();
  }

  /// เลือกทั้งหมด/ยกเลิกทั้งหมดตาม [on].
  void toggleAll(bool on) {
    _selected.clear();
    if (on) _selected.addAll(displayYears.keys);
    _safeNotify();
  }
}
