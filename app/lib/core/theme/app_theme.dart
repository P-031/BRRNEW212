import 'package:flutter/material.dart';

/// Sugarcane-field palette — deep green, straw gold, field sky, white
class AppColors {
  static const Color navy = Color(0xFF14213D); // การ์ด/แถบเข้ม
  static const Color green = Color(0xFF2E7D32); // primary
  static const Color greenLight = Color(0xFF66BB6A);
  static const Color gold = Color(0xFFC9A227); // dry straw
  static const Color goldLight = Color(0xFFF5E6B8);
  static const Color sky = Color(0xFF2D7FBF); // field sky — highlight ค่า
  static const Color skyLight = Color(0xFF9FC8EC);
  static const Color pink = Color(0xFFFF69B4); // polygon ที่กำลังวัด/ปักหมุด
  static const Color purple = Color(0xFF9C27B0); // polygon แปลงที่บันทึกแล้ว
  static const Color white = Colors.white;
}

class AppTheme {
  static ThemeData get theme {
    final scheme = ColorScheme.fromSeed(
      seedColor: AppColors.green,
      primary: AppColors.green,
      secondary: AppColors.sky,
      surface: Colors.white,
    );
    const text = TextStyle(fontSize: 16, height: 1.35, color: Colors.black87);
    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      // ฟอนต์ไทย bundle ในแอป (assets/fonts) — อ่านง่ายกว่าระบบ
      // และทำงานออฟไลน์ได้ ไม่ต้องโหลดสด; เปลี่ยนฟอนต์=เปลี่ยน
      // ชื่อ family ตรงนี้จุดเดียว
      fontFamily: 'Prompt',
      scaffoldBackgroundColor: Colors.white,
      textTheme: const TextTheme(
        bodyLarge: TextStyle(fontSize: 17, height: 1.35, color: Colors.black87),
        bodyMedium: text,
        bodySmall: TextStyle(fontSize: 15, height: 1.3, color: Colors.black87),
        titleLarge: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.bold,
          color: Colors.black,
        ),
        titleMedium: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: Colors.black,
        ),
        labelLarge: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: Colors.black87,
        ),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.green,
        foregroundColor: Colors.white,
        titleTextStyle: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.bold,
          color: Colors.white,
        ),
      ),
      // ช่องกรอกมีพื้นเทาและขอบชัด — เห็นว่าแตะได้ ไม่กลืนกับพื้นขาว
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.grey.shade100,
        labelStyle: const TextStyle(fontSize: 18, color: Colors.black87),
        floatingLabelStyle: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: AppColors.green,
        ),
        hintStyle: const TextStyle(fontSize: 16, color: Colors.black54),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 18,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: Colors.grey.shade400),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: Colors.grey.shade400, width: 1.5),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: AppColors.green, width: 2),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.green,
          foregroundColor: Colors.white,
          minimumSize: const Size.fromHeight(52),
          textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 20),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      // dialog กลางจอ (แจ้งเตือน/ยืนยัน/แสดงข้อมูล) — default ของ
      // Material เล็กเกินสำหรับงานกลางแจ้ง บังคับขนาดให้อ่านง่าย
      // ตรง convention ของ dialog ที่เขียนเอง (title ~20 bold / body ~17)
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        // default เว้นขอบ 40px ต่อข้าง → dialog แคบเมื่อเทียบจอ
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        titleTextStyle: const TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.bold,
          color: Colors.black87,
        ),
        contentTextStyle: const TextStyle(fontSize: 17, color: Colors.black87),
      ),
      // cursor พิมพ์เทาเข้มทั้งแอป — ชัดบนช่องขาว/เทา
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: Colors.grey.shade800,
      ),
      // การ์ดตัดกับพื้นขาว — เทาอ่อนทั้งแอป หน้าที่กำหนดสีเองไม่ถูกทับ
      cardTheme: CardThemeData(
        color: Colors.grey.shade200,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      listTileTheme: const ListTileThemeData(
        iconColor: Colors.black87,
        textColor: Colors.black87,
        minVerticalPadding: 14,
        titleTextStyle: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w700,
          color: Colors.black87,
        ),
        subtitleTextStyle: TextStyle(fontSize: 15, color: Colors.black87),
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: Color(0xFF173F2A),
        contentTextStyle: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.green,
          side: const BorderSide(color: AppColors.green, width: 1.5),
          minimumSize: const Size.fromHeight(52),
          textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 20),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
    );
  }
}
