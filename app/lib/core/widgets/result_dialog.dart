import 'package:flutter/material.dart';
import 'package:brr/core/widgets/dialog_title.dart';
import 'package:iconsax/iconsax.dart';

import 'package:brr/core/theme/app_theme.dart';

/// dialog แจ้งผลกลางจอ — success=ติ๊กเขียว / ไม่สำเร็จ=เตือนส้ม
/// ใช้แทน snackbar จุดที่อยากให้ผู้ใช้เห็นชัด (บันทึกสำเร็จ/ล้มเหลว)
/// [message] ใส่รายละเอียดเพิ่มใต้หัวข้อได้ (เช่น เหตุที่พัง)
Future<void> showResultDialog(
  BuildContext context, {
  required bool success,
  required String title,
  String? message,
}) => showDialog<void>(
  context: context,
  builder: (ctx) => AlertDialog(
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    title: dialogTitle(
      success ? Iconsax.tick_circle : Iconsax.warning_2,
      success ? AppColors.green : const Color(0xFFE65100),
      title,
    ),
    // ไม่มี message → content: null ไปเลย — ใส่ SizedBox.shrink()
    // แทน AlertDialog ยังเผื่อ contentPadding เกิดแถบว่างเพี้ยน
    content: message != null && message.isNotEmpty
        ? ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Text(
              message,
              textAlign: TextAlign.start,
              style: const TextStyle(
                fontSize: 18,
                height: 1.5,
                color: Colors.black87,
              ),
            ),
          )
        : null,
    // ปุ่มเดี่ยวจัดกึ่งกลางชัดเจน — default ลอยกลางๆ ดูเพี้ยน
    actionsAlignment: MainAxisAlignment.center,
    actions: [
      FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: success ? AppColors.green : const Color(0xFFDC4444),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        ),
        onPressed: () => Navigator.of(ctx).pop(),
        child: const Text('ตกลง', style: TextStyle(fontSize: 18)),
      ),
    ],
  ),
);

/// shortcut แจ้งผลการกระทำ — [err]==null = สำเร็จ (โชว์ [okMsg])
/// ไม่งั้นโชว์ [failTitle] เป็นหัวข้อ + error เป็นบรรทัดรอง
Future<void> showActionResult(
  BuildContext context, {
  String? err,
  required String okMsg,
  String? okDetail,
  String failTitle = 'ทำรายการไม่สำเร็จ',
}) => showResultDialog(
  context,
  success: err == null,
  title: err == null ? okMsg : failTitle,
  message: err ?? okDetail,
);
