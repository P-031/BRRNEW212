import 'package:flutter/foundation.dart';

import 'package:brr/core/services/api_client.dart';
import 'package:brr/features/map/data/parcel_service.dart';
import 'package:brr/features/map/viewmodels/failed_edits_viewmodel.dart';
import 'package:brr/features/notifications/data/notification_store.dart';
import 'package:brr/features/notifications/models/notification_item.dart';

/// ViewModel หน้าแจ้งเตือน — view/home ไม่เห็น service ตรง;
/// badge ยังไม่อ่านฟังผ่าน [unreadListenable]
class NotificationsViewModel extends ChangeNotifier {
  NotificationsViewModel(ParcelService? service, {this._api})
    : _service = service {
    load();
  }

  /// สร้างจาก session api — view ส่งแค่นี้ ไม่ต้องเห็น ParcelService
  /// (api null = ออฟไลน์ → list ว่าง + error)
  NotificationsViewModel.forApi(ApiClient? api)
    : this(api == null ? null : ParcelService(api), api: api);

  final ParcelService? _service;
  final ApiClient? _api;

  /// รีเฟรชจำนวนงานค้างเข้า badge — VM ส่ง api ให้ชั้น VM
  /// ของ map แทนที่จะให้ view ยิง static ด้วย context เอง
  Future<int> refreshFailedCount() => FailedEditsViewModel.failedCountFor(_api);

  /// badge จำนวนยังไม่อ่าน — home listen ตัวนี้ (ชั้น data
  /// ซ่อนหลัง VM ตาม MVVM; static เพราะ home ไม่ได้ถือ VM)
  static ValueListenable<int> get unreadListenable => unreadNotifications;

  /// ล้าง badge — เรียกตอน logout เพราะจำนวนเป็นของผู้ใช้คนก่อน
  /// (คนถัดไปบนเครื่องเดียวกันไม่ควรเห็นเลขค้าง)
  static void clearBadge() => unreadNotifications.value = 0;

  /// ดึงจำนวนยังไม่อ่านล่าสุดมาอัปเดต badge — เรียกเบาๆ จาก
  /// จุดที่ไม่ได้เปิดหน้าแจ้งเตือน (login/resume/เน็ตกลับ) ไม่งั้น
  /// badge จะว่างจนกว่าผู้ใช้เปิดหน้าครั้งแรก; พลาดเงียบไว้
  static Future<void> refreshBadge(ApiClient? api) async {
    if (api == null) return;
    try {
      final r = await ParcelService(api).fetchNotifications();
      unreadNotifications.value = r.unread;
    } catch (_) {}
  }

  final List<NotificationItem> _items = [];
  List<NotificationItem> get items => _items;

  bool _loading = true;
  bool get loading => _loading;

  /// พลาดตอนโหลด — view แสดงข้อความแทน list ว่าง ไม่โยนทิ้ง
  String? _error;
  String? get error => _error;

  /// true = ใหม่สุดก่อน (ตรง backend order); false = เก่าสุดก่อน —
  /// เรียงฝั่ง client ได้เพราะ list ตัดที่ 50 รายการอยู่แล้ว
  bool _newestFirst = true;
  bool get newestFirst => _newestFirst;

  /// สลับใหม่สุด↔เก่าสุด — เรียงจาก createdAt จริง; item ที่ parse
  /// เวลาไม่ได้ (null) ไปท้ายเสมอ
  void toggleSort() {
    _newestFirst = !_newestFirst;
    _items.sort((a, b) {
      final x = a.createdAt;
      final y = b.createdAt;
      if (x == null) return 1;
      if (y == null) return -1;
      return _newestFirst ? y.compareTo(x) : x.compareTo(y);
    });
    _safeNotify();
  }

  bool _disposed = false;

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// โหลดรายการจาก `GET /notifications` — สำเร็จแล้วยิง
  /// `POST /notifications/read` เคลียร์ badge (การเปิดหน้านี้ =
  /// ผู้ใช้อ่านแล้ว); items เก็บ flag unread ของตอนโหลดไว้ตกแต่ง
  Future<void> load() async {
    final service = _service;
    if (service == null) {
      _loading = false;
      _error = 'ออฟไลน์อยู่';
      _syncBadge(0);
      return;
    }
    try {
      final (unread: serverUnread, items: raw) = await service
          .fetchNotifications();
      _items
        ..clear()
        ..addAll(raw.map(NotificationItem.fromJson));
      // backend ส่งมา desc เสมอ — ถ้าผู้ใช้เลือกเก่าสุดก่อนค้างไว้
      // ต้องเรียงซ้ำ ไม่งั้นปุ่มกับลำดับจริงสวนทาง
      if (!_newestFirst) {
        _items.sort((a, b) {
          final x = a.createdAt;
          final y = b.createdAt;
          if (x == null) return 1;
          if (y == null) return -1;
          return x.compareTo(y);
        });
      }
      _loading = false;
      _error = null;
      _syncBadge(serverUnread);
      _safeNotify();
      // เคลียร์ฝั่ง server หลังแสดง list แล้ว — badge เป็นศูนย์
      // ทันทีไม่ว่าผล (ผู้ใช้เห็นรายการครบแล้ว)
      unreadNotifications.value = 0;
      await service.markNotificationsRead();
    } catch (e) {
      _loading = false;
      _error = '$e'.replaceFirst('Exception: ', '');
      _safeNotify();
    }
  }

  /// อัปเดต badge กลาง — VM เป็นเจ้าของการเขียน store (global)
  /// ไม่ใช่ view
  void _syncBadge(int count) {
    unreadNotifications.value = count;
  }
}
