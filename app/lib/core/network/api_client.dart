import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'package:brr/core/config/app_env.dart';

/// GET สำหรับ API แผนที่แปลงของเครื่องพี่เลี้ยง — timeout และข้อความผิดพลาด
class AreasHttpClient {
  AreasHttpClient({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const _timeout = Duration(seconds: 30);

  Future<dynamic> getJson(String path, [Map<String, String>? query]) async {
    final bytes = await getBytes(path, query);
    try {
      return jsonDecode(utf8.decode(bytes));
    } catch (_) {
      throw const AreasApiException('อ่านข้อมูลจากเซิร์ฟเวอร์ไม่ได้');
    }
  }

  /// เนื้อหาดิบ — ให้ผู้เรียกส่งไป parse ใน isolate เองได้ (หน้าแปลงก้อนใหญ่)
  Future<Uint8List> getBytes(String path, [Map<String, String>? query]) async {
    final base = AppEnv.areasBaseUrl;
    if (base.isEmpty) {
      throw const AreasApiException('ยังไม่ได้ตั้งที่อยู่ API');
    }
    final uri = Uri.parse(
      '$base$path',
    ).replace(queryParameters: query == null || query.isEmpty ? null : query);
    final http.Response res;
    try {
      res = await _client.get(uri).timeout(_timeout);
    } on TimeoutException {
      throw const AreasApiException(
        'เซิร์ฟเวอร์ตอบช้าเกินไป — ลองใหม่อีกครั้ง',
      );
    } catch (_) {
      throw const AreasApiException(
        'เชื่อมต่อเซิร์ฟเวอร์ไม่ได้ — ตรวจสอบเครือข่าย',
      );
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw AreasApiException('โหลดข้อมูลไม่สำเร็จ (${res.statusCode})');
    }
    return res.bodyBytes;
  }
}

class AreasApiException implements Exception {
  const AreasApiException(this.message);

  final String message;

  @override
  String toString() => message;
}
