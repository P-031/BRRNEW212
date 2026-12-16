import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

/// Device location source — permission handling plus the position
/// stream used by walk-measure mode. Views never call Geolocator
/// directly.
class LocationService {
  /// ความคลาดเคลื่อน (เมตร) ของ fix ล่าสุดจาก [currentPosition] —
  /// view ใช้วาดวงกลม accuracy รอบจุดตำแหน่งบนแผนที่
  double? get lastAccuracy => _lastAccuracy;
  double? _lastAccuracy;

  /// Ensures location services are on and permission granted.
  Future<bool> ensurePermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) return false;
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    // deniedForever — ระบบไม่เด้งถามอีก พาไปตั้งค่าแอปให้เปิดเอง
    // ไม่งั้นผู้ใช้ปฏิเสธครั้งเดียวแล้วงงว่าทำไม GPS ไม่มา
    if (perm == LocationPermission.deniedForever) {
      await Geolocator.openAppSettings();
      return false;
    }
    return perm == LocationPermission.always ||
        perm == LocationPermission.whileInUse;
  }

  /// One-shot position — returns null when permission is missing.
  /// ลอง lastKnown ก่อน (~instant พอสำหรับตั้งกล้อง) ถ้าไม่มีค่อย
  /// รอ fix ใหม่แต่จำกัด 10 วิ — เครื่องไม่มี fix เดิมจะได้
  /// fallback เร็วแทนที่จะรอค้าง
  Future<LatLng?> currentPosition() async {
    try {
      // หุ้ม timeout — บน web requestPermission คือ popup ของ
      // browser: ถ้า user ไม่ตอบ future จะค้างตลอดและ _locating
      // หมุนไม่หยุด; ครบเวลา = ถือว่าไม่ได้สิทธิ์ กด GPS ใหม่ได้
      if (!await ensurePermission().timeout(const Duration(seconds: 8))) {
        return null;
      }
    } catch (_) {
      return null;
    }
    // lastKnown ใช้ได้เฉพาะที่สด (<60 วิ) — fix เก่าจากที่อื่น
    // จะพาแผนที่วาร์ปไปจุดผิด; web ไม่รองรับ getLastKnownPosition
    // (geolocator_web throw UnsupportedError) ข้ามไป fix ใหม่เลย
    // ครอบ try — เครื่องไม่มี Play Services/platform อื่นก็ throw
    // ได้เหมือนกัน caller ถือว่าฟังก์ชันนี้ไม่ throw เลย
    Position? last;
    if (!kIsWeb) {
      try {
        last = await Geolocator.getLastKnownPosition();
      } catch (_) {}
    }
    final fresh =
        last != null &&
        DateTime.now().difference(last.timestamp).inSeconds < 60;
    if (fresh) {
      _lastAccuracy = last.accuracy;
      return LatLng(last.latitude, last.longitude);
    }
    try {
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          timeLimit: Duration(seconds: 10),
        ),
      );
      _lastAccuracy = p.accuracy;
      return LatLng(p.latitude, p.longitude);
    } catch (_) {
      // fix ใหม่ไม่ได้ — ทิ้ง fix เก่าไปดีกว่าส่งพิกัดผิด
      return null;
    }
  }

  /// Continuous fixes for walk-measure — ~3 m between emissions.
  Stream<Position> positionStream() => Geolocator.getPositionStream(
    locationSettings: const LocationSettings(
      accuracy: LocationAccuracy.best,
      distanceFilter: 3,
    ),
  );
}
