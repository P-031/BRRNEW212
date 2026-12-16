import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:google_maps_flutter_android/google_maps_flutter_android.dart';
import 'package:google_maps_flutter_platform_interface/google_maps_flutter_platform_interface.dart';

/// ขอ renderer ใหม่แล้วย้ายงานหนักของ Maps SDK ไปทำตอนเปิดแอป
///
/// ของเดิมเป็น legacy renderer (log: "No TextureView found") และ
/// ครั้งแรกที่สร้างแผนที่ SDK บล็อก main thread — กดเข้าหน้าที่มี
/// แผนที่เลยเฟรมค้าง ตั้งได้ครั้งเดียวต่อ process
Future<void> prepareAndroidMaps() async {
  if (!Platform.isAndroid) return;
  WidgetsFlutterBinding.ensureInitialized();
  final maps = GoogleMapsFlutterPlatform.instance;
  if (maps is! GoogleMapsFlutterAndroid) return;
  try {
    await maps.initializeWithRenderer(AndroidMapRenderer.latest);
  } on PlatformException {
    // hot restart เรียกซ้ำ — renderer ตั้งไปแล้ว
  }
  try {
    await maps.warmup();
  } on PlatformException {
    // emulator ที่ Play services ยังไม่พร้อม — เปิดแผนที่ทีหลังได้ตามปกติ
  }
}
