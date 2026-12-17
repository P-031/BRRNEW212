import 'offline_filter_outline.dart';
import 'plot_cache_policy.dart';
import 'plot_cache_writer.dart';
import 'plot_db.dart';
import 'plot_sync.dart';
import 'plot_tile_source.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import 'package:brr/core/config/api_config.dart';
import 'package:brr/core/config/api_endpoints.dart';
import 'package:brr/features/all_areas_map/data/local_plot_cache.dart';
import 'package:brr/features/map/data/parcel_local_store.dart';
import 'package:brr/features/map/models/activity_draft.dart';
import 'package:brr/features/map/models/deleted_plot.dart';
import 'package:brr/features/map/models/fert_round.dart';
import 'package:brr/features/map/models/parcel.dart';
import 'package:brr/features/map/models/parcel_meta.dart';
import 'package:brr/features/map/models/plot_detail.dart';
import 'package:brr/features/map/models/saved_records.dart';
import 'package:brr/features/parcel_status/models/plot_request.dart';
import 'package:brr/features/plot_activities/models/plot_list_item.dart';
import 'package:brr/core/services/api_client.dart';
import 'package:brr/core/utils/fuzzy_search.dart';
import 'package:brr/core/utils/json_safe.dart';

class _OverviewTile {
  _OverviewTile(this.w, this.s, this.e, this.n, this.levels);

  final double w;
  final double s;
  final double e;
  final double n;
  final List<
    ({double radius, List<({String type, List<List<LatLng>> rings})> parts})
  >
  levels;
}

/// รหัสแปลงที่แอปเป็นคนตั้ง — ส่งซ้ำรหัสเดิมจะไม่สร้างแปลงใบที่สอง
String newPlotId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// ข้อความ error จาก body ของ backend — ตอบเป็น
/// `{error: "...", details: [{path, message}]}` (zod) หรือ
/// `{error: "..."}` ธรรมดา ถ้า parse ไม่ได้คืน status code
String _errorDetail(http.Response res) {
  try {
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final error = '${body['error'] ?? ''}';
    final rawDetails = body['details'];
    final details = [
      if (rawDetails is List)
        for (final d in rawDetails)
          if (d is Map) '${d['path']}: ${d['message']}',
    ];
    if (details.isNotEmpty) return '$error (${details.join(', ')})';
    if (error.isNotEmpty) return error;
  } catch (_) {}
  return 'HTTP ${res.statusCode}';
}

/// Data layer for land parcels — ชั้น network (backend API) ทั้งหมด
/// Local persistence (ร่าง/กิจกรรม/จุดเสี่ยง/คิวออฟไลน์/รูปถ่าย) อยู่ใน
/// [ParcelLocalStore] — service นี้ delegate API เดิมไปที่ store
/// เพื่อให้ view/VM ไม่ต้องเปลี่ยน
///
/// When [ApiConfig.enabled] is on, boundaries come from the backend
/// (`GET /plots/map`, Bearer token via [ApiClient]).
/// Otherwise it serves mock parcels around Buriram.
class ParcelService {
  ParcelService([ApiClient? api]) : _api = api;

  final ApiClient? _api;
  final ParcelLocalStore _local = ParcelLocalStore();

  /// Bounding box covering Thailand — the backend clips to the
  /// caller's own parcels anyway.
  /// กรอบดาวน์โหลดเต็ม (ทั้งประเทศ) — fetch ครบแล้วครอบคลุมทุก viewport
  // backend cap limit ที่ 2000/กรอบ (เคยรับ 50000 — เกินตอนนี้ 400);
  // ถ้าแปลงรวมเกิน cap response ตั้ง truncated → coverage ไม่ถูก
  // mark แล้ว viewport fetch เติมกรอบย่อยเองตอนเลื่อนแผนที่
  static const fullBox = 'west=97&south=5&east=106&north=21&limit=2000';

  /// suffix กัน id ร่างชนเมื่อบันทึก 2 ครั้งใน microsecond เดียวกัน
  static int _draftSeq = 0;

  // ================================================================
  // Local persistence — delegate ไป ParcelLocalStore (signature เดิม)
  // ================================================================

  /// ข้อมูลแปลงที่ดาวน์โหลดครั้งล่าสุด — ใช้เมื่อเครือข่ายล่ม.
  /// คืน null ถ้าไม่เคยดาวน์โหลดสำเร็จ.
  Future<ParcelPage?> loadCachedParcels() async {
    final body = await _local.readParcelCache();
    if (body == null) return null;
    try {
      final page = await compute(_parseParcelList, body);
      return (
        items: [...page.items, ...await _drafts()],
        truncated: page.truncated,
        total: page.total,
      );
    } catch (_) {
      return null;
    }
  }

  /// ชื่อแปลงจาก cache แผนที่ในเครื่อง (id → name) — หน้าคิว/หน้า
  /// ออฟไลน์ใช้โชว์ชื่อแปลงโดยไม่ต้องยิงเน็ต; ว่างเมื่อยังไม่เคย
  /// ดาวน์โหลดแปลงสำเร็จ
  Future<Map<String, String>> cachedParcelNames() async {
    final page = await loadCachedParcels();
    if (page == null) return const {};
    return {for (final p in page.items) p.id: p.name};
  }

  /// แปลงฉบับร่างที่บันทึกลงเครื่องทั้งหมด — ใช้โดยหน้า
  /// "ข้อมูลฉบับร่าง" และ merge เข้าชุดแปลงตอนโหลดแผนที่
  /// อ่านร่างทั้งหมด — prune ร่าง confirmed เก่าเกินกำหนดก่อนเสมอ
  /// (เรียกจาก service เพราะ prune เขียน prefs ผ่าน write queue
  /// เดียวกัน; ใส่ใน loadDrafts ที่ถูกเรียกข้างใน _serialized
  /// จะ deadlock — queue รอตัวเอง)
  Future<List<Parcel>> _drafts() async {
    try {
      await _local.pruneConfirmedDrafts();
    } catch (_) {}
    return _local.loadDrafts();
  }

  Future<List<Parcel>> fetchDrafts() => _drafts();

  /// รหัสที่ใช้ยิง POST จริงของร่างนี้ — จำไว้ในเครื่อง เพื่อกดยืนยันซ้ำแล้วไม่สร้างแปลงใบที่สอง
  /// (gen รหัสที่นี่ แต่เขียนลง prefs ผ่าน write queue ของ local
  /// store เดียวกันกับ saveDraft — ไม่เขียน prefs ตรงๆ เอง)
  Future<String> ensureClientId(Parcel draft) =>
      _local.ensureClientId(draft, newPlotId());

  /// ยืนยันร่างสำเร็จ — ไม่ลบ แต่ stamp `status = 'confirmed'` ไว้
  /// ให้หน้าฉบับร่างกรอง "ยืนยันแล้ว/ยังไม่ยืนยัน" ได้
  Future<void> markDraftConfirmed(String id) => _local.markDraftConfirmed(id);

  /// Removes a stored draft by id (e.g. after it's pushed to the backend).
  Future<void> removeDraft(String id) => _local.removeDraft(id);

  /// ประวัติคำค้นหาบนแผนที่ — เก็บในเครื่องต่อ user
  Future<List<String>> loadSearchHistory() => _local.loadSearchHistory();
  Future<void> pushSearchHistory(String q) => _local.pushSearchHistory(q);
  Future<void> removeSearchHistory(String q) => _local.removeSearchHistory(q);

  /// กล้องแผนที่ล่าสุด — view จำตำแหน่งไว้ตอนเลื่อนเสร็จ/ปิดหน้า
  /// เปิดรอบหน้ากลับมาจุดเดิมแทน auto-locate ใหม่ทุกครั้ง
  Future<({double lat, double lng, double zoom})?> loadLastCamera() =>
      _local.loadLastCamera();
  Future<void> saveLastCamera(double lat, double lng, double zoom) =>
      _local.saveLastCamera(lat, lng, zoom);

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
  }) => _local.saveActivityDraft(
    plotId: plotId,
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
    // serialize wire format ที่ชั้น data — caller ส่ง FertRound;
    // null คงไว้เป็น null เพราะ store เขียนด้วย ? (ไม่แตะ field)
    fertilizerRounds: fertilizerRounds == null
        ? null
        : [for (final r in fertilizerRounds) r.toJson()],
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
    recordedBy: recordedBy,
    recordedByRole: recordedByRole,
  );

  /// จำนวนกิจกรรมในเครื่องของแปลง — ใช้ตั้งชื่อ "ครั้งที่ N"
  Future<int> activityDraftCount(String plotId) =>
      _local.activityDraftCount(plotId);

  /// กิจกรรมของแปลง = ในเครื่อง merge กับที่ส่งขึ้นระบบแล้ว
  /// (`GET /plots/:id/activities`) — จับคู่ด้วย serverId:
  /// ร่าง/คิว/ส่งไม่สำเร็จยังเป็น local; รายการที่ส่งแล้วอัปเดต
  /// field จาก server (detail ที่ backend เก็บจริง/version) แต่
  /// เก็บ id+photos ของ local ไว้เพราะปุ่มแก้/ลบและ thumbnail
  /// อ้างค่าเดิม; รายการที่เครื่อง/อุปกรณ์อื่นส่งขึ้นมาก็โผล่ใน
  /// แท็บ "ส่งสำเร็จแล้ว" — โหลดพลาดคืน local อย่างเดียว (ออฟไลน์)
  Future<List<ActivityDraft>> activitiesFor(String plotId) async {
    final local = await _local.activitiesFor(plotId);
    if (!ApiConfig.enabled || _api == null) {
      return [for (final m in local) ActivityDraft(m)];
    }
    final http.Response res;
    try {
      res = await _api.get(ApiEndpoints.plotActivities(plotId));
    } catch (_) {
      return [for (final m in local) ActivityDraft(m)];
    }
    if (res.statusCode != 200) {
      return [for (final m in local) ActivityDraft(m)];
    }
    final decoded = jsonDecode(res.body);
    final deleted = await _local.deletedActivityIds();
    final remote = decoded is Map && decoded['items'] is List
        ? [
            for (final x in decoded['items'] as List)
              if (x is Map && !deleted.contains('${x['id']}'))
                Map<String, dynamic>.from(x),
          ]
        : const <Map<String, dynamic>>[];
    final byServerId = {for (final r in remote) '${r['id']}': r};
    final seen = <String>{};
    final merged = <Map<String, dynamic>>[
      for (final l in local)
        () {
          final serverId = '${l['serverId'] ?? ''}';
          final r = byServerId[serverId];
          if (r == null) return l;
          seen.add(serverId);
          return <String, dynamic>{
            ...l,
            ...r,
            'id': l['id'],
            'serverId': serverId,
            'submitStatus': 'sent',
            if (l['photos'] is List) 'photos': l['photos'],
          };
        }(),
      for (final r in remote)
        if (!seen.contains('${r['id']}'))
          <String, dynamic>{
            ...r,
            'serverId': '${r['id']}',
            'submitStatus': 'sent',
          },
    ];
    merged.sort((a, b) => '${b['createdAt']}'.compareTo('${a['createdAt']}'));
    return [for (final m in merged) ActivityDraft(m)];
  }

  /// จำนวนกิจกรรมใหม่ที่ยังไม่เคยเปิดดู — ใช้เป็น badge บนปุ่มเมนู
  Future<int> unseenActivityCount(String plotId) =>
      _local.unseenActivityCount(plotId);

  /// ทำเครื่องหมายว่าดูกิจกรรมของแปลงครบแล้ว — badge หาย
  /// best-effort: prefs พังก็แค่ badge ค้างรอบหน้า ไม่ควร throw
  /// ทำ tap handler ใน sheet พัง
  Future<void> markActivitiesSeen(String plotId) async {
    try {
      await _local.markActivitiesSeen(plotId);
    } catch (_) {}
  }

  /// ล้างสถานะ "ดูแล้ว" ทั้งหมด — เรียกตอน logout เพราะเป็นข้อมูล
  /// ตามผู้ใช้ (อีกคน login เครื่องเดียวกันไม่ควรเห็น badge ตามของเก่า)
  /// ร่าง/คิวส่งไม่แตะ — งานค้างของผู้ใช้ต้องอยู่ครบ
  static Future<void> clearActivitySeen() =>
      ParcelLocalStore.clearActivitySeen();

  /// ลบกิจกรรมในเครื่อง + ลบรูปที่ persist ไว้ตามรายการด้วย;
  /// รายการที่เคยขึ้น server แล้ว (ส่งสำเร็จ/มี version) คิว
  /// DELETE /activities/:id ตามหลัง — ลบแต่ในเครื่องฝั่ง
  /// server จะกลายเป็น record เรือนแม่
  ///
  /// `serverId`/`plotId` จาก caller — record ที่ merge มาจาก
  /// server ล้วนไม่มีใน local (act=null) ต้องใช้ค่านี้คิวลบ
  /// มิฉะนั้นลบไม่ได้เลย; tombstone กัน merge เด้งการ์ดกลับ
  /// ระหว่างรอ DELETE ถึง server
  Future<void> removeActivityDraft(
    String id, {
    String? serverId,
    String? plotId,
  }) async {
    final act = await _local.activityById(id);
    await _local.removeActivityDraft(id);
    final sid = act != null ? '${act['serverId'] ?? ''}' : (serverId ?? '');
    final onServer = act != null
        ? act['submitStatus'] == 'sent' || act['version'] is int
        : sid.isNotEmpty;
    if (!onServer || sid.isEmpty) return;
    final pid = '${act?['plotId'] ?? plotId ?? ''}';
    await _local.addDeletedActivityId(sid);
    final v = toIntOrNull(act?['version']);
    await _queuePendingEdit(pid, {
      'activityId': sid,
      'version': ?v,
    }, kind: 'activityDelete');
    // ไม่รอผล — flush จัดการ retry/ออฟไลน์เองตามกลไกคิวเดิม
    unawaited(flushPendingEdits());
  }

  /// นำส่งกิจกรรมที่บันทึกในเครื่องขึ้นระบบ —
  /// `POST /plots/:id/activities` body = `{id: uuid(serverId),`
  /// ฟิลด์กิจกรรมทั้งชุด, photoCount}` (backend schema:
  /// `{id, plantedAt?, detailPending?, photoCount 1-3}` —
  /// field นอก schema ถูก strip เงียบๆ; รูปยังอยู่เครื่อง)
  /// สำเร็จ → mark 'sent', transport fail → mark 'queued' +
  /// throw [ActivityQueued], server ปฏิเสธ → mark 'failed' + throw
  /// ให้ UI แจ้งเหตุผล; คืนข้อความเตือนเรื่องรูป (null = รูปครบ)
  Future<String?> submitActivity(String plotId, ActivityDraft activity) async {
    if (!ApiConfig.enabled || _api == null) {
      throw Exception('ออฟไลน์อยู่ — นำส่งไม่ได้');
    }
    final actId = activity.id;
    // uuid ต้องคงเดิมข้าม retry — backend dedup ด้วย id ถ้า
    // เปลี่ยนทุกครั้งจะสร้างกิจกรรมซ้ำใน DB; null = ร่างถูกลบ
    // ไปแล้ว ห้ามยิง (ไม่งั้นเกิดกิจกรรมเรือนแม่ใน DB)
    final serverId = await _local.ensureActivityServerId(actId);
    if (serverId == null) {
      throw Exception('ร่างกิจกรรมถูกลบไปแล้ว');
    }
    // photoCount นับเฉพาะไฟล์ที่ยังอยู่จริง — path ที่ไฟล์โดนลบ
    // ไปแล้วไม่นับ (backend รับ 0 ได้ตาม contract ล่าสุด)
    final livePhotos = [
      for (final p in activity.photos)
        // web ไม่มี filesystem — path ที่เหลือคือ blob: ของ session นี้
        if (kIsWeb || File(p).existsSync()) p,
    ];
    final body = <String, dynamic>{
      'id': serverId,
      for (final e in activity.raw.entries)
        if (!const {
          'id',
          'serverId',
          'submitStatus',
          'plotId',
          'photos',
          // path รูปที่ส่งแล้ว — ข้อมูลในเครื่องเท่านั้น
          'photosDone',
          // version ของ server — ใช้ตัดสิน POST/PATCH เท่านั้น
          // ห้ามรวมเข้า body เดี๋ยวหลุดไปเป็น field ใน detail
          'version',
        }.contains(e.key))
          e.key: e.value,
      'photoCount': livePhotos.length,
    };
    final http.Response res;
    try {
      // เคยส่งแล้ว (version merge มาจาก server) → PATCH ทับ
      // ของเดิม; รายการใหม่ POST สร้าง record เหมือนเดิม
      res = toIntOrNull(activity.raw['version']) != null
          ? await _patchActivity(
              plotId,
              serverId,
              body,
              toIntOrNull(activity.raw['version'])!,
            )
          : await _api.postJson(ApiEndpoints.plotActivities(plotId), body);
    } on TransportException {
      // เน็ตหลุด/timeout — คิวไว้ส่งอัตโนมัติตอนเน็ตกลับ
      // (flushQueuedActivities) ไม่นับเป็น "ส่งไม่สำเร็จ"
      // ที่ต้องให้ผู้ใช้ตัดสินใจเหมือน server ปฏิเสธ
      try {
        await _local.setActivitySubmitStatus(actId, 'queued');
      } catch (_) {}
      throw const ActivityQueued();
    } catch (_) {
      try {
        await _local.setActivitySubmitStatus(actId, 'failed');
      } catch (_) {}
      throw Exception('เชื่อมต่อเซิร์ฟเวอร์ไม่ได้ — ลองใหม่เมื่อออนไลน์');
    }
    if (res.statusCode == 200 || res.statusCode == 201) {
      // server รับแล้ว = สำเร็จ — เขียนสถานะลงเครื่องพลาด (ดิสก์เต็ม)
      // ห้ามรายงาน fail ไม่งั้นผู้ใช้กดส่งซ้ำ → กิจกรรมซ้ำในระบบ;
      // เก็บ version ที่ server คืนด้วย — เป็น guard ของ PATCH/
      // DELETE รอบถัดไป + ตัวบอกว่ารายการอยู่บน server แล้ว
      int? serverVersion;
      try {
        final j = jsonDecode(res.body);
        if (j is Map) serverVersion = toIntOrNull(j['version']);
      } catch (_) {}
      try {
        await _local.setActivitySubmitStatus(
          actId,
          'sent',
          version: serverVersion,
        );
      } catch (_) {}
      // กิจกรรมขึ้น server แล้ว — ต่อด้วยรูป (พลาดห้าม throw ไม่งั้นผู้ใช้กดส่งซ้ำ)
      return _uploadActivityPhotos(actId, serverId);
    }
    try {
      await _local.setActivitySubmitStatus(actId, 'failed');
    } catch (_) {}
    throw Exception('นำส่งไม่สำเร็จ: ${_errorDetail(res)}');
  }

  /// POST /activities/:serverId/photos ทีละรูป — คืนข้อความเตือนสั้นๆ, null = ครบ
  Future<String?> _uploadActivityPhotos(String actId, String serverId) async {
    final api = _api;
    if (api == null || kIsWeb) return null;
    final Map<String, dynamic>? act;
    try {
      act = await _local.activityById(actId);
    } catch (_) {
      return null;
    }
    if (act == null) return null;
    final rawPhotos = act['photos'];
    final rawDone = act['photosDone'];
    final done = rawDone is List ? {for (final p in rawDone) '$p'} : <String>{};
    final todo = [
      if (rawPhotos is List)
        for (final p in rawPhotos)
          if (!done.contains('$p') && File('$p').existsSync()) '$p',
    ];
    for (final p in todo) {
      final http.Response res;
      try {
        res = await api.uploadPhoto(ApiEndpoints.activityPhotos(serverId), p);
      } catch (_) {
        return 'ส่งรูปกิจกรรมไม่สำเร็จ — จะลองส่งใหม่เมื่อออนไลน์';
      }
      final code = res.statusCode;
      if (code == 200 || code == 201) {
        try {
          await _local.markActivityPhotoDone(actId, p);
        } catch (_) {}
        continue;
      }
      // ชั่วคราว — หยุด รอรอบ retry (ขั้นที่ 3)
      if (code == 401 || code == 408 || code == 429 || code >= 500) {
        return 'ส่งรูปกิจกรรมไม่สำเร็จ — จะลองส่งใหม่อัตโนมัติ';
      }
      // server ปฏิเสธถาวร (เกิน 3 รูป / >5MB / ชนิดไม่รับ) — จดว่าจัดการแล้ว ไม่วน retry
      try {
        await _local.markActivityPhotoDone(actId, p);
      } catch (_) {}
      return 'ส่งรูปกิจกรรมไม่สำเร็จ: ${_errorDetail(res)}';
    }
    return null;
  }

  /// กิจกรรมที่เคยส่งแล้วถูกแก้ — `PATCH /activities/:id` ด้วย
  /// version (POST id เดิม backend คืนของเก่าไม่อัปเดต);
  /// 404 = record บน server ถูกลบไปแล้ว → สร้างใหม่ด้วย POST;
  /// 409 VERSION_CONFLICT → ดึง version สดจาก `current` ลองครั้งเดียว
  Future<http.Response> _patchActivity(
    String plotId,
    String activityId,
    Map<String, dynamic> body,
    int version,
  ) async {
    // caller ยิงเฉพาะตอนออนไลน์อยู่แล้ว — กัน analyzer เฉยๆ
    final api = _api;
    if (api == null) throw StateError('ออฟไลน์อยู่');
    final patchBody = <String, Object?>{
      ...(Map<String, dynamic>.of(body)..remove('id')),
      'version': version,
    };
    var res = await api.patchJson(ApiEndpoints.activity(activityId), patchBody);
    if (res.statusCode == 404) {
      return api.postJson(ApiEndpoints.plotActivities(plotId), body);
    }
    if (res.statusCode == 409) {
      final j = jsonDecode(res.body);
      final cur = j is Map ? j['current'] : null;
      final fresh = cur is Map ? toIntOrNull(cur['version']) : null;
      if (fresh != null) {
        patchBody['version'] = fresh;
        res = await api.patchJson(ApiEndpoints.activity(activityId), patchBody);
      }
    }
    return res;
  }

  /// path ของ DELETE /activities/:id — version ที่รู้ล่าสุด
  /// แนบเป็น query guard (backend: `?version=` ใส่ได้ไม่บังคับ)
  String _activityDeletePath(Map<String, Object?> body) {
    final v = toIntOrNull(body['version']);
    final base = ApiEndpoints.activity('${body['activityId']}');
    return v == null ? base : '$base?version=$v';
  }

  /// ส่งกิจกรรมที่คิวไว้ตอนออฟไลน์ขึ้นระบบอัตโนมัติ — เรียกเมื่อ
  /// connectivity กลับมา; รายการที่เน็ตยังไม่นิ่งค้างเป็น 'queued'
  /// ต่อรอรอบถัดไป, server ปฏิเสธ → 'failed' ให้ผู้ใช้ตัดสินใจ
  Future<void> flushQueuedActivities() async {
    if (!ApiConfig.enabled || _api == null) return;
    for (final a in await _local.queuedActivities()) {
      try {
        await submitActivity('${a['plotId']}', ActivityDraft(a));
      } on ActivityQueued {
        // ยังส่งไม่ได้ — ปล่อยค้างในคิวรอรอบถัดไป
      } catch (_) {
        // server ปฏิเสธ → submitActivity mark 'failed' ให้แล้ว
      }
    }
    // เก็บตกรูปของกิจกรรมที่ขึ้น server แล้วแต่รูปไม่ครบ - พลาดตัวไหนหยุดรอบนี้
    try {
      for (final a in await _local.activitiesWithUnsentPhotos()) {
        final serverId = a['serverId'];
        if (serverId is! String || serverId.isEmpty) continue;
        if (await _uploadActivityPhotos('${a['id']}', serverId) != null) break;
      }
    } catch (_) {}
  }

  /// กิจกรรมทั้งหมดที่คิวรอส่งอัตโนมัติ — หน้า "รอส่ง" แสดงรายการ
  /// + ปุ่มส่งตอนนี้
  Future<List<ActivityDraft>> queuedActivityDrafts() async => [
    for (final a in await _local.queuedActivities()) ActivityDraft(a),
  ];

  /// จุดเสี่ยงล่าสุดของแปลง (เก็บทับรายการเดิมต่อ plotId)
  Future<RiskPointRecord?> riskPointFor(String plotId) async {
    final r = await _local.riskPointFor(plotId);
    return r == null ? null : RiskPointRecord(r);
  }

  /// ประเภทจุดเสี่ยงล่าสุดของทุกแปลง — plotId → type แผนที่ใช้ทาสี
  /// polygon ตามสถานะนี้
  Future<Map<String, String>> riskPointTypes() async => {
    for (final r in await _local.loadRiskPoints())
      '${r['plotId']}': '${r['type'] ?? ''}',
  };

  /// ประเภทจุดเสี่ยงของแปลงในกรอบจอจากเซิร์ฟเวอร์ — ขอบจริงตอนซูมใกล้
  /// ทาสีตามค่านี้ ไม่ต้องรอดาวน์โหลดทั้งชุดลงเครื่อง
  Future<Map<String, String>> fetchRiskTypes({
    required double west,
    required double south,
    required double east,
    required double north,
    Set<String?>? years,
  }) async {
    if (!ApiConfig.enabled || _api == null) return {};
    final yearsText = years?.whereType<String>().join(',') ?? '';
    final query = [
      'west=$west',
      'south=$south',
      'east=$east',
      'north=$north',
      'scope=all',
      if (yearsText.isNotEmpty) 'years=${Uri.encodeQueryComponent(yearsText)}',
      if (years?.contains(null) ?? false) 'nullYear=1',
    ].join('&');
    final res = await _api.get('${ApiEndpoints.plotRisks}?$query');
    if (res.statusCode != 200) {
      throw Exception('โหลดจุดเสี่ยงไม่สำเร็จ (${res.statusCode})');
    }
    final body = jsonDecode(res.body);
    final list = body is Map && body['items'] is List
        ? body['items'] as List
        : const [];
    return {
      for (final item in list)
        if (item is Map && '${item['id'] ?? ''}'.isNotEmpty)
          '${item['id']}': '${item['type'] ?? ''}',
    };
  }

  /// บันทึก/อัปเดตจุดเสี่ยงของแปลง — `PUT /plots/:id/risk-point`
  /// (upsert ต่อแปลง; type ต้องตรงตัวเลือก riskLevels ของ backend)
  /// เขียน local เสมอ — แผนที่ทาสี + prefill sheet อ่านจาก store;
  /// เน็ตหลุดเข้าคิว pending edits ชนิด 'riskPoint' ส่งใหม่เอง
  /// ตอนออนไลน์ (caller ถือว่าสำเร็จเหมือน PATCH ออฟไลน์)
  Future<void> saveRiskPoint({
    required String plotId,
    required String type,
    String? name,
    int? severity,
    String? note,
  }) async {
    if (ApiConfig.enabled && _api != null) {
      final body = <String, Object?>{
        'type': type,
        'name': ?name,
        'note': ?note,
        'severity': ?severity,
      };
      try {
        final res = await _api.putJson(
          '${ApiEndpoints.plot(plotId)}/risk-point',
          body,
        );
        if (res.statusCode != 200) {
          throw Exception('บันทึกจุดเสี่ยงไม่สำเร็จ: ${_errorDetail(res)}');
        }
      } on TransportException {
        // เน็ตหลุด — คิว PUT ไว้ส่งตอนออนไลน์แล้วตกไปเขียน
        // เครื่องตามปกติ (local ยังเป็นตัวขับสีแผนที่/prefill)
        await _queuePendingEdit(plotId, body, kind: 'riskPoint');
      }
    }
    await _local.saveRiskPoint(
      plotId: plotId,
      type: type,
      name: name,
      severity: severity,
      note: note,
    );
  }

  /// โครงการที่เลือกไว้ของแปลง — {items: [ชื่อ], passed: bool}
  Future<PlotProjectRecord?> plotProjectFor(String plotId) async {
    final r = await _local.plotProjectFor(plotId);
    return r == null ? null : PlotProjectRecord(r);
  }

  /// บันทึกรายการโครงการที่ติ๊ก — `PUT /plots/:id/project`
  /// (upsert ต่อแปลง) passed = ครบเกณฑ์บังคับแล้ว; เขียน local
  /// เสมอ + เน็ตหลุดเข้าคิว kind 'project' ส่งใหม่ตอนออนไลน์
  /// choices = ตัวเลือกย่อยต่อเกณฑ์ {ชื่อเกณฑ์: ชนิด} (เช่น ชนิดปุ๋ยอินทรีย์)
  Future<void> savePlotProject({
    required String plotId,
    required List<String> items,
    Map<String, String> choices = const {},
    required bool passed,
  }) async {
    if (ApiConfig.enabled && _api != null) {
      final body = <String, Object?>{
        'items': items,
        'passed': passed,
        if (choices.isNotEmpty) 'choices': choices,
      };
      try {
        final res = await _api.putJson(
          '${ApiEndpoints.plot(plotId)}/project',
          body,
        );
        if (res.statusCode != 200) {
          throw Exception('บันทึกโครงการไม่สำเร็จ: ${_errorDetail(res)}');
        }
      } on TransportException {
        await _queuePendingEdit(plotId, body, kind: 'project');
      }
    }
    await _local.savePlotProject(
      plotId: plotId,
      items: items,
      choices: choices,
      passed: passed,
    );
  }

  /// การยืนยันข้ามปีล่าสุดของแปลง (เก็บทับรายการเดิมต่อ plotId)
  Future<ParcelConfirmRecord?> parcelConfirmFor(String plotId) async {
    final r = await _local.parcelConfirmFor(plotId);
    return r == null ? null : ParcelConfirmRecord(r);
  }

  /// บันทึกยืนยันแปลงข้ามปี — `PUT /plots/:id/confirm` (upsert
  /// ต่อแปลง; backend บังคับ targetYear+status เลยยิงเฉพาะตอนมี
  /// ครบ — ร่างที่ยังเลือกไม่ครบอยู่แค่ในเครื่อง) เน็ตหลุดเข้า
  /// คิว kind 'confirm'; รูป copy เข้า documents เหมือนรูป
  /// กิจกรรม/รูปแปลง กัน temp cache ถูกระบบล้าง
  Future<void> saveParcelConfirm({
    required String plotId,
    String? targetYear,
    String? status,
    String? note,
    List<String> photoPaths = const [],
    String? recordedBy,
  }) async {
    if (ApiConfig.enabled &&
        _api != null &&
        targetYear != null &&
        status != null) {
      final body = <String, Object?>{
        'targetYear': targetYear,
        'status': status,
        'note': ?note,
        'photoCount': photoPaths.length,
        'recordedBy': ?recordedBy,
      };
      try {
        final res = await _api.putJson(
          '${ApiEndpoints.plot(plotId)}/confirm',
          body,
        );
        if (res.statusCode != 200) {
          throw Exception('บันทึกยืนยันแปลงไม่สำเร็จ: ${_errorDetail(res)}');
        }
      } on TransportException {
        await _queuePendingEdit(plotId, body, kind: 'confirm');
      }
    }
    await _local.saveParcelConfirm(
      plotId: plotId,
      targetYear: targetYear,
      status: status,
      note: note,
      photoPaths: photoPaths,
      recordedBy: recordedBy,
    );
  }

  /// สถานะตัดล่าสุดของแปลง — {status, startDate, endDate,
  /// estimateTons, cutCaneTons, updatedAt}
  Future<CutStatusRecord?> cutStatusFor(String plotId) async {
    final r = await _local.cutStatusFor(plotId);
    return r == null ? null : CutStatusRecord(r);
  }

  /// บันทึก/อัปเดตสถานะแปลงตัด — `PUT /plots/:id/cut` (upsert
  /// ต่อแปลง + backend อัปเดต plot.cutStatus ให้เมื่อ status
  /// ตรงตัวเลือก) status = ชื่อตัวเลือกที่แสดง, statusCode =
  /// รหัสสถานะจาก backend (กัน label เปลี่ยน); เขียน local เสมอ
  /// + เน็ตหลุดเข้าคิว kind 'cut' — status ว่าง (ยังไม่เลือก)
  /// backend ปฏิเสธ min(1) เลยเก็บเฉพาะเครื่อง
  Future<void> saveCutStatus({
    required String plotId,
    required String status,
    String? statusCode,
    String? startDate,
    String? endDate,
    String? estimateTons,
    String? cutCaneTons,
  }) async {
    if (ApiConfig.enabled && _api != null && status.isNotEmpty) {
      final body = <String, Object?>{
        'status': status,
        'statusCode': ?statusCode,
        'startDate': ?startDate,
        'endDate': ?endDate,
        'estimateTons': ?estimateTons,
        'cutCaneTons': ?cutCaneTons,
      };
      try {
        final res = await _api.putJson(
          '${ApiEndpoints.plot(plotId)}/cut',
          body,
        );
        if (res.statusCode != 200) {
          throw Exception('บันทึกสถานะแปลงตัดไม่สำเร็จ: ${_errorDetail(res)}');
        }
      } on TransportException {
        await _queuePendingEdit(plotId, body, kind: 'cut');
      }
    }
    await _local.saveCutStatus(
      plotId: plotId,
      status: status,
      statusCode: statusCode,
      startDate: startDate,
      endDate: endDate,
      estimateTons: estimateTons,
      cutCaneTons: cutCaneTons,
    );
  }

  /// จำนวน PATCH ที่ค้างในคิวรอส่ง — ใช้แสดง badge/สถานะ
  Future<int> pendingEditCount() async =>
      (await _local.loadPendingEdits()).length;

  // ================================================================
  // Network — backend API
  // ================================================================

  /// เบา — รายการปีการผลิต + จำนวน สำหรับหน้าเลือกดาวน์โหลด.
  /// `GET /plots/years` รวดเดียว (GROUP BY ฝั่ง server) + drafts
  /// ในเครื่อง. ข้อมูลหนัก (ขอบแปลง) ดึงตอนกดดาวน์โหลดผ่าน [fetchParcels].
  Future<({Map<String?, int> years, List<Parcel> drafts})>
  fetchYearIndex() async {
    final drafts = await _drafts();
    if (ApiConfig.enabled && _api != null) {
      final res = await _api.get('${ApiEndpoints.plotsYears}?scope=all');
      if (res.statusCode != 200) {
        throw Exception('โหลดรายการปีไม่สำเร็จ (${res.statusCode})');
      }
      // backend อาจส่ง {items:[...]} หรือ list ตรง — ทนทั้งสองรูปแบบ
      final body = jsonDecode(res.body);
      final items = body is List
          ? body
          : body is Map<String, dynamic>
          ? body['items'] is List
                ? body['items'] as List
                : const []
          : const [];
      return (
        years: {
          for (final j in items)
            if (j is Map) j['year']?.toString(): toIntOrNull(j['count']) ?? 0,
        },
        drafts: drafts,
      );
    }
    final years = <String?, int>{};
    for (final p in _mockParcels) {
      years.update(p.productionYear, (v) => v + 1, ifAbsent: () => 1);
    }
    return (years: years, drafts: drafts);
  }

  /// ปีที่มีข้อมูลในเครื่องพร้อมใช้ออฟไลน์ + เวลาซิงก์ล่าสุดของแต่ละปี
  Future<Map<String, DateTime>> localSyncedYears() async {
    final uid = ParcelLocalStore.userScope;
    if (uid == null) return const {};
    return PlotDb.syncedSeasons(uid);
  }

  /// รายการปีจากเครื่องเมื่อขอเซิร์ฟเวอร์ไม่ได้ — นับเฉพาะปีที่ซิงก์จบแล้ว
  /// คืน null ถ้ายังไม่มีสำเนาในเครื่อง
  Future<({Map<String?, int> years, List<Parcel> drafts})?>
  offlineYearIndex() async {
    final uid = ParcelLocalStore.userScope;
    if (uid == null) return null;
    final synced = await PlotDb.syncedSeasons(uid);
    if (synced.isEmpty) return null;
    final years = <String?, int>{};
    for (final season in synced.keys) {
      final db = await PlotDb.open(uid, season);
      try {
        final n = await db.count();
        if (n > 0) years[season] = n;
      } finally {
        await db.close();
      }
    }
    if (years.isEmpty) return null;
    return (years: years, drafts: await _drafts());
  }

  static final Map<String, Future<void>> _seasonSync = {};

  /// ดาวน์โหลด/อัปเดตแปลงของ [years] ลง SQLite (ปีไม่ระบุ/null ข้าม — backend ยังไม่รองรับ)
  /// คืนจำนวนแถวที่เปลี่ยนจริงในเครื่อง (0 = ไม่มีอะไรเปลี่ยน ไม่ต้องวาดแผนที่ใหม่)
  Future<int> syncYearsToDb(
    Set<String?> years, {
    void Function(int saved)? onProgress,
    bool forceFull = false,
  }) async {
    final api = _api;
    final uid = ParcelLocalStore.userScope;
    if (!ApiConfig.enabled || api == null || uid == null) {
      throw Exception('ยังไม่ได้เข้าสู่ระบบ');
    }
    var done = 0;
    var changes = 0;
    // ป้ายเวลาเล็ก ๆ บนแผนที่ — นับเฉพาะเวลาซิงก์แปลง ไม่รวมจุดเสี่ยง
    final timingSw = Stopwatch()..start();
    var timingRows = 0;
    plotSyncTiming.value = const PlotSyncTiming(
      rows: 0,
      elapsedMs: 0,
      running: true,
    );
    for (final y in years.whereType<String>()) {
      final lockKey = '$uid|$y';
      final previous = _seasonSync[lockKey];
      final run = () async {
        if (previous != null) {
          try {
            await previous;
          } catch (_) {}
        }
        final db = await PlotDb.open(uid, y);
        try {
          final result = await PlotSync(api).sync(
            db,
            y,
            forceFull: forceFull,
            onProgress: (n) {
              timingRows = done + n;
              plotSyncTiming.value = PlotSyncTiming(
                rows: timingRows,
                elapsedMs: timingSw.elapsedMilliseconds,
                running: true,
              );
              onProgress?.call(done + n);
            },
          );
          changes += result.changes;
          // จุดเสี่ยงใช้แค่ทาสีตอนออฟไลน์ — ทำเบื้องหลัง ไม่หน่วงให้แผนที่ขึ้น
          unawaited(_storeSeasonRisks(db, y));
          // ตัวกรองออฟไลน์สร้างจากแปลงชุดเดิม — ล้างเฉพาะเมื่อแปลงเปลี่ยนจริง
          if (result.changed) {
            await db.clearMeta(['filterIndex']);
            _filterDotCache.remove('$uid|$y');
          }
          done += await db.count();
        } finally {
          await db.close();
        }
      }();
      _seasonSync[lockKey] = run;
      try {
        await run;
      } catch (_) {
        timingSw.stop();
        plotSyncTiming.value = null;
        rethrow;
      } finally {
        if (identical(_seasonSync[lockKey], run)) _seasonSync.remove(lockKey);
      }
    }
    timingSw.stop();
    plotSyncTiming.value = PlotSyncTiming(
      rows: done,
      elapsedMs: timingSw.elapsedMilliseconds,
      running: false,
    );
    return changes;
  }

  /// ล้างไฟล์ปีเก่าในเครื่อง (ไม่ได้เปิดเกิน 30 วัน / รวมเกิน 300 MB)
  /// เก็บปีใน [keep] + 2 ปีล่าสุดไว้เสมอ — คืนรายชื่อปีที่ลบ
  Future<List<String>> evictOldSeasons(Set<String> keep) async {
    final uid = ParcelLocalStore.userScope;
    if (uid == null) return const [];
    try {
      return await PlotDb.evictSeasons(uid, keep: keep);
    } catch (_) {
      return const [];
    }
  }

  /// รายการแปลงที่ถูกลบของชาวไร่ในความดูแล — GET /plots/deleted (เจ้าหน้าที่)
  Future<List<DeletedPlot>> fetchDeletedPlots({String? season}) async {
    final api = _api;
    if (!ApiConfig.enabled || api == null) {
      throw Exception('ยังไม่เชื่อมต่อเซิร์ฟเวอร์');
    }
    final q = season == null || season.isEmpty
        ? ''
        : '?season=${Uri.encodeQueryComponent(season)}';
    final http.Response res;
    try {
      res = await api.get('${ApiEndpoints.plotsDeleted}$q');
    } on TransportException {
      throw Exception('เชื่อมต่อเซิร์ฟเวอร์ไม่ได้');
    }
    if (res.statusCode == 403) {
      throw Exception('เฉพาะเจ้าหน้าที่ที่ดูแปลงที่ถูกลบได้');
    }
    if (res.statusCode != 200) {
      throw Exception('โหลดรายการแปลงที่ถูกลบไม่สำเร็จ: ${_errorDetail(res)}');
    }
    return parseDeletedPlots(jsonDecode(res.body));
  }

  /// กู้คืนแปลง — POST /plots/:plotId/restore (เจ้าหน้าที่)
  /// สำเร็จแล้วเขียนกลับเข้า cache/แผนที่ทันที (write-through) ทั้งหน้าเราและหน้าพี่เลี้ยง
  /// ไม่สำเร็จโยน [PlotRestoreException] (409 = มีแปลงอื่นทับพื้นที่เดิม)
  Future<Parcel> restorePlot(String id) async {
    final api = _api;
    if (!ApiConfig.enabled || api == null) {
      throw const PlotRestoreException(0, 'ยังไม่เชื่อมต่อเซิร์ฟเวอร์');
    }
    final http.Response res;
    try {
      res = await api.postJson(ApiEndpoints.plotRestore(id), const {});
    } on TransportException {
      throw const PlotRestoreException(0, 'เชื่อมต่อเซิร์ฟเวอร์ไม่ได้ ลองใหม่อีกครั้ง');
    }
    if (res.statusCode != 200) {
      throw restoreErrorFrom(res.statusCode, res.body);
    }
    final json = jsonDecode(res.body);
    if (json is! Map<String, dynamic>) {
      throw const PlotRestoreException(0, 'คำตอบจากเซิร์ฟเวอร์ไม่ถูกต้อง');
    }
    await PlotCacheWriter.upsertDetail(json);
    final parcel = Parcel.fromJson(json);
    await cacheCreatedPlot(parcel);
    return parcel;
  }

  /// จุดเสี่ยงของปีนี้เก็บไว้ทาสีตอนไม่มีเน็ต — ไม่ขอรูปสรุปจากเซิร์ฟเวอร์แล้ว
  Future<void> _storeSeasonRisks(PlotDb db, String season) async {
    final box = await db.bounds();
    if (box == null) return;
    try {
      final risks = await fetchRiskTypes(
        west: box.w,
        south: box.s,
        east: box.e,
        north: box.n,
        years: {season},
      );
      if (risks.isEmpty) return;
      final encoded = jsonEncode(risks);
      // ไม่เปลี่ยน → ไม่ต้องเขียนและไม่ต้องแจ้งแผนที่วาดใหม่
      if (await db.getMeta('risks') == encoded) return;
      await db.setMeta('risks', encoded);
      bumpPlotStoreRevision();
    } catch (_) {}
  }

  /// อ่านแปลงในกรอบจาก SQLite (ไม่ใช้เน็ต) — รวมทุกปีไม่เกิน [limit] แปลง
  Future<ParcelPage> localParcels({
    required Set<String?> years,
    required double west,
    required double south,
    required double east,
    required double north,
    int limit = 500,
  }) async {
    final stats = await localBoxStats(
      years: years,
      west: west,
      south: south,
      east: east,
      north: north,
      limit: limit,
    );
    final items = await localParcelsInBox(
      years: years,
      west: west,
      south: south,
      east: east,
      north: north,
      limit: limit,
    );
    return (
      items: [...items, ...await _drafts()],
      truncated: stats.truncated,
      total: stats.total,
    );
  }

  Future<Uint8List?> renderPlotTilePng({
    required int x,
    required int y,
    required int zoom,
    required Set<String?> years,
    Set<String?> filterYears = const {},
    Set<String> zones = const {},
    Set<String> caneTypes = const {},
    Set<bool> planted = const {},
    Set<String> groups = const {},
    String search = '',
    bool showRisk = true,
    bool showRoots = false,
    Map<String, String> risks = const {},
    int epoch = 0,
  }) {
    return renderPlotTile(
      x: x,
      y: y,
      zoom: zoom,
      query: PlotTileQuery(
        years: years,
        filterYears: filterYears,
        zones: zones,
        caneTypes: caneTypes,
        planted: planted,
        groups: groups,
        search: search,
        showRisk: showRisk,
        showRoots: showRoots,
        risks: risks,
        epoch: epoch,
      ),
    );
  }

  Future<Parcel?> findLocalParcelAt({
    required double lat,
    required double lng,
    required Set<String?> years,
    Set<String?> filterYears = const {},
    Set<String> zones = const {},
    Set<String> caneTypes = const {},
    Set<bool> planted = const {},
    Set<String> groups = const {},
    String search = '',
  }) {
    return localParcelAt(
      lat: lat,
      lng: lng,
      query: PlotTileQuery(
        years: years,
        filterYears: filterYears,
        zones: zones,
        caneTypes: caneTypes,
        planted: planted,
        groups: groups,
        search: search,
      ),
    );
  }

  Future<Parcel?> findLocalParcel(String id, Set<String?> years) =>
      localParcelById(id, years);

  Future<List<Parcel>> findLocalParcelsBySearch({
    required String query,
    required Set<String?> years,
    Set<String?> filterYears = const {},
    Set<String> zones = const {},
    Set<String> caneTypes = const {},
    Set<bool> planted = const {},
    Set<String> groups = const {},
  }) {
    return searchLocalParcels(
      query: query,
      filter: PlotTileQuery(
        years: years,
        filterYears: filterYears,
        zones: zones,
        caneTypes: caneTypes,
        planted: planted,
        groups: groups,
      ),
    );
  }

  Future<int> countLocalPlotsInView({
    required double west,
    required double south,
    required double east,
    required double north,
    required Set<String?> years,
    Set<String?> filterYears = const {},
    Set<String> zones = const {},
    Set<String> caneTypes = const {},
    Set<bool> planted = const {},
    Set<String> groups = const {},
    String search = '',
  }) {
    return countLocalPlots(
      west: west,
      south: south,
      east: east,
      north: north,
      query: PlotTileQuery(
        years: years,
        filterYears: filterYears,
        zones: zones,
        caneTypes: caneTypes,
        planted: planted,
        groups: groups,
        search: search,
      ),
    );
  }

  Future<
    ({
      List<String> years,
      List<String> zones,
      List<String> caneTypes,
      List<String> groups,
    })
  >
  loadLocalFilterOptions(Set<String?> years) => localFilterOptions(years);

  /// อัปเดตล่วงหน้าเมื่อใกล้ครบ 7 วัน และตอนต่อ Wi-Fi
  /// [wifiOnly] ใช้กับรอบวันที่ 6 — วันที่ 7 ขึ้นไปอัปเดตเมื่อมีเน็ตชนิดใดก็ได้
  Future<void> refreshPlotsIfDue({bool wifiOnly = false}) async {
    final uid = ParcelLocalStore.userScope;
    if (uid == null || _api == null || !ApiConfig.enabled) return;
    final synced = await PlotDb.syncedSeasons(uid);
    if (synced.isEmpty) return;
    final now = DateTime.now();
    final due = <String>{};
    synced.forEach((season, at) {
      final age = now.difference(at);
      if (wifiOnly) {
        if (age >= const Duration(days: 6)) due.add(season);
      } else if (age >= const Duration(days: 7)) {
        due.add(season);
      }
    });
    if (due.isEmpty) return;
    try {
      await syncYearsToDb(due);
    } catch (_) {
      // ส่วนที่เปลี่ยนโหลดไม่สำเร็จ — ลองโหลดใหม่ทั้งปีลงตารางพัก
      // ชุดเดิมยังใช้ได้จนกว่าชุดใหม่จะสลับเข้ามา
      try {
        await syncYearsToDb(due, forceFull: true);
      } catch (_) {}
    }
  }

  /// รูปสรุปในกรอบจอ แยกตามประเภทจุดเสี่ยง — แปลงชิดกันสีเดียวกันหลอมติด
  /// type ว่าง = ไม่มีความเสียหาย
  Future<({int count, List<({String type, List<List<LatLng>> rings})> parts})>
  fetchOutline({
    required double west,
    required double south,
    required double east,
    required double north,
    Set<String?>? years,
    Set<String> zones = const {},
    Set<String> caneTypes = const {},
    Set<bool> planted = const {},
    Set<String> groups = const {},
    double? radius,
  }) async {
    if (!ApiConfig.enabled || _api == null) {
      return (
        count: 0,
        parts: const <({String type, List<List<LatLng>> rings})>[],
      );
    }
    final q = StringBuffer(
      '${ApiEndpoints.plotsOutline}?scope=all'
      '&west=$west&south=$south&east=$east&north=$north',
    );
    if (years != null) {
      final ys = years.whereType<String>().toList();
      if (ys.isNotEmpty) {
        q.write('&years=${Uri.encodeQueryComponent(ys.join(","))}');
      }
      if (years.contains(null)) q.write('&nullYear=1');
    }
    if (zones.isNotEmpty) {
      q.write('&zone=${Uri.encodeQueryComponent(zones.join(","))}');
    }
    if (caneTypes.isNotEmpty) {
      q.write('&caneType=${Uri.encodeQueryComponent(caneTypes.join(","))}');
    }
    if (planted.length == 1) {
      q.write('&planted=${planted.contains(true) ? 1 : 0}');
    }
    if (groups.isNotEmpty) {
      q.write('&groups=${Uri.encodeQueryComponent(groups.join(","))}');
    }
    if (radius != null) q.write('&radius=$radius');
    final res = await _api.get(q.toString());
    if (res.statusCode != 200) {
      throw Exception('โหลดรูปสรุปแปลงไม่สำเร็จ (${res.statusCode})');
    }
    final body = jsonDecode(res.body);
    if (body is! Map) {
      return (
        count: 0,
        parts: const <({String type, List<List<LatLng>> rings})>[],
      );
    }
    final count = body['count'] is num ? (body['count'] as num).toInt() : 0;
    final rawParts = body['parts'];
    final parts = <({String type, List<List<LatLng>> rings})>[];
    if (rawParts is List) {
      for (final part in rawParts) {
        if (part is! Map) continue;
        final rings = _outlineRings(part['rings']);
        if (rings.isNotEmpty) {
          parts.add((type: '${part['type'] ?? ''}', rings: rings));
        }
      }
    }
    return (count: count, parts: parts);
  }

  /// ประเภทจุดเสี่ยงที่เก็บตอนซิงก์ปี — ใช้ทาสีขอบแปลงตอนไม่มีเน็ต
  Future<Map<String, String>> storedRiskTypes(Set<String?>? years) async {
    final uid = ParcelLocalStore.userScope;
    if (uid == null) return {};
    final seasons = years == null
        ? (await PlotDb.syncedSeasons(uid)).keys.toList()
        : years.whereType<String>().toList();
    final out = <String, String>{};
    for (final season in seasons) {
      final db = await PlotDb.open(uid, season);
      try {
        final raw = await db.getMeta('risks');
        if (raw == null) continue;
        final body = jsonDecode(raw);
        if (body is! Map) continue;
        for (final entry in body.entries) {
          final type = '${entry.value}';
          if (type.isNotEmpty) out['${entry.key}'] = type;
        }
      } catch (_) {
      } finally {
        await db.close();
      }
    }
    return out;
  }

  static final _overviewTileCache = <String, List<_OverviewTile>>{};
  static final _filterDotCache = <String, List<FilterDot>>{};

  Future<List<_OverviewTile>?> _overviewTiles(PlotDb db, String season) async {
    final key = '${ParcelLocalStore.userScope}|$season';
    final hit = _overviewTileCache[key];
    if (hit != null) return hit;
    final raw = await db.getMeta('overviewTiles');
    if (raw == null) return null;
    final body = jsonDecode(raw);
    if (body is! Map || body['tiles'] is! List) return null;
    final tiles = <_OverviewTile>[];
    for (final tile in body['tiles'] as List) {
      if (tile is! Map || tile['levels'] is! List) continue;
      final w = (tile['w'] as num?)?.toDouble();
      final s = (tile['s'] as num?)?.toDouble();
      final e = (tile['e'] as num?)?.toDouble();
      final n = (tile['n'] as num?)?.toDouble();
      if (w == null || s == null || e == null || n == null) continue;
      final levels =
          <
            ({
              double radius,
              List<({String type, List<List<LatLng>> rings})> parts,
            })
          >[];
      for (final level in tile['levels'] as List) {
        if (level is! Map || level['parts'] is! List) continue;
        final radius = (level['radius'] as num?)?.toDouble();
        if (radius == null) continue;
        final parts = <({String type, List<List<LatLng>> rings})>[];
        for (final part in level['parts'] as List) {
          if (part is! Map) continue;
          final rings = _outlineRings(part['rings']);
          if (rings.isNotEmpty) {
            parts.add((type: '${part['type'] ?? ''}', rings: rings));
          }
        }
        levels.add((radius: radius, parts: parts));
      }
      tiles.add(_OverviewTile(w, s, e, n, levels));
    }
    _overviewTileCache[key] = tiles;
    return tiles;
  }

  bool _ringInView(
    List<LatLng> ring,
    double west,
    double south,
    double east,
    double north,
  ) {
    var minLat = ring.first.latitude;
    var maxLat = minLat;
    var minLng = ring.first.longitude;
    var maxLng = minLng;
    for (final p in ring) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }
    return maxLng >= west &&
        minLng <= east &&
        maxLat >= south &&
        minLat <= north;
  }

  List<({String type, List<List<LatLng>> rings})> _tilePartsInView(
    List<_OverviewTile> tiles,
    double radius,
    double west,
    double south,
    double east,
    double north,
  ) {
    final parts = <({String type, List<List<LatLng>> rings})>[];
    for (final tile in tiles) {
      if (tile.e < west || tile.w > east || tile.n < south || tile.s > north) {
        continue;
      }
      for (final level in tile.levels) {
        if ((level.radius - radius).abs() > 0.0001) continue;
        for (final part in level.parts) {
          final rings = [
            for (final ring in part.rings)
              if (_ringInView(ring, west, south, east, north)) ring,
          ];
          if (rings.isNotEmpty) parts.add((type: part.type, rings: rings));
        }
      }
    }
    return parts;
  }

  int _ringCount(List<({String type, List<List<LatLng>> rings})> parts) =>
      parts.fold<int>(0, (n, part) => n + part.rings.length);

  /// ตอนมีตัวกรองนอกจากปี: รวมใหม่จากจุดกลางที่ตรงเงื่อนไข
  /// คืน count 0 + parts ว่างเมื่อไม่มีแปลงตรง ไม่คืน null เพื่อไม่ให้รูปเดิมค้าง
  Future<({int count, List<({String type, List<List<LatLng>> rings})> parts})?>
  _filteredLocalOutline({
    required Set<String?>? years,
    required double west,
    required double south,
    required double east,
    required double north,
    required Set<String> zones,
    required Set<String> caneTypes,
    required Set<bool> planted,
    required Set<String> groups,
  }) async {
    const empty = (
      count: 0,
      parts: <({String type, List<List<LatLng>> rings})>[],
    );
    final uid = ParcelLocalStore.userScope;
    if (uid == null) return empty;
    final seasons = years == null
        ? (await PlotDb.syncedSeasons(uid)).keys.toList()
        : years.whereType<String>().toList();
    if (seasons.isEmpty) return empty;
    final matched = <FilterDot>[];
    for (final season in seasons) {
      try {
        final db = await PlotDb.open(uid, season);
        final dots = await _filterDots(db, season);
        for (final dot in dots) {
          if (dot.longitude < west ||
              dot.longitude > east ||
              dot.latitude < south ||
              dot.latitude > north) {
            continue;
          }
          if (zones.isNotEmpty && !zones.contains(dot.zone)) continue;
          if (caneTypes.isNotEmpty && !caneTypes.contains(dot.caneType)) {
            continue;
          }
          if (planted.isNotEmpty &&
              !planted.contains(dot.caneType.trim().isNotEmpty)) {
            continue;
          }
          if (groups.isNotEmpty && !groups.contains(dot.caneGroup)) continue;
          matched.add(dot);
        }
      } catch (_) {}
    }
    final span = max(east - west, north - south);
    final radius = min(0.012, max(0.003, span / 28));
    final merged = mergeFilteredDots(dots: matched, radius: radius);
    return (
      count: matched.length,
      parts: [
        for (final part in merged)
          (
            type: part.type,
            rings: [
              for (final ring in part.rings)
                [
                  for (final point in ring)
                    LatLng(point.latitude, point.longitude),
                ],
            ],
          ),
      ],
    );
  }

  Future<List<FilterDot>> _filterDots(PlotDb db, String season) async {
    final key = '${ParcelLocalStore.userScope}|$season';
    final cached = _filterDotCache[key];
    if (cached != null) return cached;
    final stored = await db.getMeta('filterIndex');
    if (stored != null) {
      final decoded = decodeFilterIndex(stored);
      if (decoded != null) {
        _filterDotCache[key] = decoded;
        return decoded;
      }
    }
    Map<String, String> risks = const {};
    final rawRisks = await db.getMeta('risks');
    if (rawRisks != null) {
      try {
        final body = jsonDecode(rawRisks);
        if (body is Map) {
          risks = {
            for (final entry in body.entries) '${entry.key}': '${entry.value}',
          };
        }
      } catch (_) {}
    }
    final dots = <FilterDot>[];
    const page = 200;
    for (var offset = 0; ; offset += page) {
      final batch = await db.columnPage(
        offset,
        page,
        columns: const [
          'id',
          'centerLat',
          'centerLng',
          'zone',
          'caneType',
          'caneGroup',
        ],
      );
      if (batch.isEmpty) break;
      for (final row in batch) {
        final lat = (row['centerLat'] as num?)?.toDouble();
        final lng = (row['centerLng'] as num?)?.toDouble();
        if (lat == null || lng == null || !lat.isFinite || !lng.isFinite) {
          continue;
        }
        final id = '${row['id'] ?? ''}';
        dots.add(
          FilterDot(
            latitude: lat,
            longitude: lng,
            zone: '${row['zone'] ?? ''}',
            caneType: '${row['caneType'] ?? ''}',
            caneGroup: '${row['caneGroup'] ?? ''}',
            risk: risks[id] ?? '',
          ),
        );
      }
      await Future<void>.delayed(Duration.zero);
      if (batch.length < page) break;
    }
    _filterDotCache[key] = dots;
    try {
      await db.setMeta('filterIndex', encodeFilterIndex(dots));
    } catch (_) {}
    return dots;
  }

  /// รูปสรุปที่เก็บไว้ เลือกระดับที่ใกล้ความกว้างจอปัจจุบัน และนับแปลงในกรอบจากเครื่อง
  Future<({int count, List<({String type, List<List<LatLng>> rings})> parts})?>
  localOutline({
    required Set<String?>? years,
    required double west,
    required double south,
    required double east,
    required double north,
    Set<String> zones = const {},
    Set<String> caneTypes = const {},
    Set<bool> planted = const {},
    Set<String> groups = const {},
  }) async {
    final filtering =
        zones.isNotEmpty ||
        caneTypes.isNotEmpty ||
        planted.isNotEmpty ||
        groups.isNotEmpty;
    if (filtering) {
      return _filteredLocalOutline(
        years: years,
        west: west,
        south: south,
        east: east,
        north: north,
        zones: zones,
        caneTypes: caneTypes,
        planted: planted,
        groups: groups,
      );
    }
    final uid = ParcelLocalStore.userScope;
    if (uid == null) return null;
    final seasons = years == null
        ? (await PlotDb.syncedSeasons(uid)).keys.toList()
        : years.whereType<String>().toList();
    if (seasons.isEmpty) return null;
    final span = max(east - west, north - south);
    final want = min(0.012, max(0.003, span / 28));
    final parts = <({String type, List<List<LatLng>> rings})>[];
    var count = 0;
    for (final season in seasons) {
      final db = await PlotDb.open(uid, season);
      try {
        count += await db.countBox(west, south, east, north);
        if (want < 0.009) {
          final tiles = await _overviewTiles(db, season);
          if (tiles != null) {
            final preferred = want < 0.0045 ? 0.003 : 0.006;
            var picked = _tilePartsInView(
              tiles,
              preferred,
              west,
              south,
              east,
              north,
            );
            if (_ringCount(picked) > 160 && preferred == 0.003) {
              picked = _tilePartsInView(tiles, 0.006, west, south, east, north);
            }
            if (_ringCount(picked) <= 160) {
              parts.addAll(picked);
              continue;
            }
          }
        }
        final raw = await db.getMeta('overview');
        if (raw == null) continue;
        final body = jsonDecode(raw);
        if (body is! Map || body['levels'] is! List) continue;
        Map? best;
        var bestGap = double.infinity;
        for (final level in body['levels'] as List) {
          if (level is! Map || level['parts'] is! List) continue;
          final radius = (level['radius'] as num?)?.toDouble();
          if (radius == null) continue;
          var rings = 0;
          for (final part in level['parts'] as List) {
            if (part is Map && part['rings'] is List) {
              rings += (part['rings'] as List).length;
            }
          }
          // วงเยอะเกินเธรดแผนที่ค้าง — ข้ามระดับนั้น ใช้ระดับที่หยาบกว่า
          if (rings > 60) continue;
          final gap = (radius - want).abs();
          if (gap < bestGap) {
            bestGap = gap;
            best = level;
          }
        }
        if (best == null || best['parts'] is! List) continue;
        for (final part in best['parts'] as List) {
          if (part is! Map) continue;
          final rings = _outlineRings(part['rings']);
          if (rings.isNotEmpty) {
            parts.add((type: '${part['type'] ?? ''}', rings: rings));
          }
        }
      } catch (_) {
      } finally {
        await db.close();
      }
    }
    if (parts.isEmpty && count == 0) return null;
    return (count: count, parts: parts);
  }

  List<List<LatLng>> _outlineRings(Object? rawRings) {
    final rings = <List<LatLng>>[];
    if (rawRings is! List) return rings;
    for (final ring in rawRings) {
      if (ring is! List) continue;
      final points = <LatLng>[];
      for (final p in ring) {
        if (p is! Map) continue;
        final lat = p['latitude'];
        final lng = p['longitude'];
        if (lat is num && lng is num) {
          points.add(LatLng(lat.toDouble(), lng.toDouble()));
        }
      }
      if (points.length >= 3) rings.add(points);
    }
    return rings;
  }

  Future<ParcelPage> fetchParcels({
    String? box,

    /// เลือกเฉพาะปีการผลิต — null = ทุกปี, null ใน set = รวมแปลงไม่มีปี.
    Set<String?>? years,
    void Function(int received, int? total)? onProgress,

    /// เรียกตอนรับ bytes ครบแล้วกำลัง gunzip+parse ใน isolate —
    /// ช่วงนี้ UI ต้องโชว์สถานะ "กำลังเตรียมข้อมูล" ไม่งั้นดูเหมือนค้าง
    void Function()? onProcessing,
  }) async {
    // เลือกปีว่างเปล่า = เอาเฉพาะ draft ในเครื่อง (ถ้าส่ง years ว่าง
    // ไป backend จะตีความเป็น "ทุกปี")
    if (years != null && years.isEmpty) {
      return (items: await _drafts(), truncated: false, total: 0);
    }
    if (ApiConfig.enabled && _api != null) {
      // เลือกเฉพาะ "ไม่มีปี" → join ได้ '' — ส่งแค่ nullYear=1
      // ไม่ให้ backend รับ years= ว่างไปตีเป็นปีสตริงว่าง
      final yearQuery = years == null
          ? ''
          : () {
              final ys = years.whereType<String>().toList();
              return '${ys.isNotEmpty ? '&years=${Uri.encodeQueryComponent(ys.join(","))}' : ''}'
                  '${years.contains(null) ? '&nullYear=1' : ''}';
            }();
      final res = await _api.getStreamed(
        '${ApiEndpoints.plotsMap}?${box ?? fullBox}$yearQuery&scope=all',
        onProgress: onProgress,
        onProcessing: onProcessing,
      );
      if (res.statusCode != 200) {
        throw Exception('โหลดข้อมูลพื้นที่ไม่สำเร็จ (${res.statusCode})');
      }
      // เขียน cache ก่อน parse — ถ้าคราวหน้าเน็ตล่มยังมีข้อมูลเปิดได้
      unawaited(_local.writeParcelCache(res.body));
      // parse ใน isolate — payload หลายพันแปลง jsonDecode+map บน
      // main isolate จะค้างจอ โดยเฉพาะเครื่องสเปคต่ำ
      onProcessing?.call();
      final page = await compute(_parseParcelList, res.body);
      return (
        items: [...page.items, ...await _drafts()],
        truncated: page.truncated,
        total: page.total,
      );
    }
    // Mock — used only when the backend is disabled.
    return (
      items: [..._mockParcels, ...await _drafts()],
      truncated: false,
      total: _mockParcels.length,
    );
  }

  /// รายการแปลงแบบเพจ (`GET /plots`) — ใช้หน้ากิจกรรมแปลง
  /// cursor = nextCursor จากหน้าก่อน; filter ตรงกับพารามิเตอร์ backend
  Future<PlotPage> fetchPlots({
    int limit = 30,
    String? cursor,
    Set<String?>? years,
    Set<String>? zones,
    Set<String>? caneTypes,
    Set<bool>? planted,
    Set<String>? groupKinds,
    String? search,
  }) async {
    if (!ApiConfig.enabled || _api == null) {
      const PlotPage empty = (items: [], nextCursor: null, total: 0);
      return empty;
    }
    final p = StringBuffer('limit=$limit');
    if (cursor != null) {
      p.write('&cursor=${Uri.encodeQueryComponent(cursor)}');
    }
    if (years != null && years.isNotEmpty) {
      // เลือกเฉพาะ "ไม่มีปี" → join ได้ '' — อย่าส่ง years= เปล่า
      // ให้ backend ตีเป็นค่าปีว่าง ส่งแค่ nullYear=1 พอ
      final ys = years.whereType<String>().toList();
      if (ys.isNotEmpty) {
        p.write('&years=${Uri.encodeQueryComponent(ys.join(","))}');
      }
      if (years.contains(null)) p.write('&nullYear=1');
    }
    if (zones != null && zones.isNotEmpty) {
      p.write('&zone=${Uri.encodeQueryComponent(zones.join(","))}');
    }
    if (caneTypes != null && caneTypes.isNotEmpty) {
      p.write('&caneType=${Uri.encodeQueryComponent(caneTypes.join(","))}');
    }
    // เลือกครบทั้งสองสถานะ = เหมือนไม่กรอง ไม่ส่งพารามิเตอร์
    if (planted != null && planted.length == 1) {
      p.write('&planted=${planted.first ? "1" : "0"}');
    }
    if (groupKinds != null && groupKinds.length == 1) {
      p.write('&groupKind=${groupKinds.first}');
    }
    if (search != null && search.isNotEmpty) {
      p.write('&search=${Uri.encodeQueryComponent(search)}');
    }
    final res = await _api.get('${ApiEndpoints.plots}?$p');
    if (res.statusCode != 200) {
      throw Exception('โหลดรายการแปลงไม่สำเร็จ (${res.statusCode})');
    }
    // cache เฉพาะเพจแรกของ list ตัวกรองว่าง — หน้ากิจกรรมแปลง
    // เปิดมาเสิร์ฟของเก่าทันทีแล้ว refresh เงียบ (SWR เดียวกับ
    // meta/options); filter อื่นไม่ cache — key matrix ไม่คุ้ม
    if (cursor == null &&
        (years == null || years.isEmpty) &&
        (zones == null || zones.isEmpty) &&
        (caneTypes == null || caneTypes.isEmpty) &&
        (planted == null || planted.isEmpty) &&
        (groupKinds == null || groupKinds.isEmpty) &&
        (search == null || search.isEmpty)) {
      unawaited(_local.writePlotsListCache(res.body));
    }
    final j = jsonDecode(res.body) as Map<String, dynamic>;
    return _parsePlotPage(j);
  }

  /// ค้นแปลงทั้งฐานข้อมูลจากช่องค้นหาแผนที่ — `GET /plots?search=`
  /// ครอบชื่อ/เลขแปลง/รูท/รหัส/ชื่อชาวไร่ (ilike ฝั่ง server) —
  /// เจอแปลงที่ยังไม่โหลดเข้า viewport; ออฟไลน์ throw ให้ caller
  /// fallback ค้นในเครื่อง
  ///
  /// server เทียบ ilike ตรงเป๊ะรวมช่องว่าง — เลียน looseContains
  /// ฝั่ง client: ยิงทั้งคำตัดช่องว่าง ("ดาว ดาว"→"ดาวดาว") +
  /// ทีละคำพร้อมกันแล้วเอาตัวที่เจอทุกคำ (หลายคำคนละช่องก็เจอ)
  ///
  /// [onPartial] ถูกเรียกทันทีที่ผลคำตัดช่องว่างมาก่อน — caller โชว์
  /// ผลชุดแรกได้เลยไม่ต้องรอ query ทีละคำ (ที่ช้ากว่า) เสร็จ ผล
  /// union ตัวเต็มคืนจาก future ตามเดิม
  Future<List<Parcel>> searchParcels(
    String q, {
    void Function(List<Parcel> partial)? onPartial,
  }) async {
    final t = q.trim();
    if (t.isEmpty) return const [];
    if (ApiConfig.enabled && _api != null) {
      final compact = t.replaceAll(RegExp(r'\s+'), '');
      final tokens = t
          .split(RegExp(r'\s+'))
          .where((x) => x.isNotEmpty)
          .toSet()
          .toList();
      final compactF = _searchPlotsOnceWithFallback(compact);
      if (onPartial != null) {
        unawaited(
          compactF.then((list) {
            try {
              onPartial(list);
            } catch (_) {}
          }, onError: (_) {}),
        );
      }
      final results = await Future.wait([
        compactF,
        if (tokens.length > 1)
          for (final tok in tokens.take(4)) _searchPlotsOnceWithFallback(tok),
      ]);
      final out = <Parcel>[...results.first];
      if (tokens.length > 1) {
        final seen = {for (final p in out) p.id};
        var inter = results[1];
        for (final r in results.skip(2)) {
          final ids = {for (final p in r) p.id};
          inter = [
            for (final p in inter)
              if (ids.contains(p.id)) p,
          ];
        }
        for (final p in inter) {
          if (seen.add(p.id)) out.add(p);
        }
      }
      return out;
    }
    // Mock — ค้นในชุดปลอมด้วยเกณฑ์ช่องเดียวกัน + ทนช่องว่าง
    // เหมือน _matchesSearch ของ VM (helper looseContains ตัวเดียวกัน)
    return [
      for (final p in _mockParcels)
        if (looseContains(
          '${p.name} ${p.owner ?? ''} ${p.meta?.farmerName ?? ''} '
          '${p.meta?.farmerId ?? ''} ${p.meta?.rootNo ?? ''}',
          t,
        ))
          p,
    ];
  }

  /// ค้นคำเดียว — ผลว่าง → ลอง variant เผื่อพิมพ์ผิดต่อ (คนพิมพ์
  /// "อ่อย" แทน "อ้อย" หรือพิมพ์ติดกันไม่เว้นวรรค "แปลงบ" — server
  /// เทียบ ilike ดิบไม่เจอ ต้องยิงทางเลือกเอง; ไม่มี variant ที่
  /// น่าจะเป็น = ไม่เสีย query)
  Future<List<Parcel>> _searchPlotsOnceWithFallback(String q) async {
    final first = await _searchPlotsOnce(q);
    if (first.isNotEmpty) return first;
    final variants = thaiSearchVariants(q);
    if (variants.isEmpty) return first;
    final parts = await Future.wait([
      for (final v in variants) _searchPlotsOnce(v),
    ]);
    return [for (final p in parts) ...p];
  }

  /// ยิง `/plots?search=` ครั้งเดียวต่อ 1 คำค้น — แยกออกมาให้
  /// searchParcels ยิงหลายรูปแบบคำ (ตัดช่องว่าง/ทีละคำ) พร้อมกันได้
  Future<List<Parcel>> _searchPlotsOnce(String q) async {
    final res = await _api!.get(
      '${ApiEndpoints.plots}?limit=30&scope=all'
      '&search=${Uri.encodeQueryComponent(q)}',
    );
    if (res.statusCode != 200) {
      throw Exception('ค้นหาแปลงไม่สำเร็จ (${res.statusCode})');
    }
    final j = jsonDecode(res.body) as Map<String, dynamic>;
    final out = <Parcel>[];
    for (final x in j['items'] is List ? j['items'] as List : const []) {
      try {
        out.add(Parcel.fromJson(x as Map<String, dynamic>));
      } catch (_) {}
    }
    return out;
  }

  /// parse body /plots เดียวกัน — ใช้ทั้ง fetch สดและ disk cache
  /// item เสียตัวเดียวข้ามไป — ไม่ให้ล้มทั้งเพจ
  static PlotPage _parsePlotPage(Map<String, dynamic> j) {
    final parsed = <PlotListItem>[];
    for (final x in j['items'] is List ? j['items'] as List : const []) {
      try {
        parsed.add(PlotListItem.fromJson(x as Map<String, dynamic>));
      } catch (_) {}
    }
    return (
      items: parsed,
      nextCursor: j['nextCursor']?.toString(),
      total: toIntOrNull(j['total']) ?? 0,
    );
  }

  /// เพจแรกของ list ตัวกรองว่างจาก disk cache — stale ของ SWR
  /// ในหน้ากิจกรรมแปลง; null = ไม่เคยโหลด/อ่านไม่ได้
  Future<PlotPage?> loadCachedPlotsList() async {
    final body = await _local.readPlotsListCache();
    if (body == null) return null;
    try {
      return _parsePlotPage(jsonDecode(body) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  /// รายละเอียดแปลงทีละตัว (`GET /plots/:id`) — ใช้ตอนแตะแปลงบน
  /// แผนที่ meta ครบอยู่ที่นี่ ไม่ต้องฝังมากับ bulk payload ของ map
  /// คืน null เมื่อโหลดไม่ได้ (ออฟไลน์/ไม่พบ) — UI fallback ใช้ข้อมูล
  /// ที่มีใน Parcel อยู่แล้ว
  Future<PlotDetail?> fetchParcelDetail(String id) async {
    if (!ApiConfig.enabled || _api == null) return null;
    try {
      final res = await _api.get(ApiEndpoints.plot(id));
      if (res.statusCode == 200) {
        // เน็ตใช้ได้แล้ว — ล้างคิว PATCH ที่ค้างไว้เผื่อมี
        unawaited(flushPendingEdits());
        final j = jsonDecode(res.body);
        if (j is Map<String, dynamic>) {
          // เขียน disk cache — ครั้งหน้าเปิดแปลงนี้ขึ้นข้อมูลทันที
          unawaited(_local.writePlotDetail(id, j));
          return PlotDetail.of(j);
        }
        return null;
      }
    } catch (_) {}
    return null;
  }

  /// detail จาก disk cache — stale ของ SWR ใน ParcelDetailViewModel;
  /// null = ไม่เคยเปิดแปลงนี้/อ่านไม่ได้
  Future<PlotDetail?> loadCachedPlotDetail(String id) async {
    try {
      final j = await _local.readPlotDetail(id);
      return j == null ? null : PlotDetail.of(j);
    } catch (_) {
      return null;
    }
  }

  /// เวลาที่เคย fetch detail แปลงนี้ล่าสุด — ป้าย "อัปเดตล่าสุด"
  Future<DateTime?> cachedPlotDetailAt(String id) =>
      _local.readPlotDetailAt(id);

  /// เวลาที่เขียน cache list หน้ากิจกรรมล่าสุด — ป้าย "อัปเดตล่าสุด"
  Future<DateTime?> plotsListCacheTime() => _local.plotsListCacheTime();

  /// ร่างเก่าอาจเซฟปีเป็นเลขล้วน ("2568") — normalize เป็น
  /// "2568/69" ให้ตรง options ฝั่ง backend ก่อนส่ง/เก็บ
  static String? _normYear(String? v) {
    final t = v?.trim();
    if (t == null || t.isEmpty) return null;
    if (RegExp(r'^\d{4}$').hasMatch(t)) {
      final y = int.tryParse(t);
      if (y != null) {
        return '$y/${((y + 1) % 100).toString().padLeft(2, '0')}';
      }
    }
    return t;
  }

  /// Creates a new parcel — POST /plots when the backend is on.
  /// [productionYear]/[officerName] are collected now and forwarded
  /// once the backend schema supports them.
  /// ขอบที่กำลังจะบันทึกทับกับแปลงไหนบ้าง — POST /plots/overlap-check
  /// (check-only ไม่เขียน DB); คืน null = เช็กไม่ได้ — caller ข้าม
  /// ไปให้ POST ตัดสินเองเพราะ backend กันทับซ้ำอีกชั้นอยู่แล้ว;
  /// season ว่าง = ข้ามเช็ก (backend บังคับ season ต้องไม่ว่าง)
  Future<List<OverlapHit>?> checkOverlap({
    required List<LatLng> points,
    Map<String, Object?>? survey,
    String? season,
    String? farmerId,
  }) async {
    final api = _api;
    if (!ApiConfig.enabled || api == null) return null;
    if (season == null || season.isEmpty) return null;
    if (survey == null && points.length < 3) return null;
    try {
      final res = await api.postJson(ApiEndpoints.plotOverlapCheck, {
        'season': season,
        'survey': ?survey,
        'farmerId': ?farmerId,
        if (survey == null)
          'points': [
            for (final p in points)
              {'latitude': p.latitude, 'longitude': p.longitude},
          ],
      });
      if (res.statusCode != 200) return null;
      final j = jsonDecode(res.body);
      final raw = j is Map && j['conflicts'] is List
          ? j['conflicts'] as List
          : const [];
      return [
        for (final c in raw)
          if (c is Map)
            (
              name: '${c['name'] ?? ''}'.trim().isEmpty ? null : '${c['name']}',
              sqm: toDoubleOrNull(c['overlapSqm']) ?? 0,
              percent: toDoubleOrNull(c['overlapPercent']) ?? 0,
            ),
      ];
    } catch (_) {
      return null;
    }
  }

  /// อ่านรายการ conflict เป็นประโยคเดียว — แปลงของชาวไร่คนเดียวกัน
  /// backend ใส่ชื่อมาให้, ของคนอื่นเห็นแค่สัดส่วนที่ทับ
  String _overlapText(List<OverlapHit> conflicts) => [
    for (final c in conflicts)
      c.name != null ? '${c.name} (ทับ ${c.percent}%)' : 'ทับ ${c.percent}%',
  ].join(', ');

  Future<Parcel> createParcel({
    required String name,
    String variety = '',
    String? productionYear,
    String? officerName,
    String? project,
    String? farmerName,
    String? farmerId,
    String? caneGroup,
    String? zone,
    String? province,
    String? district,
    String? subdistrict,
    String? village,
    String? rootNo,
    String? sequenceNo,
    String? prevPlotNo,
    String? caneType,
    String? caneVariety,
    String? ownership,
    String? terrain,
    String? hasLoss,
    String? lossRai,
    String? targetYield,
    String? note,
    List<String> photos = const [],
    bool draft = false,
    required List<LatLng> points,
    required String id,
    Map<String, Object?>? survey,
  }) async {
    productionYear = _normYear(productionYear);
    // Draft = save on device only, never posts to the backend.
    if (!draft && ApiConfig.enabled && _api != null) {
      // เช็กทับก่อนส่งจริง — เตือนชื่อแปลงที่ทับทันทีแทนที่จะรอ
      // 409 กลับมา; เช็กไม่ได้ (ออฟไลน์/endpoint ผิด) → ข้ามไป
      // ให้ POST ตัดสินเอง เพราะ backend กันทับซ้ำอีกชั้นอยู่แล้ว
      final conflicts = await checkOverlap(
        points: points,
        survey: survey,
        season: productionYear,
        farmerId: farmerId,
      );
      if (conflicts != null && conflicts.isNotEmpty) {
        throw Exception(
          'แปลงนี้ทับกับแปลงที่วัดไว้แล้ว: ${_overlapText(conflicts)}',
        );
      }
      // late — อ่านเฉพาะเมื่อ draft ยัง false (try สำเร็จ);
      // catch ตั้ง draft=true → ไม่ถูกอ่านข้างล่าง
      late http.Response res;
      try {
        res = await _api.postJson(ApiEndpoints.plots, {
          'id': id,
          'name': name,
          'variety': variety,
          // Officer saves the plot for the picked farmer; farmers
          // omit it and the backend uses their own account.
          'farmerId': ?farmerId,
          'productionYear': ?productionYear,
          'officerName': ?officerName,
          'project': ?project,
          'caneGroup': ?caneGroup,
          'zone': ?zone,
          'province': ?province,
          'district': ?district,
          'subdistrict': ?subdistrict,
          'village': ?village,
          'rootNo': ?rootNo,
          'sequenceNo': ?sequenceNo,
          'prevPlotNo': ?prevPlotNo,
          'caneType': ?caneType,
          'caneVariety': ?caneVariety,
          'ownership': ?ownership,
          'terrain': ?terrain,
          'hasLoss': ?hasLoss,
          'lossRai': ?double.tryParse(lossRai ?? ''),
          'targetYield': ?double.tryParse(targetYield ?? ''),
          'note': ?note,
          'survey': ?survey,
          if (survey == null)
            'points': [
              for (final p in points)
                {'latitude': p.latitude, 'longitude': p.longitude},
            ],
        });
      } on TransportException {
        // เน็ตหลุด/timeout กลางส่ง — ฟอร์มกับขอบที่กรอกมาต้องไม่
        // หาย: fallback เซฟเป็นร่างในเครื่อง (user ยืนยันส่งใหม่
        // จากหน้าร่างได้) — server ตอบกลับมาแล้ว (4xx/5xx) ยัง
        // throw เหมือนเดิมเพราะเป็น rejection ไม่ใช่ transport
        draft = true;
      }
      if (!draft) {
        if (res.statusCode >= 300) {
          throw Exception('บันทึกแปลงไม่สำเร็จ: ${_errorDetail(res)}');
        }
        final createdJson = jsonDecode(res.body) as Map<String, dynamic>;
        final created = Parcel.fromJson(createdJson);
        // write-through: ขึ้นแผนที่แปลงทั้งหมดทันที (แปลงรออนุมัติไม่ขึ้น)
        await PlotCacheWriter.upsertDetail(createdJson);
        // แปลงขึ้น server แล้ว — ต่อด้วยรูปปก (พลาดไม่ throw แค่เตือน+คิวไว้)
        _photoNotice = await _uploadPlotPhoto(created.id, photos);
        return created;
      }
    }
    // รูปจาก image_picker อยู่ใน temp cache — ระบบล้างได้ทุกเมื่อ
    // draft เก็บแค่ path เลยต้อง copy ไป documents ของแอปก่อน
    final storedPhotos = [for (final p in photos) await _local.persistPhoto(p)];
    final local = Parcel(
      // microseconds + counter — บันทึก 2 ครั้งใน ms เดียวกันไม่ชน id
      // (id ชน = SharedPreferences ทับกัน ร่างหาย)
      id: 'local-${DateTime.now().microsecondsSinceEpoch}-${_draftSeq++}',
      name: name,
      points: points,
      productionYear: productionYear,
      owner: farmerName,
      variety: variety.isEmpty ? null : variety,
      isDraft: draft,
      savedAt: draft ? DateTime.now() : null,
      // เก็บ payload ฟอร์มครบไว้ใน meta — หน้าฉบับร่างใช้แสดง +
      // replay เป็น POST จริงตอน "ยืนยัน" / prefill ตอน "แก้ไข"
      meta: ParcelMeta({
        'clientId': id,
        'productionYear': ?productionYear,
        'officerName': ?officerName,
        'project': ?project,
        'farmerName': ?farmerName,
        'farmerId': ?farmerId,
        'caneGroup': ?caneGroup,
        'zone': ?zone,
        'province': ?province,
        'district': ?district,
        'subdistrict': ?subdistrict,
        'village': ?village,
        'rootNo': ?rootNo,
        'sequenceNo': ?sequenceNo,
        'prevPlotNo': ?prevPlotNo,
        'caneType': ?caneType,
        'caneVariety': ?caneVariety,
        'ownership': ?ownership,
        'terrain': ?terrain,
        'hasLoss': ?hasLoss,
        'lossRai': ?lossRai,
        'targetYield': ?targetYield,
        'note': ?note,
        'survey': ?survey,
        // path รูปถ่ายตอนบันทึก — หน้าร่างใช้แสดง + ฟอร์ม prefill
        if (storedPhotos.isNotEmpty) 'photos': storedPhotos,
      }),
    );
    if (draft) await _local.saveDraft(local);
    return local;
  }

  /// อัปเดต meta ของแปลง — PATCH /plots/:id คืน detail ล่าสุด
  /// (ใช้หน้า "แก้ไข รูท & ลำดับ" เป็นหลัก)
  Future<PlotDetail?> updateParcelMeta(
    String id, {
    required int version,
    String? rootNo,
    String? sequenceNo,
    String? caneType,
    String? productionYear,
    String? officerName,
    String? project,
    String? caneGroup,
    String? zone,
    String? prevPlotNo,
    String? caneVariety,
    String? ownership,
    String? terrain,
    String? hasLoss,
    String? lossRai,
    String? targetYield,
    String? note,
  }) async {
    if (!ApiConfig.enabled || _api == null) return null;
    // ส่งคิวที่ค้างก่อน — รักษาลำดับการแก้ไขต่อแปลง
    // (transport error ภายใน flush ถูกกลืน — คิวค้างต่อ)
    await flushPendingEdits();
    final body = <String, Object?>{
      'version': version,
      'rootNo': ?rootNo,
      'sequenceNo': ?sequenceNo,
      'caneType': ?caneType,
      'productionYear': ?productionYear,
      'officerName': ?officerName,
      'project': ?project,
      'caneGroup': ?caneGroup,
      'zone': ?zone,
      'prevPlotNo': ?prevPlotNo,
      'caneVariety': ?caneVariety,
      'ownership': ?ownership,
      'terrain': ?terrain,
      'hasLoss': ?hasLoss,
      'lossRai': ?double.tryParse(lossRai ?? ''),
      'targetYield': ?double.tryParse(targetYield ?? ''),
      'note': ?note,
    };
    http.Response res;
    try {
      // _send throw เฉพาะข้อผิดพลาดชั้น transport (timeout/socket)
      // — error จาก server กลับมาเป็น Response ปกติ ไม่เข้า catch
      res = await _api.patchJson(ApiEndpoints.plot(id), body);
    } catch (_) {
      // เน็ตขาด: เก็บไว้ในคิวส่งใหม่เมื่อออนไลน์ ข้อมูลไม่หาย
      await _queuePendingEdit(id, body);
      throw const PendingEditQueued();
    }
    if (res.statusCode == 200) {
      final j = jsonDecode(res.body);
      unawaited(
        _cacheEdited(
          j,
          () => patchLocalPlotMeta(
          id,
          rootNo: rootNo,
          sequenceNo: sequenceNo,
          caneType: caneType,
          productionYear: productionYear,
          officerName: officerName,
          project: project,
          caneGroup: caneGroup,
          zone: zone,
          prevPlotNo: prevPlotNo,
          caneVariety: caneVariety,
          ownership: ownership,
          terrain: terrain,
          hasLoss: hasLoss,
          lossRai: lossRai,
          targetYield: targetYield,
          note: note,
          ),
        ),
      );
      return j is Map<String, dynamic> ? PlotDetail.of(j) : null;
    }
    // version ที่ส่ง stale (มีคนแก้แปลงระหว่างเปิดหน้า) — server
    // ตอบ 409 พร้อม detail ปัจจุบันใน `current` ลองอีกครั้งด้วย
    // version สด เหมือนที่คิวออฟไลน์ทำใน _flushPending
    if (res.statusCode == 409) {
      try {
        final j = jsonDecode(res.body);
        final fresh = j is Map ? j['current'] : null;
        final v = fresh is Map ? fresh['version'] : null;
        if (j is Map && j['code'] == 'VERSION_CONFLICT' && v is int) {
          body['version'] = v;
          res = await _api.patchJson(ApiEndpoints.plot(id), body);
          if (res.statusCode == 200) {
            final j2 = jsonDecode(res.body);
            unawaited(
              _cacheEdited(
                j2,
                () => patchLocalPlotMeta(
                id,
                rootNo: rootNo,
                sequenceNo: sequenceNo,
                caneType: caneType,
                productionYear: productionYear,
                officerName: officerName,
                project: project,
                caneGroup: caneGroup,
                zone: zone,
                prevPlotNo: prevPlotNo,
                caneVariety: caneVariety,
                ownership: ownership,
                terrain: terrain,
                hasLoss: hasLoss,
                lossRai: lossRai,
                targetYield: targetYield,
                note: note,
                ),
              ),
            );
            return j2 is Map<String, dynamic> ? PlotDetail.of(j2) : null;
          }
        }
      } catch (_) {
        // เน็ตหลุดระหว่าง retry — เข้าคิวเหมือน transport error
        await _queuePendingEdit(id, body);
        throw const PendingEditQueued();
      }
    }
    // แปลงถูกลบไปแล้ว (soft delete) — บอกผู้ใช้ชัด ๆ และเอาออกจากแผนที่ในเครื่อง
    if (res.statusCode == 410) {
      unawaited(PlotCacheWriter.removePlot(id));
      throw const PlotGoneException();
    }
    throw Exception('บันทึกไม่สำเร็จ: ${_errorDetail(res)}');
  }

  /// write-through หลังแก้แปลงสำเร็จ — detail มีขอบแปลงครบ → เขียนทั้งแถว
  /// (ย้ายปี/ย้ายขอบก็ตามทัน) ไม่งั้นแก้เฉพาะคอลัมน์ meta แบบเดิม
  Future<void> _cacheEdited(
    Object? detail,
    Future<void> Function() fallback,
  ) async {
    if (detail is Map<String, dynamic> && detail['points'] is List) {
      if (await PlotCacheWriter.upsertDetail(detail)) return;
    }
    await fallback();
  }

  /// ลบแปลงของชาวไร่เจ้าของ - DELETE /plots/:id
  Future<void> deleteParcel(String id, {int? version}) async {
    if (!ApiConfig.enabled || _api == null) {
      throw Exception('ยังไม่เชื่อมต่อเซิร์ฟเวอร์');
    }
    final q = version == null ? '' : '?version=$version';
    final http.Response res;
    try {
      res = await _api.delJson('${ApiEndpoints.plot(id)}$q');
    } on TransportException {
      throw Exception('เชื่อมต่อเซิร์ฟเวอร์ไม่ได้');
    }
    if (res.statusCode == 204 ||
        res.statusCode == 200 ||
        res.statusCode == 410) {
      // write-through: soft delete แล้วเอาออกจากแผนที่/ cache ทันที
      await PlotCacheWriter.removePlot(id);
      return;
    }
    if (res.statusCode == 409) throw Exception('ข้อมูลถูกแก้จากที่อื่นแล้ว');
    if (res.statusCode == 403) {
      throw Exception('เฉพาะชาวไร่เจ้าของแปลงที่ลบได้');
    }
    throw Exception('ลบไม่สำเร็จ: ${_errorDetail(res)}');
  }

  Future<Uint8List?> loadServerImage(String url) {
    final api = _api;
    if (!ApiConfig.enabled || api == null) return Future.value(null);
    return api.getImageBytes(url);
  }

  /// โยนเมื่อ PATCH ถูกเก็บเข้าคิวเพราะออฟไลน์ — caller แสดง
  /// "บันทึกไว้ในเครื่อง" แทน error

  // ---- คิว PATCH ที่ค้างเพราะออฟไลน์ — retry เมื่อเน็ตกลับ ----

  String? _photoNotice;

  /// ข้อความเตือนจากการส่งรูปปกรอบล่าสุดของ createParcel — อ่านแล้วล้าง
  String? takePhotoNotice() {
    final n = _photoNotice;
    _photoNotice = null;
    return n;
  }

  /// POST /plots/:id/photo (ช่อง `photo`) — พลาดไม่ throw: คิว pending edit
  /// kind 'plotPhoto' แล้วคืนข้อความเตือน
  Future<String?> _uploadPlotPhoto(String plotId, List<String> photos) async {
    final api = _api;
    if (api == null || kIsWeb) return null;
    String? path;
    for (final p in photos) {
      if (File(p).existsSync()) {
        path = p;
        break;
      }
    }
    if (path == null) return null;
    const retryNote =
        'บันทึกแปลงแล้ว แต่ส่งรูปไม่สำเร็จ — จะลองส่งใหม่อัตโนมัติ';
    try {
      final res = await api.uploadPhoto(ApiEndpoints.plotPhoto(plotId), path);
      final code = res.statusCode;
      if (code >= 200 && code < 300) return null;
      // ไม่ใช่เจ้าของแปลง (นักส่งเสริม) — backend อนุญาตเฉพาะเกษตรกรเจ้าของ
      if (code == 403 || code == 404) return null;
      if (code != 401 && code != 408 && code != 429 && code < 500) {
        return 'บันทึกแปลงแล้ว แต่ส่งรูปไม่สำเร็จ: ${_errorDetail(res)}';
      }
    } catch (_) {}
    try {
      // รูป image_picker อยู่ใน temp cache — copy เข้า documents ก่อนคิว
      final kept = await _local.persistPhoto(path);
      await _queuePendingEdit(plotId, {'photoPath': kept}, kind: 'plotPhoto');
    } catch (_) {}
    return retryNote;
  }

  /// เก็บงานค้างส่งไว้ภายหลัง — แปลงเดียวกัน+kind เดียวกัน merge
  /// เป็น entry เดียวโดยรวมฟิลด์ของทุกรอบที่คิวไว้ (ค่าใหม่ชนะต่อ
  /// ฟิลด์) — ถ้าทับทั้ง body การแก้คนละฟิลด์ 2 รอบจะเหลือแค่รอบ
  /// สุดท้าย; kind 'patch' = PATCH /plots/:id, ส่วน 'riskPoint' /
  /// 'cut' / 'confirm' / 'project' = PUT ไป path ย่อยของแปลง
  /// (ค่าเก่าที่ไม่มี kind = patch)
  Future<void> _queuePendingEdit(
    String id,
    Map<String, Object?> body, {
    String kind = 'patch',
  }) => _local.updatePendingEdits((items) async {
    bool same(Map<String, dynamic> e) {
      if (e['plotId'] != id || '${e['kind'] ?? 'patch'}' != kind) {
        return false;
      }
      // คำขอแต่ละใบ = entry แยก — ห้าม merge (ส่งคำขอ2 รอบคือ
      // 2 ใบอนุมัติ ไม่ใช่ upsert; merge จะกลืนใบแรกหาย)
      if (kind == 'plotRequest') return false;
      // คิวลบกิจกรรม — คนละ activityId = คนละรายการ ห้ามรวม
      // (ลบ 2 กิจกรรมของแปลงเดียวแล้ว merge จะเหลือแค่ตัวท้าย)
      if (kind == 'activityDelete') {
        final eb = e['body'];
        return eb is Map && '${eb['activityId']}' == '${body['activityId']}';
      }
      return true;
    }

    // merge เฉพาะ patch (partial update) — kind ที่ส่ง body เต็ม
    // ชุดแบบ upsert (riskPoint) ต้องทับทั้งก้อน ไม่งั้นฟิลด์ที่
    // ผู้ใช้ลบออกในรอบใหม่จะติดกลับมาจากค่าที่คิวไว้ก่อนหน้า
    final prev = kind == 'patch'
        ? items
              .where(same)
              .map((e) => e['body'])
              .whereType<Map>()
              .fold<Map<String, Object?>>(
                {},
                (acc, b) => acc..addAll(Map<String, Object?>.from(b)),
              )
        : const <String, Object?>{};
    items.removeWhere(same);
    items.add({
      'plotId': id,
      'kind': kind,
      'body': {...prev, ...body},
      'queuedAt': DateTime.now().toIso8601String(),
    });
  });

  /// ลองส่งคิวค้างทั้งหมดตามลำดับ — หยุดเมื่อเจอ transport error
  /// (ยังออฟไลน์อยู่ คิวที่เหลือค้างไว้รอรอบหน้า); 4xx/5xx จาก
  /// server = รายการนั้นใช้ไม่ได้แล้ว ตัดทิ้งไม่ให้ติดค้างนิรันดร์
  /// แต่บันทึกไว้ใน failed list ไม่ให้ข้อมูลที่ผู้ใช้แก้หายเงียบๆ
  Future<void> flushPendingEdits() async {
    // PATCH ต่อเนื่องใช้เวลานานได้ (30s timeout × N รายการ) — ยิง
    // network นอก _serialized write lock เดี๋ยว save อื่น (ร่าง/
    // รูป/จุดเสี่ยง) ค้างตามคิว; กัน flush ซ้อนด้วย flag — snapshot
    // เดียวกันส่งซ้ำ = PATCH เดิม idempotent แต่เสียเวลาเปล่า
    if (!ApiConfig.enabled || _api == null) return;
    // เรียกซ้อนตอนกำลัง flush (เช่น retryFailedEdit/auto-flush
    // จาก PATCH ที่ล้มพร้อมกัน) — entry ใหม่เข้าคิวหลัง snapshot
    // ไปแล้ว ถ้า return เงียบจะไม่ได้ส่งจนกว่าจะมี trigger รอบ
    // หน้า (อาจไม่มีเลย) → ทำเครื่องหมายวนรอบใหม่แทน
    if (_flushing) {
      _flushAgain = true;
      return;
    }
    _flushing = true;
    try {
      do {
        _flushAgain = false;
        await _flushPending();
      } while (_flushAgain);
    } finally {
      _flushing = false;
    }
  }

  bool _flushing = false;
  bool _flushAgain = false;

  Future<void> _flushPending() async {
    final api = _api;
    if (api == null) return;
    // snapshot คิวออกมาก่อน — entry ที่เข้ามาระหว่างยิงจะไม่โดนจับ
    // (queuedAt ใหม่เสมอ removeWhere ไม่ชน)
    final snapshot = await _local.loadPendingEdits();
    final failed = <Map<String, dynamic>>[];
    final sentKeys = <String>{}, droppedKeys = <String>{};
    final photoCleanup = <String>[];
    String keyOf(Map<String, dynamic> e) => '${e['plotId']}|${e['queuedAt']}';
    for (final e in snapshot) {
      final key = keyOf(e);
      // entry เสีย (body ไม่ใช่ Map) — ส่งต่อไม่ได้ตลอดกาล ตัดทิ้ง
      // ไม่งั้นตัวเสียตัวเดียวขวางคิวตัวหลังทั้งหมด (catch→break)
      final rawBody = e['body'];
      if (rawBody is! Map) {
        droppedKeys.add(key);
        continue;
      }
      final plotId = '${e['plotId']}';
      // kind บอกว่าส่งไป endpoint ไหน — entry เก่า (ก่อนมี field
      // นี้) ถือเป็น patch เสมอ
      final kind = '${e['kind'] ?? 'patch'}';
      final body = Map<String, Object?>.from(rawBody);
      if (kind == 'plotPhoto') {
        final path = '${body['photoPath'] ?? ''}';
        if (path.isEmpty || kIsWeb || !File(path).existsSync()) {
          droppedKeys.add(key);
          continue;
        }
        final http.Response pr;
        try {
          pr = await api.uploadPhoto(ApiEndpoints.plotPhoto(plotId), path);
        } catch (_) {
          break; // ยังออฟไลน์
        }
        final c = pr.statusCode;
        if (c >= 200 && c < 300) {
          sentKeys.add(key);
          photoCleanup.add(path);
          continue;
        }
        if (c == 401 || c == 408 || c == 429 || c >= 500) break;
        // 403/404/400/413 — ส่งซ้ำก็ซ้ำ ตัดทิ้งเงียบๆ (ห้าม break ไม่งั้น 403 ขวางคิวอื่น)
        droppedKeys.add(key);
        photoCleanup.add(path);
        continue;
      }
      http.Response res;
      try {
        // kind → endpoint: 'patch' = PATCH /plots/:id ส่วน kind
        // upsert ทั้งหลายใช้ PUT ไป path ย่อยของแปลงเดียวกัน
        res = switch (kind) {
          'riskPoint' => await api.putJson(
            '${ApiEndpoints.plot(plotId)}/risk-point',
            body,
          ),
          'cut' => await api.putJson('${ApiEndpoints.plot(plotId)}/cut', body),
          'confirm' => await api.putJson(
            '${ApiEndpoints.plot(plotId)}/confirm',
            body,
          ),
          'project' => await api.putJson(
            '${ApiEndpoints.plot(plotId)}/project',
            body,
          ),
          'activityDelete' => await api.delJson(_activityDeletePath(body)),
          'plotRequest' => await api.postJson(
            '${ApiEndpoints.plot(plotId)}/requests',
            body,
          ),
          _ => await api.patchJson(ApiEndpoints.plot(plotId), body),
        };
      } catch (_) {
        // transport error — ยังออฟไลน์ เก็บตัวนี้+ที่เหลือไว้แล้วหยุด
        break;
      }
      // version ที่คิวไว้ตอนลบอาจ stale — 409 พร้อม `current`
      // → ดึง version สดลองลบอีกครั้งเดียวเหมือน patch
      if (kind == 'activityDelete' && res.statusCode == 409) {
        try {
          final j = jsonDecode(res.body);
          final cur = j is Map ? j['current'] : null;
          final fresh = cur is Map ? toIntOrNull(cur['version']) : null;
          if (j is Map && j['code'] == 'VERSION_CONFLICT' && fresh != null) {
            body['version'] = fresh;
            res = await api.delJson(_activityDeletePath(body));
          }
        } catch (_) {
          break;
        }
      }
      // ไม่มีบน server อยู่แล้ว (ถูกลบไปก่อน) = เป้าหมายของ
      // การลบสำเร็จแล้ว ไม่นับเป็น fail
      if (kind == 'activityDelete' && res.statusCode == 404) {
        sentKeys.add(key);
        await _local.removeDeletedActivityId('${body['activityId'] ?? ''}');
        continue;
      }
      // version ที่คิวไว้ตั้งแต่ตอนแก้อาจ stale — server ตอบ 409
      // VERSION_CONFLICT พร้อมรายละเอียดปัจจุบันใน `current`
      // ดึง version สดแล้วส่งซ้ำครั้งเดียว แทนที่จะทิ้งการแก้ไข
      // ที่ผู้ใช้ตั้งใจไว้ (แก้ไข offline ชนะตามลำดับคิว)
      // (riskPoint ไม่มี version — upsert ไม่ชนกันอยู่แล้ว)
      if (kind == 'patch' && res.statusCode == 409) {
        try {
          final j = jsonDecode(res.body);
          final cur = j is Map ? j['current'] : null;
          final fresh = cur is Map ? cur['version'] : null;
          if (j is Map && j['code'] == 'VERSION_CONFLICT' && fresh is int) {
            body['version'] = fresh;
            res = await api.patchJson(ApiEndpoints.plot(plotId), body);
          }
        } catch (_) {
          // เน็ตหลุดระหว่าง retry — คิวไว้เหมือน transport error
          break;
        }
      }
      // DELETE คืน 204 / คำขอคืน 201 — นับ 2xx ทุกตัวเป็นสำเร็จ
      if (res.statusCode >= 200 && res.statusCode < 300) {
        sentKeys.add(key);
        if (kind == 'activityDelete') {
          await _local.removeDeletedActivityId('${body['activityId'] ?? ''}');
        }
        continue;
      }
      // 401/403 = session ยังไม่พร้อม (token ค้าง/หมดอายุ) ไม่ใช่
      // การปฏิเสธจริง — คิงไว้ส่งรอบหน้าเหมือน transport error
      if (res.statusCode == 401 || res.statusCode == 403) break;
      // server ปฏิเสธจริงๆ (หลัง retry แล้วยังไม่ผ่าน / 4xx-5xx
      // อื่น) — ตัดออกจากคิวแต่จดไว้ใน failed list พร้อมสาเหตุ
      // + ข้อความ error จริงจาก server (zod details ฯลฯ) ให้
      // ผู้ใช้/support ดูว่าผิดอะไร
      failed.add({
        'plotId': plotId,
        'kind': kind,
        'body': body,
        'status': res.statusCode,
        'detail': _errorDetail(res),
        'queuedAt': e['queuedAt'],
      });
      droppedKeys.add(key);
    }
    // apply การลบใน write lock — เฉพาะ entry ที่ snapshot เห็น
    // (plotId|queuedAt ตรง); entry ใหม่ที่ merge/เพิ่มระหว่าง
    // ยิงจะรอดและถูกส่งรอบหน้า
    if (sentKeys.isNotEmpty || droppedKeys.isNotEmpty) {
      await _local.updatePendingEdits((items) async {
        items.removeWhere((e) {
          final k = keyOf(e);
          return sentKeys.contains(k) || droppedKeys.contains(k);
        });
      });
      // รูปแปลงที่ส่ง/ทิ้งแล้ว — ลบไฟล์ถ้าไม่มี record ไหนอ้างอยู่
      for (final p in photoCleanup) {
        try {
          await _local.releasePhoto(p);
        } catch (_) {}
      }
    }
    // เขียน failed หลังจบ transform — recordFailedEdit ใช้ write
    // queue เดียวกัน เรียกซ้อนข้างใน updatePendingEdits จะ deadlock
    for (final f in failed) {
      try {
        await _local.recordFailedEdit(f);
      } catch (_) {}
    }
  }

  /// การแก้ไขที่ server ปฏิเสธตอนส่งคิว — expose ให้ layer บน
  /// แจ้งผู้ใช้ได้ (เช่น badge ในหน้าเมนู) ไม่ให้หายเงียบ
  Future<List<FailedEditRecord>> loadFailedEdits() async {
    final items = await _local.loadFailedEdits();
    // เติมชื่อแปลงจริงให้รายการที่ยังไม่มี — entry เก็บแค่ plotId
    // (cuid) ดูยาก; ดึง detail ครั้งเดียวแล้วเขียนกลับไว้เลย
    // รอบหน้าไม่ต้องยิงซ้ำ; ออฟไลน์/หาไม่เจอ → view fallback
    // โชว์ plotId เหมือนเดิม
    var dirty = false;
    for (final e in items) {
      if (e['plotName'] != null) continue;
      final d = await fetchParcelDetail('${e['plotId']}');
      final rawName = d?.name ?? '';
      final name = rawName.replaceAll(RegExp(r'\s+#\S+$'), '');
      if (name.isNotEmpty) {
        e['plotName'] = name;
        // เลขแปลง — meta.sequenceNo ก่อน ไม่มีก็เอา #NNN
        // ท้ายชื่อดิบ
        final no = d?.meta?.str('sequenceNo') ?? '';
        final tail = RegExp(r'#(\S+)$').firstMatch(rawName)?.group(1) ?? '';
        final plotNo = no.isNotEmpty ? no : tail;
        if (plotNo.isNotEmpty) e['plotNo'] = plotNo;
        dirty = true;
      }
    }
    if (dirty) {
      await _local.updateFailedEdits((current) async {
        for (final e in items) {
          final i = current.indexWhere((c) => _sameFailedEdit(c, e));
          if (i >= 0 && current[i]['plotName'] == null) {
            current[i]['plotName'] = e['plotName'];
            current[i]['plotNo'] = e['plotNo'];
          }
        }
      });
    }
    return [for (final m in items) FailedEditRecord(m)];
  }

  /// ส่งรายการที่โดนปฏิเสธเข้าคิวใหม่ — ค่าที่ผู้ใช้แก้ยังอยู่
  /// ครบใน body; flush จะ retry ด้วย version สดเองถ้ายัง stale
  /// (เดิม version ค้างเก่า → 409 → ระบบดึง current ลองอีกครั้ง)
  Future<void> retryFailedEdit(FailedEditRecord entry) async {
    final plotId = entry.plotId ?? '';
    final body = entry.body;
    // activityDelete ส่งไป path ของ activityId เอง ไม่ต้อง
    // ใช้ plotId — record ที่มาจาก server ล้วนอาจไม่มี plotId
    // ตอนคิวลบ เช็ก plotId ตรงนี้จะบล็อก retry ถาวร
    final needsPlotId = entry.kind != 'activityDelete';
    if (body == null || (needsPlotId && plotId.isEmpty)) {
      throw Exception('ข้อมูลรายการเสีย ส่งใหม่ไม่ได้');
    }
    await _queuePendingEdit(
      plotId,
      Map<String, Object?>.from(body),
      kind: entry.kind ?? 'patch',
    );
    await _local.updateFailedEdits((items) async {
      items.removeWhere((e) => _sameFailedEdit(e, entry.raw));
    });
    await flushPendingEdits();
  }

  /// ทิ้งรายการเดียว — ผู้ใช้ยืนยันแล้วว่าไม่เอาค่าที่เคยแก้;
  /// ถ้าเป็นการลบกิจกรรมที่ส่งไม่ถึง server ให้ล้าง tombstone
  /// ด้วย — record บน server ยังอยู่จริง การ์ดควรเด้งกลับ
  /// ไม่ใช่หายไปเงียบๆ ทั้งที่ยังไม่ได้ลบ
  Future<void> discardFailedEdit(FailedEditRecord entry) async {
    await _clearDeleteTombstone(entry.raw);
    await _local.updateFailedEdits((items) async {
      items.removeWhere((e) => _sameFailedEdit(e, entry.raw));
    });
  }

  /// ทิ้งทั้งหมด — ปุ่ม "ล้างรายการ" ในหน้าแจ้งเตือน;
  /// ล้าง tombstone ของการลบที่ค้างทั้งหมดเหมือนกัน
  Future<void> discardAllFailedEdits() async {
    for (final e in await _local.loadFailedEdits()) {
      await _clearDeleteTombstone(e);
    }
    await _local.clearFailedEdits();
  }

  /// ล้าง tombstone ถ้า entry เป็นการลบกิจกรรม —
  /// record ที่ซ่อนไว้จะกลับมาแสดงตามข้อมูลบน server
  Future<void> _clearDeleteTombstone(Map<String, dynamic> raw) async {
    if (raw['kind'] != 'activityDelete') return;
    final body = raw['body'];
    if (body is Map) {
      await _local.removeDeletedActivityId('${body['activityId'] ?? ''}');
    }
  }

  /// เทียบ entry ด้วย plotId+queuedAt — body อาจถูก merge/แก้
  /// ตอน retry เลยเทียบทั้ง object ไม่ได้
  static bool _sameFailedEdit(Map<String, dynamic> a, Map b) =>
      '${a['plotId']}' == '${b['plotId']}' &&
      '${a['queuedAt']}' == '${b['queuedAt']}';

  /// ส่งคำขออัปเดตแปลง (เมนู ⋮ → คำขอ1/2/กลุ่ม) —
  /// `POST /plots/:id/requests` body = {kind, value?, ...fields}
  /// (backend เก็บ payload ดิบ — field เสริมเข้า payload ตรงๆ)
  /// คืน status ที่ backend บันทึกจริง (เช่น "รออนุมัติ") ให้ UI แจ้งผู้ใช้
  Future<String> submitPlotRequest(
    String id, {
    required String kind,
    String? value,
    Map<String, String?>? fields,
  }) async {
    final body = <String, Object?>{
      'kind': kind,
      'value': ?value,
      if (fields != null)
        for (final e in fields.entries)
          if (e.value != null) e.key: e.value,
    };
    // mock mode (ปิด backend ตั้งใจ) — เพิ่มเข้า list คำขอปลอม
    // ให้หน้าอนุมัติเห็นของที่เพิ่งส่งทันที
    if (!ApiConfig.enabled) {
      final p = _mockParcels.where((x) => x.id == id).firstOrNull;
      _mockPlotRequests.insert(
        0,
        PlotRequestEntry(
          id: 'req-local-${DateTime.now().microsecondsSinceEpoch}',
          plotId: id,
          plotName: p?.name ?? 'แปลง $id',
          kind: kind,
          payload: Map<String, dynamic>.from(body)..remove('kind'),
          status: 'รออนุมัติ',
          createdAt: DateTime.now(),
          points: p?.points ?? const [],
        ),
      );
      return 'รออนุมัติ';
    }
    // ออฟไลน์/เน็ตหลุดกลางส่ง — เข้าคิวส่งอัตโนมัติเมื่อเน็ตกลับ
    // เหมือนคิว PATCH/กิจกรรม (flushPendingEdits kind 'plotRequest')
    if (_api == null) {
      await _queuePendingEdit(id, body, kind: 'plotRequest');
      throw const PendingEditQueued();
    }
    http.Response res;
    try {
      res = await _api.postJson('${ApiEndpoints.plot(id)}/requests', body);
    } on TransportException {
      await _queuePendingEdit(id, body, kind: 'plotRequest');
      throw const PendingEditQueued();
    }
    if (res.statusCode != 200 && res.statusCode != 201) {
      throw Exception('ส่งคำขอไม่สำเร็จ: ${_errorDetail(res)}');
    }
    try {
      final status = jsonDecode(res.body)['status'];
      if (status is String && status.isNotEmpty) return status;
    } catch (_) {}
    return 'รออนุมัติ';
  }

  /// ตัดสินคำขอ — `PATCH /plot-requests/:id` `{status}` (เฉพาะ
  /// OFFICER; backend กัน 409 "ตัดสินไปแล้ว" ถ้าคำขอถูกตัดสิน)
  /// คืนสถานะใหม่จาก backend หรือค่าที่ส่งถ้า parse ไม่ได้
  Future<String> updateRequestStatus(String requestId, String status) async {
    // mock mode — อัปเดตคำขอปลอมใน memory ให้หน้าอนุมัติเห็นผล
    if (!ApiConfig.enabled) {
      final i = _mockPlotRequests.indexWhere((r) => r.id == requestId);
      if (i >= 0) {
        final r = _mockPlotRequests[i];
        _mockPlotRequests[i] = PlotRequestEntry(
          id: r.id,
          plotId: r.plotId,
          plotName: r.plotName,
          kind: r.kind,
          status: status,
          createdAt: r.createdAt,
          productionYear: r.productionYear,
          requester: r.requester,
          farmerName: r.farmerName,
          areaSqm: r.areaSqm,
          payload: r.payload,
          points: r.points,
        );
      }
      return status;
    }
    if (_api == null) {
      throw Exception('ออฟไลน์อยู่ — ตัดสินคำขอไม่ได้');
    }
    final res = await _api.patchJson(
      '${ApiEndpoints.plotRequests}/$requestId',
      {'status': status},
    );
    if (res.statusCode != 200) {
      throw Exception('ตัดสินคำขอไม่สำเร็จ: ${_errorDetail(res)}');
    }
    try {
      final s = jsonDecode(res.body)['status'];
      if (s is String && s.isNotEmpty) return s;
    } catch (_) {}
    return status;
  }

  /// แจ้งเตือนของผู้ใช้ — `GET /notifications` คืน
  /// `{unread, items:[{id,title,body,createdAt ISO,read}]}`;
  /// badge sync จาก `unread` ของ server ไม่นับเอง (items ตัดที่
  /// 50 แต่ unread คือ count จริง)
  Future<({int unread, List<Map<String, dynamic>> items})>
  fetchNotifications() async {
    // mock mode — แจ้งเตือนปลอม + นับ unread จาก flag จริง
    if (!ApiConfig.enabled) {
      return (
        unread: _mockNotifications.where((n) => n['read'] != true).length,
        items: _mockNotifications,
      );
    }
    if (_api == null) {
      throw Exception('ออฟไลน์อยู่ — โหลดแจ้งเตือนไม่ได้');
    }
    final res = await _api.get(ApiEndpoints.notifications);
    if (res.statusCode != 200) {
      throw Exception('โหลดแจ้งเตือนไม่สำเร็จ: ${_errorDetail(res)}');
    }
    final decoded = jsonDecode(res.body);
    final items = decoded is Map && decoded['items'] is List
        ? [
            for (final x in decoded['items'] as List)
              if (x is Map) Map<String, dynamic>.from(x),
          ]
        : <Map<String, dynamic>>[];
    return (
      unread: decoded is Map ? toIntOrNull(decoded['unread']) ?? 0 : 0,
      items: items,
    );
  }

  /// ทำเครื่องหมายอ่านแล้วทั้งหมด — `POST /notifications/read`
  /// best-effort: พลาดแค่เงียบไว้ badge จะกลับมารอบโหลดหน้า
  Future<void> markNotificationsRead() async {
    if (!ApiConfig.enabled) {
      for (final n in _mockNotifications) {
        n['read'] = true;
      }
      return;
    }
    if (_api == null) return;
    try {
      await _api.postJson(ApiEndpoints.notificationsRead, const {});
    } catch (_) {}
  }

  /// ดาวน์โหลด/อัปเดตข้อมูลจุดเสี่ยงภัยพิบัติล่าสุด — GET /risk-points
  /// แล้ว merge เข้า local store ตาม plotId
  Future<int> downloadRiskPoints() async {
    if (!ApiConfig.enabled || _api == null) {
      throw Exception('ออฟไลน์อยู่ — ดาวน์โหลดไม่ได้');
    }
    final res = await _api.get(ApiEndpoints.riskPoints);
    if (res.statusCode != 200) {
      throw Exception('ดาวน์โหลดไม่สำเร็จ: ${_errorDetail(res)}');
    }
    final body = jsonDecode(res.body);
    final list = body is List
        ? body
        : body is Map
        ? body['items'] is List
              ? body['items'] as List
              : const []
        : const [];
    // upsert ทีละแปลงภายใต้ write queue เดียว — merge นอก queue
    // จะทับจุดที่ผู้ใช้เพิ่งบันทึกระหว่างโหลดกับเขียนหายเงียบ
    return _local.updateRiskPoints((items) async {
      var merged = 0;
      for (final x in list) {
        if (x is! Map) continue;
        final item = Map<String, dynamic>.from(x);
        final plotId = '${item['plotId'] ?? ''}';
        if (plotId.isEmpty) continue;
        items.removeWhere((r) => r['plotId'] == plotId);
        items.add(item);
        merged++;
      }
      return merged;
    });
  }

  /// Extension officers for the caretaker dropdown.
  /// Backend-ready: will list officer accounts once an endpoint
  /// exists; until then returns a placeholder list.
  Future<List<String>> fetchOfficers() async {
    if (ApiConfig.enabled && _api != null) {
      try {
        final res = await _api.get(ApiEndpoints.officers);
        if (res.statusCode == 200) {
          final body = jsonDecode(res.body);
          final items = body is List
              ? body
              : body is Map
              ? body['items'] is List
                    ? body['items'] as List
                    : const []
              : const [];
          // item ที่ไม่มี displayName ข้ามไป ไม่ล้มทั้ง list
          return [
            for (final j in items)
              if (j is Map && '${j['displayName'] ?? ''}'.isNotEmpty)
                '${j['displayName']}',
          ];
        }
        throw Exception('GET /officers → ${res.statusCode}');
      } catch (e) {
        debugPrint('fetchOfficers failed: $e');
        rethrow;
      }
    }
    // mock mode — นักส่งเสริมปลอมให้ dropdown ใน dev มีของเลือก
    if (!ApiConfig.enabled) return _mockOfficers;
    return const [];
  }

  /// Farmers under this officer's care (farmerCare links) — used in
  /// the save form so an officer can pick the plot owner.
  Future<List<FarmerRef>> fetchFarmers() async {
    if (ApiConfig.enabled && _api != null) {
      try {
        final res = await _api.get(ApiEndpoints.farmers);
        if (res.statusCode == 200) {
          final body = jsonDecode(res.body);
          final items = body is List
              ? body
              : body is Map
              ? body['items'] is List
                    ? body['items'] as List
                    : const []
              : const [];
          return [
            for (final j in items)
              if (j is Map)
                FarmerRef(
                  id: '${j['id']}',
                  name: '${j['displayName'] ?? j['username']}',
                ),
          ];
        }
        throw Exception('GET /farmers → ${res.statusCode}');
      } catch (e) {
        debugPrint('fetchFarmers failed: $e');
        rethrow;
      }
    }
    // mock mode — ชาวไร่ปลอมให้ picker "ชาวไร่คนใหม่" ใช้ได้ใน dev
    if (!ApiConfig.enabled) return _mockFarmers;
    return const [];
  }

  /// All picker option lists for the save form — master data served
  /// by the backend (`GET /meta/options`).
  /// master options เปลี่ยนน้อยมาก — cache future เดียวกันทั้งเซสชัน
  /// (endpoint ดึง prevPlots หลักหมื่นแถว ยิงซ้ำทุก sheet ช้า ~4 วิ);
  /// ล้มเหลวล้าง cache ให้ retry รอบหน้าได้
  Future<FormOptions>? _optionsCache;

  Future<FormOptions> fetchOptions() {
    return _optionsCache ??= _loadOptions().catchError((e) {
      _optionsCache = null;
      throw e;
    });
  }

  /// stale-while-revalidate — มี cache ในเครื่อง → คืนของเก่าทันที
  /// แล้วยิง remote อัปเดต memory+disk เบื้องหลัง (options ของจริง
  /// แทบไม่เปลี่ยน ผู้ใช้ไม่ต้องรอ endpoint หนักทุก sheet)
  Future<FormOptions> _loadOptions() async {
    // mock mode — options ปลอมให้ sheet ทั้งหมดเลือกได้ใน dev
    if (!ApiConfig.enabled) return _mockOptions;
    if (_api == null) return const FormOptions();
    final disk = await _local.readMetaOptions();
    if (disk != null) {
      try {
        final cached = FormOptions.fromJson(
          jsonDecode(disk) as Map<String, dynamic>,
        );
        unawaited(_refreshOptions());
        return cached;
      } catch (_) {
        // json cache เสีย — ทิ้งแล้วรอ remote ตามปกติ
      }
    }
    return _fetchOptionsRemote();
  }

  /// ยิง remote แล้วแทนที่ memory cache — เรียกเบื้องหลังตอน stale
  /// hit; พลาดเงียบได้ (ของเก่ายังใช้ต่อได้)
  Future<void> _refreshOptions() async {
    try {
      _optionsCache = Future.value(await _fetchOptionsRemote());
    } catch (_) {}
  }

  Future<FormOptions> _fetchOptionsRemote() async {
    if (ApiConfig.enabled && _api != null) {
      try {
        final res = await _api.get(ApiEndpoints.metaOptions);
        if (res.statusCode == 200) {
          unawaited(_local.writeMetaOptions(res.body));
          return FormOptions.fromJson(
            jsonDecode(res.body) as Map<String, dynamic>,
          );
        }
        throw Exception('GET /meta/options → ${res.statusCode}');
      } catch (e) {
        debugPrint('fetchOptions failed: $e');
        rethrow;
      }
    }
    return const FormOptions();
  }

  /// คำขอแปลงทั้งหมดที่ผู้ใช้มองเห็น — `GET /plot-requests`
  /// (หน้าสถานะแปลง); ออฟไลน์คืน list ว่าง ไม่โยน
  /// ตาม nextCursor จนหมด (backend ตัดหน้าละ ≤500)
  Future<List<PlotRequestEntry>> fetchPlotRequests() async {
    // mock mode — คำขอปลอมใน memory (อนุมัติ/ปฏิเสธบนเครื่องได้)
    if (!ApiConfig.enabled) return List.of(_mockPlotRequests);
    if (_api == null) return const [];
    final out = <PlotRequestEntry>[];
    String? cursor;
    // เพดานรอบกันหน้าเพี้ยนวนไม่จบ — คำขอจริงไม่น่าเกินหลักพัน
    for (var round = 0; round < 20; round++) {
      final res = await _api.get(
        cursor == null
            ? ApiEndpoints.plotRequests
            : '${ApiEndpoints.plotRequests}?cursor=${Uri.encodeQueryComponent(cursor)}',
      );
      if (res.statusCode != 200) {
        throw Exception('โหลดรายการคำขอไม่สำเร็จ: ${_errorDetail(res)}');
      }
      final body = jsonDecode(res.body);
      final items = body is List
          ? body
          : body is Map
          ? body['items'] is List
                ? body['items'] as List
                : const []
          : const [];
      // item เสียตัวเดียวข้ามไป — ไม่ล้มทั้งหน้าคำขอ
      for (final j in items) {
        if (j is Map) {
          try {
            out.add(PlotRequestEntry.fromJson(Map<String, dynamic>.from(j)));
          } catch (_) {}
        }
      }
      final next = body is Map ? body['nextCursor']?.toString() : null;
      if (next == null || next.isEmpty) break;
      cursor = next;
    }
    return out;
  }
}

/// หน้ารายการแปลง (list) — nextCursor สำหรับ "โหลดเพิ่ม"
/// null = หมดแล้ว; total = จำนวนรวมทั้งหมดตามฟิลเตอร์
typedef PlotPage = ({List<PlotListItem> items, String? nextCursor, int total});

/// แปลงที่ขอบใหม่ทับซ้อน — `name` มีเฉพาะแปลงของชาวไร่คนเดียวกัน
/// (backend ซ่อนชื่อแปลงคนอื่น); sqm/percent = พื้นที่ส่วนทับ
typedef OverlapHit = ({String? name, double sqm, double percent});

/// Decode /plots/map payload ใน background isolate — compute() ส่ง
/// เฉพาะ String ข้ามได้ แล้วคืน Parcel[] กลับมา
ParcelPage _parseParcelList(String body) {
  final j = jsonDecode(body) as Map<String, dynamic>;
  final items = j['items'] is List ? j['items'] as List : const [];
  // item เสียตัวเดียวไม่ให้ล้มทั้งหมื่นแปลง — ข้ามแล้วไปต่อ
  final parsed = <Parcel>[];
  for (final x in items) {
    try {
      parsed.add(Parcel.fromJson(x as Map<String, dynamic>));
    } catch (_) {}
  }
  final rawTotal = j['total'];
  return (
    items: parsed,
    truncated: j['truncated'] == true,
    total: rawTotal is num ? rawTotal.toInt() : null,
  );
}

/// โยนเมื่อ PATCH ถูกเก็บเข้าคิวเพราะออฟไลน์ — caller แสดง
/// "บันทึกไว้ในเครื่อง" แทน error; ระบบส่งต่อเองเมื่อเน็ตกลับ
class PendingEditQueued implements Exception {
  const PendingEditQueued();
}

/// โยนเมื่อนำส่งกิจกรรมไม่ได้เพราะออฟไลน์/timeout — กิจกรรมถูก
/// mark 'queued' ไว้ส่งอัตโนมัติเมื่อเน็ตกลับ caller แสดง
/// "บันทึกไว้ส่งเมื่อออนไลน์" แทน error
class ActivityQueued implements Exception {
  const ActivityQueued();

  @override
  String toString() => 'ออฟไลน์อยู่ — บันทึกไว้ส่งอัตโนมัติเมื่อออนไลน์';
}

final _mockParcels = <Parcel>[
  Parcel(
    id: 'p1',
    name: 'แปลงอ้อย A (ตัวอย่าง)',
    points: [
      LatLng(14.9960, 103.1100),
      LatLng(14.9980, 103.1100),
      LatLng(14.9980, 103.1125),
      LatLng(14.9960, 103.1125),
    ],
  ),
  Parcel(
    id: 'p2',
    name: 'แปลงอ้อย B (ตัวอย่าง)',
    points: [
      LatLng(14.9930, 103.1130),
      LatLng(14.9945, 103.1128),
      LatLng(14.9950, 103.1150),
      LatLng(14.9932, 103.1152),
    ],
  ),
];

// ================================================================
// Mock data สำหรับ dev — ใช้เมื่อ ApiConfig.enabled = false เท่านั้น
// (แยกจาก "ออฟไลน์จริง" ที่ _api == null แต่ backend เปิดอยู่)
// ================================================================

/// ชาวไร่ปลอม — picker "ชาวไร่คนใหม่" ในคำขอ2 ใช้ได้ใน dev
final _mockFarmers = <FarmerRef>[
  const FarmerRef(id: 'f1', name: 'นายสมชาย ใจดี'),
  const FarmerRef(id: 'f2', name: 'นางสาวมาลี รักไร่'),
];

/// นักส่งเสริมปลอม — dropdown officer ในฟอร์มบันทึก
final _mockOfficers = <String>['นายวิชัย ส่งเสริม', 'นางสาวปราณี พัฒนา'];

/// options ปลอม — sheet ทั้งหมด (คำขอ/จุดเสี่ยง/ยืนยัน/ตัด/โครงการ)
/// เลือกได้ใน dev โดยไม่ต่อ backend
const _mockOptions = FormOptions(
  zones: ['เขต 1', 'เขต 2'],
  productionYears: ['2568/69', '2569/70', '2570/71'],
  caneGroups: ['กลุ่มบำรุง A', 'กลุ่มตัด B'],
  caneTypes: ['อ้อยตอ', 'อ้อยตอน'],
  caneVarieties: ['ลพ80-2', 'ขอนแก่น 3'],
  ownerships: ['กรรมสิทธิ์', 'เช่า'],
  terrains: ['ที่ราบ', 'ที่ลาด'],
  lossOptions: ['น้ำท่วม', 'ไฟไหม้'],
  plotStatuses: ['แปลงปกติ', 'แปลงเสียหาย'],
  plotRequestTypes: ['เปลี่ยนชาวไร่', 'เปลี่ยนรหัสแปลง'],
  parcelStatuses: ['รออนุมัติ', 'อนุมัติแล้ว', 'ปฏิเสธ'],
  riskLevels: ['ภัยพิบัติ', 'โรคแมลง'],
  confirmStatuses: ['ยืนยันแล้ว', 'แก้ไขแปลง'],
  projectCriteria: [
    (name: 'ขนาดแปลง', required: true, options: ['ไม่เกิน 10 ไร่']),
    (name: 'ประเภทอ้อย', required: false, options: ['อ้อยตอ', 'อ้อยตอน']),
  ],
  cutStatuses: [
    (code: 'ready', name: 'พร้อมตัด'),
    (code: 'wait', name: 'ยังไม่พร้อม'),
  ],
);

/// คำขอปลอม — หน้าอนุมัติเห็นและตัดสินได้บนเครื่อง (mutable:
/// updateRequestStatus เขียนสถานะกลับเข้า list นี้ตรงๆ)
final _mockPlotRequests = <PlotRequestEntry>[
  PlotRequestEntry(
    id: 'req-1',
    plotId: 'p1',
    plotName: 'แปลงอ้อย A (ตัวอย่าง)',
    productionYear: '2569/70',
    requester: 'นายสมชาย ใจดี',
    farmerName: 'นายสมชาย ใจดี',
    areaSqm: 4800,
    kind: 'status',
    payload: const {'value': 'แปลงเสียหาย', 'reason': 'น้ำท่วมหนัก'},
    status: 'รออนุมัติ',
    createdAt: DateTime(2026, 1, 20, 9, 30),
    points: [
      LatLng(14.9960, 103.1100),
      LatLng(14.9980, 103.1100),
      LatLng(14.9980, 103.1125),
      LatLng(14.9960, 103.1125),
    ],
  ),
  PlotRequestEntry(
    id: 'req-2',
    plotId: 'p2',
    plotName: 'แปลงอ้อย B (ตัวอย่าง)',
    productionYear: '2569/70',
    requester: 'นางสาวมาลี รักไร่',
    farmerName: 'นางสาวมาลี รักไร่',
    areaSqm: 3200,
    kind: 'edit',
    payload: const {
      'value': 'แก้ไขข้อมูลแปลง',
      'newFarmer': 'นายสมชาย ใจดี',
      'newZone': 'เขต 2',
    },
    status: 'รออนุมัติ',
    createdAt: DateTime(2026, 1, 21, 14, 15),
    points: [
      LatLng(14.9930, 103.1130),
      LatLng(14.9945, 103.1128),
      LatLng(14.9950, 103.1150),
      LatLng(14.9932, 103.1152),
    ],
  ),
  PlotRequestEntry(
    id: 'req-3',
    plotId: 'p1',
    plotName: 'แปลงอ้อย A (ตัวอย่าง)',
    productionYear: '2569/70',
    requester: 'นายสมชาย ใจดี',
    kind: 'group',
    payload: const {'harvestGroup': 'กลุ่มตัด B'},
    status: 'รออนุมัติ',
    createdAt: DateTime(2026, 1, 22, 8, 45),
    points: const [],
  ),
];

/// แจ้งเตือนปลอม — mutable: markNotificationsRead เคลียร์ read
/// flag ให้ badge หายเหมือนของจริง
final _mockNotifications = <Map<String, dynamic>>[
  {
    'id': 'n1',
    'title': 'คำขอแปลงรออนุมัติ',
    'body': 'มีคำขอเปลี่ยนสถานะ "แปลงอ้อย A (ตัวอย่าง)" รอตัดสิน',
    'createdAt': DateTime(2026, 1, 22, 9, 0).toIso8601String(),
    'read': false,
  },
  {
    'id': 'n2',
    'title': 'คำขอจัดกลุ่มใหม่',
    'body': '"แปลงอ้อย A (ตัวอย่าง)" ขอเข้ากลุ่มตัด B',
    'createdAt': DateTime(2026, 1, 21, 16, 30).toIso8601String(),
    'read': false,
  },
];
