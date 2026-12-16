import 'package:latlong2/latlong.dart';
import 'package:maps_toolkit/maps_toolkit.dart' as mt;

import 'package:brr/features/map/models/geo_outline.dart';
import 'package:brr/features/map/models/parcel_meta.dart';

/// A land parcel fetched from the backend — boundary coordinates plus
/// a display name. Area is computed locally with the shoelace formula.
class Parcel {
  // ไม่ const — มี mutable lazy cache (`_searchable`) สำหรับ
  // ข้อความค้นหาแผนที่ (คำนวณครั้งเดียวแทนต่อ string ทุก keystroke)
  Parcel({
    required this.id,
    required this.name,
    required this.points,
    this.variety,
    this.owner,
    this.status,
    this.productionYear,
    this.centerOverride,
    this.isDraft = false,
    this.pendingApproval = false,
    this.meta,
    this.savedAt,
  });

  final String id;
  final String name;
  final String? variety;
  final String? owner;
  final String? productionYear;

  /// ข้อมูลประกอบแปลงจาก backend (`meta` object ใน payload) —
  /// productionYear/officerName/caneType/village/… ใช้โชว์ตอนแตะแปลง;
  /// typed accessor — view อ่าน `meta.caneType` แทน index ดิบ
  final ParcelMeta? meta;

  /// Approval status — backend supplies it later; until then items
  /// land in the 'รออนุมัติ' tab.
  final String? status;
  final List<LatLng> points;

  /// Device-only draft saved with "บันทึกร่าง" — never posted to the
  /// backend; persisted in SharedPreferences so it survives restarts.
  final bool isDraft;

  /// ชาวไร่ส่งแล้ว แปลงยังไม่ขึ้นแผนที่ จนกว่าเจ้าหน้าที่จะอนุมัติ
  final bool pendingApproval;

  /// เวลาที่บันทึกร่างลงเครื่อง — แสดงบนการ์ดหน้าฉบับร่าง; null สำหรับ
  /// ร่างเก่าที่เซฟก่อนมีฟิลด์นี้ (view fallback ถอดจาก id `local-ms`)
  final DateTime? savedAt;

  /// Backend-supplied centroid — preferred over averaging when set.
  final LatLng? centerOverride;

  /// Backend shape — `/plots/map` returns `outline`, while `POST /plots`
  /// and `/plots/:id` return `points`; both are `{latitude, longitude}`.
  factory Parcel.fromJson(Map<String, dynamic> json) {
    // พิกัดเสียข้ามไปแทนที่จะล้มทั้งแปลง — payload หลักหมื่นแปลง
    // อาจมี item เพี้ยนอยู่สักตัว (parser รับทั้ง list lat/lng + GeoJSON)
    final points = outlineLatLngs(json['outline'] ?? json['points']);
    // cast แบบดิบจะทำทั้งแปลงหลุดถ้า backend เปลี่ยนชนิด field
    // (เช่น meta ส่งเป็น List) — เช็ก is ก่อนเสมอ
    final farmer = json['farmer'] is Map
        ? json['farmer'] as Map<String, dynamic>
        : null;
    final center = json['center'] is Map
        ? json['center'] as Map<String, dynamic>
        : null;
    final meta = json['meta'] is Map
        ? json['meta'] as Map<String, dynamic>
        : null;
    return Parcel(
      id: '${json['id'] ?? ''}',
      name: '${json['name'] ?? ''}',
      variety: json['variety']?.toString(),
      owner: farmer?['displayName']?.toString(),
      status: json['status']?.toString(),
      // "" จาก backend นับเป็นไม่ระบุปี (null) — ให้ตรงกลุ่มกับ
      // หน้าเลือกดาวน์โหลดและ yearAllowlist ของแผนที่
      productionYear: () {
        final y =
            meta?['productionYear']?.toString() ??
            json['productionYear']?.toString();
        return (y == null || y.isEmpty) ? null : y;
      }(),
      points: points,
      isDraft: json['isDraft'] == true,
      pendingApproval: json['pendingApproval'] == true,
      meta: meta == null ? null : ParcelMeta(meta),
      savedAt: DateTime.tryParse('${json['savedAt'] ?? ''}'),
      centerOverride:
          center == null ||
              center['latitude'] is! num ||
              center['longitude'] is! num
          ? null
          : LatLng(
              (center['latitude'] as num).toDouble(),
              (center['longitude'] as num).toDouble(),
            ),
    );
  }

  /// Local persistence for drafts — SharedPreferences JSON.
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'variety': variety,
    'owner': owner,
    'status': status,
    'productionYear': productionYear,
    'isDraft': isDraft,
    'meta': ?meta?.raw,
    'savedAt': ?savedAt?.toIso8601String(),
    'points': [
      for (final p in points)
        {'latitude': p.latitude, 'longitude': p.longitude},
    ],
  };

  /// ชื่อแปลงล้วน — ตัดเลข `#NNN` ท้ายชื่อออก (seed ต่อรหัสไว้ท้ายชื่อ)
  String get landNo => name.replaceAll(RegExp(r'\s*#\d+\s*$'), '');

  /// รหัสแปลง = เลข `#NNN` ท้ายชื่อ (schema ไม่มีฟิลด์ code แยก)
  String? get plotCode => RegExp(r'#\s*(\d+)\s*$').firstMatch(name)?.group(1);

  /// ข้อความรวมสำหรับค้นหาแปลง — lazy cache ครั้งเดียวต่อแปลง
  /// (เดิม `MapViewModel._matchesSearch` ต่อ string ใหม่ทุกแปลง
  /// ทุก keystroke — หมื่นแปลง × พิมพ์ทีละตัว = jank บนเครื่องอ่อน)
  String? _searchable;
  String get searchable {
    var s = _searchable;
    if (s == null) {
      final farmer = meta?['farmer'];
      s =
          '$name ${owner ?? ''} ${meta?.farmerName ?? ''} '
          '${meta?.farmerId ?? ''} ${meta?.rootNo ?? ''} '
          '${farmer is Map ? '${farmer['username'] ?? ''} ${farmer['displayName'] ?? ''}' : ''}';
      _searchable = s;
    }
    return s;
  }

  LatLng get center {
    if (centerOverride != null) return centerOverride!;
    if (points.isEmpty) return const LatLng(0, 0);
    var lat = 0.0, lng = 0.0;
    for (final p in points) {
      lat += p.latitude;
      lng += p.longitude;
    }
    return LatLng(lat / points.length, lng / points.length);
  }

  /// Geodesic area in square meters — spherical-excess formula on the
  /// WGS84 mean radius, the same algorithm Google Maps uses
  /// (SphericalUtil.computeArea). Accurate to ~0.1% for land parcels.
  /// TODO: once the backend is connected, PostGIS `ST_Area(geography)`
  /// should be the authoritative value (full-ellipsoid precision).
  double get areaSquareMeters {
    if (points.length < 3) return 0;
    // computeArea คืน NaN ได้แม้ input finite (จุดซ้ำติด/ตรงข้ามโลก)
    // — NaN หลุดไปถึง formatThaiArea → .round() throw จอแดง
    final a = mt.SphericalUtil.computeArea([
      for (final p in points) mt.LatLng(p.latitude, p.longitude),
    ]).toDouble();
    return a.isFinite ? a : 0;
  }

  /// Thai land unit: 1 rai = 1600 m².
  double get areaRai => areaSquareMeters / 1600;

  /// Formats square meters as Thai land units —
  /// "x ไร่ y งาน z ตร.วา" (1 ไร่ = 4 งาน, 1 งาน = 100 ตร.วา).
  static String formatThaiArea(double sqm) {
    // ปัดตร.วารวมก่อนแล้วค่อยแยกหน่วย — กันเคสขอบช่วง เช่น 99.6 ตร.วา
    // เดิมแสดง "0 งาน 100 ตร.วา" (ไม่ carry ขึ้นงาน)
    if (!sqm.isFinite || sqm < 0) sqm = 0;
    final sqWa = (sqm / 4).round(); // 1 ตร.วา = 4 ตร.ม.
    final rai = sqWa ~/ 400;
    final ngan = (sqWa % 400) ~/ 100;
    final wa = sqWa % 100;
    return '$rai ไร่ $ngan งาน $wa ตร.วา';
  }

  String get areaThai => formatThaiArea(areaSquareMeters);

  /// Bbox overlap กับกรอบ (west, south, east, north) — ใช้คัดแปลง
  /// นอกจอออกก่อนโยนเข้า GoogleMap; ประมาณจาก bbox ของ polygon เอง
  /// ราคาถูกมาก (~points ละ 4 op) แม้มี false positive เล็กน้อย
  bool intersectsBox(double west, double south, double east, double north) {
    if (points.isEmpty) return false;
    // bbox คำนวณครั้งเดียวต่อ instance — points ไม่ mutate หลัง
    // สร้าง; เดิมวนทุกจุดทุก pan → หมื่นแปลง × จุดต่อ camera idle
    final bb = _bboxCache[this] ??= _computeBBox();
    return bb.w <= east && bb.e >= west && bb.s <= north && bb.n >= south;
  }

  ({double w, double s, double e, double n}) _computeBBox() {
    var w = double.infinity, s = double.infinity;
    var e = -double.infinity, n = -double.infinity;
    for (final p in points) {
      if (p.longitude < w) w = p.longitude;
      if (p.longitude > e) e = p.longitude;
      if (p.latitude < s) s = p.latitude;
      if (p.latitude > n) n = p.latitude;
    }
    return (w: w, s: s, e: e, n: n);
  }

  /// จุดอยู่ใน polygon ไหม — ray casting มาตรฐาน; ใช้ค้นหาแปลง
  /// จากพิกัดที่พิมพ์/วางในช่องค้นหา
  bool containsPoint(LatLng p) {
    if (points.length < 3) return false;
    var inside = false;
    var j = points.length - 1;
    for (var i = 0; i < points.length; j = i++) {
      final a = points[i], b = points[j];
      if ((a.latitude > p.latitude) != (b.latitude > p.latitude) &&
          p.longitude <
              (b.longitude - a.longitude) *
                      (p.latitude - a.latitude) /
                      (b.latitude - a.latitude) +
                  a.longitude) {
        inside = !inside;
      }
    }
    return inside;
  }
}

/// bbox ต่อ Parcel instance — อยู่นอก class เพราะ constructor เป็น
/// const ใส่ mutable field ไม่ได้; Expando ผูกกับ identity และไม่
/// กัน GC (แปลงโดนทิ้ง bbox หายตาม ไม่รั่ว)
final _bboxCache = Expando<({double w, double s, double e, double n})>();

/// A farmer account an officer can pick as the plot owner —
/// `{id, displayName}` pair from `/accounts/farmers`.
class FarmerRef {
  const FarmerRef({required this.id, required this.name});

  final String id;
  final String name;
}

/// `{code, name}` pair for pickers whose value isn't the display text
/// (e.g. prevPlots carries the plot id in [code]).
typedef OptionItem = ({String code, String name});

/// `{name, required}` — เกณฑ์โครงการส่งเสริมแปลงแต่ละข้อ;
/// required = เกณฑ์บังคับที่ต้องครบถึงผ่าน Brr Model
/// เกณฑ์โครงการ — `options` = ตัวเลือกย่อยที่ backend ส่งมากับเกณฑ์
/// (เช่น ชนิดปุ๋ยอินทรีย์) ว่างถ้าเกณฑ์นั้นไม่มีให้เลือกเพิ่ม
typedef CriteriaItem = ({String name, bool required, List<String> options});

/// หน้าของรายการแปลงจาก backend — items + flag ว่าข้อมูล
/// ถูกตัด (limit) ไหม
typedef ParcelPage = ({List<Parcel> items, bool truncated, int? total});

/// Option lists for the measurement save form — fetched from the
/// backend (`GET /meta/options`), never hardcoded in the app.
class FormOptions {
  const FormOptions({
    this.zones = const [],
    this.provinces = const [],
    this.productionYears = const [],
    this.locations = const {},
    this.projects = const [],
    this.caneGroups = const [],
    this.caneTypes = const [],
    this.caneVarieties = const [],
    this.ownerships = const [],
    this.terrains = const [],
    this.lossOptions = const [],
    this.plotStatuses = const [],
    this.plotRequestTypes = const [],
    this.statusReasons = const {},
    this.canePlantModes = const [],
    this.caneTypesByMode = const {},
    this.parcelStatuses = const [],
    this.riskLevels = const [],
    this.prevPlots = const [],
    this.fertilizerFormulas = const [],
    this.organicFertilizerTypes = const [],
    this.diseaseTypes = const [],
    this.pestTypes = const [],
    this.confirmStatuses = const [],
    this.projectCriteria = const [],
    this.cutStatuses = const [],
  });

  factory FormOptions.fromJson(Map<String, dynamic> j) {
    // field ผิดชนิด (backend ส่ง Map/String แทน List) → ข้าม field นั้น
    // ไม่ล้มทั้ง options — cast ดิบเคยทำฟอร์มพังทั้งหน้า
    List<String> names(String k) {
      final raw = j[k];
      return [
        if (raw is List)
          for (final v in raw) '$v',
      ];
    }

    Map<String, List<String>> mapList(String k) {
      final raw = j[k];
      return {
        if (raw is Map)
          for (final e in raw.entries)
            '${e.key}': [
              if (e.value is List)
                for (final v in e.value as List) '$v',
            ],
      };
    }

    return FormOptions(
      zones: names('zones'),
      provinces: names('provinces'),
      productionYears: names('productionYears'),
      locations: _parseLocations(j['locations']),
      projects: names('projects'),
      caneGroups: names('caneGroups'),
      caneTypes: names('caneTypes'),
      caneVarieties: names('caneVarieties'),
      ownerships: names('ownerships'),
      terrains: names('terrains'),
      lossOptions: names('lossOptions'),
      plotStatuses: names('plotStatuses'),
      plotRequestTypes: names('plotRequestTypes'),
      canePlantModes: names('canePlantModes'),
      statusReasons: mapList('statusReasons'),
      caneTypesByMode: mapList('caneTypesByMode'),
      parcelStatuses: names('parcelStatuses'),
      riskLevels: names('riskLevels'),
      prevPlots: [
        if (j['prevPlots'] is List)
          for (final v in j['prevPlots'] as List)
            if (v is Map) (code: '${v['code']}', name: '${v['name']}'),
      ],
      fertilizerFormulas: names('fertilizerFormulas'),
      organicFertilizerTypes: names('organicFertilizerTypes'),
      diseaseTypes: names('diseaseTypes'),
      pestTypes: names('pestTypes'),
      confirmStatuses: names('confirmStatuses'),
      // รองรับทั้ง object {name, required} และ string ล้วน;
      // ตัด entry ที่ชื่อว่างออก กันแถวเปล่าใน UI
      projectCriteria: [
        if (j['projectCriteria'] is List)
          for (final v in j['projectCriteria'] as List)
            if (v is Map
                ? '${v['name'] ?? v['label'] ?? ''}'.isNotEmpty
                : '$v'.isNotEmpty)
              v is Map
                  ? (
                      name: '${v['name'] ?? v['label'] ?? ''}',
                      required: v['required'] == true,
                      // ตัวเลือกย่อยของเกณฑ์ — backend อาจส่ง
                      // ["a","b"] หรือ [{name}] เผื่อรูปแบบเปลี่ยน
                      options: [
                        if (v['options'] is List)
                          for (final o in v['options'] as List)
                            o is Map
                                ? '${o['name'] ?? o['label'] ?? ''}'
                                : '$o',
                      ],
                    )
                  : (name: '$v', required: false, options: const []),
      ],
      // รองรับทั้ง object {code, name} และ string ล้วน (code = name)
      cutStatuses: [
        if (j['cutStatuses'] is List)
          for (final v in j['cutStatuses'] as List)
            if (v is Map
                ? '${v['name'] ?? v['label'] ?? v['code'] ?? ''}'.isNotEmpty
                : '$v'.isNotEmpty)
              v is Map
                  ? (
                      code: '${v['code'] ?? v['name'] ?? ''}',
                      name: '${v['name'] ?? v['label'] ?? v['code'] ?? ''}',
                    )
                  : (code: '$v', name: '$v'),
      ],
    );
  }

  /// จังหวัด → อำเภอ → ตำบล → [หมู่บ้าน] for cascading pickers.
  static Map<String, Map<String, Map<String, List<String>>>> _parseLocations(
    dynamic j,
  ) {
    if (j is! Map) return const {};
    List<String> strs(dynamic v) => [
      if (v is List)
        for (final e in v) '$e',
    ];
    Map<String, List<String>> tambons(dynamic v) => {
      if (v is Map)
        for (final e in v.entries) '${e.key}': strs(e.value),
    };
    Map<String, Map<String, List<String>>> districts(dynamic v) => {
      if (v is Map)
        for (final e in v.entries) '${e.key}': tambons(e.value),
    };
    return {for (final e in j.entries) '${e.key}': districts(e.value)};
  }

  /// อำเภอในจังหวัดที่เลือก — empty until a province is picked.
  List<String> districtsOf(String? province) =>
      locations[province]?.keys.toList() ?? const [];

  /// ตำบลในอำเภอที่เลือก.
  List<String> subdistrictsOf(String? province, String? district) =>
      locations[province]?[district]?.keys.toList() ?? const [];

  /// หมู่บ้านในตำบลที่เลือก.
  List<String> villagesOf(
    String? province,
    String? district,
    String? subdistrict,
  ) => locations[province]?[district]?[subdistrict] ?? const [];

  final List<String> zones;
  final List<String> provinces;
  final List<String> productionYears;
  final Map<String, Map<String, Map<String, List<String>>>> locations;
  final List<String> projects;
  final List<String> caneGroups;
  final List<String> caneTypes;
  final List<String> caneVarieties;
  final List<String> ownerships;
  final List<String> terrains;
  final List<String> lossOptions;

  /// สถานะแปลง/ประเภทคำขอแก้ไข — dropdown หน้า "ยื่นคำขออัปเดต
  /// สถานะแปลง1/2" (มาจาก /meta/options เหมือนตัวเลือกอื่น)
  final List<String> plotStatuses;
  final List<String> plotRequestTypes;

  /// เหตุผลประกอบสถานะแปลงต่อสถานะ — dropdown ที่สองหน้าคำขอ1
  /// โผล่เฉพาะสถานะที่ backend กำหนดเหตุผลไว้ (เช่น LY)
  final Map<String, List<String>> statusReasons;

  /// ตัวเลือก "ประเภทอ้อยหลักใหม่" (ไว้ตอ/ปลูกใหม่) — คำขอ2
  /// แก้ไขประเภทอ้อย
  final List<String> canePlantModes;

  /// ประเภทอ้อยละเอียดแยกตามโหมด — key = ค่าใน [canePlantModes]
  /// (ไว้ตอ → อ้อยตอ1..; ปลูกใหม่ → อ้อยปลูก)
  final Map<String, List<String>> caneTypesByMode;
  final List<String> parcelStatuses;
  final List<String> riskLevels;
  final List<OptionItem> prevPlots;

  /// สูตร/ชื่อปุ๋ยให้เลือกในรอบการใส่ปุ๋ย — มาจาก /meta/options
  /// (key `fertilizerFormulas`; backend ยังไม่ส่ง → ว่าง)
  final List<String> fertilizerFormulas;

  /// ชนิดปุ๋ยอินทรีย์ให้เลือกในการ์ด "ใส่ปุ๋ยอินทรีย์" —
  /// key `organicFertilizerTypes` ใน /meta/options
  final List<String> organicFertilizerTypes;

  /// ชนิดโรคอ้อยให้เลือกในการ์ด "โรค" — key `diseaseTypes`
  final List<String> diseaseTypes;

  /// ชนิดแมลงศัตรูอ้อยให้เลือกในการ์ด "แมลง" — key `pestTypes`
  final List<String> pestTypes;

  /// สถานะแปลงให้เลือกในหน้า "ยืนยันแปลงข้ามปี" —
  /// key `confirmStatuses` ใน /meta/options
  final List<String> confirmStatuses;

  /// เกณฑ์โครงการส่งเสริมแปลง (sheet โครงการ) —
  /// key `projectCriteria` ใน /meta/options: [{name, required}]
  final List<CriteriaItem> projectCriteria;

  /// สถานะแปลงตัด (sheet อัปเดตแปลงตัด) —
  /// key `cutStatuses` ใน /meta/options: [{code, name}]
  final List<OptionItem> cutStatuses;
}
