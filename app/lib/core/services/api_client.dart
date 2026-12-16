import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
// ignore: depend_on_referenced_packages
import 'package:http_parser/http_parser.dart' show MediaType;

import 'package:brr/core/config/api_config.dart';

/// ข้อผิดพลาดชั้น transport (เน็ตหลุด/timeout/DNS) — แยกชนิดจาก
/// error ที่ server ตอบกลับมา เพื่อให้ caller เลือก fallback ได้
/// เช่น createParcel เซฟเป็นร่างแทนที่จะทำฟอร์มหาย
class TransportException implements Exception {
  const TransportException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// HTTP client for the app's backend. Injects `Authorization: Bearer`
/// and retries once with a fresh token on 401.
///
/// [getAccessToken] is supplied by AuthViewModel — it returns the
/// current access token, refreshing first if needed.
class ApiClient {
  ApiClient({required this._getAccessToken});

  final Future<String?> Function() _getAccessToken;
  // non-final — close() สร้างตัวใหม่แทนเพื่อตัด keep-alive ค้าง
  // โดยไม่ทำ instance นี้ใช้ไม่ได้อีก
  http.Client _client = http.Client();
  http.Client? _streamClientField;

  /// Client เฉพาะ streaming — ปิด autoUncompress เพื่อนับ bytes
  /// บนสายจริง (ตรง Content-Length ของ payload ที่บีบ) แล้วค่อย
  /// gunzip เองหลังรับครบ. autoUncompress=true จะทำ % เพี้ยน
  /// เพราะ received (ขนาดแตกแล้ว) > total (ขนาดบีบ)
  // web ไม่มี dart:io HttpClient — browser แกะ gzip ให้เองอยู่แล้ว
  // (Accept-Encoding เป็น forbidden header set เองไม่ได้) เลย
  // progress วัดจากขนาดที่แตกแล้วแทนขนาดบนสาย
  http.Client get _streamClient => _streamClientField ??= kIsWeb
      ? http.Client()
      : IOClient(HttpClient()..autoUncompress = false);

  /// ปิด connection ที่ค้าง (keep-alive socket) — เรียกตอน sign out;
  /// request ถัดไปใช้ client ใหม่ที่สร้าง lazy เอง ไม่ต้อง new
  /// ApiClient ทำให้ service ที่ถือ instance เดิมใช้ต่อได้
  void close() {
    _client.close();
    _client = http.Client();
    _streamClientField?.close();
    _streamClientField = null;
  }

  /// request ทั่วไปต้องไม่แขวนบนเครือข่ายที่ dead-but-open —
  /// 30 วิพอสำหรับ endpoint ขนาดเล็กทั้งหมดในแอป
  static const _timeout = Duration(seconds: 30);

  /// streamed download (หลักหมื่นแปลง) — รอ header 30 วิ แล้วนับ
  /// เฉพาะช่วงที่ไม่มี chunk ไหลมาเกิน 2 นาทีค่อยตัด (สายอืดจริง
  /// แต่ยังไหลอยู่ไม่ถูกฆ่ากลางทาง)
  static const _streamIdleTimeout = Duration(minutes: 2);

  Uri _uri(String path) => Uri.parse('${ApiConfig.baseUrl}$path');

  /// ข้อผิดพลาดชั้น transport → ข้อความไทยสั้น ผู้ใช้ไม่ต้องเห็น
  /// "SocketException: Connection refused (OS Error: 111)"
  Never _transportError(Object e) {
    if (e is TimeoutException) {
      throw const TransportException(
        'เซิร์ฟเวอร์ตอบช้าเกินไป — ลองใหม่อีกครั้ง',
      );
    }
    throw const TransportException(
      'เชื่อมต่อเซิร์ฟเวอร์ไม่ได้ — ตรวจสอบอินเทอร์เน็ต',
    );
  }

  Future<http.Response> get(String path) => _send('GET', path);

  /// Streams a GET — reports download progress as (received, total?)
  /// bytes; total is null when the server omits Content-Length.
  Future<http.Response> getStreamed(
    String path, {
    void Function(int received, int? total)? onProgress,

    /// เรียกเมื่อรับ bytes ครบแล้วก่อน gunzip — ไม่งั้น UI ค้าง
    /// ที่ 100% ระหว่าง decode (gunzip+parse ใน isolate ใช้เวลา)
    void Function()? onProcessing,
    bool retried = false,
  }) async {
    final token = await _getAccessToken();
    final req = http.Request('GET', _uri(path))
      ..headers.addAll({
        'Content-Type': 'application/json',
        'Accept-Encoding': 'gzip',
        if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
      });
    final http.StreamedResponse streamed;
    try {
      streamed = await _streamClient.send(req).timeout(_timeout);
    } catch (e) {
      _transportError(e);
    }
    if (streamed.statusCode == 401 && !retried) {
      // response เก่าต้อง drain ก่อนยิงใหม่ — ไม่งั้น connection
      // ค้างเปิดรอ GC (socket เสียบนเครื่องสเปกต่ำ)
      final fresh = await _getAccessToken();
      if (fresh != null && fresh.isNotEmpty && fresh != token) {
        unawaited(streamed.stream.drain<void>());
        return getStreamed(
          path,
          onProgress: onProgress,
          onProcessing: onProcessing,
          retried: true,
        );
      }
      // retry ไม่ได้ (ไม่มี token ใหม่/ได้ตัวเดิม) — คืน 401 เลย
      // ไม่ต้องเสียเวลาอ่าน+gunzip body ของ error
      return http.Response.bytes(
        await streamed.stream.toBytes(),
        streamed.statusCode,
        headers: streamed.headers,
      );
    }
    final total = streamed.contentLength;
    final bytes = BytesBuilder(copy: false);
    var received = 0;
    try {
      await for (final chunk in streamed.stream.timeout(_streamIdleTimeout)) {
        bytes.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total != null && total > 0 ? total : null);
      }
    } catch (e) {
      _transportError(e);
    }
    final raw = bytes.toBytes();
    // gunzip ใน isolate — payload ใหญ่ decode บน main จะค้างจอ
    onProcessing?.call();
    final body = await compute(_maybeGunzip, (
      raw,
      streamed.headers['content-encoding'],
    ));
    return http.Response.bytes(
      body,
      streamed.statusCode,
      headers: streamed.headers,
    );
  }

  Future<http.Response> postJson(String path, Map<String, Object?> body) =>
      _send('POST', path, body: jsonEncode(body));

  Future<http.Response> putJson(String path, Map<String, Object?> body) =>
      _send('PUT', path, body: jsonEncode(body));

  Future<http.Response> patchJson(String path, Map<String, Object?> body) =>
      _send('PATCH', path, body: jsonEncode(body));

  Future<http.Response> delJson(String path) => _send('DELETE', path);

  /// รูปหลาย MB บนสัญญาณมือถือช้ากว่า json ธรรมดา - รอ 90 วิ
  static const _uploadTimeout = Duration(seconds: 90);

  /// ส่งรูป 1 ไฟล์แบบ multipart ช่อง 'photo' - Bearer + retry 401 ครี้งเดียว
  ///  MultipartRequest ส่งซ้ำไม่ได้ เลยสร้างใหม่ทุกรอบ
  Future<http.Response> uploadPhoto(
    String path,
    String filePath, {
    bool retried = false,
  }) async {
    final token = await _getAccessToken();
    final part = await http.MultipartFile.fromPath(
      'photo',
      filePath,
      contentType: _imageType(filePath),
    );
    final req = http.MultipartRequest('POST', _uri(path))..files.add(part);
    if (token != null && token.isNotEmpty) {
      req.headers['Authorization'] = 'Bearer $token';
    }
    final http.Response res;
    try {
      final streamed = await _client.send(req).timeout(_uploadTimeout);
      res = await http.Response.fromStream(streamed).timeout(_timeout);
    } catch (e) {
      _transportError(e);
    }
    if (res.statusCode == 401 && !retried) {
      final fresh = await _getAccessToken();
      if (fresh != null && fresh.isNotEmpty && fresh != token) {
        return uploadPhoto(path, filePath, retried: true);
      }
    }
    return res;
  }

  /// URL เต็มของ path ฝั่ง server (เช่น /uploads/plots/a.jpg) —
  /// URL ที่เป็น http(s) อยู่แล้วคืนตามเดิม
  static Uri resolveUrl(String pathOrUrl) {
    final u = Uri.tryParse(pathOrUrl);
    if (u != null && u.hasScheme) return u;
    final p = pathOrUrl.startsWith('/') ? pathOrUrl : '/$pathOrUrl';
    return Uri.parse('${ApiConfig.baseUrl}$p');
  }

  /// โหลดรูปจาก server — /uploads อยู่หลัง requireAuth ต้องแนบ Bearer
  /// (แนบเฉพาะ host เดียวกับ backend กัน token รั่วไป host อื่น);
  /// คืน null เมื่อโหลดไม่ได้ (ออฟไลน์/404/ไม่ใช่รูป) ไม่ throw
  Future<Uint8List?> getImageBytes(
    String pathOrUrl, {
    bool retried = false,
  }) async {
    final uri = resolveUrl(pathOrUrl);
    final base = Uri.parse(ApiConfig.baseUrl);
    final sameHost =
        uri.host == base.host &&
        uri.port == base.port &&
        uri.scheme == base.scheme;
    final token = sameHost ? await _getAccessToken() : null;
    final http.Response res;
    try {
      res = await _client
          .get(
            uri,
            headers: {
              if (token != null && token.isNotEmpty)
                'Authorization': 'Bearer $token',
            },
          )
          .timeout(_timeout);
    } catch (_) {
      return null;
    }
    if (res.statusCode == 401 && sameHost && !retried) {
      final fresh = await _getAccessToken();
      if (fresh != null && fresh.isNotEmpty && fresh != token) {
        return getImageBytes(pathOrUrl, retried: true);
      }
    }
    if (res.statusCode != 200 || res.bodyBytes.isEmpty) return null;
    return res.bodyBytes;
  }

  Future<http.Response> _send(
    String method,
    String path, {
    String? body,
    bool retried = false,
  }) async {
    final token = await _getAccessToken();
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
    final uri = _uri(path);
    final http.Response res;
    try {
      res =
          await (method == 'GET'
                  ? _client.get(uri, headers: headers)
                  : method == 'PUT'
                  ? _client.put(uri, headers: headers, body: body)
                  : method == 'PATCH'
                  ? _client.patch(uri, headers: headers, body: body)
                  : method == 'DELETE'
                  ? _client.delete(uri, headers: headers)
                  : _client.post(uri, headers: headers, body: body))
              .timeout(_timeout);
    } catch (e) {
      _transportError(e);
    }
    // Expired token — get a fresh one and retry once.
    if (res.statusCode == 401 && !retried) {
      final fresh = await _getAccessToken();
      if (fresh != null && fresh.isNotEmpty && fresh != token) {
        return _send(method, path, body: body, retried: true);
      }
    }
    return res;
  }
}

MediaType _imageType(String filePath) {
  final p = filePath.toLowerCase();
  if (p.endsWith('.png')) return MediaType('image', 'png');
  if (p.endsWith('.webp')) return MediaType('image', 'webp');
  return MediaType('image', 'jpeg');
}

/// แตก gzip ถ้า response บีบมา — รันใน isolate ผ่าน compute()
List<int> _maybeGunzip((List<int> bytes, String? encoding) packed) {
  final (bytes, encoding) = packed;
  // บน web ไม่มี GZipCodec (dart:io) — browser แกะ gzip ให้อยู่แล้ว
  return !kIsWeb && encoding == 'gzip' ? GZipCodec().decode(bytes) : bytes;
}
