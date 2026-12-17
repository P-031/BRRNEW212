import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:brr/features/all_areas_map/data/local_plot_cache.dart';
import 'package:brr/features/auth/models/user_profile.dart';
import 'package:brr/features/map/data/parcel_service.dart';
import 'package:brr/features/map/data/satellite_thumb_service.dart';
import 'package:brr/features/map/models/activity_draft.dart';
import 'package:brr/features/map/models/fert_round.dart';
import 'package:brr/features/map/models/parcel.dart';
import 'package:brr/features/map/models/plot_detail.dart';
import 'package:brr/features/map/models/saved_records.dart';
import 'package:brr/features/map/models/sat_thumb.dart';

/// ViewModel ของ flow "ข้อมูลแปลง" ทั้งหมด — info sheet, หน้ารายละเอียด
/// และ 3 หน้าแก้ไข/คำขอใต้เมนู ⋮ แชร์ instance เดียวกัน ดังนั้น
/// detail future ถูกสร้างครั้งเดียวและ PATCH สำเร็จ → refetch แล้ว
/// notify ให้ทุกหน้าที่ subscribe อัปเดตอัตโนมัติ
///
/// View ไม่เห็น ParcelService เลย — ทุก network call ผ่าน VM นี้
class ParcelDetailViewModel extends ChangeNotifier {
  ParcelDetailViewModel({
    required this.parcel,
    required this._service,
    this._user,
  }) {
    // warm options cache ทิ้งไว้เบื้องหลัง — sheet ย่อย (จุดเสี่ยง/
    // โครงการ/คำขอ) ที่เปิดจาก flow นี้จะมี options พร้อมทันที
    // (service cache แชร์กัน ยิงซ้ำไม่เสียหาย); พลาดเงียบเดี๋ยว
    // sheet ลองเองอีกทีตอนเปิด
    unawaited(_service.fetchOptions().catchError((_) => const FormOptions()));
  }

  final Parcel parcel;
  final ParcelService _service;
  final UserProfile? _user;

  /// loader รูปดาวเทียมให้ widget SatelliteThumb — view ไม่เห็น
  /// ชั้น data ตรง (MVVM)
  SatThumbLoader get satThumb => SatelliteThumbService.load;

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  Future<PlotDetail?>? _detail;

  /// แก้แปลงนี้ได้ไหม (จาก detail ล่าสุด) — false = ดูอย่างเดียว ซ่อนปุ่มแก้ไข
  bool _canEdit = true;
  bool get canEdit => _canEdit;
  bool get isFarmer => _user?.role == UserProfile.roleFarmer;

  Future<void> deleteParcel() async {
    final current = await detail;
    await _service.deleteParcel(parcel.id, version: current?.version);
    await uncacheDeletedPlot(parcel.id);
  }

  Future<Uint8List?> loadServerImage(String url) =>
      _service.loadServerImage(url);

  /// `/plots/:id` — cache future เดียวกันให้ sheet/detail/edit ใช้ร่วม
  /// (แปลง draft ไม่มีบน server → resolve null ทันที)
  Future<PlotDetail?> get detail => _detail ??= parcel.isDraft
      ? Future<PlotDetail?>.value(null)
      : _swrDetail();

  /// stale-while-revalidate: ของเก่าในเครื่องขึ้นทันที (sheet ไม่มี
  /// แถบ "กำลังโหลด" ค้าง) แล้ว fetch สดเบื้องหลัง — ได้ของใหม่แล้ว
  /// เปลี่ยน _detail + notify ให้ FutureBuilder rebuild เอง
  /// (เขียน disk cache อยู่ใน service ตอน fetch สำเร็จ)
  /// เวลาของ detail ที่กำลังแสดง — ของ cache = เวลาที่เคย fetch,
  /// ของสด = เวลา fetch สำเร็จ; ป้าย "ข้อมูลล่าสุด" หน้ารายละเอียด
  DateTime? _dataAsOf;
  DateTime? get dataAsOf => _dataAsOf;

  Future<PlotDetail?> _swrDetail() {
    final fresh = _service.fetchParcelDetail(parcel.id);
    unawaited(
      fresh
          .then((d) {
            if (d != null) {
              _canEdit = d.canEdit;
              _detail = Future<PlotDetail?>.value(d);
              _dataAsOf = DateTime.now();
              _safeNotify();
            }
          })
          .catchError((_) {}),
    );
    return _service.loadCachedPlotDetail(parcel.id).then((cached) {
      if (cached != null) {
        _canEdit = cached.canEdit;
        // เสิร์ฟของ cache — ป้ายเวลาตาม entry ที่เขียนไว้; ??= กัน
        // fetch สดที่มาถึงก่อนโดนทับด้วยเวลาเก่า
        unawaited(
          _service.cachedPlotDetailAt(parcel.id).then((at) {
            _dataAsOf ??= at;
            _safeNotify();
          }),
        );
        return Future<PlotDetail?>.value(cached);
      }
      return fresh;
    });
  }

  /// ตัวเลือกฟอร์มจาก `GET /meta/options` — โหลดใหม่ทุกครั้งที่หน้า
  /// เปิด (cache ไว้ฝั่ง caller ตามความเหมาะสม)
  Future<FormOptions> loadOptions() => _service.fetchOptions();

  /// รายชื่อชาวไร่สำหรับ picker "ชาวไร่คนใหม่" ในคำขอแก้ไขชาวไร
  Future<List<FarmerRef>> loadFarmers() => _service.fetchFarmers();

  /// จำนวนกิจกรรมที่บันทึกในเครื่องของแปลงนี้ — หน้าบันทึกกิจกรรม
  /// ใช้ตั้งชื่อ "ครั้งที่ N"
  Future<int> activityDraftCount() => _service.activityDraftCount(parcel.id);

  /// กิจกรรมที่บันทึกไว้ในเครื่องของแปลง — ใหม่สุดก่อน
  /// (หน้า "นำส่งกิจกรรมที่บันทึกไว้ในเครื่อง")
  Future<List<ActivityDraft>> activityDrafts() =>
      _service.activitiesFor(parcel.id);

  /// ลบกิจกรรมในเครื่อง (+ รูปที่ persist ไว้ตามรายการ);
  /// รายการที่ส่งขึ้น server แล้วคิว DELETE ตามหลังด้วย —
  /// ส่ง draft ทั้งตัวมาเพราะ record ที่มาจาก server ล้วน
  /// ไม่มี local entry ให้ค้น serverId/plotId เอง
  Future<void> removeActivityDraft(ActivityDraft draft) =>
      _service.removeActivityDraft(
        draft.id,
        serverId: draft.serverId,
        plotId: draft.str('plotId'),
      );

  /// นำส่งกิจกรรมร่างขึ้นระบบ — queued = true เมื่อออฟไลน์แล้วถูก
  /// คิวไว้ส่งอัตโนมัติ (UI แสดง "บันทึกไว้ส่งเมื่อออนไลน์" แทน
  /// error); photoNote = ข้อความเตือนเรื่องรูป (null = รูปครบ);
  /// พลาดอื่น throw เพื่อให้ UI แจ้งเหตุผล
  Future<({bool queued, String? photoNote})> submitActivity(
    ActivityDraft activity,
  ) async {
    try {
      final note = await _service.submitActivity(parcel.id, activity);
      return (queued: false, photoNote: note);
    } on ActivityQueued {
      return (queued: true, photoNote: null);
    }
  }

  /// จำนวนกิจกรรมใหม่ที่ยังไม่ได้เปิดดู — badge บนปุ่มเมนู
  Future<int> unseenActivityCount() => _service.unseenActivityCount(parcel.id);

  /// ทำเครื่องหมายว่าดูกิจกรรมครบแล้ว — badge หาย
  Future<void> markActivitiesSeen() => _service.markActivitiesSeen(parcel.id);

  /// การยืนยันแปลงข้ามปีล่าสุดที่บันทึกในเครื่อง
  /// (สำเนาหลัง PUT /plots/:id/confirm)
  Future<ParcelConfirmRecord?> parcelConfirm() =>
      _service.parcelConfirmFor(parcel.id);

  /// รายการปีการผลิตสำหรับ dropdown — `productionYears` ของ
  /// options ก่อน (ตรงกับ assertSeason ของ backend) → ไม่มี
  /// ค่อย fallback `/plots/years` (ปีของแปลงที่มี) → ว่างหมด
  /// generate จาก พ.ศ. ปัจจุบันให้เลือกต่อได้
  Future<List<String>> loadYears() async {
    try {
      final years = (await _service.fetchOptions()).productionYears;
      if (years.isNotEmpty) return years;
    } catch (_) {}
    try {
      final fromPlots = [
        for (final y in (await _service.fetchYearIndex()).years.keys) ?y,
      ];
      if (fromPlots.isNotEmpty) return fromPlots;
    } catch (_) {}
    final by = DateTime.now().year + 543;
    return [
      for (var y = by - 1; y <= by + 2; y++)
        '$y/${((y + 1) % 100).toString().padLeft(2, '0')}',
    ];
  }

  Future<void> saveParcelConfirm({
    String? targetYear,
    String? status,
    String? note,
    List<String> photoPaths = const [],
    String? recordedBy,
  }) => _service.saveParcelConfirm(
    plotId: parcel.id,
    targetYear: targetYear,
    status: status,
    note: note,
    photoPaths: photoPaths,
    // ผู้บันทึก default เป็น session user — view ไม่ต้องส่งเอง
    recordedBy: recordedBy ?? _user?.displayName,
  );

  /// บันทึกกิจกรรมลงเครื่อง — photos = path ไฟล์ที่ถ่าย;
  /// `detailPending` = บันทึกเฉพาะรูปรอกรอกรายละเอียด
  Future<void> saveActivityDraft({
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
    List<FertRound>? fertilizerRounds,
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
    String? activityId,
    String? recordedBy,
    String? recordedByRole,
  }) => _service.saveActivityDraft(
    plotId: parcel.id,
    photoPaths: photoPaths,
    detailPending: detailPending,
    plantedAt: plantedAt,
    caneGroup: caneGroup,
    herbicideUsed: herbicideUsed,
    fertilizerRate: fertilizerRate,
    npkN: npkN,
    npkP: npkP,
    npkK: npkK,
    mpiApplied: mpiApplied,
    fertilizerRounds: fertilizerRounds,
    organicFertilizerType: organicFertilizerType,
    organicRate: organicRate,
    organicDate: organicDate,
    dolomiteRate: dolomiteRate,
    dolomiteDate: dolomiteDate,
    weedPresent: weedPresent,
    subsoiled: subsoiled,
    subsoilDepth: subsoilDepth,
    diseasePresent: diseasePresent,
    diseaseType: diseaseType,
    diseaseSpread: diseaseSpread,
    diseaseManaged: diseaseManaged,
    pestPresent: pestPresent,
    pestType: pestType,
    pestSpread: pestSpread,
    pestDamage: pestDamage,
    pestManaged: pestManaged,
    hilled: hilled,
    germinationPercent: germinationPercent,
    harvestGroupFarmerId: harvestGroupFarmerId,
    harvestGroupFarmer: harvestGroupFarmer,
    lossReason: lossReason,
    lossAreaRai: lossAreaRai,
    yieldEstimate: yieldEstimate,
    totalTons: totalTons,
    cutVarietyDeduction: cutVarietyDeduction,
    cutLossKgPerRai: cutLossKgPerRai,
    cutLossTons: cutLossTons,
    cutLossReason: cutLossReason,
    actualHarvestTons: actualHarvestTons,
    seedCane: seedCane,
    seedCaneNote: seedCaneNote,
    suggestion: suggestion,
    activityId: activityId,
    // ผู้บันทึก/role default เป็น session user — view ไม่ต้องส่งเอง
    recordedBy: recordedBy ?? _user?.displayName,
    recordedByRole: recordedByRole ?? _user?.role,
  );

  /// จุดเสี่ยงล่าสุดที่บันทึกในเครื่อง
  /// (สำเนาหลัง PUT /plots/:id/risk-point)
  Future<RiskPointRecord?> riskPoint() => _service.riskPointFor(parcel.id);

  Future<void> saveRiskPoint({
    required String type,
    String? name,
    int? severity,
    String? note,
  }) => _service.saveRiskPoint(
    plotId: parcel.id,
    type: type,
    name: name,
    severity: severity,
    note: note,
  );

  /// โครงการที่เลือกไว้ในเครื่อง
  /// (สำเนาหลัง PUT /plots/:id/project)
  Future<PlotProjectRecord?> plotProject() =>
      _service.plotProjectFor(parcel.id);

  Future<void> savePlotProject({
    required List<String> items,
    Map<String, String> choices = const {},
    required bool passed,
  }) => _service.savePlotProject(
    plotId: parcel.id,
    items: items,
    choices: choices,
    passed: passed,
  );

  /// สถานะแปลงตัดที่บันทึกในเครื่อง
  /// (สำเนาหลัง PUT /plots/:id/cut)
  Future<CutStatusRecord?> cutStatus() => _service.cutStatusFor(parcel.id);

  Future<void> saveCutStatus({
    required String status,
    String? statusCode,
    String? startDate,
    String? endDate,
    String? estimateTons,
    String? cutCaneTons,
  }) => _service.saveCutStatus(
    plotId: parcel.id,
    status: status,
    statusCode: statusCode,
    startDate: startDate,
    endDate: endDate,
    estimateTons: estimateTons,
    cutCaneTons: cutCaneTons,
  );

  /// PATCH รูท/ลำดับ แล้ว refetch detail — listener (sheet/detail
  /// view) เห็นค่าใหม่ทันทีโดยไม่ต้อง reopen
  /// คืน true เมื่อออฟไลน์ → บันทึกเข้าคิวในเครื่อง ส่งเองเมื่อเน็ตกลับ
  Future<bool> updateRouteSeq({String? rootNo, String? sequenceNo}) async {
    final current = await detail;
    final version = current?.version;
    if (version == null) {
      throw Exception('ยังโหลดข้อมูลแปลงไม่ครบ ลองใหม่อีกครั้ง');
    }
    try {
      await _service.updateParcelMeta(
        parcel.id,
        version: version,
        rootNo: rootNo,
        sequenceNo: sequenceNo,
      );
    } on PendingEditQueued {
      return true;
    }
    _detail = _service.fetchParcelDetail(parcel.id);
    _safeNotify();
    return false;
  }

  /// ส่งคำขออัปเดตแปลง — `kind` = 'status' (คำขอ1) / 'edit' (คำขอ2)
  /// / 'group' (กลุ่มบำรุง/ตัด); `value` = ตัวเลือกเดียวจาก
  /// /meta/options, `fields` = payload หลายฟิลด์
  /// ยิง POST /plots/:id/requests จริง เน็ตหลุดเข้าคิวส่งทีหลัง
  Future<String> submitRequest({
    required String kind,
    String? value,
    Map<String, String?>? fields,
  }) async {
    try {
      return await _service.submitPlotRequest(
        parcel.id,
        kind: kind,
        value: value,
        fields: fields,
      );
    } on PendingEditQueued {
      // ออฟไลน์ — เข้าคิวส่งอัตโนมัติเมื่อเน็ตกลับ แสดงเป็นสถานะ
      // ให้ dialog อ่านเข้าใจง่ายแทนที่จะเป็น error
      return 'รอส่งเมื่อออนไลน์';
    }
  }
}
