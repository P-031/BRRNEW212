import 'package:flutter/material.dart';

/// ปุ่มปิดมุมขวาบนของ bottom sheet — ไอคอน X เปล่าไม่มีวงกลม เป้าแตะ
/// ~48dp (padding 11+icon 26) นิ้วแตะไม่พลาด
class SheetCloseButton extends StatelessWidget {
  const SheetCloseButton({super.key, this.onTap});

  /// default = pop route ปัจจุบัน (ปิด sheet)
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      customBorder: const CircleBorder(),
      onTap: onTap ?? () => Navigator.of(context).pop(),
      child: const Padding(
        padding: EdgeInsets.all(11),
        child: Icon(Icons.close, size: 26, color: Colors.black54),
      ),
    );
  }
}
