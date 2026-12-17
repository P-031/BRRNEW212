import 'dart:convert';

/// แปลงที่ถูกลบ (soft delete) จาก GET /plots/deleted — เจ้าหน้าที่เท่านั้น
class DeletedPlot {
  const DeletedPlot({
    required this.id,
    required this.name,
    required this.season,
    required this.areaSqm,
    required this.published,
    required this.farmerName,
    required this.farmerUsername,
    required this.deletedAt,
    required this.version,
  });

  final String id;
  final String name;
  final String season;
  final double areaSqm;
  final bool published;
  final String farmerName;
  final String farmerUsername;
  final DateTime? deletedAt;
  final int? version;

  /// ตร.ม. → ไร่ (1 ไร่ = 1,600 ตร.ม.)
  double get areaRai => areaSqm / 1600;

  factory DeletedPlot.fromJson(Map<String, dynamic> j) {
    final farmer = j['farmer'] is Map
        ? Map<String, dynamic>.from(j['farmer'] as Map)
        : const <String, dynamic>{};
    final area = j['areaSqm'];
    final version = j['version'];
    return DeletedPlot(
      id: '${j['id'] ?? ''}',
      name: '${j['name'] ?? ''}',
      season: '${j['season'] ?? ''}',
      areaSqm: area is num ? area.toDouble() : double.tryParse('$area') ?? 0,
      published: j['published'] != false,
      farmerName: '${farmer['displayName'] ?? ''}',
      farmerUsername: '${farmer['username'] ?? ''}',
      deletedAt: DateTime.tryParse('${j['deletedAt'] ?? ''}')?.toLocal(),
      version: version is int ? version : int.tryParse('$version'),
    );
  }
}

/// body ของ GET /plots/deleted → {items: [...]} (ทนกรณีส่ง list ตรง ๆ)
List<DeletedPlot> parseDeletedPlots(Object? body) {
  final items = body is Map && body['items'] is List
      ? body['items'] as List
      : body is List
      ? body
      : const [];
  return [
    for (final item in items)
      if (item is Map)
        DeletedPlot.fromJson(Map<String, dynamic>.from(item)),
  ]..removeWhere((p) => p.id.isEmpty);
}

/// กู้คืนแปลงไม่สำเร็จ — [message] เป็นข้อความไทยพร้อมแสดงผู้ใช้
class PlotRestoreException implements Exception {
  const PlotRestoreException(
    this.statusCode,
    this.message, {
    this.overlap = false,
  });

  final int statusCode;
  final String message;

  /// true = ติด 409 มีแปลงอื่นวาดทับพื้นที่เดิมอยู่
  final bool overlap;

  @override
  String toString() => message;
}

/// แปลงคำตอบ error ของ POST /plots/:plotId/restore เป็นข้อความที่ผู้ใช้เข้าใจ
PlotRestoreException restoreErrorFrom(int statusCode, String body) {
  Map<String, dynamic>? j;
  try {
    final decoded = jsonDecode(body);
    if (decoded is Map) j = Map<String, dynamic>.from(decoded);
  } catch (_) {}
  final serverText = '${j?['error'] ?? ''}'.trim();
  switch (statusCode) {
    case 409:
      final conflicts = j?['conflicts'];
      final names = <String>[
        if (conflicts is List)
          for (final c in conflicts)
            if (c is Map)
              c['name'] != null && '${c['name']}'.trim().isNotEmpty
                  ? '${c['name']} (ทับ ${c['overlapPercent'] ?? '-'}%)'
                  : 'แปลงของชาวไร่รายอื่น (ทับ ${c['overlapPercent'] ?? '-'}%)',
      ];
      final detail = names.isEmpty ? '' : '\nแปลงที่ทับ: ${names.join(', ')}';
      return PlotRestoreException(
        409,
        'กู้คืนไม่ได้ เพราะมีแปลงอื่นวาดทับพื้นที่เดิมอยู่ '
        'ให้แก้หรือลบแปลงที่ทับก่อน แล้วค่อยกู้คืนอีกครั้ง$detail',
        overlap: true,
      );
    case 403:
      return const PlotRestoreException(
        403,
        'เฉพาะเจ้าหน้าที่ที่ดูแลชาวไร่เจ้าของแปลงเท่านั้นที่กู้คืนได้',
      );
    case 404:
      return const PlotRestoreException(
        404,
        'ไม่พบแปลงนี้ (อาจถูกกู้คืนไปแล้ว หรือไม่ได้อยู่ในความดูแลของคุณ)',
      );
    default:
      return PlotRestoreException(
        statusCode,
        serverText.isEmpty
            ? 'กู้คืนแปลงไม่สำเร็จ (HTTP $statusCode)'
            : 'กู้คืนแปลงไม่สำเร็จ: $serverText',
      );
  }
}

/// แก้ไขแปลงที่ถูกลบไปแล้ว — backend ตอบ 410 (code DELETED)
class PlotGoneException implements Exception {
  const PlotGoneException();

  static const message =
      'แปลงนี้ถูกลบไปแล้ว จึงแก้ไขไม่ได้ (เอาออกจากแผนที่ในเครื่องให้แล้ว) '
      'ถ้าลบผิด ให้เจ้าหน้าที่กู้คืนแปลงจากเมนู "แปลงที่ถูกลบ"';

  @override
  String toString() => message;
}
