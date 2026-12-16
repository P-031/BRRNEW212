import 'package:web/web.dart' as web;

/// ปล่อย resize event ให้ Google Maps JS SDK relayout เอง +
/// จำลอง pointer event บน platform view — pointer event คือตัว
/// ที่ทำให้ Flutter engine pump เฟรมจริง (ผู้ใช้ขยับเมาส์แล้ว
/// tile/polygon เด้งเพราะอย่างนี้) เลยสั่งเองแทนที่จะรอ input
/// ใช้กับปัญหา tile/polygon ค้างบน platform view ที่ mount/update
/// ตอน layout ยังไม่เสร็จ
void kickMapsResize() {
  web.window.dispatchEvent(web.Event('resize'));
  final views = web.document.querySelectorAll('flt-platform-view');
  for (var i = 0; i < views.length; i++) {
    final el = views.item(i) as web.Element?;
    if (el == null) continue;
    // ยิงบนตัว wrapper — listener ของ Flutter platform view
    // อยู่ตรงนี้ ได้ pointer event = schedule frame เอง
    el.dispatchEvent(web.MouseEvent('mousemove'));
    el.dispatchEvent(web.PointerEvent('pointermove'));
    // และบน map div ข้างใน — listener ของ Maps JS SDK
    final mapDiv = el.querySelector('.gm-style');
    mapDiv?.dispatchEvent(web.MouseEvent('mousemove'));
  }
}

/// เปิด/ปิด pointer events ของ platform view ทั้งหมด — ใช้ตอนมี
/// route (sheet/dialog/หน้า push) ทับแผนที่: DOM event ทะลุ
/// Flutter widget (UI เป็น canvas pixels ไม่ใช่ element) ลงถึง
/// map div → ลาก sheet แล้วแผนที่เลื่อนตาม / tap โดน polygon ใต้
/// dialog. pointer-events:none ส่ง event ผ่านไปหา element ข้าง
/// ล่าง (Flutter glass pane) แทน — กระทบทุก platform view ที่มี
/// อยู่ตอนเรียก (map ที่ mount ทีหลังไม่โดน)
void setMapPointerEvents(bool enabled) {
  final views = web.document.querySelectorAll('flt-platform-view');
  for (var i = 0; i < views.length; i++) {
    final el = views.item(i) as web.HTMLElement?;
    if (el == null) continue;
    if (enabled) {
      el.style.removeProperty('pointer-events');
    } else {
      el.style.setProperty('pointer-events', 'none');
    }
  }
}
