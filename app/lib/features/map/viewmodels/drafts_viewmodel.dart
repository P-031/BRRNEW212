import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import 'package:brr/features/all_areas_map/data/local_plot_cache.dart';
import 'package:brr/core/services/api_client.dart';
import 'package:brr/features/auth/models/user_profile.dart';
import 'package:brr/features/map/data/parcel_local_store.dart';
import 'package:brr/features/map/data/parcel_service.dart';
import 'package:brr/features/map/models/activity_draft.dart';
import 'package:brr/features/map/data/satellite_thumb_service.dart';
import 'package:brr/features/map/models/parcel.dart';
import 'package:brr/features/map/models/sat_thumb.dart';
import 'package:brr/features/map/viewmodels/parcel_detail_viewmodel.dart';
import 'package:brr/features/map/models/measurement_result.dart';

/// ViewModel หน้า "ข้อมูลฉบับร่าง" — แปลงที่กด "บันทึกข้อมูลลงเครื่อง
/// (ฉบับร่าง)" ไว้ อยู่ใน SharedPreferences ไม่เคยยิงขึ้น backend
/// ดึง/ลบ/ยืนยันผ่าน ParcelService เท่านั้น (view ไม่แตะ storage
/// ตรงๆ)
class DraftsViewModel extends ChangeNotifier {
  DraftsViewModel(this._service) {
    refresh();
  }

  /// สร้างจาก session api — view ส่งแค่นี้ ไม่ต้องเห็น ParcelService
  DraftsViewModel.forApi(ApiClient? api) : this(ParcelService(api));

  /// จำนวนกิจกรรมที่คิวรอส่งอัตโนมัติ (กดนำส่งแล้วเน็ตหลุด) —
  /// chip "รอส่ง" บน home listen ตัวนี้ขึ้นทันทีตอนเข้าคิว
  /// ไม่ต้องเปิดหน้านำส่งก่อนถึงรู้ว่ามีของค้าง
  static ValueListenable<int> get queuedCountListenable =>
      queuedActivitiesCount;

  /// seed จำนวนจากเครื่องตอน login/restore session — อ่าน prefs
  /// ตรงๆ ไม่ต้องใช้ api (เรียกคู่กับ FailedEditsViewModel
  /// .seedCountFor ใน auth_viewmodel)
  static Future<void> seedQueuedCount() async {
    try {
      queuedActivitiesCount.value =
          (await ParcelLocalStore().queuedActivities()).length;
    } catch (_) {}
  }

  final ParcelService _service;

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  List<Parcel> _drafts = const [];
  bool _loading = true;
  String? _busyId;

  List<Parcel> get drafts => _drafts;
  bool get loading => _loading;

  /// ฟิลเตอร์สถานะการ์ด: 'all' | 'confirmed' | 'pending'
  /// (ยืนยันแล้ว = status 'confirmed' ที่ stamp ตอน upload สำเร็จ)
  String _statusFilter = 'all';
  String get statusFilter => _statusFilter;

  set statusFilter(String v) {
    _statusFilter = v;
    _shown = pageSize;
    _safeNotify();
  }

  /// รายการตามฟิลเตอร์ที่เลือก — ร่างเก่าไม่มี status = ยังไม่ยืนยัน
  List<Parcel> get filteredDrafts => switch (_statusFilter) {
    'confirmed' => [
      for (final d in _drafts)
        if (d.status == 'confirmed') d,
    ],
    'pending' => [
      for (final d in _drafts)
        if (d.status != 'confirmed') d,
    ],
    _ => _drafts,
  };

  /// โชว์ทีละหน้าเหมือนหน้ากิจกรรมแปลง — ข้อมูล local ไม่ต้อง
  /// fetch แต่ list ยาวๆ ให้กด "โหลดเพิ่ม" แทนจอเลื่อนไม่สุด
  static const pageSize = 15;
  int _shown = pageSize;

  /// รายการที่โชว์จริงตอนนี้ (ฟิลเตอร์ + จำนวนหน้าที่ขยาย)
  List<Parcel> get visibleDrafts => filteredDrafts.take(_shown).toList();

  /// ยังเหลือรายการให้ "โหลดเพิ่ม" อีกไหม
  bool get hasMore => _shown < filteredDrafts.length;

  void loadMore() {
    _shown += pageSize;
    _safeNotify();
  }

  /// id ของร่างที่กำลังยืนยัน/แก้ไขอยู่ — ปิดปุ่มใบนั้นกันกดซ้ำ
  String? get busyId => _busyId;

  /// loader รูปดาวเทียมให้ widget SatelliteThumb — view ผูกเข้า
  /// widget ไม่เห็นชั้น data ตรงๆ
  SatThumbLoader get satThumb => SatelliteThumbService.load;

  /// fetcher ของหน้าฟอร์มแก้ไขร่าง — ส่งต่อ service เหมือน
  /// MapViewModel ทำให้หน้าบันทึกการวัด
  Future<List<String>> fetchOfficers() => _service.fetchOfficers();
  Future<List<FarmerRef>> fetchFarmers() => _service.fetchFarmers();
  Future<FormOptions> fetchOptions() => _service.fetchOptions();

  /// โหลดรายการร่างใหม่ — เรียกตอนเข้าหน้าและหลังลบ/ยืนยัน
  Future<void> refresh() async {
    _loading = true;
    _safeNotify();
    _drafts = await _service.fetchDrafts();
    _loading = false;
    _safeNotify();
  }

  /// true เมื่อมีร่างถูกลบ/ยืนยันระหว่างเปิดหน้า — view pop ค่านี้
  /// กลับให้หน้าแผนที่ refetch แปลงที่วาดอยู่
  bool get changed => _changed;
  bool _changed = false;

  /// ลบร่างออกจากเครื่อง — view confirm ก่อนเอง
  Future<void> remove(Parcel p) async {
    await _service.removeDraft(p.id);
    _changed = true;
    await refresh();
  }

  /// ยืนยันร่าง — replay payload ที่เก็บใน meta เป็น POST /plots
  /// จริง สำเร็จแล้ว stamp ร่างเป็น "ยืนยันแล้ว" (ยังอยู่ใน list
  /// ให้กรองดูย้อนได้); คืน error text เมื่อล้มเหลว (เช่น
  /// ออฟไลน์) ร่างยังสถานะเดิม
  Future<String?> confirm(Parcel p) {
    return _save(
      p,
      (points) async {
        final id = await _service.ensureClientId(p);
        return _service.createParcel(
          id: id,
          name: p.name,
          variety: p.variety ?? '',
          productionYear: p.productionYear ?? _s(p, 'productionYear'),
          officerName: _s(p, 'officerName'),
          project: _s(p, 'project'),
          farmerName: _s(p, 'farmerName'),
          farmerId: _s(p, 'farmerId'),
          caneGroup: _s(p, 'caneGroup'),
          zone: _s(p, 'zone'),
          province: _s(p, 'province'),
          district: _s(p, 'district'),
          subdistrict: _s(p, 'subdistrict'),
          village: _s(p, 'village'),
          rootNo: _s(p, 'rootNo'),
          sequenceNo: _s(p, 'sequenceNo'),
          prevPlotNo: _s(p, 'prevPlotNo'),
          caneType: _s(p, 'caneType'),
          caneVariety: _s(p, 'caneVariety'),
          ownership: _s(p, 'ownership'),
          terrain: _s(p, 'terrain'),
          hasLoss: _s(p, 'hasLoss'),
          lossRai: p.meta?.lossRai,
          targetYield: p.meta?.targetYield,
          note: _s(p, 'note'),
          photos: _photosOf(p),
          points: points,
          survey: _surveyOf(p),
        );
      },
      confirm: true,
      photos: _photosOf(p),
    );
  }

  /// บันทึกผลแก้ไขจากฟอร์ม — ร่างใหม่ (draft:true) หรือส่งจริง
  /// (draft:false) ด้วย polygon เดิม แล้วลบร่างเก่าออก
  /// คืน error text เมื่อล้มเหลว ร่างเก่ายังอยู่
  Future<String?> applyEdit(Parcel old, MeasurementResult r) {
    return _save(
      old,
      (points) async {
        final id = await _service.ensureClientId(old);
        return _service.createParcel(
          id: id,
          name: r.name,
          productionYear: r.productionYear,
          officerName: r.officerName,
          project: r.project,
          farmerName: r.farmerName,
          farmerId: r.farmerId,
          caneGroup: r.caneGroup,
          zone: r.zone,
          province: r.province,
          district: r.district,
          subdistrict: r.subdistrict,
          village: r.village,
          rootNo: r.rootNo,
          sequenceNo: r.sequenceNo,
          prevPlotNo: r.prevPlotNo,
          caneType: r.caneType,
          caneVariety: r.caneVariety,
          ownership: r.ownership,
          terrain: r.terrain,
          hasLoss: r.hasLoss,
          lossRai: r.lossRai,
          targetYield: r.targetYield,
          note: r.note,
          photos: r.photos,
          draft: r.draft,
          points: points,
          survey: _surveyOf(old),
        );
      },
      // ส่งจริง → ร่างเดิมกลายเป็น "ยืนยันแล้ว"; บันทึกร่างใหม่
      // → ลบตัวเก่า (ถูกร่างใหม่แทนแล้ว)
      confirm: !r.draft,
      photos: r.photos,
    );
  }

  /// กิจกรรมที่คิวรอส่งอัตโนมัติทั้งหมด — หน้า "รอส่ง" list
  Future<List<ActivityDraft>> queuedActivityList() =>
      _service.queuedActivityDrafts();

  /// ชื่อแปลงจาก cache แผนที่ในเครื่อง (id → name) — หน้าคิว
  /// โชว์ชื่อแปลงออฟไลน์ได้โดยไม่ยิงเน็ต
  Future<Map<String, String>> cachedPlotNames() => _service.cachedParcelNames();

  /// ส่งคิวที่ค้างขึ้นระบบทันที — ไม่ต้องรอ connectivity กลับ
  /// เอง; คืน error text หรือ null เมื่อ flush จบ (รายการที่ยัง
  /// ส่งไม่ได้ค้างในคิวต่อไป)
  Future<String?> flushQueue() async {
    try {
      await _service.flushQueuedActivities();
      return null;
    } catch (e) {
      return '$e'.replaceFirst('Exception: ', '');
    }
  }

  /// ดาวน์โหลด/อัปเดตจุดเสี่ยงภัยพิบัติล่าสุดลงเครื่อง —
  /// คืน error text เมื่อล้มเหลว (ออฟไลน์/endpoint ยังไม่มี)
  Future<String?> downloadRiskData() async {
    try {
      final n = await _service.downloadRiskPoints();
      return n == 0 ? 'ดาวน์โหลดแล้วแต่ไม่มีข้อมูลจุดเสี่ยง' : null;
    } catch (e) {
      return '$e'.replaceFirst('Exception: ', '');
    }
  }

  Map<String, Object?>? _surveyOf(Parcel parcel) {
    final raw = parcel.meta?['survey'];
    if (raw is! Map) return null;
    return Map<String, Object?>.from(raw);
  }

  /// meta.photos จาก backend/เครื่องอาจไม่ใช่ List เสมอ
  /// (field ผิดชนิด) — cast ดิบจะพังทั้งหน้ารายการ
  static List<String> _photosOf(Parcel p) {
    final raw = p.meta?.photos;
    return raw == null ? const [] : [for (final x in raw) '$x'];
  }

  /// สร้าง parcel ผ่าน callback → สำเร็จแล้วจัดการร่างต้นทาง
  /// (ยืนยัน = stamp confirmed; แก้ไข = ลบทิ้งเพราะถูกแทนด้วยร่างใหม่)
  /// callback ปิดล้อม _service ไว้ใน VM — ไม่รั่วชนิด service ออกนอกชั้น
  Future<String?> _save(
    Parcel source,
    Future<Parcel> Function(List<LatLng>) create, {
    bool confirm = false,
    List<String> photos = const [],
  }) async {
    _busyId = source.id;
    _safeNotify();
    _photoNotice = null;
    try {
      final created = await create(source.points);
      // ใส่ลง cache หน้าแปลงทั้งหมด (ตัวช่วยข้ามร่าง/รออนุมัติให้เอง)
      await cacheCreatedPlot(created);
      // ข้อความเตือนส่งรูปปกไม่สำเร็จ (แปลงขึ้นแล้ว) — view โชว์เป็นรายละเอียด
      _photoNotice = _service.takePhotoNotice();
      if (confirm && created.isDraft) {
        // POST หลุดกลางทาง → createParcel fallback สร้างร่างสำเนา
        // server ไม่เคยได้รับ — ห้าม stamp "ยืนยันแล้ว" เดี๋ยว user
        // เข้าใจว่าขึ้นระบบแล้ว: เก็บร่างใหม่ (ข้อมูลล่าสุด + clientId
        // เดิม) แทนต้นทาง แล้วบอกตรงๆ ว่าให้ยืนยันใหม่ตอนเน็ตกลับ
        if (created.id != source.id) await _service.removeDraft(source.id);
        _changed = true;
        await refresh();
        return 'ส่งขึ้นเซิร์ฟเวอร์ไม่ได้ — บันทึกเป็นฉบับร่างไว้แล้ว '
            'ยืนยันใหม่ได้ภายหลัง';
      }
      if (confirm) {
        // รูปประกอบการวัดไม่มี endpoint อัปโหลด — เก็บเป็น activity
        // draft ผูกกับแปลงจริงที่สร้าง กันรูปหายเงียบๆ ตอนยืนยัน
        if (photos.isNotEmpty) {
          try {
            await _service.saveActivityDraft(
              plotId: created.id,
              photoPaths: photos,
              detailPending: true,
            );
          } catch (_) {}
        }
        await _service.markDraftConfirmed(source.id);
      } else {
        await _service.removeDraft(source.id);
      }
      _changed = true;
      await refresh();
      return null;
    } catch (e) {
      return '$e'.replaceFirst('Exception: ', '');
    } finally {
      _busyId = null;
      _safeNotify();
    }
  }

  String? _photoNotice;

  /// ข้อความเตือนเรื่องรูปปกจากการยืนยัน/บันทึกรอบล่าสุด — อ่านแล้วล้าง
  String? takePhotoNotice() {
    final n = _photoNotice;
    _photoNotice = null;
    return n;
  }

  static String? _s(Parcel p, String k) => p.meta?.str(k);

  /// VM ของ flow ข้อมูลแปลง — view ใช้เปิด info sheet/หน้ารายละเอียด
  /// โดยไม่แตะ ParcelService ตรงๆ (draft → detail resolve null);
  /// รับ session user จาก caller
  ParcelDetailViewModel detailVmFor(UserProfile? user, Parcel p) =>
      ParcelDetailViewModel(parcel: p, service: _service, user: user);
}
