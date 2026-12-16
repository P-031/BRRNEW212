import 'package:flutter/material.dart';

import 'package:brr/core/theme/app_theme.dart';

/// AppBar มาตรฐานของแอป — พื้นเขียว ชิดซ้าย (titleSpacing 0)
/// หัวข้อหนา 19; `subtitle` ใส่ widget บรรทัดรองใต้หัวข้อได้
/// (เช่น caneType ในหน้าบันทึกกิจกรรม)
PreferredSizeWidget brrAppBar(
  String title, {
  List<Widget>? actions,
  Widget? subtitle,
  Widget? leading,
}) => AppBar(
  leading: leading,
  backgroundColor: AppColors.green,
  // แถบสูงกว่า default (56) — กดง่ายขึ้นบนจอเล็ก
  toolbarHeight: 80,
  // รูปไร่อ้อยเต็มแถบ + ทับดำ — ไม่เบลอสด เพราะเบลอทุกเฟรมหน่วงเครื่องเก่า
  flexibleSpace: const _AppBarBackdrop(child: SizedBox.expand()),
  titleSpacing: 0,
  title: subtitle == null
      ? Text(
          title,
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
        )
      : Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
            ),
            DefaultTextStyle(
              style: const TextStyle(fontSize: 17, color: Colors.white),
              child: subtitle,
            ),
          ],
        ),
  actions: actions,
);

/// พื้นหลังรูป app bar + ทับดำ — ใช้กับหน้าที่สร้าง header เอง
/// ไม่ผ่าน AppBar เช่น ParcelStatusView
class _AppBarBackdrop extends StatelessWidget {
  const _AppBarBackdrop({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      const Positioned.fill(
        child: DecoratedBox(
          decoration: BoxDecoration(
            image: DecorationImage(
              image: AssetImage('assets/images/appbar_new_18780840.jpg'),
              fit: BoxFit.cover,
              alignment: Alignment(0, 0.1),
            ),
          ),
          child: ColoredBox(color: Color(0x73000000)),
        ),
      ),
      child,
    ],
  );
}

/// หน้าที่มี header สร้างเอง (ไม่ใช้ AppBar) — wrap เนื้อหา
/// header ด้วยตัวนี้ให้ได้พื้นหลังรูปชุดเดียวกับ app bar
/// ทั้งแอป
Widget brrHeaderBackdrop({required Widget child}) =>
    _AppBarBackdrop(child: child);
