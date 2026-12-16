/// parse/cast ค่าจาก backend/local store แบบปลอดภัย — cast ดิบ
/// (`as num?`, `as Map`) เคย throw ตอน field ผิดชนิดแล้วลากทั้ง
/// หน้า/รายการพัง ใช้ helper พวกนี้กับข้อมูลที่ไม่ได้ควบคุมเสมอ
double? toDoubleOrNull(Object? v) {
  final d = v is num ? v.toDouble() : double.tryParse('$v');
  // NaN/Infinity ไม่ใช่ค่าที่ใช้ได้ — tryParse("NaN") ผ่านด้วย
  return (d != null && d.isFinite) ? d : null;
}

int? toIntOrNull(Object? v) {
  if (v is num) {
    // NaN.toInt() throw "Infinity or NaN toInt" — ตัดเหมือนแปลงไม่ได้
    return v is int ? v : (v.isFinite ? v.toInt() : null);
  }
  return int.tryParse('$v');
}

/// Map cast แบบปลอดภัย — ผิดชนิดคืน null แทน TypeError
Map<String, dynamic>? asStringMap(Object? v) =>
    v is Map<String, dynamic> ? v : null;
