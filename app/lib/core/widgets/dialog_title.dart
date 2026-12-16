import 'package:flutter/material.dart';

/// title ของ AlertDialog — ไอคอน+ข้อความบรรทัดเดียว ไอคอนกึ่งกลาง
/// ตัวอักษรจริงผ่าน WidgetSpan (Row+Expanded จัดกลางตาม line box
/// ของฟอนต์ไทยซึ่งสูงกว่าตัวอักษรเพราะสระ/วรรณยุกต์ → ไอคอนดูลอย)
Widget dialogTitle(IconData icon, Color color, String text) {
  return Text.rich(
    TextSpan(
      children: [
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.only(right: 5),
            child: Icon(icon, size: 26, color: color),
          ),
        ),
        TextSpan(text: text),
      ],
    ),
    style: const TextStyle(
      fontSize: 20,
      fontWeight: FontWeight.bold,
      color: Colors.black87,
    ),
  );
}
