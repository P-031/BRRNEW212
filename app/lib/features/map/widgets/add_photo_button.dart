import 'package:flutter/material.dart';
import 'package:iconsax/iconsax.dart';

import '../../../core/theme/app_theme.dart';

/// ปุ่ม "เพิ่มรูปภาพ" — ทำด้วย Material+InkWell ล้วนแทน OutlinedButton.icon
/// เพราะ DefaultTextStyle ภายในปุ่มทำ label render เป็นฟอนต์ fallback บนบางเครื่อง
class AddPhotoButton extends StatelessWidget {
  const AddPhotoButton({
    super.key,
    required this.onTap,
    this.enabled = true,
    this.height = 46,
    this.fontSize = 16,
    this.iconSize = 24,
    this.borderColor = AppColors.green,
    this.color = AppColors.green,
  });

  final VoidCallback onTap;
  final bool enabled;
  final double height;
  final double fontSize;
  final double iconSize;
  final Color borderColor;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final fg = enabled ? color : Colors.grey;
    return SizedBox(
      width: double.infinity,
      height: height,
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: enabled ? borderColor : const Color(0xFFDDDDDD),
          ),
        ),
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Iconsax.camera, size: iconSize, color: fg),
              const SizedBox(width: 8),
              Text(
                'เพิ่มรูปภาพ',
                style: TextStyle(
                  fontSize: fontSize,
                  fontFamily: 'Prompt',
                  fontWeight: FontWeight.bold,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
