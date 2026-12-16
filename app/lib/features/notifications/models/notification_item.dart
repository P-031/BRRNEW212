import 'package:brr/core/utils/thai_date.dart';

/// รายการแจ้งเตือนหนึ่งแถว — parse จาก `GET /notifications`
/// item `{id,title,body,createdAt ISO,read}`; `time` คือ
/// createdAt ที่ฟอร์แมตเป็นไทยแล้วสำหรับแสดง
class NotificationItem {
  const NotificationItem({
    required this.title,
    required this.body,
    required this.time,
    this.createdAt,
    this.unread = false,
    this.requestId,
  });

  /// parse จาก wire item — wire format อยู่ชั้น model ไม่ให้
  /// VM/view index map ดิบ
  factory NotificationItem.fromJson(Map<String, dynamic> j) => NotificationItem(
    title: '${j['title'] ?? ''}',
    body: _splitBody('${j['body'] ?? ''}'),
    time: _fmtTime(j['createdAt']),
    createdAt: DateTime.tryParse('${j['createdAt']}')?.toLocal(),
    unread: j['read'] != true,
    requestId: '${j['requestId'] ?? ''}'.trim().isEmpty
        ? null
        : '${j['requestId']}',
  );

  /// body รูปแบบเก่า "คำขอ… แปลง <ชื่อ> <ผล>" เป็นบรรทัดเดียว —
  /// แยกที่ ' แปลง ' ตัวแรก (ตำแหน่งชื่อแปลงเสมอ) ให้ขึ้นบรรทัด
  /// ใหม่; body ใหม่จาก backend มี \n อยู่แล้วผ่านตรงๆ
  static String _splitBody(String body) {
    if (body.contains('\n')) return body;
    final i = body.indexOf(' แปลง ');
    return i < 0 ? body : '${body.substring(0, i)}\n${body.substring(i + 1)}';
  }

  static String _fmtTime(Object? iso) {
    final d = DateTime.tryParse('$iso')?.toLocal();
    return d == null ? '' : formatThaiDateTime(d);
  }

  final String title;
  final String body;
  final String time;

  /// เวลาจริงสำหรับเรียงลำดับ (time เป็นข้อความฟอร์แมตแล้ว
  /// เรียงจากมันไม่ได้)
  final DateTime? createdAt;
  final bool unread;

  /// id คำขอแปลงที่แจ้งเตือนอ้างถึง — มีเฉพาะแจ้งเตือนเรื่องคำขอ
  /// (มีคำขอใหม่/อนุมัติ/ไม่ผ่าน); กดการ์ดเปิดหน้าคำขอได้
  final String? requestId;
}
