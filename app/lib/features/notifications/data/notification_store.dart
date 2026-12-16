import 'package:flutter/foundation.dart';

/// จำนวนแจ้งเตือนที่ยังไม่อ่าน — home badge ฟังตัวนี้
/// (global เหมือน failedEditsCount: อายุเท่าแอป ไม่ต้อง dispose)
/// ค่านี้ถูกตั้งจาก NotificationsViewModel หลัง GET /notifications
final ValueNotifier<int> unreadNotifications = ValueNotifier(0);
