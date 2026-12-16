import 'package:flutter/widgets.dart';

/// RouteObserver กลางของแอป — หน้าที่มี platform view (GoogleMap)
/// subscribe เพื่อรู้ว่าถูก route อื่นทับ (sheet/dialog/หน้า push)
/// บน web: DOM event ทะลุ Flutter widget (canvas pixels ไม่ใช่
/// element) ลงถึง map div → ลาก sheet แล้วแผนที่เลื่อนตาม; ใช้
/// flag นี้ตัด pointer-events ของ platform view ระหว่างถูกทับ
final appRouteObserver = RouteObserver<ModalRoute<dynamic>>();
