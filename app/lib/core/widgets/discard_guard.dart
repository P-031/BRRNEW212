import 'package:flutter/material.dart';
import 'package:brr/core/widgets/dialog_title.dart';
import 'package:iconsax/iconsax.dart';

/// dialog ยืนยันออกหน้าฟอร์มโดยไม่บันทึก — คืน true เมื่อผู้ใช้
/// ยืนยัน "ออก" (ใช้คู่ PopScope กันข้อมูลที่กรอกหายเพราะกดย้อนพลาด)
Future<bool> confirmDiscardChanges(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: dialogTitle(
        Iconsax.warning_2,
        const Color(0xFFE65100),
        'ออกโดยไม่บันทึก?',
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: const Text(
          'ข้อมูลที่กรอกไว้จะหายไป',
          style: TextStyle(fontSize: 18, height: 1.5, color: Colors.black87),
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(foregroundColor: Colors.black87),
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('กรอกต่อ', style: TextStyle(fontSize: 18)),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFFDC4444),
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          ),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('ออก', style: TextStyle(fontSize: 18)),
        ),
      ],
    ),
  );
  return ok == true;
}
